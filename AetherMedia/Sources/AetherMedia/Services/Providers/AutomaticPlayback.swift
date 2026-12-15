import Foundation

enum PlaybackProblem: LocalizedError, Sendable, Equatable {
    case unavailable, noMatch, account, busy, offline, cellular
    case restricted, mixedRestrictions, serviceAccess, accountLimit, timedOut
    var errorDescription: String? {
        switch self {
        case .restricted: return "Real-Debrid blocked the files Aether checked for legal reasons. No video started."
        case .mixedRestrictions: return "Real-Debrid blocked some files for legal reasons. The other attempts also failed."
        case .serviceAccess: return "Real-Debrid denied access to your account or cloud. Check your account and network in Profile."
        case .accountLimit: return "Real-Debrid reports a usage or download limit. Check your account before trying again."
        case .timedOut: return "The sources took too long to prepare. Check your cloud for downloads still in progress."
        case .noMatch: return "We couldn’t find a matching video. Try another title or check again later."
        case .unavailable: return "This video couldn’t start. Try again or choose another source."
        case .account: return "Your streaming account needs attention. Check your connection in Profile."
        case .busy: return "The streaming service is busy. Please try again in a few minutes."
        case .offline: return "You’re offline. Reconnect to the internet and try again."
        case .cellular: return "Streaming is set to Wi-Fi only. Connect to Wi-Fi or change Cellular Data in Profile."
        }
    }
}

struct PlaybackDiagnostics: Identifiable, Sendable {
    let id = UUID()
    let time = Date()
    let message: String
}

actor PlaybackLog {
    static let shared = PlaybackLog()
    private(set) var entries: [PlaybackDiagnostics] = []
    func record(_ message: String) {
        entries.insert(PlaybackDiagnostics(message: message), at: 0)
        if entries.count > 60 { entries.removeLast() }
    }
    func clear() { entries.removeAll() }
}

struct CloudInventory: Sendable {
    let generation: Int
    let page: RealDebridCloudPage
    let date: Date
    var ready: Set<String> { Set(page.items.filter(\.isReadyToStream).map { $0.hash.uppercased() }) }
}

enum AutomaticLookup {
    @TaskLocal static var inventory: CloudInventory?
    @TaskLocal static var isAutomatic = false
}

enum DiscoveryEvent: Sendable {
    case batch([SourceStream]), inventory(CloudInventory), windowClosed, cloudDeadline
}

