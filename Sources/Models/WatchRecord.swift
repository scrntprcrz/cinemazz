import Foundation

struct WatchRecord: Identifiable, Codable, Hashable {
    let media: MediaItem
    let season: Int?
    let episode: Int?
    let episodeTitle: String?
    let sourceID: String
    let position: Double
    let duration: Double
    let updatedAt: Date
    let completed: Bool

    var id: String { Self.id(for: media, season: season, episode: episode) }

    var detail: String {
        if let season, let episode {
            return "T\(season) · E\(episode)\(episodeTitle.map { " · \($0)" } ?? "")"
        }
        return media.year
    }

    static func id(for media: MediaItem, season: Int?, episode: Int?) -> String {
        "\(media.id):\(season ?? 0):\(episode ?? 0)"
    }

    static func timestamp(_ raw: Double) -> String {
        let seconds = raw.isFinite ? Int(max(0, min(raw, 360_000))) : 0
        if seconds >= 3600 { return String(format: "%d:%02d:%02d", seconds / 3600, (seconds / 60) % 60, seconds % 60) }
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}
