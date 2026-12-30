import CoreGraphics
import Foundation
import simd
import Testing
@testable import Tile3D

private let sheet = UUID()
/// One tile in the middle of a sheet, so that anything that reaches past it is noticed.
private let tile: [SIMD2<Float>] = [SIMD2(32, 64), SIMD2(48, 64), SIMD2(48, 48), SIMD2(32, 48)]

private func box(_ count: SIMD3<Int>, at corner: SIMD3<Float> = .zero, in mesh: inout Mesh) {
    mesh.addBlocks(at: corner, count: count, size: 1, uv: { _, _ in tile }, sheet: sheet)
}

private func box(_ x: Int, _ y: Int, _ z: Int) -> Mesh {
    var mesh = Mesh()
    box(SIMD3(x, y, z), in: &mesh)
    return mesh
}

private func quad(_ mesh: inout Mesh, _ x: Float = 0) {
    mesh.setFace([SIMD3(x, 0, 1), SIMD3(x + 1, 0, 1), SIMD3(x + 1, 0, 0), SIMD3(x, 0, 0)], uv: tile, sheet: sheet)
}

extension Mesh {
    /// The part of the sheet that some tiles show together.
    func textureArea(of tiles: some Sequence<Int>) -> TextureArea? { TextureArea(of: tiles.map { faces[$0] }) }

    /// Every edge has exactly one face on each side, and both run along it in opposite directions.
    var isClosed: Bool {
        var uses: [SIMD2<Int>: Int] = [:]
        for face in faces {
            for corner in 0..<face.count { uses[SIMD2(face[corner], face[(corner + 1) % face.count]), default: 0] += 1 }
        }
        return uses.allSatisfy { $0.value == 1 && uses[SIMD2($0.key.y, $0.key.x)] == 1 }
    }

    /// Positive when faces look outward.
    var volume: Float {
        faces.reduce(0) { sum, face in
            face.triangles.reduce(sum) { sum, corners in
                sum + dot(position(face[corners.0]), cross(position(face[corners.1]), position(face[corners.2]))) / 6
            }
        }
    }

    func staysInside(_ low: SIMD2<Float>, _ high: SIMD2<Float>) -> Bool {
        faces.allSatisfy { face in
            let area = face.uvBounds
            return all(area.min .> low - 0.1) && all(area.max .< high + 0.1)
        }
    }

    func faces(where condition: (SIMD3<Float>, SIMD3<Float>) -> Bool) -> Set<Int> {
        Set(faces.indices.filter { condition(center(of: $0), normal(of: $0)) })
    }
}

private func staysInTile(_ mesh: Mesh) -> Bool { mesh.staysInside(SIMD2(32, 48), SIMD2(48, 64)) }

struct BlockTests {
    @Test func aBoxOnlyHasASkin() {
        let mesh = box(4, 3, 5)
        #expect(mesh.faces.count == 2 * (12 + 15 + 20))
        #expect(mesh.isClosed)
        #expect(abs(mesh.volume - 60) < 1e-3)
    }

    @Test func boxesMeltTogether() {
        var mesh = box(4, 3, 5)
        // The same box again only changes what it shows.
        box(SIMD3(4, 3, 5), in: &mesh)
        #expect(mesh.faces.count == 94)
        box(SIMD3(2, 2, 2), at: SIMD3(3, 2, 4), in: &mesh)
        #expect(mesh.isClosed)
        #expect(abs(mesh.volume - 67) < 1e-3)
        // Inside there is nothing to add.
        box(.one, at: SIMD3(1, 1, 1), in: &mesh)
        #expect(mesh.isClosed)
        #expect(abs(mesh.volume - 67) < 1e-3)
    }

    @Test func aTileAboveIsNotAWall() {
        var mesh = Mesh()
        mesh.setFace([SIMD3(0, 1, 1), SIMD3(1, 1, 1), SIMD3(1, 1, 0), SIMD3(0, 1, 0)], uv: tile, sheet: sheet)
        box(.one, in: &mesh)
        #expect(mesh.faces.count == 6)
        #expect(mesh.isClosed)
    }

