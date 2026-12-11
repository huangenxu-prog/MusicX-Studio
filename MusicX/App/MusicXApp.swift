import SwiftUI

@main
struct MusicXApp: App {
    var body: some Scene {
        WindowGroup {
            YouTubeStandaloneView()
                .preferredColorScheme(.light)
        }
    }
}
