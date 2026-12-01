import Foundation

struct AddonEndpoint: Sendable {
    static let cinemeta = URL(string: "https://v3-cinemeta.strem.io/manifest.json")!
    static let torrentio = URL(string: "https://torrentio.strem.fun/manifest.json")!
    static let magnetio = URL(string: "https://magnetio.peterdsp.dev/providers=yts,eztv,knaben,thepiratebay,bitsearch,nyaa/manifest.json")!
    static let openSubtitles = URL(string: "https://opensubtitles-v3.strem.io/manifest.json")!
    static let magnetioSubtitles = URL(string: "https://magnetio.peterdsp.dev/subtitleLanguages=es,en/manifest.json")!

    static func list(_ text: String) -> [URL] {
        var seen = Set<URL>()
        return text.split(whereSeparator: \.isNewline)
            .compactMap { URL(string: $0.trimmingCharacters(in: .whitespacesAndNewlines)) }
            .filter { $0.scheme == "https" && $0.host != nil && $0.lastPathComponent == "manifest.json" && seen.insert($0).inserted }
    }

    static func resource(_ manifest: URL, _ path: [String], extras: [String: String] = [:]) -> URL? {
        guard var parts = URLComponents(url: manifest, resolvingAgainstBaseURL: false) else { return nil }
        let base = parts.percentEncodedPath.dropLast("manifest.json".count)
        let allowed = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/%?#&="))
        var suffix = path.map { $0.addingPercentEncoding(withAllowedCharacters: allowed) ?? "" }.joined(separator: "/")
        if !extras.isEmpty {
            let values = extras.sorted { $0.key < $1.key }.map { name, value in
                "\(name)=\(value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")"
            }
            suffix += "/" + values.joined(separator: "&")
        }
        parts.percentEncodedPath = base + suffix + ".json"
        return parts.url
    }
}

struct AddonManifest: Decodable, Sendable {
    let name: String
    let types: [String]?
    let idPrefixes: [String]?
    let resources: [Resource]?
    let catalogs: [Catalog]?

    struct Resource: Decodable, Sendable {
        let name: String
        var types: [String]?
        var idPrefixes: [String]?

        init(from decoder: Decoder) throws {
            let simple = try decoder.singleValueContainer()
            if let key = try? simple.decode(String.self) { name = key }
            else {
                let value = try simple.decode(Object.self)
                name = value.name
                types = value.types
                idPrefixes = value.idPrefixes
            }
        }

        private struct Object: Decodable {
            let name: String
            let types: [String]?
            let idPrefixes: [String]?
        }
    }

    struct Catalog: Decodable, Sendable {
        let type: String
        let id: String
        let name: String?
        let extra: [Extra]?
        let extraSupported: [String]?
        let extraRequired: [String]?

        struct Extra: Decodable, Sendable {
            let name: String
            let isRequired: Bool?
        }

        func supports(_ field: String) -> Bool {
            extra?.contains { $0.name == field } == true || extraSupported?.contains(field) == true
        }

        func accepts(_ supplied: Set<String>) -> Bool {
            let required = Set((extraRequired ?? []) + (extra ?? []).filter { $0.isRequired == true }.map(\.name))
            return required.isSubset(of: supplied)
        }
    }

    func supports(_ resource: String, kind: MediaItem.Kind, id: String) -> Bool {
        resources?.contains { item in
            let types = item.types ?? types
            let prefixes = item.idPrefixes ?? idPrefixes
            return item.name == resource
                && (types?.isEmpty != false || types?.contains(kind.rawValue) == true)
                && (prefixes?.isEmpty != false || prefixes?.contains(where: { id.hasPrefix($0) }) == true)
        } == true
    }
}

actor AddonManifestCache {
    static let shared = AddonManifestCache()
    private var cache: [URL: (expiry: Date, value: AddonManifest)] = [:]

    func manifest(_ url: URL) async throws -> AddonManifest {
        if let item = cache[url], item.expiry > .now { return item.value }
        let value: AddonManifest = try await NetworkClient().get(from: url)
        if cache.count >= 40 { cache = cache.filter { $0.value.expiry > .now } }
        if cache.count >= 40 { cache.removeAll() }
        cache[url] = (.now.addingTimeInterval(900), value)
        return value
    }
}

struct AddonCatalogService: Sendable {
    private let network = NetworkClient()

