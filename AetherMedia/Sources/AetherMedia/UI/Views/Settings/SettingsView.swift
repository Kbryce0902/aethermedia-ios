import SwiftUI

/// Settings Screen: Real-Debrid Account management, Provider Toggles, Playback preferences, and Cache controls
@MainActor
public struct SettingsView: View {
    @State private var userProfile: RDUser?
    @State private var isLoadingUser = false
    @State private var showingAuthSheet = false
    @State private var showingLogoutConfirmation = false
    @Environment(\.dismiss) private var dismiss
    @AppStorage("quality") private var quality = StreamingQuality.auto.rawValue
    @AppStorage("appearance") private var appearance = "dark"
    @AppStorage("autoplayNext") private var autoplay = true
    @AppStorage("autoSubtitles") private var subtitles = false
    @AppStorage("audioLanguage") private var audio = ""
    @AppStorage("subtitleLanguage") private var subtitleLanguage = ""
    @AppStorage("cellular") private var cellular = "auto"
    @State private var cleared = false
    
    @State private var isConnected = false
    @State private var accountError: String?
    
    private let debridClient: RealDebridClientProtocol
    private let providerManager: ProviderManager
    private let persistence: PersistenceServiceProtocol
    
    public init(
        debridClient: RealDebridClientProtocol = RealDebridClient.shared,
        providerManager: ProviderManager = .shared,
        persistence: PersistenceServiceProtocol = PersistenceService.shared
    ) {
        self.debridClient = debridClient
        self.providerManager = providerManager
        self.persistence = persistence
    }
    
    public var body: some View {
        NavigationStack {
            List {
                
                // MARK: - Real-Debrid Account Section
                Section(header: Text("Real-Debrid Connection")) {
                    if isConnected {
                        connectedAccountRow
                    } else {
                        disconnectedAccountRow
                    }
                }
                
                if let accountError {
                    Text(accountError).font(.footnote).foregroundStyle(.orange)
                }

                Section("Playback") {
                    Picker("Streaming quality", selection: $quality) {
                        ForEach(StreamingQuality.allCases, id: \.rawValue) { Text($0.rawValue).tag($0.rawValue) }
                    }
                    Picker("Cellular data", selection: $cellular) {
                        Text("Auto").tag("auto")
                        Text("Data Saver").tag("saver")
                        Text("Wi-Fi only").tag("wifi")
                    }
                    Toggle("Autoplay next episode", isOn: $autoplay)
                }
                Section("Languages") {
                    language("Audio", selection: $audio)
                    language("Subtitles", selection: $subtitleLanguage)
                    Toggle("Automatic subtitles", isOn: $subtitles)
                }
                Section("Personalization") {
                    Picker("Appearance", selection: $appearance) {
                        Text("System").tag("system")
                        Text("Dark").tag("dark")
                        Text("Light").tag("light")
                    }
                    NavigationLink("Watch History") { WatchHistoryView(persistence: persistence) }
                    Button(cleared ? "Search history cleared" : "Clear Search History") {
                        Task { await persistence.clearSearchHistory(); cleared = true }
                    }
                }
                Section {
                    NavigationLink("Advanced") { AdvancedSettings(manager: providerManager) }
                    LabeledContent("Aether", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
                }
            }
            .navigationTitle("Profile")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .task { await loadUserProfile() }
            .sheet(isPresented: $showingAuthSheet) {
                DeviceAuthorizationView(debridClient: debridClient) {
                    isConnected = debridClient.isAuthenticated
                    showingAuthSheet = false
                    Task { await loadUserProfile() }
                }
            }
            .confirmationDialog("Disconnect Real-Debrid?", isPresented: $showingLogoutConfirmation) {
                Button("Disconnect", role: .destructive) {
                    debridClient.logout()
                    userProfile = nil
                    isConnected = false
                    accountError = nil
                }
            }
        }
    }
    
    // MARK: - Connected Account Row
    
    private var connectedAccountRow: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Image(systemName: "checkmark.seal.fill")
                    .foregroundColor(.green)
                    .font(.title2)
                
                VStack(alignment: .leading, spacing: 2) {
                    Text(userProfile?.username ?? "Connected User")
                        .font(.headline)
                    
                    if let user = userProfile {
                        HStack(spacing: 6) {
                            Text(user.type.uppercased())
                                .font(.caption2.bold())
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(user.isPremium ? Color.green.opacity(0.2) : Color.orange.opacity(0.2))
                                .foregroundColor(user.isPremium ? .green : .orange)
                                .clipShape(RoundedRectangle(cornerRadius: 4))
                            
                            if let exp = user.expiration {
                                Text("Expires: \(exp.prefix(10))")
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                            }
                        }
                    }
                }
                
                Spacer()
            }
            
            HStack(spacing: 10) {
                Button("Re-authorize") {
                    showingAuthSheet = true
                }
                .font(.footnote.bold())
                
                Spacer()
                
                Button("Disconnect") {
                    showingLogoutConfirmation = true
                }
                .font(.footnote.bold())
                .foregroundColor(.red)
            }
            .buttonStyle(.borderless).padding(.top, 4)
        }
        .padding(.vertical, 6)
    }
    
    // MARK: - Disconnected Account Row
    
    private var disconnectedAccountRow: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("No Real-Debrid account connected. Connect to unlock high-speed cached streaming.")
                .font(.subheadline)
                .foregroundColor(.secondary)
            
            GlassButton(
                title: "Connect Real-Debrid Account",
                systemImage: "link.circle.fill",
                variant: .prominentPlay
            ) {
                showingAuthSheet = true
            }
            .padding(.vertical, 4)
        }
        .padding(.vertical, 6)
    }
    
    // MARK: - Helpers
    
    private func language(_ title: String, selection: Binding<String>) -> some View {
        Picker(title, selection: selection) {
            Text("Default").tag("")
            ForEach(["en","es","fr","de","it","pt","ja","ko","zh","hi"], id: \.self) { code in
                Text(Locale.current.localizedString(forLanguageCode: code)?.capitalized ?? code).tag(code)
            }
        }
    }

    private func loadUserProfile() async {
        isConnected = debridClient.isAuthenticated
        accountError = nil
        guard isConnected else { userProfile = nil; return }
        isLoadingUser = true
        defer { isLoadingUser = false }
        do { userProfile = try await debridClient.getUserProfile() }
        catch { if !Task.isCancelled { accountError = error.localizedDescription } }
        isConnected = debridClient.isAuthenticated
    }
}

