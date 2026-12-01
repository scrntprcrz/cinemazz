import Foundation
import Combine

@MainActor
final class SettingsStore: ObservableObject {
    @Published var viewingContext: ViewingContext {
        didSet { if let data = try? JSONEncoder().encode(viewingContext) { UserDefaults.standard.set(data, forKey: "viewingContext") } }
    }

    @Published var automaticallyTryNextSource: Bool {
        didSet { UserDefaults.standard.set(automaticallyTryNextSource, forKey: "automaticallyTryNextSource") }
    }

    @Published var tmdbToken: String {
        didSet { SecureStore.write(tmdbToken.trimmingCharacters(in: .whitespacesAndNewlines), account: "tmdb") }
    }

    @Published var openAIKey: String {
        didSet { SecureStore.write(openAIKey.trimmingCharacters(in: .whitespacesAndNewlines), account: "openai") }
    }

    @Published var popcornAddress: String {
        didSet { UserDefaults.standard.set(popcornAddress, forKey: "popcornAddress") }
    }

    @Published var addonManifests: String {
        didSet { UserDefaults.standard.set(addonManifests, forKey: "addonManifests") }
    }

    @Published var languagePreferences: LanguagePreferences {
        didSet {
            if let data = try? JSONEncoder().encode(languagePreferences) {
                UserDefaults.standard.set(data, forKey: "mediaLanguages")
            }
        }
    }

    @Published var indexerFeeds: String {
        didSet { SecureStore.write(indexerFeeds, account: "indexerFeeds") }
    }

    @Published var useRemoteAI: Bool {
        didSet { UserDefaults.standard.set(useRemoteAI, forKey: "useRemoteAI") }
    }

    @Published var aiModel: String {
        didSet { UserDefaults.standard.set(aiModel, forKey: "aiModel") }
    }

    var catalogHub: CatalogHub { CatalogHub(popcorn: popcornAddress, addons: addonManifests, tmdbToken: tmdbToken) }

    init() {
        viewingContext = UserDefaults.standard.data(forKey: "viewingContext")
            .flatMap { try? JSONDecoder().decode(ViewingContext.self, from: $0) } ?? ViewingContext()
        automaticallyTryNextSource = UserDefaults.standard.object(forKey: "automaticallyTryNextSource") as? Bool ?? true
#if DEBUG
        if let value = ProcessInfo.processInfo.environment["CINEMAZZ_AUTO_FALLBACK"] { automaticallyTryNextSource = value == "1" }
#endif
        tmdbToken = SecureStore.read("tmdb")
        openAIKey = SecureStore.read("openai")
        popcornAddress = UserDefaults.standard.string(forKey: "popcornAddress") ?? PopcornService.defaultAddress
        addonManifests = UserDefaults.standard.string(forKey: "addonManifests") ?? ""
        var preferred = UserDefaults.standard.data(forKey: "mediaLanguages")
            .flatMap { try? JSONDecoder().decode(LanguagePreferences.self, from: $0) } ?? LanguagePreferences()
        preferred.audio = LanguagePreferences.sanitized(preferred.audio)
        preferred.subtitles = LanguagePreferences.sanitized(preferred.subtitles)
        languagePreferences = preferred
        indexerFeeds = SecureStore.read("indexerFeeds")
        useRemoteAI = UserDefaults.standard.bool(forKey: "useRemoteAI")
        aiModel = UserDefaults.standard.string(forKey: "aiModel") ?? "gpt-4.1-mini"
    }
}
