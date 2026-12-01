import Foundation
import Combine

@MainActor
final class TasteStore: ObservableObject {
    @Published private(set) var profile: TasteProfile {
        didSet { save() }
    }

    @Published private(set) var history: [WatchRecord]


    init() {
        history = UserDefaults.standard.data(forKey: "watchHistory")
            .flatMap { try? JSONDecoder().decode([WatchRecord].self, from: $0) } ?? []

        if let data = UserDefaults.standard.data(forKey: "tasteProfile"),
           let stored = try? JSONDecoder().decode(TasteProfile.self, from: data) {
            profile = stored
        } else {
            profile = TasteProfile()
        }
    }

    func isFavorite(_ media: MediaItem) -> Bool {
        profile.favoriteIDs.contains(media.id)
    }

    func isWatched(_ media: MediaItem) -> Bool {
        profile.watchedIDs.contains(media.id)
    }

    func isDisliked(_ media: MediaItem) -> Bool {
        profile.dislikedIDs.contains(media.id)
    }

    func toggleFavorite(_ media: MediaItem) {
        if isFavorite(media) {
            profile.favoriteItems.removeAll { $0.id == media.id }
        } else {
            profile.favoriteItems.insert(media, at: 0)
            profile.dislikedIDs.remove(media.id)
        }
    }

    func toggleWatched(_ media: MediaItem) {
        if isWatched(media) {
            profile.watchedItems.removeAll { $0.id == media.id }
        } else {
            profile.watchedItems.insert(media, at: 0)
        }
    }

    func toggleDisliked(_ media: MediaItem) {
        if !profile.dislikedIDs.insert(media.id).inserted {
            profile.dislikedIDs.remove(media.id)
        } else {
            profile.favoriteItems.removeAll { $0.id == media.id }
        }
    }

    func setPreferred(_ genre: Int, enabled: Bool) {
        if enabled {
            profile.preferredGenres.insert(genre)
            profile.excludedGenres.remove(genre)
        } else {
            profile.preferredGenres.remove(genre)
        }
    }

    func setExcluded(_ genre: Int, enabled: Bool) {
        if enabled {
            profile.excludedGenres.insert(genre)
            profile.preferredGenres.remove(genre)
        } else {
            profile.excludedGenres.remove(genre)
        }
    }

    func setDescription(_ value: String) {
        profile.description = value
    }

    func setHideWatched(_ value: Bool) {
        profile.hideWatched = value
    }

    func record(for media: MediaItem, season: Int?, episode: Int?) -> WatchRecord? {
        let id = WatchRecord.id(for: media, season: season, episode: episode)
        return history.first { $0.id == id }
    }

    func savePlayback(media: MediaItem, season: Int?, episode: Int?, episodeTitle: String?, sourceID: String,
                      position: Double, duration: Double, completed: Bool) {
        guard position.isFinite, position >= 5 || completed else { return }
        let safeDuration = duration.isFinite && duration > 0 ? duration : 0
        let record = WatchRecord(media: media, season: season, episode: episode, episodeTitle: episodeTitle,
                                 sourceID: sourceID, position: min(position, safeDuration > 0 ? safeDuration : position),
                                 duration: safeDuration, updatedAt: Date(), completed: completed)
        var updated = history.filter { $0.id != record.id }
        updated.insert(record, at: 0)
        persistHistory(Array(updated.prefix(250)))
        if completed && media.kind == .movie && !isWatched(media) { toggleWatched(media) }
    }

    func exportHistory() throws -> URL {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let destination = URL.cachesDirectory.appendingPathComponent("cinemazz-Historial.json")
        try encoder.encode(history).write(to: destination, options: .atomic)
        return destination
    }

    var recommendationProfile: TasteProfile {
        var output = profile
        var seen = Set<String>()
        output.recentlyPlayed = history.filter { seen.insert($0.media.id).inserted }.prefix(24).map(\.media)
        return output
    }

    private func persistHistory(_ updated: [WatchRecord]) {
        let encoder = JSONEncoder()
        var records = updated
        while let data = try? encoder.encode(records) {
            if data.count <= 180_000 {
                UserDefaults.standard.set(data, forKey: "watchHistory")
                history = records
                return
            }
            records.removeLast()
        }
    }

    private func save() {
        var stored = profile
        stored.recentlyPlayed = nil
        stored.description = String(stored.description.prefix(1_000))
        stored.dislikedIDs = Set(stored.dislikedIDs.sorted().prefix(2_500))
        stored.favoriteItems = Array(stored.favoriteItems.prefix(150))
        stored.watchedItems = Array(stored.watchedItems.prefix(150))
        let encoder = JSONEncoder()
        while let data = try? encoder.encode(stored) {
            if data.count <= 200_000 {
                UserDefaults.standard.set(data, forKey: "tasteProfile")
                return
            }
            if stored.watchedItems.count >= stored.favoriteItems.count, !stored.watchedItems.isEmpty {
                stored.watchedItems.removeLast()
            } else if !stored.favoriteItems.isEmpty {
                stored.favoriteItems.removeLast()
            } else {
                return
            }
        }
    }
}
