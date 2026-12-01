import Foundation

struct PopcornService: Sendable {
    static let defaultAddress = "https://fusme.link"
    private let network = NetworkClient()
    private let base: URL

    init(address: String) {
        let custom = URL(string: address.trimmingCharacters(in: .whitespacesAndNewlines))
        base = custom.flatMap { $0.scheme == "https" && $0.host != nil ? $0 : nil } ?? URL(string: Self.defaultAddress)!
    }

    func home() async throws -> [MediaSection] {
        async let movies = listing(.movie)
        async let shows = listing(.series)
        let sections = await [movies, shows]
        let available = sections.compactMap { try? $0.get() }
        guard !available.isEmpty else { throw NetworkError.invalidResponse }
        return available
    }

    func search(_ query: String) async throws -> [MediaItem] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return [] }
        async let movies = listing(.movie, query: term)
        async let shows = listing(.series, query: term)
        let sections = await [movies, shows]
        let available = sections.compactMap { try? $0.get() }
        guard !available.isEmpty else { throw NetworkError.invalidResponse }
        let results = available.flatMap(\.items)
        let includeSample = "Big Buck Bunny".localizedCaseInsensitiveContains(term)
        return includeSample ? [.sample] + results.filter { $0.imdbID != "tt1254207" } : results
    }

    func recentMovies() async -> [MediaItem] {
        (try? await listing(.movie, recent: true).get().items) ?? []
    }

    func details(for media: MediaItem, imdbID: String) async throws -> MediaDetails {
        let path = media.kind == .movie ? "movie" : "show"
        let value: Entry = try await network.get(from: base.appendingPathComponent(path).appendingPathComponent(imdbID))
        let episodes = (value.episodes ?? []).filter { $0.season > 0 && $0.episode > 0 && $0.episode < 10_000 && $0.season < 10_000 }
        let unique = Dictionary(episodes.map { ($0.key, $0) }, uniquingKeysWith: { $0.links.isEmpty ? $1 : $0 }).values
        let grouped = Dictionary(grouping: unique, by: \.season)
        let seasons = grouped.keys.sorted().map { season in
            TVSeason(id: season, name: "Temporada \(season)", seasonNumber: season, episodeCount: grouped[season]?.count ?? 0)
        }
        return MediaDetails(
            media: value.media(for: media.kind),
            imdbID: imdbID,
            seasons: seasons,
            episodes: grouped.mapValues { $0.sorted { $0.episode < $1.episode }.map(\.mediaEpisode) },
            sources: value.movieSources,
            episodeSources: Dictionary(grouping: episodes, by: \.key).mapValues { $0.flatMap(\.links) }
        )
    }

    private func listing(_ kind: MediaItem.Kind, query: String? = nil, recent: Bool = false) async -> Result<MediaSection, Error> {
        do {
            let resource = kind == .movie ? "movies" : "shows"
            var url = URLComponents(url: base.appendingPathComponent(resource).appendingPathComponent("1"), resolvingAgainstBaseURL: false)
            if let query { url?.queryItems = [URLQueryItem(name: "keywords", value: query)] }
            if recent { url?.queryItems = [URLQueryItem(name: "sort", value: "released"), URLQueryItem(name: "order", value: "-1")] }
            guard let endpoint = url?.url else { throw NetworkError.invalidURL }
            let records: [Entry] = try await network.get(from: endpoint)
            let items = records.filter { $0.imdbID.hasPrefix("tt") }.map { $0.media(for: kind) }
            var seen = Set<String>()
            return .success(MediaSection(id: resource, title: kind == .movie ? "Películas" : "Series",
                                         items: items.filter { seen.insert($0.id).inserted }))
        } catch {
            return .failure(error)
        }
    }
}

private struct Entry: Decodable {
    let imdbID: String
    let tmdbID: Int?
    let title: String
    let year: String?
    let synopsis: String?
    let released: Double?
    let genres: [String]?
    let images: Pictures?
    let rating: Rating?
    let torrents: [String: [String: Link]]?
    let episodes: [Episode]?

    enum CodingKeys: String, CodingKey {
        case imdbID = "imdb_id"
        case tmdbID = "tmdb_id"
        case title, year, synopsis, released, genres, images, rating, torrents, episodes
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        imdbID = (try? values.decode(String.self, forKey: .imdbID)) ?? ""
        tmdbID = (try? values.decode(Int.self, forKey: .tmdbID))
            ?? (try? values.decode(String.self, forKey: .tmdbID)).flatMap(Int.init)
        title = (try? values.decode(String.self, forKey: .title)) ?? "Sin título"
        year = (try? values.decode(String.self, forKey: .year))
            ?? (try? values.decode(Int.self, forKey: .year)).map(String.init)
        synopsis = try? values.decode(String.self, forKey: .synopsis)
        released = try? values.decode(Double.self, forKey: .released)
        genres = try? values.decode([String].self, forKey: .genres)
        images = try? values.decode(Pictures.self, forKey: .images)
        rating = try? values.decode(Rating.self, forKey: .rating)
        torrents = try? values.decode([String: [String: Link]].self, forKey: .torrents)
        episodes = try? values.decode([Episode].self, forKey: .episodes)
    }

