import Foundation
import simd
import Testing
import UIKit
@testable import Tile3D

/// Tiles that are laid side by side on their sheet.
struct TextureNetTests {
    private static let sheet = UUID()
    private static let room = PixelSize(width: 512, height: 512)

    /// Blocks of one unit, each side with the same tile of the sheet, and only the outer sides.
    private static func blocks(_ places: [SIMD3<Float>], tile: SIMD2<Float> = SIMD2(160, 160)) -> Mesh {
        var mesh = Mesh()
        for place in places { mesh.addBlock(at: place, size: 1, uv: { _ in [SIMD2(0, 16), SIMD2(16, 16), SIMD2(16, 0), .zero].map { $0 + tile } }, sheet: sheet) }
        return mesh
    }

    private static func unfold(_ mesh: Mesh, _ faces: Set<Int>? = nil, room: PixelSize = room) -> Mesh? {
        var mesh = mesh
        _ = mesh.weld()
        return TextureNet(faces ?? Set(mesh.faces.indices), of: mesh, pixelsPerUnit: 16, tileSize: 16, room: room).map { net in
            var result = mesh
            net.apply(to: &result)
            return result
        }
    }

    private static func low(_ mesh: Mesh, _ direction: SIMD3<Float>) -> SIMD2<Float> { mesh.faces[mesh.faces.indices.first { dot(mesh.normal(of: $0), direction) > 0.9 }!].uvBounds.min }

    /// How many edges the picture runs across.
    private static func seams(_ mesh: Mesh) -> (joined: Int, open: Int) {
        var joined = 0, open = 0
        for pair in EdgeTable(mesh).pairs {
            guard let second = pair.faces.1 else { continue }
            func place(_ face: Int, _ point: Int) -> SIMD2<Float> { mesh.faces[face].uv(at: (0..<mesh.faces[face].count).first { mesh.faces[face][$0] == point }!) }
            let fits = [pair.edge.a, pair.edge.b].allSatisfy { simd_distance(place(pair.faces.0, $0), place(second, $0)) < 0.01 }
            if fits { joined += 1 } else { open += 1 }
        }
        return (joined, open)
    }

    /// How many pixels are covered once, and how many more than once. Looks at one spot of each, which is on no edge.
    private static func coverage(_ mesh: Mesh, _ faces: some Sequence<Int>) -> (once: Int, more: Int) {
        var count: [PixelPoint: Int] = [:]
        for face in faces {
            let area = mesh.faces[face].pixelArea, outline = (0..<mesh.faces[face].count).map { mesh.faces[face].uv(at: $0) }
            for y in area.y..<area.maxY { for x in area.x..<area.maxX where Mesh.contains(SIMD2(Float(x) + 0.37, Float(y) + 0.41), in: outline) { count[PixelPoint(x: x, y: y), default: 0] += 1 } }
        }
        return (count.values.count { $0 == 1 }, count.values.count { $0 > 1 })
    }

    @Test func aBoxFoldsOpenAroundItsFront() throws {
        let mesh = try #require(Self.unfold(Self.blocks([.zero]))), front = SIMD2<Float>(160, 160)
        #expect(Self.low(mesh, SIMD3(0, 0, 1)) == front)
        #expect(Self.low(mesh, SIMD3(1, 0, 0)) == front + SIMD2(16, 0) && Self.low(mesh, SIMD3(-1, 0, 0)) == front - SIMD2(16, 0))
        #expect(Self.low(mesh, .up) == front - SIMD2(0, 16) && Self.low(mesh, -.up) == front + SIMD2(0, 16))
        let back = Self.low(mesh, SIMD3(0, 0, -1))
        #expect(back.y == front.y && abs(back.x - front.x) == 32)
        #expect(Self.seams(mesh).joined == 5 && Self.coverage(mesh, mesh.faces.indices) == (6 * 256, 0))
        // Seen from the front, the picture is not mirrored.
        let face = mesh.faces[mesh.faces.indices.first { mesh.normal(of: $0).z > 0.9 }!]
        let right = face.indices.enumerated().max { mesh.position($0.element).x < mesh.position($1.element).x }!, top = face.indices.enumerated().max { mesh.position($0.element).y < mesh.position($1.element).y }!
        #expect(face.uv(at: right.offset).x == front.x + 16 && face.uv(at: top.offset).y == front.y)
    }

