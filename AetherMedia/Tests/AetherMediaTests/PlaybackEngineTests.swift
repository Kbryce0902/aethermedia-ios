import XCTest
import AVFoundation
import UIKit
@testable import AetherMedia

final class PlaybackEngineTests: XCTestCase {
    @MainActor func testPlayerCreationAndCompleteCleanup() {
        let engine = PlaybackEngine()
        let media = MediaItem(id: "fixture", title: "Fixture")
        let episode = Episode(id: "fixture:1:1", seasonNumber: 1, episodeNumber: 1, title: "Episode")
        let stream = PlayableStream(streamURL: URL(fileURLWithPath: "/nonexistent-fixture.mp4"), title: "Fixture", filename: "fixture.mp4")
        XCTAssertNil(engine.player)
        engine.loadAndPlay(stream: stream, mediaItem: media, episode: episode)
        XCTAssertNotNil(engine.player)
        XCTAssertEqual(engine.player?.allowsExternalPlayback, true)
        XCTAssertEqual(engine.player?.usesExternalPlaybackWhileExternalScreenIsActive, true)
        XCTAssertNil(engine.castDeviceName)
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
        engine.loadAndPlay(stream: PlayableStream(streamURL: URL(fileURLWithPath: "/fixture.mp4"), title: "Fixture", filename: "fixture.mp4", expiresAt: .distantPast), mediaItem: MediaItem(id: "fixture", title: "Fixture"))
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
        engine.bindDisplay(for: player) { [weak layer] in layer?.isReadyForDisplay == true }

        try await waitUntil { layer.isReadyForDisplay && player.currentTime().seconds > 0.5 && engine.state == .playing }
        XCTAssertFalse(player.isMuted)
        XCTAssertTrue(engine.hasPresentedMedia)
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
        engine.bindDisplay(for: try XCTUnwrap(engine.player)) { [weak layer] in layer?.isReadyForDisplay == true }
        try await waitUntil { engine.state == .playing && (engine.player?.currentTime().seconds ?? 0) >= 17 }
    }

    @MainActor func testAdvancingClockWithoutNativePictureRestartsSameFileInVLCAtSavedPosition() async throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "controls", withExtension: "mp4"))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let persistence = PersistenceService(customStorageDirectory: directory)
        let engine = PlaybackEngine(persistence: persistence)
        let movie = MediaItem(id: "missing-picture", title: "Fixture")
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
        engine.loadAndPlay(stream: PlayableStream(streamURL: url, title: "Fixture", filename: "controls.mp4"),
                           mediaItem: movie, startAtSeconds: 17)
        let native = try XCTUnwrap(engine.player)
        engine.bindDisplay(for: native) { false }
        try await waitUntil { native.currentTime().seconds > 18 }
        XCTAssertTrue(native.isMuted)
        XCTAssertFalse(engine.hasPresentedMedia)
        engine.checkpointBeforeSuspension()
        try await waitUntil { engine.extendedController != nil }
        await engine.waitForProgressWrites()
        let premature = await persistence.getProgress(mediaItemId: movie.id, episodeId: nil)
        XCTAssertNil(premature)
        XCTAssertNil(engine.player)
        XCTAssertEqual(engine.currentStream?.streamURL, url)
        XCTAssertFalse(engine.hasPresentedMedia)
        let extended = try XCTUnwrap(engine.extendedController)
        extended.videoView.frame = host.view.bounds
        host.view.addSubview(extended.videoView)
        try await waitUntil { extended.hasVideoOutput && engine.hasPresentedMedia }
        XCTAssertEqual(extended.currentSeconds, 17, accuracy: 1.5)
    }

    @MainActor private func waitUntil(_ condition: () -> Bool, timeout: TimeInterval = 10,
                                      file: StaticString = #filePath, line: UInt = #line) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition(), Date() < deadline { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertTrue(condition(), "Player did not reach the expected state", file: file, line: line)
    }

}
