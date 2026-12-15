import XCTest
@testable import AetherMedia

final class PersistenceTests: XCTestCase {
    var persistence: PersistenceService!
    var tempURL: URL!
    
    override func setUp() {
        super.setUp()
        tempURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        persistence = PersistenceService(customStorageDirectory: tempURL)
    }
    
    override func tearDown() {
        try? FileManager.default.removeItem(at: tempURL)
        super.tearDown()
    }
    
    func testWatchlistOperations() async {
        let movie = MediaItem(id: "m_100", title: "Interstellar", type: .movie)
        
        var isPresent = await persistence.isInWatchlist(id: movie.id)
        XCTAssertFalse(isPresent)
        
        await persistence.addToWatchlist(movie)
        isPresent = await persistence.isInWatchlist(id: movie.id)
        XCTAssertTrue(isPresent)
        
        // Ensure deduplication
        await persistence.addToWatchlist(movie)
        let list = await persistence.loadWatchlist()
        XCTAssertEqual(list.filter { $0.id == movie.id }.count, 1)
        
        await persistence.removeFromWatchlist(id: movie.id)
        isPresent = await persistence.isInWatchlist(id: movie.id)
        XCTAssertFalse(isPresent)
    }
    
    func testFavoritesToggle() async {
        let show = MediaItem(id: "s_200", title: "Breaking Bad", type: .tvShow)
        
        await persistence.toggleFavorite(show)
        var isFav = await persistence.isFavorite(id: show.id)
        XCTAssertTrue(isFav)
        
        await persistence.toggleFavorite(show)
        isFav = await persistence.isFavorite(id: show.id)
        XCTAssertFalse(isFav)
    }
    
    func testWatchProgressAndResumptionLogic() async {
        let progress = UserWatchProgress(
            mediaItemId: "m_300",
            mediaTitle: "Inception",
            mediaType: .movie,
            positionSeconds: 1200,
            durationSeconds: 8400,
            lastWatchedDate: Date(),
            isCompleted: false
        )
        
        XCTAssertTrue(progress.shouldResume)
        XCTAssertEqual(progress.progressFraction, 1200.0 / 8400.0, accuracy: 0.001)
        
        await persistence.saveProgress(progress)
        let loaded = await persistence.getProgress(mediaItemId: "m_300", episodeId: nil)
        XCTAssertNotNil(loaded)
        XCTAssertEqual(loaded?.positionSeconds, 1200)
        
        // A partial stop near the end remains resumable until the player reports completion.
        var completedProgress = progress
        completedProgress.positionSeconds = 8000
        XCTAssertTrue(completedProgress.shouldResume)
        completedProgress.isCompleted = true
        XCTAssertFalse(completedProgress.shouldResume)
    }

    func testLegacyProgressAndSelectedEpisodeSurviveOpeningTheStoreAgain() async throws {
        let legacy = """
        [{"mediaItemId":"tt100","mediaTitle":"Fixture Show","mediaType":"TV Show",
          "episodeId":"tt100:2:3","episodeCode":"S02E03","episodeTitle":"Third",
          "positionSeconds":9,"durationSeconds":50,"lastWatchedDate":0,"isCompleted":false}]
        """
        try Data(legacy.utf8).write(to: tempURL.appendingPathComponent("watch_progress.json"))
        let reopened = PersistenceService(customStorageDirectory: tempURL)
        let entries = await reopened.loadContinueWatching()
        XCTAssertEqual(entries.first?.episode?.id, "tt100:2:3")
        XCTAssertEqual(entries.first?.episode?.seasonNumber, 2)
        XCTAssertEqual(entries.first?.progress?.positionSeconds, 9)
    }

    func testCompletedEpisodeFindsNextAiredUnwatchedEpisodeAcrossSeasonsAfterRestart() async {
        let show = MediaItem(id: "tt100", title: "Fixture Series", releaseYear: 2020, type: .tvShow, imdbId: "tt100")
        func ep(_ season: Int, _ episode: Int, airDate: String = "2020-05-27") -> Episode {
            Episode(id: "\(show.id):\(season):\(episode)", seasonNumber: season, episodeNumber: episode,
                    title: "Episode \(episode)", airDate: airDate)
        }
        let earlier = ep(1, 1), ending = ep(1, 2), alreadyWatched = ep(2, 1)
        let unaired = ep(2, 2, airDate: "2099-06-01"), next = ep(2, 3)
        await persistence.rememberWatchContext(item: show, episodes: [next, unaired, earlier, alreadyWatched, ending])
        await persistence.saveProgress(record(for: show, episode: earlier, at: 5, completed: false))
        await persistence.saveProgress(record(for: show, episode: alreadyWatched, at: 8, completed: true))
        await persistence.saveProgress(record(for: show, episode: ending, at: 10, completed: true))

        let reopened = PersistenceService(customStorageDirectory: tempURL)
        let entries = await reopened.loadContinueWatching()
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries.first?.item.imdbId, show.imdbId)
        XCTAssertEqual(entries.first?.episode?.id, next.id)
        XCTAssertEqual(entries.first?.subtitle, "Up Next · S02E03")
        let completed = await reopened.getProgress(mediaItemId: show.id, episodeId: ending.id)
        XCTAssertTrue(completed?.hasBeenWatched == true)

