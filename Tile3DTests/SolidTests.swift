import Foundation
import simd
import Testing
@testable import Tile3D

struct SolidTests {
    private let sheet = Sheet(name: "", width: 128, height: 128, tileSize: 16)
    private let brush = TileBrush(area: PixelRect(x: 2, y: 3, width: 1, height: 1))

    @Test(arguments: SolidKind.allCases) func shapesAreClosedAndFillTheirSize(_ kind: SolidKind) {
        let sizes: [SIMD3<Float>] = [.one, SIMD3(2, 1, 3), SIMD3(3, 3, 2), SIMD3(4, 2, 4), SIMD3(1, 4, 1), SIMD3(2.5, 1.5, 1)]
        let details = kind.detail.map { [$0.lowerBound, kind.standardDetail, kind.standardDetail + 1, min($0.upperBound, 12)] } ?? [1]
        for size in sizes {
            for turns in 0..<4 {
                for detail in details {
                    let solid = Solid(kind: kind, origin: SIMD3(10, 2, -5), size: size, detail: detail, turns: turns)
                    let mesh = solid.mesh(brush: brush, sheet: sheet, tileLength: 0.5), bounds = mesh.bounds!
                    let name = Comment(rawValue: "\(kind) \(size) detail \(detail) turns \(turns)")
                    #expect(mesh.isClosed, name)
                    #expect(mesh.volume > 0, name)
                    #expect(simd_distance(bounds.min, solid.origin) < 1e-3, name)
                    #expect(simd_distance(bounds.max, solid.origin + size * 0.5) < 1e-3, name)
                    // Nothing shows pixels of the tiles next to the chosen one.
                    #expect(mesh.staysInside(SIMD2(32, 48), SIMD2(48, 64)), name)
                }
            }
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
