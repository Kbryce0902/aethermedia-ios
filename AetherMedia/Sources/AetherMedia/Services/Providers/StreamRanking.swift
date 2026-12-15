import Foundation

enum StreamingQuality: String, CaseIterable, Sendable {
    case auto = "Auto", maximum = "Maximum Quality", uhd = "4K", fullHD = "Full HD", hd = "HD", saver = "Data Saver"
}

struct ViewingPolicy: Sendable {
    var quality: StreamingQuality = .auto
    var language = ""
    var subtitles = ""
    var preferSubtitles = false
    var codec = ""
    var maxGB = 0
    var ranking = "balanced"
    var lowData = false
    var bandwidthMbps: Double?
    var hardwareAV1 = false
    var runtimeMinutes: Int?

    init() {}
    init(defaults: UserDefaults, runtime: Int?) {
        quality = StreamingQuality(rawValue: defaults.string(forKey: "quality") ?? "") ?? .auto
        language = defaults.string(forKey: "audioLanguage") ?? ""
        subtitles = defaults.string(forKey: "subtitleLanguage") ?? ""
        preferSubtitles = defaults.bool(forKey: "autoSubtitles")
        codec = defaults.string(forKey: "preferredCodec") ?? ""
        ranking = defaults.string(forKey: "ranking") ?? "balanced"
        maxGB = defaults.integer(forKey: "maxGB")
        runtimeMinutes = runtime
    }

    func permits(size: Int64?) -> Bool {
        guard let size else { return true }
        return size > 0 && (maxGB <= 0 || Double(size) <= Double(maxGB) * 1_073_741_824)
    }
}

extension SourceStream {
    // A cloud file ID and a provider's zero-based file index are different namespaces.
    var identity: String {
        if let cloudTorrentId { return "cloud:\(cloudTorrentId):\(fileIndex ?? -1)" }
        if let hash = infoHash { return "torrent:\(hash.uppercased()):\(fileIndex ?? -1)" }
        return directURL?.absoluteString ?? id
    }
    var attemptKey: String {
        // An automatic session targets exactly one title and episode. A failed pack
        // should not be resubmitted via a second index with a different file hint.
        if cloudTorrentId == nil, let hash = infoHash { return hash.uppercased() }
        return identity
    }
}

struct RankedSource: Sendable {
    let stream: SourceStream
    let score: Int
}

struct StreamRanking: Sendable {
    let item: MediaItem
    let episode: Episode?
    let policy: ViewingPolicy

