import SwiftUI

struct RootView: View {
    @EnvironmentObject private var taste: TasteStore
    @State private var selection = Tab.home
    private enum Tab: Hashable { case home, recent, search, library, settings }
    #if DEBUG
    @State private var smoke: SmokePlayback?
    @State private var unavailableSourceTest = false
    #endif

    var body: some View {
        TabView(selection: $selection) {
            stack { HomeView() }
                .tabItem { Label("Inicio", systemImage: "house.fill") }
                .tag(Tab.home)
            stack { RecentReleaseView() }
                .tabItem { Label("Lo nuevo", systemImage: "calendar") }
                .tag(Tab.recent)
            stack { SearchView() }
                .tabItem { Label("Buscar", systemImage: "magnifyingglass") }
                .tag(Tab.search)
            stack { LibraryView() }
                .tabItem { Label("Mi lista", systemImage: "bookmark.fill") }
                .tag(Tab.library)
            NavigationStack { SettingsView() }
                .tabItem { Label("Ajustes", systemImage: "gearshape.fill") }
                .tag(Tab.settings)
        }
        .tint(.white)
#if DEBUG
        .task {
            let env = ProcessInfo.processInfo.environment
            switch env["CINEMAZZ_QA"] {
            case "search", "pilot": selection = .search
            case "settings": selection = .settings
            case "recent": selection = .recent
            case "player", "player-idle":
                if let url = URL(string: "https://devstreaming-cdn.apple.com/videos/streaming/examples/bipbop_16x9/bipbop_16x9_variant.m3u8") {
                    let source = StreamSource(id: "qa-apple-hls", name: "Apple HLS", description: "Prueba pública", url: url)
                    let media = MediaItem(tmdbID: -3, kind: .movie, title: "Bip Bop", overview: "", posterPath: nil, backdropPath: nil,
                                          releaseDate: nil, genreIDs: [], rating: 0, demoURL: nil)
                    smoke = SmokePlayback(source: source, media: media, dismissAfterSample: false)
                }
            case "magnet":
                if let source = PublicFilms.sources.first(where: { $0.id == "bunny-peers" }) {
                    smoke = SmokePlayback(source: source, media: .sample, dismissAfterSample: false)
                }
            case "audio-offset":
                smoke = sintelPlayback(dismissAfterSample: false)
            case "unavailable", "all-failed":
                unavailableSourceTest = true
            case "metadata":
                if let url = StreamSource.magnet(hash: "08ada5a7a6183aae1e09d831df6748d566095a10", label: "Sintel",
                                                metadata: URL(string: "https://webtorrent.io/torrents/sintel.torrent")) {
                    let source = StreamSource(id: "qa-sintel-metadata", name: "Sintel", description: "Magnet público", url: url)
                    let media = MediaItem(tmdbID: -2, kind: .movie, title: "Sintel", overview: "", posterPath: nil,
                                          backdropPath: nil, releaseDate: "2010", genreIDs: [], rating: 0, demoURL: nil)
                    smoke = SmokePlayback(source: source, media: media, dismissAfterSample: false)
                }
            case "subtitle-sources":
                if let url = URL(string: "https://devstreaming-cdn.apple.com/videos/streaming/examples/bipbop_16x9/bipbop_16x9_variant.m3u8") {
                    let source = StreamSource(id: "qa-subtitle-sources", name: "Apple HLS", description: "Prueba", url: url)
                    let media = MediaItem(tmdbID: -4, kind: .movie, title: "Interstellar", overview: "",
                                          posterPath: nil, backdropPath: nil, releaseDate: "2014", genreIDs: [], rating: 0,
                                          demoURL: nil, imdbID: "tt0816692")
                    smoke = SmokePlayback(source: source, media: media, dismissAfterSample: false)
                }
            default: break
            }
            switch env["CINEMAZZ_SMOKE"] {
            case "history":
                let saved = taste.record(for: .sample, season: nil, episode: nil)
                let export = try? taste.exportHistory()
                print("cinemazz persisted history: \(saved.map { WatchRecord.timestamp($0.position) } ?? "vacío"), export \(export?.lastPathComponent ?? "falló")")
            case "catalog":
                let hub = CatalogHub(popcorn: PopcornService.defaultAddress, addons: "", tmdbToken: "")
                async let home = hub.home()
                async let search = hub.search("Interstellar")
                let (sections, found) = await (home, search)
                if let media = found.first(where: { $0.imdbID == "tt0816692" }) {
                    async let indexed = TorrentIndexService().sources(for: media, episode: nil, season: nil, feeds: "")
                    async let subs = SubtitleCatalogService().results(media: media, season: nil, episode: nil,
                        fingerprint: VideoFingerprint(), manifests: "",
                        source: StreamSource(id: "catalog-test", name: "Prueba", description: "", url: nil),
                        preferences: LanguagePreferences())
                    let (sources, captions) = await (indexed, subs)
                    print("cinemazz porteo: \(sections.map { $0.items.count }) por catálogo, \(found.count) resultados únicos, \(sources.count) fuentes JSON, \(captions.count) subtítulos externos")
                }
            case "fresh":
                selection = .recent
            case "hls-audio":
                let url = URL(string: "https://devstreaming-cdn.apple.com/videos/streaming/examples/bipbop_16x9/bipbop_16x9_variant.m3u8")!
                let source = StreamSource(id: "apple-hls-audio", name: "Apple HLS", description: "Pistas de prueba", url: url)
                let media = MediaItem(tmdbID: -3, kind: .movie, title: "Bip Bop", overview: "", posterPath: nil, backdropPath: nil,
                                      releaseDate: nil, genreIDs: [], rating: 0, demoURL: nil)
                smoke = SmokePlayback(source: source, media: media)
            case "bunny-languages":
                if let source = PublicFilms.sources.first(where: { $0.id == "bunny-peers" }) {
                    smoke = SmokePlayback(source: source, media: .sample)
                }
            case "vlc":
                smoke = sintelPlayback(dismissAfterSample: true)
            case let choice?:
                if let source = PublicFilms.sources.first(where: { $0.id == choice }) {
                    smoke = SmokePlayback(source: source, media: .sample)
                }
            default:
                break
            }
        }
        .fullScreenCover(item: $smoke) { PlayerView(source: $0.source, media: $0.media, smokeTest: $0.dismissAfterSample) }
        .fullScreenCover(isPresented: $unavailableSourceTest) {
            NavigationStack { MediaDetailView(media: .sample) }
        }
#endif
    }

#if DEBUG
    private func sintelPlayback(dismissAfterSample: Bool) -> SmokePlayback? {
        guard let url = URL(string: "https://download.blender.org/durian/movies/Sintel.2010.1080p.mkv") else { return nil }
        let media = MediaItem(tmdbID: -2, kind: .movie, title: "Sintel", overview: "Cortometraje abierto de Blender Studio.",
                              posterPath: nil, backdropPath: nil, releaseDate: "2010", genreIDs: [16, 14], rating: 0, demoURL: nil)
        let source = StreamSource(id: "sintel-mkv-test", name: "Sintel · MKV", description: "Prueba", url: url)
        return SmokePlayback(source: source, media: media, dismissAfterSample: dismissAfterSample)
    }
#endif

    private func stack<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        NavigationStack {
            content()
                .navigationDestination(for: MediaItem.self) { MediaDetailView(media: $0) }
                .navigationDestination(for: RecentRelease.self) { MediaDetailView(media: $0.media, recent: $0) }
                .navigationDestination(for: WatchRecord.self) { MediaDetailView(media: $0.media, historyRecord: $0) }
        }
    }
}

#if DEBUG
private struct SmokePlayback: Identifiable {
    let source: StreamSource
    let media: MediaItem
    var dismissAfterSample = true
    var id: String { source.id }
}
#endif
