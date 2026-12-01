import Foundation

struct CatalogHub: Sendable {
    let popcorn: String
    let addons: String
    let tmdbToken: String

    func home() async -> [MediaSection] {
        async let enriched = AddonCatalogService().home(manifests: addons)
        async let existing = try? PopcornService(address: popcorn).home()
        async let tmdb = try? TMDBService().home(token: tmdbToken)
        async let native = NativeVideoProviders().ytsCatalog()
        let (new, legacy, optional, movies) = await (enriched, existing, tmdb, native)
        let yts = movies.isEmpty ? [] : [MediaSection(id: "yts:movies", title: "Películas añadidas a YTS", items: movies)]
        return new + yts + (legacy ?? []) + (optional ?? [])
    }

    func search(_ query: String, filters: SearchFilters = SearchFilters()) async -> [MediaItem] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty || filters != SearchFilters() else { return [] }
        let choice = filters.catalog
        return await withTaskGroup(of: (Int, [MediaItem]).self) { group in
            if choice == .all || choice == .cinemeta || choice == .addons {
                group.addTask {
                    let service = AddonCatalogService()
                    let manifests = choice == .cinemeta ? "" : addons
                    if term.isEmpty {
                        let year: Int?
                        switch filters.period {
                        case .year(let selected): year = selected
                        case .lastDays: year = Calendar.current.component(.year, from: .now)
                        case .any: year = nil
                        }
                        if let year, choice != .addons {
                            let kinds = filters.kind.map { [$0] } ?? [.movie, .series]
                            let yearItems = await withTaskGroup(of: [MediaItem].self) { pages in
                                for kind in kinds {
                                    pages.addTask { await service.yearCatalog(kind, year: String(year)) }
                                }
                                var result: [MediaItem] = []
                                for await page in pages { result += page }
                                return result
                            }
                            return (0, yearItems)
                        }
                        return (0, await service.home(manifests: manifests, includeCinemeta: choice != .addons).flatMap(\.items))
                    }
                    return (0, await service.search(term, manifests: manifests, includeCinemeta: choice != .addons))
                }
            }
            if choice == .all || choice == .popcorn {
                group.addTask {
                    let service = PopcornService(address: popcorn)
                    if term.isEmpty { return (1, (try? await service.home())?.flatMap(\.items) ?? []) }
                    return (1, (try? await service.search(term)) ?? [])
                }
            }
            if !tmdbToken.isEmpty && (choice == .all || choice == .tmdb) {
                group.addTask {
                    let service = TMDBService()
                    if term.isEmpty { return (2, (try? await service.home(token: tmdbToken))?.flatMap(\.items) ?? []) }
                    return (2, (try? await service.search(query: term, token: tmdbToken)) ?? [])
                }
            }
            if (choice == .all || choice == .yts) && filters.kind != .series && (!term.isEmpty || choice == .yts) {
                group.addTask {
                    let year: Int?
                    if case .year(let selected) = filters.period { year = selected } else { year = nil }
                    return (3, await NativeVideoProviders().ytsCatalog(query: term, year: year))
                }
            }
            if (choice == .all || choice == .tvmaze) && filters.kind != .movie {
                group.addTask { (4, await RecentReleaseService(hub: self).searchShows(term)) }
            }
            var batches: [(Int, [MediaItem])] = []
            for await batch in group { batches.append(batch) }
            let candidates = Self.unique(batches.sorted { $0.0 < $1.0 }.flatMap(\.1))
            let results = filters.rank(filters.apply(candidates), query: term)
            Diagnostics.event("busqueda", "\(batches.map { $0.1.count }) por catálogo · \(results.count) resultados filtrados")
            return results
        }
    }

    static func unique(_ values: [MediaItem]) -> [MediaItem] {
        var imdbs = Set<String>()
        var ids = Set<String>()
        return values.filter { item in
            if ids.contains(item.id) || imdbs.contains(item.catalogIdentity) { return false }
            ids.insert(item.id)
            imdbs.insert(item.catalogIdentity)
            return true
        }
    }
}
