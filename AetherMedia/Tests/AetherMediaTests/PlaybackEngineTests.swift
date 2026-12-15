import XCTest
import AVFoundation
import UIKit
@testable import AetherMedia

final class PlaybackEngineTests: XCTestCase {
    func testSkipActionsRequireRealMarkersAndValidClock() {
        let episode = Episode(id: "episode", seasonNumber: 1, episodeNumber: 1, title: "Fixture",
                              introEndSeconds: 90, creditsStartSeconds: 1230)
        XCTAssertNil(PlaybackSkip.action(episode: nil, position: 10, duration: 1300))
        XCTAssertNil(PlaybackSkip.action(episode: episode, position: 10, duration: .nan))
        XCTAssertNil(PlaybackSkip.action(episode: episode, position: 10, duration: 85))
        XCTAssertEqual(PlaybackSkip.action(episode: episode, position: 10, duration: 1300), .intro(90))
        XCTAssertNil(PlaybackSkip.action(episode: episode, position: 90, duration: 1300))
        XCTAssertEqual(PlaybackSkip.action(episode: episode, position: 1230, duration: 1300), .credits)
        XCTAssertNil(PlaybackSkip.action(episode: episode, position: 1300, duration: 1300))
    }

    func testTrackPreferencesHandleRegionalTagsAndNamedTracks() {
        XCTAssertTrue(PlaybackPreferences.matches("en", language: "en-GB", name: "Audio 1"))
        XCTAssertTrue(PlaybackPreferences.matches("fr", language: nil, name: "French [SDH]"))
        XCTAssertFalse(PlaybackPreferences.matches("en", language: "es", name: "Spanish"))
        XCTAssertFalse(PlaybackPreferences.matches("", language: "en", name: "English"))
    }

