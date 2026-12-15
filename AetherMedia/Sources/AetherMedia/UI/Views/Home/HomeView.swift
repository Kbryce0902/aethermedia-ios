import SwiftUI

@MainActor
public struct HomeView: View {
    private struct Destination: Identifiable, Hashable {
        var id: String { item.id + (episode.map { "_\($0.id)" } ?? "") }
        let item: MediaItem
        var episode: Episode?
        var play = false
    }

    private let providerManager: ProviderManager
    private let persistence: PersistenceServiceProtocol
    private let metadata: StremioMetadataClient
    private let redLightManager: ProviderManager?
    private let section: MediaType?
    @Environment(\.scenePhase) private var scenePhase
    @State private var selectedItem: Destination?
    @State private var redLight = false
    @State private var genre: String?
    @State private var movies = [MediaItem]()
    @State private var shows = [MediaItem]()
    @State private var releases = [MediaItem]()
    @State private var plan: CataloguePlan?
    @State private var continueWatching = [ContinueWatchingEntry]()
    @State private var history = [MediaItem]()
    @State private var watchlist = [MediaItem]()
    @State private var favorites = [MediaItem]()
    @State private var loading = true
    @State private var failed = false
    @State private var generation = UUID()

    public init(
        providerManager: ProviderManager = .shared,
        persistence: PersistenceServiceProtocol = PersistenceService.shared,
        metadata: StremioMetadataClient = .shared,
        redLightManager: ProviderManager? = nil,
        section: MediaType? = nil
    ) {
        self.providerManager = providerManager
        self.persistence = persistence
        self.metadata = metadata
        self.redLightManager = redLightManager
        self.section = section
    }