    @Test func pointsAreFoundAcrossCells() {
        // Halves of a pixel used to land in different cells after a little rounding.
        for step in 0..<64 {
            let place = SIMD3<Float>(Float(step) / 32, Float(step) / 16, 100 + Float(step) / 18)
            var index = PointIndex()
            index.insert(step, at: place)
            #expect(index.find(place + 0.0004) == step)
            #expect(index.find(place - 0.0004) == step)
            #expect(index.find(place + 0.004) == nil)
        }
    }
}

struct PushingTests {
    private func top(_ mesh: Mesh) -> Set<Int> {
        let height = mesh.bounds!.max.y
        return mesh.faces { center, normal in normal.y > 0.9 && abs(center.y - height) < 1e-3 }
    }

    @Test func pullingBuildsRowsOfTiles() {
        var mesh = box(3, 2, 3)
        let selected = mesh.push(top(mesh), by: SIMD3(0, 2, 0), tile: 1)
        #expect(mesh.faces.count == 18 + 48)
        #expect(mesh.isClosed)
        #expect(abs(mesh.volume - 36) < 1e-3)
        #expect(selected == top(mesh))
        #expect(staysInTile(mesh))
    }

    @Test func pushingMakesWallsShorter() {
        var mesh = box(3, 4, 3)
        let selected = mesh.push(top(mesh), by: SIMD3(0, -2.75, 0), tile: 1)
        #expect(mesh.isClosed)
        #expect(abs(mesh.volume - 9 * 1.25) < 1e-3)
        #expect(mesh.faces.count == 18 + 24)
        #expect(selected == top(mesh))
        // The upper row lost three quarters of its height and shows just as much less of its tile.
        for wall in mesh.faces(where: { center, normal in abs(normal.y) < 0.1 && center.y > 1 }) {
            let area = mesh.faces[wall].uvBounds
            #expect(abs(area.max.y - area.min.y - 4) < 0.01)
        }
    }

    @Test func pushingThroughAWallLeavesAWindow() {
        var mesh = box(3, 3, 1)
        let middle = mesh.faces { center, normal in normal.z > 0.9 && simd_distance(center, SIMD3(1.5, 1.5, 1)) < 1e-3 }
        var pit = mesh
        #expect(pit.push(middle, by: SIMD3(0, 0, -0.5), tile: 1).count == 1)
        #expect(pit.isClosed)
        #expect(abs(pit.volume - 8.5) < 1e-3)
        #expect(mesh.push(middle, by: SIMD3(0, 0, -1), tile: 1).isEmpty)
        #expect(mesh.isClosed)
        #expect(abs(mesh.volume - 8) < 1e-3)
        #expect(mesh.faces.count == 8 * 2 + 12 + 4)
    }

    @Test func aNotchCanBeFilledAgain() {
        var mesh = box(3, 3, 3)
        let corner = mesh.faces { center, normal in normal.y > 0.9 && simd_distance(center, SIMD3(2.5, 3, 2.5)) < 1e-3 }
        let moved = mesh.push(corner, by: SIMD3(0, -1, 0), tile: 1)
        #expect(mesh.isClosed)
        #expect(abs(mesh.volume - 26) < 1e-3)
        mesh.push(moved, by: SIMD3(0, 1, 0), tile: 1)
        #expect(mesh.isClosed)
        #expect(mesh.faces.count == 54)
    }

    @Test func weightsAndColorsMoveAlong() throws {
        var mesh = box(1, 1, 1)
        mesh.updateVertices(mesh.vertices.indices) { $1.setWeight(1, of: $1.position.y > 0.5 ? 3 : 4) }
        let color = RGBA(r: 9, g: 8, b: 7, a: 255)
        mesh.update(face: top(mesh).first!) { $0.setTint(color, at: 2) }
        let moved = try #require(mesh.push(top(mesh), by: SIMD3(0, 1.5, 0), tile: 1).first)
        #expect(mesh.vertices.allSatisfy { $0.weight(of: $0.position.y > 0.5 ? 3 : 4) == 1 })
        #expect((0..<4).contains { mesh.faces[moved].tint(at: $0) == color })
    }

