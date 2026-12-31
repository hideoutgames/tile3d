import SwiftUI
import simd

// MARK: The shape

/// The chosen tiles as a shape, with some thickness.
extension ModelingController {
    /// A sprite stands in the middle of the cell that was touched and looks at the viewer. On a wall it hangs with its back to it.
    func sprite(at footing: Footing, _ camera: OrbitCamera) -> Solid {
        let options = options(for: .sprite), pixel = 1 / Float(editor.activeSheet?.plainTileSize ?? 16), depth = Float(options.detail) * pixel
        let wall = footing.wall.flatMap { $0.axis == 1 ? nil : $0 }, turns = ((wall ?? camera.side).turnsFromFront + (wall == nil ? options.turns : 0)) % 4
        var solid = Solid(kind: .sprite, origin: .zero, size: SIMD3(Float(brush.columns), Float(brush.rows), depth), detail: options.detail, turns: turns)
        if solid.depthAxis == 0 { solid.size = SIMD3(solid.size.z, solid.size.y, solid.size.x) }
        var corner = Self.corner(ofSpriteIn: footing.cell, brush, turns: turns, depth: depth, pixel: pixel)
        if let wall {
            let place = (footing.place[wall.axis] * 1024).rounded() / 1024
            corner[wall.axis] = wall.isPositive ? place : place - depth
            corner.y = max(footing.cell.y - Float((brush.rows - 1) / 2), min(footing.cell.y, 0))
        } else {
            // Few pictures reach down to the last row of their tile.
            corner.y = footing.base - (editor.activeSheet?.body(of: brush, depth: depth).bounds?.min.y ?? 0)
        }
        solid.origin = corner * tileLength
        return solid
    }

    /// The corner with the lowest coordinates of a sprite that stands in the middle of a cell, on whole pixels.
    private static func corner(ofSpriteIn cell: SIMD3<Float>, _ brush: TileBrush, turns: Int, depth: Float, pixel: Float) -> SIMD3<Float> {
        var corner = cell
        corner[turns % 2 == 0 ? 0 : 2] -= Float((brush.columns - 1) / 2)
        corner[turns % 2 == 0 ? 2 : 0] += ((1 - depth) / 2 / pixel).rounded(.down) * pixel
        return corner
    }

    /// Turns the sprite that was just placed in its cell. The next ones look away from the viewer just as far.
    func turnSprite() {
        var options = options(for: .sprite)
        options.turns = (options.turns + 3) % 4
        solidOptions[.sprite] = options
        guard var draft, draft.solid.kind == .sprite else { return }
        let solid = draft.solid, brush = draft.shape.brush, length = draft.tileLength, middle = solid.origin / length + solid.size / 2, turns = (solid.turns + 3) % 4
        var cell = grid.tile(middle)
        cell[2 - solid.depthAxis] = grid.line(solid.origin[2 - solid.depthAxis] / length) + Float((brush.columns - 1) / 2)
        var corner = Self.corner(ofSpriteIn: cell, brush, turns: turns, depth: solid.size[solid.depthAxis], pixel: 1 / Float(draft.shape.tileSize)) * length
        corner.y = solid.origin.y
        draft.shape.change { next in
            (next.origin, next.turns) = (corner, turns)
            (next.size.x, next.size.z) = (solid.size.z, solid.size.x)
        }
        adjust(to: draft)
    }
}

nonisolated extension Solid {
    /// The axis along which a sprite is thin.
    var depthAxis: Int { turns % 2 == 0 ? 2 : 0 }

    /// Lets a sprite grow at its front, and leaves its back where it is.
    mutating func setDepth(_ pixels: Int, tileSize: Int, tileLength: Float) {
        let depth = Float(pixels) / Float(tileSize)
        if turns > 1 { origin[depthAxis] -= (depth - size[depthAxis]) * tileLength }
        (detail, size[depthAxis]) = (pixels, depth)
    }
}

extension Footing {
    /// The same surface at another place.
    func moved(to place: SIMD3<Float>) -> Footing {
        var result = self
        for axis in 0..<3 where axis != drawn.axis { (result.place[axis], result.cell[axis]) = (place[axis], grid.tile(place + 1e-3)[axis]) }
        return result
    }
}

// MARK: Selected tiles

extension ModelingController {
    /// How thick sprites become, in space.
    var spriteDepth: Float { Float(options(for: .sprite).detail) / Float(editor.project.pixelsPerUnit) }

    private var sheets: [Sheet] { editor.project.sheets }

    /// Whether some selected tile has clear pixels that could be cut away.
    var canTrim: Bool {
        // While a finger moves something, nobody opens a menu, and this would be asked for with every step.
        guard !isDrawing, let mesh = editor.activeLayer?.mesh, !editsCollision else { return false }
        var seen: Set<TileArea> = []
        return selection.faces.contains { index in
            guard index < mesh.faces.count, case let look = TileArea(mesh.faces[index]), seen.insert(look).inserted, let sheet = editor.project.sheet(look.sheet) else { return false }
            return sheet.solidParts(of: look.area, least: 1).contains(0)
        }
    }

    /// Whether the selection consists of pictures that were cut out.
    var takesCutouts: Bool {
        guard let mesh = editor.activeLayer?.mesh, !selection.faces.isEmpty else { return false }
        return mesh.cutouts(among: selection.faces, on: sheets).count == selection.faces.count
    }

    /// Gives the selected tiles some thickness. Their front stays selected, so it can be pulled from there.
    func makeSolid() {
        guard canEdit(then: { self.makeSolid() }) else { return }
        replaceTiles(StepName("Make Solid", Symbols.makeSolid)) { $0.makeSolid($1, depth: spriteDepth, on: sheets, following: $2) }
    }

    /// Leaves out the clear pixels of the selected tiles.
    func trimToShape() {
        guard canEdit(then: { self.trimToShape() }) else { return }
        replaceTiles(StepName("Trim to Shape", "scissors")) { $0.trim($1, on: sheets, following: $2) }
    }

    /// Does something with the selected tiles on all sides of the mirror, and goes on with what has become of those on this side.
    private func replaceTiles(_ name: StepName, _ change: (inout Mesh, Set<Int>, Set<Int>) -> Set<Int>) {
        guard !selection.faces.isEmpty else { return }
        let tiles = everywhere.faces, own = selection.faces
        inOneStep(name) {
            var made: Set<Int> = []
            editor.changeMesh { made = change(&$0, tiles, own) }
            // Whoever has a whole part in hand keeps all of it.
            selection = ModelSelection(faces: takesParts ? editor.activeLayer?.mesh.connected(to: made) ?? made : made)
        }
    }
}