    /// All walls of a house are one strip, and its roof lies above them in one piece.
    @Test func wallsAreOneStrip() throws {
        let house = Self.blocks((0..<3).flatMap { x in (0..<2).map { SIMD3(Float(x), 0, Float($0)) } })
        let mesh = try #require(Self.unfold(house)), walls = mesh.faces.indices.filter { abs(mesh.normal(of: $0).y) < 0.1 }, roof = mesh.faces.indices.filter { mesh.normal(of: $0).y > 0.9 }
        let strip = mesh.textureArea(of: walls)!, above = mesh.textureArea(of: roof)!
        #expect(strip.size == SIMD2(160, 16) && above.size == SIMD2(48, 32) && above.max.y == strip.min.y)
        #expect(Self.coverage(mesh, mesh.faces.indices) == (house.faces.count * 256, 0))
    }

    /// Tiles may be turned and mirrored before. In the end the same picture runs over all of them.
    @Test func turnedTilesJoinTheOthers() throws {
        var floor = Mesh()
        for x in 0..<4 { for z in 0..<4 { floor.addQuad([SIMD3(Float(x), 0, Float(z + 1)), SIMD3(Float(x + 1), 0, Float(z + 1)), SIMD3(Float(x + 1), 0, Float(z)), SIMD3(Float(x), 0, Float(z))], sheet: Self.sheet) } }
        for index in floor.faces.indices {
            for _ in 0..<index % 4 { floor.turnTexture(of: [index]) }
            if index % 3 == 1 { floor.mirrorTexture(of: [index], vertically: index % 2 == 0) }
        }
        let mesh = try #require(Self.unfold(floor)), seams = Self.seams(mesh)
        #expect(mesh.textureArea(of: mesh.faces.indices)!.size == SIMD2(64, 64) && seams == (24, 0))
    }

    /// A slope that shows a whole tile still does, and triangles keep the half that they show.
    @Test func tilesKeepTheirShape() throws {
        var mesh = Mesh()
        mesh.addQuad([SIMD3(0, 0, 0), SIMD3(1, 0, 0), SIMD3(1, 1, -1), SIMD3(0, 1, -1)], sheet: Self.sheet)
        mesh.addQuad([SIMD3(0, -1, 0), SIMD3(1, -1, 0), SIMD3(1, 0, 0), SIMD3(0, 0, 0)], sheet: Self.sheet)
        mesh.addTriangle([SIMD3(1, -1, 0), SIMD3(1, -1, -1), SIMD3(1, 0, 0)], [SIMD2(0, 16), SIMD2(16, 16), SIMD2(0, 0)], sheet: Self.sheet)
        let result = try #require(Self.unfold(mesh))
        #expect(result.faces.map(\.shownArea) == [256, 256, 128] && result.textureArea(of: 0..<3)!.size == SIMD2(32, 32) && Self.seams(result) == (2, 0))
    }

    /// A neighbor that shows its edge larger is scaled, so that the pixels meet.
    @Test func neighborsShareTheirScale() throws {
        var mesh = Mesh()
        mesh.addQuad([SIMD3(0, 0, 0), SIMD3(1, 0, 0), SIMD3(1, 1, 0), SIMD3(0, 1, 0)], sheet: Self.sheet)
        mesh.addQuad([SIMD3(1, 0, 0), SIMD3(3, 0, 0), SIMD3(3, 1, 0), SIMD3(1, 1, 0)], sheet: Self.sheet)
        mesh.updateFaces { index, face in if index == 1 { for corner in 0..<4 { face.setUV(face.uv(at: corner) * SIMD2(4, 2), at: corner) } } }
        let result = try #require(Self.unfold(mesh))
        #expect(result.faces[1].uvBounds.max - result.faces[1].uvBounds.min == SIMD2(32, 16) && Self.seams(result) == (1, 0))
    }

    /// Tiles that show nothing but a dot get the size that they have in space.
    @Test func dotsBecomeTiles() throws {
        var mesh = Self.blocks([.zero])
        mesh.updateFaces { _, face in for corner in 0..<4 { face.setUV(SIMD2(40.5, 40.5), at: corner) } }
        let result = try #require(Self.unfold(mesh))
        #expect(result.faces.allSatisfy { $0.shownArea == 256 } && Self.seams(result).joined == 5)
    }