    public var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 24) {
                    if let plan, !plan.featured.isEmpty {
                        Spotlight(items: plan.featured, metadata: metadata, canRotate: selectedItem == nil && !redLight) { item, play in
                            selectedItem = Destination(item: item, play: play)
                        }
                    }
                    if loading && movies.isEmpty && shows.isEmpty {
                        ProgressView("Loading titles…").frame(maxWidth: .infinity).padding(.top, 40)
                    }
                    if !continueWatching.isEmpty, genre == nil { watching }
                    if failed {
                        ErrorStateBanner(message: "Some titles couldn’t load. Check your connection.") {
                            Task { await load(refreshing: true) }
                        }
                    }
                    if !loading && !failed && movies.isEmpty && shows.isEmpty {
                        ContentUnavailableView("No titles available", systemImage: "film.stack")
                    }
                    if let plan {
                        ForEach(plan.rows) { row in
                            shelf(row.name) {
                                ForEach(row.items) { item in
                                    ArtworkCard(item: item) { selectedItem = Destination(item: item) }
                                        .frame(width: 122)
                                        .accessibilityIdentifier("shelf-\(row.name)-\(item.id)")
                                }
                            }
                        }
                    }
                }
                .padding(.bottom, 28)
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { header }
            .refreshable { await load(refreshing: true) }
            .task(id: genre) { await load() }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { Task { await reloadLibrary() } }
            }
            .navigationDestination(isPresented: $redLight) {
                RedLightBrowserView(metadata: metadata, sourceManager: redLightManager, persistence: persistence)
            }
            .navigationDestination(item: $selectedItem) { destination in
                MediaDetailView(mediaItem: destination.item, initialEpisode: destination.episode,
                                providerManager: providerManager, persistence: persistence, metadata: metadata,
                                onProgressSaved: { await reloadLibrary() }, playImmediately: destination.play)
            }
        }
    }

    @ToolbarContentBuilder
    private var header: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            if let section {
                Menu {
                    Button("All Genres") { genre = nil }
                    ForEach(["Action", "Adventure", "Animation", "Biography", "Comedy", "Crime", "Documentary",
                             "Drama", "Family", "Fantasy", "History", "Horror", "Mystery", "Romance", "Sci-Fi",
                             "Sport", "Thriller", "War", "Western"], id: \.self) { choice in
                        Button(choice) { genre = choice }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Text(genre ?? (section == .movie ? "Movies" : "TV Shows")).font(.headline)
                        Image(systemName: "chevron.down").font(.caption.bold())
                    }
                }
                .accessibilityHint("Choose a genre")
            } else {
                HStack(spacing: 8) {
                    Image(systemName: "cube.fill").foregroundStyle(.cyan, .blue)
                    Text("AETHER").font(.headline.weight(.black)).tracking(3)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Aether")
            }
        }
        if section == nil {
            ToolbarItem(placement: .topBarTrailing) {
                Button { redLight = true } label: {
                    Image(systemName: "play.circle.fill")
                        .font(.title2).foregroundStyle(.red).frame(width: 44, height: 44)
                }
                .accessibilityLabel("Red Light")
                .accessibilityIdentifier("open-red-light")
            }
        }
        ToolbarItem(placement: .topBarTrailing) {
            ProfileButton(onDismiss: { Task { await reloadLibrary() } })
        }
    }

    private var watching: some View {
        shelf("Continue Watching") {
            ForEach(continueWatching) { entry in
                ArtworkCard(item: entry.item, mode: .backdrop, progress: entry.progress?.progressFraction,
                            subtitle: entry.subtitle) {
                    selectedItem = Destination(item: entry.item, episode: entry.episode)
                }
                .accessibilityIdentifier("continue-\(entry.id)")
            }
        }
    }

    private func shelf<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.title3.bold()).padding(.horizontal, 18).accessibilityAddTraits(.isHeader)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 12, content: content)
                    .scrollTargetLayout()
            }
            .contentMargins(.horizontal, 18, for: .scrollContent)
            .scrollTargetBehavior(.viewAligned)
        }
    }

    private func reloadLibrary() async {
        let queue = await persistence.loadContinueWatching()
        let saved = await persistence.loadWatchlist()
        let loved = await persistence.loadFavorites()
        let watched = await persistence.watchedItems()
        guard !Task.isCancelled else { return }
        continueWatching = Array(queue.filter { section == nil || includes($0.item) }.prefix(20))
        watchlist = saved.filter(includes)
        favorites = loved.filter(includes)
        history = watched
        buildPlan()
    }

    private func includes(_ item: MediaItem) -> Bool {
        guard let section else { return item.type != .cloudTorrent && item.type != .directStream }
        return item.type == section || (section == .tvShow && item.type == .anime)
    }

    private func load(refreshing: Bool = false) async {
        let request = UUID()
        generation = request
        failed = false
        loading = true
        if !refreshing {
            movies = []
            shows = []
            releases = []
        }
        await reloadLibrary()
        guard !Task.isCancelled, request == generation else { return }
        let selected = genre
        let types: [MediaType] = section.map { [$0] } ?? [.movie, .tvShow]
        let year = Calendar(identifier: .gregorian).component(.year, from: .now)
        await withTaskGroup(of: (MediaType, Bool, [MediaItem]?).self) { group in
            for type in types {
                group.addTask { [metadata] in
                    (type, false, try? await metadata.browse(type, genre: selected, refreshing: refreshing))
                }
                if selected == nil {
                    group.addTask(priority: .utility) { [metadata] in
                        (type, true, try? await metadata.browse(type, year: year, refreshing: refreshing))
                    }
                }
            }
            var premieres = [MediaItem]()
            for await (type, isRelease, page) in group {
                guard !Task.isCancelled, request == generation else { group.cancelAll(); return }
                if isRelease {
                    premieres += page ?? []
                    releases = premieres
                } else if let page {
                    if type == .movie { movies = page } else { shows = page }
                } else {
                    failed = true
                }
                buildPlan()
            }
        }
        if request == generation { loading = false }
    }

    private func buildPlan() {
        let today = String(Date().ISO8601Format().prefix(10))
        let defaults = UserDefaults.standard
        let key = "aether.catalog.firstSeen"
        var dates = defaults.dictionary(forKey: key) as? [String: Date] ?? [:]
        let now = Date()
        let items = movies + shows + releases
        var changed = false
        for item in items where dates[item.id] == nil {
            dates[item.id] = now
            changed = true
        }
        if changed {
            if dates.count > 1000 {
                let newest = dates.sorted { $0.value > $1.value }.prefix(1000)
                dates = Dictionary(uniqueKeysWithValues: newest.map { ($0.key, $0.value) })
            }
            defaults.set(dates, forKey: key)
        }
        plan = CataloguePlan(movies: movies, shows: shows, releases: releases,
                             watchlist: genre == nil ? watchlist : [], favorites: favorites, history: history,
                             firstSeen: dates, today: today)
    }
}

