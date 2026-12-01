import AVFoundation
import SwiftUI
import VLCKit

struct PlayerView: View {
    let source: StreamSource
    let media: MediaItem
    var season: Int?
    var episode: TVEpisode?
    var smokeTest = false
    var onRetry: (() -> Void)?
    var onSourceFailure: (() -> Void)?
    var onCancellation: (() -> Void)?
    var attemptNumber = 1
    var sourceCount = 1

    @EnvironmentObject private var settings: SettingsStore
    @EnvironmentObject private var taste: TasteStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var model = PlaybackModel()
    @StateObject private var tracks = PlaybackTracks()
    @State private var tracksVisible = false
    @State private var subtitleResults: [SubtitleCandidate] = []
    @State private var searchingSubtitles = false
    @State private var hasSearched = false
    @State private var subtitleMessage: String?
    @State private var applyingSubtitle: String?
    @State private var subtitleSearch: Task<Void, Never>?
    @State private var subtitleDownload: Task<Void, Never>?
    @FocusState private var transportFocused: Bool
    @FocusState private var idleFocused: Bool
    @State private var controlsVisible = true
    @State private var transportHeight: CGFloat = 320
    @State private var hideControls: Task<Void, Never>?
    @State private var lastSaved = Int.min
    @State private var countedEnd = false
    @State private var smokeFinished = false
    @State private var advancingSource = false
    @State private var playbackStarted = false
#if DEBUG
    @State private var smokeTracksStarted = false
#endif

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let player = model.avPlayer { AVSurface(player: player).ignoresSafeArea() }
            if let player = model.vlcPlayer { VLCSurface(player: player).ignoresSafeArea() }

            if model.error != nil, onSourceFailure != nil, settings.automaticallyTryNextSource {
                VStack(spacing: 25) {
                    ProgressView("La fuente no respondió. Probando la siguiente")
                    Button("Cancelar", action: cancelPlayback).buttonStyle(TVButtonStyle())
                }
            } else if let error = model.error {
                VStack(spacing: 25) {
                    Image(systemName: "exclamationmark.triangle").font(.largeTitle).foregroundStyle(.orange)
                    if attemptNumber > 1 { Text("Se probaron \(attemptNumber) fuentes").font(.headline) }
                    Text(error).font(.title2).multilineTextAlignment(.center)
                    if let onRetry {
                        Button("Reintentar esta fuente") { advancingSource = true; onRetry(); dismiss() }
                            .buttonStyle(TVButtonStyle())
                    }
                    Button("Volver", action: cancelPlayback).buttonStyle(TVButtonStyle())
                        .accessibilityIdentifier("playback-failed")
                }
                .padding(70)
            } else if !model.files.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        Text("Elige el archivo").font(.largeTitle.bold())
                        ForEach(model.files) { file in
                            Button {
                                Task { await model.select(file) }
                            } label: {
                                Label(file.name, systemImage: "film")
                                    .lineLimit(2)
                            }
                        }
                    }
                    .padding(60)
                }
            } else if !model.hasPlayer {
                preparation
            } else if !tracksVisible {
                transport
            }
            subtitleOverlay
            if tracksVisible {
                VStack {
                    HStack {
                        Spacer()
                        PlaybackLanguagePanel(tracks: tracks, results: subtitleResults, loading: searchingSubtitles,
                                              applying: applyingSubtitle, message: subtitleMessage,
                                              apply: applySubtitle, refresh: searchSubtitles, close: closeLanguages)
                    }
                    Spacer()
                }
                .padding(.top, 50).padding(.horizontal, 60)
                .onExitCommand { closeLanguages() }
            }
        }
        .task {
            tracks.configure(settings.languagePreferences, sourceID: source.id)
            await model.open(source, tracks: tracks)
        }
        .onDisappear {
            advancingSource = true
            hideControls?.cancel()
            subtitleSearch?.cancel()
            subtitleDownload?.cancel()
            saveProgress(force: true)
            model.stop()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { saveProgress(force: true) }
            model.setSceneActive(phase == .active)
            if phase == .active { advanceOnFailure() }
        }
        .onChange(of: model.position) { _, time in
            saveProgress()
            if !playbackStarted, time > 0.3, model.duration > 0 {
                playbackStarted = true
                scheduleControlHide()
            }
#if DEBUG
            if smokeTest && !smokeTracksStarted && time > 1 && ProcessInfo.processInfo.environment["CINEMAZZ_SMOKE"] == "bunny-languages" {
                smokeTracksStarted = true
                verifyExternalCaptions()
            }
#endif
            if smokeTest && !smokeFinished && time >= 9 {
                smokeFinished = true
                if ProcessInfo.processInfo.environment["CINEMAZZ_SMOKE"] == "hls-audio",
                   let alternate = tracks.audio.last, alternate.id != tracks.audioID {
                    tracks.chooseAudio(alternate)
                }
                if let stats = model.vlcPlayer?.media?.statistics {
                    print("cinemazz VLC salida: \(stats.playedAudioBuffers) buffers de audio, \(stats.displayedPictures) cuadros")
                }
                print("cinemazz pistas: audio \(tracks.audio.map(\.name)), seleccionada \(tracks.audioID ?? "ninguna"), subtítulos \(tracks.embedded.map(\.name))")
                print("cinemazz smoke: \(source.id), \(WatchRecord.timestamp(time)), \(model.torrentStatus.peerBytes) bytes P2P, \(model.torrentStatus.webSeedBytes) bytes webseed")
                dismiss()
            }
        }
        .onChange(of: model.completed) { _, finished in
            if finished { saveProgress(force: true) }
        }
        .onChange(of: model.error) { _, _ in advanceOnFailure() }
        .onChange(of: sourceCount) { _, _ in advanceOnFailure() }
        .onPlayPauseCommand {
            if model.hasPlayer { model.togglePlay(); if !tracksVisible { showControls() } }
        }
        .onExitCommand {
            if !model.hasPlayer || model.error != nil { cancelPlayback() }
        }
        .onChange(of: model.playing) { _, _ in scheduleControlHide() }
        .onChange(of: model.waiting) { _, _ in scheduleControlHide() }
    }

