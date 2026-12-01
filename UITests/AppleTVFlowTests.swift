import XCTest

final class AppleTVFlowTests: XCTestCase {
    private let remote = XCUIRemote.shared

    override func setUp() {
        continueAfterFailure = false
    }

    func testSettingsShowsGenresAndPersistentFallbackSwitch() {
        let app = launch("settings")
        let control = app.descendants(matching: .any).matching(identifier: "automatic-source-fallback").firstMatch
        XCTAssertTrue(control.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertFalse(app.staticTexts["Catálogo"].exists)
        XCTAssertTrue(focus(control, using: .down, attempts: 8), app.debugDescription)
        let initial = control.value as? String
        remote.press(.select)
        XCTAssertTrue(eventually { control.value as? String != initial })
        capture(app, "Ajustes-salto-de-fuente")
        remote.press(.select)
        let genre = app.buttons["genre-preferred-28"]
        let genres = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "genre-preferred-"))
        for _ in 0..<8 {
            if genres.allElementsBoundByIndex.contains(where: \.hasFocus) { break }
            remote.press(.down)
        }
        XCTAssertTrue(focus(genre, using: .left, attempts: 4), app.debugDescription)
        XCTAssertTrue(genre.label.contains("Acción"))
        capture(app, "Ajustes-generos-con-texto")
    }

    func testHomePersonalizedSectionsFromRealCatalog() {
        let app = XCUIApplication()
        app.launch()
        let questions = app.buttons["taste-questions"]
        XCTAssertTrue(questions.waitForExistence(timeout: 40), app.debugDescription)
        let tasteRail = app.scrollViews["catalog-Según mis gustos"]
        XCTAssertTrue(tasteRail.waitForExistence(timeout: 180), app.debugDescription)
        XCTAssertTrue(focus(questions, using: .down, attempts: 12), app.debugDescription)
        capture(app, "Inicio-mis-gustos")
        remote.press(.select)
        let results = app.buttons["show-taste-results"]
        XCTAssertTrue(results.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(focus(results, using: .down, attempts: 20), app.debugDescription)
        capture(app, "Preguntas-para-hoy")
        remote.press(.select)
    }

    func testDisabledFallbackKeepsSourceAndOffersRetry() {
        let app = XCUIApplication()
        app.launchEnvironment["CINEMAZZ_QA"] = "all-failed"
        app.launchEnvironment["CINEMAZZ_AUTO_FALLBACK"] = "0"
        app.launch()
        let source = app.buttons.matching(identifier: "play-source").firstMatch
        XCTAssertTrue(source.waitForExistence(timeout: 15))
        XCTAssertTrue(focus(source, using: .down, attempts: 8))
        remote.press(.select)
        let retry = app.buttons["Reintentar esta fuente"]
        XCTAssertTrue(retry.waitForExistence(timeout: 60), app.debugDescription)
        XCTAssertFalse(app.staticTexts["Se probaron 2 fuentes"].exists)
        capture(app, "Fuente-sin-salto-automatico")
        XCTAssertTrue(focus(retry, using: .down, attempts: 4))
        remote.press(.select)
        XCTAssertTrue(app.staticTexts["Buscando metadatos del magnet"].waitForExistence(timeout: 8))
    }

    func testSeriesPilotResolvesSourcesFromSearch() {
        let app = launch("pilot")
        let source = app.buttons.matching(identifier: "play-source").firstMatch
        XCTAssertTrue(source.waitForExistence(timeout: 32), app.debugDescription)
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS[c] %@", "Rick and Morty")).firstMatch.exists)
        capture(app, "Fuentes-piloto")
    }

    func testAudioPanelCanMoveFocusThroughScrollingRows() {
        let app = launch("player")
        let audio = app.buttons["playback-languages"]
        XCTAssertTrue(audio.waitForExistence(timeout: 25))
        let play = app.buttons["play-pause"]
        XCTAssertTrue(focus(play, using: .down, attempts: 4))
        let slider = app.descendants(matching: .any).matching(identifier: "player-position").firstMatch
        XCTAssertTrue(slider.waitForExistence(timeout: 15))
        XCTAssertTrue(focus(slider, using: .up, attempts: 3))
        let before = reading(slider)
        remote.press(.right)
        XCTAssertTrue(eventually { self.reading(slider) >= before + 8 })
        capture(app, "Posicion-reproductor")
        remote.press(.down)
        if !audio.hasFocus {
            XCTAssertTrue(focus(audio, using: .right, attempts: 3), app.debugDescription)
        }
        remote.press(.select)
        let close = app.buttons["close-languages"]
        XCTAssertTrue(close.waitForExistence(timeout: 12))
        let lower = app.buttons["sub:7"]
        XCTAssertTrue(focus(lower, using: .down, attempts: 19), app.debugDescription)
        capture(app, "Audio-subtitulos-foco")
        remote.press(.menu)
        XCTAssertTrue(audio.waitForExistence(timeout: 8))
    }

    func testRecentLoadsOlderDaysWhileMovingDown() {
        let app = launch("recent")
        let filter = app.buttons["recent-filter"]
        XCTAssertTrue(filter.waitForExistence(timeout: 18))
        XCTAssertTrue(app.staticTexts["Ayer"].waitForExistence(timeout: 25))
        let today = Calendar.current.startOfDay(for: .now)
        let threshold = Calendar.current.date(byAdding: .day, value: -6, to: today)!
        let date = Calendar.current.dateComponents([.year, .month, .day], from: threshold)
        let id = String(format: "releases-%04d-%02d-%02d", date.year ?? 0, date.month ?? 0, date.day ?? 0)
        let older = app.staticTexts.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND identifier <= %@", "releases-", id))
        let window = app.frame
        for _ in 0..<32 {
            if older.allElementsBoundByIndex.contains(where: { window.contains($0.frame) }) {
                capture(app, "Lo-nuevo-fechas-anteriores")
                return
            }
            remote.press(.down)
        }
        XCTFail("No apareció una fecha anterior a la primera página.\n\(app.debugDescription)")
    }

    func testExternalSubtitleDelayMovesWithTheRemote() {
        let app = launch("magnet")
        let audio = app.buttons["playback-languages"]
        XCTAssertTrue(audio.waitForExistence(timeout: 35))
        let play = app.buttons["play-pause"]
        if !audio.hasFocus {
            XCTAssertTrue(focus(play, using: .down, attempts: 4))
            XCTAssertTrue(focus(audio, using: .right, attempts: 3))
        }
        remote.press(.select)
        let first = app.buttons.matching(identifier: "external-subtitle").firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 15))
        XCTAssertTrue(focus(first, using: .down, attempts: 12))
        remote.press(.select)
        let delay = app.descendants(matching: .any).matching(identifier: "subtitle-delay").firstMatch
        XCTAssertTrue(delay.waitForExistence(timeout: 12))
        XCTAssertTrue(focus(delay, using: .up, attempts: 10))
        let previous = delay.value as? String
        remote.press(.right)
        XCTAssertTrue(eventually { (delay.value as? String) != previous })
        capture(app, "Desfase-subtitulos")
        remote.press(.up)
    }

    func testVLCAudioDelayMovesWithTheRemote() {
        let app = launch("audio-offset")
        let audio = app.buttons["playback-languages"]
        XCTAssertTrue(audio.waitForExistence(timeout: 30))
        let play = app.buttons["play-pause"]
        if !audio.hasFocus {
            XCTAssertTrue(focus(play, using: .down, attempts: 4))
            XCTAssertTrue(focus(audio, using: .right, attempts: 3))
        }
        remote.press(.select)
        let delay = app.descendants(matching: .any).matching(identifier: "audio-delay").firstMatch
        XCTAssertTrue(delay.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(focus(delay, using: .up, attempts: 6), app.debugDescription)
        let previous = delay.value as? String
        remote.press(.right)
        XCTAssertTrue(eventually { (delay.value as? String) != previous }, app.debugDescription)
        capture(app, "Desfase-audio-VLC")
    }

    func testControlsHideAutomaticallyAndReturnWithTheRemote() {
        let app = launch("player-idle")
        let controls = app.buttons["hide-playback-controls"]
        XCTAssertTrue(controls.waitForExistence(timeout: 20))
        let hidden = app.descendants(matching: .any).matching(identifier: "show-playback-controls").firstMatch
        XCTAssertTrue(hidden.waitForExistence(timeout: 14), app.debugDescription)
        XCTAssertFalse(app.buttons["playback-languages"].exists)
        capture(app, "Video-sin-controles")
        remote.press(.select)
        XCTAssertTrue(controls.waitForExistence(timeout: 5))
        remote.press(.menu)
        XCTAssertTrue(hidden.waitForExistence(timeout: 5))
        remote.press(.right)
        XCTAssertTrue(controls.waitForExistence(timeout: 5))
    }

    func testMagnetLoadsRemoteMetadataAndStartsVideo() {
        let app = launch("metadata")
        let slider = app.descendants(matching: .any).matching(identifier: "player-position").firstMatch
        XCTAssertTrue(slider.waitForExistence(timeout: 65), app.debugDescription)
        XCTAssertTrue(eventually { self.reading(slider) >= 2 })
        capture(app, "Sintel-magnet-metadatos")
    }

    func testAdditionalSubtitleProvidersReturnAndLoadCaptions() {
        let app = launch("subtitle-sources")
        let audio = app.buttons["playback-languages"]
        XCTAssertTrue(audio.waitForExistence(timeout: 25))
        let play = app.buttons["play-pause"]
        XCTAssertTrue(focus(play, using: .down, attempts: 4))
        XCTAssertTrue(focus(audio, using: .right, attempts: 3))
        remote.press(.select)
        let external = app.buttons.matching(identifier: "external-subtitle")
            .matching(NSPredicate(format: "value == %@", "YIFY")).firstMatch
        let close = app.buttons["close-languages"]
        XCTAssertTrue(close.waitForExistence(timeout: 8))
        XCTAssertTrue(focus(external, using: .down, attempts: 24), app.debugDescription)
        remote.press(.select)
        let delay = app.descendants(matching: .any).matching(identifier: "subtitle-delay").firstMatch
        XCTAssertTrue(delay.waitForExistence(timeout: 20), app.debugDescription)
        capture(app, "Proveedores-subtitulos")
    }

    func testUnavailableSourcesSwitchAutomaticallyUntilVideoPlays() {
        let app = launch("unavailable")
        let source = app.buttons.matching(identifier: "play-source").firstMatch
        XCTAssertTrue(source.waitForExistence(timeout: 12))
        XCTAssertTrue(focus(source, using: .down, attempts: 8), app.debugDescription)
        remote.press(.select)
        let slider = app.descendants(matching: .any).matching(identifier: "player-position").firstMatch
        XCTAssertTrue(slider.waitForExistence(timeout: 85), app.debugDescription)
        XCTAssertTrue(eventually { self.reading(slider) >= 2 }, app.debugDescription)
        capture(app, "Reintento-automatico")
    }

    func testExhaustedSourcesStopRetrying() {
        let app = launch("all-failed")
        let source = app.buttons.matching(identifier: "play-source").firstMatch
        XCTAssertTrue(source.waitForExistence(timeout: 12))
        XCTAssertTrue(focus(source, using: .down, attempts: 8))
        remote.press(.select)
        let finished = app.buttons["playback-failed"]
        XCTAssertTrue(finished.waitForExistence(timeout: 65), app.debugDescription)
        XCTAssertTrue(app.staticTexts["Se probaron 2 fuentes"].exists, app.debugDescription)
        capture(app, "Fuentes-agotadas")
        remote.press(.select)
        XCTAssertTrue(source.waitForExistence(timeout: 8))
    }

    func testCancelStopsAutomaticRetries() {
        let app = launch("unavailable")
        let source = app.buttons.matching(identifier: "play-source").firstMatch
        XCTAssertTrue(source.waitForExistence(timeout: 12))
        XCTAssertTrue(focus(source, using: .down, attempts: 8))
        remote.press(.select)
        let cancel = app.buttons["Cancelar"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 8))
        XCTAssertTrue(focus(cancel, using: .down, attempts: 3))
        remote.press(.select)
        XCTAssertTrue(source.waitForExistence(timeout: 8))
        let reopened = expectation(for: NSPredicate { _, _ in
            app.buttons["playback-failed"].exists || app.buttons["play-pause"].exists
        }, evaluatedWith: app)
        reopened.isInverted = true
        wait(for: [reopened], timeout: 20)
    }

    func testPauseSuspendsPlaybackTimeout() {
        let app = launch("player")
        let play = app.buttons["play-pause"]
        XCTAssertTrue(play.waitForExistence(timeout: 20))
        let slider = app.descendants(matching: .any).matching(identifier: "player-position").firstMatch
        XCTAssertTrue(slider.waitForExistence(timeout: 12))
        XCTAssertTrue(eventually { self.reading(slider) >= 2 })
        remote.press(.playPause)
        XCTAssertTrue(eventually { play.label == "Reproducir" })
        let failure = expectation(for: NSPredicate { _, _ in app.buttons["playback-failed"].exists }, evaluatedWith: app)
        failure.isInverted = true
        wait(for: [failure], timeout: 20)
        let paused = reading(slider)
        remote.press(.playPause)
        XCTAssertTrue(eventually { self.reading(slider) >= paused + 1 })
    }

    private func reading(_ slider: XCUIElement) -> Int {
        guard let text = slider.value as? String else { return 0 }
        let instant = text.split(separator: "/").first ?? ""
        return instant.split(separator: ":").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
            .reduce(0) { $0 * 60 + $1 }
    }

    private func eventually(_ condition: @escaping () -> Bool) -> Bool {
        let check = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in condition() }, object: nil)
        return XCTWaiter.wait(for: [check], timeout: 6) == .completed
    }

    private func launch(_ scenario: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["CINEMAZZ_QA"] = scenario
        app.launch()
        return app
    }

    private func focus(_ element: XCUIElement, using direction: XCUIRemote.Button, attempts: Int) -> Bool {
        for _ in 0..<attempts {
            if element.exists && element.hasFocus { return true }
            remote.press(direction)
        }
        return element.exists && element.hasFocus
    }

    private func capture(_ app: XCUIApplication, _ name: String) {
        Thread.sleep(forTimeInterval: 0.6) // Let the focus/scroll animation reach the rendered frame.
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
