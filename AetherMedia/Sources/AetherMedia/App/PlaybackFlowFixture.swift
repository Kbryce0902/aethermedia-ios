#if DEBUG && targetEnvironment(simulator)
import Foundation
import SwiftUI

/// The simulator UI tests exercise Home, Red Light, the real API parsers/resolver,
/// the stream picker and both players. API responses are local fixtures. Media bytes
/// are served by the loopback range server used only by the test runner.
@MainActor
struct PlaybackFlowFixture: View {
    private let metadata: StremioMetadataClient
    private let providers: ProviderManager
    private let redLight: ProviderManager
    private let persistence: PersistenceService

    init(profile: UUID) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [PlaybackFixtureProtocol.self]
        let session = URLSession(configuration: configuration)
        let endpoint = URL(string: "https://playback-fixture.invalid")!
        let metadata = StremioMetadataClient(session: session, baseURL: endpoint)
        let keychain = KeychainService(isTesting: true)
        keychain.save(key: .rdAccessToken, value: "fixture-token")
        let debrid = RealDebridClient(session: session, keychain: keychain)
        var config = RedLightConfiguration()
        config.enabled = [.comet]
        config.endpoints[RedLightBackend.comet.rawValue] = endpoint.absoluteString
        let selectedConfig = config
        let provider = PlaybackFixtureProvider(client: RedLightSourceClient(session: session, configuration: { selectedConfig }))
        self.metadata = metadata
        self.redLight = ProviderManager(debridClient: debrid, providers: [provider], preferences: nil)
        self.providers = ProviderManager(debridClient: debrid, providers: [
            BuiltInTorrentioProvider(session: session, endpoint: endpoint.appendingPathComponent("empty"), metadata: metadata), provider
        ], preferences: nil)
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        self.persistence = PersistenceService(customStorageDirectory: support.appendingPathComponent("PlaybackFlow/\(profile.uuidString)"))
    }

    var body: some View {
        HomeView(providerManager: providers, persistence: persistence, metadata: metadata, redLightManager: redLight)
    }
}

private struct PlaybackFixtureProvider: MediaProviderProtocol {
    let provider: RedLightNativeProvider
    init(client: RedLightSourceClient) { provider = RedLightNativeProvider(client: client) }

    var id: String { provider.id }
    var displayName: String { provider.displayName }
    var version: String { provider.version }
    var capabilities: ProviderCapabilities { provider.capabilities }
    var isEnabled: Bool { true }
    var priority: Int { provider.priority }
    var supportedTypes: [MediaType] { provider.supportedTypes }

    func fetchCatalog(category: CatalogCategory) async throws -> [MediaItem] { [] }
    func search(query: String) async throws -> [MediaItem] { [] }
    func discoverSources(for item: MediaItem, episode: Episode?) async throws -> [SourceStream] {
        try await provider.discoverSources(for: item, episode: episode)
    }
    func discoverSourceResult(for item: MediaItem, episode: Episode?) async throws -> SourceDiscoveryResult {
        try await provider.discoverSourceResult(for: item, episode: episode)
    }
    func resolve(source: SourceStream, using debridClient: RealDebridClientProtocol) async throws -> PlayableStream {
        let resolved = try await provider.resolve(source: source, using: debridClient)
        let asset = resolved.streamURL.lastPathComponent
        guard resolved.streamURL.host == "playback-fixture.invalid",
              PlaybackFixtureProtocol.releases.contains(where: { $0.asset == asset }),
              let url = URL(string: "http://localhost:18764/" + asset) else {
            throw ProviderServiceError.unavailable("The test source did not resolve to a fixture.")
        }
        return PlayableStream(streamURL: url, title: resolved.title, filename: resolved.filename, mimeType: resolved.mimeType,
                              fileSize: resolved.fileSize, originalSource: resolved.originalSource)
    }
}

private final class PlaybackFixtureProtocol: URLProtocol, @unchecked Sendable {
    struct Release: Sendable {
        let key: String
        let videoID: String
        let name: String
        let asset: String
        var hash: String { String(repeating: key, count: 40) }
        var filename: String { name + "." + (asset as NSString).pathExtension }
        var link: String { "https://real-debrid.com/d/fixture-" + key }
        var torrent: [String: Any] {
            ["id": key, "filename": filename, "hash": hash, "bytes": 3000, "status": "downloaded",
             "links": [link], "added": "2020-01-01T00:00:00Z"]
        }
    }

