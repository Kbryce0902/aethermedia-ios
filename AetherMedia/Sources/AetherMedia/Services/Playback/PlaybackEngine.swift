@preconcurrency import AVFoundation
import Combine
import Foundation
import UIKit

public enum PlaybackState: Sendable, Equatable {
    case idle, loading, playing, paused, buffering, completed
    case failed(String)

    var isTerminal: Bool {
        if case .failed = self { return true }
        return self == .completed
    }
}

enum PlaybackSkip: Equatable {
    case intro(Double)
    case credits

    static func action(episode: Episode?, position: Double, duration: Double) -> Self? {
        guard let episode, duration.isFinite, duration > 0, position.isFinite,
              position >= 0, position < duration else { return nil }
        if let start = episode.creditsStartSeconds, start > 0, position >= start {
            return .credits
        }
        if let end = episode.introEndSeconds, end > position, end < duration,
           end < (episode.creditsStartSeconds ?? duration) {
            return .intro(end)
        }
        return nil
    }
}

struct PlaybackPreferences {
    let engine: String
    let audio: String
    let subtitles: String?

    init(defaults: UserDefaults = .standard) {
        engine = defaults.string(forKey: "playbackEngine") ?? "auto"
        audio = defaults.string(forKey: "audioLanguage") ?? ""
        let language = defaults.string(forKey: "subtitleLanguage") ?? ""
        subtitles = defaults.bool(forKey: "autoSubtitles")
            ? (language.isEmpty ? Locale.preferredLanguages.first : language) : nil
    }

