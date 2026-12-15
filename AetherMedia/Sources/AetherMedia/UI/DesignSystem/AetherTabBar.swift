import SwiftUI

enum AetherTab: String {
    case home, movies, shows, search, library
}

/// All browsing stacks reach the same account and preferences sheet.
struct ProfileButton: View {
    @State private var settings = false
    var onDismiss: (() -> Void)? = nil

    var body: some View {
        Button { settings = true } label: {
            Image(systemName: "person.crop.circle")
                .font(.title2)
                .frame(width: 44, height: 44)
        }
        .accessibilityLabel("Profile and settings")
        .accessibilityIdentifier("profile-settings")
        .sheet(isPresented: $settings, onDismiss: onDismiss) {
            SettingsView().presentationDragIndicator(.visible)
        }
    }
}
