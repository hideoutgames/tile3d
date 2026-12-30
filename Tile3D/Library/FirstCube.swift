import Foundation
import simd

/// New projects begin with a cube in the middle, so that there is something to work on right away.
nonisolated extension Project {
    /// Two tiles in every direction.
    private static let cubeSize: Float = 2

    /// The same project with the cube in its layer, which is a shape like any other that somebody places.
    func withFirstCube(of tile: PixelPoint? = nil) -> Project {
        var project = self
        if let sheet = sheets.first { project.addFirstCube(on: sheet, of: tile) }
        return project
    }

    mutating func addFirstCube(on sheet: Sheet, of tile: PixelPoint? = nil) {
        let cube = firstCube(on: sheet, of: tile ?? sheet.tileForCube)
        (layers[0].shape, layers[0].mesh) = (cube, cube.mesh(on: sheet))
        updateObject(activeObjectID) { $0.rename(String(localized: "Box")) }
    }

    private func firstCube(on sheet: Sheet, of tile: PixelPoint) -> LayerShape {
        let length = tileLength(of: sheet), half = Self.cubeSize / 2 * length
        let cube = Solid(kind: .box, origin: SIMD3(-half, 0, -half), size: SIMD3(repeating: Self.cubeSize), detail: 1)
        return LayerShape(cube, brush: TileBrush(area: PixelRect(x: tile.x, y: tile.y, width: 1, height: 1)), sheet: sheet, tileLength: length)
    }

    /// The tile that the cube shows. Nil as soon as there is anything else, or somebody has worked on the cube.
    var firstCubeTile: PixelPoint? {
        guard objects.count == 1, layers.count == 1, !hasRig, let shape = layers[0].shape, let sheet = sheet(shape.sheet) else { return nil }
        let tile = PixelPoint(x: shape.brush.area.x, y: shape.brush.area.y)
        return shape == firstCube(on: sheet, of: tile) ? tile : nil
    }
}

nonisolated extension Sheet {
    /// The first tile that nobody can look through, and that is not so dark that the sides of a cube look the same. In pictures without
    /// any, it is the one that comes closest.
    var tileForCube: PixelPoint {
        let image = composite
        var best = PixelPoint(x: 0, y: 0), most = 0
        for row in 0..<rows {
            for column in 0..<columns {
                let area = PixelRect(x: column * tileSize, y: row * tileSize, width: min(tileSize, width), height: min(tileSize, height))
                var light = 0
                for y in area.y..<area.maxY {
                    for x in area.x..<area.maxX {
                        let color = image[x, y]
                        // A see-through pixel is worse than a black one.
                        if color.a == 255 { light += 100 + min(Int(color.r) * 3 + Int(color.g) * 6 + Int(color.b), 900) }
                    }
                }
                // A dark outline or round corners do no harm.
                if light > 900 * area.width * area.height { return PixelPoint(x: column, y: row) }
                if light > most { (best, most) = (PixelPoint(x: column, y: row), light) }
            }
        }
        return best
    }
}
