import Combine
import Network
import SwiftUI
import VideoToolbox

/// The system path and measured throughput on that path are independent signals.
/// Never run a speed test or keep a bandwidth estimate across interface changes.
final class NetworkConditions: @unchecked Sendable {
    static let shared = NetworkConditions()
    static let pathChanged = Notification.Name("AetherPathChanged")
    private let monitor = NWPathMonitor()
    private let lock = NSLock()
    private var path: NWPath?
    private var sample: (mbps: Double, measured: Date)?

    private init() {
        monitor.pathUpdateHandler = { [weak self] path in
            guard let self else { return }
            self.lock.withLock {
                if self.path != path { self.sample = nil }
                self.path = path
            }
            DispatchQueue.main.async { NotificationCenter.default.post(name: Self.pathChanged, object: nil) }
        }
        monitor.start(queue: DispatchQueue(label: "aether.path", qos: .utility))
    }

    func observe(bitsPerSecond: Double) {
        guard bitsPerSecond.isFinite, bitsPerSecond > 100_000 else { return }
        lock.withLock {
            let value = bitsPerSecond / 1_000_000
            sample = ((sample?.mbps ?? value) * 0.4 + value * 0.6, Date())
        }
    }

    func policy(runtime: Int?) throws -> ViewingPolicy {
        let (path, measured) = lock.withLock { (self.path, sample) }
        let defaults = UserDefaults.standard
        let cellular = defaults.string(forKey: "cellular") ?? "auto"
        if path?.status == .unsatisfied { throw PlaybackProblem.offline }
        if cellular == "wifi", path?.usesInterfaceType(.wifi) != true && path?.usesInterfaceType(.wiredEthernet) != true {
            throw PlaybackProblem.cellular
        }
        var value = ViewingPolicy(defaults: defaults, runtime: runtime)
        value.hardwareAV1 = VTIsHardwareDecodeSupported(kCMVideoCodecType_AV1)
        let mobile = path?.usesInterfaceType(.cellular) == true || path?.isExpensive == true
        value.lowData = path?.isConstrained == true || (mobile && cellular == "saver")
        if let measured, Date().timeIntervalSince(measured.measured) < 300 {
            value.bandwidthMbps = measured.mbps
        } else if mobile { value.bandwidthMbps = 7 }
        return value
    }
}

struct WatchRequest: Identifiable {
    let id = UUID()
    let episode: Episode?
    let manual: Bool
}

@MainActor
struct WatchSessionView: View {
    let item: MediaItem
    let request: WatchRequest
    let episodes: [Episode]
    let runtime: Int?
    let manager: ProviderManager
    let persistence: PersistenceServiceProtocol

    @Environment(\.dismiss) private var dismiss
    @State private var episode: Episode?
    @State private var nextEpisode: Episode?
    @State private var resume = 0.0
    @State private var session: AutomaticPlayback?
    @State private var current: PlayableStream?
    @State private var manual = false
    @State private var problem: PlaybackProblem?
    @State private var status = "Finding the best stream…"
    @State private var job: Task<Void, Never>?
    @State private var launched = false
    @State private var profile = false
    @AppStorage("manualSource") private var preferManual = false

    var body: some View {
        ZStack { content }
            .onAppear { launchSession() }
            .onDisappear { job?.cancel() }
            .onReceive(NotificationCenter.default.publisher(for: NetworkConditions.pathChanged)) { _ in
                enforceNetworkPolicy()
            }
            .sheet(isPresented: $profile) { SettingsView() }
    }

    @ViewBuilder private var content: some View {
        if let stream = current {
            player(for: stream).id(stream.id)
        } else if manual {
            SourceSelectionSheet(mediaItem: item, episode: episode, providerManager: manager,
                                 onStreamResolved: presentStream)
        } else {
            waiting
        }
    }

    private func player(for stream: PlayableStream) -> PlayerView {
        var nextAction: (() -> Void)?
        if nextEpisode != nil { nextAction = { self.playNext() } }
        return PlayerView(stream: stream, mediaItem: item, episode: episode, resumeSeconds: resume,
                          persistence: persistence, onRecovery: recover,
                          onChangeSource: showPicker, onNext: nextAction)
    }

    private func recover(_ position: Double, _ expired: Bool) {
        guard let stream = current else { return }
        if position > 0 { resume = position }
        current = nil
        resolve(after: stream, expired: expired)
    }

    private func showPicker(_ position: Double) {
        resume = position
        current = nil
        manual = true
    }

    private func presentStream(_ stream: PlayableStream) {
        manual = false
        current = stream
    }

