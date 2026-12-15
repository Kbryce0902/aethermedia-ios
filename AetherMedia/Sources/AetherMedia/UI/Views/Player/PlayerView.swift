import AVKit
import SwiftUI
import UIKit

@MainActor
final class PlayerOrientationDelegate: NSObject, UIApplicationDelegate {
    private static var mask: UIInterfaceOrientationMask = .allButUpsideDown

    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        Self.mask
    }

    static func setLocked(_ locked: Bool) {
        mask = .allButUpsideDown
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive }) else { return }
        if locked {
            switch scene.interfaceOrientation {
            case .landscapeLeft: mask = .landscapeLeft
            case .landscapeRight: mask = .landscapeRight
            default: mask = .portrait
            }
        }
        var controller = scene.keyWindow?.rootViewController
        while let presented = controller?.presentedViewController { controller = presented }
        controller?.setNeedsUpdateOfSupportedInterfaceOrientations()
    }
}

@MainActor
public struct PlayerView: View {
    public let stream: PlayableStream
    public let mediaItem: MediaItem
    public let episode: Episode?
    public let resumeSeconds: Double?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @StateObject private var playbackEngine: PlaybackEngine
    @State private var closing = false
    @State private var visible = false
    @State private var locked = false
    @State private var fill = false
    @State private var rate: Float = 1
    @State private var countdown = 6
    @State private var showControls = true
    @State private var hideTask: Task<Void, Never>?
    @AppStorage("autoplayNext") private var autoplayNext = true
    private let onChooseAnotherSource: (() -> Void)?
    private let onRecovery: ((Double, Bool) -> Void)?
    private let onChangeSource: ((Double) -> Void)?
    private let onNext: (() -> Void)?

    public init(stream: PlayableStream, mediaItem: MediaItem, episode: Episode? = nil,
                resumeSeconds: Double? = nil, playbackEngine: PlaybackEngine? = nil,
                persistence: PersistenceServiceProtocol = PersistenceService.shared,
                onChooseAnotherSource: (() -> Void)? = nil,
                onRecovery: ((Double, Bool) -> Void)? = nil,
                onChangeSource: ((Double) -> Void)? = nil,
                onNext: (() -> Void)? = nil) {
        self.stream = stream
        self.mediaItem = mediaItem
        self.episode = episode
        self.resumeSeconds = resumeSeconds
        self.onChooseAnotherSource = onChooseAnotherSource
        self.onRecovery = onRecovery
        self.onChangeSource = onChangeSource
        self.onNext = onNext
        _playbackEngine = StateObject(wrappedValue: playbackEngine ?? PlaybackEngine(persistence: persistence))
    }

    public var body: some View {
        ZStack(alignment: .top) {
            Color.black.ignoresSafeArea()
            playbackSurface
            status
            if showControls || voiceOver || playbackEngine.state.isTerminal {
                toolbar
            }
            if let action = playbackEngine.skipAction, !playbackEngine.state.isTerminal {
                Button(action == .credits ? "Skip Credits" : "Skip Intro") { playbackEngine.performSkipAction() }
                    .buttonStyle(.borderedProminent)
                    .padding(.horizontal)
                    .padding(.bottom, 126)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            }
        }
        .preferredColorScheme(.dark)
        .foregroundStyle(.white)
        .statusBarHidden(!showControls)
        .onAppear {
            visible = true
            guard playbackEngine.state == .idle, !closing else { return }
            playbackEngine.loadAndPlay(stream: stream, mediaItem: mediaItem, episode: episode, startAtSeconds: resumeSeconds)
        }
        .onChange(of: rate) { _, value in
            playbackEngine.extendedController?.setRate(value)
            revealControls()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { playbackEngine.checkpointBeforeSuspension() }
            preventScreenSleep(whilePlaying: phase == .active && playbackEngine.state == .playing)
        }
        .onChange(of: playbackEngine.state) { _, state in
            preventScreenSleep(whilePlaying: scenePhase == .active && state == .playing)
            if case .failed = state, onRecovery != nil { close(.recover) }
            revealControls()
        }
        .onDisappear {
            visible = false
            hideTask?.cancel()
            preventScreenSleep(whilePlaying: false)
            if locked { PlayerOrientationDelegate.setLocked(false) }
            playbackEngine.cleanupPlayer()
        }
    }

