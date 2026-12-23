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
    @Test func first() async throws {
        try await ViewPicture.save("references-first", size: CGSize(width: 340, height: 160), FirstReference(references: try await editor(nil, []).references) { _ in })
    }
    /// A picture that has to come from far away keeps a place for itself.
    @Test func waiting() async throws {
        let editor = try await cards(.model)
        try await save("references-waiting", editor, size: landscape, wait: .seconds(3)) {
            try await Task.sleep(for: .seconds(1))
            editor.references.add([{
                try? await Task.sleep(for: .seconds(20))
                return nil
            }])
        }
    }
    /// The button for pasting comes from the system, and only shows its colors with a picture on the clipboard.
    @Test func paste() async throws {
        let old = UIPasteboard.general.items, references = try await editor(nil, []).references!
        UIPasteboard.general.image = UIImage(systemName: "star")
        defer { UIPasteboard.general.items = old }
        for (name, style) in [("light", UIUserInterfaceStyle.light), ("dark", .dark)] {
            try await ViewPicture.save("references-paste-\(name)", size: CGSize(width: 340, height: 160), style: style, wait: .seconds(1.5), FirstReference(references: references) { _ in })
        }
    }
    @Test func dark() async throws { try await save("references-dark", cards(.animate, selects: true), size: portrait, style: .dark) }

    /// More pictures in the scene than its panel has room for.
    @Test func many() async throws {
        let layers = CanvasSettings.shared.showsLayers
        CanvasSettings.shared.showsLayers = true
        defer { CanvasSettings.shared.showsLayers = layers }
        for count in [1, 5] {
            let editor = try await editor(.hero, Array(repeating: ["Mushroom.png", "Sketch.png"], count: 3).flatMap(\.self).suffix(count))
            for index in editor.document.references.indices {
                editor.document.references[index].stand = PictureStand(foot: SIMD3(Float(index) * 4 - 6, 0, -4), size: SIMD2(3, 4))
            }
            try await save("references-many-\(count)", editor, size: landscape, wait: .seconds(3))
        }
    }

    /// A picture that was placed in an empty scene, and the same one behind a finished model.
    @Test func standing() async throws {
        let layers = CanvasSettings.shared.showsLayers
        CanvasSettings.shared.showsLayers = true
        defer { CanvasSettings.shared.showsLayers = layers }
        let empty = try await editor(nil, ["Sketch.png"]), id = empty.document.references[0].id
        try await save("references-placed", empty, size: landscape, wait: .seconds(3)) {
            try await Task.sleep(for: .seconds(1))
            empty.references.placeInScene(id)
        }
        let turned = try await editor(nil, ["Sketch.png"])
        try await save("references-turned", turned, size: landscape, wait: .seconds(3)) {
            try await Task.sleep(for: .seconds(1))
            turned.references.placeInScene(turned.document.references[0].id)
            try await Task.sleep(for: .milliseconds(500))
            (turned.camera.yaw, turned.camera.pitch) = (0.7, 0.45)
        }
        let tower = try await editor(.tower, ["Sketch.png", "Sketch.png"])
        try await save("references-behind", tower, size: landscape, wait: .seconds(4)) {
            for (yaw, reference) in zip([Float(0), .pi / 2], tower.document.references) {
                try await Task.sleep(for: .milliseconds(700))
                (tower.camera.yaw, tower.camera.pitch) = (yaw, 0.2)
                tower.references.placeInScene(reference.id)
            }
            try await Task.sleep(for: .milliseconds(500))
            _ = tower.references.putAway()
            tower.withCameraAnimation { ($0.yaw, $0.pitch) = (0.7, 0.4) }
        }
        let flat = try await editor(.cottage, ["Sketch.png"])
        try await save("references-flat", flat, size: mini, style: .dark, wait: .seconds(3)) {
            try await Task.sleep(for: .seconds(1))
            flat.camera.pitch = 1.4
            flat.references.placeInScene(flat.document.references[0].id)
            try await Task.sleep(for: .milliseconds(500))
            flat.withCameraAnimation { ($0.yaw, $0.pitch) = (0.5, 0.7) }
        }
    }
}