#if DEBUG
    private func verifyExternalCaptions() {
        subtitleDownload = Task {
            do {
                let choices = await SubtitleCatalogService().results(media: media, season: season, episode: episode,
                    fingerprint: VideoFingerprint(name: "Big Buck Bunny.mp4"), manifests: "",
                    source: source, preferences: settings.languagePreferences)
                guard let choice = choices.first(where: { $0.id == "bunny-en" }) else { return }
                let document = try await SubtitleCatalogService().load(choice.url)
                tracks.useExternal(choice, document: document)
                tracks.setDelay(0)
                tracks.setDelay(0.25)
                let nearly = tracks.text(at: 2.10).isEmpty
                let shown = tracks.text(at: 2.25).contains("Big Buck Bunny")
                print("cinemazz SRT público: \(document.cues.count) cues, desfase \(tracks.delay), antes vacío \(nearly), después visible \(shown)")
                tracks.setDelay(0)
            } catch { print("cinemazz SRT falló: \(error.localizedDescription)") }
        }
    }
#endif

    private var preparation: some View {
        VStack(alignment: .leading, spacing: 26) {
            Label(source.isTorrent ? "BitTorrent" : "Reproducción", systemImage: "play.rectangle")
                .font(.headline).foregroundStyle(TVTheme.muted)
            Text(media.title).font(.largeTitle.bold())
            if sourceCount > 1 {
                Text("Fuente \(attemptNumber) de \(sourceCount)").font(.headline)
                    .accessibilityIdentifier("source-attempt")
            }
            ProgressView(model.title)
            if source.isTorrent {
                ProgressView(value: model.torrentStatus.progress)
                    .tint(.white)
                Text(torrentLabel).font(.callout.monospacedDigit()).foregroundStyle(.secondary)
            }
            Button("Cancelar", action: cancelPlayback).buttonStyle(.bordered)
        }
        .frame(width: 640)
        .padding(50)
        .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 26))
    }

    private var transport: some View {
        VStack {
            Spacer()
            if controlsVisible {
                VStack(alignment: .leading, spacing: 15) {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(media.title).font(.title3.bold()).lineLimit(1)
                            if attemptNumber > 1 {
                                Text(source.name).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                    .accessibilityIdentifier("playing-source")
                            }
                        }
                        Spacer()
                        if source.isTorrent {
                            Text(torrentLabel).font(.caption.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    if model.duration > 0 {
                        TVRangeControl(label: "Posición", value: model.position, limits: 0...max(model.duration, 1),
                                       available: min(model.duration, max(model.position, model.seekableEnd)), step: 10, deferred: true,
                                       formatted: { "\(WatchRecord.timestamp($0)) / \(WatchRecord.timestamp(model.duration))" }) {
                            model.seek(to: $0)
                            showControls()
                        }
                        .accessibilityIdentifier("player-position")
                    }
                    HStack(spacing: 18) {
                        Button { model.togglePlay(); showControls() } label: {
                            Label(model.playing ? "Pausa" : "Reproducir", systemImage: model.playing ? "pause.fill" : "play.fill")
                        }
                        .buttonStyle(TVButtonStyle())
                        .focused($transportFocused)
                        .accessibilityIdentifier("play-pause")
                        Button {
                            openLanguages()
                        } label: {
                            Label("Audio y subtítulos", systemImage: "captions.bubble")
                        }
                        .buttonStyle(TVButtonStyle())
                        .accessibilityIdentifier("playback-languages")
                        Button("Ocultar controles", action: concealControls)
                            .buttonStyle(TVButtonStyle())
                            .accessibilityIdentifier("hide-playback-controls")
                        if model.waiting { ProgressView().padding(.leading, 8) }
                    }
                }
                .padding(.horizontal, 76)
                .padding(.vertical, 22)
                .background(.black.opacity(0.90))
                .background {
                    GeometryReader { geometry in
                        Color.clear
                            .onAppear { transportHeight = geometry.size.height }
                            .onChange(of: geometry.size.height) { _, height in transportHeight = height }
                    }
                }
                .onAppear { transportFocused = true }
                .onMoveCommand { _ in scheduleControlHide() }
            } else {
                Color.clear
                    .frame(width: 92, height: 54)
                    .contentShape(Rectangle())
                    .focusable()
                    .focused($idleFocused)
                    .focusEffectDisabled()
                    .onMoveCommand { _ in showControls() }
                    .onTapGesture { showControls() }
                    .accessibilityLabel("Mostrar controles")
                    .accessibilityIdentifier("show-playback-controls")
                    .onAppear { idleFocused = true }
            }
        }
        .onExitCommand { if controlsVisible { concealControls() } else { cancelPlayback() } }
    }

    private func openLanguages() {
        hideControls?.cancel()
        controlsVisible = false
        tracksVisible = true
        if !hasSearched && !searchingSubtitles { searchSubtitles() }
    }

    @ViewBuilder
    private var subtitleOverlay: some View {
        let line = tracks.text(at: model.position)
        if !line.isEmpty {
            VStack {
                Spacer()
                Text(line)
                    .font(.system(size: 37, weight: .semibold))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 22).padding(.vertical, 9)
                    .background(.black.opacity(0.85), in: RoundedRectangle(cornerRadius: 8))
                    .frame(maxWidth: 1_250)
                    .padding(.bottom, controlsVisible && !tracksVisible ? transportHeight + 24 : 42)
                    .accessibilityIdentifier("external-captions")
            }
            .allowsHitTesting(false)
        }
    }

    private func closeLanguages() {
        tracksVisible = false
        showControls()
        transportFocused = true
    }

    private func cancelPlayback() {
        advancingSource = true
        onCancellation?()
        dismiss()
    }

    private func advanceOnFailure() {
        guard settings.automaticallyTryNextSource, model.error != nil, scenePhase == .active, !advancingSource, let onSourceFailure else { return }
        advancingSource = true
        onSourceFailure()
        dismiss()
    }

    private func searchSubtitles() {
        guard !searchingSubtitles else { return }
        searchingSubtitles = true
        subtitleMessage = nil
        subtitleSearch = Task {
            let fingerprint = await model.subtitleFingerprint()
            let options = await SubtitleCatalogService().results(media: media, season: season, episode: episode,
                                                                 fingerprint: fingerprint, manifests: settings.addonManifests,
                                                                 source: source, preferences: settings.languagePreferences)
            guard !Task.isCancelled else { return }
            subtitleResults = options
            searchingSubtitles = false
            hasSearched = true
            Diagnostics.event("subtitulos", "\(options.count) resultados · hash \(fingerprint.hash != nil ? "disponible" : "pendiente")")
        }
    }

    private func applySubtitle(_ item: SubtitleCandidate) {
        guard applyingSubtitle == nil else { return }
        applyingSubtitle = item.id
        subtitleMessage = nil
        subtitleDownload = Task {
            defer { applyingSubtitle = nil }
            do {
                let document = try await SubtitleCatalogService().load(item.url)
                guard !Task.isCancelled else { return }
                tracks.useExternal(item, document: document)
                Diagnostics.event("subtitulos", "aplicado \(item.provider) · \(document.cues.count) líneas · primer evento \(document.cues.first?.start ?? 0) s")
            } catch {
                if !Task.isCancelled { subtitleMessage = error.localizedDescription }
            }
        }
    }

    private var torrentLabel: String {
        let data = model.torrentStatus
        let transfer = ByteCountFormatter.string(fromByteCount: Int64(data.rate), countStyle: .file)
        let progress = Int(data.progress * 100)
        let support = data.webSeedBytes > 0 ? " · webseed" : ""
        return "\(progress)% verificado · \(data.peers) pares · \(transfer)/s\(support)"
    }

    private func showControls() {
        controlsVisible = true
        scheduleControlHide()
    }

    private func concealControls() {
        hideControls?.cancel()
        controlsVisible = false
        Diagnostics.event("controles", "ocultos")
    }

    private func scheduleControlHide() {
        hideControls?.cancel()
        guard controlsVisible, playbackStarted, model.playing, !tracksVisible else { return }
#if DEBUG
        if ["player", "magnet", "audio-offset", "metadata", "subtitle-sources"].contains(ProcessInfo.processInfo.environment["CINEMAZZ_QA"] ?? "") { return }
#endif
        hideControls = Task {
            try? await Task.sleep(for: .seconds(5))
            if !Task.isCancelled, controlsVisible, !tracksVisible { concealControls() }
        }
    }

    private func saveProgress(force: Bool = false) {
        guard !smokeTest, ProcessInfo.processInfo.environment["CINEMAZZ_QA"] == nil, model.position >= 5, model.position.isFinite else { return }
        let mark = Int(model.position / 5)
        guard force || mark != lastSaved else { return }
        guard !countedEnd else { return }
        countedEnd = model.completed
        lastSaved = mark
        taste.savePlayback(media: media, season: season, episode: episode?.episodeNumber,
                           episodeTitle: episode?.name, sourceID: source.id, position: model.position,
                           duration: model.duration, completed: model.completed)
    }
}

private struct AVSurface: UIViewRepresentable {
    let player: AVPlayer
    func makeUIView(context: Context) -> ContentView { ContentView() }
    func updateUIView(_ view: ContentView, context: Context) { view.videoLayer.player = player }

    final class ContentView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var videoLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }
}

private struct VLCSurface: UIViewRepresentable {
    let player: VLCMediaPlayer
    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .black
        player.drawable = view
        return view
    }
    func updateUIView(_ view: UIView, context: Context) {}
}