    // MKV uses ISO-639-2 as well as BCP-47. Also handle tracks with only a visible name.
    static func matches(_ preference: String, language: String?, name: String) -> Bool {
        guard !preference.isEmpty else { return false }
        let code = Locale.Language(identifier: preference).languageCode
        guard let code else { return false }
        if let language, !language.isEmpty,
           Locale.Language(identifier: language).languageCode == code { return true }
        let tokens = name.lowercased().components(separatedBy: CharacterSet.letters.inverted)
        for locale in [Locale.current, Locale(identifier: "en"), Locale(identifier: preference)] {
            if let title = locale.localizedString(forLanguageCode: code.identifier),
               tokens.contains(title.lowercased()) { return true }
        }
        return tokens.contains(code.identifier.lowercased())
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
    public private(set) var currentStream: PlayableStream?
    public private(set) var currentMediaItem: MediaItem?
    public private(set) var currentEpisode: Episode?
    public var onStateChange: ((PlaybackState) -> Void)?
    public var onTimeUpdate: ((Double, Double) -> Void)?

    @Published private(set) var skipAction: PlaybackSkip?
    private(set) var refreshLink = false
    private var initialPosition: Double = 0
    private var nativeAudioOnlySince: Date?
    private var preferenceTask: Task<Void, Never>?
    private let preferences: PlaybackPreferences
    var recoveryPosition: Double { sample?.position ?? initialPosition }

    private let persistence: PersistenceServiceProtocol
    private let stallTimeout: TimeInterval
    private var timeObservation: PlaybackTimeObservation?
    private var cancellables = Set<AnyCancellable>()
    private var audioCancellables = Set<AnyCancellable>()
    private var progressTask: Task<Void, Never>?
    private var watchdog: Task<Void, Never>?
    private var nativeSeekID: UUID?
    private var nativeResume: Double?
    private var wantsNativePlayback = true
    private var sample: (position: Double, duration: Double)?
    private var lastPersistedPosition: Double?
    private var lastPersistedAt = Date.distantPast
    private var lastMotionAt = Date()
    private var lastMovementPosition: Double?
    private var wasPlayingBeforeInterruption = false
    private var backgroundWrite: UIBackgroundTaskIdentifier = .invalid

    public init(persistence: PersistenceServiceProtocol = PersistenceService.shared, stallTimeout: TimeInterval = 14, defaults: UserDefaults = .standard) {
        self.persistence = persistence
        self.stallTimeout = stallTimeout
        self.preferences = PlaybackPreferences(defaults: defaults)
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
        let resume = startAtSeconds.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        initialPosition = resume ?? 0
        guard !stream.isExpired else {
            refreshLink = true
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
        if preferences.engine == "extended" ||
            (preferences.engine != "native" && assessment.recommendedPlayer == .vlcKit) {
            startExtendedPlayer(stream: stream, resumeSeconds: resume)
        } else {
            startNativePlayer(stream: stream, resumeSeconds: resume)
        }
        startWatchdog()
    }

    private func startNativePlayer(stream: PlayableStream, resumeSeconds: Double?) {
        nativeResume = resumeSeconds
        wantsNativePlayback = true
        let item = AVPlayerItem(url: stream.streamURL)
        let native = AVPlayer(playerItem: item)
        native.allowsExternalPlayback = true
        native.automaticallyWaitsToMinimizeStalling = true
        if !preferences.audio.isEmpty {
            native.setMediaSelectionCriteria(AVPlayerMediaSelectionCriteria(
                preferredLanguages: [preferences.audio], preferredMediaCharacteristics: nil), forMediaCharacteristic: .audible)
        }
        if let preferred = preferences.subtitles {
            preferenceTask = Task { [weak item] in
                guard let item, let group = try? await item.asset.loadMediaSelectionGroup(for: .legible),
                      !Task.isCancelled else { return }
                let choice = group.options.first {
                    PlaybackPreferences.matches(preferred, language: $0.extendedLanguageTag ?? $0.locale?.identifier, name: $0.displayName)
                }
                if let choice { item.select(choice, in: group) }
            }
        }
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
                    self.setState(.playing)
                case .waitingToPlayAtSpecifiedRate:
                    self.setState(.buffering)
                case .paused:
                    if self.state == .playing || self.state == .buffering {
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
        observeNativeItem(.AVPlayerItemNewAccessLogEntry, item: item) { engine in
            guard let event = engine.player?.currentItem?.accessLog()?.events.last,
                  event.numberOfBytesTransferred >= 128_000, event.transferDuration >= 0.2,
                  event.observedBitrate.isFinite, event.observedBitrate > 0 else { return }
            NetworkConditions.shared.observe(bitsPerSecond: event.observedBitrate)
        }
        observeNativeItem(.AVPlayerItemTimeJumped, item: item) { $0.captureNativeProgress(force: true) }
        observeNativeItem(.AVPlayerItemDidPlayToEndTime, item: item) { $0.finishPlayback() }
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

    private func fallbackToVideoLAN() {
        guard let stream = currentStream, player != nil, !state.isTerminal else { return }
        captureNativeProgress(force: true)
        let status = player?.currentItem?.errorLog()?.events.last?.errorStatusCode
        refreshLink = stream.isExpired || status == 401 || status == 403 || status == 410
        if refreshLink || status == 404 || preferences.engine == "native" {
            failPlayback(refreshLink ? "This stream link expired." : "This source could not play on this device.")
            return
        }
        let position = nativeResume ?? sample?.position
        stopNativePlayer()
        startExtendedPlayer(stream: stream, resumeSeconds: position)
        resetWatchdogClock()
    }

    private func startExtendedPlayer(stream: PlayableStream, resumeSeconds: Double?) {
        activeEngine = .vlcKit
        setState(.loading)
        let controller = ExtendedPlaybackController(stream: stream, resumeSeconds: resumeSeconds, preferences: preferences)
        controller.onStateChange = { [weak self, weak controller] value in
            guard let self, let controller, self.extendedController === controller, !self.state.isTerminal else { return }
            switch value {
            case .completed:
                self.finishPlayback()
            case .failed(let message):
                // VLCKit does not expose the origin's HTTP status. A drop after
                // confirmed motion can warrant one fresh URL, never a retry loop.
                self.refreshLink = self.refreshLink || controller.currentSeconds > 0
                self.failPlayback(message)
            default:
                self.setState(value)
                if value == .paused { self.recordProgress(force: true) }
            }
        }
        controller.onTimeUpdate = { [weak self, weak controller] current, duration in
            guard let self, let controller, self.extendedController === controller else { return }
            self.receiveSample(position: current, duration: duration, presenting: controller.hasVideoOutput)
        }
        extendedController = controller
        controller.play()
    }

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
        if state == .paused {
            lastMotionAt = .now
            nativeAudioOnlySince = nil
            return
        }
        // Audio may advance normally when the container has no decodable video.
        if let player, state == .playing, !player.isExternalPlaybackActive,
           let item = player.currentItem, item.presentationSize == .zero {
            if let since = nativeAudioOnlySince {
                if Date().timeIntervalSince(since) >= min(5, stallTimeout) {
                    fallbackToVideoLAN()
                    return
                }
            } else { nativeAudioOnlySince = .now }
        } else { nativeAudioOnlySince = nil }
        guard Date().timeIntervalSince(lastMotionAt) >= stallTimeout else { return }
        if player != nil, sample == nil {
            fallbackToVideoLAN()
        } else if extendedController?.isRestoringPosition == true {
            failPlayback("This source did not open a seekable timeline for your saved position.")
        } else if sample != nil {
            refreshLink = true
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
        if restoring, duration.isFinite, duration > 0, seconds >= duration {
            failPlayback("This video ends before your saved position.")
            return
        }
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

    private func captureNativeProgress(force: Bool) {
        guard !state.isTerminal, nativeResume == nil, nativeSeekID == nil,
              let player, player.currentItem?.status == .readyToPlay else { return }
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
        let action = PlaybackSkip.action(episode: currentEpisode, position: position, duration: duration)
        if skipAction != action { skipAction = action }
        sample = (position, duration)
        onTimeUpdate?(position, duration)
        recordProgress(force: false)
    }

    func performSkipAction() {
        guard !state.isTerminal else { return }
        switch skipAction {
        case .intro(let end): seek(to: end)
        case .credits:
            finishPlayback()
            player?.pause()
            extendedController?.stop()
        case nil: break
        }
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
        refreshLink = refreshLink || currentStream?.isExpired == true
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
        preferenceTask?.cancel()
        preferenceTask = nil
        nativeAudioOnlySince = nil
        timeObservation = nil
        cancellables.removeAll()
        nativeSeekID = nil
        nativeResume = nil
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
        currentStream = nil
        currentMediaItem = nil
        currentEpisode = nil
        sample = nil
        initialPosition = 0
        refreshLink = false
        skipAction = nil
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
