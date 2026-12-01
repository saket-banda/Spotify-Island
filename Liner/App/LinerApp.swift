import SwiftUI

@main
struct LinerApp: App {
    @State private var spotify = SpotifyController()

    var body: some Scene {
        MenuBarExtra {
            MenuBarView(spotify: spotify)
        } label: {
            MenuBarLabel(spotify: spotify)
        }
        .menuBarExtraStyle(.window)
    }
}
