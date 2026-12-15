import Foundation
import XCTest
@testable import AetherMedia

/// Controlled services exercise the production manager, ranking and failover actors.
/// No external requests, player frameworks or private account are needed.
private struct PlaybackServiceFixture: MediaProviderProtocol {
    let id: String
    var displayName: String { id }
    let version = "1"
    let isEnabled = true
    let priority = 1
    let supportedTypes: [MediaType] = [.movie, .tvShow]
    let capabilities: ProviderCapabilities = [.sourceDiscovery, .directPlayback]
    let discover: @Sendable () async throws -> [SourceStream]
    let prepare: @Sendable (SourceStream) async throws -> PlayableStream

    init(id: String = "fixture", discover: @escaping @Sendable () async throws -> [SourceStream],
         prepare: @escaping @Sendable (SourceStream) async throws -> PlayableStream = { playbackURL($0.id) }) {
        self.id = id
        self.discover = discover
        self.prepare = prepare
    }

    func fetchCatalog(category: CatalogCategory) async throws -> [MediaItem] { [] }
    func search(query: String) async throws -> [MediaItem] { [] }
    func discoverSources(for item: MediaItem, episode: Episode?) async throws -> [SourceStream] {
        try await discover()
    }
    func resolve(source: SourceStream, using debridClient: RealDebridClientProtocol) async throws -> PlayableStream {
        try await prepare(source)
    }
}

private func playbackURL(_ key: String, filename: String = "Big.Buck.Bunny.2008.1080p.mp4",
                         size: Int64? = nil, expires: Date? = nil) -> PlayableStream {
    PlayableStream(streamURL: URL(string: "https://media.fixture.invalid/\(key)/\(filename)")!,
                   title: "Big Buck Bunny", filename: filename, fileSize: size, expiresAt: expires)
}

private func movieSource(_ key: String, service: String = "fixture", tier: String = "1080p",
                         cached: Bool = false, size: Int64? = nil, tag: String = "H264",
                         seeds: Int? = nil, index: Int? = nil) -> SourceStream {
    let name = "Big.Buck.Bunny.2008.\(tier).\(tag).mp4"
    let hash = String(repeating: String(key.prefix(1)), count: 40).uppercased()
    return SourceStream(id: key, title: name, providerName: service,
                        sizeBytes: size, seeds: seeds, isRealDebridCached: cached,
                        magnetURL: "magnet:?xt=urn:btih:\(hash)", infoHash: hash,
                        fileIndex: index, originalFileName: name, providerId: service)
}

final class AutomaticPlaybackTests: XCTestCase {
    private let film = MediaItem(id: "tt1254207", title: "Big Buck Bunny", releaseYear: 2008)
    private let gigabyte: Int64 = 1_073_741_824
    private func ranking(_ policy: ViewingPolicy = ViewingPolicy()) -> StreamRanking {
        StreamRanking(item: film, episode: nil, policy: policy)
    }

    private func manager(_ services: [PlaybackServiceFixture], authenticated: Bool = true) -> ProviderManager {
        ProviderManager(debridClient: MockRealDebridClient(isAuthenticated: authenticated),
                        providers: services, preferences: nil)
    }

    private func session(_ manager: ProviderManager, policy: ViewingPolicy = ViewingPolicy(),
                         limit: Int = 4, timeout: Double = 7) -> AutomaticPlayback {
        AutomaticPlayback(manager: manager, item: film, episode: nil, policy: policy, limit: limit, timeout: timeout)
    }

    private func expectProblem(_ expected: PlaybackProblem, from playback: AutomaticPlayback,
                               after failed: PlayableStream? = nil, file: StaticString = #filePath, line: UInt = #line) async {
        do {
            _ = try await playback.next(after: failed)
            XCTFail("Expected a user-facing problem", file: file, line: line)
        } catch {
            XCTAssertEqual(error as? PlaybackProblem, expected, file: file, line: line)
        }
    }

    func testConfirmedCacheAndAccountInventoryBeatSeedsWithoutInventingCacheFlags() throws {
        let ready = movieSource("a", tier: "720p", cached: true)
        let popular = movieSource("b", seeds: 1_000)
        let likely = movieSource("c", tier: "720p")
        let sorted = ranking().sorted([(popular, 0), (likely, 0), (ready, 0)],
                                      ready: [try XCTUnwrap(likely.infoHash)])
        XCTAssertEqual(sorted.map(\.id), ["a", "c", "b"])
        XCTAssertFalse(likely.isRealDebridCached)
    }

