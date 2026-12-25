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
        let net = TextureNet(faces ?? Set(mesh.faces.indices), of: mesh, pixelsPerUnit: 16, tileSize: 16, columns: room.width / 16)
        return net.place(on: room).map { place in
            var result = mesh
            net.apply(to: &result, at: place)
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

    // MARK: Making room

    /// A sheet with a color of its own for every pixel, and two layers.
    private static func colorful(_ width: Int, _ height: Int) -> Sheet {
        var sheet = Sheet(name: "Colorful", image: PixelImage(width: width, height: height, pixels: (0..<width * height).map { (index: Int) -> RGBA in
            RGBA(r: UInt8(index % width * 3 % 256), g: UInt8(index / width * 3 % 256), b: 90, a: 255)
        }), tileSize: 16)
        sheet.id = Self.sheet
        var upper = PixelImage(width: width, height: height)
        for y in stride(from: 0, to: height, by: 3) { for x in stride(from: 0, to: width, by: 5) { upper[x, y] = RGBA(r: 250, g: UInt8(x), b: UInt8(y), a: 255) } }
        sheet.layers.append(PixelLayer(name: "Dots", image: upper))
        sheet.updateGlow { glow in for y in 0..<height { glow[y % width, y] = RGBA(r: 255, g: 255, b: 255, a: 200) } }
        return sheet
    }

    /// How many of all places on some tiles look different from before.
    private static func changes(_ old: (mesh: Mesh, sheet: Sheet), _ new: (mesh: Mesh, sheet: Sheet)) -> (count: Int, all: Int) {
        let before = old.sheet.composite, after = new.sheet.composite
        var count = 0, all = 0
        for (face, other) in zip(old.mesh.faces, new.mesh.faces) {
            for corners in face.triangles {
                let numbers = [corners.0, corners.1, corners.2], outline = numbers.map { other.uv(at: $0) }, source = numbers.map { face.uv(at: $0) }
                let low = outline.reduce(outline[0], simd_min), high = outline.reduce(outline[0], simd_max), sides = (outline[1] - outline[0], outline[2] - outline[0])
                for y in Int(low.y)..<Int(high.y.rounded(.up)) {
                    // A little beside the middle of each pixel, because the edge between two halves runs through that.
                    for x in Int(low.x)..<Int(high.x.rounded(.up)) where Mesh.contains(SIMD2(Float(x) + 0.52, Float(y) + 0.51), in: outline) {
                        let way = SIMD2(Float(x) + 0.52, Float(y) + 0.51) - outline[0], whole = cross(sides.0, sides.1).z
                        let share = SIMD2(cross(way, sides.1).z, cross(sides.0, way).z) / whole
                        let uv = source[0] + (source[1] - source[0]) * share.x + (source[2] - source[0]) * share.y
                        let from = PixelPoint(x: Int(uv.x.rounded(.down)), y: Int(uv.y.rounded(.down))), to = PixelPoint(x: x, y: y)
                        all += 1
                        if before[from.x, from.y] != after[to.x, to.y] || old.sheet.glow(at: from) != new.sheet.glow(at: to) { count += 1 }
                    }
                }
            }
        }
        return (count, all)
    }

    /// Unfolds everything in a project with one sheet, the way the button does.
    private static func makeRoom(_ mesh: Mesh, _ sheet: Sheet) -> (mesh: Mesh, sheet: Sheet, place: PixelPoint)? {
        var layer = ModelLayer(name: "Layer"), result = mesh
        layer.mesh = mesh
        var project = Project(layers: [layer], sheets: [sheet], palette: [])
        let net = TextureNet(Set(mesh.faces.indices), of: mesh, pixelsPerUnit: 16, tileSize: 16, columns: sheet.columns)
        #expect(net.place(on: PixelSize(width: sheet.width, height: sheet.height)) == nil)
        guard let place = project.makeRoom(for: net, of: mesh, onSheet: 0) else { return nil }
        net.apply(to: &result, at: place)
        return (result, project.sheets[0], place)
    }

    /// Blocks with another tile on every side, turned and mirrored in every way.
    private static func painted(_ places: [SIMD3<Float>], columns: Int, rows: Int) -> Mesh {
        var mesh = blocks(places, tile: .zero)
        _ = mesh.weld()
        for index in mesh.faces.indices {
            let tile = SIMD2(Float(index % columns), Float(index / columns % rows)) * 16
            mesh.updateFaces { if $0 == index { for corner in 0..<4 { $1.setUV($1.uv(at: corner) + tile, at: corner) } } }
            for _ in 0..<index % 4 { mesh.turnTexture(of: [index]) }
            if index % 3 == 1 { mesh.mirrorTexture(of: [index], vertically: index % 2 == 0) }
        }
        return mesh
    }

    /// The model looks the same, although every tile has a place of its own now. What was on the sheet stays there.
    @Test(arguments: [(32, 32), (64, 32), (48, 80), (40, 40)]) func smallSheetsGrow(size: (width: Int, height: Int)) throws {
        let sheet = Self.colorful(size.width, size.height), mesh = Self.painted([.zero, SIMD3(1, 0, 0), SIMD3(0, 0, 5)], columns: size.width / 16, rows: size.height / 16)
        let result = try #require(Self.makeRoom(mesh, sheet)), area = result.mesh.textureArea(of: mesh.faces.indices)!
        #expect(Self.changes((mesh, sheet), (result.mesh, result.sheet)) == (0, mesh.faces.count * 256))
        #expect(Self.coverage(result.mesh, mesh.faces.indices) == (mesh.faces.count * 256, 0))
        #expect(result.sheet.width >= size.width && result.sheet.height % 16 == 0 && Int(area.max.y) == result.sheet.height && result.sheet.layers.count == 2)
        #expect(area.min.y >= Float(size.height) && area.max.x <= Float(result.sheet.width))
        for y in 0..<size.height { for x in 0..<size.width where result.sheet.composite[x, y] != sheet.composite[x, y] { Issue.record("\(x), \(y)") } }
    }

    /// Slanted edges run through pixels, so a few of them belong to a neighbor.
    @Test func slantedTilesKeepTheirPicture() throws {
        var sheet = Sheet(name: "Tiles", image: PixelImage(width: 32, height: 32, pixels: (0..<1024).map { (index: Int) -> RGBA in
            RGBA(r: UInt8(index % 32 / 4 * 30), g: UInt8(index / 32 / 4 * 30), b: 90, a: 255)
        }), tileSize: 16)
        sheet.id = Self.sheet
        for kind in [SolidKind.cone, .sphere, .cylinder] {
            let solid = Solid(kind: kind, origin: .zero, size: SIMD3(2, 2, 2), detail: 8)
            var mesh = solid.mesh(brush: TileBrush(), sheet: sheet, tileLength: 1)
            _ = mesh.weld()
            let result = try #require(Self.makeRoom(mesh, sheet)), changes = Self.changes((mesh, sheet), (result.mesh, result.sheet))
            #expect(changes.count * 8 < changes.all, "\(kind): \(changes)")
            // Nowhere is anything missing.
            let shown = result.sheet.composite
            for face in result.mesh.faces {
                let outline = (0..<face.count).map { face.uv(at: $0) }, area = face.pixelArea
                for y in area.y..<area.maxY { for x in area.x..<area.maxX where Mesh.contains(SIMD2(Float(x) + 0.5, Float(y) + 0.5), in: outline) && shown[x, y].a == 0 { Issue.record("\(kind) \(x), \(y)") } }
            }
        }
    }

    /// An empty part of the sheet is used before it grows, and it never grows beyond its limit.
    @Test func roomIsNotWasted() throws {
        var sheet = Self.colorful(32, 32)
        sheet.resize(width: 32, height: 48)
        let mesh = Self.painted([.zero], columns: 2, rows: 2), result = try #require(Self.makeRoom(mesh, sheet))
        // Three rows for the net, and the first of them was there already.
        #expect(result.sheet.width == 64 && result.sheet.height == 80 && result.place == PixelPoint(x: 0, y: 2))
        var full = Sheet(name: "Full", image: PixelImage(width: 32, height: Project.largestSheet, fill: .black), tileSize: 16)
        full.id = Self.sheet
        #expect(Self.makeRoom(mesh, full) == nil)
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
