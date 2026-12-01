#include "CineTorrent.h"
#include <algorithm>
#include <cstring>
#include <deque>
#include <memory>
#include <limits>
#include <unordered_map>
#include <unordered_set>
#include <vector>
#include <libtorrent/add_torrent_params.hpp>
#include <libtorrent/alert_types.hpp>
#include <libtorrent/announce_entry.hpp>
#include <libtorrent/load_torrent.hpp>
#include <libtorrent/magnet_uri.hpp>
#include <libtorrent/session.hpp>
#include <libtorrent/torrent_info.hpp>
#include <libtorrent/write_resume_data.hpp>

namespace lt = libtorrent;

struct CTSession {
    explicit CTSession(lt::settings_pack settings) : engine(std::move(settings)) {}
    lt::session engine;
    lt::torrent_handle handle;
    std::shared_ptr<const lt::torrent_info> info;
    int32_t selected = -1;
    int32_t lastPriority = -1;
    std::unordered_set<int> pending;
    std::unordered_map<int, std::vector<char>> ready;
    std::deque<int> readOrder;
    size_t readyBytes = 0;

    bool hasMetadata() {
        if (!info) info = handle.torrent_file();
        return bool(info);
    }

    bool hasFile(int file) {
        return hasMetadata() && file >= 0 && file < info->num_files();
    }

    void pollReads() {
        std::vector<lt::alert *> alerts;
        engine.pop_alerts(&alerts);
        for (auto *alert : alerts) {
            auto *read = lt::alert_cast<lt::read_piece_alert>(alert);
            if (!read) continue;
            int piece = static_cast<int>(read->piece);
            pending.erase(piece);
            if (read->error || !read->buffer || read->size <= 0) continue;
            if (ready.count(piece)) continue;
            ready.emplace(piece, std::vector<char>(read->buffer.get(), read->buffer.get() + read->size));
            readyBytes += static_cast<size_t>(read->size);
            readOrder.push_back(piece);
            while (readOrder.size() > 1 && readyBytes > 32 * 1024 * 1024) {
                auto oldest = ready.find(readOrder.front());
                if (oldest != ready.end()) {
                    readyBytes -= oldest->second.size();
                    ready.erase(oldest);
                }
                readOrder.pop_front();
            }
        }
    }
};

CTSession *ct_open(const char *magnet, const char *directory, const void *metadata, int32_t size) {
    try {
        lt::error_code error;
        auto params = lt::parse_magnet_uri(magnet, error);
        if (error) return nullptr;
        if (metadata && size > 0) {
            auto file = lt::load_torrent_buffer({static_cast<const char *>(metadata), size});
            if (!file.ti || (params.info_hashes.has_v1() && params.info_hashes.v1 != file.ti->info_hashes().v1)
                || (params.info_hashes.has_v2() && params.info_hashes.v2 != file.ti->info_hashes().v2)) return nullptr;
            params.ti = std::move(file.ti);
        }
        params.save_path = directory;
        params.storage_mode = lt::storage_mode_sparse;
        params.flags &= ~(lt::torrent_flags::paused | lt::torrent_flags::auto_managed);
        params.flags |= lt::torrent_flags::sequential_download | lt::torrent_flags::default_dont_download;

        lt::settings_pack settings;
        settings.set_str(lt::settings_pack::listen_interfaces, "0.0.0.0:0,[::]:0");
        settings.set_bool(lt::settings_pack::enable_upnp, false);
        settings.set_bool(lt::settings_pack::enable_natpmp, false);
        settings.set_bool(lt::settings_pack::enable_lsd, false);
        settings.set_bool(lt::settings_pack::announce_to_all_tiers, true);
        settings.set_bool(lt::settings_pack::announce_to_all_trackers, true);
        settings.set_bool(lt::settings_pack::ssrf_mitigation, true);
        settings.set_int(lt::settings_pack::connections_limit, 65);
        settings.set_int(lt::settings_pack::upload_rate_limit, 512 * 1024);
        settings.set_int(lt::settings_pack::alert_mask, 0);
        // Keep the threaded disk backend and use bounded pread/pwrite I/O on tvOS.
        settings.set_int(lt::settings_pack::mmap_file_size_cutoff, std::numeric_limits<int>::max());
        settings.set_int(lt::settings_pack::disk_write_mode, lt::settings_pack::always_pwrite);

        auto session = std::make_unique<CTSession>(std::move(settings));
        session->handle = session->engine.add_torrent(std::move(params), error);
        if (error) return nullptr;
        return session.release();
    } catch (...) {
        return nullptr;
    }
}

void ct_close(CTSession *s) { delete s; }

bool ct_offer_metadata(CTSession *s, const void *metadata, int32_t size) {
    try {
        if (!metadata || size <= 0) return false;
        auto torrent = lt::load_torrent_buffer({static_cast<const char *>(metadata), size});
        auto expected = s->handle.info_hashes();
        if (!torrent.ti || (expected.has_v1() && expected.v1 != torrent.ti->info_hashes().v1)
            || (expected.has_v2() && expected.v2 != torrent.ti->info_hashes().v2)) return false;
        if (!s->handle.set_metadata(torrent.ti->info_section())) return false;
        for (const auto &tracker : torrent.trackers) {
            if (tracker.compare(0, 6, "udp://") == 0 || tracker.compare(0, 7, "http://") == 0)
                s->handle.add_tracker(lt::announce_entry(tracker));
        }
        return true;
    } catch (...) { return false; }
}

