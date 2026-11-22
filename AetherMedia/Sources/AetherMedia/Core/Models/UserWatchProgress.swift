import Foundation

/// Records playback position and completion for Continue Watching & resumption
public struct UserWatchProgress: Identifiable, Codable, Sendable, Equatable {
    public var id: String { mediaItemId + (episodeId.map { "_\($0)" } ?? "") }
    public let mediaItemId: String
    public let mediaTitle: String
    public let mediaType: MediaType
    public let posterURL: URL?
    public let backdropURL: URL?
    public let episodeId: String?
    public let episodeCode: String?
    public let episodeTitle: String?
    public var positionSeconds: Double
    public var durationSeconds: Double
    public var lastWatchedDate: Date
    public var isCompleted: Bool
    public var lastCompletedDate: Date?
    public let episode: Episode?
    
    public init(
        mediaItemId: String,
        mediaTitle: String,
        mediaType: MediaType,
        posterURL: URL? = nil,
        backdropURL: URL? = nil,
        episodeId: String? = nil,
        episodeCode: String? = nil,
        episodeTitle: String? = nil,
        positionSeconds: Double,
        durationSeconds: Double,
        lastWatchedDate: Date = Date(),
        isCompleted: Bool = false,
        lastCompletedDate: Date? = nil,
        episode: Episode? = nil
    ) {
        self.mediaItemId = mediaItemId
        self.mediaTitle = mediaTitle
        self.mediaType = mediaType
        self.posterURL = posterURL
        self.backdropURL = backdropURL
        self.episodeId = episodeId
        self.episodeCode = episodeCode
        self.episodeTitle = episodeTitle
        self.positionSeconds = positionSeconds
        self.durationSeconds = durationSeconds
        self.lastWatchedDate = lastWatchedDate
        self.isCompleted = isCompleted
        self.lastCompletedDate = lastCompletedDate
        self.episode = episode
    }
    
    public var progressFraction: Double {
        guard positionSeconds.isFinite, durationSeconds.isFinite, durationSeconds > 0 else { return 0 }
        return min(max(positionSeconds / durationSeconds, 0), 1.0)
    }
    
    public var shouldResume: Bool {
        !isCompleted && positionSeconds.isFinite && positionSeconds > 0
    }

    public var hasBeenWatched: Bool { isCompleted || lastCompletedDate != nil }
    
    public var formattedRemainingTime: String {
        let seconds = durationSeconds - positionSeconds
        guard seconds.isFinite, seconds > 0, seconds < Double(Int.max) else { return "" }
        let remaining = Int(seconds)
        if remaining < 60 { return "\(remaining)s left" }
        let mins = (remaining % 3600) / 60
        let hours = remaining / 3600
        if hours > 0 {
            return "\(hours)h \(mins)m left"
        }
        return "\(mins)m left"
    }

    /// Older records stored the episode identifier and S/E code, without the episode object.
    var savedEpisode: Episode? {
        if let episode { return episode }
        guard let episodeId, let episodeCode else { return nil }
        let parts = episodeCode.uppercased().split(separator: "E")
        guard parts.count == 2, parts[0].hasPrefix("S"),
              let season = Int(parts[0].dropFirst()), let number = Int(parts[1]) else { return nil }
        return Episode(id: episodeId, seasonNumber: season, episodeNumber: number, title: episodeTitle ?? "Episode \(number)")
    }
}
