import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public enum ProviderServiceError: LocalizedError, Sendable {
    case unavailable(String)
    public var errorDescription: String? {
        switch self { case .unavailable(let message): return message }
    }
}

/// Public Stremio protocol transport. Account tokens are never sent to metadata/index services.
struct StremioTransport: Sendable {
    let session: URLSession
    func get<T: Decodable>(_ type: T.Type, url: URL) async throws -> T {
        try Task.checkCancellation()
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        let (data, response) = try await session.data(for: request)
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            throw ProviderServiceError.unavailable("The media service is unavailable (HTTP \(code)). Try again later.")
        }
        return try JSONDecoder().decode(T.self, from: data)
    }
    static func escape(_ segment: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return segment.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
    }
}

/// Only public catalogue pages and metadata belong here. Search terms and stream
/// URLs are never persisted by this cache. A refresh can fall back to a recent page.
private actor MetadataCache<Value: Sendable> {
    private struct Entry {
        let value: Value
        let saved: Date
    }
    private var entries = [String: Entry]()
    private var generation = 0

    func read(_ key: String, refreshing: Bool = false,
              load: @Sendable () async throws -> Value) async throws -> Value {
        try Task.checkCancellation()
        let start = generation
        let previous = entries[key]
        if !refreshing, let previous, Date().timeIntervalSince(previous.saved) < 900 {
            return previous.value
        }
        do {
            let result = try await load()
            try Task.checkCancellation()
            if start == generation {
                if entries.count >= 24, let oldest = entries.min(by: { $0.value.saved < $1.value.saved })?.key {
                    entries[oldest] = nil
                }
                entries[key] = Entry(value: result, saved: Date())
            }
            return result
        } catch {
            try Task.checkCancellation()
            if start == generation, let previous, Date().timeIntervalSince(previous.saved) < 3600 {
                return previous.value
            }
            throw error
        }
    }
    func clear() {
        generation += 1
        entries.removeAll()
    }
}

