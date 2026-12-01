import Foundation

/// Native adapters for the structured YTS, EZTV and Knaben transports used by Magnetio.
struct NativeVideoProviders: Sendable {
    private let network = NetworkClient()

    func ytsCatalog(query: String = "", year: Int? = nil) async -> [MediaItem] {
        await ytsMovies(query: query, year: year).compactMap(\.media)
    }

    func yts(_ imdb: String) async -> [StreamSource] {
        let movies = await ytsMovies(query: imdb).filter { $0.imdbCode == imdb }
        return movies.flatMap { movie in
            (movie.torrents ?? []).compactMap { torrent in
                guard let hash = torrent.hash else { return nil }
                let name = [movie.title, movie.year.map(String.init), torrent.type, torrent.quality].compactMap { $0 }.joined(separator: " ")
                return Self.source(provider: "YTS", title: name, hash: hash, metadata: torrent.url,
                                   bytes: torrent.sizeBytes, seeders: torrent.seeds)
            }
        }
    }

    private func ytsMovies(query: String = "", year: Int? = nil) async -> [YTSResponse.Movie] {
        for host in ["movies-api.accel.li", "yts.lt"] {
            var params = [URLQueryItem(name: "limit", value: "32"),
                          URLQueryItem(name: "sort_by", value: query.isEmpty ? "date_added" : "seeds")]
            if !query.isEmpty { params.append(URLQueryItem(name: "query_term", value: query)) }
            if let year { params.append(URLQueryItem(name: "year", value: String(year))) }
            guard let url = Self.url(host, "/api/v2/list_movies.json", params),
                  let response: YTSResponse = try? await network.get(from: url, timeout: 4),
                  response.status == "ok" else { continue }
            return (response.data?.movies ?? []).filter { year == nil || $0.year == year }
        }
        return []
    }

    func eztv(_ lookup: ProductionID) async -> [StreamSource] {
        guard let season = lookup.season, let episode = lookup.episode else { return [] }
        let imdb = String(lookup.imdb.dropFirst(2))
        guard let first = await eztvPage(imdb: imdb, page: 1) else { return [] }
        let pages = min(10, max(1, ((first.torrentsCount ?? 0) + 99) / 100))
        var entries = first.torrents ?? []
        if pages > 1 {
            await withTaskGroup(of: EZTVResponse?.self) { group in
                for page in 2...pages { group.addTask { await eztvPage(imdb: imdb, page: page) } }
                for await value in group { entries += value?.torrents ?? [] }
            }
        }
        return entries.compactMap { torrent in
            guard torrent.imdbID.flatMap(Int.init) == Int(imdb),
                  torrent.season.flatMap(Int.init) == season, torrent.episode.flatMap(Int.init) == episode,
                  let hash = torrent.hash, let title = torrent.filename ?? torrent.title else { return nil }
            return Self.source(provider: "EZTV", title: title, hash: hash, magnet: torrent.magnetURL,
                               bytes: torrent.sizeBytes.flatMap(Int64.init), seeders: torrent.seeds)
        }
    }

    private func eztvPage(imdb: String, page: Int) async -> EZTVResponse? {
        let params = [URLQueryItem(name: "imdb_id", value: imdb), URLQueryItem(name: "page", value: String(page)),
                      URLQueryItem(name: "limit", value: "100")]
        guard let url = Self.url("eztvx.to", "/api/get-torrents", params) else { return nil }
        return try? await network.get(from: url, timeout: 5)
    }

    func knaben(_ media: MediaItem, lookup: ProductionID) async -> [StreamSource] {
        let marker = lookup.season.flatMap { season in lookup.episode.map { String(format: "S%02dE%02d", season, $0) } }
        let term = [media.title, marker ?? (media.year.count == 4 ? media.year : nil)].compactMap { $0 }.joined(separator: " ")
        let request = KnabenRequest(query: term)
        guard let url = URL(string: "https://api.knaben.org/v1"),
              let response: KnabenResponse = try? await network.post(to: url, body: request) else { return [] }
        return (response.hits ?? []).compactMap { hit in
            guard let title = hit.title, Self.exactRelease(title, title: media.title, year: media.year, lookup: lookup),
                  hit.categoryId?.contains(where: { [1, 2, 5].contains($0 / 1_000_000) }) != false,
                  let hash = hit.hash ?? hit.magnetUrl.flatMap(StreamSource.torrentHash(in:)) else { return nil }
            let seeders = (hit.liveSeeders ?? 0) > 0 ? hit.liveSeeders : hit.seeders
            return Self.source(provider: "Knaben", title: title, hash: hash, magnet: hit.magnetUrl,
                               bytes: hit.bytes, seeders: seeders)
        }
    }

