import XCTest

@MainActor
final class PlaybackFlowTests: XCTestCase {
    private let app = XCUIApplication()
    private let showCard = "continue-tt9000002_tt9000002:1:1"

    private func startFresh() {
        continueAfterFailure = false
        app.launchEnvironment["AETHERMEDIA_FLOW_PROFILE"] = UUID().uuidString
        app.launch()
    }

    func testRedLightMKVFailureRecoveryControlsAndResumeAfterRelaunch() throws {
        startFresh()
        openRedLight(title: "Fixture Series")
        tap(app.buttons["choose-stream"])
        tapSource("2160p.Unavailable")
        tap(app.buttons["Choose Another Source"], timeout: 30)

        tapSource("1080p.Controls")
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
        XCTAssertTrue(app.buttons["extended-play-pause"].waitForExistence(timeout: 40))
        waitForClock { abs($0 - saved) <= 2 }
        tap(app.buttons["close-player"])
    }

    func testAutomaticEpisodeAdvancesPastBrokenVideoWithoutPicking() {
        startFresh()
        openRedLight(title: "Fixture Series")
        tap(app.buttons["find-streams"])
        XCTAssertTrue(app.buttons["extended-play-pause"].waitForExistence(timeout: 40))
        waitForClock { $0 >= 1 }
        tap(app.buttons["close-player"])
    }

    func testCompletionSurvivesRelaunchAndOpensNextSeasonEpisode() {
        startFresh()
        openRedLight(title: "Fixture Series")
        tap(app.buttons["choose-stream"])
        tapSource("720p.Finish")
        tap(app.buttons["Done"], timeout: 20)
        resumeAppAfterTermination()

        XCTAssertFalse(app.buttons[showCard].exists)
        tap(app.buttons["continue-tt9000002_tt9000002:2:1"])
        let next = app.buttons["find-streams"]
        waitForLabel("Play S02E01", on: next)
        tap(app.buttons["choose-stream"])
        XCTAssertTrue(app.staticTexts["S02E01 • Next Season (fixture)"].waitForExistence(timeout: 8))
        XCTAssertTrue(source("1080p.Next").waitForExistence(timeout: 8))
    }

    func testDeclinedMagnetOffersAutomaticRecoveryFromPicker() {
        startFresh()
        openRedLight(title: "Fixture Film")
        tap(app.buttons["choose-stream"])
        tapSource("2160p.Declined")
        let retry = app.buttons["Try remaining streams"]
        XCTAssertTrue(retry.waitForExistence(timeout: 10))
        XCTAssertFalse(source("2160p.Declined").exists)
        tap(retry)
        tap(app.buttons["Done"], timeout: 20)
    }

    func testAudioOnlyMP4AdvancesToVideoInsteadOfFinishingOrRecordingFalseProgress() {
        app.launchEnvironment["AETHERMEDIA_AUDIO_ONLY"] = "1"
        startFresh()
        openRedLight(title: "Fixture Film")
        tap(app.buttons["find-streams"])
        // The first file is 12 seconds of AAC in MP4. Only the second file
        // has the long MKV timeline. Wait for the replacement to actually run.
        let replacement = XCTNSPredicateExpectation(predicate: NSPredicate { [weak self] _, _ in
            guard let self, let elapsed = self.playbackSeconds(), elapsed >= 1 else { return false }
            let label = self.app.staticTexts["extended-playback-time"].label
            let duration = label.components(separatedBy: " / ").last ?? ""
            let parts = duration.split(separator: ":").compactMap { Int($0) }
            return parts.count == 2 && parts[0] * 60 + parts[1] > 30
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [replacement], timeout: 40), .completed)
        XCTAssertFalse(app.buttons["Done"].exists)
        tap(app.buttons["close-player"])
    }

    func testMP4StartsThroughRedLightAndFinishedMovieLeavesContinueWatching() {
        startFresh()
        openRedLight(title: "Fixture Film")
        tap(app.buttons["find-streams"])
        // An automatic pick of the longer 4K MKV cannot finish within this deadline.
        tap(app.buttons["Done"], timeout: 20)
        resumeAppAfterTermination()

        XCTAssertTrue(app.buttons["catalog-tt9000001"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["continue-tt9000001"].exists)
    }

    func testOutputControlsAvailableFromNativeAndExtendedPlayers() {
        app.launchEnvironment["AETHERMEDIA_CAST_FLOW"] = "1"
        startFresh()
        openRedLight(title: "Fixture Film")
        tap(app.buttons["find-streams"])
        // The long MP4 remains native while the output picker is presented and dismissed.
        tap(app.buttons["cast-button"])
        XCTAssertTrue(app.navigationBars["Cast to TV"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["Chromecast & Google TV"].exists)
        XCTAssertTrue(app.staticTexts["AirPlay"].exists)
        tap(app.navigationBars["Cast to TV"].buttons["Done"])
        tap(app.buttons["close-player"])
        tap(app.buttons["choose-stream"])
        tapSource("2160p.mkv")
        waitForClock { $0 >= 1 }
        XCTAssertTrue(app.buttons["extended-pip"].exists)
        tap(app.buttons["cast-button"])
        XCTAssertTrue(app.navigationBars["Cast to TV"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["AirPlay screen mirroring"].exists)
        tap(app.navigationBars["Cast to TV"].buttons["Done"])
        waitForClock { $0 >= 2 }
        tap(app.buttons["close-player"])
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
        XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: 14), .completed,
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
