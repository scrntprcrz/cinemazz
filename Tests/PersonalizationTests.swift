import XCTest
@testable import cinemazz

final class PersonalizationTests: XCTestCase {
    func testTelevisionGenresMatchMovieGenrePreferences() {
        XCTAssertTrue(Set(MediaGenres.normalized([10759])).contains(28))
        XCTAssertFalse(Set(MediaGenres.normalized([10765])).isDisjoint(with: [878, 14]))
        XCTAssertEqual(MediaGenres.normalized([10759, 28, 35]), [12, 28, 35])
    }

    func testDownloadProgressKeepsBufferingAliveAndPauseDoesNotFail() {
        var monitor = PlaybackStallMonitor()
        for second in 0...180 {
            XCTAssertFalse(monitor.stalled(now: Double(second), position: 0, downloaded: Int64(second) * 1000,
                playing: false, requested: true, active: true, completed: false))
        }
        XCTAssertTrue(monitor.stalled(now: 226, position: 0, downloaded: 180000,
            playing: false, requested: true, active: true, completed: false))
        XCTAssertFalse(monitor.stalled(now: 500, position: 0, downloaded: 180000,
            playing: false, requested: false, active: true, completed: false))
        XCTAssertFalse(monitor.stalled(now: 510, position: 0, downloaded: 180000,
            playing: false, requested: true, active: true, completed: false))
    }

    func testNativeTokenizerMatchesPinnedPythonTokenizer() throws {
        let root = try XCTUnwrap(Bundle.main.resourceURL?.appendingPathComponent("Laya"))
        let tokenizer = try LayaTokenizer(root: root)
        struct Fixture: Decodable { let text: String; let ids: [Int] }
        let url = try XCTUnwrap(Bundle.main.url(forResource: "laya-tokenizer-fixtures", withExtension: "json"))
        let fixtures = try JSONDecoder().decode([Fixture].self, from: Data(contentsOf: url))
        for fixture in fixtures { XCTAssertEqual(tokenizer.encode(fixture.text), fixture.ids, fixture.text) }
    }

    func testNativeLayaProducesFiniteDifferentDecisions() throws {
        let engine = try LayaEngine()
        let yes = try engine.probability(question: "Is the animal a cat?", state: "The animal is a cat.")
        let no = try engine.probability(question: "Is the animal a cat?", state: "The animal is a dog.")
        print("CINEMAZZ_LAYA cat=\(yes) dog=\(no)")
        XCTAssertTrue(yes.isFinite && no.isFinite)
        XCTAssertGreaterThan(yes, no + 0.2)
        // Original Python ANE runtime, same pinned W8 weights and input on the Mac.
        XCTAssertEqual(yes, 0.7531, accuracy: 0.025)
        XCTAssertEqual(no, 0.0158, accuracy: 0.025)
    }
}
