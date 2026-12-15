import SwiftUI
import SafariServices

@MainActor
public struct MediaDetailView: View {
    public let mediaItem: MediaItem
    @State private var details: MediaDetails?
    @State private var similar: [MediaItem] = []
    @State private var selectedSeason: Season?
    @State private var selectedEpisode: Episode?
    @State private var isInWatchlist = false
    @State private var isFavorite = false
    @State private var history: [UserWatchProgress] = []
    @State private var active: WatchRequest?
    @State private var detailsError = false
    @State private var showingTrailer = false
    @State private var didStart = false
    @State private var loadedHistory = false

    private let providerManager: ProviderManager
    private let persistence: PersistenceServiceProtocol
    private let metadata: StremioMetadataClient
    private let onProgressSaved: (() async -> Void)?
    private let playImmediately: Bool

    public init(mediaItem: MediaItem, initialEpisode: Episode? = nil, providerManager: ProviderManager = .shared,
                persistence: PersistenceServiceProtocol = PersistenceService.shared, metadata: StremioMetadataClient = .shared,
                onProgressSaved: (() async -> Void)? = nil, playImmediately: Bool = false) {
        self.mediaItem = mediaItem
        self.providerManager = providerManager
        self.persistence = persistence
        self.metadata = metadata
        self.onProgressSaved = onProgressSaved
        self.playImmediately = playImmediately
        _selectedEpisode = State(initialValue: initialEpisode)
    }

    private var isSeries: Bool { mediaItem.type == .tvShow || mediaItem.type == .anime }
    private var episodes: [Episode] { details?.seasons.flatMap(\.episodes) ?? [] }
    private var progress: UserWatchProgress? { history.first { $0.episodeId == selectedEpisode?.id } }
    private var playTitle: String {
        if let episode = selectedEpisode {
            return (progress?.shouldResume == true ? "Resume " : "Play ") + episode.code
        }
        return progress?.shouldResume == true ? "Resume" : "Play"
    }

