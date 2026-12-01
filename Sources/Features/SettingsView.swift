import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var settings: SettingsStore
    @EnvironmentObject private var taste: TasteStore
    @State private var exportMessage: String?
    @State private var recentLogs = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                Text("Ajustes")
                    .font(.largeTitle.bold())
                section("Reproducción") {
                    Toggle("Probar la siguiente fuente automáticamente", isOn: $settings.automaticallyTryNextSource)
                        .accessibilityIdentifier("automatic-source-fallback")
                    Text("Si lo desactivas, se conserva la fuente elegida y puedes reintentar cuando falle.")
                        .foregroundStyle(.secondary)
                }
                section("Mis gustos") {
                    TextField("Describe qué te gusta ver", text: Binding(
                        get: { taste.profile.description },
                        set: { taste.setDescription($0) }
                    ))
                    Toggle("Ocultar títulos ya vistos", isOn: Binding(
                        get: { taste.profile.hideWatched },
                        set: { taste.setHideWatched($0) }
                    ))
                    Text("Géneros que quiero ver")
                        .font(.headline)
                    genreChoices(excluded: false)
                    Text("Géneros que quiero evitar")
                        .font(.headline)
                    genreChoices(excluded: true)
                }
                section("Idiomas de reproducción") {
                    languageOrder("Audio", order: $settings.languagePreferences.audio)
                    languageOrder("Subtítulos", order: $settings.languagePreferences.subtitles)
                }
                section("Diagnóstico") {
                    Button("Ver actividad reciente") {
                        Task { recentLogs = await Diagnostics.latest() }
                    }
                    .buttonStyle(TVButtonStyle())
                    if !recentLogs.isEmpty {
                        Text(recentLogs).font(.caption.monospaced()).foregroundStyle(TVTheme.muted)
                    }
                }
                section("Historial") {
                    Button("Exportar JSON") {
                        do {
                            let exported = try taste.exportHistory()
                            exportMessage = "Guardado como \(exported.lastPathComponent)."
                        } catch {
                            exportMessage = error.localizedDescription
                        }
                    }
                    if let exportMessage {
                        Text(exportMessage).foregroundStyle(.secondary)
                    }
                }
                section("Fuentes de reproducción") {
                    TextField("https://tu-addon.com/manifest.json", text: $settings.addonManifests, axis: .vertical)
                        .lineLimit(2...5)
                    SecureField("RSS o API Torznab por línea", text: $settings.indexerFeeds)
                    Text("Una URL HTTPS de manifest.json por línea. Se admiten streams HTTPS y fuentes BitTorrent de los complementos.")
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 65)
            .padding(.top, 50)
            .padding(.bottom, 70)
        }
        .background(TVTheme.background.ignoresSafeArea())
    }

    private func languageOrder(_ title: String, order: Binding<[MediaLanguage]>) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline)
            ForEach(Array(order.wrappedValue.enumerated()), id: \.element) { index, language in
                HStack {
                    Text("\(index + 1). \(language.label)")
                    Spacer()
                    Button {
                        var list = order.wrappedValue
                        guard index > 0, index < list.count else { return }
                        list.swapAt(index, index - 1)
                        order.wrappedValue = list
                    } label: { Image(systemName: "arrow.up") }
                        .accessibilityLabel("Subir \(language.label) en \(title)")
                        .disabled(index == 0)
                }
            }
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(title)
                .font(.title2.bold())
            content()
        }
        .padding(28)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 20))
    }

    private func genreChoices(excluded: Bool) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 340), spacing: 18), count: 3), spacing: 18) {
            ForEach(MediaGenres.names) { genre in
                let selected = excluded
                    ? taste.profile.excludedGenres.contains(genre.id)
                    : taste.profile.preferredGenres.contains(genre.id)
                Button {
                    if excluded {
                        taste.setExcluded(genre.id, enabled: !selected)
                    } else {
                        taste.setPreferred(genre.id, enabled: !selected)
                    }
                } label: {
                    HStack {
                        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        Text(genre.name).font(.callout).lineLimit(1).minimumScaleFactor(0.8)
                        Spacer()
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(TVButtonStyle(selected: selected))
                .accessibilityLabel(genre.name + (selected ? ", seleccionado" : ""))
                .accessibilityIdentifier("genre-\(excluded ? "excluded" : "preferred")-\(genre.id)")
            }
        }
    }
}
