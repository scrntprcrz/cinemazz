import CryptoKit
import Foundation

struct StreamSource: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let description: String
    let url: URL?
    var fileIndex: Int32?
    var release: ReleaseInfo?
    var providedSubtitles: [SubtitleCandidate]?
    var providers: [String] = []

    var isTorrent: Bool { url?.scheme == "magnet" }
    var connectionIdentity: String { url.map(Self.identifier(for:)) ?? id }
    var isPlayable: Bool {
        guard let url else { return false }
        if url.scheme == "https" { return url.host != nil }
        return Self.isValidMagnet(url)
    }

    static func isValidMagnet(_ url: URL) -> Bool { torrentHash(in: url) != nil }

    static func torrentHash(in url: URL) -> String? {
        guard url.scheme == "magnet",
              let values = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else { return nil }
        for item in values where item.name == "xt" {
            guard let token = item.value?.lowercased() else { continue }
            if token.hasPrefix("urn:btih:"), let result = hexHash(String(token.dropFirst(9))) { return result }
            if token.hasPrefix("urn:btmh:1220") {
                let hash = String(token.dropFirst(13))
                if hash.count == 64 && hash.allSatisfy(\.isHexDigit) { return "btmh:" + hash }
            }
        }
        return nil
    }

    private static func hexHash(_ raw: String) -> String? {
        if raw.count == 40 && raw.allSatisfy(\.isHexDigit) { return raw.lowercased() }
        guard raw.count == 32 else { return nil }
        let alphabet = Array("abcdefghijklmnopqrstuvwxyz234567")
        var bits = 0, accumulator = 0
        var result = ""
        for character in raw.lowercased() {
            guard let value = alphabet.firstIndex(of: character) else { return nil }
            accumulator = (accumulator << 5) | value
            bits += 5
            if bits >= 8 {
                bits -= 8
                result += String(format: "%02x", accumulator >> bits)
                accumulator &= (1 << bits) - 1
            }
        }
        return result
    }

    static func identifier(for url: URL) -> String {
        if let hash = torrentHash(in: url) { return hash }
        return legacyIdentifier(for: url)
    }

    static func legacyIdentifier(for url: URL) -> String {
        SHA256.hash(data: Data(url.absoluteString.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    static func magnet(hash: String, label: String? = nil, trackers: [String] = [], peers: [String] = [], metadata: URL? = nil) -> URL? {
        guard let hash = hexHash(hash) else { return nil }
        var parts = URLComponents()
        parts.scheme = "magnet"
        parts.queryItems = [URLQueryItem(name: "xt", value: "urn:btih:\(hash)")]
        if let label { parts.queryItems?.append(URLQueryItem(name: "dn", value: label)) }
        let selected = trackers.isEmpty ? Self.trackers : trackers
        parts.queryItems?.append(contentsOf: selected.map { URLQueryItem(name: "tr", value: $0) })
        parts.queryItems?.append(contentsOf: peers.filter { $0.contains(":") }.map { URLQueryItem(name: "x.pe", value: $0) })
        if let metadata, metadata.scheme == "https", metadata.host != nil {
            parts.queryItems?.append(URLQueryItem(name: "xs", value: metadata.absoluteString))
        }
        return parts.url
    }

    static let trackers = [
        "udp://tracker.opentrackr.org:1337/announce", "udp://open.stealth.si:80/announce",
        "udp://tracker.torrent.eu.org:451/announce", "udp://tracker.openbittorrent.com:6969/announce"
    ]
}

struct StreamSourceService: Sendable {
    static func fallbackSources(after source: StreamSource, among sources: [StreamSource], failed: Set<String>) -> [StreamSource] {
        let start = sources.firstIndex(where: { $0.id == source.id })
        let ordered: [StreamSource]
        if let start {
            ordered = Array(sources.dropFirst(start + 1)) + Array(sources.prefix(start))
        } else { ordered = sources }
        var seen = failed
        seen.insert(source.connectionIdentity)
        return ordered.filter { $0.isPlayable && seen.insert($0.connectionIdentity).inserted }
    }

    func sources(imdbID: String, kind: MediaItem.Kind, episode: TVEpisode?, season: Int?, manifests: String,
                 originalManifest: URL? = nil, originalID: String? = nil) async -> [StreamSource] {
        var endpoints = Array(AddonEndpoint.list(manifests).prefix(8)).filter { $0 != AddonEndpoint.cinemeta }
        if let originalManifest, originalManifest != AddonEndpoint.cinemeta, !endpoints.contains(originalManifest) {
            endpoints.insert(originalManifest, at: 0)
        }
        let streamID = ProductionID(imdbID, kind: kind, season: season, episode: episode?.episodeNumber)?.videoID
        if streamID != nil {
            for builtin in [AddonEndpoint.torrentio, AddonEndpoint.magnetio] where !endpoints.contains(where: { $0.host == builtin.host }) {
                endpoints.append(builtin)
            }
        }
        return await withTaskGroup(of: (Int, [StreamSource]).self) { group in
            for (index, manifest) in endpoints.enumerated() {
                group.addTask {
                    let preferred = kind == .movie ? originalID : episode?.videoID
                    let chosen = manifest == originalManifest ? preferred ?? streamID : streamID
                    guard let id = chosen, !id.isEmpty,
                          let descriptor = try? await AddonManifestCache.shared.manifest(manifest),
                          descriptor.supports("stream", kind: kind, id: id),
                          let endpoint = AddonEndpoint.resource(manifest, ["stream", kind.rawValue, id]),
                          let response: StreamResponse = try? await NetworkClient().get(from: endpoint, timeout: 8) else { return (index, []) }
                    let streams = response.streams.compactMap { $0.source(provider: descriptor.name) }
                    Diagnostics.event("fuentes", "\(manifest.host ?? "addon") \(kind.rawValue) \(id) · \(streams.count)/\(response.streams.count) enlaces válidos")
                    return (index, streams)
                }
            }
            var result: [(Int, [StreamSource])] = []
            for await value in group { result.append(value) }
            return result.sorted { $0.0 < $1.0 }.flatMap(\.1)
        }
    }

    static func ordered(_ input: [StreamSource], preferences: LanguagePreferences, remembered: String? = nil) -> [StreamSource] {
        var values: [StreamSource] = []
        var indices: [String: Int] = [:]
        for source in input where source.isPlayable {
            let key = source.url.map(StreamSource.identifier(for:)) ?? source.id
            let exact = "\(key):\(source.fileIndex ?? -1)"
            if let index = indices[exact] {
                var keep = values[index]
                var release = keep.release ?? ReleaseInfo()
                if let other = source.release {
                    release.audio = Array(Set(release.audio + other.audio))
                    release.subtitles = Array(Set(release.subtitles + other.subtitles))
                    release.seeders = max(release.seeders ?? 0, other.seeders ?? 0)
                    release.quality = release.quality ?? other.quality
                    release.bytes = release.bytes ?? other.bytes
                    release.videoHash = release.videoHash ?? other.videoHash
                    release.filename = release.filename ?? other.filename
                    release.name = release.name ?? other.name
                }
                keep.release = release
                keep.providedSubtitles = (keep.providedSubtitles ?? []) + (source.providedSubtitles ?? [])
                let providers = keep.providers + source.providers.filter { !keep.providers.contains($0) }
                let url = mergeMagnets(keep.url, source.url) ?? keep.url
                values[index] = StreamSource(id: keep.id, name: keep.name, description: keep.description, url: url,
                                             fileIndex: keep.fileIndex, release: release, providedSubtitles: keep.providedSubtitles,
                                             providers: providers)
            } else {
                indices[exact] = values.count
                values.append(source)
            }
        }
        func languageRank(_ list: [MediaLanguage], _ order: [MediaLanguage]) -> Int {
            list.map { $0.rank(in: order) }.min() ?? 100
        }
        return values.enumerated().sorted {
            func order(_ index: Int, _ value: StreamSource) -> (Int, Int, Int, Int, Int) {
                (languageRank(value.release?.audio ?? [], preferences.audio),
                 languageRank(value.release?.subtitles ?? [], preferences.subtitles),
                 remembered == value.id ? 0 : 1, -max(0, value.release?.seeders ?? 0), index)
            }
            return order($0.offset, $0.element) < order($1.offset, $1.element)
        }.map(\.element)
    }

    private static func mergeMagnets(_ left: URL?, _ right: URL?) -> URL? {
        guard let left, let right, left.scheme == "magnet", right.scheme == "magnet",
              var first = URLComponents(url: left, resolvingAgainstBaseURL: false),
              let second = URLComponents(url: right, resolvingAgainstBaseURL: false) else { return nil }
        var picked = first.queryItems ?? []
        for item in second.queryItems ?? [] where ["tr", "ws", "xs", "as", "x.pe"].contains(item.name) && !picked.contains(item) {
            picked.append(item)
        }
        first.queryItems = picked
        return first.url
    }
}

private struct StreamResponse: Decodable { let streams: [StreamEntry] }

private struct StreamEntry: Decodable {
    let name: String?
    let title: String?
    let description: String?
    let url: String?
    let infoHash: String?
    let fileIdx: Int32?
    let sources: [String]?
    let behaviorHints: Hints?
    let subtitles: [SubtitleHint]?

    struct Hints: Decodable {
        let videoHash: String?
        let videoSize: Int64?
        let filename: String?
    }

    struct SubtitleHint: Decodable {
        let id: String?
        let url: URL?
        let lang: String?
    }

    func source(provider: String) -> StreamSource? {
        let trackers = (sources ?? []).filter { $0.hasPrefix("tracker:") }.map { String($0.dropFirst(8)) }
        let peers = (sources ?? []).filter { $0.hasPrefix("dht:") }.map { String($0.dropFirst(4)) }
        let magnet = infoHash.flatMap { StreamSource.magnet(hash: $0, label: behaviorHints?.filename, trackers: trackers, peers: peers) }
        guard let target = url.flatMap(URL.init(string:)) ?? magnet else { return nil }
        let label = title ?? description ?? name ?? ""
        let releaseName = behaviorHints?.filename ?? label.components(separatedBy: .newlines).first
        let seeders = label.range(of: #"(?<=[👤👥]\s)[0-9]+"#, options: .regularExpression).flatMap { Int(label[$0]) }
        let hints = ReleaseInfo.tracks(filename: releaseName, label: label)
        let release = ReleaseInfo(name: releaseName, quality: ReleaseInfo.resolution(in: "\(name ?? "") \(label)"), bytes: behaviorHints?.videoSize,
                                  seeders: seeders, audio: hints.audio,
                                  subtitles: Array(Set(hints.subtitles + (subtitles ?? []).compactMap { MediaLanguage.infer(code: $0.lang) })),
                                  videoHash: behaviorHints?.videoHash, filename: behaviorHints?.filename)
        let captions = (subtitles ?? []).compactMap { hint -> SubtitleCandidate? in
            guard let url = hint.url, url.scheme == "https", url.host != nil else { return nil }
            let language = MediaLanguage.infer(code: hint.lang)
            let label = language?.label ?? hint.lang?.uppercased() ?? "Idioma sin indicar"
            return SubtitleCandidate(id: provider + ":" + (hint.id ?? url.absoluteString), url: url,
                                     name: label, provider: provider, language: language, languageLabel: label, match: .release)
        }
        let result = StreamSource(id: StreamSource.legacyIdentifier(for: target) + "-\(fileIdx ?? -1)", name: (name ?? provider).components(separatedBy: .newlines).joined(separator: " · "),
                                  description: releaseName ?? description ?? provider, url: target, fileIndex: fileIdx, release: release,
                                  providedSubtitles: captions, providers: [provider])
        return result.isPlayable ? result : nil
    }
}
