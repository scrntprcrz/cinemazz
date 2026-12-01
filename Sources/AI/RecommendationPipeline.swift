import Foundation

struct RecommendationPipeline: Sendable {
    private let local = LocalTasteRanker()
    private let remote = OpenAIRecommendationService()

    func recommendations(
        from sections: [MediaSection],
        profile: TasteProfile,
        openAIKey: String,
        aiModel: String,
        remoteEnabled: Bool
    ) async -> [MediaItem] {
        let candidates = Array(Dictionary(
            sections.flatMap(\.items).map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        ).values)
        let locallyRanked = local.rank(candidates, for: profile)
        guard remoteEnabled, !openAIKey.isEmpty else { return locallyRanked }
        do {
            let selected = try await remote.rank(locallyRanked, profile: profile, apiKey: openAIKey, model: aiModel)
            let selectedIDs = Set(selected.map(\.id))
            return selected + locallyRanked.filter { !selectedIDs.contains($0.id) }
        } catch {
            return locallyRanked
        }
    }
}
