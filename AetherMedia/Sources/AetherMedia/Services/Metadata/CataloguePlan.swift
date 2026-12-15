import Foundation

/// Uses only public catalogue metadata and local library choices. Never sends
/// viewing history or favourites to an external recommendation service.
struct CataloguePlan: Sendable {
    struct Row: Identifiable, Sendable {
        var id: String { name }
        let name: String
        let items: [MediaItem]
    }

    let featured: [MediaItem]
    let rows: [Row]

    init(movies: [MediaItem], shows: [MediaItem], releases: [MediaItem], watchlist: [MediaItem],
         favorites: [MediaItem], history: [MediaItem], firstSeen: [String: Date], today: String) {
        var known = Set<String>()
        var trending = [MediaItem]()
        for index in 0..<max(movies.count, shows.count) {
            for page in [movies, shows] where page.indices.contains(index) {
                let item = page[index]
                if known.insert(item.id).inserted { trending.append(item) }
            }
        }
        let all = trending + releases.filter { known.insert($0.id).inserted }
        let available = all.filter { item in
            guard let date = item.released, date.count >= 10 else { return item.formattedYear <= String(today.prefix(4)) }
            return String(date.prefix(10)) <= today
        }

        let completed = Set(history.map(\.id))
        let library = Set(watchlist.map(\.id))
        let candidates = available.filter { !completed.contains($0.id) && !library.contains($0.id) }
        let featuredPool = available.isEmpty ? trending : available
        let artwork = featuredPool.filter { $0.backdropURL != nil }
        featured = Array((artwork.isEmpty ? featuredPool : artwork).prefix(5))

        var list = [Row]()
        func add(_ title: String, _ items: [MediaItem]) {
            guard !items.isEmpty else { return }
            list.append(Row(name: title, items: Array(items.prefix(30))))
        }
        add("My List", watchlist)
        let hot = Array(trending.prefix(12))
        let firstPage = Set(hot.map(\.id))
        add("Trending Now", hot)
        add("Popular Movies", movies.filter { !firstPage.contains($0.id) })
        add("Popular TV Shows", shows.filter { !firstPage.contains($0.id) })
        let thisYear = Int(today.prefix(4)) ?? 0
        let recent = available.filter { item in
            let year = item.releaseYear ?? item.released.flatMap { Int($0.prefix(4)) } ?? 0
            return year >= thisYear - 1
        }.sorted {
            ($0.released ?? $0.formattedYear) > ($1.released ?? $1.formattedYear)
        }
        add("New Releases", Array(recent.prefix(18)))
        // First observed by this app. The upstream catalogue has no insertion dates.
        let additions = available.filter { firstSeen[$0.id] != nil }.sorted {
            (firstSeen[$0.id] ?? .distantPast) > (firstSeen[$1.id] ?? .distantPast)
        }
        add("Recently Added", Array(additions.prefix(16)))

        let lookup = Dictionary((all + favorites + watchlist).map { ($0.id, $0) },
                                uniquingKeysWith: { first, _ in first })
        let watched = history.map { title -> MediaItem in
            if title.genres?.isEmpty == false { return title }
            return lookup[title.id] ?? title
        }
        let signals = Array(watched.prefix(10)) + Array(favorites.prefix(10)) + Array(watchlist.prefix(10))
        let tags = signals.flatMap { $0.genres ?? [] }
        let weights = Dictionary(grouping: tags, by: { $0 }).mapValues(\.count)
        let recommendations = candidates.map { item -> (MediaItem, Int) in
            let score = (item.genres ?? []).reduce(0) { $0 + (weights[$1] ?? 0) }
            return (item, score)
        }.filter { $0.1 > 0 }.sorted {
            ($0.1, $0.0.rating ?? 0) > ($1.1, $1.0.rating ?? 0)
        }.map { $0.0 }
        add("Recommended for You", recommendations)
        if let latest = watched.first(where: { !($0.genres ?? []).isEmpty }) {
            let latestGenres = Set(latest.genres ?? [])
            let similar = candidates.filter { !latestGenres.isDisjoint(with: $0.genres ?? []) }
            add("Because You Watched \(latest.title)", similar)
        }

        let groups = Set(available.flatMap { $0.genres ?? [] }).sorted {
            let a = weights[$0] ?? 0, b = weights[$1] ?? 0
            return a == b ? $0 < $1 : a > b
        }
        for genre in groups {
            let items = available.filter { $0.genres?.contains(genre) == true }
            if items.count >= 3 { add(genre, items) }
        }
        rows = list
    }
}
