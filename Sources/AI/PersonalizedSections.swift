import Foundation
import CryptoKit

struct ViewingContext: Codable, Equatable, Sendable {
    var kind = "Cualquiera"
    var mood = "Lo que encaje conmigo"
    var discovery = "Mis gustos habituales"
}

struct TasteSectionRule: Identifiable, Sendable {
    let id: String
    let title: String
    let question: String
    let threshold: Double
}

struct PersonalizationResult: Codable, Sendable {
    var sections: [MediaSection]
    var usedLaya: Bool
}

actor PersonalizedSections {
    private struct Cache: Codable { let key: String; let result: PersonalizationResult }
    private let cacheURL = URL.cachesDirectory.appendingPathComponent("cinemazz-taste-sections.json")
    private var savedKey = ""
    private var saved: PersonalizationResult?

    func build(catalog: [MediaSection], profile: TasteProfile, history: [WatchRecord], context: ViewingContext) async -> PersonalizationResult {
        let usefulHistory = history.filter { $0.completed || $0.position >= 600 }.prefix(20)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        var profileObject = ((try? encoder.encode(profile)).flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]) ?? [:]
        profileObject["preferredGenres"] = profile.preferredGenres.sorted()
        profileObject["excludedGenres"] = profile.excludedGenres.sorted()
        profileObject["dislikedIDs"] = profile.dislikedIDs.sorted()
        let key = (try? JSONSerialization.data(withJSONObject: profileObject, options: .sortedKeys).base64EncodedString()) ?? ""
        let payload = "laya-sections-v3" + key + String(describing: context) + catalog.flatMap(\.items).map { $0.catalogIdentity + $0.overview }.joined()
            + usefulHistory.map { $0.id + String($0.completed) }.joined()
        let fingerprint = SHA256.hash(data: Data(payload.utf8)).map { String(format: "%02x", $0) }.joined()
        if fingerprint == savedKey, let saved { return saved }
        if let data = try? Data(contentsOf: cacheURL), let cache = try? JSONDecoder().decode(Cache.self, from: data), cache.key == fingerprint {
            savedKey = fingerprint; saved = cache.result
            Diagnostics.event("gustos", "secciones desde caché local")
            return cache.result
        }
        Diagnostics.event("gustos", "evaluando catálogo con preferencias e historial")
        var seen = Set<String>()
        let hidden = Set(profile.watchedItems.map(\.catalogIdentity))
        let candidates = catalog.flatMap(\.items).filter {
            seen.insert($0.catalogIdentity).inserted && $0.id != MediaItem.sample.id &&
            !profile.dislikedIDs.contains($0.id) && (!profile.hideWatched || !hidden.contains($0.catalogIdentity)) &&
            Set(MediaGenres.normalized($0.genreIDs)).isDisjoint(with: profile.excludedGenres) &&
            (context.kind == "Cualquiera" || (context.kind == "Película" ? $0.kind == .movie : $0.kind == .series))
        }
        var signals: [Int: Double] = [:]
        for genre in profile.preferredGenres { signals[genre, default: 0] += 5 }
        for item in profile.watchedItems { for genre in MediaGenres.normalized(item.genreIDs) { signals[genre, default: 0] += 2 } }
        for item in profile.favoriteItems { for genre in MediaGenres.normalized(item.genreIDs) { signals[genre, default: 0] += 5 } }
        for record in usefulHistory { for genre in MediaGenres.normalized(record.media.genreIDs) { signals[genre, default: 0] += record.completed ? 3 : 1 } }
        func affinity(_ media: MediaItem) -> Double {
            let normalized = MediaGenres.normalized(media.genreIDs)
            let dot = normalized.reduce(0.0) { $0 + (signals[$1] ?? 0) }
            let norm = sqrt(signals.values.reduce(0) { $0 + $1 * $1 }) * sqrt(Double(max(1, normalized.count)))
            return norm > 0 ? min(1, dot / norm) : 0.5
        }
        let shortlist = Array(candidates.sorted {
            let a = affinity($0) * 0.8 + $0.rating / 50
            let b = affinity($1) * 0.8 + $1.rating / 50
            return a == b ? $0.catalogIdentity < $1.catalogIdentity : a > b
        }.prefix(16))
        var rules = [TasteSectionRule(id: "my-tastes", title: "Según mis gustos", question: "¿Coincide este título con los gustos del usuario?", threshold: 0.60),
                     TasteSectionRule(id: "tonight", title: "Para ver hoy", question: "¿Encaja este título con lo que quiere ver hoy?", threshold: 0.65),
                     TasteSectionRule(id: "discovery", title: "Para descubrir", question: "¿Le gustaría descubrir este título?", threshold: 0.65)]
        if let anchor = profile.favoriteItems.first ?? usefulHistory.first?.media {
            rules.insert(TasteSectionRule(id: "because", title: "\(profile.favoriteItems.isEmpty ? "Porque viste" : "Porque te gustó") \(anchor.title)",
                question: "¿Se parece al título que disfrutó el usuario?", threshold: 0.65), at: 1)
        }
        let liked = profile.preferredGenres.sorted().map(MediaGenres.name(for:)).joined(separator: ", ")
        let anchor = (profile.favoriteItems.first ?? usefulHistory.first?.media)?.title ?? ""
        let dominant = signals.sorted { $0.value > $1.value }.prefix(4).map { MediaGenres.name(for: $0.key) }.joined(separator: ", ")
        let engine: LayaEngine?
        do { engine = try LayaEngine() }
        catch { engine = nil; Diagnostics.event("gustos", "Laya no disponible · \(error.localizedDescription)") }
        var output: [MediaSection] = []
        let start = ContinuousClock.now
        for rule in rules {
            var ranked: [(MediaItem, Double)] = []
            for item in shortlist {
                if Task.isCancelled { return PersonalizationResult(sections: [], usedLaya: false) }
                let genres = MediaGenres.normalized(item.genreIDs).map(MediaGenres.name(for:)).joined(separator: ", ")
                // Place explicit preferences and item data first within the 96-token model budget.
                let contextText: String
                switch rule.id {
                case "because": contextText = "Disfrutó: \(anchor). Historial: \(dominant)."
                case "tonight": contextText = "Hoy: \(context.mood). Gustos: \(liked)."
                case "discovery": contextText = "\(context.discovery). Gustos: \(liked.isEmpty ? dominant : liked)."
                default: contextText = "Gustos: \(liked.isEmpty ? dominant : liked). \(String(profile.description.prefix(100)))"
                }
                let videoText = "\(item.title). \(genres). \(String(item.overview.prefix(240)))"
                let decision: Double
                if let engine {
                    do { decision = try autoreleasepool { try engine.probability(question: rule.question, state: contextText, candidate: videoText) } }
                    catch { Diagnostics.event("gustos", "decisión descartada · \(rule.id)"); continue }
                } else { decision = affinity(item) }
                guard decision >= rule.threshold else { continue }
                let score = decision * 0.5 + affinity(item) * 0.35 + min(10, max(0, item.rating)) / 10 * 0.15
                ranked.append((item, score))
            }
            ranked.sort { $0.1 == $1.1 ? $0.0.catalogIdentity < $1.0.catalogIdentity : $0.1 > $1.1 }
            if !ranked.isEmpty {
                output.append(MediaSection(id: rule.id, title: rule.title, items: ranked.prefix(12).map(\.0)))
            }
            Diagnostics.event("gustos", "\(rule.id) · umbral \(rule.threshold) · \(ranked.count)/\(shortlist.count) candidatos · \(engine == nil ? "local" : "Laya Core ML")")
        }
        Diagnostics.event("gustos", "secciones \(output.count) · \(start.duration(to: .now)) · historial útil \(usefulHistory.count)")
        let result = PersonalizationResult(sections: output, usedLaya: engine != nil)
        savedKey = fingerprint
        saved = result
        if let data = try? JSONEncoder().encode(Cache(key: fingerprint, result: result)), data.count < 500_000 {
            try? data.write(to: cacheURL, options: .atomic)
        }
        return result
    }
}
