import Foundation

struct LocalTasteRanker: Sendable {
    func rank(_ candidates: [MediaItem], for profile: TasteProfile) -> [MediaItem] {
        let recentGenres = (profile.recentlyPlayed ?? []).prefix(24).flatMap(\.genreIDs)
        let recentCounts = Dictionary(recentGenres.map { ($0, 1) }, uniquingKeysWith: +)
        let favoriteGenres = profile.favoriteItems.flatMap(\.genreIDs)
        let favoriteCounts = Dictionary(favoriteGenres.map { ($0, 1) }, uniquingKeysWith: +)
        return candidates
            .filter { !profile.dislikedIDs.contains($0.id) }
            .filter { !profile.hideWatched || !profile.watchedIDs.contains($0.id) }
            .filter { Set($0.genreIDs).isDisjoint(with: profile.excludedGenres) }
            .sorted { left, right in
                let a = score(left, profile: profile, favoriteCounts: favoriteCounts, recentCounts: recentCounts)
                let b = score(right, profile: profile, favoriteCounts: favoriteCounts, recentCounts: recentCounts)
                return a == b ? left.id < right.id : a > b
            }
    }

    private func score(_ media: MediaItem, profile: TasteProfile, favoriteCounts: [Int: Int], recentCounts: [Int: Int]) -> Double {
        let preferredMatches = media.genreIDs.filter { profile.preferredGenres.contains($0) }.count
        let similarToFavorites = media.genreIDs.reduce(0) { $0 + (favoriteCounts[$1] ?? 0) }
        let favoriteBonus = profile.favoriteIDs.contains(media.id) ? 15.0 : 0.0
        let watchedPenalty = profile.watchedIDs.contains(media.id) ? 8.0 : 0.0
        let historyAffinity = media.genreIDs.reduce(0) { $0 + min(5, recentCounts[$1] ?? 0) }
        return Double(historyAffinity) * 0.9 + Double(preferredMatches * 8 + similarToFavorites * 2)
            + min(media.rating, 10) * 0.6
            + favoriteBonus
            - watchedPenalty
    }
}
