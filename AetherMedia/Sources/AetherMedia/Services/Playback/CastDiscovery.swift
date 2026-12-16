import Combine
import Foundation
import VLCKit

/// VideoLAN discovers Cast devices over Bonjour. Its renderer can remux or
/// transcode media, rather than requiring the receiver to fetch the source URL.
@MainActor
final class CastDiscovery: NSObject, ObservableObject, VLCRendererDiscovererDelegate {
    struct Destination: Identifiable {
        let item: VLCRendererItem
        var id: ObjectIdentifier { ObjectIdentifier(item) }
        var name: String { item.name }
    }
    @Published private(set) var destinations: [Destination] = []
    @Published private(set) var message: String?
    @Published private(set) var isSearching = false
    private var discoverer: VLCRendererDiscoverer?

    func start() {
        guard discoverer == nil else { return }
        message = nil
        #if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.environment["AETHERMEDIA_FLOW_PROFILE"] != nil {
            message = "Local Cast devices require a real Wi-Fi network."
            return
        }
        #endif
        let descriptions = VLCRendererDiscoverer.list() ?? []
        let local = descriptions.first { description in
            let name = description.name.lowercased()
            return name.contains("bonjour") || name.contains("mdns")
        }
        guard let local, let discovery = VLCRendererDiscoverer(name: local.name) else {
            message = "Cast discovery is unavailable on this device."
            return
        }
        discoverer = discovery
        discovery.delegate = self
        guard discovery.start() else {
            discovery.delegate = nil
            discoverer = nil
            message = "Cast discovery could not start. Check Local Network permission in Settings."
            return
        }
        isSearching = true
    }

    nonisolated func rendererDiscovererItemAdded(_ rendererDiscoverer: VLCRendererDiscoverer, item: VLCRendererItem) {
        Task { @MainActor [weak self] in
            guard let self, self.discoverer === rendererDiscoverer,
                  item.type.lowercased() == "chromecast", (item.flags & 2) != 0,
                  !self.destinations.contains(where: { $0.item === item }) else { return }
            self.destinations.append(Destination(item: item))
            self.destinations.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            self.isSearching = false
        }
    }

    nonisolated func rendererDiscovererItemDeleted(_ rendererDiscoverer: VLCRendererDiscoverer, item: VLCRendererItem) {
        Task { @MainActor [weak self] in
            guard let self, self.discoverer === rendererDiscoverer else { return }
            self.destinations.removeAll { $0.item === item }
            self.isSearching = self.destinations.isEmpty
        }
    }

    func stop() {
        discoverer?.delegate = nil
        discoverer?.stop()
        discoverer = nil
        destinations = []
        isSearching = false
    }
}
