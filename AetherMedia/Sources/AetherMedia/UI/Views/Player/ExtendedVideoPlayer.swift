import SwiftUI
import UIKit

@MainActor
struct ExtendedVideoPlayer: View {
    @ObservedObject var controller: ExtendedPlaybackController
    @State private var showControls = true
    @State private var scrubbing = false
    @State private var seekValue: Double = 0

    var body: some View {
        ZStack {
            ExtendedVideoSurface(controller: controller)
                .ignoresSafeArea()
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            Color.clear
                .contentShape(Rectangle())
                .ignoresSafeArea()
                .onTapGesture { showControls.toggle() }
                .accessibilityHidden(true)

            if showControls {
                VStack {
                    if controller.isCasting {
                        Label("Casting to TV", systemImage: "tv.fill")
                            .font(.headline).padding(.top, 72)
                            .accessibilityIdentifier("cast-active")
                    }
                    Spacer()
                    transport
                    Spacer()
                    timeline
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 12)
            }
        }
        .foregroundStyle(.white)
    }

    private var transport: some View {
        let playing = controller.state == .playing || controller.state == .buffering || controller.state == .loading
        return HStack(spacing: 28) {
            Button { controller.seek(to: controller.currentSeconds - 10) } label: {
                Image(systemName: "gobackward.10")
            }
            .accessibilityLabel("Back ten seconds")
            .accessibilityIdentifier("extended-back")
            .disabled(!controller.canSeek || controller.isSeeking)

            Button { controller.togglePlayPause() } label: {
                Image(systemName: playing ? "pause.fill" : "play.fill")
            }
            .accessibilityLabel(playing ? "Pause" : "Play")
            .accessibilityIdentifier("extended-play-pause")

            Button { controller.seek(to: controller.currentSeconds + 10) } label: {
                Image(systemName: "goforward.10")
            }
            .accessibilityLabel("Forward ten seconds")
            .accessibilityIdentifier("extended-forward")
            .disabled(!controller.canSeek || controller.isSeeking)
        }
        .font(.system(size: 27))
        .buttonStyle(.bordered)
        .controlSize(.large)
        .padding(10)
        .background(.ultraThinMaterial, in: Capsule())
    }

    private var timeline: some View {
        VStack(spacing: 10) {
            let end = max(1, controller.durationSeconds)
            let position = scrubbing ? seekValue : controller.currentSeconds
            Slider(value: Binding(get: { min(max(0, position), end) }, set: { seekValue = $0 }),
                   in: 0...end, onEditingChanged: { editing in
                if editing {
                    seekValue = controller.currentSeconds
                    scrubbing = true
                } else {
                    controller.seek(to: seekValue)
                    scrubbing = false
                }
            })
            .disabled(!controller.canSeek || controller.isSeeking)
            .accessibilityLabel("Playback position")
            .accessibilityValue(format(position))
            .accessibilityIdentifier("extended-scrubber")

            HStack {
                Text("\(format(position)) / \(format(controller.durationSeconds))")
                    .monospacedDigit()
                    .accessibilityIdentifier("extended-playback-time")
                Spacer()
                if !controller.isCasting {
                    Button { controller.togglePiP() } label: {
                        Image(systemName: controller.pipActive ? "pip.exit" : "pip.enter")
                            .frame(minWidth: 36, minHeight: 36)
                    }
                    .disabled(!controller.pipAvailable)
                    .accessibilityLabel(controller.pipActive ? "Exit picture in picture" : "Picture in picture")
                    .accessibilityIdentifier("extended-pip")
                }
                if !controller.audioTracks.isEmpty { audioMenu }
                if !controller.subtitleTracks.isEmpty { subtitleMenu }
            }
            .font(.subheadline)

            if controller.isSeeking {
                Text("Seeking…").font(.footnote)
            } else if let message = controller.controlMessage {
                Text(message).font(.footnote)
            } else if !controller.canSeek && controller.state == .playing && controller.currentSeconds > 3 {
                Text("Seeking is unavailable for this stream.").font(.footnote)
            }
        }
        .padding(16)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18))
    }

    private var audioMenu: some View {
        Menu {
            ForEach(controller.audioTracks) { track in
                Button { controller.selectAudio(id: track.id) } label: {
                    Label(track.name, systemImage: track.selected ? "checkmark" : "speaker.wave.2")
                }
            }
        } label: {
            Image(systemName: "speaker.wave.2")
        }
        .accessibilityLabel("Audio tracks")
    }

    private var subtitleMenu: some View {
        Menu {
            Button("Off") { controller.selectSubtitle(id: nil) }
            ForEach(controller.subtitleTracks) { track in
                Button { controller.selectSubtitle(id: track.id) } label: {
                    Label(track.name, systemImage: track.selected ? "checkmark" : "captions.bubble")
                }
            }
        } label: {
            Image(systemName: "captions.bubble")
        }
        .accessibilityLabel("Subtitles")
    }

    private func format(_ value: Double) -> String {
        guard value.isFinite, value >= 0, value < Double(Int.max) else { return "0:00" }
        let seconds = Int(value)
        if seconds >= 3_600 { return String(format: "%d:%02d:%02d", seconds / 3_600, (seconds / 60) % 60, seconds % 60) }
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}

private struct ExtendedVideoSurface: UIViewRepresentable {
    let controller: ExtendedPlaybackController
    func makeUIView(context: Context) -> UIView { controller.videoView }
    func updateUIView(_ view: UIView, context: Context) {}
}
