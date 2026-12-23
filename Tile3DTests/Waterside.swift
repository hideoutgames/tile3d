import simd
@testable import Tile3D

/// A meadow with a pond, a fire and some plants. Nothing in it moves yet.
enum Waterside {
    static let water = PixelRect(x: 48, y: 0, width: 16, height: 16)
    static let fire = PixelRect(x: 112, y: 336, width: 16, height: 16)
    static let grass = PixelRect(x: 0, y: 192, width: 16, height: 16)
    static let reeds = PixelRect(x: 112, y: 304, width: 16, height: 16)

    /// The corners of a part of the sheet, from the lower left.
    static func uv(_ area: PixelRect) -> [SIMD2<Float>] {
        let (left, top, right, bottom) = (Float(area.x), Float(area.y), Float(area.maxX), Float(area.maxY))
        return [SIMD2(left, bottom), SIMD2(right, bottom), SIMD2(right, top), SIMD2(left, top)]
    }

    static func project() -> Project {
        var project = Project.tileSet()
        let sheet = project.sheets[0].id
        func tile(_ column: Int, _ row: Int) -> [SIMD2<Float>] { uv(PixelRect(x: column * 16, y: row * 16, width: 16, height: 16)) }
        for x in -4..<4 {
            for z in -4..<4 {
                let isWater = (-3..<1).contains(x) && (-2..<2).contains(z) && !(x == 0 && z == 1), place = SIMD3(Float(x), isWater ? -1.1 : -1, Float(z))
                project.layers[0].mesh.addBlock(at: place, size: 1, uv: { side in side == .top ? (isWater ? uv(water) : tile(0, 0)) : isWater ? tile(3, 1) : tile(0, 1) }, sheet: sheet)
            }
        }
        /// Two pictures that cross.
        func plant(_ area: PixelRect, _ x: Float, _ z: Float) {
            for (dx, dz) in [(Float(0.5), Float(0.5)), (0.5, -0.5)] {
                project.layers[0].mesh.setFace([SIMD3(x - dx, 0, z - dz), SIMD3(x + dx, 0, z + dz), SIMD3(x + dx, 1, z + dz), SIMD3(x - dx, 1, z - dz)], uv: uv(area), sheet: sheet)
            }
        }
        plant(fire, 2.5, 1.5)
        for (x, z) in [(Float(1.5), Float(-2.5)), (3.5, -0.5), (-3.5, 2.5), (-0.5, 3.5), (2.5, -3.5)] { plant(grass, x, z) }
        plant(reeds, -3.5, -0.5)
        plant(reeds, 0.5, 1.5)
        return project
    }
}
