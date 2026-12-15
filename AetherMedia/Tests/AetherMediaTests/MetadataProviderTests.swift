import XCTest
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import AetherMedia

final class MetadataProviderTests: XCTestCase {
    func testCatalogAndArbitraryEmptySearchUseRealResponses() async throws {
        URLProtocolStub.configure { request in
            XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
            if request.url!.path.contains("search=") { return .init(["metas": []]) }
            return .init(["metas": [["id": "tt1234567", "name": "Actual Fixture", "type": "movie", "releaseInfo": "2020", "imdbRating": "7.2"]]])
        }
        let metadata = StremioMetadataClient(session: URLProtocolStub.session())
        let provider = BuiltInTorrentioProvider(session: URLProtocolStub.session(), metadata: metadata)
        let catalog = try await provider.fetchCatalog(category: .popularMovies)
        XCTAssertEqual(catalog.first?.title, "Actual Fixture")
        XCTAssertEqual(catalog.first?.rating, 7.2)
        let search = try await provider.search(query: "No Match / & + ?")
        XCTAssertTrue(search.isEmpty, "Empty results must not be replaced with an invented movie")
    }
    func testSeriesMetadataSuppliesRealEpisodeIdsAndSeasons() async throws {
        URLProtocolStub.configure { _ in .init(["meta": ["id": "tt1234567", "name": "Fixture Show", "videos": [
            ["id": "tt1234567:2:3", "title": "Actual episode", "season": 2, "episode": 3]
        ]]]) }
        let details = try await StremioMetadataClient(session: URLProtocolStub.session()).details(for: MediaItem(id: "tt1234567", title: "Fixture Show", type: .tvShow))
        XCTAssertEqual(details.seasons.first?.seasonNumber, 2)
        XCTAssertEqual(details.seasons.first?.episodes.first?.id, "tt1234567:2:3")
        XCTAssertEqual(details.seasons.first?.episodes.first?.title, "Actual episode")
    }
    func testDiscoveryUsesEpisodeIdAndDoesNotInventCacheOrSeeds() async throws {
        let hash = String(repeating: "A", count: 40)
        URLProtocolStub.configure { request in
            XCTAssertTrue(request.url!.path.contains("tt1234567:2:3"))
            XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
            return .init(["streams": [["infoHash": hash, "fileIdx": 0, "title": "Actual.Release.1080p", "behaviorHints": ["filename": "release.mp4", "videoSize": 1200]]]])
        }
        let provider = BuiltInTorrentioProvider(session: URLProtocolStub.session())
        let sources = try await provider.discoverSources(for: MediaItem(id: "tt1234567", title: "Fixture", type: .tvShow),
                                episode: Episode(id: "tt1234567:2:3", seasonNumber: 2, episodeNumber: 3, title: "Episode"))
        XCTAssertEqual(sources.count, 1)
        XCTAssertEqual(sources.first?.providerId, provider.id)
        XCTAssertEqual(sources.first?.fileIndex, 0)
        XCTAssertEqual(sources.first?.isRealDebridCached, false)
        XCTAssertNil(sources.first?.seeds)
    }
    func testMetadataHTTPFailureIsNotReportedAsAnEmptyCatalog() async {
        URLProtocolStub.configure { _ in .init([:], status: 503) }
        do { _ = try await StremioMetadataClient(session: URLProtocolStub.session()).catalog(category: .popularMovies); XCTFail("Expected visible error") } catch {}
    }
}

extension MetadataProviderTests {
    func testMalformedPreviewDoesNotDiscardValidCatalogAndCacheCanBeCleared() async throws {
        let calls = RequestCounts()
        URLProtocolStub.configure { request in
            calls.increment("catalog")
            XCTAssertEqual(request.url?.path, "/catalog/movie/top/genre=Sci-Fi.json")
            let film: [String: Any] = ["id": "tt44001", "name": "An Orbit", "genres": ["Sci-Fi"],
                                       "imdbRating": 7.8, "released": "2020-05-01"]
            return .init(["metas": [film, ["id": "no-name"], film]])
        }
        let client = StremioMetadataClient(session: URLProtocolStub.session())
        let movies = try await client.browse(.movie, genre: "Sci-Fi")
        XCTAssertEqual(movies.count, 1)
        XCTAssertEqual(movies.first?.genres, ["Sci-Fi"])
        XCTAssertEqual(movies.first?.rating, 7.8)
        XCTAssertEqual(movies.first?.releaseYear, 2020)
        _ = try await client.browse(.movie, genre: "Sci-Fi")
        XCTAssertEqual(calls.get("catalog"), 1)
        await client.clearCache()
        _ = try await client.browse(.movie, genre: "Sci-Fi")
        XCTAssertEqual(calls.get("catalog"), 2)
    }

