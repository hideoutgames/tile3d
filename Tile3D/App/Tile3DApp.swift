import SwiftUI
import TipKit

@main
struct Tile3DApp: App {
    init() {
        HomeView.preparePictures()
        try? Tips.configure([.displayFrequency(.immediate)])
        // Kits can be large, so nothing of an import that never came to its end stays on the iPad.
        Task.detached(priority: .background) { _ = TemporaryFolder.home }
    }

    var body: some Scene {
        WindowGroup {
            // Files open in the window that is there. Without this, each of them would leave another hidden window behind.
            RootView().handlesExternalEvents(preferring: ["*"], allowing: ["*"])
        }
            .commands { EditorCommands() }
    }
}
