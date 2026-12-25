import SwiftUI
import simd

/// Pixels that become an object of their own.
nonisolated extension Sheet {
    /// Some pixels with a thickness, standing on the floor in the middle of the world. After `turns` quarter turns to the left the front looks
    /// there, and forward without any.
    func standing(_ area: PixelRect, only mask: PixelMask? = nil, depth: Int, turns: Int = 0, pixelsPerUnit: Int) -> Mesh {
        let shape = silhouette(of: area, only: mask), pixel = 1 / Float(pixelsPerUnit)
        guard let first = shape.points.first else { return Mesh() }
        let low = shape.points.reduce(first, simd_min), high = shape.points.reduce(first, simd_max), middle = ((low.x + high.x) / 2).rounded(.down)
        let flat = shape.flat(of: id, on: PicturePlane(origin: SIMD3(-middle, high.y, -Float(depth / 2)) * pixel, right: .right * pixel, down: -.up * pixel))
        var body = flat.thickened(Array(flat.faces.indices)) { $0 * Float(depth) * pixel }
        body.turn(turns)
        return body
    }
}

nonisolated extension Mesh {
    /// Quarter turns to the left around the middle of the world. Done by hand, they keep every coordinate exact.
    mutating func turn(_ quarters: Int) {
        updateVertices(vertices.indices) { _, vertex in for _ in 0..<quarters { vertex.position = SIMD3(vertex.position.z, vertex.position.y, -vertex.position.x) } }
    }
}

nonisolated extension BlockSide {
    /// How many quarter turns to the left bring the front of something to an upright side.
    var turnsFromFront: Int { [.front, .right, .back, .left].firstIndex(of: self) ?? 0 }
}

nonisolated extension OrbitCamera {
    /// The upright side of things that the viewer sees best.
    var side: BlockSide { BlockSide(facing: SIMD3(sin(yaw), 0, cos(yaw))) }
}

nonisolated extension Project {
    /// A scene with nothing but a sprite.
    init(sprite mesh: Mesh, on sheets: [Sheet], pixelsPerUnit: Int) {
        self.init(layers: [ModelLayer(name: String(localized: "Layer 1"), mesh: mesh)], sheets: sheets, palette: [])
        self.pixelsPerUnit = pixelsPerUnit
    }
}

extension PixelController {
    /// Makes an object out of the selected pixels, or out of the tile in focus. It stands in the middle of the view, or beside what is there, and
    /// Model mode goes on with it.
    func makeSolid() {
        guard let sheet, let area = selection?.bounds ?? focus.map(sheet.workArea(ofTile:)) else { return }
        // Only the first picture of a moving tile moves on a model.
        let way = focus.map(sheet.wayHome(fromTile:)) ?? .zero, scale = editor.project.pixelsPerUnit
        let mesh = sheet.standing(
            area.moved(by: way).intersection(sheet.bounds), only: selection?.moved(x: way.x, y: way.y), depth: editor.modeling.options(for: .sprite).detail,
            turns: editor.camera.side.turnsFromFront, pixelsPerUnit: scale)
        guard !mesh.isEmpty else { return editor.notice = selection == nil ? .emptyTile : Editor.Notice(text: "The selection is empty", symbol: "square.dashed") }
        editor.place(Project(sprite: mesh, on: [sheet], pixelsPerUnit: scale), name: String(localized: "Sprite"))
    }
}

extension Editor.Notice {
    /// Clear pixels alone have no shape.
    static var emptyTile: Editor.Notice { Editor.Notice(text: "This tile is empty", symbol: "square.dashed") }
}

/// Makes an object out of whatever is chosen in Pixel mode.
struct MakeSolidButton: View {
    let pixels: PixelController

    var body: some View { Button("Make 3D", systemImage: Symbols.makeSolid) { pixels.makeSolid() } }
}
