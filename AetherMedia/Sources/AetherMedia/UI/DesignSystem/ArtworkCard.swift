import SwiftUI
import ImageIO
import UIKit

/// Isolated public-artwork cache. Never shares cookies, credentials or responses
/// with the source resolver. ImageIO downsamples off the main actor before display.
actor ArtworkCache {
    static let shared = ArtworkCache()
    private let thumbnails = NSCache<NSString, UIImage>()
    private let responses = URLCache(memoryCapacity: 4 << 20, diskCapacity: 100 << 20, diskPath: "Artwork")
    private let session: URLSession
    private var generation = 0

    private init() {
        let config = URLSessionConfiguration.default
        config.urlCache = responses
        config.urlCredentialStorage = nil
        config.httpCookieStorage = nil
        config.httpMaximumConnectionsPerHost = 4
        config.timeoutIntervalForRequest = 12
        config.timeoutIntervalForResource = 20
        session = URLSession(configuration: config)
        thumbnails.totalCostLimit = 42 << 20
        thumbnails.countLimit = 80
    }

    func clear() {
        generation += 1
        thumbnails.removeAllObjects()
        responses.removeAllCachedResponses()
    }

    func image(_ url: URL, size: Int) async -> UIImage? {
        guard !Task.isCancelled, url.scheme?.lowercased() == "https" else { return nil }
        let key = "\(size)@\(url.absoluteString)" as NSString
        if let hit = thumbnails.object(forKey: key) { return hit }
        let initial = generation
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: size,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let (data, response) = try? await session.data(from: url),
              !Task.isCancelled, initial == generation,
              (response as? HTTPURLResponse)?.statusCode == 200, data.count <= 16 << 20,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let decoded = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let image = UIImage(cgImage: decoded)
        thumbnails.setObject(image, forKey: key, cost: decoded.bytesPerRow * decoded.height)
        return image
    }
}

struct CachedArtwork: View {
    let url: URL?
    var maxPixelSize = 600
    var contentMode: ContentMode = .fill
    var fallbackIcon: String? = nil
    @State private var image: UIImage?

    var body: some View {
        Color.clear.overlay {
            if let image {
                Image(uiImage: image).resizable().aspectRatio(contentMode: contentMode)
            } else if let fallbackIcon {
                Image(systemName: fallbackIcon).font(.title).foregroundStyle(.secondary)
            }
        }
        .clipped()
        .accessibilityHidden(true)
        .task(id: url) {
            image = nil
            guard let url else { return }
            let result = await ArtworkCache.shared.image(url, size: maxPixelSize)
            if !Task.isCancelled { image = result }
        }
    }
}

public enum ArtworkCardMode {
    case poster, backdrop, compactRow
}

public struct ArtworkCard: View {
    public let item: MediaItem
    public let mode: ArtworkCardMode
    public var progress: Double?
    public var subtitle: String?
    public var onSelect: () -> Void

    public init(item: MediaItem, mode: ArtworkCardMode = .poster, progress: Double? = nil,
                subtitle: String? = nil, onSelect: @escaping () -> Void) {
        self.item = item
        self.mode = mode
        self.progress = progress
        self.subtitle = subtitle
        self.onSelect = onSelect
    }

    public var body: some View {
        Button(action: onSelect) {
            switch mode {
            case .poster: poster
            case .backdrop: backdrop
            case .compactRow: compact
            }
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityLabel([item.title, item.type.rawValue, item.formattedYear, subtitle]
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", "))
        .accessibilityHint("View details")
    }

    private var poster: some View {
        VStack(alignment: .leading, spacing: 7) {
            thumbnail(item.posterURL, ratio: 2 / 3)
            Text(item.title).font(.footnote.weight(.semibold)).lineLimit(1)
        }
        .frame(idealWidth: 124, alignment: .leading)
    }

    private var backdrop: some View {
        VStack(alignment: .leading, spacing: 6) {
            thumbnail(item.backdropURL ?? item.posterURL, ratio: 16 / 9)
                .overlay(alignment: .bottomLeading) {
                    LinearGradient(colors: [.clear, .black.opacity(0.7)], startPoint: .center, endPoint: .bottom)
                    Image(systemName: "play.circle.fill")
                        .font(.title).foregroundStyle(.white).padding(12)
                    if let progress, progress > 0 {
                        ProgressView(value: min(progress, 1))
                            .tint(.cyan).background(.white.opacity(0.28))
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .frame(height: 126)
            Text(item.title).font(.subheadline.bold()).lineLimit(1)
            if let subtitle { Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
        }
        .frame(width: 224, alignment: .leading)
    }

    private var compact: some View {
        HStack(spacing: 12) {
            thumbnail(item.posterURL, ratio: 2 / 3).frame(width: 64)
            VStack(alignment: .leading, spacing: 4) {
                Text(item.title).font(.headline).lineLimit(2)
                Text(subtitle ?? item.overview).font(.footnote).lineLimit(2).foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
        }
    }

    private func thumbnail(_ url: URL?, ratio: CGFloat) -> some View {
        Rectangle().fill(.secondary.opacity(0.13))
            .aspectRatio(ratio, contentMode: .fit)
            .overlay { CachedArtwork(url: url, fallbackIcon: item.type.iconName) }
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(.primary.opacity(0.09)) }
    }
}
