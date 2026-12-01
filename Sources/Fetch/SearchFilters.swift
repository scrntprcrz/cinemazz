import Foundation

struct SearchFilters: Equatable, Sendable {
    enum Catalog: String, CaseIterable, Identifiable, Sendable {
        case all = "Todos los catálogos"
        case cinemeta = "Cinemeta"
        case popcorn = "Popcorn"
        case addons = "Complementos"
        case tmdb = "TMDB"
        case yts = "YTS"
        case tvmaze = "TVmaze"
        var id: Self { self }
    }

    enum Period: Equatable, Sendable {
        case any, lastDays(Int), year(Int)

        var label: String {
            switch self {
            case .any: "Cualquier fecha"
            case .lastDays(let days): "Últimos \(days) días"
            case .year(let year): String(year)
            }
        }
    }

    var catalog = Catalog.all
    var kind: MediaItem.Kind?
    var genre: Int?
    var period = Period.any

    func rank(_ values: [MediaItem], query: String) -> [MediaItem] {
        func normalized(_ text: String) -> String {
            text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
                .split { !$0.isLetter && !$0.isNumber }.joined(separator: " ")
        }
        let term = normalized(query)
        guard !term.isEmpty, period == .any else { return values }
        return values.enumerated().map { index, item in
            let title = normalized(item.title)
            let match: Int
            if title == term { match = 0 }
            else if title.hasPrefix(term + " ") { match = 1 }
            else if title.contains(term) { match = 2 }
            else { match = 3 }
            return (item, match, index)
        }.sorted {
            if $0.1 != $1.1 { return $0.1 < $1.1 }
            if $0.0.rating != $1.0.rating { return $0.0.rating > $1.0.rating }
            return $0.2 < $1.2
        }.map(\.0)
    }

    func apply(_ values: [MediaItem], now: Date = .now, calendar: Calendar = .autoupdatingCurrent) -> [MediaItem] {
        let today = calendar.startOfDay(for: now)
        func day(_ offset: Int) -> String {
            let date = calendar.date(byAdding: .day, value: offset, to: today) ?? today
            let parts = calendar.dateComponents([.year, .month, .day], from: date)
            return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
        }
        let filterDate: (MediaItem) -> Bool
        switch period {
        case .any: filterDate = { _ in true }
        case .year(let year): filterDate = { $0.year == String(year) }
        case .lastDays(let count):
            let first = day(-count)
            let last = day(0)
            filterDate = { item in
                guard let date = item.releaseDate, date.count >= 10 else { return false }
                let formatted = String(date.prefix(10))
                return first <= formatted && formatted <= last
            }
        }
        let result = values.filter { item in
            (kind == nil || item.kind == kind) && (genre == nil || genre.map(item.genreIDs.contains) == true) && filterDate(item)
        }
        if case .any = period { return result }
        return result.enumerated().sorted {
            let first = $0.element.releaseDate ?? ""
            let second = $1.element.releaseDate ?? ""
            return first == second ? $0.offset < $1.offset : first > second
        }.map(\.element)
    }
}
