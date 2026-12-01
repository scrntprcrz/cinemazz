import SwiftUI

struct HomeView: View {
    @EnvironmentObject private var settings: SettingsStore
    @EnvironmentObject private var taste: TasteStore
    @StateObject private var model = HomeViewModel()
    @State private var showingTasteQuestions = false

    private var heroMedia: MediaItem {
        model.suggested.first(where: { !$0.overview.isEmpty && $0.backdropURL != nil })
            ?? model.suggested.first ?? .sample
    }
    private var historyFingerprint: [String] { taste.history.map { "\($0.id)-\($0.completed)" } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 34) {
                hero
                if let error = model.errorMessage {
                    HStack {
                        Label(error, systemImage: "wifi.exclamationmark")
                            .foregroundStyle(.secondary)
                        Button("Actualizar") { Task { await model.load(settings: settings, taste: taste) } }
                    }
                    .padding(.horizontal, 64)
                }
                VStack(alignment: .leading, spacing: 18) {
                    HStack {
                        Text("Mis gustos").font(.title2.bold())
                        Spacer()
                        Button("¿Qué veo hoy?") { showingTasteQuestions = true }
                            .buttonStyle(TVButtonStyle()).accessibilityIdentifier("taste-questions")
                    }.padding(.horizontal, 64).focusSection()
                    if model.preparingTastes { ProgressView("Preparando tus recomendaciones").padding(.horizontal, 64) }
                    if !model.preparingTastes && model.tasteSections.isEmpty {
                        Text("Elige tus géneros en Ajustes o cambia lo que te apetece ver hoy.")
                            .foregroundStyle(TVTheme.muted).padding(.horizontal, 64)
                    }
                    ForEach(model.tasteSections) { section in MediaRail(title: section.title, items: section.items) }
                }
                MediaRail(title: "Para ti", items: Array(model.suggested.prefix(15)))
                ForEach(model.sections) { section in
                    MediaRail(title: section.title, items: section.items)
                }
                if model.loading && model.sections.isEmpty {
                    ProgressView("Cargando catálogo")
                        .padding(.horizontal, 64)
                }
            }
            .padding(.bottom, 54)
        }
        .background(TVTheme.background)
        .task(id: [settings.popcornAddress, settings.addonManifests, settings.tmdbToken]) { await model.load(settings: settings, taste: taste) }
        .onChange(of: taste.profile) { Task { await model.applyPreferences(settings: settings, taste: taste) } }
        .onChange(of: historyFingerprint) { Task { await model.applyPreferences(settings: settings, taste: taste) } }
        .sheet(isPresented: $showingTasteQuestions, onDismiss: {
            Task { await model.applyPreferences(settings: settings, taste: taste) }
        }) { TasteQuestionsView() }
        .onDisappear { model.cancelPersonalization() }
        .onChange(of: settings.useRemoteAI) { Task { await model.applyPreferences(settings: settings, taste: taste) } }
    }

    private var hero: some View {
        GeometryReader { layout in
            ZStack(alignment: .bottomLeading) {
                artwork(heroMedia)
                    .frame(width: layout.size.width, height: layout.size.height)
                    .clipped()
                    .accessibilityHidden(true)
                LinearGradient(colors: [Color.black, .black.opacity(0.55), .clear],
                               startPoint: .leading, endPoint: .trailing)
                LinearGradient(colors: [.clear, TVTheme.background],
                               startPoint: .center, endPoint: .bottom)
                VStack(alignment: .leading, spacing: 15) {
                    Text(heroMedia.title)
                        .font(.system(size: 64, weight: .bold))
                        .lineLimit(2)
                        .shadow(color: .black.opacity(0.45), radius: 10)
                    let metadata = [heroMedia.year, heroMedia.kind == .movie ? "Película" : "Serie",
                                    heroMedia.genreIDs.first.map(MediaGenres.name(for:)) ?? ""]
                    Text(metadata.filter { !$0.isEmpty }.joined(separator: "  ·  "))
                        .font(.headline)
                        .foregroundStyle(TVTheme.muted)
                    if !heroMedia.overview.isEmpty {
                        Text(heroMedia.overview)
                            .font(.callout)
                            .foregroundStyle(.white.opacity(0.87))
                            .lineLimit(2)
                            .frame(maxWidth: 740, alignment: .leading)
                    }
                    HStack(spacing: 20) {
                        NavigationLink(value: heroMedia) {
                            Label("Ver ficha", systemImage: "info.circle")
                        }
                        .buttonStyle(.borderedProminent)

                    }
                    .padding(.top, 9)
                }
                .padding(.horizontal, 64)
                .padding(.bottom, 37)
            }
        }
        .frame(height: 510)
    }

    @ViewBuilder
    private func artwork(_ media: MediaItem) -> some View {
        if let remote = media.backdropURL {
            AsyncImage(url: remote) { phase in
                if let image = phase.image { image.resizable().scaledToFill() }
                else { TVTheme.panel }
            }
        } else if let bunny = PublicArtwork.bunny {
            Image(uiImage: bunny).resizable().scaledToFill()
        } else {
            TVTheme.panel
        }
    }
}

enum PublicArtwork {
    static let bunny = Bundle.main.url(forResource: "bunny", withExtension: "jpg")
        .flatMap { UIImage(contentsOfFile: $0.path) }
}
