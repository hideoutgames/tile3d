import Foundation
import Testing
import simd
@testable import Tile3D

struct SolidGridTests {
    private let still = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)

    private func grid(_ boxes: [(low: SIMD3<Float>, high: SIMD3<Float>, rows: Int)]) -> SolidGrid {
        SolidGrid(boxes.map { Figure.box($0.low, $0.high, rows: $0.rows, sheet: UUID()) }, turnedBy: still)
    }

    @Test(arguments: [1, 2, 5]) func aBlockEndsWhereItsTilesEnd(rows: Int) {
        let grid = grid([(SIMD3(-2, 0, -2), SIMD3(2, 10, 2), rows)])
        #expect(grid.blockCount == rows && grid.pieceCount == 1)
        // Every row has four sides, and the lids belong to the first and the last one.
        #expect(Set(grid.blockOfFace[0]).count == rows)
        #expect(abs(grid.cells.reduce(0) { $0 + $1.volume } - 160 * pow(Figure.pixel, 3)) < 1e-4)
        #expect(grid.box == ModelShape.Box([SIMD3(-2, 0, -2) * Figure.pixel, SIMD3(2, 10, 2) * Figure.pixel]))
    }

    @Test func piecesThatOnlyTouchHoldLess() throws {
        let touching = grid([(SIMD3(-2, 0, -2), SIMD3(2, 4, 2), 1), (SIMD3(-2, 4, -2), SIMD3(2, 8, 2), 1)]), one = grid([(SIMD3(-2, 0, -2), SIMD3(2, 8, 2), 2)])
        #expect(touching.links.count == 1 && one.links.count == 1)
        #expect(try #require(touching.links.first).area < #require(one.links.first).area / 10)
        #expect(grid([(SIMD3(-2, 0, -2), SIMD3(2, 4, 2), 1), (SIMD3(-2, 5, -2), SIMD3(2, 8, 2), 1)]).links.isEmpty)
    }

    /// Looking at a model from another side does not fill it again.
    @Test func aTurnedGridIsTheOneOfATurnedModel() {
        let boxes: [(low: SIMD3<Float>, high: SIMD3<Float>, rows: Int)] = [(SIMD3(-3, 0, -1), SIMD3(3, 4, 5), 2), (SIMD3(1, 4, 0), SIMD3(2, 9, 1), 3)]
        let turned = grid(boxes).turned, meshes = boxes.map { Figure.box($0.low, $0.high, rows: $0.rows, sheet: UUID()) }
        let built = SolidGrid(meshes, turnedBy: Facing.front.next.turn.inverse, isLinked: false)
        func cells(_ grid: SolidGrid) -> Set<[Int]> {
            Set(grid.cells.map { cell in (0..<3).map { Int((cell.center[$0] / Figure.pixel * 100).rounded()) } + [Int(cell.ties), Int(cell.piece)] })
        }
        #expect(cells(turned) == cells(built) && turned.blockCount == built.blockCount)
        #expect(turned.cells.indices.allSatisfy { turned.cells(at: Int(turned.cells[$0].place)).contains($0) })
    }

    @Test func onlyAWidePlateIsAFloor() throws {
        let plate = (low: SIMD3<Float>(-9, 0, -9), high: SIMD3<Float>(9, 2, 9), rows: 1), body = (low: SIMD3<Float>(-3, 2, -2), high: SIMD3<Float>(3, 20, 2), rows: 3)
        #expect(try abs(#require(grid([plate, body]).floorTop()) - 2 * Figure.pixel) < 1e-4)
        #expect(grid([body]).floorTop() == nil)
        let shoes = [(low: SIMD3<Float>(1, 0, -6), high: SIMD3<Float>(8, 2, 8), rows: 1), (low: SIMD3<Float>(-8, 0, -6), high: SIMD3<Float>(-1, 2, 8), rows: 1)]
        #expect(grid(shoes + [body]).floorTop() == nil)
    }

    /// The leaves of a tree are often hundreds of sheets inside of each other.
    @Test func sheetsInsideOfEachOtherDoNotTakeForever() {
        var dice = Dice(3)
        let sheets = (0..<1500).map { _ -> Mesh in
            func place(_ reach: Int) -> SIMD3<Float> { SIMD3(Float(dice.roll(-reach...reach)), Float(dice.roll(-reach...reach)), Float(dice.roll(-reach...reach))) }
            let corner = place(8), a = place(16), b = place(16)
            return Mesh(vertices: [corner, corner + a, corner + a + b, corner + b].map { Vertex(position: $0 * Figure.pixel) }, faces: [Face(corners: SIMD4(0, 1, 2, 3), uv: .zero, sheet: UUID())])
        }
        let start = ContinuousClock.now, grid = SolidGrid(sheets, turnedBy: still)
        #expect(ContinuousClock.now - start < .seconds(2))
        #expect(grid.pieceCount == sheets.count && grid.blockOfFace.allSatisfy { $0[0] >= 0 })
    }
}
