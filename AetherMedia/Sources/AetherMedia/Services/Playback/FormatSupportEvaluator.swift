import Foundation

public struct MediaFormatAssessment: Sendable {
    public let container: String
    public let videoCodec: String
    public let audioCodec: String
    public let isNativelySupportedByAVPlayer: Bool
    public let recommendedPlayer: PlayerEngineType
    public let notes: String
}
public enum PlayerEngineType: String, Sendable {
    case avPlayer = "Native AVPlayer"
    case unsupported = "Unsupported archive"
    case vlcKit = "VideoLAN Extended Player"
}
public final class FormatSupportEvaluator: Sendable {
    public static let shared = FormatSupportEvaluator()
    private static let native: Set<String> = ["mp4", "m4v", "mov", "m3u8"]
    private static let extended: Set<String> = ["mkv", "avi", "webm", "wmv", "flv", "ts", "m2ts", "mpeg", "mpg", "ogv"]
    private static let archives: Set<String> = ["iso", "rar", "zip", "7z"]
    static let videoExtensions = native.union(extended).subtracting(["m3u8"])

    public init() {}
    public func evaluate(filename: String, codec: String?, audioCodec: String?) -> MediaFormatAssessment {
        assessment(container: Self.fileExtension(filename), codec: codec, audioCodec: audioCodec)
    }

    public func evaluate(stream: PlayableStream) -> MediaFormatAssessment {
        let name = Self.fileExtension(stream.filename)
        let url = stream.streamURL.pathExtension.lowercased()
        let hint = Self.fileExtension(stream.originalSource?.originalFileName ?? "")
        let known = Self.native.union(Self.extended).union(Self.archives)
        let mime = stream.mimeType?.split(separator: ";").first?.trimmingCharacters(in: .whitespaces).lowercased()
        let detected: String
        switch mime {
        case "video/x-matroska", "video/matroska": detected = "mkv"
        case "video/webm": detected = "webm"
        case "application/vnd.apple.mpegurl", "application/x-mpegurl": detected = "m3u8"
        default: detected = [name, url, hint].first(where: known.contains) ?? name
        }
        return assessment(container: detected, codec: stream.originalSource?.codec, audioCodec: stream.originalSource?.audioCodec)
    }

    private static func fileExtension(_ filename: String) -> String {
        (filename as NSString).pathExtension.lowercased()
    }

    private func assessment(container ext: String, codec: String?, audioCodec: String?) -> MediaFormatAssessment {
        let video = codec?.uppercased() ?? "UNKNOWN"
        let audio = audioCodec?.uppercased() ?? "UNKNOWN"
        let archive = Self.archives.contains(ext)
        let extended = Self.extended.contains(ext)
            || audio.contains("DTS") || audio.contains("TRUEHD") || video.contains("XVID") || video.contains("DIVX")
        let knownNative = Self.native.contains(ext) && !extended && !archive
            && ["H.264", "H264", "AVC", "HEVC", "H.265", "H265"].contains(video)
        return MediaFormatAssessment(container: ext.uppercased(), videoCodec: video, audioCodec: audio,
                                     isNativelySupportedByAVPlayer: knownNative, recommendedPlayer: archive ? .unsupported : (extended ? .vlcKit : .avPlayer),
                                     notes: archive ? "Select an extracted video file rather than an archive or disc image."
                                        : extended ? "Plays with the bundled VideoLAN decoder."
                                        : "AVPlayer will check this stream at playback time; codec profile and device support can vary.")
    }
}
