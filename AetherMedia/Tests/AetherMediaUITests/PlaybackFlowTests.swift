import XCTest

@MainActor
final class PlaybackFlowTests: XCTestCase {
    private let app = XCUIApplication()
    private let showCard = "continue-tt9000002_tt9000002:1:1"

    private func startFresh(manual: Bool = true, light: Bool = false, quality: String = "4K", restricted: Bool = false) {
        app.launchArguments = ["-manualSource", manual ? "YES" : "NO", "-quality", quality, "-autoplayNext", "YES", "-appearance", light ? "light" : "dark"]
        if restricted { app.launchArguments.append("-simulateRestrictedAdds") }
        continueAfterFailure = false
        app.launchEnvironment["AETHERMEDIA_FLOW_PROFILE"] = UUID().uuidString
        app.launch()
    }

    func testAutomaticRefusalCountsOnlyCheckedSourcesAndLeavesManualSelectionAvailable() {
        startFresh(manual: false, restricted: true)
        openRedLight(title: "Fixture Series")
        tap(app.buttons["find-streams"])
        let refusal = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Real-Debrid returned code 35")).firstMatch
        XCTAssertTrue(refusal.waitForExistence(timeout: 15))
        tap(app.buttons["Change Source"])
        let choice = source("1080p.Controls")
        XCTAssertTrue(choice.waitForExistence(timeout: 10))
        XCTAssertTrue(choice.isEnabled)
        XCTAssertFalse(choice.label.contains("Blocked"))
    }

    func testManualAddRefusalLeavesOtherChoicesEnabled() {
        startFresh(restricted: true)
        openRedLight(title: "Fixture Film")
        tap(app.buttons["find-streams"])
        tapSource("Fixture.Film.2020.1080p")
        let explanation = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Infringing file")).firstMatch
        XCTAssertTrue(explanation.waitForExistence(timeout: 10))
        XCTAssertTrue(source("Fixture.Film.2020.1080p").isEnabled)
        XCTAssertTrue(source("720p.Finish").isEnabled)
    }

    func testRedLightMKVFailureRecoveryControlsAndResumeAfterRelaunch() throws {
        startFresh(manual: false)
        openRedLight(title: "Fixture Series")
        tap(app.buttons["find-streams"])
        // UHD is preferred. The blocked MKV must recover to the 1080p MKV without a picker.
        let playPause = app.buttons["extended-play-pause"]
        let forward = app.buttons["extended-forward"]
        let back = app.buttons["extended-back"]
        let scrubber = app.sliders["extended-scrubber"]
        waitForClock { $0 >= 1 }

        tap(playPause)
        waitForLabel("Play", on: playPause)
        let paused = try XCTUnwrap(playbackSeconds())
        XCTAssertFalse(XCTNSPredicateExpectation(predicate: NSPredicate { [weak self] _, _ in
            (self?.playbackSeconds() ?? paused) > paused + 1
        }, object: nil).isFulfilled(within: 0.8))

        tap(forward)
        waitForClock { $0 >= paused + 8 }
        let advanced = try XCTUnwrap(playbackSeconds())
        tap(back)
        waitForClock { $0 <= advanced - 8 }

        XCTAssertTrue(scrubber.waitForExistence(timeout: 8))
        scrubber.adjust(toNormalizedSliderPosition: 0.45)
        waitForClock { (16...22).contains($0) }
        let saved = try XCTUnwrap(playbackSeconds())
        resumeAppAfterTermination()

        tap(app.buttons[showCard])
        let resume = app.buttons["find-streams"]
        waitForLabel("Resume S01E01", on: resume)
        tap(resume)
        waitForClock { abs($0 - saved) <= 2 }
        tap(app.buttons["close-player"])
    }