    @ViewBuilder
    private var playbackSurface: some View {
        if let controller = playbackEngine.extendedController {
            ExtendedVideoPlayer(controller: controller, showControls: showControls || voiceOver,
                                toggleControls: toggleControls, interacted: revealControls)
                .id(ObjectIdentifier(controller))
                .onAppear {
                    if fill { controller.setFill(true) }
                    if rate != 1 { controller.setRate(rate) }
                }
        } else if let player = playbackEngine.player {
            NativeVideoPlayer(player: player, fill: fill, tapped: toggleControls) { forward in
                if forward { playbackEngine.skipForward() } else { playbackEngine.skipBackward() }
                revealControls()
            }
            .ignoresSafeArea()
        }
    }

    @ViewBuilder
    private var status: some View {
        switch playbackEngine.state {
        case .failed(let message):
            if onRecovery != nil {
                ProgressView("Finding another stream…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                let canChange = onChooseAnotherSource != nil || onChangeSource != nil
                VStack(spacing: 16) {
                    Image(systemName: "exclamationmark.triangle").font(.largeTitle).accessibilityHidden(true)
                    Text(message).multilineTextAlignment(.center)
                    Button(canChange ? "Choose Another Source" : "Close Player") {
                        close(canChange ? .change : .dismiss)
                    }
                    .buttonStyle(.borderedProminent)
                }
                .padding(32)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.black.opacity(0.9).ignoresSafeArea())
                .accessibilityIdentifier("playback-failure")
            }
        case .completed:
            VStack(spacing: 16) {
                Label("Watched", systemImage: "checkmark.circle").font(.headline)
                if onNext != nil {
                    Button("Play Next Episode") { close(.next) }
                        .buttonStyle(.borderedProminent)
                        .accessibilityIdentifier("play-next-episode")
                    if autoplayNext { Text("Up next in \(countdown)…").monospacedDigit() }
                }
                Button("Done") { close() }.buttonStyle(.bordered)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.black.opacity(0.9).ignoresSafeArea())
            .accessibilityIdentifier("playback-completed")
            .task(id: scenePhase) {
                guard scenePhase == .active, autoplayNext, onNext != nil else { return }
                while countdown > 0 {
                    do { try await Task.sleep(for: .seconds(1)) } catch { return }
                    guard !Task.isCancelled, visible, !closing else { return }
                    countdown -= 1
                }
                close(.next)
            }
        case .idle, .loading, .buffering:
            ZStack {
                if playbackEngine.state != .buffering {
                    CachedArtwork(url: mediaItem.backdropURL ?? mediaItem.posterURL, maxPixelSize: 1280)
                        .overlay(.black.opacity(0.62))
                        .ignoresSafeArea()
                }
                ProgressView(playbackEngine.state == .buffering ? "Buffering…" : "Starting your video…")
                    .tint(.white)
                    .padding(18)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .allowsHitTesting(false)
        default:
            EmptyView()
        }
    }

    private var toolbar: some View {
        HStack(spacing: 4) {
            Button { close() } label: {
                Image(systemName: "xmark").frame(width: 44, height: 44)
            }
            .accessibilityLabel("Close player")
            .accessibilityIdentifier("close-player")
            if !playbackEngine.state.isTerminal {
                Menu {
                    if onChangeSource != nil || onChooseAnotherSource != nil {
                        Button { close(.change) } label: { Label("Change Source", systemImage: "arrow.triangle.2.circlepath") }
                    }
                    Button {
                        locked.toggle()
                        PlayerOrientationDelegate.setLocked(locked)
                        revealControls()
                    } label: {
                        Label(locked ? "Unlock Rotation" : "Lock Rotation", systemImage: locked ? "lock.open" : "lock.rotation")
                    }
                    Button {
                        fill.toggle()
                        playbackEngine.extendedController?.setFill(fill)
                        revealControls()
                    } label: {
                        Label(fill ? "Fit to Screen" : "Fill Screen", systemImage: "aspectratio")
                    }
                    if playbackEngine.extendedController != nil {
                        Picker("Playback Speed", selection: $rate) {
                            ForEach([0.5, 0.75, 1, 1.25, 1.5, 1.75, 2] as [Float], id: \.self) { speed in
                                Text(String(format: "%g×", Double(speed))).tag(speed)
                            }
                        }
                    }
                } label: {
                    Image(systemName: locked ? "lock.fill" : "ellipsis").frame(width: 44, height: 44)
                }
                .accessibilityLabel("Playback options")
                .accessibilityIdentifier("playback-options")
            }
        }
        .font(.headline)
        .buttonStyle(.plain)
        .background(.ultraThinMaterial, in: Capsule())
        .padding(.top, 6)
    }

    private func preventScreenSleep(whilePlaying playing: Bool) {
        // AVKit manages the native player's idle timer itself.
        UIApplication.shared.isIdleTimerDisabled = playing && playbackEngine.extendedController != nil
    }

    private func revealControls() {
        showControls = true
        hideTask?.cancel()
        guard playbackEngine.state == .playing, !voiceOver else { return }
        hideTask = Task {
            do { try await Task.sleep(for: .seconds(7)) } catch { return }
            guard !Task.isCancelled else { return }
            showControls = false
        }
    }

    private func toggleControls() {
        if !showControls { revealControls() }
        else if !voiceOver { showControls = false }
    }

    private enum Exit { case dismiss, change, recover, next }

    private func close(_ reason: Exit = .dismiss) {
        guard !closing else { return }
        closing = true
        hideTask?.cancel()
        let position = playbackEngine.recoveryPosition
        let refresh = playbackEngine.refreshLink
        playbackEngine.cleanupPlayer()
        Task {
            await playbackEngine.waitForProgressWrites()
            guard visible else { return }
            switch reason {
            case .recover: onRecovery?(position, refresh)
            case .next: onNext?()
            case .change:
                if let onChangeSource { onChangeSource(position) }
                else { onChooseAnotherSource?(); dismiss() }
            case .dismiss: dismiss()
            }
        }
    }
}

/// AVKit owns the transport, native speed menu, media selection, AirPlay and PiP.
private struct NativeVideoPlayer: UIViewControllerRepresentable {
    let player: AVPlayer
    let fill: Bool
    let tapped: () -> Void
    let seek: (Bool) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let controller = AVPlayerViewController()
        controller.player = player
        controller.showsPlaybackControls = true
        controller.allowsPictureInPicturePlayback = true
        controller.canStartPictureInPictureAutomaticallyFromInline = true
        controller.delegate = context.coordinator
        let single = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tap))
        let double = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.skip(_:)))
        double.numberOfTapsRequired = 2
        single.require(toFail: double)
        for gesture in [single, double] {
            gesture.delegate = context.coordinator
            gesture.cancelsTouchesInView = false
            controller.view.addGestureRecognizer(gesture)
        }
        return controller
    }

    func updateUIViewController(_ controller: AVPlayerViewController, context: Context) {
        context.coordinator.parent = self
        if controller.player !== player { controller.player = player }
        controller.videoGravity = fill ? .resizeAspectFill : .resizeAspect
    }

    static func dismantleUIViewController(_ controller: AVPlayerViewController, coordinator: Coordinator) {
        controller.delegate = nil
        controller.player = nil
    }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate, @preconcurrency AVPlayerViewControllerDelegate {
        var parent: NativeVideoPlayer
        init(_ parent: NativeVideoPlayer) { self.parent = parent }

        @objc func tap() { parent.tapped() }
        @objc func skip(_ gesture: UITapGestureRecognizer) {
            guard let view = gesture.view else { return }
            parent.seek(gesture.location(in: view).x > view.bounds.midX)
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            var hit = touch.view
            while let view = hit {
                if view is UIControl { return false }
                hit = view.superview
            }
            guard let view = gestureRecognizer.view, let tap = gestureRecognizer as? UITapGestureRecognizer,
                  tap.numberOfTapsRequired == 2 else { return true }
            let point = touch.location(in: view)
            return point.y > 64 && point.y < view.bounds.height - 96 && abs(point.x - view.bounds.midX) > view.bounds.width * 0.18
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            (gestureRecognizer as? UITapGestureRecognizer)?.numberOfTapsRequired == 1
        }

        func playerViewController(_ playerViewController: AVPlayerViewController,
                                  restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void) {
            completionHandler(playerViewController.viewIfLoaded?.window != nil)
        }
    }
}
