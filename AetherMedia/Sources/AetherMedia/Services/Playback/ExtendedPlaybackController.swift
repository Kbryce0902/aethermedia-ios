import AVKit
import Combine
import Foundation
import UIKit
import VLCKit

public struct PlaybackTrack: Identifiable, Equatable {
    public let id: String
    public let name: String
    public let selected: Bool
}

/// Owns VideoLAN playback, including the asynchronous duration, seek and drawable lifecycle.
@MainActor
public final class ExtendedPlaybackController: NSObject, ObservableObject, VLCMediaPlayerDelegate {
    private let surface = VLCVideoSurface()
    public var videoView: UIView { surface }
    @Published public private(set) var state: PlaybackState = .loading
    @Published public private(set) var currentSeconds: Double = 0
    @Published public private(set) var durationSeconds: Double = 0
    @Published public private(set) var canSeek = false
    @Published public private(set) var isSeeking = false
    @Published public private(set) var controlMessage: String?
    @Published public private(set) var audioTracks: [PlaybackTrack] = []
    @Published public private(set) var subtitleTracks: [PlaybackTrack] = []
    @Published public private(set) var pipAvailable = false
    @Published public private(set) var pipActive = false
    public private(set) var rendererConfigured = false
    public let renderer: VLCRendererItem?
    public var isCasting: Bool { renderer != nil && rendererConfigured }

    public var onStateChange: ((PlaybackState) -> Void)?
    public var onTimeUpdate: ((Double, Double) -> Void)?

    private let owner = VLCPlaybackOwner()
    private var player: VLCMediaPlayer { owner.player }
    private var resumeSeconds: Double?
    private var seekTask: Task<Void, Never>?
    private var pendingSeek: Double?
    private var wasRestoring = false
    private var seekDeadline: Date?
    private var wantsPlayback = false
    private var started = false
    private var stopped = false
    private var didPlay = false

    public var hasVideoOutput: Bool { player.hasVideoOut }
    var isRestoringPosition: Bool { resumeSeconds != nil || wasRestoring }

    public init(stream: PlayableStream, resumeSeconds: Double? = nil, renderer: VLCRendererItem? = nil) {
        self.renderer = renderer
        self.resumeSeconds = resumeSeconds.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        super.init()
        surface.backgroundColor = .black
        surface.clipsToBounds = true
        surface.mediaPlayer = player
        surface.onPiPReady = { [weak self] ready in
            Task { @MainActor in self?.pipAvailable = ready && AVPictureInPictureController.isPictureInPictureSupported() }
        }
        surface.onPiPState = { [weak self] active in
            Task { @MainActor in self?.pipActive = active }
        }
        surface.onPiPPlay = { [weak self] in Task { @MainActor in self?.play() } }
        surface.onPiPPause = { [weak self] in Task { @MainActor in self?.pause() } }
        surface.onLayoutInWindow = { [weak self] in self?.startWhenAttached() }
        player.timeChangeUpdateInterval = 0.15
        player.minimalTimePeriod = 100_000
        player.delegate = self
        if let media = VLCMedia(url: stream.streamURL) {
            media.addOption(":network-caching=1500")
            player.media = media
        }
        if let renderer {
            rendererConfigured = player.setRendererItem(renderer)
        }
    }

    public func play() {
        guard !stopped, !state.isTerminal else { return }
        wantsPlayback = true
        if started {
            player.play()
        } else {
            startWhenAttached()
        }
    }

    private func startWhenAttached() {
        guard wantsPlayback, !started, !stopped, !state.isTerminal,
              (isCasting || (surface.window != nil && !surface.bounds.isEmpty)) else { return }
        guard player.media != nil else {
            setState(.failed("VideoLAN could not open the stream URL."))
            return
        }
        started = true
        if !isCasting { player.drawable = surface }
        player.play()
    }

    public func pause() {
        guard !stopped, !state.isTerminal else { return }
        if started && didPlay && !player.canPause {
            controlMessage = "This stream does not support pausing."
            return
        }
        wantsPlayback = false
        if started { player.pause() }
        setState(.paused)
        updateTimeline()
    }

    public func togglePiP() {
        guard !stopped, !isCasting, pipAvailable else { return }
        if pipActive { surface.stopPiP() } else { surface.startPiP() }
    }

    public func togglePlayPause() {
        if wantsPlayback { pause() } else { play() }
    }

    public func seek(to seconds: Double) {
        guard !stopped, !state.isTerminal, seconds.isFinite, !isRestoringPosition else { return }
        guard canSeek else {
            controlMessage = "This stream does not offer a seekable timeline."
            return
        }
        requestSeek(seconds, restoring: false)
    }

    private func requestSeek(_ seconds: Double, restoring: Bool) {
        let target = min(max(0, seconds), max(0, durationSeconds - 0.25))
        seekTask?.cancel()
        pendingSeek = target
        wasRestoring = restoring
        isSeeking = true
        controlMessage = nil
        seekDeadline = Date().addingTimeInterval(6)
        player.time = VLCTime(number: NSNumber(value: Int64(target * 1_000)))
        // VLCKit's normal time notifications stop when paused. Confirm the new clock
        // ourselves so a seek while paused updates both the slider and saved progress.
        seekTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, self.pendingSeek != nil, !self.stopped else { return }
                self.updateTimeline()
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }

    public func selectAudio(id: String) {
        player.audioTracks.first { $0.trackId == id }?.isSelectedExclusively = true
        refreshTracks()
    }

