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
    private var queue: [SourceStream]?
    private var canTryNext = false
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
        guard resolvingSourceId == nil else { return nil }
        let generation = UUID()
        resolutionGeneration = generation
        resolvingSourceId = source.id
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
            if let code = failure.code { return [7, 24, 35].contains(code) }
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
            // A cloud folder may contain an entire season with no requested episode.
            guard item.type != .cloudTorrent || sources.count == 1 else { showPicker(); return nil }
            var ready = Set<String>()
            if sources.count > 1 && sources.contains(where: { $0.magnetURL != nil }) {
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
            queue = Array(StreamPreference.ordered(sources, episode: episode, readyHashes: ready).prefix(8))
        }
        while active(), let next = queue?.first {
            queue?.removeFirst()
            attempt += 1
            let stream = await resolveSource(next)
            guard active() else { return nil }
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
