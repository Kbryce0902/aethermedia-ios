import Foundation
import Combine

public struct SourceResolutionFailure: Sendable {
    public let sourceId: String
    public let message: String
    public let diagnosticDetails: String?
}

/// Discovery and playback failures are independent: a rejected source must not
/// replace the list of successfully discovered alternatives.
@MainActor
public final class SourceSelectionModel: ObservableObject {
    @Published public private(set) var sources: [SourceStream] = []
    @Published public private(set) var isLoading = true
    @Published public private(set) var providerWarnings: [String] = []
    @Published public private(set) var backendReports: [SourceBackendReport] = []
    @Published public private(set) var discoveryError: String?
    @Published public private(set) var resolutionFailure: SourceResolutionFailure?
    @Published public private(set) var resolvingSourceId: String?

    @Published private(set) var automatic: Bool
    @Published private(set) var attempt = 0
    @Published private var refused = Set<String>()
    private var tried = Set<String>()
    private var queue: [SourceStream]?
    private var localAccess: LocalVideoAccess?

    private func key(_ source: SourceStream) -> String {
        SourceStream.extractHash(from: source.infoHash) ?? source.directURL?.absoluteString ?? source.id
    }
    func isRefused(_ source: SourceStream) -> Bool { refused.contains(key(source)) }
    var canContinue: Bool {
        guard canTryNext && !automatic && item.type != .cloudTorrent else { return false }
        return !StreamPreference.ordered(sources.filter { !tried.contains(key($0)) }, episode: episode).isEmpty
    }

    func continuePlayback() async -> PlayableStream? {
        guard canContinue, resolvingSourceId == nil, !Task.isCancelled else { return nil }
        automatic = true
        queue = nil
        return await playBest()
    }

    func openLocal(_ url: URL) throws -> PlayableStream {
        guard url.isFileURL, FormatSupportEvaluator.videoExtensions.contains(url.pathExtension.lowercased()) else {
            throw LocalVideoError.unsupported
        }
        let access = LocalVideoAccess(url)
        guard FileManager.default.isReadableFile(atPath: url.path) else { throw LocalVideoError.unreadable }
        queue = nil
        automatic = false
        localAccess = access
        return PlayableStream(streamURL: url, title: item.title, filename: url.lastPathComponent)
    }

    private var canTryNext = false
    private var preparationCount = 0
    private var automaticGeneration = UUID()
    var hasAlternative: Bool { automatic && queue?.isEmpty == false }

    private let item: MediaItem
    private let episode: Episode?
    private let manager: ProviderManager
    private var discoveryGeneration = UUID()
    private var resolutionGeneration = UUID()

    public init(item: MediaItem, episode: Episode?, manager: ProviderManager, automatic: Bool = false) {
        self.automatic = automatic
        self.item = item
        self.episode = episode
        self.manager = manager
    }

    public func discoverSources() async {
        let generation = UUID()
        discoveryGeneration = generation
        isLoading = true
        discoveryError = nil
        defer { if discoveryGeneration == generation { isLoading = false } }
        do {
            let discovered = try await manager.discoverSourceResult(for: item, episode: episode)
            try Task.checkCancellation()
            guard generation == discoveryGeneration else { return }
            sources = discovered.sources
            providerWarnings = discovered.warnings
            backendReports = discovered.reports
        } catch {
            guard !Task.isCancelled, generation == discoveryGeneration else { return }
            // A failed refresh preserves the previous list.
            discoveryError = error.localizedDescription
        }
    }

