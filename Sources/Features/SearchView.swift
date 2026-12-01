import SwiftUI

struct SearchView: View {
    @EnvironmentObject private var settings: SettingsStore
    @StateObject private var model = SearchViewModel()
    @State private var query = ""
    @State private var filters = SearchFilters()
    @State private var request = 0
#if DEBUG
    @State private var qaPilot: RecentRelease?
#endif

    private let grid = [GridItem(.adaptive(minimum: 225), spacing: 32, alignment: .topLeading)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                Text("Buscar").font(.system(size: 60, weight: .bold))
                HStack(spacing: 20) {
                    TextField("Películas y series", text: $query)
                        .onSubmit { request += 1 }
                        .accessibilityIdentifier("catalog-query")
                    Button("Buscar", systemImage: "magnifyingglass") { request += 1 }
                        .buttonStyle(TVButtonStyle())
                }
                controls
                if model.loading { ProgressView("Buscando en los catálogos") }
                if let error = model.errorMessage {
                    Text(error).foregroundStyle(TVTheme.muted)
                }
                LazyVGrid(columns: grid, alignment: .leading, spacing: 34) {
                    ForEach(model.results) { item in
                        MediaPosterCard(media: item)
                    }
                }
                .padding(.top, 9)
            }
            .padding(.horizontal, 84).padding(.vertical, 57)
        }
        .background(TVTheme.background.ignoresSafeArea())
        .task(id: request) { await model.search(query, hub: settings.catalogHub, filters: filters) }
        .onChange(of: filters) { request += 1 }
        .onAppear {
#if DEBUG
            if ["search", "pilot"].contains(ProcessInfo.processInfo.environment["CINEMAZZ_QA"] ?? ""), query.isEmpty {
                query = "Rick and Morty"
                request += 1
            }
#endif
        }
#if DEBUG
        .onChange(of: model.results) { _, items in
            if ProcessInfo.processInfo.environment["CINEMAZZ_QA"] == "pilot", qaPilot == nil,
               let item = items.first(where: { $0.imdbID == "tt2861424" }) {
                let episode = TVEpisode(id: 10_001, name: "Pilot", episodeNumber: 1, overview: nil, stillPath: nil)
                qaPilot = RecentRelease(media: item, day: "", season: 1, episode: episode)
            }
        }
        .navigationDestination(item: $qaPilot) { MediaDetailView(media: $0.media, recent: $0) }
#endif
    }

    private var controls: some View {
        HStack(spacing: 18) {
            Menu(filters.catalog.rawValue) {
                ForEach(SearchFilters.Catalog.allCases) { catalog in
                    Button(catalog.rawValue) { filters.catalog = catalog }
                        .disabled(catalog == .tmdb && settings.tmdbToken.isEmpty)
                }
            }
            .accessibilityIdentifier("filter-catalog")
            Menu(filters.kind == .movie ? "Películas" : filters.kind == .series ? "Series" : "Películas y series") {
                Button("Películas y series") { filters.kind = nil }
                Button("Películas") { filters.kind = .movie }
                Button("Series") { filters.kind = .series }
            }
            .accessibilityIdentifier("filter-kind")
            Menu(filters.period.label) {
                Button("Cualquier fecha") { filters.period = .any }
                Button("Últimos 5 días") { filters.period = .lastDays(5) }
                Button("Últimos 30 días") { filters.period = .lastDays(30) }
                let latest = Calendar.current.component(.year, from: .now)
                Menu("Año") {
                    ForEach(Array(stride(from: latest, through: 1980, by: -1)), id: \.self) { year in
                        Button(String(year)) { filters.period = .year(year) }
                    }
                }
            }
            .accessibilityIdentifier("filter-date")
            Menu(filters.genre.map(MediaGenres.name) ?? "Género") {
                Button("Todos los géneros") { filters.genre = nil }
                ForEach(MediaGenres.names) { genre in
                    Button(genre.name) { filters.genre = genre.id }
                }
            }
            .accessibilityIdentifier("filter-genre")
            if filters != SearchFilters() {
                Button("Restablecer filtros") { filters = SearchFilters() }
                    .buttonStyle(TVButtonStyle())
            }
        }
        .focusSection()
    }
}