    func media(for kind: MediaItem.Kind) -> MediaItem {
        let identifier = tmdbID.flatMap { $0 > 0 ? $0 : nil } ?? -(Int(imdbID.dropFirst(2)) ?? 0) - 100
        return MediaItem(tmdbID: identifier, kind: kind, title: title, overview: synopsis ?? "", posterPath: nil,
                         backdropPath: nil, releaseDate: released.flatMap { $0 > 0 ? ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: $0)) : nil } ?? year, genreIDs: (genres ?? []).compactMap(MediaGenres.popcornID),
                         rating: (rating?.percentage ?? 0) / 10, demoURL: nil, imdbID: imdbID,
                         posterAddress: picturesURL(images?.poster), backdropAddress: picturesURL(images?.fanart))
    }

    var movieSources: [StreamSource] {
        (torrents ?? [:]).sorted { $0.key < $1.key }.flatMap { language, versions in
            sources(versions, language: language)
        }
    }

    private func picturesURL(_ text: String?) -> URL? {
        guard let text, var components = URLComponents(string: text), components.host != nil else { return nil }
        if components.scheme == "http" { components.scheme = "https" }
        return components.scheme == "https" ? components.url : nil
    }
}

private struct Pictures: Decodable {
    let poster: String?
    let fanart: String?
}

private struct Rating: Decodable {
    let percentage: Double?
}

private struct Link: Decodable {
    let url: String?
    let title: String?
    let provider: String?
    let quality: String?
    let seed: Int?
    let seeds: Int?
    let filesize: String?
    let size: Int64?

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        url = try? values.decode(String.self, forKey: .url)
        title = try? values.decode(String.self, forKey: .title)
        provider = try? values.decode(String.self, forKey: .provider)
        quality = try? values.decode(String.self, forKey: .quality)
        seed = try? values.decode(Int.self, forKey: .seed)
        seeds = try? values.decode(Int.self, forKey: .seeds)
        filesize = try? values.decode(String.self, forKey: .filesize)
        size = (try? values.decode(Int64.self, forKey: .size)) ?? (try? values.decode(String.self, forKey: .size)).flatMap(Int64.init)
    }

    enum CodingKeys: String, CodingKey { case url, title, provider, quality, seed, seeds, filesize, size }
}

private struct Episode: Decodable {
    let season: Int
    let episode: Int
    let title: String?
    let overview: String?
    let torrents: [String: Link]?

    var key: Int { season * 10_000 + episode }
    var mediaEpisode: TVEpisode {
        TVEpisode(id: key, name: title.flatMap { $0.isEmpty ? nil : $0 } ?? "Episodio \(episode)",
                  episodeNumber: episode, overview: overview, stillPath: nil)
    }

    var links: [StreamSource] { sources(torrents ?? [:], language: nil) }

    enum CodingKeys: String, CodingKey { case season, episode, title, overview, torrents }

    init(from decoder: Decoder) throws {
        let data = try decoder.container(keyedBy: CodingKeys.self)
        season = (try? data.decode(Int.self, forKey: .season)) ?? 0
        episode = (try? data.decode(Int.self, forKey: .episode)) ?? 0
        title = try? data.decode(String.self, forKey: .title)
        overview = try? data.decode(String.self, forKey: .overview)
        torrents = try? data.decode([String: Link].self, forKey: .torrents)
    }
}

private func sources(_ versions: [String: Link], language: String?) -> [StreamSource] {
    versions.sorted { ($0.value.seed ?? $0.value.seeds ?? 0, $0.key) > ($1.value.seed ?? $1.value.seeds ?? 0, $1.key) }
        .compactMap { quality, entry in
            guard let url = entry.url.flatMap({ URL(string: $0.replacingOccurrences(of: "&amp;", with: "&")) }) else { return nil }
            let attributes = [language?.uppercased(), entry.filesize, (entry.seed ?? entry.seeds).map { "\($0) semillas" }]
                .compactMap { $0 }.joined(separator: " · ")
            let display = entry.quality.flatMap { $0 == "0" ? nil : $0 } ?? (quality == "0" ? "Fuente original" : quality)
            let source = StreamSource(id: StreamSource.legacyIdentifier(for: url), name: "\(display) · \(entry.provider ?? "Popcorn Time")",
                                      description: [attributes, entry.title ?? ""].filter { !$0.isEmpty }.joined(separator: " · "), url: url,
                                      release: ReleaseInfo(name: entry.title, quality: display, bytes: entry.size,
                                                           seeders: entry.seed ?? entry.seeds,
                                                           audio: ReleaseInfo.languages(in: entry.title ?? "", advertised: language)))
            return source.isPlayable ? source : nil
        }
}
