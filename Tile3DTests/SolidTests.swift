import Foundation
import simd
import Testing
@testable import Tile3D

struct SolidTests {
    private let sheet = Sheet(name: "", width: 128, height: 128, tileSize: 16)
    private let brush = TileBrush(area: PixelRect(x: 2, y: 3, width: 1, height: 1))

    /// A sprite is as large as what is painted, see `SpriteTests`.
    @Test(arguments: SolidKind.allCases.filter { $0 != .sprite }) func shapesAreClosedAndFillTheirSize(_ kind: SolidKind) {
        let sizes: [SIMD3<Float>] = [.one, SIMD3(2, 1, 3), SIMD3(3, 3, 2), SIMD3(4, 2, 4), SIMD3(1, 4, 1), SIMD3(2.5, 1.5, 1)]
        let details = kind.detail.map { [$0.lowerBound, kind.standardDetail, kind.standardDetail + 1, min($0.upperBound, 12)] } ?? [1]
        let isFlat = [.plane, .wall, .cross].contains(kind)
        for var size in sizes {
            if kind == .plane { size.y = 0 }
            if kind == .wall { size.z = 0 }
            // Turned while it stands, and lying on every side.
            for (turns, facing) in (0..<4).map({ ($0, BlockSide.top) }) + BlockSide.allCases.map({ (0, $0) }) {
                for detail in details {
                    let size = facing.lying(turns % 2 == 0 ? size : SIMD3(size.z, size.y, size.x))
                    let solid = Solid(kind: kind, origin: SIMD3(10, 2, -5), size: size, detail: detail, turns: turns, facing: facing)
                    let mesh = solid.mesh(brush: brush, sheet: sheet, tileLength: 0.5), bounds = mesh.bounds!
                    let name = Comment(rawValue: "\(kind) \(size) detail \(detail) turns \(turns) facing \(facing)")
                    #expect(isFlat || mesh.isClosed, name)
                    #expect(isFlat || mesh.volume > 0, name)
                    #expect(simd_distance(bounds.min, solid.origin) < 1e-3, name)
                    #expect(simd_distance(bounds.max, solid.origin + size * 0.5) < 1e-3, name)
                    // Nothing shows pixels of the tiles next to the chosen one.
                    #expect(mesh.staysInside(SIMD2(32, 48), SIMD2(48, 64)), name)
                }
            }
        }
    }

    @Test func picturesStayUprightOnWalls() {
        for side in [BlockSide.front, .back, .left, .right] {
            let mesh = Solid(kind: .plane, origin: .zero, size: side.lying(SIMD3(1, 0, 1)), detail: 1, facing: side)
                .mesh(brush: brush, sheet: sheet, tileLength: 1)
            #expect(simd_distance(mesh.normal(of: 0), side.direction) < 1e-5)
            var upright = mesh
            upright.setTexture(of: 0, sheet: sheet.id) { SIMD2(32 + $0.x * 16, 64 - $0.y * 16) }
            #expect(upright.faces == mesh.faces)
        }
    }

    @Test func rampsRiseTheWayTheyAreTurned() {
        for (turns, high) in [(0, SIMD3<Float>(0, 0, -1)), (1, SIMD3(-1, 0, 0)), (2, SIMD3(0, 0, 1)), (3, SIMD3(1, 0, 0))] {
            let mesh = Solid(kind: .ramp, origin: .zero, size: .one, detail: 1, turns: turns).mesh(brush: brush, sheet: sheet, tileLength: 1)
            let slope = mesh.faces { _, normal in normal.y > 0.1 && normal.y < 0.9 }.first!
            #expect(dot(mesh.normal(of: slope), high) < -0.5)
        }
    }

    @Test func roundShapesHaveNoSeam() {
        let mesh = Solid(kind: .cylinder, origin: .zero, size: .one, detail: 8).mesh(brush: brush, sheet: sheet, tileLength: 1)
        let sides = mesh.faces { _, normal in abs(normal.y) < 0.1 }
        #expect(sides.count == 8)
        // Four tiles go around, so each side shows half of one.
        for side in sides {
            let area = mesh.faces[side].uvBounds
            #expect(abs(area.max.x - area.min.x - 8) < 0.01)
        }
    }
}
