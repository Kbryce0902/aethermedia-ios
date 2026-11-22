import Foundation

public struct ContinueWatchingEntry: Identifiable, Sendable {
    public var id: String { item.id + (episode.map { "_\($0.id)" } ?? "") }
    public let item: MediaItem
    public let episode: Episode?
    public let progress: UserWatchProgress?

    public var subtitle: String {
        if let progress, progress.shouldResume {
            let label = [episode?.code, progress.formattedRemainingTime]
                .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
            return label.isEmpty ? "Resume" : label
        }
        return episode.map { "Up Next · \($0.code)" } ?? "Up Next"
    }
}

/// Cache a title and its viewing order once, rather than copying the episode list into every progress save.
struct WatchContext: Codable, Sendable, Equatable {
    let item: MediaItem
    let episodes: [Episode]
}

enum ContinueWatching {
    static func entries(progress: [UserWatchProgress], contexts: [String: WatchContext],
                        now: Date = .now) -> [ContinueWatchingEntry] {
        let history = progress.sorted { $0.lastWatchedDate > $1.lastWatchedDate }
        let watched = Set(history.filter(\.hasBeenWatched).map(\.id))
        let records = Dictionary(history.map { ($0.id, $0) }, uniquingKeysWith: { newest, _ in newest })
        let collections = movieCollections(in: contexts)
        let day = DateFormatter()
        day.locale = Locale(identifier: "en_US_POSIX")
        day.timeZone = TimeZone(secondsFromGMT: 0)
        day.dateFormat = "yyyy-MM-dd"
        let today = day.string(from: now)
        var represented = Set<String>()

        return history.compactMap { record in
            guard record.isCompleted || record.shouldResume else { return nil }
            let context = contexts[record.mediaItemId]
            var item = context?.item ?? MediaItem(id: record.mediaItemId, title: record.mediaTitle,
                posterURL: record.posterURL, backdropURL: record.backdropURL, type: record.mediaType)
            let collection = item.movieCollection ?? collections[item.id]
            item.movieCollection = collection
            let group = collection.map { "collection:\($0.id)" } ?? "title:\(item.id)"
            guard represented.insert(group).inserted else { return nil }

            if record.shouldResume {
                return ContinueWatchingEntry(item: item, episode: record.savedEpisode, progress: record)
            }
            if let episodeID = record.episodeId, let episodes = context?.episodes {
                return nextEpisode(after: episodeID, for: item, episodes: episodes,
                                   watched: watched, records: records, today: today)
            }
            if let collection, item.type == .movie {
                return nextMovie(after: item.id, in: collection, watched: watched, records: records)
            }
            return nil
        }
    }

    private static func movieCollections(in contexts: [String: WatchContext]) -> [String: OrderedMovieCollection] {
        var result: [String: OrderedMovieCollection] = [:]
        for key in contexts.keys.sorted() {
            guard let collection = contexts[key]?.item.movieCollection else { continue }
            for movie in collection.movies where movie.type == .movie {
                result[movie.id] = collection
            }
        }
        return result
    }

    private static func nextEpisode(after id: String, for item: MediaItem, episodes: [Episode],
                                    watched: Set<String>, records: [String: UserWatchProgress],
                                    today: String) -> ContinueWatchingEntry? {
        let ordered = episodes.sorted { ($0.seasonNumber, $0.episodeNumber) < ($1.seasonNumber, $1.episodeNumber) }
        guard let index = ordered.firstIndex(where: { $0.id == id }) else { return nil }
        for episode in ordered.dropFirst(index + 1) where episode.seasonNumber > 0 {
            if let date = episode.airDate, date.count >= 10, String(date.prefix(10)) > today { continue }
            let key = item.id + "_" + episode.id
            guard !watched.contains(key) else { continue }
            return ContinueWatchingEntry(item: item, episode: episode, progress: records[key])
        }
        return nil
    }

    private static func nextMovie(after id: String, in collection: OrderedMovieCollection,
                                  watched: Set<String>, records: [String: UserWatchProgress]) -> ContinueWatchingEntry? {
        guard let index = collection.movies.firstIndex(where: { $0.id == id }),
              var next = collection.movies.dropFirst(index + 1).first(where: {
                  $0.id != id && $0.type == .movie && !watched.contains($0.id)
              }) else { return nil }
        next.movieCollection = collection
        return ContinueWatchingEntry(item: next, episode: nil, progress: records[next.id])
    }
}