/// One instance per requested title/episode. The candidate queue, failed hashes
/// and signed links never leave this playback session.
actor AutomaticPlayback {
    private let manager: ProviderManager
    private let ranker: StreamRanking
    private var tried = Set<String>()
    private var renewed = Set<String>()
    private var failedLinks = Set<URL>()
    private var queue: [SourceStream] = []
    private var inventory: CloudInventory?
    private var searches = 0
    private var attempts = 0
    private var sawRestriction = false
    private var otherFailure = false
    private var timedOut = false
    private var resolving = false
    private let limit: Int
    private let timeout: Double

    init(manager: ProviderManager, item: MediaItem, episode: Episode?, policy: ViewingPolicy,
         limit: Int = 4, timeout: Double = 7) {
        self.manager = manager
        ranker = StreamRanking(item: item, episode: episode, policy: policy)
        self.limit = limit
        self.timeout = timeout
    }

    private func gather() async throws {
        searches += 1
        let started = Date()
        let (events, sink) = AsyncStream<DiscoveryEvent>.makeStream()
        let manager = manager, ranking = ranker
        let producer = Task {
            await manager.streamResults(for: ranking.item, episode: ranking.episode, sink: sink)
            sink.finish()
        }
        let deadline = Task {
            try await Task.sleep(for: .seconds(8))
            sink.finish()
        }
        var window: Task<Void, Error>?
        defer { producer.cancel(); deadline.cancel(); window?.cancel(); sink.finish() }
        var eligible: [(SourceStream, Double)] = []
        var received = 0
        // A very fast public result used to cancel a slower account lookup.
        // Give the cloud a bounded head start before ranking unknown magnets.
        var waitingForCloud = manager.canReadInventory && inventory == nil
        var cloudDeadlineReached = false
        var hasPreferredMatch = false
        var downloaded = inventory?.ready ?? []
        var windowElapsed = false
        let cloudGrace = Task {
            try await Task.sleep(for: .milliseconds(1200))
            sink.yield(.cloudDeadline)
        }
        defer { cloudGrace.cancel() }
        scan: for await event in events {
            try Task.checkCancellation()
            switch event {
            case .inventory(let snapshot):
                inventory = snapshot
                waitingForCloud = false
                downloaded = snapshot.ready
                hasPreferredMatch = hasPreferredMatch || eligible.contains { downloaded.contains($0.0.attemptKey) }
                if windowElapsed && (hasPreferredMatch || downloaded.isEmpty || cloudDeadlineReached) { break scan }
            case .cloudDeadline:
                cloudDeadlineReached = true
                waitingForCloud = false
                if windowElapsed { break scan }
            case .windowClosed:
                windowElapsed = true
                if cloudDeadlineReached || hasPreferredMatch || (!waitingForCloud && downloaded.isEmpty) { break scan }
            case .batch(let results):
                let elapsed = Date().timeIntervalSince(started)
                received += results.count
                for source in results.prefix(1500) where !tried.contains(source.attemptKey) {
                    try Task.checkCancellation()
                    if ranking.acceptable(source) {
                        if manager.restriction(for: source) != nil {
                            sawRestriction = true
                            tried.insert(source.attemptKey)
                            continue
                        }
                        if source.directURL != nil || source.isRealDebridCached || downloaded.contains(source.attemptKey) {
                            hasPreferredMatch = true
                        }
                        eligible.append((source, elapsed))
                        if window == nil {
                            window = Task {
                                try await Task.sleep(for: .milliseconds(400))
                                sink.yield(.windowClosed)
                            }
                        }
                    }
                }
                if windowElapsed && hasPreferredMatch { break scan }
            }
        }
        try Task.checkCancellation()
        let ready = downloaded
        queue = ranking.sorted(eligible, ready: ready)
        // A downloaded account match still needs exact file verification.
        // Prefer it to speculative additions, including when UHD was requested.
        if !ready.isEmpty { queue = queue.prioritizingCloud(ready) }
        await PlaybackLog.shared.record("Found \(received) results · \(queue.count) distinct matches")
    }

    private func resolve(_ source: SourceStream) async throws -> PlayableStream {
        let manager = manager, timeout = timeout, snapshot = inventory
        return try await withThrowingTaskGroup(of: PlayableStream.self) { group in
            defer { group.cancelAll() }
            group.addTask {
                try await AutomaticLookup.$isAutomatic.withValue(true) {
                    try await AutomaticLookup.$inventory.withValue(snapshot) {
                        try await manager.resolve(source: source)
                    }
                }
            }
            group.addTask {
                try await Task.sleep(for: .seconds(timeout))
                throw PlaybackProblem.timedOut
            }
            guard let result = try await group.next(), !result.isExpired, !failedLinks.contains(result.streamURL),
                  ranker.policy.permits(size: result.fileSize),
                  ranker.validatesFile(result.filename, source: source),
                  FormatSupportEvaluator.shared.evaluate(stream: result).recommendedPlayer != .unsupported else {
                throw PlaybackProblem.unavailable
            }
            return result.withOriginalSource(source)
        }
    }

    func next(after failure: PlayableStream? = nil, expired: Bool = false,
              preparing: @Sendable () async -> Void = {}) async throws -> PlayableStream {
        guard !resolving else { throw CancellationError() }
        resolving = true
        defer { resolving = false }
        var refresh: SourceStream?
        if let failure {
            otherFailure = true
            failedLinks.insert(failure.streamURL)
            if let source = failure.originalSource {
                tried.insert(source.attemptKey)
                if expired && (source.magnetURL != nil || source.cloudTorrentId != nil) && renewed.insert(source.attemptKey).inserted {
                    refresh = source
                    inventory = nil
                }
            }
        }
        let cloudFile = failure?.originalSource?.cloudTorrentId != nil
        var accountNeeded = false
        while attempts < limit || refresh != nil {
            try Task.checkCancellation()
            let source: SourceStream
            if let retry = refresh {
                source = retry
                refresh = nil
            } else {
                // A cloud folder may contain unrelated videos. Never guess another file.
                if cloudFile { break }
                if queue.isEmpty {
                    guard searches < 2, searches == 0 || attempts > 0 else { break }
                    try await gather()
                }
                guard !queue.isEmpty else { break }
                source = queue.removeFirst()
                guard tried.insert(source.attemptKey).inserted else { continue }
                if source.magnetURL != nil && source.directURL == nil && !manager.accountConnected {
                    accountNeeded = true
                    continue
                }
                attempts += 1
            }
            try Task.checkCancellation()
            await preparing()
            do {
                let stream = try await resolve(source)
                try Task.checkCancellation()
                await PlaybackLog.shared.record("Ready · \(source.providerName) · \(source.resolution.rawValue)")
                return stream
            } catch is CancellationError { throw CancellationError() }
              catch RealDebridError.notAuthorized { throw PlaybackProblem.account }
              catch RealDebridError.accountNotPremium { throw PlaybackProblem.account }
              catch RealDebridError.rateLimited { throw PlaybackProblem.busy }
              catch RealDebridError.requestFailed(let failure) {
                try Task.checkCancellation()
                await PlaybackLog.shared.record(failure.diagnosticDetails)
                if failure.isContentRestriction {
                    sawRestriction = true
                    continue
                }
                if [21, 23, 36].contains(failure.code ?? -1) { throw PlaybackProblem.accountLimit }
                if [5, 34].contains(failure.code ?? -1) { throw PlaybackProblem.busy }
                if [8, 9, 12, 14, 15, 22].contains(failure.code ?? -1) ||
                    (failure.operation == .cloudLookup && [403, 451].contains(failure.statusCode)) {
                    throw PlaybackProblem.serviceAccess
                }
                otherFailure = true
            } catch PlaybackProblem.timedOut {
                timedOut = true
                otherFailure = true
                await PlaybackLog.shared.record("Source preparation timed out")
            } catch {
                try Task.checkCancellation()
                otherFailure = true
                let diagnostic = (error as? RealDebridError)?.diagnosticDetails
                await PlaybackLog.shared.record(diagnostic ?? "Source preparation or file validation failed")
            }
        }
        try Task.checkCancellation()
        if accountNeeded { throw PlaybackProblem.account }
        if sawRestriction { throw otherFailure ? PlaybackProblem.mixedRestrictions : PlaybackProblem.restricted }
        if timedOut { throw PlaybackProblem.timedOut }
        throw tried.isEmpty ? PlaybackProblem.noMatch : PlaybackProblem.unavailable
    }
}