    @Test func outerEdgesContinueTheSurface() {
        var mesh = Mesh()
        quad(&mesh)
        let right = Edge(mesh.vertex(at: SIMD3(1, 0, 1))!, mesh.vertex(at: SIMD3(1, 0, 0))!)
        #expect(simd_distance(mesh.outward(of: right, in: EdgeTable(mesh)), .right) < 1e-5)
        let grown = mesh.extend([right], by: SIMD3(2.5, 0, 0), tile: 1)
        #expect(mesh.faces.count == 4)
        #expect(grown.count == 1)
        #expect(mesh.bounds?.max.x == 3.5)
        #expect(mesh.faces.indices.allSatisfy { mesh.normal(of: $0).y > 0.99 })
        #expect(mesh.faces[1].uvBounds.min == mesh.faces[0].uvBounds.min)
        #expect(mesh.faces[1].uvBounds.max == mesh.faces[0].uvBounds.max)
        // Half a tile shows half of the pixels.
        #expect(mesh.faces[3].uvBounds.max.x - mesh.faces[3].uvBounds.min.x == 8)
    }
}

struct CuttingTests {
    private func front(_ mesh: Mesh) -> (face: Int, corner: Int) {
        let face = mesh.faces { center, normal in normal.z > 0.9 && abs(center.x - 1.5) < 1e-3 }.first!
        let corner = (0..<4).first { corner in
            let ends = [mesh.faces[face][corner], mesh.faces[face][(corner + 1) % 4]]
            return ends.allSatisfy { mesh.position($0).y < 0.1 }
        }!
        return (face, corner)
    }

    @Test func aLoopGoesAllAround() {
        var mesh = box(3, 1, 3)
        let (face, corner) = front(mesh)
        let cut = mesh.cut(face: face, corner: corner, at: 0.25, isLoop: true, edges: EdgeTable(mesh))
        #expect(cut.path.count == 8)
        let line = mesh.apply(cut)
        #expect(line.count == 8)
        #expect(mesh.faces.count == 38)
        #expect(mesh.isClosed)
        #expect(staysInTile(mesh))
        #expect(mesh.vertices.filter { abs($0.position.x - 1.25) < 1e-4 }.count == 8)
    }

    @Test func aSingleCutKeepsTheSurfaceClosed() {
        var mesh = box(3, 1, 3)
        let (face, corner) = front(mesh)
        mesh.apply(mesh.cut(face: face, corner: corner, at: 0.5, isLoop: false, edges: EdgeTable(mesh)))
        #expect(mesh.isClosed)
        #expect(abs(mesh.volume - 9) < 1e-3)
        #expect(staysInTile(mesh))
    }

    @Test func cutsLandBetweenPixels() {
        let mesh = box(3, 1, 3)
        let (face, corner) = front(mesh)
        let place = mesh.pixelPlace(face: face, corner: corner, share: 0.4, pixels: 1)
        #expect(place.share == 0.375)
        #expect(place.before == 6)
        #expect(place.after == 10)
        #expect(mesh.pixelPlace(face: face, corner: corner, share: 0.001, pixels: 4).before == 4)
    }

    @Test func everythingIsMixedAlongACut() throws {
        var mesh = Mesh()
        mesh.setFace([SIMD3(0, 0, 0), SIMD3(1, 0, 0), SIMD3(1, 1, 0), SIMD3(0, 1, 0)], uv: tile, sheet: sheet)
        mesh.updateVertices(mesh.vertices.indices) { $1.setWeight(1, of: $1.position.x > 0.5 ? 1 : 2) }
        mesh.update(face: 0) { $0.setTint(.black, at: 0) }
        mesh.apply(mesh.cut(face: 0, corner: 0, at: 0.25, isLoop: true, edges: EdgeTable(mesh)))
        let between = try #require(mesh.vertex(at: SIMD3(0.25, 0, 0)))
        #expect(abs(mesh.vertices[between].weight(of: 1) - 0.25) < 1e-5)
        #expect(abs(mesh.vertices[between].weight(of: 2) - 0.75) < 1e-5)
        for face in mesh.faces {
            for corner in 0..<4 where face[corner] == between {
                #expect(face.tint(at: corner).r == 64)
                #expect(face.uv(at: corner) == SIMD2(36, 64))
            }
        }
    }

    @Test func aLoopEndsAtATriangle() {
        let base = Solid(kind: .ramp, origin: .zero, size: .one, detail: 1)
            .mesh(brush: TileBrush(), sheet: Sheet(name: "", width: 64, height: 64, tileSize: 16), tileLength: 1)
        for face in base.faces.indices {
            for corner in 0..<base.faces[face].count {
                var mesh = base
                mesh.apply(mesh.cut(face: face, corner: corner, at: 0.3, isLoop: true, edges: EdgeTable(mesh)))
                #expect(mesh.isClosed)
                #expect(abs(mesh.volume - 0.5) < 1e-3)
            }
        }
    }
}

