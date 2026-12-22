import SwiftUI

@main
struct Tile3DApp: App {
    var body: some Scene {
        DocumentGroup { (document: ProjectDocument) in
            EditorView(document: document)
        } makeDocument: { _, _ in
            ProjectDocument()
        }
        DocumentGroupLaunchScene("Tile3D") {
            NewDocumentButton("New Model")
        } background: {
            Color(uiColor: .secondarySystemBackground)
        }
    }
}