    private static let bad: Set<String> = [
        "cam","camrip","hdcam","hdts","telesync","telecine","tsrip","workprint","screener","dvdscr","sample",
        "trailer","extras","incomplete","corrupt","corrupted","password","unavailablefile","partfile"
    ]
    private static let languages: [String: Set<String>] = [
        "en":["english","eng"], "fr":["french","fra","fre"], "es":["spanish","spa","castellano"],
        "de":["german","deu","ger"], "it":["italian","ita"], "pt":["portuguese","por"],
        "ja":["japanese","jpn"], "ko":["korean","kor"], "hi":["hindi","hin"], "zh":["chinese","zho","chi"]
    ]
    private static let unwanted = Set(["exe","dmg","rar","zip","7z","iso","img","part","tmp","torrent","jpg","srt","txt","html","pdf","mp3","flac"])
    private static func words(_ text: String) -> [String] {
        text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    func acceptable(_ source: SourceStream) -> Bool {
        guard policy.permits(size: source.sizeBytes), source.title.count <= 4096,
              (source.originalFileName?.count ?? 0) <= 2048 else { return false }
        let name = source.originalFileName.map { ($0 as NSString).lastPathComponent }
            ?? String(source.title.split(separator: "\n").first ?? "")
        let ext = (name as NSString).pathExtension.lowercased()
        let label = source.title + " " + name + " " + (source.mediaHints ?? "")
        let tokens = Set(Self.words(label))
        guard !Self.unwanted.contains(ext), !Self.unwanted.contains(source.directURL?.pathExtension.lowercased() ?? ""),
              tokens.isDisjoint(with: Self.bad), !tokens.contains("360p"), !tokens.contains("240p"),
              !(tokens.contains("ts") && ext != "ts"),
              !(tokens.contains("dubbed") || tokens.contains("dub")) || tokens.contains("multi") || tokens.contains("dual")
                || !tokens.isDisjoint(with: Self.languages[policy.language] ?? []) else { return false }
        if item.type == .cloudTorrent || item.type == .directStream { return true }
        let candidate = source.id.hasPrefix("native.redlight:archive:") ? source.title : name
        guard RedLightReleaseMatcher.matches(candidate, item: item, episode: episode, identityBound: true, allowPacks: source.magnetURL != nil) else { return false }
        if let episode {
            guard (source.targetSeason ?? episode.seasonNumber) == episode.seasonNumber,
                  (source.targetEpisode ?? episode.episodeNumber) == episode.episodeNumber else { return false }
            if !EpisodeReleaseMatcher.hasExactEpisode(name, episode: episode) {
                // Only allow a pack when the resolver will search its files by episode.
                guard source.targetEpisode != nil, source.fileIndex == nil, source.originalFileName == nil else { return false }
            }
        } else {
            let title = Self.words(item.title), release = Self.words(name)
            // Reject a prefix collision such as "Dune" versus "Dune Part Two".
            if release.starts(with: title), let next = release.dropFirst(title.count).first {
                if let n = Int(next), n < 100 { return false }
                if ["part","chapter","ii","iii","iv","v","vi","vii","viii","ix","x","returns","sequel"].contains(next) { return false }
                if let year = item.releaseYear, let supplied = release.dropFirst(title.count).compactMap(Int.init).first(where: { (1900...2099).contains($0) }),
                   supplied != year { return false }
            }
        }
        return true
    }

    func validatesFile(_ file: String, source: SourceStream) -> Bool {
        let basename = (file as NSString).lastPathComponent
        let tokens = Set(Self.words(basename))
        guard tokens.isDisjoint(with: Self.bad), !Self.unwanted.contains((basename as NSString).pathExtension.lowercased()) else { return false }
        if let episode {
            return EpisodeReleaseMatcher.hasExactEpisode(basename, episode: episode)
        }
        if item.type != .movie || source.magnetURL == nil { return true }
        if source.id.hasPrefix("native.redlight:archive:") { return basename == source.originalFileName }
        return RedLightReleaseMatcher.matches(basename, item: item, episode: nil, identityBound: true, allowPacks: false)
    }

    func score(_ source: SourceStream, ready: Set<String>, latency: Double) -> Int {
        let label = source.title + " " + (source.originalFileName ?? "") + " " + (source.mediaHints ?? "")
        let tokens = Set(Self.words(label))
        let tier = source.resolution.sortOrder / 100
        let preset: StreamingQuality = policy.lowData ? .saver : policy.quality
        let target: Int
        switch preset {
        case .auto: target = (policy.bandwidthMbps ?? 18) >= 32 ? 4 : ((policy.bandwidthMbps ?? 18) < 9 ? 2 : 3)
        case .maximum, .uhd: target = 4
        case .fullHD: target = 3
        case .hd: target = 2
        case .saver: target = 1
        }
        let cached = source.isRealDebridCached
        let likely = source.infoHash.map { ready.contains($0.uppercased()) } == true
        let quick = policy.ranking == "startup" ? 2 : 1
        let fidelity = policy.ranking == "quality" || preset == .maximum ? 2 : 1
        var score = (cached ? 170 : (source.directURL != nil ? 105 : (likely ? 100 : 0))) * quick
        score -= Int(min(10, max(0, latency)) * 4) * quick
        score += (tier == 0 ? -85 : -abs(tier - target) * 52) * fidelity
        score += (source.quality.sortOrder / 25) * fidelity
        if let seeds = source.seeds, !cached && !likely {
            score += seeds <= 0 ? -45 : Int(min(24, log2(Double(seeds) + 1) * 4))
        }
        if let size = source.sizeBytes {
            let minutes = max(1, policy.runtimeMinutes ?? (episode == nil ? 110 : 44))
            let bitrate = Double(size) * 8 / (Double(minutes) * 60 * 1_000_000)
            if preset == .saver { score -= Int(min(170, bitrate * 9)) }
            else { score += Int(min(16, bitrate)) * fidelity }
            if preset == .auto || preset == .saver, bitrate > (policy.bandwidthMbps ?? 22) * 0.78 {
                score -= Int(min(195, bitrate * 7))
            }
        }
        if let codec = source.codec {
            if codec == policy.codec { score += 35 }
            if codec == "AV1" && !policy.hardwareAV1 { score -= 80 }
            if codec == "HEVC" && (policy.lowData || tier == 4) { score += 9 }
        }
        if let audio = source.audioCodec {
            score += audio.contains("Atmos") || audio.contains("5.1") ? 12 : 5
        }
        if let lang = Self.languages[policy.language], !tokens.isDisjoint(with: lang) { score += 55 }
        if policy.preferSubtitles && !tokens.isDisjoint(with: ["subs","sub","subtitles","multisub","subbed"]) {
            score += tokens.isDisjoint(with: Self.languages[policy.subtitles] ?? []) ? 7 : 20
        }
        let ext = ((source.originalFileName ?? source.title) as NSString).pathExtension.lowercased()
        if ["mp4","m4v","mov","m3u8"].contains(ext) { score += 9 * quick }
        return score
    }

    func sorted(_ candidates: [(SourceStream, Double)], ready: Set<String> = []) -> [SourceStream] {
        var unique: [String: RankedSource] = [:]
        for (source, latency) in candidates {
            let points = score(source, ready: ready, latency: latency)
            if let prior = unique[source.attemptKey], prior.score > points ||
                (prior.score == points && prior.stream.id <= source.id) { continue }
            unique[source.attemptKey] = RankedSource(stream: source, score: points)
        }
        return unique.values.sorted { $0.score == $1.score ? $0.stream.id < $1.stream.id : $0.score > $1.score }.map(\.stream)
    }
}

extension Array where Element == SourceStream {
    /// Stable partition. Keep ranking within each group. Never mark an
    /// uninspected episode in a downloaded pack as a verified ready file.
    func prioritizingCloud(_ ready: Set<String>) -> [SourceStream] {
        var preferred: [SourceStream] = [], others: [SourceStream] = []
        for source in self {
            if source.isRealDebridCached || source.directURL != nil ||
                source.infoHash.map({ ready.contains($0.uppercased()) }) == true {
                preferred.append(source)
            } else { others.append(source) }
        }
        return preferred + others
    }
}
