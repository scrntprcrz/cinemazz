import Foundation

struct MediaSourceResolver: Sendable {
    let manifests: String
    let feeds: String
    let preferences: LanguagePreferences

    func resolve(media: MediaItem, imdbID: String?, season: Int?, episode: TVEpisode?,
                 popcorn: [StreamSource]) async -> [StreamSource] {
        let context = [imdbID ?? media.catalogIdentity, season.map { "T\($0)" }, episode.map { "E\($0.episodeNumber)" }]
            .compactMap { $0 }.joined(separator: " ")
        let before = Date()
        async let extra = StreamSourceService().sources(imdbID: imdbID ?? "", kind: media.kind, episode: episode, season: season,
                                                        manifests: manifests, originalManifest: media.addonManifest,
                                                        originalID: media.addonID)
        async let indexed = TorrentIndexService().sources(for: media, episode: episode, season: season, feeds: feeds)
        let (addons, index) = await (extra, indexed)
        let found = StreamSourceService.ordered(popcorn + addons + index, preferences: preferences)
        let time = Int(Date().timeIntervalSince(before) * 1000)
        Diagnostics.event("fuentes", "\(context) · Popcorn \(popcorn.count) · Stremio \(addons.count) · indexadores \(index.count) · total \(found.count) · \(time) ms")
        return found
    }
}
