import SwiftUI
import Testing
@testable import Tile3D

/// Pictures of everything that people see of moving tiles, for looking at it closely. See `ViewPicture`.
@MainActor
@Suite(.serialized, .enabled(if: ViewPicture.folder != nil))
struct MovingTileViews {
    /// Controllers do not keep their editor alive.
    private static var editors: [Editor] = []

    private func editor(_ project: Project = .tileSet()) -> Editor {
        let editor = Editor(document: ProjectDocument(project: project))
        Self.editors.append(editor)
        return editor
    }

    private func gallery(_ name: String, _ area: PixelRect, of project: Project = .tileSet(), style: UIUserInterfaceStyle = .light, _ choose: (TileMotionTrial) -> Void = { _ in }) async throws {
        let editor = editor(project)
        let trial = try #require(TileMotionTrial(editor, area: area))
        choose(trial)
        try await ViewPicture.save(name, size: CGSize(width: 372, height: (trial.row.isEmpty ? 300 : 400) + (CanvasSettings.shared.movesTiles ? 0 : 60)), style: style, TileMotionGallery(trial: trial) {})
        trial.finish()
    }

    private func tile(_ column: Int, _ row: Int, _ width: Int = 1, _ height: Int = 1) -> PixelRect {
        PixelRect(x: column * 16, y: row * 16, width: width * 16, height: height * 16)
    }

    @Test func galleries() async throws {
        try await gallery("gallery-water", tile(3, 0)) { $0.choose(.ready(.flow)) }
        try await gallery("gallery-still", tile(3, 0))
        try await gallery("gallery-fire", tile(7, 21), style: .dark) { $0.choose(.ready(.flicker)) }
        try await gallery("gallery-plain", PixelRect(x: 0, y: 32, width: 16, height: 16), of: .starter()) { $0.choose(.ready(.ripple)) }
        try await gallery("gallery-banner", tile(1, 20, 1, 2)) { $0.choose(.ready(.sway)) }
        try await gallery("gallery-row", tile(0, 24, 3, 1)) { $0.choose(.turns) }
        // With tiles that rest, the gallery has the switch that lets them go on.
        let settings = CanvasSettings.shared, before = settings.movesTiles
        defer { settings.movesTiles = before }
        settings.movesTiles = false
        try await gallery("gallery-resting", tile(6, 4)) { $0.choose(.ready(.sway)) }
    }

    /// Projects to open in the simulator, one in which nothing moves yet and one with everything.
    @Test func scenes() throws {
        var project = Waterside.project()
        for name in ["Moving Pond", "Moving Pond 2"] {
            let url = URL(filePath: ViewPicture.folder!).appending(path: "\(name).tile3d")
            try ProjectPackage.write(project).write(to: url, options: .atomic, originalContentsURL: nil)
            project.animate(Waterside.water, onSheet: 0, with: .flow)
            project.animate(Waterside.fire, onSheet: 0, with: .flicker)
            project.animate(Waterside.grass, onSheet: 0, with: .sway)
            project.animate(Waterside.reeds, onSheet: 0, with: .sway)
            project.animate(tile(3, 1), onSheet: 0, with: .flow)
        }
    }

    @Test func panel() async throws {
        let editor = editor()
        editor.change { $0.animate(tile(3, 0), onSheet: 0, with: .flow) }
        editor.change { $0.animate(tile(0, 12), onSheet: 0, with: .sway) }
        editor.modeling.brush.area = PixelRect(x: 3, y: 0, width: 1, height: 1)
        try await ViewPicture.save("panel", size: CGSize(width: 310, height: 520), TilePanel(editor: editor, modeling: editor.modeling, maxHeight: 400).padding(18))
    }

    @Test func strip() async throws {
        let editor = editor()
        editor.mode = .pixel
        editor.change { $0.animate(tile(7, 21), onSheet: 0, with: .flicker) }
        editor.pixels.focus(on: PixelPoint(x: 7, y: 21))
        editor.pixels.tool = .pencil
        try await ViewPicture.save("strip", size: CGSize(width: 760, height: 190), PixelBar(editor: editor, pixels: editor.pixels).frame(maxHeight: .infinity, alignment: .bottom).padding(18))
        editor.pixels.show(picture: 3)
        try await ViewPicture.save("strip-dark", size: CGSize(width: 760, height: 190), style: .dark, PixelBar(editor: editor, pixels: editor.pixels).frame(maxHeight: .infinity, alignment: .bottom).padding(18))
    }
}
