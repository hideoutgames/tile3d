import SwiftUI
import TipKit

@main
struct Tile3DApp: App {
    init() {
        try? Tips.configure([.displayFrequency(.immediate)])
    }

    var body: some Scene {
        WindowGroup { RootView() }
            .commands { EditorCommands() }
    }
}
