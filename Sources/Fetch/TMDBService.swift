import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

struct TMDBService: Sendable {
    private let network = NetworkClient()

    func home(token: String) async throws -> [MediaSection] {
        guard !token.isEmpty else { throw NetworkError.missingTMDBToken }
        async let trendingMovies = page(path: "trending/movie/week", token: token, kind: .movie)
        async let trendingShows = page(path: "trending/tv/week", token: token, kind: .series)
        async let acclaimedMovies = page(path: "movie/top_rated", token: token, kind: .movie)
        async let popularShows = page(path: "tv/popular", token: token, kind: .series)
        let results = try await (trendingMovies, trendingShows, acclaimedMovies, popularShows)
        return [
            MediaSection(id: "trending-movies", title: "Películas en tendencia", items: results.0),
            MediaSection(id: "trending-series", title: "Series en tendencia", items: results.1),
            MediaSection(id: "acclaimed", title: "Películas mejor valoradas", items: results.2),
            MediaSection(id: "popular-shows", title: "Series populares", items: results.3)
        ]
    }

    func search(query: String, token: String) async throws -> [MediaItem] {
        guard !token.isEmpty else { throw NetworkError.missingTMDBToken }
        guard !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [] }
        let url = try endpoint(path: "search/multi", params: ["query": query, "include_adult": "false"])
        let results: TMDBPage = try await network.get(from: url, bearerToken: token)
        return results.results.compactMap { result in
            guard let type = result.mediaType,
                  let kind = MediaItem.Kind(rawValue: type == "tv" ? "series" : type),
                  result.name != nil || result.title != nil else { return nil }
            return result.media(kind: kind)
        }
    }

    func recentMovies(window: ReleaseWindow, token: String) async -> [MediaItem] {
        guard !token.isEmpty, let first = window.days.last, let last = window.days.first,
              let url = try? endpoint(path: "discover/movie", params: [
                "primary_release_date.gte": first, "primary_release_date.lte": last,
                "sort_by": "primary_release_date.desc", "include_adult": "false"
              ]), let page: TMDBPage = try? await network.get(from: url, bearerToken: token) else { return [] }
        return page.results.map { $0.media(kind: .movie) }
    }

    func details(for media: MediaItem, token: String) async throws -> MediaDetails {
        if media.demoURL != nil { return MediaDetails(media: media, imdbID: nil, seasons: []) }
        guard !token.isEmpty else { throw NetworkError.missingTMDBToken }
        let url = try endpoint(path: "\(media.kind.tmdbPath)/\(media.tmdbID)", params: ["append_to_response": "external_ids"])
        let result: TMDBDetail = try await network.get(from: url, bearerToken: token)
        return MediaDetails(media: media, imdbID: result.externalIDs?.imdbID, seasons: (result.seasons ?? []).filter { $0.seasonNumber > 0 })
    }

    func episodes(for media: MediaItem, season: Int, token: String) async throws -> [TVEpisode] {
        let url = try endpoint(path: "tv/\(media.tmdbID)/season/\(season)")
        let result: TMDBSeasonResponse = try await network.get(from: url, bearerToken: token)
        return result.episodes
    }

    private func page(path: String, token: String, kind: MediaItem.Kind) async throws -> [MediaItem] {
        let url = try endpoint(path: path)
        let result: TMDBPage = try await network.get(from: url, bearerToken: token)
        return result.results.filter { $0.title != nil || $0.name != nil }.map { $0.media(kind: kind) }
    }

    private func endpoint(path: String, params: [String: String] = [:]) throws -> URL {
        var parts = URLComponents(string: "https://api.themoviedb.org/3/\(path)")
        parts?.queryItems = (["language": "es-ES"] .merging(params) { _, new in new })
            .sorted { $0.key < $1.key }
            .map { URLQueryItem(name: $0.key, value: $0.value) }
        guard let url = parts?.url else { throw NetworkError.invalidURL }
        return url
    }
}

private struct TMDBPage: Decodable {
    let results: [TMDBResult]
}

private struct TMDBResult: Decodable {
    let id: Int
    let title: String?
    let name: String?
    let overview: String?
    let posterPath: String?
    let backdropPath: String?
    let releaseDate: String?
    let firstAirDate: String?
    let genreIDs: [Int]?
    let voteAverage: Double?
    let mediaType: String?

    enum CodingKeys: String, CodingKey {
        case id, title, name, overview
        case posterPath = "poster_path"
        case backdropPath = "backdrop_path"
        case releaseDate = "release_date"
        case firstAirDate = "first_air_date"
        case genreIDs = "genre_ids"
        case voteAverage = "vote_average"
        case mediaType = "media_type"
    }

    func media(kind: MediaItem.Kind) -> MediaItem {
        MediaItem(
            tmdbID: id,
            kind: kind,
            title: title ?? name ?? "Sin título",
            overview: overview ?? "",
            posterPath: posterPath,
            backdropPath: backdropPath,
            releaseDate: releaseDate ?? firstAirDate,
            genreIDs: genreIDs ?? [],
            rating: voteAverage ?? 0,
            demoURL: nil
        )
    }
}

private struct TMDBDetail: Decodable {
    let externalIDs: ExternalIDs?
    let seasons: [TVSeason]?

    enum CodingKeys: String, CodingKey {
        case externalIDs = "external_ids"
        case seasons
    }
}

private struct ExternalIDs: Decodable {
    let imdbID: String?

    enum CodingKeys: String, CodingKey {
        case imdbID = "imdb_id"
    }
}

private struct TMDBSeasonResponse: Decodable {
    let episodes: [TVEpisode]
}
