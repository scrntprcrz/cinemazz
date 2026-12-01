import Combine
import Foundation

@MainActor
final class SearchViewModel: ObservableObject {
    @Published private(set) var results: [MediaItem] = []
    @Published private(set) var loading = false
    @Published private(set) var errorMessage: String?
    private var searchVersion = UUID()

    func search(_ query: String, hub: CatalogHub, filters: SearchFilters = SearchFilters()) async {
        let version = UUID()
        searchVersion = version
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty || filters != SearchFilters() else {
            results = []
            errorMessage = nil
            loading = false
            return
        }
        loading = true
        defer { if searchVersion == version { loading = false } }
        let fetched = await hub.search(term, filters: filters)
        guard !Task.isCancelled, searchVersion == version else { return }
        results = fetched
        errorMessage = fetched.isEmpty ? "No se encontraron títulos." : nil
    }
}
