import SwiftUI

@MainActor
public struct SearchView: View {
    @State private var query = ""
    @State private var results: [MediaItem] = []
    @State private var trending: [MediaItem] = []
    @State private var history: [String] = []
    @State private var searching = false
    @State private var selected: MediaItem?
    @State private var errorMessage: String?
    @State private var retry = 0
    @State private var filter: Scope = .all

    private enum Scope: String, CaseIterable {
        case all = "All", movies = "Movies", shows = "TV Shows"
    }

    private let providerManager: ProviderManager
    private let persistence: PersistenceServiceProtocol
    private let metadata: StremioMetadataClient

    public init(providerManager: ProviderManager = .shared,
                persistence: PersistenceServiceProtocol = PersistenceService.shared,
                metadata: StremioMetadataClient = .shared) {
        self.providerManager = providerManager
        self.persistence = persistence
        self.metadata = metadata
    }

    private var term: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var matches: [MediaItem] {
        switch filter {
        case .all: return results
        case .movies: return results.filter { $0.type == .movie }
        case .shows: return results.filter { $0.type == .tvShow || $0.type == .anime }
        }
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18) {
                    if term.isEmpty {
                        if !history.isEmpty { recent }
                        if !trending.isEmpty {
                            Text("Popular Right Now").font(.title3.bold())
                            grid(trending)
                        }
                    } else if searching {
                        ProgressView("Searching…").frame(maxWidth: .infinity).padding(.top, 36)
                    } else if let errorMessage {
                        ErrorStateBanner(message: errorMessage) { retry += 1 }
                    } else {
                        if !results.isEmpty && results.first?.type != .directStream {
                            Picker("Filter results", selection: $filter) {
                                ForEach(Scope.allCases, id: \.self) { scope in Text(scope.rawValue).tag(scope) }
                            }.pickerStyle(.segmented)
                        }
                        if matches.isEmpty { ContentUnavailableView.search(text: term) }
                        else { grid(matches) }
                    }
                }
                .padding(16)
            }
            .navigationTitle("Search")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    ProfileButton(onDismiss: { Task { history = await persistence.loadSearchHistory() } })
                }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always),
                        prompt: "Movies and TV shows")
            .scrollDismissesKeyboard(.immediately)
            .onSubmit(of: .search) { remember(term) }
            .task { history = await persistence.loadSearchHistory() }
            .task(id: "\(retry):\(term)") { await search(term) }
            .navigationDestination(item: $selected) { item in
                MediaDetailView(mediaItem: item, providerManager: providerManager, persistence: persistence, metadata: metadata)
            }
        }
    }

    private var recent: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Recent Searches").font(.headline)
                Spacer()
                Button("Clear") {
                    Task {
                        await persistence.clearSearchHistory()
                        history = []
                    }
                }.frame(minHeight: 44)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack {
                    ForEach(history, id: \.self) { previous in
                        Button(previous) { query = previous }
                            .lineLimit(1).buttonStyle(.bordered).buttonBorderShape(.capsule)
                    }
                }
            }
        }
    }

    private func grid(_ items: [MediaItem]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 102, maximum: 162), spacing: 12)], spacing: 18) {
            ForEach(items) { item in
                ArtworkCard(item: item) {
                    remember(term)
                    selected = item
                }
            }
        }
    }

    private func remember(_ input: String) {
        guard !input.isEmpty, !input.lowercased().hasPrefix("magnet:"),
              SourceStream.normalizedMagnet(input) == nil, !input.contains("://") else { return }
        Task {
            await persistence.addSearchQuery(input)
            history = await persistence.loadSearchHistory()
        }
    }

    private func search(_ input: String) async {
        errorMessage = nil
        filter = .all
        results = []
        guard !input.isEmpty else {
            searching = false
            if trending.isEmpty, let items = try? await metadata.catalog(category: .trending), !Task.isCancelled {
                trending = Array(items.prefix(24))
            }
            return
        }
        searching = true
        defer { if !Task.isCancelled { searching = false } }
        do {
            try await Task.sleep(for: .milliseconds(330))
            let items: [MediaItem]
            if SourceStream.normalizedMagnet(input) != nil {
                guard providerManager.allProviders().contains(where: { $0.id == "builtin.magnet" && $0.isEnabled }) else {
                    errorMessage = "Manual import is turned off in Advanced Settings."
                    return
                }
                items = try await providerManager.search(query: input)
            } else if input.lowercased().hasPrefix("magnet:") || input.contains("://") {
                errorMessage = "Enter a movie or TV show title."
                return
            } else {
                // Keep private cloud filenames and large cloud inventory requests out of browsing.
                items = try await metadata.search(query: input)
            }
            try Task.checkCancellation()
            results = items
        } catch {
            if !Task.isCancelled { errorMessage = "Search couldn’t load. Check your connection." }
        }
    }
}