    func testCompletionSurvivesRelaunchAndOpensNextSeasonEpisode() {
        startFresh()
        openRedLight(title: "Fixture Series")
        tap(app.buttons["find-streams"])
        tapSource("720p.Finish")
        tap(app.buttons["Done"], timeout: 20)
        resumeAppAfterTermination()

        XCTAssertFalse(app.buttons[showCard].exists)
        tap(app.buttons["continue-tt9000002_tt9000002:2:1"])
        let next = app.buttons["find-streams"]
        waitForLabel("Play S02E01", on: next)
        tap(next)
        XCTAssertTrue(app.staticTexts["S02E01 • Next Season (fixture)"].waitForExistence(timeout: 8))
        XCTAssertTrue(source("1080p.Next").waitForExistence(timeout: 8))
    }

    func testMP4StartsThroughRedLightAndFinishedMovieLeavesContinueWatching() {
        startFresh()
        openRedLight(title: "Fixture Film")
        tap(app.buttons["find-streams"])
        tapSource("Fixture.Film.2020.720p.Finish")
        tap(app.buttons["Done"], timeout: 20)
        resumeAppAfterTermination()

        XCTAssertTrue(app.buttons["catalog-tt9000001"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["continue-tt9000001"].exists)
    }

    func testAutoNextStartsTheNextSeasonWithoutAnExtraTap() {
        startFresh(manual: false, light: true, quality: "HD")
        openRedLight(title: "Fixture Series")
        tap(app.buttons["find-streams"])
        XCTAssertTrue(app.buttons["play-next-episode"].waitForExistence(timeout: 25))
        XCTAssertTrue(app.buttons["play-next-episode"].waitForNonExistence(timeout: 15))
        waitForClock { $0 > 1 }
        tap(app.buttons["close-player"])
        waitForLabel("Resume S02E01", on: app.buttons["find-streams"])
    }

    func testMovieStartsWithoutOpeningPicker() {
        startFresh(manual: false, light: true)
        openRedLight(title: "Fixture Film")
        tap(app.buttons["find-streams"])
        tap(app.buttons["close-player"], timeout: 14)
        XCTAssertTrue(app.buttons["find-streams"].waitForExistence(timeout: 8))
    }

    private func openRedLight(title: String) {
        tap(app.buttons["open-red-light"])
        let item = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", title)).firstMatch
        tap(item)
    }

    private func source(_ name: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch
    }

    private func tapSource(_ name: String) { tap(source(name), timeout: 12) }

    private func tap(_ element: XCUIElement, timeout: TimeInterval = 10, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: timeout), "Expected \(element)", file: file, line: line)
        let enabled = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            element.isEnabled && element.isHittable
        }, object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [enabled], timeout: timeout), .completed, "Expected tappable \(element)", file: file, line: line)
        element.tap()
    }

    private func waitForLabel(_ label: String, on element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", label), object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: 12), .completed, "Expected \(label)", file: file, line: line)
    }

    private func playbackSeconds() -> Int? {
        let label = app.staticTexts["extended-playback-time"]
        guard label.exists else { return nil }
        let left = label.label.components(separatedBy: " / ").first ?? ""
        let parts = left.split(separator: ":").compactMap { Int($0) }
        guard parts.count == 2 else { return nil }
        return parts[0] * 60 + parts[1]
    }

    private func waitForClock(_ predicate: @escaping (Int) -> Bool, file: StaticString = #filePath, line: UInt = #line) {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate { [weak self] _, _ in
            self?.playbackSeconds().map(predicate) == true
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: 38), .completed,
                       "Unexpected playback position \(playbackSeconds().map(String.init) ?? "unavailable")", file: file, line: line)
    }

    private func resumeAppAfterTermination() {
        XCUIDevice.shared.press(.home)
        app.terminate()
        app.launch()
    }
}

private extension XCTNSPredicateExpectation {
    func isFulfilled(within seconds: TimeInterval) -> Bool {
        XCTWaiter.wait(for: [self], timeout: seconds) == .completed
    }
}