    func home(manifests: String, includeCinemeta: Bool = true) async -> [MediaSection] {
        await load(manifests: manifests, search: nil, includeCinemeta: includeCinemeta)
    }

    func search(_ query: String, manifests: String, includeCinemeta: Bool = true) async -> [MediaItem] {
        CatalogHub.unique(await load(manifests: manifests, search: query, includeCinemeta: includeCinemeta).flatMap(\.items))
    }

    func yearMovies(year: String) async -> [MediaItem] {
        await yearCatalog(.movie, year: year, pages: 5)
    }

    func yearCatalog(_ kind: MediaItem.Kind, year: String, pages: Int = 2) async -> [MediaItem] {
        await withTaskGroup(of: (Int, [MediaItem]).self) { group in
            for skip in stride(from: 0, to: pages * 50, by: 50) {
                group.addTask {
                    var extras = ["genre": year]
                    if skip > 0 { extras["skip"] = String(skip) }
                    let items = try? await fetch(manifest: AddonEndpoint.cinemeta, kind: kind, catalog: "year", extras: extras)
                    return (skip, items ?? [])
                }
            }
            var batches: [(Int, [MediaItem])] = []
            for await batch in group { batches.append(batch) }
            return CatalogHub.unique(batches.sorted { $0.0 < $1.0 }.flatMap(\.1))
        }
    }

    func details(for media: MediaItem) async throws -> MediaDetails {
        let url = media.addonManifest ?? AddonEndpoint.cinemeta
        guard let id = media.addonID ?? media.imdbID,
              let endpoint = AddonEndpoint.resource(url, ["meta", media.kind.rawValue, id]) else { throw NetworkError.invalidURL }
        let response: MetaResponse = try await network.get(from: endpoint)
        let item = response.meta.item(kind: media.kind, manifest: url)
        // Keep the library's identity when enriching metadata from a second catalog.
        let shown = MediaItem(tmdbID: media.tmdbID, kind: media.kind, title: item.title, overview: item.overview,
                             posterPath: media.posterPath, backdropPath: media.backdropPath, releaseDate: item.releaseDate ?? media.releaseDate,
                             genreIDs: item.genreIDs.isEmpty ? media.genreIDs : item.genreIDs, rating: item.rating,
                             demoURL: media.demoURL, imdbID: item.imdbID ?? media.imdbID, posterAddress: item.posterAddress ?? media.posterAddress,
                             backdropAddress: item.backdropAddress ?? media.backdropAddress, addonManifest: url, addonID: id,
                             externalID: media.externalID)
        let videos = (response.meta.videos ?? []).filter { ($0.season ?? 0) > 0 && ($0.episode ?? $0.number ?? 0) > 0 }
        let grouped = Dictionary(grouping: videos, by: { $0.season ?? 0 })
        let episodes = grouped.mapValues { rows in
            var seen = Set<Int>()
            return rows.compactMap(\.record).sorted { $0.episodeNumber < $1.episodeNumber }
                .filter { seen.insert($0.episodeNumber).inserted }
        }
        let seasons = episodes.keys.sorted().map { TVSeason(id: $0, name: "Temporada \($0)", seasonNumber: $0, episodeCount: episodes[$0]?.count ?? 0) }
        return MediaDetails(media: shown, imdbID: shown.imdbID, seasons: seasons, episodes: episodes)
    }

