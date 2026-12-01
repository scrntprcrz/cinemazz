import SwiftUI

struct PlaybackLanguagePanel: View {
    @ObservedObject var tracks: PlaybackTracks
    let results: [SubtitleCandidate]
    let loading: Bool
    let applying: String?
    let message: String?
    let apply: (SubtitleCandidate) -> Void
    let refresh: () -> Void
    let close: () -> Void
    @FocusState private var focused: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Audio y subtítulos").font(.title2.bold())
                Spacer()
                if tracks.canAdjust || tracks.canAdjustAudio {
                    Button("Restablecer") {
                        tracks.setDelay(0)
                        tracks.setAudioDelay(0)
                    }
                        .buttonStyle(TVButtonStyle())
                }
                Button("Cerrar", action: close)
                    .buttonStyle(TVButtonStyle())
                    .focused($focused, equals: "close")
                    .accessibilityIdentifier("close-languages")
            }
            if tracks.canAdjustAudio {
                TVRangeControl(label: "Desfase de audio", value: tracks.audioDelay, limits: -10...10, step: 0.1,
                               formatted: delayLabel, setValue: tracks.setAudioDelay)
                    .accessibilityIdentifier("audio-delay")
            }
            if tracks.canAdjust {
                TVRangeControl(label: "Desfase de subtítulos", value: tracks.delay, limits: -120...120, step: 0.25,
                               formatted: delayLabel, setValue: tracks.setDelay)
                    .accessibilityIdentifier("subtitle-delay")
            }
            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    LazyVStack(alignment: .leading, spacing: 13) {
                        Text("Audio").font(.headline)
                        if tracks.audio.isEmpty { Text("Audio del archivo").foregroundStyle(.secondary) }
                        ForEach(tracks.audio) { track in
                            row(track.language?.label ?? track.name, id: track.id, details: track.name,
                                selected: track.id == tracks.audioID) { tracks.chooseAudio(track) }
                        }
                        Text("Subtítulos internos").font(.headline).padding(.top, 10)
                        row("Desactivados", id: "captions-off", details: nil, selected: tracks.subtitleID == nil && tracks.external == nil) {
                            tracks.subtitlesOff()
                        }
                        ForEach(tracks.embedded) { track in
                            row(track.language?.label ?? track.name, id: track.id, details: track.name,
                                selected: track.id == tracks.subtitleID) { tracks.chooseSubtitle(track) }
                        }
                        Text("Subtítulos externos").font(.headline).padding(.top, 10)
                        if loading { ProgressView("Buscando subtítulos") }
                        if let message { Text(message).font(.caption).foregroundStyle(.secondary) }
                        if !loading && results.isEmpty && message == nil {
                            Text("No se encontraron subtítulos externos.").font(.caption).foregroundStyle(.secondary)
                        }
                        ForEach(results) { item in
                            row(item.languageLabel, id: "external-" + item.id, details: "\(item.provider) · \(item.match.label) · \(item.name)",
                                selected: item.id == tracks.external?.id, busy: applying == item.id) { apply(item) }
                                .accessibilityValue(item.provider)
                        }
                        Button("Volver a buscar", action: refresh)
                            .buttonStyle(TVButtonStyle())
                            .disabled(loading)
                            .focused($focused, equals: "refresh")
                    }
                    .padding(.vertical, 15).padding(.horizontal, 5)
                }
                .focusSection()
                .onChange(of: focused) { _, target in
                    guard let target, target != "close" else { return }
                    withAnimation(.easeOut(duration: 0.18)) { proxy.scrollTo(target) }
                    Diagnostics.event("foco", target.hasPrefix("external-") ? "fila de subtítulos externos" : "audio/subtítulos \(target)")
                }
            }
        }
        .padding(30)
        .frame(width: 780, height: 720)
        .background(Color(white: 0.075), in: RoundedRectangle(cornerRadius: 22))
        .overlay { RoundedRectangle(cornerRadius: 22).strokeBorder(.white.opacity(0.20), lineWidth: 1) }
        .preferredColorScheme(.dark)
        .task {
            await Task.yield()
            focused = tracks.audio.first?.id ?? "captions-off"
            Diagnostics.event("foco", "panel abierto")
        }
    }

    private func delayLabel(_ delay: Double) -> String {
        let value = delay.formatted(.number.precision(.fractionLength(2)).locale(Locale(identifier: "es")))
        return (delay > 0 ? "+" : "") + value + " s"
    }

    private func row(_ title: String, id: String, details: String?, selected: Bool, busy: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.callout.weight(.semibold))
                    if let details, details != title {
                        Text(details).font(.caption).lineLimit(1).opacity(0.74)
                    }
                }
                Spacer()
                if busy { ProgressView() }
                if selected { Image(systemName: "checkmark.circle.fill").accessibilityLabel("Seleccionado") }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(TVButtonStyle(selected: selected))
        .focused($focused, equals: id)
        .id(id)
        .accessibilityIdentifier(id.hasPrefix("external-") ? "external-subtitle" : id)
    }
}
