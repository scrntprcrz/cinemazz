import XCTest
@testable import cinemazz

final class LocalTasteRankerTests: XCTestCase {
    func testPreferredGenreRanksFirst() {
        let action = MediaItem(tmdbID: 1, kind: .movie, title: "Acción", overview: "", posterPath: nil, backdropPath: nil, releaseDate: nil, genreIDs: [28], rating: 6, demoURL: nil)
        let drama = MediaItem(tmdbID: 2, kind: .movie, title: "Drama", overview: "", posterPath: nil, backdropPath: nil, releaseDate: nil, genreIDs: [18], rating: 8, demoURL: nil)
        var taste = TasteProfile()
        taste.preferredGenres = [28]
        XCTAssertEqual(LocalTasteRanker().rank([drama, action], for: taste).first?.id, action.id)
    }

    func testDislikedAndExcludedAreRemoved() {
        let first = MediaItem(tmdbID: 1, kind: .movie, title: "Uno", overview: "", posterPath: nil, backdropPath: nil, releaseDate: nil, genreIDs: [18], rating: 5, demoURL: nil)
        let second = MediaItem(tmdbID: 2, kind: .movie, title: "Dos", overview: "", posterPath: nil, backdropPath: nil, releaseDate: nil, genreIDs: [27], rating: 8, demoURL: nil)
        var taste = TasteProfile()
        taste.excludedGenres = [27]
        taste.dislikedIDs = [first.id]
        XCTAssertTrue(LocalTasteRanker().rank([first, second], for: taste).isEmpty)
    }

    func testWatchHistoryInfluencesRecommendations() {
        let adventure = MediaItem(tmdbID: 8, kind: .movie, title: "Aventura", overview: "", posterPath: nil, backdropPath: nil, releaseDate: nil, genreIDs: [12], rating: 7, demoURL: nil)
        let drama = MediaItem(tmdbID: 9, kind: .movie, title: "Drama", overview: "", posterPath: nil, backdropPath: nil, releaseDate: nil, genreIDs: [18], rating: 7, demoURL: nil)
        var profile = TasteProfile()
        profile.recentlyPlayed = [drama]
        XCTAssertEqual(LocalTasteRanker().rank([adventure, drama], for: profile).first?.id, drama.id)
    }
}
