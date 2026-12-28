import Foundation
import simd
import Testing
@testable import Tile3D

/// Points that are taken out of a surface, which closes again without them.
struct DissolvingTests {
    private static let sheet = UUID()

    private func tile(_ column: Int) -> [SIMD2<Float>] {
        let left = Float(column * 16)
        return [SIMD2(left, 16), SIMD2(left + 16, 16), SIMD2(left + 16, 0), SIMD2(left, 0)]
    }

    private func box(_ count: SIMD3<Int>) -> Mesh {
        var mesh = Mesh()
        mesh.addBlocks(at: .zero, count: count, size: 1, uv: { _, _ in tile(0) }, sheet: Self.sheet)
        return mesh
    }

    /// Every side of a tile meets another tile that runs the other way.
    private func isClosed(_ mesh: Mesh) -> Bool {
        var sides: [SIMD2<Int>: Int] = [:]
        for face in mesh.faces { for (index, corner) in face.indices.enumerated() { sides[SIMD2(corner, face.indices[(index + 1) % face.count]), default: 0] += 1 } }
        return sides.allSatisfy { sides[SIMD2($0.key.y, $0.key.x)] == $0.value }
    }

    /// What a face looks like, wherever its list of corners begins.
    private func look(_ mesh: Mesh, _ face: Int) -> Set<[Float]> {
        Set((0..<mesh.faces[face].count).map { corner in
            let place = mesh.position(mesh.faces[face][corner]), uv = mesh.faces[face].uv(at: corner)
            return [place.x, place.y, place.z, uv.x, uv.y].map { ($0 * 256).rounded() / 256 + 0 }
        })
    }

    /// The band around a present: down the lid, back below it, and down the box. Without the points in between, it runs straight from the lid to the floor.
    @Test(arguments: [false, true]) func theBandOfAPresentStaysInOnePiece(isReversed: Bool) throws {
        let rows: [[SIMD3<Float>]] = [SIMD2<Float>(4, 1.2), SIMD2(3, 1.2), SIMD2(3, 1), SIMD2(0, 1)].map { [SIMD3(0, $0.x, $0.y), SIMD3(0.5, $0.x, $0.y)] }
        var mesh = Mesh()
        for row in 0..<3 {
            let corners = [rows[row + 1][0], rows[row + 1][1], rows[row][1], rows[row][0]]
            mesh.setFace(isReversed ? corners.reversed() : corners, uv: isReversed ? tile(row).reversed() : tile(row), sheet: Self.sheet)
        }
        mesh.dissolve(Set(rows[2].map { mesh.vertex(at: $0)! }))
        #expect(mesh.faces.count == 2 && mesh.vertices.count == 6)
        let long = try #require(mesh.faces.indices.first { mesh.center(of: $0).y < 2.9 })
        #expect(Set(mesh.faces[long].indices) == Set((rows[1] + rows[3]).map { mesh.vertex(at: $0)! }))
        // It shows the whole picture of the longer piece.
        #expect(mesh.faces[long].uvBounds == (SIMD2(32, 0), SIMD2(48, 16)) && mesh.faces[long].shownArea == 256)
        // The end of the band has nothing to connect to, so its last tile goes.
        mesh.dissolve(Set(rows[3].map { mesh.vertex(at: $0)! }))
        #expect(mesh.faces.count == 1 && mesh.bounds?.min.y == 3)
    }

    /// A cut that went around a block is gone without a trace.
    @Test(arguments: [0.5, 0.3] as [Float], [true, false]) func cutsDisappear(share: Float, takesEdges: Bool) throws {
        let block = box(SIMD3(1, 1, 1))
        for (face, corner) in [(0, 0), (0, 1), (2, 0), (4, 1)] {
            var mesh = block
            let edges = mesh.apply(mesh.cut(face: face, corner: corner, at: share, isLoop: true, edges: EdgeTable(mesh)))
            #expect(mesh.faces.count == 10)
            let points = mesh.points(onlyOn: edges)
            #expect(points.count == 4 && points == Set(edges.flatMap { [$0.a, $0.b] }))
            // One edge of it is still needed by the others.
            #expect(mesh.points(onlyOn: [edges.first!]).isEmpty)
            mesh.dissolve(takesEdges ? points : Set(mesh.vertices.indices.filter { block.vertex(at: mesh.position($0)) == nil }))
            #expect(mesh.faces.count == 6 && mesh.vertices.count == 8)
            #expect(Set(mesh.faces.indices.map { look(mesh, $0) }) == Set(block.faces.indices.map { look(block, $0) }), "\(face) \(corner)")
        }
    }

