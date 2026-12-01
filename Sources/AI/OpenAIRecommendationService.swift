import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

struct OpenAIRecommendationService: Sendable {
    func rank(_ candidates: [MediaItem], profile: TasteProfile, apiKey: String, model: String) async throws -> [MediaItem] {
        guard !apiKey.isEmpty, !candidates.isEmpty else { return candidates }
        let limited = Array(candidates.prefix(48))
        let selections = limited.map { item in
            MovieCandidate(id: item.id, title: item.title, genres: item.genreIDs.map(MediaGenres.name(for:)), synopsis: String(item.overview.prefix(180)))
        }
        let context = RecommendationContext(
            preferences: profile.description,
            preferredGenres: profile.preferredGenres.map(MediaGenres.name(for:)).sorted(),
            favorites: profile.favoriteItems.prefix(24).map(\.title),
            watched: profile.watchedItems.prefix(24).map(\.title),
            recentlyPlayed: (profile.recentlyPlayed ?? []).prefix(24).map(\.title),
            candidates: selections
        )
        let encodedContext = try JSONEncoder().encode(context)
        let contextText = String(decoding: encodedContext, as: UTF8.self)
        let payload = AIRequest(
            model: model.isEmpty ? "gpt-4.1-mini" : model,
            instructions: "Eres un recomendador de cine. SOLO puedes seleccionar IDs existentes en candidates. Devuelve ranked_ids ordenados por afinidad con el perfil. No inventes IDs. Prioriza variedad y evita títulos ya vistos. Devuelve máximo 48 IDs.",
            input: contextText,
            text: AITextConfiguration(format: AIFormat(
                type: "json_schema",
                name: "movie_ranking",
                strict: true,
                schema: AIJSONSchema(
                    type: "object",
                    properties: ["ranked_ids": AIJSONProperty(type: "array", items: AIJSONItem(type: "string"))],
                    required: ["ranked_ids"],
                    additionalProperties: false
                )
            ))
        )
        guard let endpoint = URL(string: "https://api.openai.com/v1/responses") else { throw NetworkError.invalidURL }
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 18
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(payload)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw NetworkError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else { throw NetworkError.badStatus(http.statusCode) }
        let result = try JSONDecoder().decode(AIResponse.self, from: data)
        let content = result.output.flatMap { $0.content ?? [] }
        guard let outputText = content.first(where: { $0.type == "output_text" })?.text,
              let outputData = outputText.data(using: .utf8) else { throw NetworkError.invalidResponse }
        let ranking = try JSONDecoder().decode(AIRanking.self, from: outputData)
        let byID = Dictionary(uniqueKeysWithValues: limited.map { ($0.id, $0) })
        var seen: Set<String> = []
        let ranked = ranking.rankedIDs.compactMap { id -> MediaItem? in
            guard let media = byID[id], seen.insert(id).inserted else { return nil }
            return media
        }
        return ranked + limited.filter { !seen.contains($0.id) }
    }
}

private struct MovieCandidate: Encodable {
    let id: String
    let title: String
    let genres: [String]
    let synopsis: String
}

private struct RecommendationContext: Encodable {
    let preferences: String
    let preferredGenres: [String]
    let favorites: [String]
    let watched: [String]
    let recentlyPlayed: [String]
    let candidates: [MovieCandidate]
}

private struct AIRequest: Encodable {
    let model: String
    let instructions: String
    let input: String
    let text: AITextConfiguration
}

private struct AITextConfiguration: Encodable {
    let format: AIFormat
}

private struct AIFormat: Encodable {
    let type: String
    let name: String
    let strict: Bool
    let schema: AIJSONSchema
}

private struct AIJSONSchema: Encodable {
    let type: String
    let properties: [String: AIJSONProperty]
    let required: [String]
    let additionalProperties: Bool

    enum CodingKeys: String, CodingKey {
        case type, properties, required
        case additionalProperties = "additionalProperties"
    }
}

private struct AIJSONProperty: Encodable {
    let type: String
    let items: AIJSONItem
}

private struct AIJSONItem: Encodable {
    let type: String
}

private struct AIResponse: Decodable {
    let output: [AIOutput]
}

private struct AIOutput: Decodable {
    let content: [AIContent]?
}

private struct AIContent: Decodable {
    let type: String
    let text: String?
}

private struct AIRanking: Decodable {
    let rankedIDs: [String]

    enum CodingKeys: String, CodingKey {
        case rankedIDs = "ranked_ids"
    }
}
