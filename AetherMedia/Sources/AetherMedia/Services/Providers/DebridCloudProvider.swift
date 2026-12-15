import Foundation

public final class DebridCloudProvider: MediaProviderProtocol, Sendable {
    public let id = "builtin.debrid.cloud"
    public let displayName = "Real-Debrid Cloud"
    public let version = "0.2.0"
    public let capabilities: ProviderCapabilities = .all
    public let isEnabled = true
    public let priority = 105
    public let supportedTypes: [MediaType] = [.cloudTorrent, .movie, .tvShow, .anime]
    private let debridClient: RealDebridClientProtocol
    public init(debridClient: RealDebridClientProtocol = RealDebridClient.shared) { self.debridClient = debridClient }
    public func fetchCatalog(category: CatalogCategory) async throws -> [MediaItem] {
        guard category == .debridCloud, debridClient.isAuthenticated else { return [] }
        let torrents = try await debridClient.getTorrents(offset: 0, limit: 2500)
        return torrents.map {
            MediaItem(id: "rd_cloud_\($0.id)", title: $0.filename,
                      overview: "Status: \($0.status) • Size: \($0.formattedSize)", type: .cloudTorrent, providerId: id)
        }
    }
    public func search(query: String) async throws -> [MediaItem] {
        try await fetchCatalog(category: .debridCloud).filter { $0.title.localizedCaseInsensitiveContains(query) }
    }
    // Only accept an exact title followed immediately by its year or episode.
    // The torrent header narrows the lookup. The selected file is authoritative.
    static func matches(_ filename: String, item: MediaItem, episode: Episode?, allowSeason: Bool) -> Bool {
        func words(_ value: String) -> [String] {
            value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
                .lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
        }
        let title = words(item.title)
        let leaf = (filename as NSString).lastPathComponent
        let parts = words(leaf)
        guard !title.isEmpty, parts.starts(with: title) else { return false }
        var tail = parts.dropFirst(title.count)
        guard !tail.contains(where: { ["sample","trailer","extras","featurette"].contains($0) }) else { return false }
        if item.type == .movie {
            guard let year = item.releaseYear, tail.first == String(year) else { return false }
            return leaf.range(of: #"(?i)(?:^|[^a-z0-9])(?:s\d+e\d+|\d{1,2}x\d{1,3}(?!\d))"#, options: .regularExpression) == nil
        }
        guard let episode else { return false }
        if let year = item.releaseYear, tail.first == String(year) { tail = tail.dropFirst() }
        guard let marker = tail.first else { return false }
        if EpisodeReleaseMatcher.hasExactEpisode(marker, episode: episode) {
            return EpisodeReleaseMatcher.hasExactEpisode(leaf, episode: episode)
        }
        guard allowSeason else { return false }
        if marker == "season" { return tail.dropFirst().first.flatMap { Int($0) } == episode.seasonNumber }
        return marker.hasPrefix("s") && Int(marker.dropFirst()) == episode.seasonNumber
    }

    private func libraryMatches(for item: MediaItem, episode: Episode?) async throws -> [SourceStream] {
        guard debridClient.isAuthenticated else { return [] }
        let recent = try await debridClient.getTorrents(offset: 0, limit: 250)
        let matches = recent.filter { $0.isReadyToStream && Self.matches($0.filename, item: item, episode: episode, allowSeason: true) }
        var results = [SourceStream]()
        for torrent in matches.prefix(5) {
            try Task.checkCancellation()
            guard let hash = SourceStream.extractHash(from: torrent.hash) else { continue }
            let info: RDTorrentInfo
            do { info = try await debridClient.getTorrentInfo(id: torrent.id) }
            catch RealDebridError.requestFailed(let error) where error.statusCode == 404 { continue }
            catch RealDebridError.responseDecodingFailed { continue }
            guard info.id == torrent.id, SourceStream.extractHash(from: info.hash) == hash, info.isReadyToStream else { continue }
            let files = info.files.filter {
                $0.isSelected && $0.isVideo && Self.matches($0.path, item: item, episode: episode, allowSeason: false)
            }
            guard files.count == 1, let file = files.first, (try? info.link(forFileId: file.id)) != nil else { continue }
            results.append(SourceStream(id: "\(info.id):\(file.id)", title: (file.path as NSString).lastPathComponent,
                providerName: displayName, sizeBytes: file.bytes, isRealDebridCached: true, infoHash: hash,
                fileIndex: file.id, originalFileName: file.path, providerId: id, cloudTorrentId: info.id,
                targetSeason: episode?.seasonNumber, targetEpisode: episode?.episodeNumber))
        }
        return results
    }

    public func discoverSources(for item: MediaItem, episode: Episode?) async throws -> [SourceStream] {
        if item.type != .cloudTorrent { return try await libraryMatches(for: item, episode: episode) }
        guard item.id.hasPrefix("rd_cloud_") else { return [] }
        let torrentId = String(item.id.dropFirst("rd_cloud_".count))
        let info = try await debridClient.getTorrentInfo(id: torrentId)
        return info.files.filter { $0.isVideo && (info.isAwaitingFileSelection || $0.isSelected) }.map { file in
            SourceStream(id: "\(torrentId):\(file.id)", title: String(file.path.split(separator: "/").last ?? Substring(file.path)),
                         providerName: displayName, sizeBytes: file.bytes, isRealDebridCached: info.isReadyToStream && file.isSelected,
                         infoHash: info.hash, fileIndex: file.id, originalFileName: file.path, providerId: id, cloudTorrentId: torrentId)
        }
    }
    public func resolve(source: SourceStream, using debridClient: RealDebridClientProtocol) async throws -> PlayableStream {
        guard let torrentId = source.cloudTorrentId, let fileId = source.fileIndex else {
            throw RealDebridError.debridLinkResolutionFailed("The cloud file is missing its torrent or file ID.")
        }
        var didSelect = false
        for attempt in 0..<60 {
            try Task.checkCancellation()
            let info = try await debridClient.getTorrentInfo(id: torrentId)
            if source.isRealDebridCached {
                guard info.id == torrentId, info.isReadyToStream,
                      let hash = SourceStream.extractHash(from: source.infoHash), SourceStream.extractHash(from: info.hash) == hash,
                      info.files.contains(where: { $0.isVideo && $0.id == fileId && $0.isSelected && $0.path == source.originalFileName })
                else { throw RealDebridError.torrentNotFound }
            }
            if ["error", "dead", "virus", "magnet_error"].contains(info.status) {
                throw RealDebridError.debridLinkResolutionFailed("The cloud torrent failed (\(info.status)).")
            }
            if info.isAwaitingFileSelection && !didSelect {
                guard info.files.contains(where: { $0.id == fileId && $0.isVideo }) else { throw RealDebridError.torrentNotFound }
                try await debridClient.selectFiles(torrentId: torrentId, fileIds: [fileId])
                didSelect = true
            } else if info.isReadyToStream {
                let link = try info.link(forFileId: fileId)
                let response = try await debridClient.unrestrictLink(link)
                return try RealDebridClient.playable(from: response, source: source)
            }
            if attempt < 59 { try await Task.sleep(nanoseconds: 1_000_000_000) }
        }
        throw RealDebridError.debridLinkResolutionFailed("This torrent is still preparing. Refresh your cloud and retry when downloaded.")
    }
}