    /// Those that share no edge lie beside each other, in rows as wide as the sheet.
    @Test func separateTilesLieSideBySide() throws {
        let mesh = Self.blocks((0..<6).map { SIMD3(Float($0) * 2, 0, 0) }), tops = Set(mesh.faces.indices.filter { mesh.normal(of: $0).y > 0.9 })
        let row = try #require(Self.unfold(mesh, tops))
        #expect(row.textureArea(of: tops)!.size == SIMD2(96, 16) && Self.coverage(row, tops) == (6 * 256, 0))
        let block = try #require(Self.unfold(mesh, tops, room: PixelSize(width: 64, height: 32)))
        #expect(block.textureArea(of: tops).map { [$0.min, $0.max] } == [.zero, SIMD2(64, 32)] && Self.coverage(block, tops) == (6 * 256, 0))
        #expect(Self.unfold(mesh, tops, room: PixelSize(width: 64, height: 16)) == nil)
        // Everything else stays as it was.
        #expect(mesh.faces.indices.allSatisfy { tops.contains($0) || row.faces[$0] == mesh.faces[$0] })
    }

    @Test func nothingLeavesTheSheet() throws {
        for tile in [SIMD2<Float>(0, 0), SIMD2(80, 48), SIMD2(0, 48)] {
            let mesh = try #require(Self.unfold(Self.blocks([.zero], tile: tile), room: PixelSize(width: 96, height: 64))), area = mesh.textureArea(of: mesh.faces.indices)!
            #expect(all(area.min .>= 0) && area.max.x <= 96 && area.max.y <= 64 && area.size == SIMD2(64, 48))
        }
        #expect(Self.unfold(Self.blocks([.zero]), room: PixelSize(width: 48, height: 64)) == nil)
    }

    /// Whatever people build, no two tiles of a net cover the same pixels.
    @Test(arguments: SolidKind.allCases) func tilesNeverCoverEachOther(kind: SolidKind) throws {
        let sheet = Project.starter().sheets[0], solid = Solid(kind: kind, origin: .zero, size: SIMD3(2, 2, 2), detail: kind.detail.map { min(max(8, $0.lowerBound), $0.upperBound) } ?? 1)
        let mesh = try #require(Self.unfold(solid.mesh(brush: TileBrush(), sheet: sheet, tileLength: 1), room: PixelSize(width: 4096, height: 4096)))
        let shown = mesh.faces.reduce(0) { $0 + $1.shownArea }, covered = Self.coverage(mesh, mesh.faces.indices)
        #expect(Float(covered.more) <= shown * 0.001 && abs(Float(covered.once) - shown) < shown * 0.03 + 8, "\(covered) of \(shown)")
        #expect(Self.seams(mesh).joined >= mesh.faces.count / 2)
    }

    @Test func largeModelsUnfoldRightAway() throws {
        var floor = Mesh()
        for x in 0..<100 { for z in 0..<60 { floor.addQuad([SIMD3(Float(x), 0, Float(z + 1)), SIMD3(Float(x + 1), 0, Float(z + 1)), SIMD3(Float(x + 1), 0, Float(z)), SIMD3(Float(x), 0, Float(z))], sheet: Self.sheet) } }
        let start = ContinuousClock.now
        let mesh = try #require(Self.unfold(floor, room: PixelSize(width: 2048, height: 2048)))
        #expect(ContinuousClock.now - start < .seconds(1) && mesh.textureArea(of: mesh.faces.indices)!.size == SIMD2(1600, 960))
    }

    @MainActor @Test func theirSymbolsExist() {
        for name in ["skew", "rectangle.split.3x1", "arrow.up.left.and.arrow.down.right", "squareshape.split.3x3"] { #expect(UIImage(systemName: name) != nil, "\(name)") }
    }
}

private extension Mesh {
    /// With the first tile of the sheet, upright.
    mutating func addQuad(_ points: [SIMD3<Float>], sheet: UUID) { append(Mesh(quad: points, sheet: sheet)) }
    mutating func addTriangle(_ points: [SIMD3<Float>], _ uvs: [SIMD2<Float>], sheet: UUID) {
        var face = Face(corners: SIMD4(0, 1, 2, -1), uv: .zero, sheet: sheet)
        for corner in 0..<3 { face.setUV(uvs[corner], at: corner) }
        append(Mesh(vertices: points.map { Vertex(position: $0) }, faces: [face]))
    }
    init(quad points: [SIMD3<Float>], sheet: UUID) {
        var face = Face(corners: SIMD4(0, 1, 2, 3), uv: .zero, sheet: sheet)
        for (corner, uv) in [SIMD2<Float>(0, 16), SIMD2(16, 16), SIMD2(16, 0), .zero].enumerated() { face.setUV(uv, at: corner) }
        self.init(vertices: points.map { Vertex(position: $0) }, faces: [face])
    }
}