struct ShapingTests {
    @Test func beveledEdgesStayClosed() {
        let mesh = box(1, 1, 1)
        let upright = mesh.uniqueEdges.filter { edge in
            let way = mesh.position(edge.b) - mesh.position(edge.a)
            return abs(way.y) > 0.5
        }
        var one = mesh
        #expect(one.bevel([upright[0]], by: 0.25).count == 1)
        #expect(one.isClosed)
        #expect(abs(one.volume - (1 - 0.03125)) < 1e-3)
        #expect(staysInTile(one))
        var all = mesh
        #expect(all.bevel(Set(mesh.uniqueEdges), by: 0.25).count == 12 + 8)
        #expect(all.isClosed)
        #expect(all.faces.count == 26)
        #expect(staysInTile(all))
    }

    @Test func partOfAnEdgeCanBeBeveled() {
        var mesh = box(2, 3, 2)
        let column = mesh.uniqueEdges.filter { edge in
            [edge.a, edge.b].allSatisfy { mesh.position($0).x == 2 && mesh.position($0).z == 2 }
        }
        #expect(column.count == 3)
        #expect(mesh.edgeLoop(through: column[0]) == Set(column))
        mesh.bevel([column[1]], by: 0.25)
        #expect(mesh.isClosed)
        #expect(staysInTile(mesh))
    }

    @Test func holesAreFilledWithWholeTiles() throws {
        var mesh = box(4, 1, 4)
        let places = [SIMD3<Float>(1.5, 1, 1.5), SIMD3(2.5, 1, 1.5), SIMD3(1.5, 1, 2.5)]
        mesh.removeFaces(mesh.faces { center, normal in normal.y > 0.9 && places.contains { simd_distance($0, center) < 1e-3 } })
        #expect(!mesh.isClosed)
        let hole = try #require(mesh.hole(at: EdgeTable(mesh).borders[0]))
        #expect(hole.count == 8)
        #expect(mesh.fill(hole, tile: 1).count == 3)
        #expect(mesh.isClosed)
        #expect(mesh.faces.count == 48)
        #expect(staysInTile(mesh))
    }

    @Test func roundHolesAreFilledToo() throws {
        var mesh = Solid(kind: .cylinder, origin: .zero, size: SIMD3(2, 1, 2), detail: 9)
            .mesh(brush: TileBrush(), sheet: Sheet(name: "", width: 64, height: 64, tileSize: 16), tileLength: 1)
        let volume = mesh.volume
        mesh.removeFaces(mesh.faces { _, normal in normal.y > 0.9 })
        let hole = try #require(mesh.hole(at: EdgeTable(mesh).borders[0]))
        mesh.fill(hole, tile: 1)
        #expect(mesh.isClosed)
        #expect(abs(mesh.volume - volume) < 1e-3)
    }

    @Test func aBridgeConnectsTwoOpenings() {
        var mesh = box(1, 1, 1)
        box(.one, at: SIMD3(4, 0, 0), in: &mesh)
        mesh.removeFaces(mesh.faces { center, normal in normal.x > 0.9 && center.x == 1 || normal.x < -0.9 && center.x == 4 })
        #expect(mesh.bridge(Set(EdgeTable(mesh).borders), tile: 1).count == 12)
        #expect(mesh.isClosed)
        #expect(abs(mesh.volume - 5) < 1e-3)
        #expect(staysInTile(mesh))
    }

    @Test func aBridgeLooksTheSameWayAsItsEnds() {
        var mesh = Mesh()
        quad(&mesh)
        quad(&mesh, 3)
        let ends = [Float(1), 3].map { x in Edge(mesh.vertex(at: SIMD3(x, 0, 0))!, mesh.vertex(at: SIMD3(x, 0, 1))!) }
        mesh.bridge(Set(ends), tile: 1)
        #expect(mesh.faces.count == 4)
        #expect(mesh.faces.indices.allSatisfy { mesh.normal(of: $0).y > 0.99 })
    }