    private func launchSession() {
        guard !launched else { return }
        launched = true
        let showChoices = request.manual || preferManual || item.type == MediaType.cloudTorrent
        start(request.episode, manual: showChoices)
    }

    private func enforceNetworkPolicy() {
        guard UserDefaults.standard.string(forKey: "cellular") == "wifi" else { return }
        do { _ = try NetworkConditions.shared.policy(runtime: runtime) }
        catch {
            job?.cancel()
            current = nil
            manual = false
            problem = .cellular
        }
    }

    private var waiting: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            CachedArtwork(url: item.backdropURL ?? item.posterURL, maxPixelSize: 1440)
                .ignoresSafeArea().accessibilityHidden(true)
            LinearGradient(colors: [.black.opacity(0.36), .black.opacity(0.96)], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
            VStack(spacing: 18) {
                if let problem {
                    Image(systemName: "play.slash").font(.largeTitle)
                    Text(problem.localizedDescription).font(.headline)
                    if [.account, .cellular, .accountLimit, .serviceAccess].contains(problem) {
                        Button("Open Profile") { profile = true }.buttonStyle(.bordered)
                    }
                    if problem == .restricted || problem == .mixedRestrictions {
                        Button("Change Source") { self.problem = nil; manual = true }.buttonStyle(.borderedProminent)
                        Button("Close") { dismiss() }.buttonStyle(.bordered)
                    } else {
                        Button("Try Again") { start(episode, manual: false) }.buttonStyle(.borderedProminent)
                        if problem != .cellular {
                            Button("Change Source") { self.problem = nil; manual = true }.buttonStyle(.bordered)
                        }
                    }
                } else {
                    ProgressView().controlSize(.large).tint(.cyan)
                    Text(item.title).font(.title2.bold())
                    if let episode { Text(episode.code + "  ·  " + episode.title).font(.subheadline) }
                    Text(status).foregroundStyle(.white.opacity(0.85)).accessibilityIdentifier("playback-status")
                }
            }
            .multilineTextAlignment(.center).padding(32)
        }
        .overlay(alignment: .topLeading) {
            Button { job?.cancel(); dismiss() } label: {
                Image(systemName: "xmark").frame(width: 44, height: 44).background(.thinMaterial, in: Circle())
            }.accessibilityLabel("Cancel playback").padding()
        }
        .preferredColorScheme(.dark).foregroundStyle(.white)
    }

    private func playNext() {
        guard let nextEpisode else { return }
        start(nextEpisode, manual: preferManual)
    }

    private func start(_ selected: Episode?, manual: Bool) {
        job?.cancel()
        current = nil
        episode = selected
        nextEpisode = nil
        problem = nil
        status = "Finding the best stream…"
        job = Task {
            do {
                let policy = try NetworkConditions.shared.policy(runtime: selected?.runtimeMinutes ?? runtime)
                await persistence.rememberWatchContext(item: item, episodes: episodes)
                let history = await persistence.loadWatchProgress().filter { $0.mediaItemId == item.id }
                try Task.checkCancellation()
                let saved = history.first { $0.episodeId == selected?.id }
                resume = saved?.shouldResume == true ? saved?.positionSeconds ?? 0 : 0
                if let selected {
                    let watched = Set(history.filter(\.hasBeenWatched).compactMap(\.episodeId))
                    nextEpisode = episodes.sorted { ($0.seasonNumber, $0.episodeNumber) < ($1.seasonNumber, $1.episodeNumber) }
                        .first { ($0.seasonNumber, $0.episodeNumber) > (selected.seasonNumber, selected.episodeNumber)
                            && $0.seasonNumber > 0 && !watched.contains($0.id) && $0.isReleased }
                }
                session = AutomaticPlayback(manager: manager, item: item, episode: selected, policy: policy)
                self.manual = manual
                if !manual { await select(after: nil, expired: false) }
            } catch let error as PlaybackProblem { problem = error }
              catch { if !Task.isCancelled { problem = .unavailable } }
        }
    }

    private func resolve(after previous: PlayableStream, expired: Bool) {
        status = "Finding another stream…"
        job?.cancel()
        job = Task { await select(after: previous, expired: expired) }
    }

    private func select(after previous: PlayableStream?, expired: Bool) async {
        guard let session else { return }
        do {
            let result = try await session.next(after: previous, expired: expired) {
                await MainActor.run { status = "Preparing playback…" }
            }
            try Task.checkCancellation()
            current = result
        } catch {
            guard !Task.isCancelled else { return }
            problem = error as? PlaybackProblem ?? .unavailable
        }
    }
}
