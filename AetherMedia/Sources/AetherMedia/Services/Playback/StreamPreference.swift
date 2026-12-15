import Foundation

/// Ranks existing provider results. Never synthesizes a magnet or changes file hints.
enum StreamPreference {
    static func ordered(_ sources: [SourceStream], episode: Episode?, readyHashes: Set<String> = []) -> [SourceStream] {
        let candidates = sources.compactMap { source -> Candidate? in
            Candidate(source, episode: episode, readyHashes: readyHashes)
        }.sorted { left, right in
            if left.rank != right.rank { return right.rank.lexicographicallyPrecedes(left.rank) }
            return left.source.id < right.source.id
        }
        var seen = Set<String>()
        return candidates.filter { seen.insert($0.key).inserted }.map(\.source)
    }

    private struct Candidate {
        let source: SourceStream
        let key: String
        let rank: [Int]

        init?(_ source: SourceStream, episode: Episode?, readyHashes: Set<String>) {
            let title = String(source.title.prefix(1024))
            let file = (source.originalFileName as NSString?)?.lastPathComponent ?? source.directURL?.lastPathComponent ?? ""
            let text = file + " " + title
            let label = file.isEmpty ? title : file
            if label.range(of: #"(?i)(^|[\s._/-])(sample|trailer|featurette|extras?)([\s._/-]|$)"#, options: .regularExpression) != nil { return nil }
            if let episode {
                if source.targetSeason.map({ $0 != episode.seasonNumber }) == true ||
                    source.targetEpisode.map({ $0 != episode.episodeNumber }) == true { return nil }
                let marker = #"(?i)(?:^|[^a-z0-9])(?:s\d+e\d+|\d{1,2}x\d{1,3}(?!\d))"#
                let target = file.range(of: marker, options: .regularExpression) == nil ? title : file
                let exact = EpisodeReleaseMatcher.hasExactEpisode(target, episode: episode)
                let pack = source.targetSeason == episode.seasonNumber && source.targetEpisode == episode.episodeNumber
                let hasMarker = target.range(of: marker, options: .regularExpression) != nil
                guard exact || (!hasMarker && (pack || source.fileIndex != nil)) else { return nil }
            }

            let ext = (file as NSString).pathExtension.lowercased()
            let container: String
            if FormatSupportEvaluator.videoExtensions.contains(ext) || ["m3u8", "iso", "rar", "zip", "7z"].contains(ext) {
                container = ext
            } else if let match = text.range(of: #"(?i)\b(mp4|m4v|mov|m3u8|mkv|webm|avi|iso|rar|zip|7z)\b"#, options: .regularExpression) {
                container = String(text[match]).lowercased()
            } else { container = "" }
            let codec = source.codec ?? SourceStream.detectCodec(from: text)
            let audio = source.audioCodec ?? SourceStream.detectAudio(from: text)
            let format = FormatSupportEvaluator.shared.evaluate(filename: "video." + container, codec: codec, audioCodec: audio)
            guard format.recommendedPlayer != .unsupported else { return nil }

            let hash = SourceStream.extractHash(from: source.infoHash)
            let ready = source.isRealDebridCached || hash.map(readyHashes.contains) == true
            let resolution = source.resolution == .unknown ? VideoResolution.parse(from: file) : source.resolution
            let quality = source.quality == .unknown ? ReleaseQuality.parse(from: file) : source.quality
            let native = format.recommendedPlayer == .avPlayer
            let mp4 = native && ["mp4", "m4v"].contains(container)
            let compatibility = mp4 ? 3 : (native && !container.isEmpty ? 2 : (native ? 1 : 0))
            let hd = resolution >= .res720p
            let poor = quality == .cam || text.range(of: #"(?i)\b(hdcam|camrip|telesync|hdts)\b"#, options: .regularExpression) != nil
            self.source = source
            self.key = hash ?? source.directURL?.absoluteString ?? source.id
            self.rank = [
                source.isRealDebridCached && source.cloudTorrentId != nil ? 1 : 0,
                poor ? 0 : 1, ready ? 1 : 0, source.seeds == 0 && !ready ? 0 : 1,
                hd ? 1 : 0, compatibility,
                resolution.sortOrder, format.isNativelySupportedByAVPlayer ? 1 : 0,
                audio == "AAC" ? 1 : 0, quality.sortOrder, source.seeds ?? 0
            ]
        }
    }
}
