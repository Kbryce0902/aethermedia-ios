import XCTest
@testable import AetherMedia

final class StreamPreferenceTests: XCTestCase {
    private func file(_ name: String, seeds: Int = 0, hash: String? = nil) -> SourceStream {
        SourceStream(id: name, title: name, providerName: "Fixture", seeds: seeds, infoHash: hash, originalFileName: name)
    }

    func testResolutionDoesNotReadGroupNamesOrHDRAsPixelCounts() {
        XCTAssertEqual(VideoResolution.parse(from: "Show.S02E01.web-dlrip.rus.eng.to4ka.avi"), .unknown)
        XCTAssertEqual(VideoResolution.parse(from: "Show [HDTV 720p] [to4ka] [UHD]"), .res720p)
        XCTAssertEqual(VideoResolution.parse(from: "Film.HDR.DTS-HD.MA.480p"), .res480p)
        XCTAssertEqual(VideoResolution.parse(from: "Film.4K.WEB-DL"), .res4K)
        XCTAssertEqual(SourceStream(title: "Season 4K", providerName: "Fixture", originalFileName: "Episode.720p.mp4").resolution, .res720p)
    }

    func testVerifiedCloudFileWinsOverFreshListing() {
        let ready = SourceStream(title: "Show.720p.mkv", providerName: "Cloud", isRealDebridCached: true, cloudTorrentId: "fixture")
        XCTAssertEqual(StreamPreference.ordered([file("Show.1080p.mp4"), ready], episode: nil).first, ready)
    }

    func testHDMP4Before4KMKVOrSDAndUsesSeedCountToBreakTies() {
        let best = file("Film.1080p.x264.AAC.MP4", seeds: 10)
        let others = [file("Film.2160p.Remux.mkv", seeds: 300), file("Film.480p.mp4"),
                      file("Film.1080p.AAC.x264.mp4", seeds: 2), file("Film.720p.mp4"),
                      file("Film.2160p.DTS.mp4"), file("Film.HDCAM.2160p.mp4")]
        XCTAssertEqual(StreamPreference.ordered(others + [best], episode: nil).first, best)
    }

    func testDownloadedHashIsPreferredAndDuplicatesDoNotConsumeRetries() {
        let hash = String(repeating: "B", count: 40)
        let cached = file("Film.1080p.mkv", hash: hash.lowercased())
        let other = file("Film.1080p.mp4")
        let sources = [other, file("Film.720p.mkv", hash: hash), cached]
        XCTAssertEqual(StreamPreference.ordered(sources, episode: nil, readyHashes: [hash]), [cached, other])
    }

    func testOnlyRequestedEpisodeAndUsableFilesAreAutomatic() {
        let wanted = file("Show.S01E02.720p.mkv")
        let episode = Episode(id: "ep", seasonNumber: 1, episodeNumber: 2, title: "Two")
        let sources = [file("Show.S01E20.mp4"), file("Show.S01E02.sample.mp4"), file("Show.S01E02.rar"),
                       file("Show.S01E02-E04.mp4"), wanted]
        XCTAssertEqual(StreamPreference.ordered(sources, episode: episode), [wanted])
    }

    func testMP4HintInProviderDescriptionWithNoFilename() {
        let mp4 = SourceStream(title: "Film.1080p.mp4\n12 peers", providerName: "Fixture")
        XCTAssertEqual(StreamPreference.ordered([file("Film.2160p.mkv"), mp4], episode: nil).first, mp4)
    }
}