    func testAllQualityPresetsAndNearestAvailableFallback() {
        let candidates = [movieSource("a", tier: "2160p"), movieSource("b"),
                          movieSource("c", tier: "720p"), movieSource("d", tier: "480p")].map { ($0, 0.0) }
        let presets: [(StreamingQuality, String)] = [(.auto, "b"), (.maximum, "a"), (.uhd, "a"),
                                                     (.fullHD, "b"), (.hd, "c"), (.saver, "d")]
        for (preset, preferred) in presets {
            var policy = ViewingPolicy()
            policy.quality = preset
            XCTAssertEqual(ranking(policy).sorted(candidates).first?.id, preferred, preset.rawValue)
        }
        var max = ViewingPolicy()
        max.quality = .maximum
        XCTAssertEqual(ranking(max).sorted(Array(candidates.dropFirst())).first?.id, "b")
        max.lowData = true
        XCTAssertEqual(ranking(max).sorted(candidates).first?.id, "d")
    }

    func testWeakNetworkPenalizesBitrateAndFastNetworkAllowsUHD() {
        let candidates = [movieSource("a", tier: "2160p", size: 12 * gigabyte),
                          movieSource("b", size: 4 * gigabyte),
                          movieSource("c", tier: "720p", size: gigabyte)].map { ($0, 0.0) }
        var policy = ViewingPolicy()
        policy.runtimeMinutes = 90
        policy.bandwidthMbps = 4
        XCTAssertEqual(ranking(policy).sorted(candidates).first?.id, "c")
        policy.bandwidthMbps = 80
        XCTAssertEqual(ranking(policy).sorted(candidates).first?.id, "a")
        policy.maxGB = 2
        XCTAssertFalse(ranking(policy).acceptable(candidates[0].0))
        XCTAssertTrue(ranking(policy).acceptable(candidates[2].0))
    }

    func testLanguageCaptionsHardwareAndLatencyInfluenceRanking() {
        let regular = movieSource("a")
        let french = movieSource("b", tag: "HEVC.French.Subs.AAC")
        let av1 = movieSource("c", tag: "AV1")
        var policy = ViewingPolicy()
        policy.language = "fr"
        policy.subtitles = "fr"
        policy.preferSubtitles = true
        XCTAssertEqual(ranking(policy).sorted([(regular, 0), (french, 0)]).first?.id, "b")
        policy.codec = "AV1"
        XCTAssertEqual(ranking(policy).sorted([(regular, 0), (av1, 0)]).first?.id, "a")
        policy.hardwareAV1 = true
        XCTAssertEqual(ranking(policy).sorted([(regular, 0), (av1, 0)]).first?.id, "c")
        XCTAssertEqual(ranking().sorted([(regular, 4), (movieSource("d"), 0.1)]).first?.id, "d")
    }

    func testMisleadingWrongAndDamagedReleasesAreNeverEligible() {
        for name in ["Big.Buck.Bunny.1995.mp4", "Big.Buck.Bunny.Part.Two.2008.mkv", "Other.Title.2008.mp4",
                     "Big.Buck.Bunny.2008.S01E01.mp4", "Big.Buck.Bunny.2008.1080p.rar",
                     "Big.Buck.Bunny.2008.HDCAM.mp4", "Big.Buck.Bunny.2008.Sample.mkv",
                     "Big.Buck.Bunny.2008.Trailer.mp4", "Big.Buck.Bunny.2008.Incomplete.mkv",
                     "Big.Buck.Bunny.2008.Dubbed.mp4", "Big.Buck.Bunny.2008.240p.mp4"] {
            let candidate = SourceStream(title: "Big Buck Bunny (2008)", providerName: "fixture",
                                         magnetURL: movieSource("a").magnetURL, originalFileName: name)
            XCTAssertFalse(ranking().acceptable(candidate), name)
        }
    }

    func testTVRequiresExactEpisodeOrResolverVerifiablePack() {
        let show = MediaItem(id: "show", title: "Example Show", releaseYear: 2019, type: .tvShow)
        let episode = Episode(id: "show:2:3", seasonNumber: 2, episodeNumber: 3, title: "Three")
        let ranker = StreamRanking(item: show, episode: episode, policy: ViewingPolicy())
        func accepts(_ suffix: String, index: Int? = nil, target: Int = 3) -> Bool {
            ranker.acceptable(SourceStream(title: "Example.Show.2019." + suffix, providerName: "fixture",
                                           magnetURL: movieSource("a").magnetURL, fileIndex: index,
                                           targetSeason: 2, targetEpisode: target))
        }
        XCTAssertTrue(accepts("S02E03.1080p.mkv", index: 2))
        XCTAssertTrue(accepts("S02.Complete"))
        XCTAssertFalse(accepts("S02.Complete", index: 0))
        XCTAssertFalse(accepts("S01E03.mkv"))
        XCTAssertFalse(accepts("S02E030.mkv"))
        XCTAssertFalse(accepts("S02E03-E04.mkv"))
        XCTAssertFalse(accepts("S02E03.mkv", target: 4))
    }