    public func resolveSource(_ source: SourceStream) async -> PlayableStream? {
        guard resolvingSourceId == nil, !isRefused(source), !Task.isCancelled else { return nil }
        let generation = UUID()
        resolutionGeneration = generation
        resolvingSourceId = source.id
        tried.insert(key(source))
        resolutionFailure = nil
        canTryNext = false
        defer { if generation == resolutionGeneration { resolvingSourceId = nil } }
        do {
            let playable = try await manager.resolve(source: source)
            try Task.checkCancellation()
            guard generation == resolutionGeneration else { return nil }
            return playable
        } catch {
            guard !Task.isCancelled, generation == resolutionGeneration else { return nil }
            canTryNext = Self.sourceSpecific(error)
            if let rd = error as? RealDebridError, case .requestFailed(let failure) = rd,
               failure.code == 35, canTryNext {
                refused.insert(key(source))
                resolutionFailure = SourceResolutionFailure(sourceId: source.id,
                    message: "Real-Debrid declined this file. Aether skipped its duplicate listings.",
                    diagnosticDetails: failure.diagnosticDetails)
                return nil
            }
            let diagnostic = (error as? RealDebridError)?.diagnosticDetails
            resolutionFailure = SourceResolutionFailure(sourceId: source.id, message: error.localizedDescription,
                                                        diagnosticDetails: diagnostic)
            return nil
        }
    }

    private static func sourceSpecific(_ error: Error) -> Bool {
        guard let rd = error as? RealDebridError else { return false }
        switch rd {
        case .torrentNotFound, .magnetAdditionFailed, .debridLinkResolutionFailed:
            return true
        case .requestFailed(let failure):
            guard [.addSource, .torrentInfo, .selectFile, .playbackLink].contains(failure.operation),
                  ![401, 429].contains(failure.statusCode) else { return false }
            if let code = failure.code { return [7, 24, 26, 28, 29, 30, 35].contains(code) }
            return [404, 410].contains(failure.statusCode)
        default: return false
        }
    }

    // One queue per Play action, retained across player startup failures.
    func playBest() async -> PlayableStream? {
        guard automatic, resolvingSourceId == nil, !Task.isCancelled else { return nil }
        let generation = UUID()
        automaticGeneration = generation
        func active() -> Bool { automatic && generation == automaticGeneration && !Task.isCancelled }
        if queue == nil {
            preparationCount = 0
            // A cloud folder may contain an entire season with no requested episode.
            guard item.type != .cloudTorrent || sources.count == 1 else { showPicker(); return nil }
            var ready = Set<String>()
            if sources.count > 1 && !sources.contains(where: { $0.isRealDebridCached }) && sources.contains(where: { $0.magnetURL != nil }) {
                do { ready = try await manager.recentReadyHashes() }
                catch RealDebridError.responseDecodingFailed { /* optional metadata */ }
                catch {
                    guard active() else { return nil }
                    discoveryError = error.localizedDescription
                    showPicker()
                    return nil
                }
            }
            guard active() else { return nil }
            let remaining = sources.filter { !tried.contains(key($0)) }
            let target = episode
            let hints = ready
            let ranked = await Task.detached(priority: .userInitiated) {
                StreamPreference.ordered(remaining, episode: target, readyHashes: hints)
            }.value
            guard active() else { return nil }
            // Refused requests never reached a player. Permit more distinct choices
            // while bounding total service traffic and actual preparations separately.
            queue = Array(ranked.prefix(16))
        }
        while active(), let next = queue?.first {
            queue?.removeFirst()
            attempt += 1
            let stream = await resolveSource(next)
            guard active() else { return nil }
            if !isRefused(next) {
                preparationCount += 1
                if preparationCount >= 8 { queue = [] }
            }
            if let stream { return stream }
            guard canTryNext else { break }
        }
        if active() { showPicker() }
        return nil
    }

    func showPicker() {
        automatic = false
        cancelResolution()
    }

    public func dismissResolutionFailure() { resolutionFailure = nil }

    public func cancelResolution() {
        automaticGeneration = UUID()
        resolutionGeneration = UUID()
        resolvingSourceId = nil
    }
}

enum LocalVideoError: LocalizedError {
    case unsupported, unreadable
    var errorDescription: String? {
        switch self {
        case .unsupported: return "Choose a video file such as MP4, MOV or MKV."
        case .unreadable: return "Download the video in Files, then open it again."
        }
    }
}

// The playback request retains this access until the player closes.
private final class LocalVideoAccess {
    let url: URL
    let scoped: Bool
    init(_ url: URL) {
        self.url = url
        scoped = url.startAccessingSecurityScopedResource()
    }
    deinit { if scoped { url.stopAccessingSecurityScopedResource() } }
}
