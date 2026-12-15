import SwiftUI
import SafariServices
import UniformTypeIdentifiers

/// Media Details screen displaying artwork, synopsis, seasons/episodes, and source selection
@MainActor
public struct MediaDetailView: View {
    public let mediaItem: MediaItem

    @State private var details: MediaDetails?
    @State private var selectedSeason: Season?
    @State private var selectedEpisode: Episode?
    @State private var isInWatchlist = false
    @State private var isFavorite = false
    @State private var watchProgress: UserWatchProgress?
    @State private var sourceRequest: SourceRequest?
    @State private var pendingPlayback: PlaybackRequest?
    @State private var detailsError: String?
    @State private var activePlayback: PlaybackRequest?
    @State private var retryRequest: SourceRequest?
    @State private var watchedEpisodes: Set<String> = []

    @State private var history: [UserWatchProgress] = []
    @State private var similar: [MediaItem] = []
    @State private var showingTrailer = false
    @State private var importingVideo = false
    @State private var importError: String?
    @State private var didStart = false
    private var isSeries: Bool { mediaItem.type == .tvShow || mediaItem.type == .anime }
    private let playImmediately: Bool
    private let providerManager: ProviderManager
    private let persistence: PersistenceServiceProtocol
    private let metadata: StremioMetadataClient
    private let onProgressSaved: (() async -> Void)?

    private struct SourceRequest: Identifiable {
        let id = UUID()
        let episode: Episode?
        let resumeSeconds: Double?
        let model: SourceSelectionModel
    }
    private struct PlaybackRequest: Identifiable {
        var id: String { stream.id }
        let stream: PlayableStream
        let request: SourceRequest
    }

    public init(
        mediaItem: MediaItem,
        initialEpisode: Episode? = nil,
        providerManager: ProviderManager = .shared,
        persistence: PersistenceServiceProtocol = PersistenceService.shared,
        metadata: StremioMetadataClient = .shared,
        onProgressSaved: (() async -> Void)? = nil,
        playImmediately: Bool = false
    ) {
        self.mediaItem = mediaItem
        self.providerManager = providerManager
        self.persistence = persistence
        self.metadata = metadata
        self.onProgressSaved = onProgressSaved
        self.playImmediately = playImmediately
        _selectedEpisode = State(initialValue: initialEpisode)
    }