    func testMovieDimensionsAreDistinctFromEpisodeNumbers() {
        XCTAssertTrue(ranking().acceptable(movieSource("a", tier: "1920x1080")))
        XCTAssertFalse(ranking().acceptable(movieSource("b", tier: "2x10")))
    }

    func testParallelLookupCancelsSlowServiceOnceFastMatchIsReady() async throws {
        let (started, signal) = AsyncStream<Void>.makeStream()
        let cancelled = expectation(description: "Slow service search cancelled")
        let slow = PlaybackServiceFixture(id: "slow", discover: {
            signal.yield(())
            signal.finish()
            do { try await Task.sleep(for: .seconds(15)) }
            catch { cancelled.fulfill(); throw error }
            return []
        })
        let fast = PlaybackServiceFixture(discover: {
            for await _ in started { break }
            return [movieSource("a")]
        })
        let playback = session(manager([fast, slow]))
        let stream = try await playback.next()
        XCTAssertEqual(stream.originalSource?.id, "a")
        await fulfillment(of: [cancelled], timeout: 2)
    }

    func testTimedOutResolutionIsCancelledBeforeNextCandidate() async throws {
        let counts = RequestCounts()
        let provider = PlaybackServiceFixture(discover: { [movieSource("a", cached: true), movieSource("b")] },
                                              prepare: { source in
            XCTAssertTrue(AutomaticLookup.isAutomatic)
            if source.id == "a" {
                defer { if Task.isCancelled { counts.increment("cancelled") } }
                try await Task.sleep(for: .seconds(15))
            }
            return playbackURL(source.id)
        })
        let playable = try await session(manager([provider]), timeout: 0.25).next()
        XCTAssertEqual(playable.originalSource?.id, "b")
        XCTAssertEqual(counts.get("cancelled"), 1)
    }

    func testResolutionAndPlayerFailureDoNotRetryDuplicateHashesEvenWithDifferentFileHints() async throws {
        let counts = RequestCounts()
        let provider = PlaybackServiceFixture(discover: {
            [movieSource("a", cached: true), movieSource("a-duplicate", index: 3),
             movieSource("b"), movieSource("c", tier: "720p")]
        }, prepare: { source in
            counts.increment(source.attemptKey)
            if source.id == "a" { throw PlaybackProblem.unavailable }
            return playbackURL(source.id)
        })
        let playback = session(manager([provider]))
        let first = try await playback.next()
        XCTAssertEqual(first.originalSource?.id, "b")
        let replacement = try await playback.next(after: first)
        XCTAssertEqual(replacement.originalSource?.id, "c")
        await expectProblem(.unavailable, from: playback, after: replacement)
        for key in ["a", "b", "c"] { XCTAssertEqual(counts.get(movieSource(key).attemptKey), 1) }
    }

    func testExpiredLinkIsRenewedOnlyOnceThenFallsBack() async throws {
        let counts = RequestCounts()
        let provider = PlaybackServiceFixture(discover: { [movieSource("a", cached: true), movieSource("b")] },
                                              prepare: { source in
            playbackURL("\(source.id)-\(counts.increment(source.id))")
        })
        let playback = session(manager([provider]))
        let first = try await playback.next()
        let refreshed = try await playback.next(after: first, expired: true)
        XCTAssertEqual(refreshed.originalSource?.id, "a")
        XCTAssertNotEqual(first.streamURL, refreshed.streamURL)
        let fallback = try await playback.next(after: refreshed, expired: true)
        XCTAssertEqual(fallback.originalSource?.id, "b")
        XCTAssertEqual(counts.get("a"), 2)
        XCTAssertEqual(counts.get("b"), 1)
    }

    func testExpiredRenewalReturningIdenticalURLIsNeverReplayed() async throws {
        let provider = PlaybackServiceFixture(discover: { [movieSource("a", cached: true), movieSource("b")] })
        let playback = session(manager([provider]))
        let first = try await playback.next()
        let fallback = try await playback.next(after: first, expired: true)
        XCTAssertEqual(fallback.originalSource?.id, "b")
        XCTAssertNotEqual(first.streamURL, fallback.streamURL)
    }