    public var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 18) {
                hero
                actions.padding(.horizontal, 20)
                if detailsError {
                    Button("More details unavailable. Try again") { Task { await loadDetails() } }
                        .padding(.horizontal, 20)
                }
                synopsis.padding(.horizontal, 20)
                if isSeries, let seasons = details?.seasons { episodesSection(seasons); episodeList }
                if !similar.isEmpty { similarSection }
            }
            .padding(.bottom, 36)
        }
        .navigationBarTitleDisplayMode(.inline)
        .task { await loadDetails() }
        .sensoryFeedback(.selection, trigger: isInWatchlist)
        .fullScreenCover(item: $active, onDismiss: {
            Task {
                await updateHistory(selectNext: true)
                await onProgressSaved?()
            }
        }) { request in
            WatchSessionView(item: mediaItem, request: request, episodes: episodes, runtime: details?.runtimeMinutes,
                             manager: providerManager, persistence: persistence)
        }
        .sheet(isPresented: $showingTrailer) {
            if let url = details?.trailerURL { TrailerBrowser(url: url).ignoresSafeArea() }
        }
    }

    private var hero: some View {
        ZStack(alignment: .bottomLeading) {
            Color.black
            CachedArtwork(url: details?.backdropURL ?? mediaItem.backdropURL ?? mediaItem.posterURL,
                          maxPixelSize: 1440, fallbackIcon: "film.stack")
            LinearGradient(colors: [.black.opacity(0.04), .black.opacity(0.14), .black.opacity(0.94)],
                           startPoint: .top, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 10) {
                if let logo = details?.logoURL {
                    CachedArtwork(url: logo, maxPixelSize: 700, contentMode: .fit)
                        .frame(width: 172, height: 58)
                }
                Text(mediaItem.title).font(.largeTitle.bold()).lineLimit(3).minimumScaleFactor(0.7)
                Text(facts).font(.subheadline.weight(.semibold)).foregroundStyle(.white.opacity(0.86))
            }
            .padding(20).foregroundStyle(.white)
        }
        .frame(minHeight: 282, idealHeight: 324)
    }

    private var facts: String {
        var values = [mediaItem.formattedYear]
        if let rating = details?.ageRating { values.append(rating) }
        if isSeries, let count = details?.seasons.filter({ $0.seasonNumber > 0 }).count, count > 0 {
            values.append(count == 1 ? "1 season" : "\(count) seasons")
        } else if let details { values.append(details.formattedRuntime) }
        if let rating = details?.rating ?? mediaItem.rating, rating > 0 { values.append(String(format: "★ %.1f", rating)) }
        return values.filter { !$0.isEmpty }.joined(separator: "  ·  ")
    }

    private var actions: some View {
        VStack(spacing: 14) {
            if let progress, progress.shouldResume {
                ProgressView(value: progress.progressFraction).tint(.cyan)
                Text(progress.formattedRemainingTime).font(.caption).foregroundStyle(.secondary)
            }
            Button { play(selectedEpisode) } label: {
                Label(playTitle, systemImage: "play.fill").font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .foregroundStyle(.black).background(.cyan, in: RoundedRectangle(cornerRadius: 14))
            }
            .accessibilityLabel(playTitle)
            .accessibilityIdentifier("find-streams")
            .disabled(!loadedHistory || (isSeries && selectedEpisode?.isReleased != true))
            HStack(spacing: 24) {
                Button { toggleWatchlist() } label: {
                    Label("My List", systemImage: isInWatchlist ? "checkmark" : "plus")
                }.accessibilityValue(isInWatchlist ? "Added" : "Not saved")
                Button { toggleFavorite() } label: {
                    Image(systemName: isFavorite ? "heart.fill" : "heart").frame(width: 44, height: 44)
                }.accessibilityLabel(isFavorite ? "Remove favorite" : "Add favorite")
                if details?.trailerURL != nil {
                    Button { showingTrailer = true } label: { Label("Trailer", systemImage: "film") }
                }
            }.foregroundStyle(.primary).font(.subheadline.weight(.semibold))
        }
    }

    private var synopsis: some View {
        VStack(alignment: .leading, spacing: 10) {
            let genres = details?.genres ?? mediaItem.genres ?? []
            if !genres.isEmpty { Text(genres.joined(separator: "  ·  ")).font(.subheadline.bold()) }
            let summary = details?.overview ?? ""
            Text(summary.isEmpty ? mediaItem.overview : summary).lineSpacing(4).font(.body)
            if let details {
                credit("Cast", details.cast.prefix(8).map(\.name))
                credit("Directed by", details.directors)
                credit("Written by", details.writers)
            }
        }
    }

    @ViewBuilder private func credit(_ label: String, _ names: [String]) -> some View {
        if !names.isEmpty {
            (Text(label + "  ").bold() + Text(names.joined(separator: ", ")))
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    private func episodesSection(_ seasons: [Season]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Episodes").font(.title3.bold())
                Spacer()
                Menu {
                    ForEach(seasons) { season in
                        Button(season.name) { selectedSeason = season }
                    }
                } label: { Label(selectedSeason?.name ?? "Season", systemImage: "chevron.down") }
            }.padding(.horizontal, 20)
        }
        .overlay(alignment: .bottom) { Divider() }.padding(.bottom, 4)
    }

    private var episodeList: some View {
        LazyVStack(spacing: 10) {
            ForEach(selectedSeason?.episodes ?? []) { ep in
                let saved = history.first { $0.episodeId == ep.id }
                Button { play(ep) } label: {
                    HStack(alignment: .top, spacing: 12) {
                        CachedArtwork(url: ep.stillURL ?? mediaItem.backdropURL, maxPixelSize: 480, fallbackIcon: "tv")
                            .frame(width: 112, height: 70)
                            .background(.quaternary)
                            .overlay(alignment: .bottom) {
                                if let saved, saved.shouldResume { ProgressView(value: saved.progressFraction).tint(.cyan) }
                            }.clipShape(RoundedRectangle(cornerRadius: 9))
                        VStack(alignment: .leading, spacing: 4) {
                            Text("\(ep.episodeNumber). \(ep.title)").font(.subheadline.bold())
                            HStack {
                                if saved?.hasBeenWatched == true { Label("Watched", systemImage: "checkmark.circle") }
                                else if !ep.isReleased { Text(String((ep.airDate ?? "").prefix(10))) }
                                else if ep.id == selectedEpisode?.id { Text(saved?.shouldResume == true ? "Resume" : "Up next") }
                                if let runtime = ep.runtimeMinutes { Text("\(runtime)m") }
                            }.font(.caption.bold()).foregroundStyle(.secondary)
                            if let description = ep.overview { Text(description).font(.caption).foregroundStyle(.secondary).lineLimit(4) }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(10)
                    .background(Color.accentColor.opacity(ep.id == selectedEpisode?.id ? 0.15 : 0), in: RoundedRectangle(cornerRadius: 12))
                }
                .buttonStyle(.plain).disabled(!ep.isReleased)
                .accessibilityIdentifier("episode-" + ep.code)
            }
        }.padding(.horizontal, 10)
    }

    private var similarSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("More Like This").font(.title3.bold()).padding(.horizontal, 20)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 12) {
                    ForEach(similar) { title in
                        NavigationLink {
                            MediaDetailView(mediaItem: title, providerManager: providerManager, persistence: persistence,
                                            metadata: metadata, onProgressSaved: onProgressSaved)
                        } label: {
                            CachedArtwork(url: title.posterURL, fallbackIcon: "film").frame(width: 122, height: 183)
                                .background(.quaternary).clipShape(RoundedRectangle(cornerRadius: 12))
                        }.accessibilityLabel(title.title)
                    }
                }.padding(.horizontal, 20)
            }
        }
    }

    private func play(_ episode: Episode?) {
        guard active == nil, !isSeries || episode?.isReleased == true else { return }
        selectedEpisode = episode
        active = WatchRequest(episode: episode, manual: false)
    }

    private func updateHistory(selectNext: Bool) async {
        history = await persistence.loadWatchProgress().filter { $0.mediaItemId == mediaItem.id }
        if isSeries {
            let saved = await persistence.loadContinueWatching().first { $0.item.id == mediaItem.id }?.episode
            let preferred = selectNext ? saved ?? selectedEpisode : selectedEpisode ?? saved
            let watched = Set(history.filter(\.hasBeenWatched).compactMap(\.episodeId))
            let released = episodes.filter { $0.seasonNumber > 0 && $0.isReleased }
            selectedEpisode = episodes.first { $0.id == preferred?.id } ?? preferred
                ?? released.first { !watched.contains($0.id) } ?? released.first ?? episodes.first
            selectedSeason = details?.seasons.first { $0.seasonNumber == selectedEpisode?.seasonNumber }
        }
        loadedHistory = true
    }

    private func loadDetails() async {
        isInWatchlist = await persistence.isInWatchlist(id: mediaItem.id)
        isFavorite = await persistence.isFavorite(id: mediaItem.id)
        detailsError = false
        if !isSeries { await updateHistory(selectNext: false); startIfRequested() }
        guard isSeries || mediaItem.type == .movie else { return }
        do {
            let loaded = try await metadata.details(for: mediaItem)
            try Task.checkCancellation()
            details = loaded
            if isSeries { await persistence.rememberWatchContext(item: mediaItem, episodes: episodes) }
        } catch { if Task.isCancelled { return }; detailsError = true }
        await updateHistory(selectNext: false)
        if isSeries && selectedEpisode == nil { detailsError = true }
        startIfRequested()
        if let details, !details.genres.isEmpty, active == nil {
            similar = (try? await metadata.similar(to: mediaItem, genres: details.genres)) ?? []
        }
    }

    private func startIfRequested() {
        guard !Task.isCancelled, playImmediately, !didStart, !isSeries || selectedEpisode != nil else { return }
        didStart = true
        play(selectedEpisode)
    }

    private func toggleWatchlist() {
        Task {
            if isInWatchlist { await persistence.removeFromWatchlist(id: mediaItem.id) }
            else { await persistence.addToWatchlist(mediaItem) }
            isInWatchlist = await persistence.isInWatchlist(id: mediaItem.id)
        }
    }

    private func toggleFavorite() {
        Task {
            await persistence.toggleFavorite(mediaItem)
            isFavorite = await persistence.isFavorite(id: mediaItem.id)
        }
    }
}

private struct TrailerBrowser: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> SFSafariViewController { SFSafariViewController(url: url) }
    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}