    public var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 18) {
                hero
                actions.padding(.horizontal, 20)
                if detailsError != nil {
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
        .task {
            await loadDetails()
            guard !Task.isCancelled else { return }
            if playImmediately && !didStart && (!isSeries || selectedEpisode != nil) {
                didStart = true
                findSources(for: selectedEpisode)
            } else if let details, !details.genres.isEmpty {
                similar = (try? await metadata.similar(to: mediaItem, genres: details.genres)) ?? []
            }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { importingVideo = true } label: { Image(systemName: "folder") }
                    .accessibilityLabel("Play from Files")
                    .disabled(isSeries && selectedEpisode == nil)
            }
        }
        .fileImporter(isPresented: $importingVideo, allowedContentTypes: [.item]) { result in
            do {
                let model = SourceSelectionModel(item: mediaItem, episode: selectedEpisode, manager: providerManager)
                let stream = try model.openLocal(result.get())
                let position = watchProgress?.shouldResume == true ? watchProgress?.positionSeconds : nil
                let request = SourceRequest(episode: selectedEpisode, resumeSeconds: position, model: model)
                activePlayback = PlaybackRequest(stream: stream, request: request)
            } catch { importError = error.localizedDescription }
        }
        .alert("Couldn’t open video", isPresented: Binding(get: { importError != nil }, set: { if !$0 { importError = nil } })) {
            Button("OK") { importError = nil }
        } message: { Text(importError ?? "") }
        .sensoryFeedback(.selection, trigger: isInWatchlist)
        .sheet(item: $sourceRequest, onDismiss: {
            activePlayback = pendingPlayback
            pendingPlayback = nil
        }) { request in
            SourceSelectionSheet(mediaItem: mediaItem, episode: request.episode, model: request.model) { stream in
                pendingPlayback = PlaybackRequest(stream: stream, request: request)
                sourceRequest = nil
            }
        }
        .fullScreenCover(item: $activePlayback, onDismiss: {
            Task {
                await updateProgress()
                await onProgressSaved?()
                if let retry = retryRequest {
                    retryRequest = nil
                    sourceRequest = retry
                }
            }
        }) { playback in
            PlayerView(stream: playback.stream, mediaItem: mediaItem, episode: playback.request.episode,
                       resumeSeconds: playback.request.resumeSeconds, persistence: persistence,
                       retryStartup: playback.request.model.hasAlternative,
                       onChooseAnotherSource: { automatic in
                           if automatic {
                               retryRequest = playback.request
                           } else {
                               playback.request.model.showPicker()
                               let position = watchProgress?.shouldResume == true ? watchProgress?.positionSeconds : playback.request.resumeSeconds
                               retryRequest = SourceRequest(episode: playback.request.episode, resumeSeconds: position, model: playback.request.model)
                           }
                       })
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
            if let progress = watchProgress, progress.shouldResume {
                ProgressView(value: progress.progressFraction).tint(.cyan)
                Text(progress.formattedRemainingTime).font(.caption).foregroundStyle(.secondary)
            }
            Button { findSources(for: selectedEpisode) } label: {
                Label(playButtonTitle, systemImage: "play.fill").font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .foregroundStyle(.black).background(.cyan, in: RoundedRectangle(cornerRadius: 14))
            }
            .accessibilityLabel(playButtonTitle)
            .accessibilityIdentifier("find-streams")
            .disabled(isSeries && selectedEpisode == nil)
            Button { findSources(for: selectedEpisode, automatic: false) } label: {
                Label("Choose Stream", systemImage: "list.bullet")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 14))
            }
            .foregroundStyle(.primary)
            .accessibilityIdentifier("choose-stream")
            .disabled(isSeries && selectedEpisode == nil)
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
                Button { findSources(for: ep) } label: {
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
                .buttonStyle(.plain)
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

    // MARK: - State & Actions

    private var playButtonTitle: String {
        if let progress = watchProgress, progress.shouldResume {
            if let episode = selectedEpisode { return "Resume \(episode.code)" }
            return progress.formattedRemainingTime.isEmpty ? "Resume" : "Resume (\(progress.formattedRemainingTime))"
        }
        return selectedEpisode.map { "Play \($0.code)" } ?? "Play"
    }

    private func updateProgress() async {
        let episodeID = selectedEpisode?.id
        let history = await persistence.loadWatchProgress().filter { $0.mediaItemId == mediaItem.id }
        guard !Task.isCancelled, episodeID == selectedEpisode?.id else { return }
        self.history = history
        watchProgress = history.first { $0.episodeId == episodeID }
        watchedEpisodes = Set(history.filter(\.hasBeenWatched).compactMap(\.episodeId))
    }

    private func findSources(for episode: Episode?, automatic: Bool = true) {
        selectedEpisode = episode
        if let episode {
            selectedSeason = details?.seasons.first { $0.seasonNumber == episode.seasonNumber }
        }
        Task {
            await persistence.rememberWatchContext(item: mediaItem, episodes: details?.seasons.flatMap(\.episodes) ?? [])
            let saved = await persistence.getProgress(mediaItemId: mediaItem.id, episodeId: episode?.id)
            guard !Task.isCancelled, selectedEpisode?.id == episode?.id,
                  sourceRequest == nil, activePlayback == nil else { return }
            watchProgress = saved
            let model = SourceSelectionModel(item: mediaItem, episode: episode, manager: providerManager, automatic: automatic)
            sourceRequest = SourceRequest(episode: episode, resumeSeconds: saved?.shouldResume == true ? saved?.positionSeconds : nil, model: model)
        }
    }

    private func loadDetails() async {
        isInWatchlist = await persistence.isInWatchlist(id: mediaItem.id)
        isFavorite = await persistence.isFavorite(id: mediaItem.id)
        detailsError = nil
        if mediaItem.type == .movie || mediaItem.type == .tvShow || mediaItem.type == .anime {
            do {
                let loaded = try await metadata.details(for: mediaItem)
                guard !Task.isCancelled else { return }
                details = loaded
                let episodes = loaded.seasons.flatMap(\.episodes)
                await persistence.rememberWatchContext(item: mediaItem, episodes: episodes)
                if mediaItem.type == .tvShow || mediaItem.type == .anime {
                    let saved = await persistence.loadContinueWatching().first { $0.item.id == mediaItem.id }?.episode
                    let preferred = selectedEpisode ?? saved
                    selectedEpisode = episodes.first { $0.id == preferred?.id } ?? preferred
                        ?? loaded.seasons.first(where: { $0.seasonNumber > 0 })?.episodes.first ?? episodes.first
                    selectedSeason = loaded.seasons.first { $0.seasonNumber == selectedEpisode?.seasonNumber }
                    if selectedEpisode == nil { detailsError = "No episode metadata was returned. Try loading details again." }
                }
            } catch {
                guard !Task.isCancelled else { return }
                detailsError = error.localizedDescription
            }
        }
        await updateProgress()
    }

    private func toggleWatchlist() {
        Task {
            if isInWatchlist {
                await persistence.removeFromWatchlist(id: mediaItem.id)
                isInWatchlist = false
            } else {
                await persistence.addToWatchlist(mediaItem)
                isInWatchlist = true
            }
        }
    }

    private func toggleFavorite() {
        Task {
            await persistence.toggleFavorite(mediaItem)
            isFavorite.toggle()
        }
    }
}

private struct TrailerBrowser: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> SFSafariViewController { SFSafariViewController(url: url) }
    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}