    @Test func aMovedCornerOnlyBendsItsOwnHalf() {
        for corner in 0..<4 {
            var mesh = Mesh()
            mesh.setFace([SIMD3(0, 0, 0), SIMD3(1, 0, 0), SIMD3(1, 1, 0), SIMD3(0, 1, 0)], uv: tile, sheet: sheet)
            let vertex = mesh.faces[0][corner], old = mesh.position(vertex)
            mesh.setPosition(old + (old - SIMD3(0.5, 0.5, 0)) * 0.6, of: vertex)
            mesh.chooseDiagonals(of: [0])
            // The triangle on the other side of the cut looks the way it did before.
            #expect(mesh.faces[0][0] != vertex && mesh.faces[0][2] != vertex)
            let kept = mesh.faces
            mesh.chooseDiagonals(of: [0])
            #expect(mesh.faces == kept)
        }
    }

    @Test func aDentedQuadDoesNotFoldOver() {
        var mesh = Mesh()
        mesh.setFace([SIMD3(0, 0, 0), SIMD3(1, 0, 0), SIMD3(1, 1, 0), SIMD3(0, 1, 0)], uv: tile, sheet: sheet)
        let vertex = mesh.faces[0][1]
        mesh.setPosition(SIMD3(0.4, 0.6, 0), of: vertex)
        mesh.chooseDiagonals(of: [0])
        #expect(mesh.faces[0][0] == vertex || mesh.faces[0][2] == vertex)
    }
}

struct BoneTests {
    /// Tiles that follow a bone as a whole keep it, and whatever grows out of them follows it too.
    @Test func partsOfATileFollowItsBone() {
        var mesh = box(2, 1, 1)
        mesh.updateFaces { $1.bone = 5 }
        var cut = mesh
        cut.apply(cut.cut(face: 0, corner: 0, at: 0.5, isLoop: true, edges: EdgeTable(cut)))
        #expect(cut.faces.count > mesh.faces.count)
        #expect(cut.faces.allSatisfy { $0.bone == 5 })
        var beveled = mesh
        beveled.bevel(Set(mesh.uniqueEdges), by: 0.2)
        #expect(beveled.faces.allSatisfy { $0.bone == 5 })
        var pulled = mesh
        pulled.push(mesh.faces { _, normal in normal.y > 0.9 }, by: SIMD3(0, 1.5, 0), tile: 1)
        #expect(pulled.faces.count == 10 + 12)
        #expect(pulled.faces.allSatisfy { $0.bone == 5 })
        var filled = mesh
        filled.removeFaces(mesh.faces { _, normal in normal.y > 0.9 })
        filled.fill(filled.hole(at: EdgeTable(filled).borders[0])!, tile: 1)
        #expect(filled.isClosed)
        #expect(filled.faces.allSatisfy { $0.bone == 5 })
        // Another picture on a tile changes nothing about it.
        box(SIMD3(2, 1, 1), in: &mesh)
        #expect(mesh.faces.allSatisfy { $0.bone == 5 })
    }
}

struct SelectingTests {
    @Test func areasStopAtCorners() {
        let mesh = box(3, 2, 4)
        let top = mesh.faces { _, normal in normal.y > 0.9 }
        #expect(mesh.flatArea(around: top.first!) == top)
        #expect(mesh.connected(to: top.first!).count == mesh.faces.count)
        #expect(mesh.sameFacing(as: top.first!) == top)
    }

    @Test func aBeltOfTilesGoesAround() {
        let mesh = box(3, 1, 3)
        let front = mesh.faces { _, normal in normal.z > 0.9 }.first!
        let sides = (0..<2).map { mesh.faceLoop(through: front, corner: $0) }
        #expect(sides.contains(mesh.faces { _, normal in abs(normal.y) < 0.1 }))
        #expect(sides.map(\.count).sorted() == [8, 12])
    }

    @Test func theSameTileIsFoundInAnyDirection() {
        var mesh = box(2, 1, 1)
        mesh.turnTexture(of: [0])
        mesh.update(face: 1) { $0.setUV(SIMD2(16, 0), at: 0) }
        #expect(mesh.sameTile(as: 0).count == mesh.faces.count - 1)
    }