public final class StremioMetadataClient: Sendable {
    public static let shared: StremioMetadataClient = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.urlCredentialStorage = nil
        config.httpCookieStorage = nil
        config.timeoutIntervalForResource = 12
        return StremioMetadataClient(session: URLSession(configuration: config))
    }()
    private let transport: StremioTransport
    private let baseURL: URL
    private let catalogs = MetadataCache<[MediaItem]>()
    private let titles = MetadataCache<MediaDetails>()

    public init(session: URLSession = .shared, baseURL: URL = URL(string: "https://v3-cinemeta.strem.io")!) {
        transport = StremioTransport(session: session)
        self.baseURL = baseURL
    }
    public func clearCache() async {
        await catalogs.clear()
        await titles.clear()
    }
    private func endpoint(_ path: String) throws -> URL {
        let base = baseURL.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: base + "/" + path) else { throw URLError(.badURL) }
        return url
    }
    public func catalog(category: CatalogCategory) async throws -> [MediaItem] {
        switch category {
        case .popularShows: return try await browse(.tvShow)
        case .trending, .popularMovies: return try await browse(.movie)
        case .topRated: return try await page("movie", feed: "imdbRating")
        default: return []
        }
    }

    func browse(_ type: MediaType, genre: String? = nil, year: Int? = nil,
                refreshing: Bool = false) async throws -> [MediaItem] {
        var feed = "top"
        if let year { feed = "year/genre=\(year)" }
        else if let genre { feed += "/genre=" + StremioTransport.escape(genre) }
        return try await page(type == .movie ? "movie" : "series", feed: feed, refreshing: refreshing)
    }
    private func page(_ type: String, feed: String, refreshing: Bool = false) async throws -> [MediaItem] {
        let path = "catalog/\(type)/\(feed).json"
        return try await catalogs.read(path, refreshing: refreshing) { [self] in
            try await items(path, type: type)
        }
    }
    private func items(_ path: String, type: String) async throws -> [MediaItem] {
        let result = try await transport.get(CatalogResponse.self, url: endpoint(path))
        var seen = Set<String>()
        let valid = result.metas.compactMap(\.value).filter { seen.insert($0.id).inserted }
        if valid.isEmpty && !result.metas.isEmpty { throw URLError(.cannotParseResponse) }
        return valid.map { $0.item(fallbackType: type) }
    }

    public func search(query: String) async throws -> [MediaItem] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return [] }
        let escaped = StremioTransport.escape(query)
        return try await withThrowingTaskGroup(of: [MediaItem]?.self) { group in
            for type in ["movie", "series"] {
                group.addTask { [self] in
                    do { return try await items("catalog/\(type)/top/search=\(escaped).json", type: type) }
                    catch {
                        try Task.checkCancellation()
                        return nil
                    }
                }
            }
            var pages = [[MediaItem]]()
            for try await batch in group {
                if let batch { pages.append(batch) }
            }
            try Task.checkCancellation()
            var seen = Set<String>()
            let matches = pages.flatMap { $0 }.filter { seen.insert($0.id).inserted }
            guard !matches.isEmpty || pages.count == 2 else {
                throw ProviderServiceError.unavailable("Search is temporarily unavailable. Please try again.")
            }
            return matches.sorted {
                func score(_ item: MediaItem) -> Int {
                    if item.title.localizedCaseInsensitiveCompare(query) == .orderedSame { return 2 }
                    return item.title.localizedCaseInsensitiveContains(query) ? 1 : 0
                }
                return (score($0), $0.rating ?? 0) > (score($1), $1.rating ?? 0)
            }
        }
    }

    public func similar(to item: MediaItem, genres: [String]) async throws -> [MediaItem] {
        guard item.type == .movie || item.type == .tvShow || item.type == .anime,
              let genre = genres.first else { return [] }
        let matches = try await browse(item.type, genre: genre)
        let tags = Set(genres)
        return Array(matches.filter { $0.id != item.id }.sorted {
            tags.intersection($0.genres ?? []).count > tags.intersection($1.genres ?? []).count
        }.prefix(16))
    }

    public func details(for item: MediaItem) async throws -> MediaDetails {
        guard let imdb = item.imdbId ?? (item.id.hasPrefix("tt") ? item.id : nil) else {
            return MediaDetails(id: item.id, title: item.title, overview: item.overview, type: item.type)
        }
        let type = item.type == .tvShow || item.type == .anime ? "series" : "movie"
        let path = "meta/\(type)/\(StremioTransport.escape(imdb)).json"
        return try await titles.read(path + "|" + item.id) { [self] in
            let result = try await transport.get(MetaResponse.self, url: endpoint(path))
            guard result.meta.id == imdb else { throw URLError(.cannotParseResponse) }
            return result.meta.details(for: item)
        }
    }
}

/// A malformed preview, trailer or episode must not discard an entire season or page.
private struct OptionalRecord<Value: Decodable>: Decodable {
    let value: Value?
    init(from decoder: Decoder) throws { value = try? Value(from: decoder) }
}
private struct CatalogResponse: Decodable { let metas: [OptionalRecord<MetadataDTO>] }
private struct MetaResponse: Decodable { let meta: MetadataDTO }
private struct Trailer: Decodable {
    let source: String?
    let type: String?
    let ytId: String?
    var url: URL? {
        guard type == nil || type?.lowercased() == "trailer",
              let id = ytId ?? source, id.range(of: "^[A-Za-z0-9_-]{11}$", options: .regularExpression) != nil else { return nil }
        return URL(string: "https://www.youtube.com/watch?v=" + id)
    }
}

private func runtime(_ text: String?) -> Int? {
    guard let value = text?.lowercased() else { return nil }
    let parts = value.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
    guard let first = parts.first, (0...1440).contains(first) else { return nil }
    let minutes = value.contains("h") ? first * 60 + min(parts.dropFirst().first ?? 0, 59) : first
    return (1...1440).contains(minutes) ? minutes : nil
}

private struct MetadataDTO: Decodable {
    let id: String
    let name: String
    let type: String?
    let description: String?
    let poster: URL?
    let background: URL?
    let logo: URL?
    let released: String?
    let year: Int?
    let rating: Double?
    let genres: [String]?
    let minutes: Int?
    let cast: [String]
    let directors: [String]
    let writers: [String]
    let ageRating: String?
    let trailer: URL?
    let videos: [VideoDTO]

    enum Keys: String, CodingKey {
        case id, name, type, description, poster, background, logo, releaseInfo, released, imdbRating, genres
        case runtime, cast, director, directors, writer, writers, ageRating, certification, trailers, trailerStreams, videos
    }

