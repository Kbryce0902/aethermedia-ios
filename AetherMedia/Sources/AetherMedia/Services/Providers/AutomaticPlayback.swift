import Foundation

enum PlaybackProblem: LocalizedError, Sendable, Equatable {
    case unavailable, noMatch, account, busy, offline, cellular
    var errorDescription: String? {
        switch self {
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
    case batch([SourceStream]), inventory(CloudInventory), windowClosed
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
        scan: for await event in events {
            try Task.checkCancellation()
            switch event {
            case .inventory(let snapshot): inventory = snapshot
            case .windowClosed: break scan
            case .batch(let results):
                let elapsed = Date().timeIntervalSince(started)
                received += results.count
                for source in results.prefix(1500) where !tried.contains(source.attemptKey) {
                    try Task.checkCancellation()
                    if ranking.acceptable(source) {
                        eligible.append((source, elapsed))
                        if window == nil {
                            window = Task {
                                try await Task.sleep(for: .milliseconds(400))
                                sink.yield(.windowClosed)
                            }
                        }
                    }
                }
            }
        }
        try Task.checkCancellation()
        queue = ranking.sorted(eligible, ready: inventory?.ready ?? [])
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
                throw PlaybackProblem.unavailable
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
                    guard searches < 2, searches == 0 || !tried.isEmpty else { break }
                    try await gather()
                }
                guard !queue.isEmpty else { break }
                source = queue.removeFirst()
                guard tried.insert(source.attemptKey).inserted else { continue }
                if source.magnetURL != nil && !manager.accountConnected {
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
              catch {
                try Task.checkCancellation()
                await PlaybackLog.shared.record("Skipped unavailable source · \(source.providerName)")
            }
        }
        try Task.checkCancellation()
        if accountNeeded { throw PlaybackProblem.account }
        throw tried.isEmpty ? PlaybackProblem.noMatch : PlaybackProblem.unavailable
    }
}