    static func exactRelease(_ release: String, title: String, year: String, lookup: ProductionID) -> Bool {
        func words(_ text: String) -> [String] {
            text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
                .split { !$0.isLetter && !$0.isNumber }.map(String.init)
        }
        let expected = words(title)
        guard !expected.isEmpty else { return false }
        if let season = lookup.season, let episode = lookup.episode {
            let marker = #"(?i)(?<![A-Za-z0-9])s0?\#(season)e0?\#(episode)(?![0-9])"#
            guard let range = release.range(of: marker, options: .regularExpression) else { return false }
            let prefix = words(String(release[..<range.lowerBound]))
            return prefix == expected || (year.count == 4 && prefix == expected + [year])
        }
        guard year.count == 4 else { return false }
        return Array(words(release).prefix(expected.count + 1)) == expected + [year]
    }

    private static func source(provider: String, title: String, hash: String, magnet: URL? = nil, metadata: URL? = nil,
                               bytes: Int64?, seeders: Int?) -> StreamSource? {
        let url = magnet.flatMap { StreamSource.isValidMagnet($0) ? $0 : nil }
            ?? StreamSource.magnet(hash: hash, label: title, metadata: metadata)
        guard let url else { return nil }
        let quality = ReleaseInfo.resolution(in: title)
        let tracks = ReleaseInfo.tracks(filename: title, label: title)
        return StreamSource(id: StreamSource.identifier(for: url), name: [provider, quality].compactMap { $0 }.joined(separator: " · "),
                            description: title, url: url, release: ReleaseInfo(name: title, quality: quality, bytes: bytes,
                                                                              seeders: seeders, audio: tracks.audio,
                                                                              subtitles: tracks.subtitles, filename: title),
                            providers: [provider])
    }

    static func url(_ host: String, _ path: String, _ params: [URLQueryItem]) -> URL? {
        var parts = URLComponents()
        parts.scheme = "https"
        parts.host = host
        parts.path = path
        parts.queryItems = params
        return parts.url
    }
}

private struct YTSResponse: Decodable {
    let status: String?
    let data: Page?
    struct Page: Decodable { let movies: [Movie]? }
    struct Movie: Decodable {
        let imdbCode: String?
        let title: String?
        let year: Int?
        let rating: Double?
        let genres: [String]?
        let summary: String?
        let mediumCoverImage: URL?
        let backgroundImage: URL?
        let torrents: [Torrent]?
        enum CodingKeys: String, CodingKey {
            case imdbCode = "imdb_code", mediumCoverImage = "medium_cover_image", backgroundImage = "background_image"
            case title, year, rating, genres, summary, torrents
        }

        var media: MediaItem? {
            guard let imdb = ProductionID.normalizedIMDb(imdbCode), let title, !title.isEmpty else { return nil }
            return MediaItem(tmdbID: MediaItem.syntheticID(for: imdb), kind: .movie, title: title, overview: summary ?? "",
                             posterPath: nil, backdropPath: nil, releaseDate: year.map(String.init),
                             genreIDs: (genres ?? []).compactMap(MediaGenres.popcornID), rating: rating ?? 0,
                             demoURL: nil, imdbID: imdb, posterAddress: mediumCoverImage, backdropAddress: backgroundImage)
        }
    }
    struct Torrent: Decodable {
        let hash: String?
        let quality: String?
        let type: String?
        let seeds: Int?
        let sizeBytes: Int64?
        let url: URL?
        enum CodingKeys: String, CodingKey { case hash, quality, type, seeds, url; case sizeBytes = "size_bytes" }
    }
}

private struct EZTVResponse: Decodable {
    let torrentsCount: Int?
    let torrents: [Torrent]?
    enum CodingKeys: String, CodingKey { case torrents, torrentsCount = "torrents_count" }

    struct Torrent: Decodable {
        let hash: String?
        let title: String?
        let filename: String?
        let magnetURL: URL?
        let imdbID: String?
        let season: String?
        let episode: String?
        let seeds: Int?
        let sizeBytes: String?
        enum CodingKeys: String, CodingKey {
            case hash, title, filename, season, episode, seeds
            case magnetURL = "magnet_url", imdbID = "imdb_id", sizeBytes = "size_bytes"
        }
    }
}

private struct KnabenRequest: Encodable {
    let query: String
    let search_type = "100%"
    let size = 50
    let order_by = "seeders"
    let order_direction = "desc"
    let hide_unsafe = true
}

private struct KnabenResponse: Decodable {
    let hits: [Hit]?
    struct Hit: Decodable {
        let title: String?
        let categoryId: [Int]?
        let magnetUrl: URL?
        let hash: String?
        let bytes: Int64?
        let seeders: Int?
        let liveSeeders: Int?
    }
}
