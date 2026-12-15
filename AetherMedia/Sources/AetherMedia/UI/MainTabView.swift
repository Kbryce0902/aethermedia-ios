import SwiftUI

@MainActor
public struct MainTabView: View {
    @State private var selected: AetherTab = .home

    public init() {}

    public var body: some View {
        TabView(selection: $selected) {
            HomeView()
                .tabItem { Label("Home", systemImage: "house.fill") }
                .tag(AetherTab.home)
            HomeView(section: .movie)
                .tabItem { Label("Movies", systemImage: "film.fill") }
                .tag(AetherTab.movies)
            HomeView(section: .tvShow)
                .tabItem { Label("TV Shows", systemImage: "tv.fill") }
                .tag(AetherTab.shows)
            SearchView()
                .tabItem { Label("Search", systemImage: "magnifyingglass") }
                .tag(AetherTab.search)
            LibraryView()
                .tabItem { Label("My Library", systemImage: "rectangle.stack.fill") }
                .tag(AetherTab.library)
        }
        .sensoryFeedback(.selection, trigger: selected)
    }
}