    static let releases: [Release] = [
        Release(key: "A", videoID: "tt9000001", name: "Fixture.Film.2020.1080p", asset: "controls.mp4"),
        Release(key: "B", videoID: "tt9000001", name: "Fixture.Film.2020.720p.Finish", asset: "finish.mp4"),
        Release(key: "C", videoID: "tt9000002:1:1", name: "Fixture.Series.2020.S01E01.2160p.Unavailable", asset: "blocked.mkv"),
        Release(key: "D", videoID: "tt9000002:1:1", name: "Fixture.Series.2020.S01E01.1080p.Controls", asset: "controls.mkv"),
        Release(key: "E", videoID: "tt9000002:1:1", name: "Fixture.Series.2020.S01E01.720p.Finish", asset: "mkv-aac.mkv"),
        Release(key: "F", videoID: "tt9000002:2:1", name: "Fixture.Series.2020.S02E01.1080p.Next", asset: "controls.mkv")
    ]

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let response = response(for: url)
        guard let responseValue = HTTPURLResponse(url: url, statusCode: response.status, httpVersion: nil,
                                                  headerFields: ["Content-Type": "application/json"]),
              let data = try? JSONSerialization.data(withJSONObject: response.json) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        client?.urlProtocol(self, didReceive: responseValue, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    private func response(for url: URL) -> (status: Int, json: Any) {
        let movie: [String: Any] = ["id": "tt9000001", "name": "Fixture Film", "type": "movie", "releaseInfo": "2020"]
        var series: [String: Any] = ["id": "tt9000002", "name": "Fixture Series", "type": "series", "releaseInfo": "2020"]
        series["videos"] = [
            ["id": "tt9000002:1:1", "title": "Season Finale (fixture)", "season": 1, "episode": 1],
            ["id": "tt9000002:2:1", "title": "Next Season (fixture)", "season": 2, "episode": 1]
        ]
        let path = url.path
        if url.host == "playback-fixture.invalid" {
            if path.hasPrefix("/catalog/movie/") { return (200, ["metas": [movie]]) }
            if path.hasPrefix("/catalog/series/") { return (200, ["metas": [series]]) }
            if path.hasPrefix("/meta/movie/") { return (200, ["meta": movie]) }
            if path.hasPrefix("/meta/series/") { return (200, ["meta": series]) }
            if path.hasPrefix("/empty/stream/") { return (200, ["streams": []]) }
            if path.hasPrefix("/stream/") {
                let id = (url.lastPathComponent as NSString).deletingPathExtension
                let streams = Self.releases.filter { $0.videoID == id }.map { release -> [String: Any] in
                    ["infoHash": release.hash, "description": release.name,
                     "behaviorHints": ["filename": release.name]]
                }
                return (200, ["streams": streams])
            }
        }
        if url.host == "api.real-debrid.com",
           request.value(forHTTPHeaderField: "Authorization") == "Bearer fixture-token" {
            if ProcessInfo.processInfo.arguments.contains("-simulateRestrictedAdds") {
                if path == "/rest/1.0/torrents" { return (200, []) }
                if path == "/rest/1.0/torrents/addMagnet", request.httpMethod == "POST" {
                    return (451, ["error": "infringing_file", "error_code": 35])
                }
            }
            // A shortened first page is not proof that a matching cloud file
            // is absent. Only a paginated lookup can play these movies/episodes.
            if path == "/rest/1.0/torrents" {
                let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
                let offset = query?.first(where: { $0.name == "offset" })?.value
                if offset == "100" { return (200, Self.releases.map(\.torrent)) }
                let unrelated: [[String: Any]] = (0..<100).map { index in
                    ["id": "other-\(index)", "hash": String(repeating: "0", count: 40),
                     "status": "downloaded", "links": ["https://fixture.invalid/other"]]
                }
                return (200, unrelated)
            }
            if path == "/rest/1.0/torrents/addMagnet" {
                return (451, ["error": "infringing_file", "error_code": 35])
            }
            if path.hasPrefix("/rest/1.0/torrents/info/"), let release = Self.releases.first(where: { $0.key == url.lastPathComponent }) {
                var info = release.torrent
                info["files"] = [["id": 10, "path": "/" + release.filename, "bytes": 3_000, "selected": 1]]
                return (200, info)
            }
            if path == "/rest/1.0/unrestrict/link", request.httpMethod == "POST",
               let release = Self.releases.first(where: { $0.link == requestedLink() }) {
                // The selected file supplies the format when the CDNs' download name is opaque.
                return (200, ["id": "fixture", "filename": "download", "filesize": 3000,
                              "download": "https://playback-fixture.invalid/" + release.asset])
            }
        }
        return (404, ["error": "Unexpected fixture request"])
    }

    private func requestedLink() -> String? {
        var data = request.httpBody ?? Data()
        if data.isEmpty, let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var bytes = [UInt8](repeating: 0, count: 1024)
            while stream.hasBytesAvailable {
                let count = stream.read(&bytes, maxLength: bytes.count)
                guard count > 0 else { break }
                data.append(contentsOf: bytes.prefix(count))
            }
        }
        return URLComponents(string: "https://playback-fixture.invalid/?" + (String(data: data, encoding: .utf8) ?? ""))?
            .queryItems?.first(where: { $0.name == "link" })?.value
    }
}
#endif