/// Information view explaining container and codec support
struct FormatSupportView: View {
    var body: some View {
        List {
            Section(header: Text("Hardware-Decoded Formats (AVPlayer)")) {
                Text("• Video Containers: MP4, M4V, MOV, HLS (m3u8)")
                Text("• Prefer H.264 or HEVC; actual support depends on the device and stream profile.")
                Text("• Audio Codecs: AAC, MP3, Dolby Digital (AC3), Dolby Digital Plus (E-AC3)")
            }
            Section(header: Text("VideoLAN Extended Player")) {
                Text("• Bundled decoding for MKV, AVI, WebM, MPEG-TS, DTS and TrueHD. Actual stream support depends on the codec/profile.")
                Text("• Extended playback includes seeking, embedded audio tracks and subtitles. Native AVPlayer streams retain system PiP/AirPlay; extended playback currently uses the in-app video view.")
            }
        }
        .navigationTitle("Format Support")
    }
}

private struct WatchHistoryView: View {
    let persistence: PersistenceServiceProtocol
    @State private var items = [UserWatchProgress]()
    var body: some View {
        List {
            ForEach(items) { row in
                VStack(alignment: .leading, spacing: 5) {
                    Text(row.mediaTitle).font(.headline)
                    Text([row.episodeCode, row.isCompleted ? "Watched" : row.formattedRemainingTime]
                        .compactMap { $0 }.joined(separator: " · ")).foregroundStyle(.secondary)
                }
            }
            .onDelete { indices in
                let ids = indices.map { items[$0].id }
                Task {
                    for id in ids { await persistence.clearProgress(id: id) }
                    items = await persistence.loadWatchProgress()
                }
            }
        }
        .overlay { if items.isEmpty { ContentUnavailableView("No watch history", systemImage: "clock") } }
        .navigationTitle("Watch History")
        .toolbar { EditButton() }
        .task { items = await persistence.loadWatchProgress() }
    }
}

private struct AdvancedSettings: View {
    let manager: ProviderManager
    @State private var providers = [ProviderStatus]()
    @State private var cleared = false
    @AppStorage("manualSource") private var manual = false
    @AppStorage("ranking") private var ranking = "balanced"
    @AppStorage("preferredCodec") private var codec = ""
    @AppStorage("maxGB") private var maxGB = 0
    @AppStorage("playbackEngine") private var engine = "auto"
    var body: some View {
        Form {
            Section("Playback") {
                Toggle("Choose sources manually", isOn: $manual)
                Picker("Prioritize", selection: $ranking) {
                    Text("Balance").tag("balanced")
                    Text("Faster start").tag("startup")
                    Text("Picture quality").tag("quality")
                }
                Picker("Preferred codec", selection: $codec) {
                    Text("Auto").tag("")
                    ForEach(["H.264", "HEVC", "AV1"], id: \.self) { Text($0).tag($0) }
                }
                Picker("Maximum file size", selection: $maxGB) {
                    Text("No limit").tag(0)
                    ForEach([1,2,4,8,12,20,40,80], id: \.self) { Text("\($0) GB").tag($0) }
                }
                Picker("Player", selection: $engine) {
                    Text("Automatic").tag("auto")
                    Text("AVPlayer").tag("native")
                    Text("VideoLAN").tag("extended")
                }
                NavigationLink("Format Support") { FormatSupportView() }
            }
            Section {
                ForEach(providers) { provider in
                    Toggle(provider.displayName, isOn: Binding(get: { provider.isEnabled }, set: { enabled in
                        manager.setProviderEnabled(id: provider.id, enabled: enabled)
                        providers = manager.allProviders()
                    }))
                }
                NavigationLink("Red Light Services") { RedLightSettingsView() }
            } header: { Text("Providers") } footer: {
                Text("Searches send title information to enabled services. Automatic playback may add up to four matching sources to your connected account. Existing files are kept.")
            }
            Section {
                Button(cleared ? "Cache cleared" : "Clear Artwork & Metadata Cache") {
                    Task {
                        await ArtworkCache.shared.clear()
                        await StremioMetadataClient.shared.clearCache()
                        cleared = true
                    }
                }
                NavigationLink("Playback Diagnostics") { DiagnosticsView() }
            }
        }
        .navigationTitle("Advanced")
        .task { providers = manager.allProviders() }
    }
}

private struct DiagnosticsView: View {
    @State private var entries = [PlaybackDiagnostics]()
    var body: some View {
        List(entries) { entry in
            VStack(alignment: .leading) {
                Text(entry.message)
                Text(entry.time, style: .time).font(.caption).foregroundStyle(.secondary)
            }
        }
        .overlay { if entries.isEmpty { ContentUnavailableView("No events this session", systemImage: "waveform.path.ecg") } }
        .navigationTitle("Playback Diagnostics")
        .task { entries = await PlaybackLog.shared.entries }
        .toolbar { Button("Clear") { Task { await PlaybackLog.shared.clear(); entries = [] } } }
    }
}
