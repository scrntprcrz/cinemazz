import Foundation

struct ReleaseWindow: Sendable {
    let days: [String]
    let now: Date
    let earliest: Date

    init(now: Date = .now, calendar: Calendar = .autoupdatingCurrent, olderBy: Int = 0) {
        let calendar = Calendar(identifier: .gregorian).withTimeZone(calendar.timeZone)
        let today = calendar.startOfDay(for: now)
        let offset = max(0, olderBy)
        let count = offset == 0 ? 6 : 5
        if offset == 0 {
            self.now = now
            earliest = calendar.date(byAdding: .day, value: -5, to: now) ?? now.addingTimeInterval(-5 * 86_400)
        } else {
            self.now = (calendar.date(byAdding: .day, value: 1 - offset, to: today) ?? today).addingTimeInterval(-0.001)
            earliest = calendar.date(byAdding: .day, value: -(offset + count - 1), to: today) ?? .distantPast
        }
        days = (offset..<(offset + count)).compactMap { offset in
            calendar.date(byAdding: .day, value: -offset, to: today).map { day in
                let parts = calendar.dateComponents([.year, .month, .day], from: day)
                return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
            }
        }
    }

    func includes(_ timestamp: Date) -> Bool { timestamp >= earliest && timestamp <= now }

    func includes(_ rawDate: String?) -> Bool {
        guard let rawDate, rawDate.count >= 10 else { return false }
        return days.contains(String(rawDate.prefix(10)))
    }
}

private extension Calendar {
    func withTimeZone(_ zone: TimeZone) -> Self {
        var value = self
        value.timeZone = zone
        return value
    }
}

struct RecentRelease: Identifiable, Hashable, Sendable {
    let media: MediaItem
    let day: String
    var season: Int?
    var episode: TVEpisode?
    var timestamp: Date?
    var origin: String?

    var id: String { "\(media.catalogIdentity):\(season ?? 0):\(episode?.episodeNumber ?? 0)" }
}

struct RecentReleaseService: Sendable {
    let hub: CatalogHub
    private let network = NetworkClient()

    func searchShows(_ query: String) async -> [MediaItem] {
        guard !query.isEmpty,
              let url = NativeVideoProviders.url("api.tvmaze.com", "/search/shows", [URLQueryItem(name: "q", value: query)]),
              let result: [ShowHit] = try? await network.get(from: url, timeout: 6) else { return [] }
        return result.compactMap { $0.show.media }
    }

    func seriesDetails(_ media: MediaItem) async -> MediaDetails? {
        guard media.kind == .series, let imdb = ProductionID.normalizedIMDb(media.imdbID),
              let lookup = NativeVideoProviders.url("api.tvmaze.com", "/lookup/shows", [URLQueryItem(name: "imdb", value: imdb)]) else { return nil }
        let show: TVMazeEpisode.Show
        // TVmaze's lookup redirects to its canonical show API.
        guard let resolved: TVMazeEpisode.Show = try? await network.get(from: lookup, timeout: 6),
              resolved.externals?.imdb == imdb, let id = resolved.id,
              let url = URL(string: "https://api.tvmaze.com/shows/\(id)/episodes"),
              let entries: [TVMazeEpisode] = try? await network.get(from: url, timeout: 7) else { return nil }
        show = resolved
        let groups = Dictionary(grouping: entries.compactMap { item -> (Int, TVEpisode)? in
            guard let season = item.season, let number = item.number, number > 0 else { return nil }
            return (season, TVEpisode(id: item.id, name: item.name, episodeNumber: number, overview: nil, stillPath: nil))
        }, by: \.0).mapValues { $0.map(\.1).sorted { $0.episodeNumber < $1.episodeNumber } }
        let seasons = groups.keys.sorted().map { TVSeason(id: $0, name: "Temporada \($0)", seasonNumber: $0, episodeCount: groups[$0]?.count ?? 0) }
        return MediaDetails(media: show.media ?? media, imdbID: imdb, seasons: seasons, episodes: groups)
    }

    private struct ShowHit: Decodable { let show: TVMazeEpisode.Show }

