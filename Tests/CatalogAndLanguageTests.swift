import XCTest
@testable import cinemazz

final class CatalogAndLanguageTests: XCTestCase {
    func testFiveCalendarDaysUseLocalMidnightAndExcludeUpcoming() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Guayaquil"))
        let time = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-11-18T03:30:00Z"))
        let window = ReleaseWindow(now: time, calendar: calendar)
        XCTAssertEqual(window.days, ["2026-11-17", "2026-11-16", "2026-11-15", "2026-11-14", "2026-11-13", "2026-11-12"])
        XCTAssertTrue(window.includes("2026-11-13T00:00:00Z"))
        XCTAssertTrue(window.includes("2026-11-12"))
        XCTAssertFalse(window.includes("2026-11-11"))
        XCTAssertTrue(window.includes(time.addingTimeInterval(-5 * 86_400)))
        XCTAssertFalse(window.includes(time.addingTimeInterval(-5 * 86_400 - 1)))
        XCTAssertFalse(window.includes("2026-11-18"))
        XCTAssertFalse(window.includes("2026"))
    }

    func testOlderPagesContinueWithoutDuplicatingDays() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Guayaquil"))
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-11-18T14:00:00Z"))
        let newest = ReleaseWindow(now: now, calendar: calendar)
        let older = ReleaseWindow(now: now, calendar: calendar, olderBy: newest.days.count)
        XCTAssertEqual(newest.days.last, "2026-11-13")
        XCTAssertEqual(older.days, ["2026-11-12", "2026-11-11", "2026-11-10", "2026-11-09", "2026-11-08"])
        XCTAssertTrue(Set(newest.days).isDisjoint(with: older.days))
    }

    func testSearchFiltersRetainMatchingGenreAndDate() {
        func item(_ id: Int, _ date: String, genre: Int) -> MediaItem {
            MediaItem(tmdbID: id, kind: .movie, title: "Test", overview: "", posterPath: nil, backdropPath: nil,
                      releaseDate: date, genreIDs: [genre], rating: 0, demoURL: nil)
        }
        var filters = SearchFilters()
        filters.period = .year(2026)
        filters.genre = 16
        let results = filters.apply([item(1, "2026-01-01", genre: 16), item(2, "2026-03-10", genre: 16),
                                     item(3, "2025-01-01", genre: 16), item(4, "2026-03-01", genre: 28)])
        XCTAssertEqual(results.map(\.tmdbID), [2, 1])
    }

    func testSearchPlacesExactTitleAndHigherRatingBeforeSpinoffs() {
        func item(_ id: Int, _ title: String, _ rating: Double) -> MediaItem {
            MediaItem(tmdbID: id, kind: .series, title: title, overview: "", posterPath: nil, backdropPath: nil,
                      releaseDate: nil, genreIDs: [], rating: rating, demoURL: nil)
        }
        let results = SearchFilters().rank([item(1, "Rick and Morty: The Anime", 8),
                                           item(2, "Rick and Morty", 0), item(3, "Rick and Morty", 9)],
                                          query: "Rick and Morty")
        XCTAssertEqual(results.map(\.tmdbID), [3, 2, 1])
    }

    func testRegionalLanguageLabelsAndPreferenceOrder() {
        XCTAssertEqual(MediaLanguage.infer(code: "es-MX"), .latinAmerican)
        XCTAssertEqual(MediaLanguage.infer(code: "es", title: "Español latino"), .latinAmerican)
        XCTAssertEqual(MediaLanguage.infer(code: "es-ES"), .spanishSpain)
        XCTAssertEqual(MediaLanguage.infer(code: "spa"), .unspecifiedSpanish)
        XCTAssertEqual(ReleaseInfo.languages(in: "Movie.2025.1080p.DUAL.MULTI.x265"), [])
        XCTAssertEqual(ReleaseInfo.languages(in: "Movie.1080p.Latino.Castellano.ENG"), [.latinAmerican, .spanishSpain, .english])
        XCTAssertEqual(LanguagePreferences.sanitized([.english, .english]), [.english, .latinAmerican, .spanishSpain])
    }

    func testSourceRankPreservesFileIndicesAndNormalizesHashes() throws {
        let hex = "dd8255ecdc7ca55fb0bbf81323d87062db1f6d1c"
        let first = try XCTUnwrap(StreamSource.magnet(hash: hex, trackers: ["udp://one.example:90/announce"]))
        let second = try XCTUnwrap(StreamSource.magnet(hash: hex.uppercased(), trackers: ["udp://two.example:90/announce"]))
        let a = StreamSource(id: "en", name: "A", description: "", url: first, fileIndex: 0,
                             release: ReleaseInfo(audio: [.english]))
        let b = StreamSource(id: "es", name: "B", description: "", url: second, fileIndex: 0,
                             release: ReleaseInfo(audio: [.spanishSpain]))
        let c = StreamSource(id: "lat", name: "C", description: "", url: second, fileIndex: 1,
                             release: ReleaseInfo(audio: [.latinAmerican]))
        let ranked = StreamSourceService.ordered([a, b, c], preferences: .init())
        XCTAssertEqual(ranked.map(\.id), ["lat", "en"])
        XCTAssertEqual(Set(ranked[1].release?.audio ?? []), [.spanishSpain, .english])
        XCTAssertTrue(ranked[1].url?.absoluteString.contains("two.example") == true)
        let base32 = try XCTUnwrap(URL(string: "magnet:?xt=urn:btih:3WBFL3G4PSSV7MF37AJSHWDQMLNR63I4"))
        XCTAssertEqual(StreamSource.torrentHash(in: base32), hex)
    }

    func testIndexersMatchTheSpecificMovieOrEpisode() {
        XCTAssertTrue(TorrentIndexService.matches("El.Titulo.2025.1080p.Latino", title: "El Título", year: "2025", season: nil, episode: nil))
        XCTAssertFalse(TorrentIndexService.matches("El.Titulo.1980.1080p.Latino", title: "El Título", year: "2025", season: nil, episode: nil))
        XCTAssertTrue(TorrentIndexService.matches("Nombre.S02E05.720p", title: "Nombre", year: nil, season: 2, episode: 5))
        XCTAssertFalse(TorrentIndexService.matches("Nombre.S02E50.720p", title: "Nombre", year: nil, season: 2, episode: 5))
    }

    func testAddonExtrasEncodeReservedCharactersWithoutBreakingTheSeparators() throws {
        let url = try XCTUnwrap(AddonEndpoint.resource(AddonEndpoint.cinemeta, ["catalog", "movie", "top"],
                                                       extras: ["search": "Día & noche/abril", "skip": "50"]))
        XCTAssertTrue(url.absoluteString.hasSuffix("search=D%C3%ADa%20%26%20noche%2Fabril&skip=50.json"))
    }

    func testSubtitleOffsetIsAppliedAgainstPlaybackClock() throws {
        let srt = Data("1\r\n00:00:02,000 --> 00:00:05,000\r\n<i>Hola</i>\r\n".utf8)
        let captions = try SubtitleDocument(data: srt)
        XCTAssertEqual(captions.text(at: 2.10, delay: 0.25), "")
        XCTAssertEqual(captions.text(at: 2.25, delay: 0.25), "Hola")
        XCTAssertEqual(captions.text(at: 1.75, delay: -0.25), "Hola")
        XCTAssertEqual(captions.text(at: 4.75, delay: -0.25), "")
    }

    func testWebVTTASSAndOpenSubtitlesFileHash() throws {
        let web = try SubtitleDocument(data: Data("WEBVTT\n\n00:02.000 --> 00:03.000 align:center\nUno".utf8))
        let ass = try SubtitleDocument(data: Data("[Events]\nFormat: Layer, Start, End, Text\nDialogue: 0,0:00:02.00,0:00:03.00,Dos\\NTres".utf8))
        XCTAssertEqual(web.text(at: 2, delay: 0), "Uno")
        XCTAssertEqual(ass.text(at: 2, delay: 0), "Dos\nTres")
        let empty = Data(repeating: 0, count: 65_536)
        XCTAssertEqual(VideoFingerprint.hash(size: 131_072, head: empty, tail: empty), "0000000000020000")
        XCTAssertTrue(SubtitleCatalogService.releaseMatches("Title.2026.1080p.BluRay.x264-GROUP.srt",
                                                           "Title.2026.1080p.BluRay.x264-GROUP.mkv"))
        XCTAssertFalse(SubtitleCatalogService.releaseMatches("Title.2026.CAM-GRP.srt", "Title.2026.1080p.BluRay.x264-GROUP.mkv"))
    }
}
