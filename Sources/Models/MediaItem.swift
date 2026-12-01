import CryptoKit
import Foundation

struct MediaItem: Identifiable, Codable, Hashable, Sendable {
    enum Kind: String, Codable, Sendable {
        case movie
        case series

        var tmdbPath: String {
            self == .movie ? "movie" : "tv"
        }
    }

    let tmdbID: Int
    let kind: Kind
    let title: String
    let overview: String
    let posterPath: String?
    let backdropPath: String?
    let releaseDate: String?
    let genreIDs: [Int]
    let rating: Double
    let demoURL: String?
    var imdbID: String?
    var posterAddress: URL?
    var backdropAddress: URL?
    var addonManifest: URL?
    var addonID: String?
    var externalID: String?

    var id: String { "\(kind.rawValue)-\(tmdbID)" }

    var catalogIdentity: String { imdbID.map { "\(kind.rawValue):\($0)" } ?? id }

    static func syntheticID(for reference: String) -> Int {
        let digest = SHA256.hash(data: Data(reference.utf8))
        let value = digest.prefix(7).reduce(0) { ($0 << 8) | Int($1) }
        return -(value + 100)
    }
    var year: String { String((releaseDate ?? "").prefix(4)) }

    var posterURL: URL? {
        posterAddress ?? imageURL(for: posterPath, size: "w500")
    }

    var backdropURL: URL? {
        backdropAddress ?? imageURL(for: backdropPath, size: "w1280")
    }

    private func imageURL(for path: String?, size: String) -> URL? {
        guard let path, !path.isEmpty else { return nil }
        return URL(string: "https://image.tmdb.org/t/p/\(size)\(path)")
    }
}

struct MediaSection: Identifiable, Codable, Sendable {
    let id: String
    let title: String
    let items: [MediaItem]
}

struct MediaDetails: Sendable {
    let media: MediaItem
    let imdbID: String?
    let seasons: [TVSeason]
    var episodes: [Int: [TVEpisode]]?
    var sources: [StreamSource]?
    var episodeSources: [Int: [StreamSource]]?
}

struct ProductionID: Sendable, Equatable {
    let imdb: String
    let season: Int?
    let episode: Int?

    init?(_ imdb: String?, kind: MediaItem.Kind, season: Int?, episode: Int?) {
        guard let imdb = Self.normalizedIMDb(imdb) else { return nil }
        if kind == .series {
            guard let season, let episode, season >= 0, episode > 0 else { return nil }
            self.season = season
            self.episode = episode
        } else {
            self.season = nil
            self.episode = nil
        }
        self.imdb = imdb
    }

    var videoID: String {
        if let season, let episode { return "\(imdb):\(season):\(episode)" }
        return imdb
    }

    static func normalizedIMDb(_ value: String?) -> String? {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              value.hasPrefix("tt"), (7...12).contains(value.count),
              value.dropFirst(2).utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
        return value
    }
}

struct TVSeason: Identifiable, Decodable, Hashable, Sendable {
    let id: Int
    let name: String
    let seasonNumber: Int
    let episodeCount: Int

    enum CodingKeys: String, CodingKey {
        case id, name
        case seasonNumber = "season_number"
        case episodeCount = "episode_count"
    }
}

struct TVEpisode: Identifiable, Decodable, Hashable, Sendable {
    let id: Int
    let name: String
    let episodeNumber: Int
    let overview: String?
    let stillPath: String?
    var videoID: String?

    enum CodingKeys: String, CodingKey {
        case id, name, overview, videoID
        case episodeNumber = "episode_number"
        case stillPath = "still_path"
    }
}

extension MediaItem {
    static let sample = MediaItem(
        tmdbID: -1,
        kind: .movie,
        title: "Big Buck Bunny",
        overview: "Un conejo pacífico se enfrenta a tres animales que se dedican a arruinarle el día. Cortometraje abierto de Blender Studio.",
        posterPath: nil,
        backdropPath: nil,
        releaseDate: "2008-01-01",
        genreIDs: [16, 35],
        rating: 8.0,
        demoURL: "https://storage.googleapis.com/gtv-videos-bucket/sample/BigBuckBunny.mp4",
        imdbID: "tt1254207"
    )
}