    func testExpiredOversizeAndArchivedResolvedLinksAreSkipped() async throws {
        let provider = PlaybackServiceFixture(discover: {
            ["a", "b", "c", "d"].map { movieSource($0) }
        }, prepare: { source in
            switch source.id {
            case "a": return playbackURL("expired", expires: .distantPast)
            case "b": return playbackURL("large", size: 3_000_000_000)
            case "c": return playbackURL("archive", filename: "Big.Buck.Bunny.2008.rar")
            default: return playbackURL("working")
            }
        })
        var policy = ViewingPolicy()
        policy.maxGB = 1
        let stream = try await session(manager([provider]), policy: policy).next()
        XCTAssertEqual(stream.originalSource?.id, "d")
    }

    func testUnrelatedResolvedFileIsRejectedDespiteConvincingRelease() async throws {
        let provider = PlaybackServiceFixture(discover: { [movieSource("a", cached: true), movieSource("b")] },
                                              prepare: { source in
            source.id == "a" ? playbackURL("wrong", filename: "Different.Movie.2008.mp4") : playbackURL("good")
        })
        let stream = try await session(manager([provider])).next()
        XCTAssertEqual(stream.originalSource?.id, "b")
    }

    func testRepeatedDiscoveryFailureCoolsOnlyThatService() async throws {
        let counts = RequestCounts()
        let broken = PlaybackServiceFixture(id: "offline", discover: {
            counts.increment("broken")
            throw URLError(.cannotConnectToHost)
        })
        let healthy = PlaybackServiceFixture(discover: {
            counts.increment("healthy")
            return [movieSource("a")]
        })
        let registry = manager([broken, healthy])
        for _ in 0..<3 { _ = try await session(registry).next() }
        XCTAssertEqual(counts.get("broken"), 2)
        XCTAssertEqual(counts.get("healthy"), 3)
    }

    func testCancelledDiscoveryStopsProviderAndDoesNotResolve() async {
        let started = expectation(description: "Discovery started")
        let stopped = expectation(description: "Discovery stopped")
        let provider = PlaybackServiceFixture(discover: {
            started.fulfill()
            do { try await Task.sleep(for: .seconds(15)) }
            catch { stopped.fulfill(); throw error }
            return [movieSource("a")]
        }, prepare: { _ in
            XCTFail("Cancelled discovery must never start the resolver")
            return playbackURL("unexpected")
        })
        let playback = session(manager([provider]))
        let task = Task { try await playback.next() }
        await fulfillment(of: [started], timeout: 2)
        task.cancel()
        do { _ = try await task.value; XCTFail("Expected cancellation") }
        catch { XCTAssertTrue(error is CancellationError) }
        await fulfillment(of: [stopped], timeout: 2)
    }

    func testEmptySearchMissingAccountAndRateLimitAreDistinct() async {
        await expectProblem(.noMatch, from: session(manager([PlaybackServiceFixture(discover: { [] })])))
        let magnets = PlaybackServiceFixture(discover: { [movieSource("a")] })
        await expectProblem(.account, from: session(manager([magnets], authenticated: false)))
        let busy = PlaybackServiceFixture(discover: { [movieSource("b")] },
                                          prepare: { _ in throw RealDebridError.rateLimited(retryAfter: 60) })
        await expectProblem(.busy, from: session(manager([busy])))
    }

    func testExhaustionRespectsAttemptBudget() async {
        let counts = RequestCounts()
        let failed = PlaybackServiceFixture(discover: { [movieSource("a"), movieSource("b"), movieSource("c")] },
                                            prepare: { _ in
            counts.increment("attempts")
            throw URLError(.cannotLoadFromNetwork)
        })
        await expectProblem(.unavailable, from: session(manager([failed]), limit: 2))
        XCTAssertEqual(counts.get("attempts"), 2)
    }

    func testRefusalDoesNotOutliveTheCurrentAttemptOrPoisonManualSelection() async throws {
        let counts = RequestCounts()
        let service = PlaybackServiceFixture(discover: { [movieSource("a"), movieSource("a-copy", index: 3)] },
            prepare: { source in
                if counts.increment("resolve") == 1 {
                    throw RealDebridError.requestFailed(.init(operation: .addSource, statusCode: 451, code: 35))
                }
                return playbackURL(source.id)
            })
        let registry = manager([service])
        await expectProblem(.restricted(refused: 1, checked: 1), from: session(registry))
        XCTAssertEqual(counts.get("resolve"), 1, "One attempt per hash within an automatic session")
        let manual = try await registry.resolve(source: movieSource("a"))
        XCTAssertEqual(manual.filename, "Big.Buck.Bunny.2008.1080p.mp4")
        _ = try await session(registry).next()
        XCTAssertEqual(counts.get("resolve"), 3, "New actions must check again")
    }

