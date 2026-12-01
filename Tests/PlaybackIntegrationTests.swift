import XCTest
@testable import cinemazz

final class PlaybackIntegrationTests: XCTestCase {
    func testHTTPRanges() {
        XCTAssertEqual(ByteRange.resolve(nil, size: 100), 0..<100)
        XCTAssertEqual(ByteRange.resolve("Range: bytes=0-1", size: 100), 0..<2)
        XCTAssertEqual(ByteRange.resolve("Range: bytes=99-", size: 100), 99..<100)
        XCTAssertEqual(ByteRange.resolve("Range: bytes=-4", size: 100), 96..<100)
        XCTAssertEqual(ByteRange.resolve("Range: bytes=90-1000000", size: 100), 90..<100)
        XCTAssertNil(ByteRange.resolve("Range: bytes=100-", size: 100))
        XCTAssertNil(ByteRange.resolve("Range: bytes=9-4", size: 100))
        XCTAssertNil(ByteRange.resolve("Range: bytes=0-1,5-6", size: 100))
    }

    func testPublicSampleHasAnIndependentPeerOnlyOption() throws {
        let sources = PublicFilms.sources
        let peer = try XCTUnwrap(sources.first { $0.id == "bunny-peers" })
        let web = try XCTUnwrap(sources.first { $0.id == "bunny-magnet" })
        XCTAssertTrue(peer.isPlayable)
        XCTAssertTrue(web.isPlayable)
        XCTAssertTrue(peer.isTorrent)
        XCTAssertTrue(web.isTorrent)
        XCTAssertFalse(try XCTUnwrap(peer.url).absoluteString.contains("ws="))
        XCTAssertTrue(try XCTUnwrap(web.url).absoluteString.contains("ws="))
    }

    func testEpisodeHistoryUsesIndependentIdentities() {
        XCTAssertNotEqual(WatchRecord.id(for: .sample, season: 1, episode: 1),
                          WatchRecord.id(for: .sample, season: 2, episode: 1))
        XCTAssertNotEqual(WatchRecord.id(for: .sample, season: 1, episode: 1),
                          WatchRecord.id(for: .sample, season: 1, episode: 2))
    }
}
