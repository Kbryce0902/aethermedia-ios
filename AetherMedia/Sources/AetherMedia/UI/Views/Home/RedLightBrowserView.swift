import SwiftUI

/// A dedicated entry point keeps Red Light's source search separate from the combined provider.
@MainActor
struct RedLightBrowserView: View {
    @State private var movies: [MediaItem] = []
    @State private var shows: [MediaItem] = []
    @State private var results: [MediaItem] = []
    @State private var query = ""
    @State private var error: String?
    @State private var loading = false
    @State private var selected: MediaItem?
    private let metadata: StremioMetadataClient
    private let sourceManager: ProviderManager
    private let persistence: PersistenceServiceProtocol

    init(metadata: StremioMetadataClient = .shared, sourceManager: ProviderManager? = nil,
         persistence: PersistenceServiceProtocol = PersistenceService.shared) {
        self.metadata = metadata
        self.sourceManager = sourceManager ?? ProviderManager(providers: [RedLightNativeProvider()], preferences: nil)
        self.persistence = persistence
    }
    var body: some View {
        List {
            Section {
                NavigationLink("Red Light Settings", destination: RedLightSettingsView())
                Text("Play movies and shows using Red Light only.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if loading { ProgressView("Loading…") }
            if let error {
                Section { Text(error).font(.footnote).foregroundStyle(.orange); Button("Retry") { Task { await load() } } }
            }
            if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                titleSection("Movies", items: movies)
                titleSection("TV Shows", items: shows)
            } else { titleSection("Search Results", items: results) }
        }
        .navigationTitle("Red Light")
        .searchable(text: $query, prompt: "Search movies and TV")
        .task(id: query) {
            if query.isEmpty { await load() }
            else {
                do { try await Task.sleep(nanoseconds: 400_000_000); await load() } catch {}
            }
        }
        .navigationDestination(item: $selected) { item in
            MediaDetailView(mediaItem: item, providerManager: sourceManager, persistence: persistence, metadata: metadata)
        }
    }
    private func titleSection(_ title: String, items: [MediaItem]) -> some View {
        Section(title) {
            ForEach(items) { item in
                Button { selected = item } label: {
                    HStack(spacing: 12) {
                        CachedArtwork(url: item.posterURL, maxPixelSize: 240, fallbackIcon: item.type.iconName)
                            .frame(width: 45, height: 65).clipped().clipShape(RoundedRectangle(cornerRadius: 5))
                        VStack(alignment: .leading) {
                            Text(item.title).foregroundStyle(.primary)
                            Text("\(item.type == .movie ? "Movie" : "TV Show") · \(item.formattedYear)").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }
    private func load() async {
        loading = true; error = nil
        defer { if !Task.isCancelled { loading = false } }
        do {
            let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
            if search.isEmpty {
                async let m = metadata.catalog(category: .popularMovies)
                async let s = metadata.catalog(category: .popularShows)
                let pair = try await (m, s)
                try Task.checkCancellation(); movies = pair.0; shows = pair.1
            } else {
                guard !search.lowercased().hasPrefix("magnet:"), !search.contains("://"),
                      SourceStream.normalizedMagnet(search) == nil else {
                    results = []
                    error = "Enter a movie or TV show title."
                    return
                }
                let items = try await metadata.search(query: search)
                try Task.checkCancellation(); results = items
            }
        } catch { if !Task.isCancelled { self.error = "Red Light couldn’t load titles. Check your connection." } }
    }
}
