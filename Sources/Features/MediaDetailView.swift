import SwiftUI

struct MediaDetailView: View {
    let media: MediaItem
    var historyRecord: WatchRecord?
    var recent: RecentRelease?

    @EnvironmentObject private var settings: SettingsStore
    @EnvironmentObject private var taste: TasteStore
    @State private var details: MediaDetails?
    @State private var episodes: [TVEpisode] = []
    @State private var selectedSeason = 1
    @State private var selectedEpisode: TVEpisode?
    @State private var sources: [StreamSource] = []
    @State private var pendingPlayback: PlaybackRequest?
    @State private var displayedSourceCount = 24
    @FocusState private var sourceFocus: String?
    @State private var playingSource: PlaybackRequest?
    @State private var directURL = ""
    @State private var errorMessage: String?
    @State private var loadingDetails = true
    @State private var loadingSources = false
    @State private var sourceRequest = UUID()

    private struct PlaybackRequest: Identifiable {
        let source: StreamSource
        let media: MediaItem
        let season: Int?
        let episode: TVEpisode?
        var sources: [StreamSource]
        let failed: Set<String>
        let id = UUID()
    }

    private var display: MediaItem { details?.media ?? media }
    private var input: StreamSource? {
        guard let url = URL(string: directURL.trimmingCharacters(in: .whitespacesAndNewlines)) else { return nil }
        let source = StreamSource(id: StreamSource.identifier(for: url), name: "Enlace manual",
                                  description: url.host ?? "BitTorrent", url: url)
        return source.isPlayable ? source : nil
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 25) {
                heading
                if media.kind == .series { episodeControls }
                sourceControls
                HStack(spacing: 16) {
                    TextField("Pega un magnet o una URL HTTPS", text: $directURL)
                        .autocorrectionDisabled()
                    Button("Abrir enlace") { if let input { beginPlayback(input) } }
                        .buttonStyle(.bordered)
                        .disabled(input == nil || (media.kind == .series && selectedEpisode == nil))
                }
                .padding(.top, 12)
                if let errorMessage {
                    Label(errorMessage, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                }
            }
            .padding(.horizontal, 80).padding(.vertical, 48)
        }
        .background(TVTheme.background.ignoresSafeArea())
        .task { await loadDetails() }
        .fullScreenCover(item: $playingSource, onDismiss: {
            if let pendingPlayback {
                self.pendingPlayback = nil
                playingSource = pendingPlayback
            }
        }) { request in
            let candidates = request.sources.filter(\.isPlayable).map(\.connectionIdentity)
            let count = Set(candidates + [request.source.connectionIdentity]).count
            PlayerView(source: request.source, media: request.media, season: request.season,
                       episode: request.episode, onRetry: {
                           pendingPlayback = PlaybackRequest(source: request.source, media: request.media,
                               season: request.season, episode: request.episode, sources: request.sources, failed: request.failed)
                       }, onSourceFailure: alternateAction(after: request),
                       onCancellation: { pendingPlayback = nil },
                       attemptNumber: request.failed.count + 1, sourceCount: count)
        }
    }

    private func alternateAction(after request: PlaybackRequest) -> (() -> Void)? {
        guard settings.automaticallyTryNextSource else { return nil }
        let candidates = StreamSourceService.fallbackSources(after: request.source, among: request.sources, failed: request.failed)
        guard let next = candidates.first else { return nil }
        return {
            guard playingSource?.id == request.id, pendingPlayback == nil else { return }
            var failed = request.failed
            failed.insert(request.source.connectionIdentity)
            pendingPlayback = PlaybackRequest(source: next, media: request.media, season: request.season,
                                              episode: request.episode, sources: request.sources, failed: failed)
            Diagnostics.event("player", "cambio automático a fuente \(failed.count + 1) de la misma ficha")
        }
    }

    private func beginPlayback(_ source: StreamSource) {
        playingSource = PlaybackRequest(source: source, media: display, season: media.kind == .series ? selectedSeason : nil,
                                        episode: selectedEpisode, sources: sources, failed: [])
    }

    private var heading: some View {
        HStack(alignment: .center, spacing: 40) {
            ZStack {
                Rectangle().fill(.white.opacity(0.09))
                if let poster = display.posterURL {
                    AsyncImage(url: poster) { phase in
                        if let image = phase.image { image.resizable().scaledToFill() }
                    }
                } else if display.id == MediaItem.sample.id, let image = PublicArtwork.bunny {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Image(systemName: "film").font(.system(size: 68))
                }
            }
            .frame(width: 210, height: 300)
            .clipShape(RoundedRectangle(cornerRadius: 14))
            VStack(alignment: .leading, spacing: 15) {
                Text(display.title).font(.system(size: 54, weight: .bold)).lineLimit(2)
                HStack(spacing: 18) {
                    if !display.year.isEmpty { Text(display.year) }
                    Text(display.kind == .movie ? "Película" : "Serie")
                    ForEach(Array(display.genreIDs.prefix(3)), id: \.self) { id in
                        Text(MediaGenres.name(for: id))
                    }
                    if display.rating > 0 { Label(String(format: "%.1f", display.rating), systemImage: "star.fill") }
                }
                .font(.headline).foregroundStyle(TVTheme.muted)
                if !display.overview.isEmpty {
                    Text(display.overview).font(.callout).lineLimit(4).foregroundStyle(.secondary)
                }
                HStack(spacing: 14) {
                    Button {
                        taste.toggleFavorite(display)
                    } label: {
                        Label(taste.isFavorite(display) ? "En mi lista" : "Mi lista", systemImage: taste.isFavorite(display) ? "bookmark.fill" : "bookmark")
                    }
                    Button {
                        taste.toggleWatched(display)
                    } label: {
                        Label(taste.isWatched(display) ? "Vista" : "Ya la vi", systemImage: "checkmark.circle")
                    }
                    Button {
                        taste.toggleDisliked(display)
                    } label: {
                        Label(taste.isDisliked(display) ? "Restaurar" : "No me interesa", systemImage: "hand.thumbsdown")
                    }
                }
                .buttonStyle(.bordered)
            }
            .frame(maxWidth: 1100, alignment: .leading)
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder
    private var episodeControls: some View {
        if let seasons = details?.seasons, !seasons.isEmpty {
            VStack(alignment: .leading, spacing: 18) {
                Menu("Temporada \(selectedSeason)") {
                    ForEach(seasons) { season in
                        Button(season.name) {
                            selectedSeason = season.seasonNumber
                            Task { await loadEpisodes(season: season.seasonNumber) }
                        }
                    }
                }
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 14) {
                        ForEach(episodes) { episode in
                            Button {
                                selectedEpisode = episode
                                Task { await loadSources() }
                            } label: {
                                Text("E\(episode.episodeNumber) · \(episode.name)")
                                    .lineLimit(2)
                                    .frame(width: 265, height: 58, alignment: .leading)
                            }
                            .buttonStyle(TVButtonStyle(selected: selectedEpisode?.id == episode.id))
                            .accessibilityIdentifier("episode-\(episode.episodeNumber)")
                        }
                    }
                    .padding(.vertical, 11)
                }
            }
        } else if !loadingDetails {
            Text("Temporadas no disponibles.").foregroundStyle(.secondary)
        }
    }

    private var sourceControls: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(media.kind == .series ? "Fuentes · \(selectedEpisode?.name ?? "Episodios")" : "Fuentes de reproducción")
                .font(.title2.bold())
            if loadingDetails || loadingSources { ProgressView("Consultando fuentes") }
            if sources.isEmpty && !loadingDetails && !loadingSources {
                HStack(spacing: 22) {
                    Text("Los proveedores no devolvieron enlaces para esta selección.").foregroundStyle(.secondary)
                    Button("Reintentar") { Task { await loadSources() } }.buttonStyle(TVButtonStyle())
                }
            }
            ForEach(sources.prefix(displayedSourceCount)) { source in
                Button {
                    beginPlayback(source)
                } label: {
                    HStack(spacing: 17) {
                        Image(systemName: source.isTorrent ? "arrow.down.circle" : "play.rectangle")
                            .font(.title2)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(source.name).font(.headline).lineLimit(1)
                            Text(source.description).font(.caption).opacity(0.73).lineLimit(1)
                            if let release = source.release, !release.audio.isEmpty || !release.subtitles.isEmpty {
                                let audio = release.audio.sorted { $0.rank(in: settings.languagePreferences.audio) < $1.rank(in: settings.languagePreferences.audio) }
                                let subs = release.subtitles.sorted { $0.rank(in: settings.languagePreferences.subtitles) < $1.rank(in: settings.languagePreferences.subtitles) }
                                HStack(spacing: 14) {
                                    if !audio.isEmpty {
                                        Label("Audio probable · " + audio.map(\.short).joined(separator: " / "), systemImage: "speaker.wave.2")
                                    }
                                    if !subs.isEmpty {
                                        Label("Subtítulos · " + subs.map(\.short).joined(separator: " / "), systemImage: "captions.bubble")
                                    }
                                }
                                .font(.caption2).opacity(0.72)
                            }
                        }
                        Spacer()
                        Image(systemName: "play.fill").font(.callout)
                    }
                    .frame(minHeight: 58)
                }
                .buttonStyle(TVButtonStyle())
                .accessibilityIdentifier("play-source")
                .focused($sourceFocus, equals: source.id)
            }
            if displayedSourceCount < sources.count {
                Button("Mostrar más fuentes (\(max(0, sources.count - displayedSourceCount)) restantes)") {
                    let firstNew = sources[displayedSourceCount].id
                    displayedSourceCount += 24
                    Task {
                        try? await Task.sleep(for: .milliseconds(100))
                        sourceFocus = firstNew
                    }
                }
                    .accessibilityIdentifier("more-sources")
                    .buttonStyle(TVButtonStyle())
            }
        }
    }

    private func loadDetails() async {
        defer { loadingDetails = false }
        if media.id == MediaItem.sample.id {
            sources = PublicFilms.sources
#if DEBUG
            let scenario = ProcessInfo.processInfo.environment["CINEMAZZ_QA"] ?? ""
            if ["unavailable", "all-failed"].contains(scenario),
               let url = StreamSource.magnet(hash: "9eec627a067c2432f929fb3e5d765abe79d65b4a", label: "Fuente de prueba sin pares") {
                let dead = StreamSource(id: "qa-unavailable", name: "Fuente sin pares", description: "Prueba de recuperación", url: url)
                let unavailable = StreamSource(id: "qa-https-unavailable", name: "HTTPS no disponible", description: "Prueba de error HTTP",
                                               url: URL(string: "https://webtorrent.io/qa-video-unavailable.mp4"))
                sources = [dead, unavailable] + (scenario == "all-failed" ? [] : sources)
            }
#endif
            return
        }
        let fallback = media.imdbID == nil && media.tmdbID > 0 && !settings.tmdbToken.isEmpty
            ? try? await TMDBService().details(for: media, token: settings.tmdbToken) : nil
        var item = media
        item.imdbID = media.imdbID ?? fallback?.imdbID
        let preferred = item
        let provider = PopcornService(address: settings.popcornAddress)
        async let cinematic = try? AddonCatalogService().details(for: preferred)
        async let popcorn = Self.popcornDetails(provider, media: preferred)
        let (meta, legacy) = await (cinematic, popcorn)
        guard !Task.isCancelled else { return }
        let calendar = media.kind == .series && (meta?.seasons.isEmpty != false) && (legacy?.seasons.isEmpty != false)
            ? await RecentReleaseService(hub: settings.catalogHub).seriesDetails(preferred) : nil
        guard !Task.isCancelled else { return }
        let artwork = meta?.media ?? legacy?.media ?? calendar?.media ?? preferred
        var merged = MediaDetails(media: artwork, imdbID: artwork.imdbID ?? preferred.imdbID,
                                  seasons: meta?.seasons ?? legacy?.seasons ?? fallback?.seasons ?? [])
        merged.sources = legacy?.sources
        merged.episodeSources = legacy?.episodeSources
        let a = meta?.episodes ?? [:]
        let b = legacy?.episodes ?? [:]
        var episodes = a.merging(b) { enriched, existing in
            let ids = Set(enriched.map(\.episodeNumber))
            return (enriched + existing.filter { !ids.contains($0.episodeNumber) }).sorted { $0.episodeNumber < $1.episodeNumber }
        }
        if episodes.isEmpty { episodes = calendar?.episodes ?? [:] }
        if let season = recent?.season, let episode = recent?.episode,
           !((episodes[season] ?? []).contains { $0.episodeNumber == episode.episodeNumber }) {
            episodes[season, default: []].append(episode)
        }
        if !episodes.isEmpty {
            merged.episodes = episodes
            merged = MediaDetails(media: merged.media, imdbID: merged.imdbID,
                                  seasons: episodes.keys.sorted().map {
                                      TVSeason(id: $0, name: "Temporada \($0)", seasonNumber: $0, episodeCount: episodes[$0]?.count ?? 0)
                                  }, episodes: episodes, sources: merged.sources, episodeSources: merged.episodeSources)
        }
        details = merged
        if media.kind == .series {
            if let first = merged.seasons.first {
                let availableSeason = merged.episodeSources?.filter { !$0.value.isEmpty }.keys.map { $0 / 10_000 }.max()
                let preferredSeason = recent?.season ?? historyRecord?.season ?? availableSeason
                selectedSeason = merged.seasons.first(where: { $0.seasonNumber == preferredSeason })?.seasonNumber ?? first.seasonNumber
                await loadEpisodes(season: selectedSeason)
            }
        } else {
            await loadSources()
        }
    }

    private static func popcornDetails(_ provider: PopcornService, media: MediaItem) async -> MediaDetails? {
        guard let imdb = media.imdbID else { return nil }
        return try? await provider.details(for: media, imdbID: imdb)
    }

    private func loadEpisodes(season: Int) async {
        selectedEpisode = nil
        sources = []
        sourceRequest = UUID()
        do {
            let fetched: [TVEpisode]
            if let existing = details?.episodes?[season] {
                fetched = existing
            } else {
                fetched = try await TMDBService().episodes(for: media, season: season, token: settings.tmdbToken)
            }
            guard selectedSeason == season, !Task.isCancelled else { return }
            episodes = fetched
            let preferredNumber = recent?.season == season ? recent?.episode?.episodeNumber
                : historyRecord?.season == season ? historyRecord?.episode : nil
            let directlyAvailable = fetched.first {
                !(details?.episodeSources?[season * 10_000 + $0.episodeNumber] ?? []).isEmpty
            }
            selectedEpisode = fetched.first { $0.episodeNumber == preferredNumber } ?? directlyAvailable ?? fetched.first
            await loadSources()
        } catch {
            if selectedSeason == season {
                episodes = []
                loadingSources = false
                errorMessage = error.localizedDescription
            }
        }
    }

    private func loadSources() async {
        guard let detail = details else { return }
        let version = UUID()
        let episode = selectedEpisode
        let season = selectedSeason
        let preferences = settings.languagePreferences
        let item = detail.media
        sourceRequest = version
        let base = media.kind == .movie ? detail.sources ?? []
            : detail.episodeSources?[season * 10_000 + (episode?.episodeNumber ?? 0)] ?? []
        displayedSourceCount = 24
        sources = StreamSourceService.ordered(base, preferences: preferences)
        loadingSources = true
        let resolver = MediaSourceResolver(manifests: settings.addonManifests, feeds: settings.indexerFeeds, preferences: preferences)
        let result = await resolver.resolve(media: item, imdbID: detail.imdbID, season: media.kind == .series ? season : nil,
                                           episode: episode, popcorn: base)
        guard sourceRequest == version, !Task.isCancelled else { return }
        sources = result
        if var request = playingSource, request.media.catalogIdentity == item.catalogIdentity,
           request.season == (media.kind == .series ? season : nil), request.episode?.id == episode?.id {
            request.sources = StreamSourceService.ordered(request.sources + result, preferences: preferences)
            playingSource = request
        }
        loadingSources = false
    }
}