    func recent(window: ReleaseWindow = ReleaseWindow()) async -> [RecentRelease] {
        let years = Array(Set(window.days.map { String($0.prefix(4)) }))
        async let cine = cinema(years)
        async let popcorn = PopcornService(address: hub.popcorn).recentMovies()
        async let tmdb = TMDBService().recentMovies(window: window, token: hub.tmdbToken)
        async let shows = schedule(window)
        let (first, second, third, episodes) = await (cine, popcorn, tmdb, shows)
        let movies = CatalogHub.unique((first + third + second).filter { window.includes($0.releaseDate) })
            .compactMap { media -> RecentRelease? in
                guard let date = media.releaseDate else { return nil }
                return RecentRelease(media: media, day: String(date.prefix(10)))
            }
        var seen = Set<String>()
        return (movies + episodes).filter { seen.insert($0.id).inserted }.sorted {
            if $0.day != $1.day { return $0.day > $1.day }
            if $0.timestamp != $1.timestamp {
                return ($0.timestamp ?? .distantPast) > ($1.timestamp ?? .distantPast)
            }
            if $0.media.rating != $1.media.rating { return $0.media.rating > $1.media.rating }
            return $0.id < $1.id
        }
    }

    private func cinema(_ years: [String]) async -> [MediaItem] {
        await withTaskGroup(of: [MediaItem].self) { group in
            for year in years { group.addTask { await AddonCatalogService().yearMovies(year: year) } }
            var items: [MediaItem] = []
            for await batch in group { items += batch }
            return items
        }
    }

    private func schedule(_ window: ReleaseWindow) async -> [RecentRelease] {
        await withTaskGroup(of: [RecentRelease].self) { tasks in
            for day in window.days {
                for path in ["web", "network"] {
                    tasks.addTask {
                        let endpoint = path == "web" ? "https://api.tvmaze.com/schedule/web" : "https://api.tvmaze.com/schedule"
                        var parts = URLComponents(string: endpoint)
                        parts?.queryItems = [URLQueryItem(name: "date", value: day)]
                        await TVMazeLimits.shared.permit()
                        guard !Task.isCancelled, let url = parts?.url,
                              let items: [TVMazeEpisode] = try? await network.get(from: url) else { return [] }
                        return items.compactMap { $0.release(window: window) }
                    }
                }
            }
            var items: [RecentRelease] = []
            for await batch in tasks { items += batch }
            return items
        }
    }
}

private struct TVMazeEpisode: Decodable {
    let id: Int
    let name: String
    let season: Int?
    let number: Int?
    let airdate: String?
    let airstamp: String?
    let show: Show?
    let embedded: Embedded?

    enum CodingKeys: String, CodingKey { case id, name, season, number, airdate, airstamp, show; case embedded = "_embedded" }

    struct Embedded: Decodable { let show: Show? }

    struct Show: Decodable {
        let id: Int?
        let name: String
        let premiered: String?
        let image: Pictures?
        let genres: [String]?
        let externals: External?
        let rating: Rating?
        let summary: String?
        let network: Channel?
        let webChannel: Channel?

        var media: MediaItem? {
            guard let imdb = ProductionID.normalizedIMDb(externals?.imdb) else { return nil }
            let fallback = Int(imdb.dropFirst(2)).map { -$0 - 100 } ?? MediaItem.syntheticID(for: imdb)
            return MediaItem(tmdbID: fallback, kind: .series, title: name,
                             overview: (summary ?? "").replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression),
                             posterPath: nil, backdropPath: nil, releaseDate: premiered,
                             genreIDs: (genres ?? []).compactMap(MediaGenres.popcornID), rating: rating?.average ?? 0,
                             demoURL: nil, imdbID: imdb, posterAddress: image?.original)
        }
    }
    struct Channel: Decodable { let name: String? }
    struct Pictures: Decodable { let original: URL? }
    struct External: Decodable { let imdb: String? }
    struct Rating: Decodable { let average: Double? }

    func release(window: ReleaseWindow) -> RecentRelease? {
        guard let day = airdate, window.includes(day), let show = show ?? embedded?.show,
              let media = show.media,
              let season, let number, (1..<10_000).contains(season), (1..<10_000).contains(number) else { return nil }
        let time = airstamp.flatMap { ISO8601DateFormatter().date(from: $0) }
        if let time, !window.includes(time) { return nil }
        let episode = TVEpisode(id: season * 10_000 + number, name: name, episodeNumber: number, overview: nil, stillPath: nil)
        return RecentRelease(media: media, day: day, season: season, episode: episode, timestamp: time,
                             origin: show.webChannel?.name ?? show.network?.name)
    }
}

private actor TVMazeLimits {
    static let shared = TVMazeLimits()
    private var next = ContinuousClock.now
    func permit() async {
        let slot = max(next, ContinuousClock.now)
        next = slot + .milliseconds(540)
        try? await Task.sleep(until: slot, clock: .continuous)
    }
}
