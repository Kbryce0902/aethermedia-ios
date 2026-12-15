import Foundation

/// Core media representation displayed in grids, carousels, and search results
public struct MediaItem: Identifiable, Codable, Sendable, Equatable, Hashable {
    public let id: String
    public let title: String
    public let overview: String
    public let posterURL: URL?
    public let backdropURL: URL?
    public let releaseYear: Int?
    public let rating: Double?
    public let type: MediaType
    public let imdbId: String?
    public let tmdbId: Int?
    public let providerId: String?
    public var movieCollection: OrderedMovieCollection?
    
    public let genres: [String]?
    public let released: String?

    public init(
        id: String,
        title: String,
        overview: String = "",
        posterURL: URL? = nil,
        backdropURL: URL? = nil,
        releaseYear: Int? = nil,
        rating: Double? = nil,
        type: MediaType = .movie,
        imdbId: String? = nil,
        tmdbId: Int? = nil,
        providerId: String? = nil,
        movieCollection: OrderedMovieCollection? = nil,
        genres: [String]? = nil,
        released: String? = nil
    ) {
        self.id = id
        self.title = title
        self.overview = overview
        self.posterURL = posterURL
        self.backdropURL = backdropURL
        self.releaseYear = releaseYear
        self.rating = rating
        self.type = type
        self.imdbId = imdbId
        self.tmdbId = tmdbId
        self.providerId = providerId
        self.movieCollection = movieCollection
        self.genres = genres
        self.released = released
    }
    
    public var formattedRating: String {
        guard let rating = rating, rating > 0 else { return "N/A" }
        return String(format: "%.1f", rating)
    }
    
    public var formattedYear: String {
        guard let releaseYear = releaseYear else { return "" }
        return "\(releaseYear)"
    }
}

/// A catalogue can supply a collection with an explicit viewing order.
public struct OrderedMovieCollection: Codable, Sendable, Hashable {
    public let id: String
    public let movies: [MediaItem]

    public init(id: String, movies: [MediaItem]) {
        self.id = id
        self.movies = movies
    }
}