    @Test @MainActor func aBoxOnlySelectsWhatCanBeSeen() {
        var layer = ModelLayer(name: "")
        layer.mesh = box(2, 2, 2)
        for isOrthographic in [false, true] {
            let camera = OrbitCamera(target: SIMD3(1, 1, 1), yaw: 0, pitch: 0, distance: 8, isOrthographic: isOrthographic)
            let size = CGSize(width: 800, height: 600)
            let map = ScreenMap([layer], active: layer.id, camera: camera, size: size)
            let whole = CGRect(origin: .zero, size: size)
            #expect(map.faces(in: whole, of: layer.mesh.faces.count) == layer.mesh.faces { _, normal in normal.z > 0.9 })
            #expect(map.isVisible(SIMD3(1, 1, 2)))
            #expect(!map.isVisible(SIMD3(1, 1, 0)))
            // Half a box takes the half of the tiles that lies inside.
            let left = CGRect(x: 0, y: 0, width: 400, height: 600)
            #expect(map.faces(in: left, of: layer.mesh.faces.count).count == 2)
        }
    }
}

struct TextureTests {
    @Test func matchingPixelsKeepsHowTheTextureLies() {
        let mesh = box(1, 1, 1)
        for face in mesh.faces.indices {
            var changed = mesh
            for change in 0..<8 {
                if change == 4 { changed.mirrorTexture(of: [face], vertically: false) }
                changed.turnTexture(of: [face])
                var matched = changed
                matched.matchPixels(of: [face], pixelsPerUnit: 16) { _ in nil }
                #expect(matched.faces == changed.faces)
            }
        }
    }

    @Test func stretchedTexturesReturnToTheRightSize() {
        var mesh = box(1, 1, 1)
        let area = mesh.textureArea(of: [0])!
        mesh.moveTexture(of: [0], from: area, to: TextureArea(min: .zero, max: SIMD2(8, 16)))
        #expect(mesh.faces[0].uvBounds.max == SIMD2(8, 16))
        mesh.matchPixels(of: [0], pixelsPerUnit: 16) { _ in SIMD2(64, 64) }
        #expect(mesh.faces[0].uvBounds.max == SIMD2(16, 16))
        mesh.moveTexture(of: [0], from: TextureArea(min: .zero, max: SIMD2(16, 16)), to: TextureArea(min: SIMD2(3, 5), max: SIMD2(18, 22)))
        mesh.fitTexture(of: [0], tileSize: 16)
        #expect(mesh.faces[0].uvBounds.min == .zero)
        #expect(mesh.faces[0].uvBounds.max == SIMD2(16, 16))
    }

    @Test func mirroringTwiceChangesNothing() {
        let mesh = box(1, 1, 1)
        for vertically in [false, true] {
            var mirrored = mesh
            mirrored.mirrorTexture(of: mesh.faces.indices, vertically: vertically)
            #expect(mirrored.faces != mesh.faces)
            mirrored.mirrorTexture(of: mesh.faces.indices, vertically: vertically)
            #expect(mirrored.faces == mesh.faces)
        }
    }

    @Test func randomTilesStayInsideTheChosenOnes() {
        var brush = TileBrush(area: PixelRect(x: 1, y: 2, width: 3, height: 2))
        brush.mixesTiles = true
        brush.turnsRandomly = true
        var seen: Set<SIMD2<Float>> = []
        for x in 0..<40 {
            let place = SIMD3<Float>(Float(x), 0, 0.5), noise = brush.noise(at: place)
            #expect(noise == brush.noise(at: place))
            let corners = brush.corners(cell: SIMD2(x, 0), tileSize: 16, noise: noise)
            let low = corners.reduce(corners[0], simd_min), high = corners.reduce(corners[0], simd_max)
            #expect(high - low == SIMD2(16, 16))
            #expect(all(low .>= SIMD2(16, 32)) && all(high .<= SIMD2(64, 64)))
            seen.insert(low)
        }
        #expect(seen.count == 6)
        let first = brush.noise(at: .zero)
        brush.seed += 1
        #expect(brush.noise(at: .zero) != first)
    }

    @Test func aColumnOfTilesStandsForTopSidesAndBottom() {
        let brush = TileBrush(area: PixelRect(x: 0, y: 0, width: 1, height: 3))
        func row(_ side: BlockSide) -> Float { brush.corners(cell: brush.cell(SIMD2(4, 7), on: side), tileSize: 16).map(\.y).min()! }
        #expect(row(.top) == 0)
        #expect(row(.front) == 16)
        #expect(row(.bottom) == 32)
    }
}

