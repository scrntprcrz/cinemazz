import XCTest
@testable import cinemazz

final class ProviderRegressionTests: XCTestCase {
    func testSeasonEpisodeIdentityAndRejectsAnimeSpinoff() throws {
        let lookup = try XCTUnwrap(ProductionID("tt2861424", kind: .series, season: 1, episode: 1))
        XCTAssertEqual(lookup.videoID, "tt2861424:1:1")
        XCTAssertTrue(NativeVideoProviders.exactRelease("Rick.and.Morty.S01E01.Pilot.1080p", title: "Rick and Morty", year: "2013", lookup: lookup))
        XCTAssertFalse(NativeVideoProviders.exactRelease("Rick.and.Morty.The.Anime.S01E01.1080p", title: "Rick and Morty", year: "2013", lookup: lookup))
        XCTAssertFalse(NativeVideoProviders.exactRelease("Rick.and.Morty.S01E010.1080p", title: "Rick and Morty", year: "2013", lookup: lookup))
        XCTAssertNil(ProductionID("tt2861424:1:1", kind: .movie, season: nil, episode: nil))
        XCTAssertNil(ProductionID("tt2861424", kind: .series, season: 1, episode: nil))
    }

    func testMetadataFallbackIncludesExactSourceAndPublicCache() throws {
        let exact = URLQueryItem(name: "xs", value: "https://webtorrent.io/torrents/sintel.torrent")
        let unsupported = URLQueryItem(name: "as", value: "http://example.com/file.torrent")
        let urls = TorrentSession.metadataURLs([exact, unsupported, exact], hash: PublicFilms.bunnyHash)
        XCTAssertEqual(urls.count, 2)
        XCTAssertEqual(urls.first?.host, "webtorrent.io")
        XCTAssertEqual(urls.last?.host, "itorrents.org")
    }

    func testNativeSubtitleArchiveReadsDeflatedTextAndRejectsCorruption() throws {
        let encoded = "UEsDBBQAAAAIAPGGcl02LJ0TJgAAAC4AAAANAAAAc3VidGl0dWxvLnNydDPkMjCwAiFDHQMDAwVdXTsFqIAxSIDLIz8nUSE5My81N7GqigsAUEsBAhQDFAAAAAgA8YZyXTYsnRMmAAAALgAAAA0AAAAAAAAAAAAAAIABAAAAAHN1YnRpdHVsby5zcnRQSwUGAAAAAAEAAQA7AAAAUQAAAAAA"
        var bytes = try XCTUnwrap(Data(base64Encoded: encoded))
        let document = try SubtitleArchive.document(bytes)
        XCTAssertEqual(document.text(at: 2, delay: 0), "Hola cinemazz")
        bytes[50] ^= 0xff
        XCTAssertThrowsError(try SubtitleArchive.document(bytes))
        XCTAssertThrowsError(try SubtitleArchive.document(bytes.prefix(40)))
    }

    func testYifyAdapterRetainsSpanishAsGenericAndBuildsDownload() {
        let html = #"<table><tr><td><span class="sub-lang">Spanish</span></td><td><a href="/subtitles/interstellar-spanish-yify-123">Descargar</a></td></tr></table>"#
        let entries = NativeSubtitleProvider.parse(html)
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries.first?.language, .unspecifiedSpanish)
        XCTAssertEqual(entries.first?.url.path, "/subtitle/interstellar-spanish-yify-123.zip")
    }

    func testSubtitleListMakesRoomForEveryProviderAndPreservesHashPriority() throws {
        let url = try XCTUnwrap(URL(string: "https://example.com/caption"))
        let primary = (0..<40).map { index in
            SubtitleCandidate(id: "a\(index)", url: url.appendingPathComponent("a\(index)"), name: "Release \(index)",
                              provider: "Principal", language: .unspecifiedSpanish, languageLabel: "Español", match: .title)
        }
        let secondary = SubtitleCandidate(id: "yify", url: url.appendingPathComponent("yify"), name: "Otro",
                                          provider: "YIFY", language: .unspecifiedSpanish, languageLabel: "Español", match: .title)
        let exact = SubtitleCandidate(id: "hash", url: url.appendingPathComponent("hash"), name: "Mismo archivo",
                                      provider: "Principal", language: .unspecifiedSpanish, languageLabel: "Español", match: .hash)
        let ranked = SubtitleCatalogService.ordered(primary + [secondary, exact], preferences: LanguagePreferences())
        XCTAssertEqual(ranked.first?.id, "hash")
        XCTAssertTrue(ranked.prefix(3).contains { $0.id == "yify" })
        XCTAssertEqual(ranked.count, 20)
    }

    func testFallbackRotatesAfterSelectionAndSkipsPreviouslyFailedHashes() throws {
        let first = try XCTUnwrap(StreamSource.magnet(hash: String(repeating: "a", count: 40)))
        let second = try XCTUnwrap(StreamSource.magnet(hash: String(repeating: "b", count: 40)))
        let third = try XCTUnwrap(StreamSource.magnet(hash: String(repeating: "c", count: 40)))
        let a = StreamSource(id: "a", name: "A", description: "", url: first)
        let b = StreamSource(id: "b", name: "B", description: "", url: second)
        let c = StreamSource(id: "c", name: "C", description: "", url: third)
        let duplicate = StreamSource(id: "replica-a", name: "Replica", description: "", url: first)
        let remaining = StreamSourceService.fallbackSources(after: b, among: [a, b, duplicate, c],
                                                            failed: [a.connectionIdentity])
        XCTAssertEqual(remaining.map(\.id), ["c"])
        XCTAssertEqual(StreamSourceService.fallbackSources(after: b, among: [a, b, c], failed: []).map(\.id), ["c", "a"])
        XCTAssertTrue(StreamSourceService.fallbackSources(after: c, among: [a, b, c],
                                                         failed: [a.connectionIdentity, b.connectionIdentity]).isEmpty)
    }

    func testVLCGenericSpanishNameDoesNotAssertSpain() {
        XCTAssertEqual(MediaLanguage.infer(code: "spa", title: "Spanish; Castilian · 6 canales"), .unspecifiedSpanish)
        XCTAssertEqual(MediaLanguage.infer(code: "Spanish; Castilian", title: "Audio 2"), .unspecifiedSpanish)
        XCTAssertEqual(MediaLanguage.infer(code: "es-ES", title: "Spanish; Castilian"), .spanishSpain)
        XCTAssertEqual(MediaLanguage.infer(code: "es-MX", title: "Spanish; Castilian"), .latinAmerican)
        XCTAssertEqual(MediaLanguage.infer(code: "spa", title: "Castellano 5.1"), .spanishSpain)
        XCTAssertEqual(ReleaseInfo.languages(in: "Spanish; Castilian"), [.unspecifiedSpanish])
    }
}