    init(from decoder: Decoder) throws {
        let data = try decoder.container(keyedBy: Keys.self)
        func text(_ key: Keys) -> String? { try? data.decode(String.self, forKey: key) }
        func people(_ key: Keys) -> [String]? {
            if let names = try? data.decode([String].self, forKey: key) { return names }
            return text(key).map { [$0] }
        }
        func trailerURL(_ key: Keys) -> URL? {
            let objects = try? data.decode([OptionalRecord<Trailer>].self, forKey: key)
            return objects?.compactMap { $0.value?.url }.first
        }
        id = try data.decode(String.self, forKey: .id)
        name = try data.decode(String.self, forKey: .name)
        guard !name.isEmpty, !id.isEmpty else { throw URLError(.cannotParseResponse) }
        type = text(.type)
        description = text(.description)
        poster = text(.poster).flatMap(URL.init(string:))
        background = text(.background).flatMap(URL.init(string:))
        logo = text(.logo).flatMap(URL.init(string:))
        released = text(.released)
        year = (text(.releaseInfo) ?? text(.released)).flatMap { Int($0.prefix(4)) }
            ?? (try? data.decode(Int.self, forKey: .releaseInfo))
        rating = text(.imdbRating).flatMap(Double.init) ?? (try? data.decode(Double.self, forKey: .imdbRating))
        genres = try? data.decode([String].self, forKey: .genres)
        minutes = runtime(text(.runtime))
        cast = people(.cast) ?? []
        directors = people(.director) ?? people(.directors) ?? []
        writers = people(.writer) ?? people(.writers) ?? []
        ageRating = text(.ageRating) ?? text(.certification)
        trailer = trailerURL(.trailerStreams) ?? trailerURL(.trailers)
        videos = (try? data.decode([OptionalRecord<VideoDTO>].self, forKey: .videos))?.compactMap(\.value) ?? []
    }

    func item(fallbackType: String) -> MediaItem {
        MediaItem(id: id, title: name, overview: description ?? "", posterURL: poster,
                  backdropURL: background, releaseYear: year, rating: rating,
                  type: (type ?? fallbackType) == "series" ? .tvShow : .movie, imdbId: id, providerId: "builtin.torrentio",
                  genres: genres, released: released)
    }
    func details(for item: MediaItem) -> MediaDetails {
        var seen = Set<String>()
        let episodes = videos.compactMap { video -> Episode? in
            guard let season = video.season, let episode = video.episode, season >= 0, episode > 0,
                  seen.insert(video.id).inserted else { return nil }
            return Episode(id: video.id, seasonNumber: season, episodeNumber: episode, title: video.title ?? "Episode \(episode)",
                           overview: video.overview, stillURL: video.thumbnail.flatMap(URL.init(string:)), airDate: video.released,
                           runtimeMinutes: runtime(video.runtime), introEndSeconds: video.introEndSeconds,
                           creditsStartSeconds: video.creditsStartSeconds)
        }
        let grouped = Dictionary(grouping: episodes, by: \.seasonNumber)
        let seasons = grouped.keys.sorted().map { season -> Season in
            let items = (grouped[season] ?? []).sorted { $0.episodeNumber < $1.episodeNumber }
            return Season(id: "\(id):\(season)", seasonNumber: season, name: season == 0 ? "Specials" : "Season \(season)", episodeCount: items.count, episodes: items)
        }
        let people = cast.enumerated().map { CastMember(id: "\(id)-\($0.offset)", name: $0.element) }
        return MediaDetails(id: item.id, title: name, overview: description ?? item.overview,
                            posterURL: poster ?? item.posterURL, backdropURL: background ?? item.backdropURL,
                            releaseDate: released, releaseYear: year ?? item.releaseYear, runtimeMinutes: minutes,
                            rating: rating ?? item.rating, genres: genres ?? item.genres ?? [], type: item.type, imdbId: id,
                            seasons: seasons, cast: people, logoURL: logo, ageRating: ageRating, trailerURL: trailer,
                            directors: directors, writers: writers)
    }
}
private struct VideoDTO: Decodable {
    let id: String
    let title: String?
    let season: Int?
    let episode: Int?
    let released: String?
    let thumbnail: String?
    let overview: String?
    let runtime: String?
    let introEndSeconds: Double?
    let creditsStartSeconds: Double?
}
