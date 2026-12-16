import AVKit
import SwiftUI
import UIKit
import VLCKit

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
    @State private var showingCast = false
    @StateObject private var castDiscovery = CastDiscovery()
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

            if !playbackEngine.state.isTerminal {
                HStack(spacing: 10) {
                    Spacer()
                    if playbackEngine.castDeviceName == nil {
                        if playbackEngine.player != nil {
                            AirPlayRouteButton().frame(width: 44, height: 44)
                                .background(.ultraThinMaterial, in: Circle())
                                .accessibilityLabel("AirPlay")
                                .accessibilityIdentifier("airplay-button")
                        }
                    }
                    Button {
                        showingCast = true
                    } label: {
                        Image(systemName: playbackEngine.castDeviceName == nil ? "tv.and.mediabox" : "tv.fill")
                            .font(.headline).frame(width: 44, height: 44)
                            .background(.ultraThinMaterial, in: Circle())
                    }
                    .accessibilityLabel(playbackEngine.castDeviceName == nil ? "Cast to TV" : "Manage casting")
                    .accessibilityIdentifier("cast-button")
                }
                .padding(16)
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
        .sheet(isPresented: $showingCast) {
            castSheet
        }
        .alert("Cast to TV", isPresented: Binding(get: { playbackEngine.castMessage != nil },
                                                   set: { if !$0 { playbackEngine.clearCastMessage() } })) {
            Button("OK") { playbackEngine.clearCastMessage() }
        } message: {
            Text(playbackEngine.castMessage ?? "")
        }
        .onDisappear {
            castDiscovery.stop()
            playbackEngine.cleanupPlayer()
        }
    }

    @ViewBuilder
    private var playbackSurface: some View {
        if let controller = playbackEngine.extendedController {
            ExtendedVideoPlayer(controller: controller).id(ObjectIdentifier(controller))
        } else if let player = playbackEngine.player {
            NativeVideoPlayer(player: player, engine: playbackEngine).ignoresSafeArea()
        }
    }

    private var castSheet: some View {
        NavigationStack {
            List {
                if let device = playbackEngine.castDeviceName {
                    Section {
                        Label(device, systemImage: "tv.fill")
                        Button("Stop casting and play on iPhone", role: .destructive) {
                            playbackEngine.stopCasting()
                            showingCast = false
                        }
                        .accessibilityIdentifier("stop-cast")
                    } header: { Text("Current Cast device") }
                } else {
                    Section {
                        if let message = castDiscovery.message {
                            Text(message).foregroundStyle(.secondary)
                        } else if castDiscovery.destinations.isEmpty {
                            HStack(spacing: 12) {
                                if castDiscovery.isSearching { ProgressView() }
                                Text("Looking for TVs on your Wi-Fi network…")
                                    .foregroundStyle(.secondary)
                            }
                            Text("Make sure your TV or Google Cast device is powered on, on the same Wi-Fi, and Aether has Local Network permission.")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                        ForEach(castDiscovery.destinations) { destination in
                            Button {
                                playbackEngine.startCasting(to: destination.item)
                                showingCast = false
                            } label: {
                                Label(destination.name, systemImage: "tv")
                            }
                        }
                    } header: { Text("Chromecast & Google TV") }
                    Section {
                        if playbackEngine.player != nil {
                            HStack {
                                Label("AirPlay", systemImage: "airplay.video")
                                Spacer()
                                AirPlayRouteButton().frame(width: 44, height: 44)
                            }
                        } else {
                            Label("AirPlay screen mirroring", systemImage: "rectangle.on.rectangle")
                            Text("For this VLC video, open Control Center → Screen Mirroring and choose your AirPlay TV. Direct AirPlay video depends on the receiver and format.")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    } header: { Text("Apple TV & AirPlay TVs") }
                }
            }
            .navigationTitle("Cast to TV")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { showingCast = false } } }
        }
        .presentationDetents([.medium, .large])
        .onAppear { if playbackEngine.castDeviceName == nil { castDiscovery.start() } }
        .onDisappear {
            if playbackEngine.castDeviceName == nil { castDiscovery.stop() }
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

/// Actual iOS AirPlay output picker for AVPlayer video.
private struct AirPlayRouteButton: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.prioritizesVideoDevices = true
        view.tintColor = .white
        view.activeTintColor = .systemBlue
        return view
    }
    func updateUIView(_ view: AVRoutePickerView, context: Context) {}
}
