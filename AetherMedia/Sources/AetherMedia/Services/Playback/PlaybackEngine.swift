import AVFoundation
import Combine
import Foundation
import UIKit
import VLCKit

public enum PlaybackState: Sendable, Equatable {
    case idle, loading, playing, paused, buffering, completed
    case failed(String)

    var isTerminal: Bool {
        if case .failed = self { return true }
        return self == .completed
    }
}

/// The player and its callbacks are confined to the main actor. Disk writes are ordered across player changes.
@MainActor
public final class PlaybackEngine: NSObject, ObservableObject {
    public static let shared = PlaybackEngine()
    @Published public private(set) var player: AVPlayer?
    @Published public private(set) var extendedController: ExtendedPlaybackController?
    @Published public private(set) var activeEngine: PlayerEngineType = .avPlayer
    @Published public private(set) var state: PlaybackState = .idle
    @Published public private(set) var castDeviceName: String?
    @Published public private(set) var castMessage: String?
    private var localEngineBeforeCast: PlayerEngineType?
    private var castStartPosition: Double?
    private var castFirstTime: Double?
    public private(set) var currentStream: PlayableStream?
    public private(set) var currentMediaItem: MediaItem?
    public private(set) var currentEpisode: Episode?
    public var onStateChange: ((PlaybackState) -> Void)?
    public var onTimeUpdate: ((Double, Double) -> Void)?

    private let persistence: PersistenceServiceProtocol
    private let stallTimeout: TimeInterval
    private var timeObservation: PlaybackTimeObservation?
    private var cancellables = Set<AnyCancellable>()
    private var audioCancellables = Set<AnyCancellable>()
    private var progressTask: Task<Void, Never>?
    private var watchdog: Task<Void, Never>?
    private var nativeSeekID: UUID?
    private var nativeResume: Double?
    private var requestedStart: Double?
    private var nativeDisplayReady: (() -> Bool)?
    private var nativeVideoStarted = false
    private var firstUnconfirmedTime: Double?
    private var extendedVideoStarted = false
    private var wantsNativePlayback = true
    private var sample: (position: Double, duration: Double)?
    var hasPresentedMedia: Bool { sample != nil }
    private var lastPersistedPosition: Double?
    private var lastPersistedAt = Date.distantPast
    private var lastMotionAt = Date()
    private var lastMovementPosition: Double?
    private var wasPlayingBeforeInterruption = false
    private var backgroundWrite: UIBackgroundTaskIdentifier = .invalid

    public init(persistence: PersistenceServiceProtocol = PersistenceService.shared, stallTimeout: TimeInterval = 22) {
        self.persistence = persistence
        self.stallTimeout = stallTimeout
        super.init()
        setupNotifications()
    }

    private func setState(_ value: PlaybackState) {
        guard state != value else { return }
        state = value
        onStateChange?(value)
    }

