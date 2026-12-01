import XCTest

/// Uses the live home catalog and the same source list opened with the remote.
final class LiveCatalogPlaybackTests: XCTestCase {
    private let remote = XCUIRemote.shared

    override func setUp() {
        continueAfterFailure = false
    }

    func testRemainingSourceCountDecreasesFromRealCatalog() {
        let app = XCUIApplication()
        app.launch()
        let rail = app.scrollViews["catalog-Películas populares"]
        XCTAssertTrue(rail.waitForExistence(timeout: 40))
        for _ in 0..<18 {
            if rail.buttons.allElementsBoundByIndex.contains(where: \.hasFocus) { break }
            remote.press(.down)
        }
        XCTAssertTrue(rail.buttons.allElementsBoundByIndex.contains(where: \.hasFocus))
        remote.press(.select)
        let more = app.buttons["more-sources"]
        XCTAssertTrue(more.waitForExistence(timeout: 40))
        XCTAssertTrue(focus(more, direction: .down, attempts: 40), app.debugDescription)
        let before = Int(more.label.filter(\.isNumber)) ?? 0
        remote.press(.select)
        XCTAssertTrue(eventually(timeout: 8) { Int(more.label.filter(\.isNumber)) == before - 24 })
        XCTAssertTrue(focus(more, direction: .down, attempts: 30), app.debugDescription)
        XCTAssertTrue(eventually(timeout: 8) { more.frame.minY >= 0 && more.frame.maxY <= app.frame.maxY })
        capture(app, "Fuentes-restantes")
    }

    func testFirstPopularMovieFromHome() { verifyMovie(at: 0) }
    func testSecondPopularMovieFromHome() { verifyMovie(at: 1) }

    private func verifyMovie(at index: Int) {
        let app = XCUIApplication()
        app.launch()
        let rail = app.scrollViews["catalog-Películas populares"]
        XCTAssertTrue(rail.waitForExistence(timeout: 30), app.debugDescription)
        let first = rail.buttons.firstMatch
        for _ in 0..<10 {
            if rail.buttons.allElementsBoundByIndex.contains(where: \.hasFocus) { break }
            remote.press(.down)
        }
        XCTAssertTrue(focus(first, direction: .left, attempts: 10), app.debugDescription)
        for _ in 0..<index { remote.press(.right) }
        let selected = rail.buttons.allElementsBoundByIndex.first(where: \.hasFocus)
        XCTAssertNotNil(selected, app.debugDescription)
        print("CINEMAZZ_LIVE seleccionada en Inicio: \(selected?.label ?? "desconocida")")
        capture(app, "Inicio-pelicula-\(index + 1)")
        remote.press(.select)
        let source = app.buttons.matching(identifier: "play-source").firstMatch
        XCTAssertTrue(source.waitForExistence(timeout: 40), app.debugDescription)
        capture(app, "Fuentes-pelicula-\(index + 1)")
        print("CINEMAZZ_LIVE fuente elegida: \(source.label)")
        XCTAssertTrue(focus(source, direction: .down, attempts: 10), app.debugDescription)
        remote.press(.select)
        let position = app.descendants(matching: .any).matching(identifier: "player-position").firstMatch
        XCTAssertTrue(position.waitForExistence(timeout: 150), app.debugDescription)
        XCTAssertTrue(eventually(timeout: 8) { self.seconds(position) >= 3 }, app.debugDescription)
        capture(app, "Video-arranque-pelicula-\(index + 1)")
        remote.press(.playPause)
        let audio = app.buttons["playback-languages"]
        XCTAssertTrue(audio.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(focus(audio, direction: .right, attempts: 4), app.debugDescription)
        remote.press(.select)
        let close = app.buttons["close-languages"]
        XCTAssertTrue(close.waitForExistence(timeout: 10), app.debugDescription)
        let audioTracks = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "audio:"))
        print("CINEMAZZ_LIVE pistas de audio: \(audioTracks.allElementsBoundByIndex.map(\.label))")
        capture(app, "Idiomas-pelicula-\(index + 1)")
        if audioTracks.count > 1 {
            let alternate = audioTracks.element(boundBy: 1)
            XCTAssertTrue(focus(alternate, direction: .down, attempts: 10), app.debugDescription)
            remote.press(.select)
            XCTAssertTrue(eventually(timeout: 6) { alternate.label.contains("Seleccionado") }, app.debugDescription)
            let preferred = audioTracks.element(boundBy: 0)
            XCTAssertTrue(focus(preferred, direction: .up, attempts: 10), app.debugDescription)
            remote.press(.select)
            XCTAssertTrue(eventually(timeout: 6) { preferred.label.contains("Seleccionado") }, app.debugDescription)
        }
        let external = app.buttons.matching(identifier: "external-subtitle").firstMatch
        XCTAssertTrue(focus(external, direction: .down, attempts: 40), app.debugDescription)
        print("CINEMAZZ_LIVE subtítulo elegido: \(external.label)")
        remote.press(.select)
        XCTAssertTrue(eventually(timeout: 20) { external.label.contains("Seleccionado") }, app.debugDescription)
        let offset = app.descendants(matching: .any).matching(identifier: "subtitle-delay").firstMatch
        XCTAssertTrue(focus(offset, direction: .up, attempts: 40), app.debugDescription)
        let previous = offset.value as? String
        remote.press(.right)
        XCTAssertTrue(eventually(timeout: 6) { offset.value as? String != previous })
        remote.press(.left)
        capture(app, "Subtitulos-aplicados-pelicula-\(index + 1)")
        remote.press(.menu)
        XCTAssertTrue(audio.waitForExistence(timeout: 8))
        remote.press(.playPause)
        let captions = app.staticTexts["external-captions"]
        XCTAssertTrue(captions.waitForExistence(timeout: 90), app.debugDescription)
        if position.exists {
            XCTAssertLessThan(captions.frame.maxY, position.frame.minY - 80,
                              "El subtítulo debe quedar por encima de la cabecera y del rango de posición")
        }
        capture(app, "Subtitulos-en-video-pelicula-\(index + 1)")
        Thread.sleep(forTimeInterval: 6)
        if !audio.exists { remote.press(.down) }
        XCTAssertTrue(position.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertGreaterThanOrEqual(seconds(position), 12, app.debugDescription)
        capture(app, "Video-reproduciendo-pelicula-\(index + 1)")
        remote.press(.menu)
        remote.press(.menu)
    }

    private func seconds(_ position: XCUIElement) -> Int {
        guard position.exists, let value = position.value as? String else { return 0 }
        let instant = value.split(separator: "/").first ?? ""
        return instant.split(separator: ":").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
            .reduce(0) { $0 * 60 + $1 }
    }

    private func eventually(timeout: TimeInterval, _ condition: @escaping () -> Bool) -> Bool {
        let check = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in condition() }, object: nil)
        return XCTWaiter.wait(for: [check], timeout: timeout) == .completed
    }

    private func focus(_ target: XCUIElement, direction: XCUIRemote.Button, attempts: Int) -> Bool {
        for _ in 0..<attempts {
            if target.exists && target.hasFocus { return true }
            remote.press(direction)
            if eventually(timeout: 0.8, { target.exists && target.hasFocus }) { return true }
        }
        return target.exists && target.hasFocus
    }

    private func capture(_ app: XCUIApplication, _ name: String) {
        Thread.sleep(forTimeInterval: 0.6) // Let the focus/scroll animation reach the rendered frame.
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