struct ShadingTests {
    @Test func cornersNextToWallsAreDarker() {
        var mesh = Mesh()
        for x in 0..<4 { for z in 0..<4 { quad(&mesh, at: SIMD2(Float(x), Float(z))) } }
        box(SIMD3(1, 2, 1), at: SIMD3(1, 0, 1), in: &mesh)
        let openness = mesh.openness(among: TriangleTree([mesh]), reach: 2)
        func light(at place: SIMD3<Float>) -> Float? {
            for face in mesh.faces.indices where mesh.normal(of: face).y > 0.9 {
                for corner in 0..<4 where simd_distance(mesh.position(mesh.faces[face][corner]), place) < 1e-3 { return openness[face][corner] }
            }
            return nil
        }
        let open = light(at: SIMD3(4, 0, 4))!, near = light(at: SIMD3(2, 0, 2))!, roof = light(at: SIMD3(1, 2, 1))!
        #expect(open > 0.95)
        #expect(roof > 0.95)
        #expect(near < 0.9)
        #expect(openness.allSatisfy { all($0 .>= 0) && all($0 .<= 1.001) })

        mesh.bake(openness, strength: 1, of: mesh.faces.indices)
        #expect(mesh.faces.allSatisfy { $0.isTinted })
        mesh.clearTints(of: mesh.faces.indices)
        #expect(!mesh.faces.contains { $0.isTinted })
    }

    private func quad(_ mesh: inout Mesh, at place: SIMD2<Float>) {
        let (x, z) = (place.x, place.y)
        mesh.setFace([SIMD3(x, 0, z + 1), SIMD3(x + 1, 0, z + 1), SIMD3(x + 1, 0, z), SIMD3(x, 0, z)], uv: tile, sheet: sheet)
    }

    @Test func theTreeFindsWhatALookAtEveryFaceFinds() {
        var mesh = Mesh()
        for step in 0..<12 { box(.one, at: SIMD3(Float(step * 7 % 5), Float(step % 4), Float(step * 3 % 7)), in: &mesh) }
        let tree = TriangleTree([mesh])
        var generator = SeededGenerator(seed: 7)
        for _ in 0..<20_000 {
            let origin = SIMD3<Float>.random(in: -4...9, using: &generator)
            let ray = Ray(origin: origin, direction: simd_normalize(SIMD3<Float>.random(in: 0...5, using: &generator) - origin))
            let expected = mesh.hit(ray)?.distance, found = tree.hit(ray, within: 1000)
            #expect((expected == nil) == (found == nil))
            if let expected, let found { #expect(abs(expected - found) < 1e-3) }
        }
    }

    /// Rays toward the edges and corners of tiles are the hardest ones, because the boxes around tiles are flat.
    @Test func theTreeFindsTheEdgesOfTiles() {
        var mesh = Mesh()
        for step in 0..<12 { box(.one, at: SIMD3(Float(step * 7 % 5), Float(step % 4), Float(step * 3 % 7)), in: &mesh) }
        let tree = TriangleTree([mesh])
        var generator = SeededGenerator(seed: 11)
        for face in mesh.faces.indices {
            let points = mesh.positions(of: face)
            for corner in points.indices {
                for share in [Float(0), 0.25, 0.5, 0.8] {
                    let target = simd_mix(points[corner], points[(corner + 1) % points.count], SIMD3(repeating: share))
                    let origin = SIMD3<Float>.random(in: -6...12, using: &generator), distance = simd_distance(origin, target)
                    let ray = Ray(origin: origin, direction: (target - origin) / distance)
                    // The look at every tile may miss an edge too, but the tree must never know less.
                    if let expected = mesh.hit(ray)?.distance { #expect(abs((tree.hit(ray, within: 1000) ?? .infinity) - expected) < 1e-3) }
                }
            }
        }
    }

    @Test func colorsAreMixedFromTheStartOfAStroke() {
        var mesh = box(1, 1, 1)
        let base = mesh
        for _ in 0..<5 { mesh.tint(.black, amounts: [0: SIMD4(0.5, 0, 0, 0)], over: base) }
        let tints = (0..<4).map { mesh.faces[0].tint(at: $0).r }.sorted()
        #expect(tints == [128, 255, 255, 255])
    }
}

/// Random numbers that are the same in every run, so that a failure can be looked at again.
struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return value ^ (value >> 31)
    }
}
