import Foundation
import simd
@testable import Tile3D

/// A castle out of Kenney's stones, for the pictures in the README and as a model with several sheets. One block is one tile.
enum Castle {
    private enum Stone: Int { case stone, sand, marble, rock }

    /// A tile of a sheet, counted from the top left.
    private struct Tile {
        var column: Int
        var row: Int

        init(_ column: Int, _ row: Int) { (self.column, self.row) = (column, row) }

        var uv: [SIMD2<Float>] {
            let x = Float(column) * 18, y = Float(row) * 18
            return [SIMD2(x, y + 18), SIMD2(x + 18, y + 18), SIMD2(x + 18, y), SIMD2(x, y)]
        }
    }

    private static let plain = Tile(0, 1), worn = Tile(1, 1), bricks = Tile(7, 1), course = Tile(8, 1), ring = Tile(3, 1), studs = Tile(4, 1), window = Tile(6, 1)

    static func project() -> Project {
        var project = Project.blocks(), dice = Dice(7)
        let sheets = project.sheets.map(\.id)

        func layer(_ name: String, _ build: (inout Mesh) -> Void) -> ModelLayer {
            var layer = ModelLayer(name: name)
            build(&layer.mesh)
            return layer
        }
        func box(_ mesh: inout Mesh, _ x: Float, _ y: Float, _ z: Float, _ count: SIMD3<Int>, _ stone: Stone, _ tile: (BlockSide, SIMD2<Int>) -> Tile) {
            mesh.addBlocks(at: SIMD3(x, y, z), count: count, size: 1, uv: { tile($0, $1).uv }, sheet: sheets[stone.rawValue])
        }
        /// Mostly plain, with something else here and there.
        func wall(_ side: BlockSide, _ place: SIMD2<Int>) -> Tile {
            if side == .top || side == .bottom { return plain }
            return [plain, plain, worn, bricks, course, plain, worn][dice.roll(0...6)]
        }
        /// The large slabs are three tiles wide.
        func slab(_ row: Int) -> (BlockSide, SIMD2<Int>) -> Tile { { _, place in Tile(place.x % 3, row + 2 - place.y % 3) } }
        func battlements(_ mesh: inout Mesh, _ x: Float, _ y: Float, _ z: Float, _ width: Int, _ depth: Int, _ stone: Stone) {
            for i in 0..<width { for k in 0..<depth where (i == 0 || k == 0 || i == width - 1 || k == depth - 1) && (i + k) % 2 == 0 {
                box(&mesh, x + Float(i), y, z + Float(k), .one, stone) { side, _ in side == .top ? ring : plain }
            } }
        }
        func pyramid(_ mesh: inout Mesh, _ x: Float, _ y: Float, _ z: Float, _ size: Float, _ height: Float, _ stone: Stone) {
            let tip = SIMD3(x + size / 2, y + height, z + size / 2), low = [SIMD3(x, y, z + size), SIMD3(x + size, y, z + size), SIMD3(x + size, y, z), SIMD3(x, y, z)]
            for side in 0..<4 {
                mesh.setFace([low[side], low[(side + 1) % 4], tip], uv: [SIMD2(0, 162), SIMD2(54, 162), SIMD2(27, 108)], sheet: sheets[stone.rawValue])
            }
            mesh.setFace(low.reversed(), uv: Tile(0, 1).uv, sheet: sheets[stone.rawValue])
        }

        let ground = layer("Ground") { mesh in
            box(&mesh, -7.5, -1, -6, SIMD3(15, 1, 12), .sand) { side, place in side == .top ? slab(place.x / 3 % 2 == place.y / 3 % 2 ? 3 : 6)(side, place) : Tile(1, 2) }
            box(&mesh, -1, -1, 6, SIMD3(2, 1, 2), .sand) { side, place in side == .top ? Tile(3, 2) : Tile(1, 2) }
        }
        let keep = layer("Keep") { mesh in
            box(&mesh, -2.5, 0, -4.5, SIMD3(5, 7, 5), .stone) { side, place in
                side != .top && place.y == 4 && place.x % 2 == 1 ? window : wall(side, place)
            }
            battlements(&mesh, -2.5, 7, -4.5, 5, 5, .stone)
        }
        let walls = layer("Walls") { mesh in
            for x in [Float(-6), 1] { box(&mesh, x, 0, 3.5, SIMD3(5, 3, 1), .stone, wall) }
            box(&mesh, -1, 2, 3.5, SIMD3(2, 1, 1), .stone) { side, _ in side == .front ? studs : plain }
            for x in [Float(-6.5), 5.5] { box(&mesh, x, 0, -4, SIMD3(1, 3, 7), .stone, wall) }
            box(&mesh, -6, 0, -5, SIMD3(12, 3, 1), .stone, wall)
            for i in stride(from: Float(-4), through: 3, by: 2) { box(&mesh, i, 3, 3.5, .one, .stone) { side, _ in side == .top ? ring : plain } }
        }
        let towers = layer("Towers") { mesh in
            for x in [Float(-7.5), 4.5] { for z in [Float(-6), 3] {
                box(&mesh, x, 0, z, SIMD3(3, 5, 3), .marble) { side, place in side != .top && place == SIMD2(1, 3) ? window : wall(side, place) }
            } }
        }
        let roofs = layer("Roofs") { mesh in
            for x in [Float(-7.5), 4.5] { for z in [Float(-6), 3] { pyramid(&mesh, x - 0.5, 5, z - 0.5, 4, 3.5, .rock) } }
        }
        project.layers = [roofs, towers, keep, walls, ground]
        project.objects[0].name = "Castle"
        return project
    }

    /// The windows shine, which shows at night.
    static func lit() -> Project {
        var project = project()
        for index in project.sheets.indices { project.sheets[index].setGlow(255, of: PixelMask(PixelRect(x: 112, y: 22, width: 10, height: 10))) }
        return project
    }
}