    public func selectSubtitle(id: String?) {
        if let id { player.textTracks.first { $0.trackId == id }?.isSelectedExclusively = true }
        else { player.deselectAllTextTracks() }
        refreshTracks()
    }

    public func stop() {
        guard !stopped else { return }
        stopped = true
        seekTask?.cancel()
        surface.detachPiP()
        pipAvailable = false
        pipActive = false
        player.delegate = nil
        player.stop()
        player.drawable = nil
        surface.onLayoutInWindow = nil
        onStateChange = nil
        onTimeUpdate = nil
    }

    private func setState(_ value: PlaybackState) {
        guard !stopped, !state.isTerminal, state != value else { return }
        state = value
        surface.invalidatePiP()
        onStateChange?(value)
    }

    private func refreshTracks() {
        let audio = player.audioTracks.map { PlaybackTrack(id: $0.trackId, name: $0.trackName, selected: $0.isSelected) }
        let subtitles = player.textTracks.map { PlaybackTrack(id: $0.trackId, name: $0.trackName, selected: $0.isSelected) }
        if audioTracks != audio { audioTracks = audio }
        if subtitleTracks != subtitles { subtitleTracks = subtitles }
    }

    private func updateTimeline() {
        guard !stopped, !state.isTerminal else { return }
        if durationSeconds == 0, let length = player.media?.length.value?.doubleValue, length > 0 {
            durationSeconds = length / 1_000
        }
        let seekable = durationSeconds > 0 && player.isSeekable
        if seekable != canSeek { canSeek = seekable; surface.invalidatePiP() }

        if let resumeSeconds, didPlay, canSeek {
            self.resumeSeconds = nil
            requestSeek(resumeSeconds, restoring: true)
            return
        }
        guard let time = player.time.value?.doubleValue, time.isFinite, time >= 0 else {
            expireSeekIfNeeded()
            return
        }
        let current = time / 1_000
        if let target = pendingSeek {
            if abs(current - target) > 0.65 {
                expireSeekIfNeeded()
                return
            }
            clearSeek()
        }
        guard resumeSeconds == nil else { return }
        if current > 0 || currentSeconds == 0 || player.state == .paused || player.isPlaying {
            currentSeconds = current
        }
        if didPlay { onTimeUpdate?(currentSeconds, durationSeconds) }
    }

    private func clearSeek() {
        pendingSeek = nil
        seekDeadline = nil
        isSeeking = false
        wasRestoring = false
        seekTask?.cancel()
        seekTask = nil
    }

    private func expireSeekIfNeeded() {
        guard let deadline = seekDeadline, Date() >= deadline else { return }
        let wasRestoring = wasRestoring
        clearSeek()
        if wasRestoring {
            setState(.failed("This source could not seek to your saved position."))
        } else {
            controlMessage = "This source did not respond to the seek."
        }
    }

    nonisolated public func mediaPlayerLengthChanged(_ length: Int64) {
        Task { @MainActor [weak self] in
            guard let self, !self.stopped, !self.state.isTerminal, length > 0 else { return }
            self.durationSeconds = Double(length) / 1_000
            self.surface.invalidatePiP()
            self.updateTimeline()
        }
    }

    nonisolated public func mediaPlayerStateChanged(_ newState: VLCMediaPlayerState) {
        Task { @MainActor [weak self] in
            guard let self, !self.stopped, !self.state.isTerminal else { return }
            switch newState {
            case .opening:
                if self.wantsPlayback { self.setState(.loading) }
            case .playing:
                self.didPlay = true
                if !self.wantsPlayback {
                    self.player.pause()
                    return
                }
                self.updateTimeline()
                self.refreshTracks()
                self.setState(.playing)
            case .paused:
                self.updateTimeline()
                self.setState(.paused)
            case .error:
                self.setState(.failed("VideoLAN could not read or decode this stream. The link may have expired, or the file may use an unsupported format."))
            case .stopping:
                self.updateTimeline()
            case .stopped:
                // This VLCKit build reports EOF as Stopped. Explicit stops remove
                // the delegate first. A stop well before the end is a failure.
                let nearEnd = self.durationSeconds > 0 && self.currentSeconds >= self.durationSeconds - 1
                if self.didPlay && self.wantsPlayback && self.pendingSeek == nil && nearEnd && self.currentSeconds > 0 {
                    self.setState(.completed)
                } else if self.started {
                    self.setState(.failed("The stream stopped before playback could finish."))
                }
            default:
                break
            }
        }
    }

    nonisolated public func mediaPlayerTimeChanged(_ notification: Notification) {
        Task { @MainActor [weak self] in self?.updateTimeline() }
    }

    nonisolated public func mediaPlayerBufferingChanged(_ progress: Float) {
        Task { @MainActor [weak self] in
            guard let self, !self.stopped, self.wantsPlayback, !self.state.isTerminal else { return }
            if progress < 1 { self.setState(.buffering) }
            else if self.player.isPlaying { self.setState(.playing) }
        }
    }
}

@MainActor
private final class VLCVideoSurface: AetherPiPSurface {
    var onLayoutInWindow: (() -> Void)?

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { onLayoutInWindow?() }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if window != nil { onLayoutInWindow?() }
    }
}

/// Ensures decoder teardown does not read main-actor state in deinit.
private final class VLCPlaybackOwner {
    let player = VLCMediaPlayer()
    deinit {
        player.delegate = nil
        player.stop()
        player.drawable = nil
    }
}