    func testManualPickerRetainsProviderSpecificChoicesForTheSameHash() async throws {
        let first = PlaybackServiceFixture(id: "first", discover: { [movieSource("a", service: "first")] })
        let second = PlaybackServiceFixture(id: "second", discover: { [movieSource("a-copy", service: "second")] })
        let results = try await manager([first, second]).discoverSources(for: film, episode: nil)
        XCTAssertEqual(Set(results.compactMap { $0.providerId }), ["first", "second"])
    }

    func testStatusAloneDoesNotClaimCopyright() async {
        let failure = RealDebridRequestFailure(operation: .addSource, statusCode: 451, code: nil)
        XCTAssertFalse(failure.isContentRestriction)
        XCTAssertFalse(failure.localizedDescription.contains("Infringing"))
        let service = PlaybackServiceFixture(discover: { [movieSource("a")] },
            prepare: { _ in throw RealDebridError.requestFailed(failure) })
        await expectProblem(.unavailable, from: session(manager([service])))
    }

    func testRestrictionDoesNotHideAnIndependentPlayableSource() async throws {
        let service = PlaybackServiceFixture(discover: { [movieSource("a", cached: true), movieSource("b")] },
            prepare: { source in
                if source.id == "a" {
                    throw RealDebridError.requestFailed(.init(operation: .addSource, statusCode: 451, code: 35))
                }
                return playbackURL(source.id)
            })
        let registry = manager([service])
        let stream = try await session(registry).next()
        XCTAssertEqual(stream.originalSource?.id, "b")
    }

    func testFileRefusalIsScopedAndMixedErrorsDoNotBlameEveryFile() async {
        let service = PlaybackServiceFixture(discover: { [movieSource("a", index: 0), movieSource("b")] },
            prepare: { source in
                if source.id == "a" {
                    throw RealDebridError.requestFailed(.init(operation: .playbackLink, statusCode: 451, code: 35))
                }
                throw URLError(.cannotConnectToHost)
            })
        let registry = manager([service])
        await expectProblem(.restricted(refused: 1, checked: 2), from: session(registry))
    }

    func testCloudAccessOrUsageFailuresNeverBlacklistAFile() async {
        for (code, problem) in [(35, PlaybackProblem.serviceAccess), (36, .accountLimit), (34, .busy)] {
            let counts = RequestCounts()
            let service = PlaybackServiceFixture(discover: { [movieSource("a"), movieSource("b")] },
                prepare: { _ in
                    counts.increment("lookup")
                    throw RealDebridError.requestFailed(.init(operation: .cloudLookup, statusCode: 451, code: code))
                })
            let registry = manager([service])
            await expectProblem(problem, from: session(registry))
            XCTAssertEqual(counts.get("lookup"), 1)
        }
    }

    func testSlowerInventoryCanPromoteDownloadedMatchBeforeSpeculativeUHD() async throws {
        let vault = KeychainService(isTesting: true)
        vault.save(key: .rdAccessToken, value: "fixture-token")
        let client = RealDebridClient(session: URLProtocolStub.session(), keychain: vault)
        let ready = movieSource("b", tier: "720p")
        URLProtocolStub.configure { request in
            XCTAssertEqual(request.url?.path, "/rest/1.0/torrents")
            let record: [String: Any] = ["id": "READY", "filename": ready.title, "hash": ready.attemptKey,
                "bytes": 3000, "status": "downloaded", "links": ["https://fixture.invalid/cloud"]]
            return .init([record], delay: 0.65)
        }
        let service = PlaybackServiceFixture(discover: { [movieSource("a", tier: "2160p"), ready] })
        let registry = ProviderManager(debridClient: client, providers: [service], preferences: nil)
        var policy = ViewingPolicy()
        policy.quality = .maximum
        let stream = try await session(registry, policy: policy).next()
        XCTAssertEqual(stream.originalSource?.id, "b")
        XCTAssertEqual(stream.originalSource?.isRealDebridCached, false)
    }

    func testTimeoutExhaustionExplainsPreparationDelay() async {
        let service = PlaybackServiceFixture(discover: { [movieSource("a")] }, prepare: { _ in
            try await Task.sleep(for: .seconds(5))
            return playbackURL("a")
        })
        await expectProblem(.timedOut, from: session(manager([service]), limit: 1, timeout: 0.1))
    }
}
