import AVKit
import SwiftUI
import UIKit

@MainActor
public struct PlayerView: View {
    public let stream: PlayableStream
    public let mediaItem: MediaItem
    public let episode: Episode?
    public let resumeSeconds: Double?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var playbackEngine: PlaybackEngine
    @State private var closing = false
    private let retryStartup: Bool
    private let onChooseAnotherSource: ((Bool) -> Void)?

    public init(stream: PlayableStream, mediaItem: MediaItem, episode: Episode? = nil,
                resumeSeconds: Double? = nil, playbackEngine: PlaybackEngine? = nil,
                persistence: PersistenceServiceProtocol = PersistenceService.shared,
                retryStartup: Bool = false, onChooseAnotherSource: ((Bool) -> Void)? = nil) {
        self.stream = stream
        self.mediaItem = mediaItem
        self.episode = episode
        self.resumeSeconds = resumeSeconds
        self.retryStartup = retryStartup
        self.onChooseAnotherSource = onChooseAnotherSource
        _playbackEngine = StateObject(wrappedValue: playbackEngine ?? PlaybackEngine(persistence: persistence))
    }

    public var body: some View {
        ZStack(alignment: .topLeading) {
            Color.black.ignoresSafeArea()
            playbackSurface
            if case .failed(let message) = playbackEngine.state {
                if retryStartup && !playbackEngine.hasPresentedMedia {
                    ProgressView("Trying another stream…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .onAppear { close(chooseAnother: true, automatic: true) }
                } else {
                    endPanel(symbol: "exclamationmark.triangle", message: message,
                             button: onChooseAnotherSource == nil ? "Close Player" : "Choose Another Source") {
                        close(chooseAnother: onChooseAnotherSource != nil)
                    }
                    .accessibilityIdentifier("playback-failure")
                }
            } else if playbackEngine.state == .completed {
                endPanel(symbol: "checkmark.circle", message: "Watched", button: "Done") { close() }
                .accessibilityIdentifier("playback-completed")
            } else if playbackEngine.state == .loading || playbackEngine.state == .buffering {
                ProgressView("Loading stream…")
                    .tint(.white)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .allowsHitTesting(false)
            }

            if playbackEngine.player != nil && playbackEngine.state == .paused {
                Button("Try VLC") { playbackEngine.fallbackToVideoLAN() }
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 16).frame(minHeight: 44)
                    .background(.ultraThinMaterial, in: Capsule())
                    .frame(maxWidth: .infinity)
                    .padding(.top, 82)
                    .accessibilityIdentifier("switch-to-vlc")
            }

            Button { close() } label: {
                Image(systemName: "xmark").font(.headline).padding(14)
                    .background(.ultraThinMaterial).clipShape(Circle())
            }
            .accessibilityLabel("Close player")
            .accessibilityIdentifier("close-player")
            .padding(16)
        }
        .foregroundStyle(.white)
        .onAppear {
            playbackEngine.loadAndPlay(stream: stream, mediaItem: mediaItem, episode: episode, startAtSeconds: resumeSeconds)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { playbackEngine.checkpointBeforeSuspension() }
        }
        .onDisappear { playbackEngine.cleanupPlayer() }
    }

    @ViewBuilder
    private var playbackSurface: some View {
        if let controller = playbackEngine.extendedController {
            ExtendedVideoPlayer(controller: controller).id(ObjectIdentifier(controller))
        } else if let player = playbackEngine.player {
            NativeVideoPlayer(player: player, engine: playbackEngine).ignoresSafeArea()
        }
    }

    private func endPanel(symbol: String, message: String, button: String, action: @escaping () -> Void) -> some View {
        VStack(spacing: 16) {
            Image(systemName: symbol).font(.largeTitle).accessibilityHidden(true)
            Text(message).multilineTextAlignment(.center)
            Button(button, action: action).buttonStyle(.borderedProminent)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.opacity(0.90).ignoresSafeArea())
    }

    private func close(chooseAnother: Bool = false, automatic: Bool = false) {
        guard !closing else { return }
        closing = true
        playbackEngine.cleanupPlayer()
        Task {
            await playbackEngine.waitForProgressWrites()
            if chooseAnother { onChooseAnotherSource?(automatic) }
            dismiss()
        }
    }
}

/// System controls retain scrubbing, media selection, AirPlay and PiP for AVPlayer.
@MainActor
private struct NativeVideoPlayer: UIViewControllerRepresentable {
    let player: AVPlayer
    let engine: PlaybackEngine

    private func attach(_ controller: AVPlayerViewController) {
        controller.player = player
        engine.bindDisplay(for: player) { [weak controller] in
            controller?.isReadyForDisplay == true
        }
    }

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let controller = AVPlayerViewController()
        attach(controller)
        controller.showsPlaybackControls = true
        controller.allowsPictureInPicturePlayback = true
        controller.canStartPictureInPictureAutomaticallyFromInline = true
        return controller
    }

    func updateUIViewController(_ controller: AVPlayerViewController, context: Context) {
        if controller.player !== player { attach(controller) }
    }

    static func dismantleUIViewController(_ controller: AVPlayerViewController, coordinator: ()) {
        controller.player = nil
    }
}
