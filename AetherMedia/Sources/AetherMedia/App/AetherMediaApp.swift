import SwiftUI

@main
@MainActor
public struct AetherMediaApp: App {
    @UIApplicationDelegateAdaptor(PlayerOrientationDelegate.self) private var playerOrientationDelegate
    @AppStorage("appearance") private var appearance = "dark"

    public init() {
        UserDefaults.standard.register(defaults: ["autoplayNext": true])
        _ = NetworkConditions.shared
    }

    public var body: some Scene {
        WindowGroup {
            root
                .preferredColorScheme(appearance == "system" ? nil : (appearance == "light" ? .light : .dark))
        }
    }

    @ViewBuilder
    private var root: some View {
        #if DEBUG && targetEnvironment(simulator)
        if let profile = ProcessInfo.processInfo.environment["AETHERMEDIA_FLOW_PROFILE"].flatMap(UUID.init(uuidString:)) {
            PlaybackFlowFixture(profile: profile)
        } else if ProcessInfo.processInfo.environment["AETHERMEDIA_UNIT_TESTING"] == "1" {
            Color.clear
        } else {
            MainTabView()
        }
        #else
        MainTabView()
        #endif
    }
}