    /// Nothing but the corners of a block has a shape that needs them.
    @Test func onlyCornersChangeTheShape() throws {
        let block = box(SIMD3(2, 2, 2))
        for point in block.vertices.indices {
            var mesh = block
            mesh.dissolve([point])
            let place = block.position(point), isCorner = (0..<3).allSatisfy { place[$0] == 0 || place[$0] == 2 }
            #expect(isClosed(mesh) && mesh.vertices.count == block.vertices.count - 1 && mesh.vertex(at: place) == nil)
            #expect(abs(mesh.volume - (isCorner ? 8 - 1 / 6.0 : 8)) < 1e-4, "\(place)")
            // Tiles that did not touch it are the same, and none of the others is turned over.
            let near = Set(block.faces(using: [point]).map { look(block, $0) }), rest = Set(block.faces.indices.map { look(block, $0) }).subtracting(near)
            #expect(Set(mesh.faces.indices.map { look(mesh, $0) }).isSuperset(of: rest))
            #expect(mesh.faces.indices.allSatisfy { dot(mesh.normal(of: $0), mesh.center(of: $0) - SIMD3(1, 1, 1)) > 0 && mesh.faces[$0].shownArea > 1 }, "\(place)")
        }
    }

    /// Without its upper front edge, a block is a ramp.
    @Test func aBlockBecomesARamp() throws {
        var mesh = box(SIMD3(1, 1, 1))
        mesh.dissolve(Set([SIMD3<Float>(0, 1, 1), SIMD3(1, 1, 1)].map { mesh.vertex(at: $0)! }))
        #expect(isClosed(mesh) && abs(mesh.volume - 0.5) < 1e-5 && mesh.faces.map(\.count).sorted() == [3, 3, 4, 4, 4])
        let ramp = try #require(mesh.faces.indices.first { mesh.normal(of: $0).y > 0.1 })
        #expect(mesh.faces[ramp].count == 4 && mesh.faces[ramp].shownArea == 256)
    }

    /// Whatever goes, there is never a hole, and what was not selected stays.
    @Test func surfacesStayClosed() {
        var random = SeededGenerator(seed: 7)
        for round in 0..<300 {
            var mesh = box(SIMD3(.random(in: 1...4, using: &random), .random(in: 1...4, using: &random), .random(in: 1...4, using: &random)))
            if round % 2 == 1 { mesh.updateVertices(mesh.vertices.indices) { _, vertex in vertex.position += SIMD3<Float>.random(in: -0.25...0.25, using: &random) } }
            let old = mesh, share = [0.03, 0.15, 0.4][round % 3], points = Set(mesh.vertices.indices.filter { _ in Double.random(in: 0..<1, using: &random) < share })
            mesh.dissolve(points)
            #expect(isClosed(mesh), "round \(round)")
            #expect(points.allSatisfy { mesh.vertex(at: old.position($0)) == nil }, "round \(round)")
            #expect(mesh.faces.allSatisfy { Set($0.indices).count == $0.count && $0.shownArea > 0.01 }, "round \(round)")
            // Only a few points can lose all of their neighbors.
            if share < 0.1 { #expect(mesh.vertices.count == old.vertices.count - points.count, "round \(round)") }
        }
    }

    /// Everything selected is everything gone, and large parts of something do not take long either.
    @Test func nothingIsLeftOfAll() {
        let block = box(SIMD3(20, 20, 20))
        var mesh = block, start = ContinuousClock.now
        mesh.dissolve(Set(mesh.vertices.indices))
        #expect(mesh.isEmpty && mesh.vertices.isEmpty && ContinuousClock.now - start < .seconds(1))
        (mesh, start) = (block, .now)
        mesh.dissolve(Set(mesh.vertices.indices.filter { mesh.position($0).y > 9.5 }))
        let time = ContinuousClock.now - start
        print("SPEED \(block.vertices.count / 2) points in \(time)")
        #expect(isClosed(mesh) && time < .seconds(3) && mesh.bounds?.max.y == 9)
        // A plane that shows both sides stays one.
        var sheet = Mesh()
        for x in 0..<3 {
            for z in 0..<3 {
                let corners = [SIMD3<Float>(0, 0, 1), SIMD3(1, 0, 1), SIMD3(1, 0, 0), SIMD3(0, 0, 0)].map { $0 + SIMD3(Float(x), 0, Float(z)) }
                sheet.append(Mesh(vertices: corners.map { Vertex(position: $0) }, faces: [Face(corners: SIMD4(0, 1, 2, 3), uv: .zero, sheet: Self.sheet), Face(corners: SIMD4(3, 2, 1, 0), uv: .zero, sheet: Self.sheet)]))
            }
        }
        sheet.weld()
        sheet.dissolve([sheet.vertex(at: SIMD3(1, 0, 1))!, sheet.vertex(at: SIMD3(1, 0, 3))!])
        func area(isUp: Bool) -> Float {
            sheet.faces.indices.filter { (sheet.normal(of: $0).y > 0) == isUp }.reduce(0) { sum, face in
                sheet.faces[face].triangles.reduce(sum) { $0 + simd_length(cross(sheet.position(sheet.faces[face][$1.1]) - sheet.position(sheet.faces[face][$1.0]), sheet.position(sheet.faces[face][$1.2]) - sheet.position(sheet.faces[face][$1.0]))) / 2 }
            }
        }
        #expect(abs(area(isUp: true) - 9) < 1e-4 && abs(area(isUp: false) - 9) < 1e-4)
    }
}
