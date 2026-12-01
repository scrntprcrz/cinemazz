import Combine
import Foundation

@MainActor
final class HomeViewModel: ObservableObject {
    @Published private(set) var sections: [MediaSection] = []
    @Published private(set) var suggested: [MediaItem] = []
    @Published private(set) var loading = false
    @Published private(set) var errorMessage: String?

    @Published private(set) var tasteSections: [MediaSection] = []
    @Published private(set) var preparingTastes = false
    private let personalized = PersonalizedSections()
    private let pipeline = RecommendationPipeline()
    private var fetchVersion = UUID()
    private var rankVersion = UUID()
    private var rankingTask: Task<PersonalizationResult, Never>?

    func cancelPersonalization() { rankingTask?.cancel(); preparingTastes = false }

    func load(settings: SettingsStore, taste: TasteStore) async {
        let version = UUID()
        fetchVersion = version
        loading = true
        defer { if fetchVersion == version { loading = false } }
        let data = await settings.catalogHub.home()
        guard !Task.isCancelled, fetchVersion == version else { return }
        if data.isEmpty {
            errorMessage = "El catálogo no respondió. Prueba a actualizarlo."
        } else {
            sections = data
            errorMessage = nil
        }
        await applyPreferences(settings: settings, taste: taste)
    }

    func applyPreferences(settings: SettingsStore, taste: TasteStore) async {
        rankingTask?.cancel()
        let version = UUID()
        rankVersion = version
        let recommendations = await pipeline.recommendations(
            from: sections,
            profile: taste.recommendationProfile,
            openAIKey: settings.openAIKey,
            aiModel: settings.aiModel,
            remoteEnabled: false
        )
        guard !Task.isCancelled, rankVersion == version else { return }
        suggested = recommendations
        preparingTastes = true
        let catalog = sections, profile = taste.profile, history = taste.history, context = settings.viewingContext
        let job = Task { await personalized.build(catalog: catalog, profile: profile, history: history, context: context) }
        rankingTask = job
        let result = await job.value
        guard !Task.isCancelled, rankVersion == version else { return }
        tasteSections = result.sections
        preparingTastes = false
    }
}