    private func activateAudioSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .moviePlayback)
        try? session.setActive(true)
    }

    private func setupNotifications() {
        NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)
            .sink { [weak self] notification in
                let type = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
                let options = notification.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
                Task { @MainActor [weak self] in
                    guard let self, let raw = type, let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
                    switch type {
                    case .began:
                        self.wasPlayingBeforeInterruption = self.state == .playing || self.state == .buffering
                        self.pause()
                    case .ended:
                        if self.wasPlayingBeforeInterruption && AVAudioSession.InterruptionOptions(rawValue: options).contains(.shouldResume) {
                            self.play()
                        }
                        self.wasPlayingBeforeInterruption = false
                    @unknown default:
                        break
                    }
                }
            }.store(in: &audioCancellables)
        NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification)
            .sink { [weak self] notification in
                if notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue {
                    Task { @MainActor [weak self] in self?.pause() }
                }
            }.store(in: &audioCancellables)
    }

    public func loadAndPlay(stream: PlayableStream, mediaItem: MediaItem, episode: Episode? = nil, startAtSeconds: Double? = nil) {
        cleanupPlayer()
        guard !stream.isExpired else {
            setState(.failed("This stream link expired."))
            return
        }
        let assessment = FormatSupportEvaluator.shared.evaluate(stream: stream)
        guard assessment.recommendedPlayer != .unsupported else {
            setState(.failed(assessment.notes))
            return
        }

        currentStream = stream
        currentMediaItem = mediaItem
        currentEpisode = episode
        setState(.loading)
        activateAudioSession()
        let resume = startAtSeconds.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        requestedStart = resume
        if assessment.recommendedPlayer == .vlcKit {
            startExtendedPlayer(stream: stream, resumeSeconds: resume)
        } else {
            startNativePlayer(stream: stream, resumeSeconds: resume)
        }
        startWatchdog()
    }

    private func startNativePlayer(stream: PlayableStream, resumeSeconds: Double?) {
        activeEngine = .avPlayer
        nativeResume = resumeSeconds
        wantsNativePlayback = true
        let item = AVPlayerItem(url: stream.streamURL)
        let native = AVPlayer(playerItem: item)
        native.automaticallyWaitsToMinimizeStalling = true
        native.allowsExternalPlayback = true
        native.usesExternalPlaybackWhileExternalScreenIsActive = true
        // AVPlayer may start audio even when it cannot decode the video track.
        native.isMuted = true
        player = native

        item.publisher(for: \.status).receive(on: DispatchQueue.main).sink { [weak self, weak item] status in
            Task { @MainActor [weak self, weak item] in
                guard let self, let item, self.player?.currentItem === item, !self.state.isTerminal else { return }
                switch status {
                case .readyToPlay:
                    if let resume = self.nativeResume {
                        self.seekNative(to: resume, restoring: true)
                    } else if self.wantsNativePlayback {
                        self.player?.play()
                    }
                case .failed:
                    self.fallbackToVideoLAN()
                default:
                    break
                }
            }
        }.store(in: &cancellables)
        native.publisher(for: \.timeControlStatus).receive(on: DispatchQueue.main).sink { [weak self, weak native] status in
            Task { @MainActor [weak self, weak native] in
                guard let self, let native, self.player === native, !self.state.isTerminal else { return }
                switch status {
                case .playing:
                    self.setState(self.nativeVideoStarted ? .playing : .loading)
                    self.captureNativeProgress(force: false)
                case .waitingToPlayAtSpecifiedRate:
                    self.setState(.buffering)
                case .paused:
                    if self.state == .playing || self.state == .buffering || self.firstUnconfirmedTime != nil {
                        self.setState(.paused)
                        self.captureNativeProgress(force: true)
                    }
                @unknown default:
                    break
                }
            }
        }.store(in: &cancellables)
        let token = native.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.35, preferredTimescale: 600), queue: .main) { [weak self, weak native] _ in
            Task { @MainActor [weak self, weak native] in
                guard let self, let native, self.player === native else { return }
                self.captureNativeProgress(force: false)
            }
        }
        timeObservation = PlaybackTimeObservation(player: native, token: token)
        observeNativeItem(.AVPlayerItemTimeJumped, item: item) { $0.captureNativeProgress(force: true) }
        observeNativeItem(.AVPlayerItemDidPlayToEndTime, item: item) { engine in
            engine.captureNativeProgress(force: false)
            if engine.nativeVideoStarted { engine.finishPlayback() }
            else { engine.fallbackToVideoLAN() }
        }
        observeNativeItem(.AVPlayerItemFailedToPlayToEndTime, item: item) { $0.fallbackToVideoLAN() }
    }

    private func observeNativeItem(_ name: Notification.Name, item: AVPlayerItem, action: @escaping @MainActor (PlaybackEngine) -> Void) {
        NotificationCenter.default.publisher(for: name, object: item)
            .sink { [weak self, weak item] _ in
                Task { @MainActor [weak self, weak item] in
                    guard let self, let item, self.player?.currentItem === item, !self.state.isTerminal else { return }
                    action(self)
                }
            }.store(in: &cancellables)
    }

    // Query the actual presentation surface. A nonzero size or running clock
    // does not imply that AVKit has a decoded frame ready to display.
    func bindDisplay(for native: AVPlayer, isReady: @escaping () -> Bool) {
        guard player === native else { return }
        nativeDisplayReady = isReady
    }

    func fallbackToVideoLAN() {
        guard let stream = currentStream, player != nil, !state.isTerminal else { return }
        captureNativeProgress(force: true)
        let position = sample?.position ?? requestedStart
        stopNativePlayer()
        startExtendedPlayer(stream: stream, resumeSeconds: position)
        resetWatchdogClock()
    }

    private func startExtendedPlayer(stream: PlayableStream, resumeSeconds: Double?, preparedController: ExtendedPlaybackController? = nil) {
        activeEngine = .vlcKit
        firstUnconfirmedTime = nil
        extendedVideoStarted = false
        setState(.loading)
        let controller = preparedController ?? ExtendedPlaybackController(stream: stream, resumeSeconds: resumeSeconds)
        controller.onStateChange = { [weak self, weak controller] value in
            guard let self, let controller, self.extendedController === controller, !self.state.isTerminal else { return }
            switch value {
            case .completed:
                if controller.isCasting && !self.extendedVideoStarted {
                    self.returnToLocal(message: "The Cast receiver did not start. Playback has returned to this iPhone.")
                } else if self.extendedVideoStarted { self.finishPlayback() }
                else { self.failPlayback("This stream ended without video. Try another source.") }
            case .failed(let message):
                if controller.isCasting {
                    self.returnToLocal(message: "Casting could not continue. Playback has returned to this iPhone.")
                } else { self.failPlayback(message) }
            default:
                self.setState(value)
                if value == .paused { self.recordProgress(force: true) }
            }
        }
        controller.onTimeUpdate = { [weak self, weak controller] current, duration in
            guard let self, let controller, self.extendedController === controller else { return }
            // A Cast stream deliberately has no on-device video output. Only
            // a receiver-driven advancing timeline after resume can confirm
            // session activity; don't treat selecting a renderer as playback.
            let output: Bool
            if controller.isCasting {
                if !self.extendedVideoStarted {
                    if let first = self.castFirstTime, current > first + 0.5 {
                        self.extendedVideoStarted = true
                    } else if current < (self.castFirstTime ?? .infinity) {
                        self.castFirstTime = current
                    }
                }
                output = self.extendedVideoStarted
            } else { output = controller.hasVideoOutput }
            if output { self.extendedVideoStarted = true }
            else if !controller.isCasting && !self.extendedVideoStarted && self.clockAdvancedWithoutVideo(current) {
                self.failPlayback("This stream played audio without video. Try another source.")
                return
            }
            self.receiveSample(position: current, duration: duration, presenting: output)
        }
        extendedController = controller
        controller.play()
    }

    /// Transfer the already resolved, playing stream to a selected video renderer.
    /// Configuring a receiver never requests another torrent or changes cloud state.
    func startCasting(to renderer: VLCRendererItem) {
        guard let stream = currentStream, !state.isTerminal, castDeviceName == nil else { return }
        guard renderer.type.lowercased() == "chromecast", (renderer.flags & 2) != 0 else {
            castMessage = "This receiver does not support video."
            return
        }
        guard !stream.isExpired else {
            castMessage = "This link expired. Reopen the video before casting."
            return
        }
        guard hasPresentedMedia else {
            castMessage = "Wait until the video starts before casting."
            return
        }
        guard extendedController?.pipActive != true else {
            castMessage = "Close picture in picture before casting."
            return
        }
        captureNativeProgress(force: true)
        let position = sample?.position ?? requestedStart ?? 0
        let previous = activeEngine
        let prepared = ExtendedPlaybackController(stream: stream, resumeSeconds: position, renderer: renderer)
        guard prepared.rendererConfigured else {
            prepared.stop()
            castMessage = "This Cast receiver could not be configured. Your video is still playing locally."
            return
        }
        recordProgress(force: true)
        localEngineBeforeCast = previous
        castStartPosition = position
        castFirstTime = nil
        castMessage = nil
        castDeviceName = renderer.name
        stopNativePlayer()
        extendedController?.stop()
        extendedController = nil
        startExtendedPlayer(stream: stream, resumeSeconds: position, preparedController: prepared)
        resetWatchdogClock()
    }

    func stopCasting() { returnToLocal(message: nil) }

    private func returnToLocal(message: String?) {
        guard let stream = currentStream, castDeviceName != nil else { return }
        let position = sample?.position ?? castStartPosition ?? requestedStart
        let previous = localEngineBeforeCast
        recordProgress(force: true)
        extendedController?.stop()
        extendedController = nil
        castDeviceName = nil
        castStartPosition = nil
        castFirstTime = nil
        localEngineBeforeCast = nil
        castMessage = message
        requestedStart = position
        setState(.loading)
        activateAudioSession()
        if previous == .vlcKit { startExtendedPlayer(stream: stream, resumeSeconds: position) }
        else { startNativePlayer(stream: stream, resumeSeconds: position) }
        resetWatchdogClock()
    }

    func clearCastMessage() { castMessage = nil }

    private func startWatchdog() {
        resetWatchdogClock()
        watchdog = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
                guard let self, !self.state.isTerminal, self.currentStream != nil else { return }
                self.checkPlaybackActivity()
            }
        }
    }

    private func resetWatchdogClock() {
        lastMotionAt = .now
        lastMovementPosition = nil
    }

    private func checkPlaybackActivity() {
        if state == .paused && (castDeviceName == nil || extendedVideoStarted) {
            lastMotionAt = .now
            return
        }
        // Remote discovery/transcode/connection may need longer than local playback.
        let limit = castDeviceName == nil ? stallTimeout : max(45, stallTimeout)
        guard Date().timeIntervalSince(lastMotionAt) >= limit else { return }
        if castDeviceName != nil {
            returnToLocal(message: "The Cast receiver stopped responding. Playback has returned to this iPhone.")
        } else if player != nil {
            fallbackToVideoLAN()
        } else if extendedController?.isRestoringPosition == true {
            failPlayback("This source did not open a seekable timeline for your saved position.")
        } else if sample != nil {
            failPlayback("The stream stopped delivering playable video.")
        } else {
            failPlayback("The stream did not start in time. The link may be unavailable or its video could not be decoded.")
        }
    }

    public func play() {
        guard !state.isTerminal, player != nil || extendedController != nil else { return }
        activateAudioSession()
        resetWatchdogClock()
        if let extendedController {
            extendedController.play()
        } else {
            wantsNativePlayback = true
            if nativeResume == nil, player?.currentItem?.status == .readyToPlay { player?.play() }
        }
    }

    public func pause() {
        guard !state.isTerminal, player != nil || extendedController != nil else { return }
        if let extendedController {
            extendedController.pause()
        } else {
            wantsNativePlayback = false
            player?.pause()
            setState(.paused)
            captureNativeProgress(force: true)
        }
        recordProgress(force: true)
    }

    public func togglePlayPause() {
        if let extendedController { extendedController.togglePlayPause() }
        else if state == .playing || state == .buffering { pause() }
        else { play() }
    }

    public func seek(to seconds: Double) {
        guard seconds.isFinite, !state.isTerminal else { return }
        if let extendedController {
            extendedController.seek(to: seconds)
        } else if nativeResume == nil {
            seekNative(to: seconds, restoring: false)
        }
    }

    private func seekNative(to seconds: Double, restoring: Bool) {
        guard let player, player.currentItem?.status == .readyToPlay else { return }
        let duration = player.currentItem?.duration.seconds ?? .nan
        let target = duration.isFinite && duration > 0 ? min(max(0, seconds), max(0, duration - 0.25)) : max(0, seconds)
        let request = UUID()
        nativeSeekID = request
        resetWatchdogClock()
        let tolerance = CMTime(seconds: 0.1, preferredTimescale: 600)
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: tolerance, toleranceAfter: tolerance) { [weak self, weak player] completed in
            Task { @MainActor [weak self, weak player] in
                guard let self, let player, self.player === player, self.nativeSeekID == request, !self.state.isTerminal else { return }
                self.nativeSeekID = nil
                if restoring {
                    let actual = player.currentTime().seconds
                    guard completed, actual.isFinite, abs(actual - target) < 1 else {
                        self.fallbackToVideoLAN()
                        return
                    }
                    self.nativeResume = nil
                    if self.wantsNativePlayback { player.play() }
                }
                if completed { self.captureNativeProgress(force: true) }
            }
        }
    }

    public func skipForward(by seconds: Double = 10) { seek(to: currentTime + seconds) }
    public func skipBackward(by seconds: Double = 10) { seek(to: currentTime - seconds) }

    private var currentTime: Double {
        extendedController?.currentSeconds ?? player?.currentTime().seconds ?? 0
    }

    // Measure media time from the first sample after resume, not from zero.
    // A paused or buffering player uses the normal stall policy instead.
    private func clockAdvancedWithoutVideo(_ position: Double) -> Bool {
        guard position.isFinite, position >= 0 else { return false }
        guard let first = firstUnconfirmedTime, position >= first else {
            firstUnconfirmedTime = position
            return false
        }
        return position - first >= 4
    }

    private func captureNativeProgress(force: Bool) {
        guard !state.isTerminal, nativeResume == nil, nativeSeekID == nil,
              let player, player.currentItem?.status == .readyToPlay else { return }
        if !nativeVideoStarted {
            guard nativeDisplayReady?() == true || player.isExternalPlaybackActive else {
                if !force && clockAdvancedWithoutVideo(player.currentTime().seconds) {
                    fallbackToVideoLAN()
                }
                return
            }
            nativeVideoStarted = true
            player.isMuted = false
            if player.timeControlStatus == .playing { setState(.playing) }
        }
        receiveSample(position: player.currentTime().seconds, duration: player.currentItem?.duration.seconds ?? 0, presenting: true)
        if force { recordProgress(force: true) }
    }

    private func receiveSample(position: Double, duration: Double, presenting: Bool) {
        guard !state.isTerminal, position.isFinite, position >= 0 else { return }
        let duration = duration.isFinite && duration > 0 ? duration : (sample?.duration ?? 0)
        if presenting, position > 0, position != lastMovementPosition {
            lastMovementPosition = position
            lastMotionAt = .now
        }
        guard presenting, position > 0 || sample != nil else { return }
        sample = (position, duration)
        onTimeUpdate?(position, duration)
        recordProgress(force: false)
    }

    private func finishPlayback() {
        guard !state.isTerminal else { return }
        let position = max(currentTime.isFinite ? currentTime : 0, sample?.position ?? 0)
        let duration = extendedController?.durationSeconds ?? player?.currentItem?.duration.seconds ?? 0
        let end = duration.isFinite && duration > 0 ? duration : position
        enqueueProgress(position: end, duration: end, completed: true)
        setState(.completed)
    }

    private func failPlayback(_ message: String) {
        guard !state.isTerminal else { return }
        recordProgress(force: true)
        setState(.failed(message))
        extendedController?.stop()
        player?.pause()
    }

    private func recordProgress(force: Bool) {
        guard !state.isTerminal, let sample else { return }
        let delta = abs(sample.position - (lastPersistedPosition ?? 0))
        guard lastPersistedPosition == nil || delta > 0.05 else { return }
        guard force || (delta >= 0.35 && Date().timeIntervalSince(lastPersistedAt) >= 2) else { return }
        enqueueProgress(position: sample.position, duration: sample.duration, completed: false)
    }

    private func enqueueProgress(position: Double, duration: Double, completed: Bool) {
        guard let media = currentMediaItem else { return }
        lastPersistedPosition = position
        lastPersistedAt = .now
        let progress = UserWatchProgress(mediaItemId: media.id, mediaTitle: media.title, mediaType: media.type,
            posterURL: media.posterURL, backdropURL: media.backdropURL, episodeId: currentEpisode?.id,
            episodeCode: currentEpisode?.code, episodeTitle: currentEpisode?.title,
            positionSeconds: position, durationSeconds: duration, isCompleted: completed, episode: currentEpisode)
        let persistence = self.persistence
        let previous = progressTask
        progressTask = Task {
            await previous?.value
            await persistence.saveProgress(progress)
        }
    }

    public func checkpointBeforeSuspension() {
        guard currentMediaItem != nil else { return }
        if backgroundWrite == .invalid {
            backgroundWrite = UIApplication.shared.beginBackgroundTask(withName: "Save playback position") { [weak self] in
                Task { @MainActor in self?.finishBackgroundWrite() }
            }
        }
        captureNativeProgress(force: true)
        recordProgress(force: true)
        let id = backgroundWrite
        Task { [weak self] in
            await self?.progressTask?.value
            if self?.backgroundWrite == id { self?.finishBackgroundWrite() }
        }
    }

    private func finishBackgroundWrite() {
        guard backgroundWrite != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundWrite)
        backgroundWrite = .invalid
    }

    public func waitForProgressWrites() async { await progressTask?.value }

    private func stopNativePlayer() {
        timeObservation = nil
        cancellables.removeAll()
        nativeSeekID = nil
        nativeResume = nil
        nativeDisplayReady = nil
        nativeVideoStarted = false
        firstUnconfirmedTime = nil
        player?.pause()
        player = nil
    }

    public func cleanupPlayer() {
        let hadStream = currentStream != nil
        captureNativeProgress(force: true)
        recordProgress(force: true)
        watchdog?.cancel()
        watchdog = nil
        extendedController?.stop()
        extendedController = nil
        stopNativePlayer()
        activeEngine = .avPlayer
        castDeviceName = nil
        castMessage = nil
        localEngineBeforeCast = nil
        castFirstTime = nil
        castStartPosition = nil
        currentStream = nil
        currentMediaItem = nil
        currentEpisode = nil
        sample = nil
        requestedStart = nil
        extendedVideoStarted = false
        lastPersistedPosition = nil
        lastPersistedAt = .distantPast
        wasPlayingBeforeInterruption = false
        setState(.idle)
        if hadStream { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
    }
}

/// Owns one AVPlayer observation without reading actor-isolated state during destruction.
private final class PlaybackTimeObservation {
    private let player: AVPlayer
    private let token: Any

    init(player: AVPlayer, token: Any) {
        self.player = player
        self.token = token
    }

    deinit { player.removeTimeObserver(token) }
}