    @MainActor func testEngineOverrideAndLanguageDefaultsStayLocal() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("extended", forKey: "playbackEngine")
        defaults.set("fr", forKey: "audioLanguage")
        defaults.set("ja", forKey: "subtitleLanguage")
        XCTAssertNil(PlaybackPreferences(defaults: defaults).subtitles)
        defaults.set(true, forKey: "autoSubtitles")
        XCTAssertEqual(PlaybackPreferences(defaults: defaults).subtitles, "ja")
        XCTAssertEqual(PlaybackPreferences(defaults: defaults).audio, "fr")
        let engine = PlaybackEngine(defaults: defaults)
        defer { engine.cleanupPlayer() }
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "controls", withExtension: "mp4"))
        engine.loadAndPlay(stream: PlayableStream(streamURL: url, title: "Test", filename: "controls.mp4"),
                           mediaItem: MediaItem(id: "test", title: "Test"))
        XCTAssertEqual(engine.activeEngine, .vlcKit)
    }

    @MainActor func testShortReplacementDoesNotMarkOriginalWatched() async throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "controls", withExtension: "mp4"))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let persistence = PersistenceService(customStorageDirectory: directory)
        let engine = PlaybackEngine(persistence: persistence)
        defer { engine.cleanupPlayer(); try? FileManager.default.removeItem(at: directory) }
        engine.loadAndPlay(stream: PlayableStream(streamURL: url, title: "Test", filename: "controls.mp4"),
                           mediaItem: MediaItem(id: "test", title: "Test"), startAtSeconds: 600)
        try await waitUntil { engine.state.isTerminal }
        guard case .failed = engine.state else { return XCTFail("Too-short source must trigger recovery") }
        XCTAssertEqual(engine.recoveryPosition, 600)
        await engine.waitForProgressWrites()
        let saved = await persistence.getProgress(mediaItemId: "test", episodeId: nil)
        XCTAssertNil(saved)
    }

    @MainActor func testPlayerCreationAndCompleteCleanup() {
        let engine = PlaybackEngine()
        let media = MediaItem(id: "fixture", title: "Fixture")
        let episode = Episode(id: "fixture:1:1", seasonNumber: 1, episodeNumber: 1, title: "Episode")
        let stream = PlayableStream(streamURL: URL(fileURLWithPath: "/nonexistent-fixture.mp4"), title: "Fixture", filename: "fixture.mp4")
        XCTAssertNil(engine.player)
        engine.loadAndPlay(stream: stream, mediaItem: media, episode: episode)
        XCTAssertNotNil(engine.player)
        XCTAssertEqual(engine.currentMediaItem, media)
        XCTAssertEqual(engine.currentEpisode, episode)
        engine.cleanupPlayer()
        XCTAssertNil(engine.player)
        XCTAssertNil(engine.currentStream)
        XCTAssertNil(engine.currentMediaItem)
        XCTAssertNil(engine.currentEpisode)
        XCTAssertEqual(engine.state, .idle)
    }
    @MainActor func testUnsupportedContainerShowsFailureWithoutStartingPlayer() {
        let engine = PlaybackEngine()
        engine.loadAndPlay(stream: PlayableStream(streamURL: URL(fileURLWithPath: "/fixture.zip"), title: "Fixture", filename: "fixture.zip"), mediaItem: MediaItem(id: "fixture", title: "Fixture"))
        XCTAssertNil(engine.player)
        guard case .failed(let message) = engine.state else { return XCTFail("Expected format failure") }
        XCTAssertTrue(message.contains("archive"))
        engine.cleanupPlayer()
    }
    @MainActor func testSourceAudioMetadataIsRespectedForMP4() {
        let source = SourceStream(title: "Fixture.DTS", providerName: "Fixture", audioCodec: "DTS")
        let stream = PlayableStream(streamURL: URL(fileURLWithPath: "/fixture.mp4"), title: "Fixture", filename: "fixture.mp4").withOriginalSource(source)
        let engine = PlaybackEngine()
        engine.loadAndPlay(stream: stream, mediaItem: MediaItem(id: "fixture", title: "Fixture"))
        XCTAssertNil(engine.player)
        XCTAssertEqual(engine.activeEngine, .vlcKit)
        XCTAssertNotNil(engine.extendedController)
        engine.cleanupPlayer()
    }
    @MainActor func testExpiredStreamIsRejected() {
        let engine = PlaybackEngine()
        engine.loadAndPlay(stream: PlayableStream(streamURL: URL(fileURLWithPath: "/fixture.mp4"), title: "Fixture", filename: "fixture.mp4", expiresAt: .distantPast), mediaItem: MediaItem(id: "fixture", title: "Fixture"), startAtSeconds: 148)
        XCTAssertEqual(engine.recoveryPosition, 148)
        XCTAssertTrue(engine.refreshLink)
        XCTAssertNil(engine.player)
        guard case .failed(let message) = engine.state else { return XCTFail("Expected expired link failure") }
        XCTAssertTrue(message.contains("expired"))
        engine.cleanupPlayer()
    }
    @MainActor func testMP4PlayPauseSeekSkipAndResumeWithActualVideo() async throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "controls", withExtension: "mp4"))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let persistence = PersistenceService(customStorageDirectory: directory)
        let engine = PlaybackEngine(persistence: persistence)
        let stream = PlayableStream(streamURL: url, title: "Fixture", filename: "controls.mp4")
        let movie = MediaItem(id: "mp4-fixture", title: "Fixture")
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let host = UIViewController()
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer {
            engine.cleanupPlayer()
            window.isHidden = true
            try? FileManager.default.removeItem(at: directory)
        }
        engine.loadAndPlay(stream: stream, mediaItem: movie)
        let player = try XCTUnwrap(engine.player)
        let layer = AVPlayerLayer(player: player)
        layer.frame = host.view.bounds
        host.view.layer.addSublayer(layer)

        try await waitUntil { layer.isReadyForDisplay && player.currentTime().seconds > 0.5 && engine.state == .playing }
        engine.pause()
        let paused = player.currentTime().seconds
        try await Task.sleep(for: .milliseconds(650))
        XCTAssertEqual(player.currentTime().seconds, paused, accuracy: 0.2)
        engine.skipForward()
        try await waitUntil { player.currentTime().seconds > paused + 9 }
        engine.skipBackward(by: 4)
        try await waitUntil { abs(player.currentTime().seconds - paused - 6) < 0.5 }
        engine.seek(to: 17)
        try await waitUntil { abs(player.currentTime().seconds - 17) < 0.35 }
        engine.cleanupPlayer()
        await engine.waitForProgressWrites()

        let reopened = PersistenceService(customStorageDirectory: directory)
        let saved = await reopened.getProgress(mediaItemId: movie.id, episodeId: nil)
        XCTAssertEqual(try XCTUnwrap(saved?.positionSeconds), 17, accuracy: 0.35)
        engine.loadAndPlay(stream: stream, mediaItem: movie, startAtSeconds: saved?.positionSeconds)
        layer.player = engine.player
        try await waitUntil { engine.state == .playing && (engine.player?.currentTime().seconds ?? 0) >= 17 }
    }

    @MainActor private func waitUntil(_ condition: () -> Bool, timeout: TimeInterval = 10,
                                      file: StaticString = #filePath, line: UInt = #line) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition(), Date() < deadline { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertTrue(condition(), "Player did not reach the expected state", file: file, line: line)
    }

}