int32_t ct_export_metadata(CTSession *s, void *output, int32_t capacity) {
    try {
        if (!s->hasMetadata() || !output || capacity <= 0) return 0;
        lt::add_torrent_params params;
        params.ti = std::make_shared<lt::torrent_info>(*s->info);
        auto bytes = lt::write_torrent_file_buf(params, lt::write_flags::allow_missing_piece_layer | lt::write_flags::no_http_seeds);
        if (bytes.empty() || bytes.size() > static_cast<size_t>(capacity)) return 0;
        std::memcpy(output, bytes.data(), bytes.size());
        return static_cast<int32_t>(bytes.size());
    } catch (...) { return 0; }
}

int32_t ct_file_count(CTSession *s) {
    return s->hasMetadata() ? s->info->num_files() : 0;
}

int64_t ct_file_size(CTSession *s, int32_t file) {
    return s->hasFile(file) ? s->info->files().file_size(lt::file_index_t(file)) : 0;
}

int64_t ct_file_offset(CTSession *s, int32_t file) {
    return s->hasFile(file) ? s->info->files().file_offset(lt::file_index_t(file)) : 0;
}

bool ct_file_is_padding(CTSession *s, int32_t file) {
    return s->hasFile(file) && s->info->files().pad_file_at(lt::file_index_t(file));
}

bool ct_file_path(CTSession *s, int32_t file, char *output, int32_t capacity) {
    if (!s->hasFile(file) || capacity <= 0) return false;
    auto path = s->info->files().file_path(lt::file_index_t(file));
    if (path.size() >= static_cast<size_t>(capacity)) return false;
    std::memcpy(output, path.c_str(), path.size() + 1);
    return true;
}

int32_t ct_piece_length(CTSession *s) {
    return s->hasMetadata() ? s->info->piece_length() : 0;
}

int32_t ct_piece_size(CTSession *s, int32_t piece) {
    if (!s->hasMetadata() || piece < 0 || piece >= s->info->num_pieces()) return 0;
    return s->info->piece_size(lt::piece_index_t(piece));
}

bool ct_select(CTSession *s, int32_t file) {
    if (!s->hasFile(file) || ct_file_is_padding(s, file) || ct_file_size(s, file) <= 0) return false;
    std::vector<lt::download_priority_t> priorities(s->info->num_files(), lt::dont_download);
    priorities[file] = lt::low_priority;
    s->handle.prioritize_files(std::move(priorities));
    s->selected = file;
    s->lastPriority = -1;
    return true;
}

void ct_prioritize(CTSession *s, int64_t offset, int64_t length) {
    if (s->selected < 0 || length <= 0) return;
    auto size = ct_file_size(s, s->selected);
    if (offset < 0 || offset >= size) return;
    auto start = ct_file_offset(s, s->selected);
    auto first = static_cast<int>((start + offset) / s->info->piece_length());
    auto last = static_cast<int>((start + offset + std::min(length, size - offset) - 1) / s->info->piece_length());
    if (first == s->lastPriority) return;
    s->lastPriority = first;
    for (int piece = first; piece <= std::min(last, first + 31); ++piece) {
        s->handle.set_piece_deadline(lt::piece_index_t(piece), (piece - first) * 100);
    }
}

CTStatus ct_status(CTSession *s) {
    s->pollReads();
    auto state = s->handle.status(lt::torrent_handle::query_pieces);
    CTStatus result{0, 0, state.all_time_download, state.num_peers, state.download_payload_rate, int(state.errc.value())};
    if (s->selected < 0) return result;
    auto offset = ct_file_offset(s, s->selected);
    auto end = offset + ct_file_size(s, s->selected);
    auto length = s->info->piece_length();
    bool contiguous = true;
    for (int piece = static_cast<int>(offset / length); piece <= (end - 1) / length; ++piece) {
        bool has = piece < state.pieces.size() && state.pieces[lt::piece_index_t(piece)];
        if (!has) {
            contiguous = false;
            continue;
        }
        auto begin = std::max(offset, int64_t(piece) * length);
        auto finish = std::min(end, (int64_t(piece) + 1) * length);
        result.verified += finish - begin;
        if (contiguous) result.contiguous += finish - begin;
    }
    return result;
}

int32_t ct_error_message(CTSession *s, char *output, int32_t capacity) {
    if (!s || !output || capacity <= 1) return 0;
    const auto error = s->handle.status().errc;
    if (!error) return 0;
    const auto text = std::string(error.category().name()) + ":" + std::to_string(error.value()) + " " + error.message();
    const auto size = std::min(text.size(), static_cast<size_t>(capacity - 1));
    std::memcpy(output, text.data(), size);
    output[size] = '\0';
    return static_cast<int32_t>(size);
}

int32_t ct_read(CTSession *s, int64_t offset, void *output, int32_t capacity) {
    if (s->selected < 0 || capacity <= 0 || offset < 0 || offset >= ct_file_size(s, s->selected)) return -1;
    s->pollReads();
    auto global = offset + ct_file_offset(s, s->selected);
    auto length = s->info->piece_length();
    auto piece = static_cast<int>(global / length);
    auto index = lt::piece_index_t(piece);
    auto ready = s->ready.find(piece);
    if (ready == s->ready.end()) {
        if (s->handle.have_piece(index) && s->pending.insert(piece).second) s->handle.read_piece(index);
        return 0;
    }
    auto within = global % length;
    auto count = std::min({int64_t(capacity), int64_t(ready->second.size()) - within, ct_file_size(s, s->selected) - offset});
    if (count <= 0) return -1;
    std::memcpy(output, ready->second.data() + within, static_cast<size_t>(count));
    return static_cast<int32_t>(count);
}

bool ct_supply_piece(CTSession *s, int32_t piece, const void *data, int32_t size) {
    if (size <= 0 || size != ct_piece_size(s, piece)) return false;
    auto bytes = static_cast<const char *>(data);
    s->handle.add_piece(lt::piece_index_t(piece), std::vector<char>(bytes, bytes + size));
    return true;
}
