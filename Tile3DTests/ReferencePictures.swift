import SwiftUI
import Testing
import simd
@testable import Tile3D

/// Pictures of the whole editor with pictures to build from. They only exist when TILE3D_PICTURES names a folder, and need another one,
/// TILE3D_REFERENCES, with something to show.
@MainActor
@Suite(.serialized, .enabled(if: ViewPicture.folder != nil && ProcessInfo.processInfo.environment["TILE3D_REFERENCES"] != nil))
struct ReferencePictures {
    private static var editors: [Editor] = []
    private let landscape = CGSize(width: 1210, height: 834), portrait = CGSize(width: 834, height: 1210), mini = CGSize(width: 744, height: 1133)

    private func editor(_ scene: StarterScene?, _ names: [String]) async throws -> Editor {
        let editor = Editor(document: ProjectDocument(project: try scene.map { try #require($0.open()) } ?? .starter()))
        Self.editors.append(editor)
        let folder = URL(filePath: ProcessInfo.processInfo.environment["TILE3D_REFERENCES"]!)
        for name in names {
            let (reference, _) = try #require(await Reference.make(from: Data(contentsOf: folder.appending(path: name))))
            editor.document.references.append(reference)
        }
        return editor
    }

    /// `script` runs while the editor is on screen.
    private func save(
        _ name: String, _ editor: Editor, size: CGSize, style: UIUserInterfaceStyle = .light, wait: Duration = .seconds(2), script: @escaping () async throws -> Void = {}
    ) async throws {
        try await ViewPicture.save(name, size: size, style: style, wait: wait, NavigationStack {
            EditorView(editor: editor, share: URL(filePath: "/Tower.tile3d")) {}.task { try? await script() }
        })
    }

    /// One editor for each picture, because views that have left may still listen to an old one.
    private func cards(_ mode: EditorMode, selects: Bool = false) async throws -> Editor {
        let editor = try await editor(.hero, ["Sketch.png", "Mushroom.png"])
        (editor.document.references[1].place, editor.document.references[1].size) = (SIMD2(0, 1), 0.2)
        editor.mode = mode
        if selects { editor.references.selection = editor.document.references[0].id }
        return editor
    }

    @Test func model() async throws { try await save("references-model", cards(.model, selects: true), size: landscape) }
    @Test func pixel() async throws { try await save("references-pixel", cards(.pixel), size: landscape) }
    /// Going through all modes and back, with cards that have to make way for other panels every time.
    @Test func modes() async throws {
        let editor = try await cards(.model, selects: true)
        try await save("references-modes", editor, size: landscape, wait: .seconds(8)) {
            for mode in EditorMode.allCases + [.pixel, .model, .pixel, .rig, .animate, .model] {
                editor.mode = mode
                try await Task.sleep(for: .milliseconds(500))
            }
        }
    }
    @Test func dark() async throws { try await save("references-dark", cards(.animate, selects: true), size: portrait, style: .dark) }
}