private struct Spotlight: View {
    let items: [MediaItem]
    let metadata: StremioMetadataClient
    let canRotate: Bool
    let select: (MediaItem, Bool) -> Void
    @State private var index = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.scenePhase) private var phase
    @Environment(\.verticalSizeClass) private var heightClass
    @Environment(\.dynamicTypeSize) private var typeSize

    private var animated: Bool {
        canRotate && phase == .active && !reduceMotion && !voiceOver && items.count > 1
    }

    var body: some View {
        TabView(selection: $index) {
            ForEach(items.indices, id: \.self) { position in
                panel(items[position]).tag(position)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .automatic))
        .frame(height: typeSize.isAccessibilitySize ? 520 : (heightClass == .compact ? 245 : 366))
        .onChange(of: items.count) { _, count in if index >= count { index = 0 } }
        .task(id: animated ? items.count : 0) {
            guard animated else { return }
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(9)) } catch { return }
                guard !Task.isCancelled else { return }
                withAnimation(.easeInOut(duration: 0.5)) { index = (index + 1) % items.count }
            }
        }
        .task(id: items.indices.contains(index) ? items[index].id : nil, priority: .utility) {
            guard items.indices.contains(index) else { return }
            let current = items[index]
            do {
                try await Task.sleep(for: .milliseconds(650))
                _ = try await metadata.details(for: current)
            } catch { /* Speculative loading must never replace the actual detail error. */ }
        }
    }

    private func panel(_ item: MediaItem) -> some View {
        ZStack(alignment: .bottomLeading) {
            Color.black
            CachedArtwork(url: item.backdropURL ?? item.posterURL, maxPixelSize: 1460)
            LinearGradient(colors: [.black.opacity(0.03), .black.opacity(0.28), .black.opacity(0.98)],
                           startPoint: .top, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 10) {
                Text(item.title).font(.largeTitle.weight(.black)).lineLimit(2)
                    .minimumScaleFactor(0.7).accessibilityAddTraits(.isHeader)
                Text(byline(item)).font(.subheadline.weight(.medium)).foregroundStyle(.white.opacity(0.86))
                    .lineLimit(1)
                HStack(spacing: 12) {
                    Button { select(item, true) } label: {
                        Label("Play", systemImage: "play.fill").font(.headline)
                            .padding(.horizontal, 30).frame(minHeight: 46)
                            .background(.white, in: Capsule()).foregroundStyle(.black)
                    }
                    .accessibilityLabel("Play \(item.title)")
                    .accessibilityIdentifier("featured-play-\(item.id)")
                    Button { select(item, false) } label: {
                        Label("Details", systemImage: "info.circle")
                            .font(.headline).frame(minHeight: 46).padding(.horizontal, 18)
                            .background(.ultraThinMaterial, in: Capsule())
                    }
                    .accessibilityLabel("Details for \(item.title)")
                    .accessibilityIdentifier("catalog-\(item.id)")
                }
                .lineLimit(1).minimumScaleFactor(0.7).buttonStyle(.plain)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 20)
            .padding(.bottom, 43)
        }
        .environment(\.colorScheme, .dark)
    }

    private func byline(_ item: MediaItem) -> String {
        let facets = [item.formattedYear, item.type.rawValue] + Array((item.genres ?? []).prefix(2))
        return facets.filter { !$0.isEmpty }.joined(separator: "   •   ")
    }
}
