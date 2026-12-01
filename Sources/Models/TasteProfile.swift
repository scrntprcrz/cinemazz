import Foundation

struct TasteProfile: Codable, Equatable, Sendable {
    var favoriteItems: [MediaItem] = []
    var watchedItems: [MediaItem] = []
    var recentlyPlayed: [MediaItem]?
    var dislikedIDs: Set<String> = []
    var preferredGenres: Set<Int> = []
    var excludedGenres: Set<Int> = []
    var description: String = "Me gustan las historias inteligentes y entretenidas."
    var hideWatched: Bool = false

    var favoriteIDs: Set<String> {
        Set(favoriteItems.map(\.id))
    }

    var watchedIDs: Set<String> {
        Set(watchedItems.map(\.id))
    }
}

struct Genre: Identifiable, Sendable {
    let id: Int
    let name: String
}

enum MediaGenres {
    static let names: [Genre] = [
        Genre(id: 28, name: "Acción"), Genre(id: 12, name: "Aventura"), Genre(id: 16, name: "Animación"), Genre(id: 35, name: "Comedia"),
        Genre(id: 80, name: "Crimen"), Genre(id: 99, name: "Documental"), Genre(id: 18, name: "Drama"), Genre(id: 10751, name: "Familia"),
        Genre(id: 14, name: "Fantasía"), Genre(id: 27, name: "Terror"), Genre(id: 9648, name: "Misterio"), Genre(id: 10749, name: "Romance"),
        Genre(id: 878, name: "Ciencia ficción"), Genre(id: 53, name: "Suspenso"), Genre(id: 10752, name: "Bélica"), Genre(id: 37, name: "Western")
    ]

    static func normalized(_ ids: [Int]) -> [Int] {
        Array(Set(ids.flatMap { id -> [Int] in
            switch id {
            case 10759: return [28, 12] // TV: Action & Adventure
            case 10765: return [878, 14] // TV: Sci-Fi & Fantasy
            case 10762: return [10751]  // Kids
            case 10768: return [10752]  // War & Politics
            default: return [id]
            }
        })).sorted()
    }

    static func name(for id: Int) -> String {
        names.first { $0.id == id }?.name ?? "Género \(id)"
    }
}

extension MediaGenres {
    static func popcornID(_ name: String) -> Int? {
        let ids = [
            "action": 28, "adventure": 12, "animation": 16, "comedy": 35, "crime": 80, "documentary": 99,
            "drama": 18, "family": 10751, "fantasy": 14, "horror": 27, "mystery": 9648, "romance": 10749,
            "science fiction": 878, "sci-fi": 878, "thriller": 53, "war": 10752, "western": 37, "history": 36,
            "music": 10402, "action & adventure": 10759
        ]
        return ids[name.lowercased().replacingOccurrences(of: "_", with: " ")]
    }
}
