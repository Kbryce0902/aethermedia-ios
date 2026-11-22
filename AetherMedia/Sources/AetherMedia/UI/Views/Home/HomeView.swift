import SwiftUI

/// Main Home View featuring Continue Watching carousel, Trending Movies, and TV Shows
@MainActor
public struct HomeView: View {
    @State private var continueWatching: [ContinueWatchingEntry] = []
    @State private var trendingMovies: [MediaItem] = []
    @State private var popularShows: [MediaItem] = []
    @State private var cloudTorrents: [MediaItem] = []
    @State private var isLoading = true
    @State private var selectedItem: Destination?
    @State private var loadError: String?
    
    private let providerManager: ProviderManager
    private let persistence: PersistenceServiceProtocol
    private let metadata: StremioMetadataClient
    private let redLightManager: ProviderManager?
    @Environment(\.scenePhase) private var scenePhase

    private struct Destination: Identifiable, Hashable {
        var id: String { item.id + (episode.map { "_\($0.id)" } ?? "") }
        let item: MediaItem
        var episode: Episode?
    }
    
    public init(
        providerManager: ProviderManager = .shared,
        persistence: PersistenceServiceProtocol = PersistenceService.shared,
        metadata: StremioMetadataClient = .shared,
        redLightManager: ProviderManager? = nil
    ) {
        self.providerManager = providerManager
        self.persistence = persistence
        self.metadata = metadata
        self.redLightManager = redLightManager
    }
    
    public var body: some View {
        NavigationStack {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 24) {
                    NavigationLink(destination: RedLightBrowserView(metadata: metadata, sourceManager: redLightManager, persistence: persistence)) {
                        Label("Red Light · Movies & TV", systemImage: "play.rectangle.fill")
                            .font(.headline).foregroundStyle(.red).padding(.horizontal, 16)
                    }
                    .accessibilityIdentifier("open-red-light")
                    
                    if let loadError {
                        ErrorStateBanner(message: loadError) { Task { await loadHomeData() } }
                            .padding(.horizontal, 16)
                    }
                    if isLoading { ProgressView("Loading library…").frame(maxWidth: .infinity) }

                    // MARK: - Continue Watching
                    if !continueWatching.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            sectionHeader(title: "Continue Watching", icon: "play.circle.fill")
                            
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 14) {
                                    ForEach(continueWatching) { entry in
                                        ArtworkCard(
                                            item: entry.item,
                                            mode: .backdrop,
                                            progress: entry.progress?.progressFraction,
                                            subtitle: entry.subtitle
                                        ) {
                                            selectedItem = Destination(item: entry.item, episode: entry.episode)
                                        }
                                        .accessibilityIdentifier("continue-\(entry.id)")
                                    }
                                }
                                .padding(.horizontal, 16)
                            }
                        }
                    }
                    
                    // MARK: - Trending Movies
                    VStack(alignment: .leading, spacing: 12) {
                        sectionHeader(title: "Popular Movies", icon: "flame.fill")
                        
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 14) {
                                ForEach(trendingMovies) { movie in
                                    ArtworkCard(item: movie, mode: .poster) {
                                        selectedItem = Destination(item: movie)
                                    }
                                    .accessibilityIdentifier("catalog-\(movie.id)")
                                }
                            }
                            .padding(.horizontal, 16)
                        }
                    }
                    
                    // MARK: - Popular TV Shows
                    VStack(alignment: .leading, spacing: 12) {
                        sectionHeader(title: "Popular TV Shows", icon: "tv.fill")
                        
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 14) {
                                ForEach(popularShows) { show in
                                    ArtworkCard(item: show, mode: .poster) {
                                        selectedItem = Destination(item: show)
                                    }
                                    .accessibilityIdentifier("catalog-\(show.id)")
                                }
                            }
                            .padding(.horizontal, 16)
                        }
                    }
                    
                    // MARK: - Real-Debrid Cloud Fast-Access
                    if !cloudTorrents.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            sectionHeader(title: "Real-Debrid Cloud", icon: "icloud.fill")
                            
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 14) {
                                    ForEach(cloudTorrents) { torrent in
                                        ArtworkCard(item: torrent, mode: .backdrop, subtitle: "View cloud files") {
                                            selectedItem = Destination(item: torrent)
                                        }
                                    }
                                }
                                .padding(.horizontal, 16)
                            }
                        }
                    }
                }
                .padding(.top, 12)
                .padding(.bottom, 80) // Tab bar clearance
            }
            .navigationTitle("Aether")
            .refreshable {
                await loadHomeData()
            }
            .task {
                await loadHomeData()
            }
            .onAppear { Task { await loadContinueWatching() } }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { Task { await loadContinueWatching() } }
            }
            .navigationDestination(item: $selectedItem) { destination in
                MediaDetailView(mediaItem: destination.item, initialEpisode: destination.episode,
                                providerManager: providerManager, persistence: persistence, metadata: metadata) {
                    await loadContinueWatching()
                }
            }
        }
    }
    
    // MARK: - Section Header
    
    private func sectionHeader(title: String, icon: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.subheadline)
                .foregroundColor(.accentColor)
            Text(title)
                .font(.title3)
                .fontWeight(.bold)
        }
        .padding(.horizontal, 16)
    }
    
    // MARK: - Data Loading
    
    private func loadHomeData() async {
        isLoading = true
        loadError = nil
        defer { isLoading = false }
        await loadContinueWatching()
        do { trendingMovies = try await providerManager.fetchCatalog(category: .popularMovies) }
        catch { if !Task.isCancelled { loadError = error.localizedDescription } }
        guard !Task.isCancelled else { return }
        do { popularShows = try await providerManager.fetchCatalog(category: .popularShows) }
        catch { if !Task.isCancelled { loadError = error.localizedDescription } }
        guard !Task.isCancelled else { return }
        do { cloudTorrents = try await providerManager.fetchCatalog(category: .debridCloud) }
        catch { if !Task.isCancelled { loadError = error.localizedDescription } }
    }

    private func loadContinueWatching() async {
        let entries = await persistence.loadContinueWatching()
        guard !Task.isCancelled else { return }
        continueWatching = Array(entries.prefix(20))
    }
}