        await reopened.saveProgress(record(for: show, episode: next, at: 11, completed: true))
        let reopenedAgain = PersistenceService(customStorageDirectory: tempURL)
        let onlyUnaired = await reopenedAgain.loadContinueWatching()
        XCTAssertTrue(onlyUnaired.isEmpty)
    }

    func testMovieCollectionAdvancesInKnownOrderAndStandaloneCompletionKeepsHistory() async {
        let first = MediaItem(id: "first", title: "First")
        let second = MediaItem(id: "second", title: "Second")
        let third = MediaItem(id: "third", title: "Third")
        var context = first
        context.movieCollection = OrderedMovieCollection(id: "collection", movies: [first, second, third])
        let standalone = MediaItem(id: "standalone", title: "Standalone")
        await persistence.rememberWatchContext(item: context, episodes: [])
        await persistence.saveProgress(record(for: standalone, at: 1, completed: true))
        await persistence.saveProgress(record(for: second, at: 2, completed: true))
        await persistence.saveProgress(record(for: first, at: 3, completed: true))

        let reopened = PersistenceService(customStorageDirectory: tempURL)
        let entries = await reopened.loadContinueWatching()
        XCTAssertEqual(entries.map(\.item.id), [third.id])
        XCTAssertEqual(entries.first?.item.movieCollection?.id, "collection")
        let watched = await reopened.getProgress(mediaItemId: standalone.id, episodeId: nil)
        XCTAssertTrue(watched?.isCompleted == true)
        await reopened.saveProgress(record(for: third, at: 4, completed: true))
        let cleared = await reopened.loadContinueWatching()
        XCTAssertTrue(cleared.isEmpty)
        let history = await reopened.loadWatchProgress()
        XCTAssertEqual(history.count, 4)
    }

    func testRewatchPreservesCompletionAndIgnoresAnOlderCheckpoint() async {
        let movie = MediaItem(id: "movie", title: "Fixture")
        await persistence.saveProgress(record(for: movie, at: 5, completed: true))
        await persistence.saveProgress(record(for: movie, at: 10, completed: false))
        await persistence.saveProgress(record(for: movie, at: 3, completed: false))
        let reopened = PersistenceService(customStorageDirectory: tempURL)
        let saved = await reopened.getProgress(mediaItemId: movie.id, episodeId: nil)
        XCTAssertEqual(saved?.lastWatchedDate, Date(timeIntervalSinceReferenceDate: 10))
        XCTAssertEqual(saved?.lastCompletedDate, Date(timeIntervalSinceReferenceDate: 5))
        XCTAssertTrue(saved?.shouldResume == true)
    }

    private func record(for item: MediaItem, episode: Episode? = nil, at: TimeInterval, completed: Bool) -> UserWatchProgress {
        UserWatchProgress(mediaItemId: item.id, mediaTitle: item.title, mediaType: item.type,
            episodeId: episode?.id, episodeCode: episode?.code, episodeTitle: episode?.title,
            positionSeconds: completed ? 100 : 9, durationSeconds: 100,
            lastWatchedDate: Date(timeIntervalSinceReferenceDate: at), isCompleted: completed, episode: episode)
    }
    
    func testSearchHistoryCap() async {
        for i in 1...25 {
            await persistence.addSearchQuery("Query \(i)")
        }
        let history = await persistence.loadSearchHistory()
        XCTAssertEqual(history.count, 20, "Search history should be capped at 20 entries")
        XCTAssertEqual(history.first, "Query 25", "Most recent query should be first")
    }
}

extension PersistenceTests {
    func testWatchedItemsJoinLegacyHistoryAndSavedGenresOncePerTitle() async throws {
        let legacy = """
        [{"mediaItemId":"tt400","mediaTitle":"Old Film","mediaType":"Movie",
          "positionSeconds":99,"durationSeconds":100,"lastWatchedDate":0,"isCompleted":true}]
        """
        try Data(legacy.utf8).write(to: tempURL.appendingPathComponent("watch_progress.json"))
        let show = MediaItem(id: "tt5500", title: "Fixture", type: .tvShow, genres: ["Mystery"])
        let ep1 = Episode(id: "one", seasonNumber: 1, episodeNumber: 1, title: "One")
        let ep2 = Episode(id: "two", seasonNumber: 1, episodeNumber: 2, title: "Two")
        await persistence.rememberWatchContext(item: show, episodes: [ep1, ep2])
        await persistence.saveProgress(record(for: show, episode: ep1, at: 1, completed: true))
        await persistence.saveProgress(record(for: show, episode: ep2, at: 2, completed: true))
        let reopened = PersistenceService(customStorageDirectory: tempURL)
        let watched = await reopened.watchedItems()
        XCTAssertEqual(watched.map(\.id), ["tt5500", "tt400"])
        XCTAssertEqual(watched.first?.genres, ["Mystery"])
        XCTAssertEqual(watched.last?.title, "Old Film")
        await reopened.clearProgress(id: "tt5500_one")
        await reopened.clearProgress(id: "tt5500_two")
        let remaining = await reopened.watchedItems()
        XCTAssertEqual(remaining.map(\.id), ["tt400"])
    }
}
