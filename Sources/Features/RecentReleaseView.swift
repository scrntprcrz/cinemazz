import SwiftUI

struct RecentReleaseView: View {
    @EnvironmentObject private var settings: SettingsStore
    @State private var releases: [RecentRelease] = []
    @State private var days: [String] = []
    @State private var anchor = Date.now
    @State private var loading = false
    @State private var nextOffset = 0
    @State private var didLoad = false
    @State private var pauseAutoLoad = false
    @State private var filter: Filter = .all
    @State private var refresh = 0
    @State private var loadTask: Task<Void, Never>?

    private enum Filter: String, CaseIterable, Identifiable {
        case all = "Todo"
        case movies = "Películas"
        case episodes = "Episodios"
        var id: Self { self }
        func includes(_ value: RecentRelease) -> Bool {
            self == .all || (self == .movies && value.season == nil) || (self == .episodes && value.season != nil)
        }
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 40) {
                header
                ForEach(days, id: \.self) { day in
                    let found = releases.filter { $0.day == day && filter.includes($0) }
                    if !found.isEmpty { dayRow(day, releases: found) }
                }
                if didLoad && !releases.contains(where: filter.includes) && !loading {
                    Text("No hay resultados en las fechas consultadas.").foregroundStyle(.secondary)
                }
                footer
            }
            .padding(.horizontal, 84).padding(.vertical, 58)
        }
        .background(TVTheme.background.ignoresSafeArea())
        .task(id: refresh) {
            loadTask?.cancel()
            anchor = .now
            days = []
            releases = []
            didLoad = false
            nextOffset = 0
            loading = false
            pauseAutoLoad = false
            await loadPage()
        }
        .onDisappear {
            loadTask?.cancel()
            loading = false
        }
    }

    private var header: some View {
        HStack(spacing: 25) {
            VStack(alignment: .leading, spacing: 9) {
                Text("Lo nuevo").font(.system(size: 60, weight: .bold))
                Text("Estrenos por fecha").foregroundStyle(TVTheme.muted)
            }
            Spacer()
            Menu(filter.rawValue) {
                ForEach(Filter.allCases) { value in
                    Button(value.rawValue) { filter = value }
                }
            }
            .accessibilityIdentifier("recent-filter")
            Button {
                refresh += 1
            } label: { Label("Actualizar", systemImage: "arrow.clockwise") }
                .buttonStyle(TVButtonStyle())
        }
    }

    @ViewBuilder
    private var footer: some View {
        if loading {
            ProgressView("Consultando fechas").frame(maxWidth: .infinity, alignment: .leading)
        } else if didLoad {
            Button("Fechas anteriores") { requestOlder() }
                .buttonStyle(TVButtonStyle())
                .accessibilityIdentifier("older-releases")
                .task(id: nextOffset) {
                    if !pauseAutoLoad { requestOlder() }
                }
            if filter != .movies {
                Text("Calendario de episodios de TVmaze").font(.caption).foregroundStyle(TVTheme.muted)
            }
        }
    }

    private func dayRow(_ day: String, releases: [RecentRelease]) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(label(day)).font(.title2.bold())
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 30) {
                    ForEach(releases) { entry in
                        TVPosterLink(media: entry.media, destination: entry, width: 220, caption: caption(entry))
                    }
                }
                .padding(.vertical, 14).padding(.horizontal, 3)
            }
            .scrollIndicators(.hidden)
        }
        .accessibilityIdentifier("releases-" + day)
    }

    private func caption(_ entry: RecentRelease) -> String {
        if let episode = entry.episode {
            let season = entry.season ?? 1
            return "T\(season) · E\(episode.episodeNumber) · \(episode.name)"
        }
        if let genre = entry.media.genreIDs.first { return MediaGenres.name(for: genre) }
        return "Película"
    }

    private func label(_ day: String) -> String {
        if day == days.first { return "Hoy" }
        if day == days.dropFirst().first { return "Ayer" }
        let parts = day.split(separator: "-")
        guard parts.count == 3, let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]),
              let date = Calendar.current.date(from: DateComponents(year: year, month: month, day: day)) else { return day }
        return date.formatted(.dateTime.day().month(.wide).locale(Locale(identifier: "es")))
    }

    private func requestOlder() {
        guard !loading else { return }
        loadTask?.cancel()
        loadTask = Task { await loadPage() }
    }

    private func loadPage() async {
        guard !loading else { return }
        let offset = nextOffset
        let window = ReleaseWindow(now: anchor, olderBy: offset)
        loading = true
        let response = await RecentReleaseService(hub: settings.catalogHub).recent(window: window)
        guard !Task.isCancelled, offset == nextOffset else { return }
        let keys = Set(releases.map(\.id))
        let page = response.filter { !keys.contains($0.id) }
        releases += page
        days += window.days
        didLoad = true
        nextOffset += window.days.count
        pauseAutoLoad = !page.contains(where: filter.includes)
        loading = false
        Diagnostics.event("estrenos", "página en offset \(offset) · \(window.days.first ?? "") a \(window.days.last ?? "") · \(page.count) entradas")
    }
}