    func testSearchSurvivesSingleFeedOutageAndPreservesExactTitlePriority() async throws {
        URLProtocolStub.configure { request in
            if request.url?.path.contains("series") == true { return .init([:], status: 503) }
            return .init(["metas": [["id": "tt88", "name": "Moon Flight"], ["id": "tt87", "name": "Moon"]]])
        }
        let results = try await StremioMetadataClient(session: URLProtocolStub.session()).search(query: "moon")
        XCTAssertEqual(results.map(\.id), ["tt87", "tt88"])
    }

    func testCreditsTrailerAndTimeMarkersUseOnlySuppliedMetadata() async throws {
        let calls = RequestCounts()
        URLProtocolStub.configure { _ in
            calls.increment("detail")
            let video: [String: Any] = ["id": "tt12345:3:1", "season": 3, "episode": 1, "runtime": "47m",
                                        "introEndSeconds": 67, "creditsStartSeconds": 2790]
            let series: [String: Any] = [
                "id": "tt12345", "name": "Fixture", "logo": "https://example.invalid/logo.png",
                "cast": ["Actor One", "Actor Two"], "director": ["Director"], "writers": ["Writer"],
                "runtime": "1h 25m", "certification": "PG", "videos": [video, ["bad": 8]],
                "trailers": [["source": "unsafe/path", "type": "Trailer"], ["source": "ABCDEFGHIJK", "type": "Trailer"]]
            ]
            return .init(["meta": series])
        }
        let client = StremioMetadataClient(session: URLProtocolStub.session())
        let title = MediaItem(id: "tt12345", title: "Fixture", type: .tvShow)
        let details = try await client.details(for: title)
        XCTAssertEqual(details.cast.map(\.name), ["Actor One", "Actor Two"])
        XCTAssertEqual(details.directors, ["Director"])
        XCTAssertEqual(details.writers, ["Writer"])
        XCTAssertEqual(details.runtimeMinutes, 85)
        XCTAssertEqual(details.ageRating, "PG")
        XCTAssertEqual(details.trailerURL?.absoluteString, "https://www.youtube.com/watch?v=ABCDEFGHIJK")
        let episode = details.seasons.first?.episodes.first
        XCTAssertEqual(episode?.runtimeMinutes, 47)
        XCTAssertEqual(episode?.introEndSeconds, 67)
        XCTAssertEqual(episode?.creditsStartSeconds, 2790)
        _ = try await client.details(for: title)
        XCTAssertEqual(calls.get("detail"), 1)
    }

    func testLocalRecommendationsOmitCompletedSavedAndUnreleasedTitles() {
        let watched = MediaItem(id: "tt1", title: "Orbit", genres: ["Sci-Fi"])
        let saved = MediaItem(id: "tt2", title: "Stars", genres: ["Sci-Fi"])
        let match = MediaItem(id: "tt3", title: "Flight", genres: ["Sci-Fi"], released: "2024-05-01")
        let future = MediaItem(id: "tt4", title: "Future", genres: ["Sci-Fi"], released: "2099-05-01")
        let plan = CataloguePlan(movies: [saved, match], shows: [], releases: [match, future],
                                 watchlist: [saved], favorites: [], history: [watched], firstSeen: [match.id: .now],
                                 today: "2025-05-01")
        for row in ["Because You Watched Orbit", "Recommended for You", "Recently Added", "New Releases"] {
            XCTAssertEqual(plan.rows.first(where: { $0.name == row })?.items.map(\.id), [match.id], row)
        }
    }
}
