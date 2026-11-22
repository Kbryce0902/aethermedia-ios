import Foundation

/// Matches one episode marker without accepting a different episode or a range.
enum EpisodeReleaseMatcher {
    static func hasExactEpisode(_ title: String, episode: Episode) -> Bool {
        let season = episode.seasonNumber, ep = episode.episodeNumber
        let pattern = "(?i)(?:^|[^a-z0-9])(?:s0*\(season)e0*\(ep)|0*\(season)x0*\(ep))(?![0-9eE]|[-_][eE]?[0-9]{1,3}(?![0-9pP]))"
        return title.range(of: pattern, options: .regularExpression) != nil
    }
}