    private func load(manifests: String, search: String?, includeCinemeta: Bool) async -> [MediaSection] {
        let base = includeCinemeta ? [AddonEndpoint.cinemeta] : []
        let endpoints = base + AddonEndpoint.list(manifests).filter { $0 != AddonEndpoint.cinemeta }.prefix(6)
        return await withTaskGroup(of: (Int, [MediaSection]).self) { group in
            for (index, url) in endpoints.enumerated() {
                group.addTask {
                    guard let manifest = try? await AddonManifestCache.shared.manifest(url) else { return (index, []) }
                    let supplied: Set<String> = search == nil ? [] : ["search"]
                    let catalogs = (manifest.catalogs ?? []).filter {
                        MediaItem.Kind(rawValue: $0.type) != nil && $0.accepts(supplied) && (search == nil || $0.supports("search"))
                    }.prefix(url == AddonEndpoint.cinemeta ? 2 : 4)
                    let rows = await withTaskGroup(of: (Int, MediaSection?).self) { rows in
                        for (offset, catalog) in catalogs.enumerated() {
                            rows.addTask {
                                guard let kind = MediaItem.Kind(rawValue: catalog.type) else { return (offset, nil) }
                                let values: [MediaItem]
                                if url == AddonEndpoint.cinemeta && search == nil && catalog.supports("skip") {
                                    async let first = try? fetch(manifest: url, kind: kind, catalog: catalog.id, extras: [:])
                                    async let next = try? fetch(manifest: url, kind: kind, catalog: catalog.id, extras: ["skip": "50"])
                                    let (main, more) = await (first, next)
                                    values = CatalogHub.unique((main ?? []) + (more ?? []))
                                } else {
                                    values = (try? await fetch(manifest: url, kind: kind, catalog: catalog.id,
                                                               extras: search.map { ["search": $0] } ?? [:])) ?? []
                                }
                                guard !values.isEmpty else { return (offset, nil) }
                                let title = url == AddonEndpoint.cinemeta
                                    ? (kind == .movie ? "Películas populares" : "Series populares")
                                    : (catalog.name ?? manifest.name)
                                return (offset, MediaSection(id: "\(index)-\(kind.rawValue)-\(catalog.id)", title: title, items: values))
                            }
                        }
                        var result: [(Int, MediaSection?)] = []
                        for await row in rows { result.append(row) }
                        return result.sorted { $0.0 < $1.0 }.compactMap(\.1)
                    }
                    return (index, rows)
                }
            }
            var batches: [(Int, [MediaSection])] = []
            for await batch in group { batches.append(batch) }
            return batches.sorted { $0.0 < $1.0 }.flatMap(\.1)
        }
    }

    private func fetch(manifest: URL, kind: MediaItem.Kind, catalog: String, extras: [String: String]) async throws -> [MediaItem] {
        guard let url = AddonEndpoint.resource(manifest, ["catalog", kind.rawValue, catalog], extras: extras) else {
            throw NetworkError.invalidURL
        }
        let response: CatalogResponse = try await network.get(from: url)
        return CatalogHub.unique(response.metas.map { $0.item(kind: kind, manifest: manifest) })
    }
}

private struct CatalogResponse: Decodable { let metas: [AddonMeta] }
private struct MetaResponse: Decodable { let meta: AddonMeta }

private struct AddonMeta: Decodable {
    let id: String
    let name: String
    let poster: URL?
    let background: URL?
    let description: String?
    let released: String?
    let releaseInfo: String?
    let imdbRating: String?
    let imdbID: String?
    let tmdbID: Int?
    let genres: [String]?
    let videos: [Video]?

    enum CodingKeys: String, CodingKey {
        case id, name, poster, background, description, released, releaseInfo, imdbRating, genres, videos
        case imdbID = "imdb_id"
        case tmdbID = "moviedb_id"
    }

    func item(kind: MediaItem.Kind, manifest: URL) -> MediaItem {
        let imdb = imdbID ?? (id.hasPrefix("tt") ? id : nil)
        let portableID = imdb.flatMap { Int($0.dropFirst(2)) }.map { -$0 - 100 }
        return MediaItem(tmdbID: tmdbID ?? portableID ?? MediaItem.syntheticID(for: manifest.absoluteString + "|" + id),
                         kind: kind, title: name, overview: description ?? "", posterPath: nil, backdropPath: nil,
                         releaseDate: released ?? releaseInfo, genreIDs: (genres ?? []).compactMap(MediaGenres.popcornID),
                         rating: Double(imdbRating ?? "") ?? 0, demoURL: nil, imdbID: imdb,
                         posterAddress: poster?.scheme == "https" ? poster : nil, backdropAddress: background?.scheme == "https" ? background : nil,
                         addonManifest: manifest, addonID: id)
    }

    struct Video: Decodable {
        let id: String
        let season: Int?
        let episode: Int?
        let number: Int?
        let name: String?
        let title: String?
        let overview: String?

        var record: TVEpisode? {
            guard let season, let number = episode ?? number, (1..<10_000).contains(season), (1..<10_000).contains(number) else { return nil }
            return TVEpisode(id: season * 10_000 + number, name: name ?? title ?? "Episodio \(number)",
                             episodeNumber: number, overview: overview, stillPath: nil, videoID: id)
        }
    }
}
