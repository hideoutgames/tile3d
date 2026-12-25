import CoreGraphics
import Foundation
import Testing
import simd
@testable import Tile3D

struct SurfaceTests {
    private let red = RGBA(r: 255, g: 0, b: 0, a: 255)

    /// A row of tiles standing upright, each one unit wide, all showing the same tile of the starter sheet unless told otherwise.
    private func wall(columns: Int, rows: Int = 1, tile: (Int, Int) -> PixelPoint = { _, _ in PixelPoint(x: 0, y: 0) }) -> Project {
        var project = Project.starter()
        let sheet = project.sheets[0].id
        for row in 0..<rows {
            for column in 0..<columns {
                let x = Float(column), y = Float(row), place = tile(column, row), left = Float(place.x * 16), top = Float(place.y * 16)
                project.layers[0].mesh.setFace(
                    [SIMD3(x, y, 0), SIMD3(x + 1, y, 0), SIMD3(x + 1, y + 1, 0), SIMD3(x, y + 1, 0)],
                    uv: [SIMD2(left, top + 16), SIMD2(left + 16, top + 16), SIMD2(left + 16, top), SIMD2(left, top)], sheet: sheet)
            }
        }
        return project
    }

    private func surface(_ project: Project) -> Surface {
        var surface = Surface()
        surface.update(project)
        return surface
    }

    /// Looks straight at the wall, where one unit is 100 points wide and the origin is at the bottom left.
    private func ray(_ point: CGPoint) -> Ray { Ray(origin: SIMD3(Float(point.x) / 100, Float(point.y) / 100, 5), direction: SIMD3(0, 0, -1)) }

    private func stroke(_ project: Project, size: Int = 1, makesUnique: Bool = false) -> SurfaceStroke {
        SurfaceStroke(
            project, ink: Ink(effect: .color(red)), tip: BrushTip(size: size), isThin: size == 1,
            pixelLayers: [project.sheets[0].id: project.sheets[0].layers[0].id], makesUnique: makesUnique)
    }

    // MARK: Picking

    @Test func theTreeFindsTheSameFacesAsATest() {
        var mesh = Mesh()
        let sheet = UUID()
        for index in 0..<120 {
            let place = SIMD3(Float(index % 7), Float(index / 7 % 5), Float(index / 35)) * 1.5
            mesh.addBlock(at: place, size: 1, uv: { _ in [.zero, SIMD2(16, 0), SIMD2(16, 16), SIMD2(0, 16)] }, sheet: sheet)
        }
        let tree = FaceTree(mesh)
        var random = SeededGenerator(seed: 5), hits = 0
        for _ in 0..<600 {
            let origin = SIMD3<Float>.random(in: -15...25, using: &random), target = SIMD3<Float>.random(in: 0...9, using: &random)
            let ray = Ray(origin: origin, direction: simd_normalize(target - origin))
            let fast = tree.hit(ray), slow = mesh.hit(ray)
            #expect((fast == nil) == (slow == nil))
            guard let fast, let slow else { continue }
            hits += 1
            #expect(abs(fast.distance - slow.distance) < 1e-3)
        }
        #expect(hits > 200)
        #expect(FaceTree(Mesh()).hit(Ray(origin: .zero, direction: .up)) == nil)
    }

    @Test func raysAlongAnAxisHitFlatBoxes() {
        let project = wall(columns: 9, rows: 9)
        let surface = surface(project)
        for x in 0..<9 {
            for y in 0..<9 { #expect(surface.spot(ray(CGPoint(x: x * 100 + 50, y: y * 100 + 50))) != nil) }
        }
    }

    @Test func ofFacesInTheSamePlaceTheVisibleOneIsFound() {
        var project = wall(columns: 2)
        let first = project.layers[0]
        project.layers += (1...3).map { index in
            var copy = first
            (copy.id, copy.name) = (UUID(), "\(index)")
            return copy
        }
        #expect(surface(project).spot(ray(CGPoint(x: 50, y: 50)))?.layer == project.layers[3].id)
        project.layers[3].isVisible = false
        #expect(surface(project).spot(ray(CGPoint(x: 50, y: 50)))?.layer == project.layers[2].id)
        // The same within one mesh, where the later face covers the earlier one.
        var doubled = Mesh(vertices: first.mesh.vertices, faces: first.mesh.faces + first.mesh.faces)
        doubled.setPosition(doubled.position(0), of: 0)
        #expect(FaceTree(doubled).hit(ray(CGPoint(x: 50, y: 50)))?.face == 2)
    }

    // MARK: Brush

    @Test func aBrushOnABorderReachesTheNextFace() {
        let project = wall(columns: 2)
        let tree = surface(project).trees[project.layers[0].id]!
        let pixels = tree.pixels(under: BrushTip(size: 4), at: FacePixel(face: 0, pixel: PixelPoint(x: 15, y: 8)))
        #expect(pixels.count == 16)
        #expect(Set(pixels.filter { $0.face == 0 }.map(\.pixel.x)) == [14, 15])
        #expect(Set(pixels.filter { $0.face == 1 }.map(\.pixel.x)) == [0, 1])
        #expect(Set(pixels.map(\.pixel.y)) == [7, 8, 9, 10])
    }

    @Test func aBrushFoldsAroundTheEdgeOfABlock() {
        var mesh = Mesh()
        mesh.addBlock(at: .zero, size: 1, uv: { _ in [SIMD2(0, 16), SIMD2(16, 16), SIMD2(16, 0), SIMD2(0, 0)] }, sheet: UUID())
        let tree = FaceTree(mesh)
        let ray = Ray(origin: SIMD3(0.5, 0.5, 5), direction: SIMD3(0, 0, -1))
        let front = tree.hit(ray)!.face
        // At the middle of an edge the brush covers two sides, at a corner three.
        let edge = tree.pixels(under: BrushTip(size: 6), at: FacePixel(face: front, pixel: PixelPoint(x: 15, y: 8)))
        #expect(edge.count == 36)
        #expect(Set(edge.map(\.face)).count == 2)
        let corner = tree.pixels(under: BrushTip(size: 6), at: FacePixel(face: front, pixel: PixelPoint(x: 15, y: 0)))
        #expect(Set(corner.map(\.face)).count == 3)
        #expect(Set(corner).count == corner.count)
    }

    @Test func turnedNeighborsAreCoveredInTheRightPlace() {
        var project = wall(columns: 2)
        project.layers[0].mesh.turnTexture(of: [1])
        let tree = surface(project).trees[project.layers[0].id]!
        let pixels = tree.pixels(under: BrushTip(size: 4), at: FacePixel(face: 0, pixel: PixelPoint(x: 15, y: 8)))
        #expect(pixels.count == 16)
        // The border now lies along another side of the tile, but two rows of it are still covered.
        let other = pixels.filter { $0.face == 1 }.map(\.pixel)
        #expect(other.count == 8)
        #expect(Set(other.map(\.y)) == [0, 1] || Set(other.map(\.y)) == [14, 15])
    }

    @Test func pixelsOfTrianglesStayOnTheirTile() {
        var project = Project.starter()
        project.layers[0].mesh.setFace([.zero, .right, .up], uv: [SIMD2(16, 32), SIMD2(32, 32), SIMD2(16, 16)], sheet: project.sheets[0].id)
        let tree = surface(project).trees[project.layers[0].id]!
        let pixels = tree.pixels(under: BrushTip(size: 16), at: FacePixel(face: 0, pixel: PixelPoint(x: 23, y: 23)))
        #expect(pixels.allSatisfy { $0.pixel.x >= 16 && $0.pixel.y >= 16 && $0.pixel.x < 32 && $0.pixel.y < 32 })
        // Everything on and below the diagonal, and nothing above it.
        #expect(pixels.count == 16 * 17 / 2)
    }

    // MARK: Paths

    @Test func fastStrokesLeaveNoGaps() {
        let project = wall(columns: 6)
        let surface = surface(project)
        let start = CGPoint(x: 40, y: 30), end = CGPoint(x: 560, y: 70)
        let path = surface.path(from: (start, surface.spot(ray(start))), to: end) { surface.spot(ray($0)) }
        #expect(path.allSatisfy { $0 != nil })
        // Every column of pixels between both ends appears, on all faces that were crossed.
        let columns = Set(path.compactMap { $0.map { $0.at.face * 16 + $0.at.pixel.x } })
        #expect(columns.isSuperset(of: Set(7...89)))
    }

    @Test func pathsLeaveAndComeBack() {
        let project = wall(columns: 1)
        let surface = surface(project)
        let path = surface.path(from: (CGPoint(x: -200, y: 50), nil), to: CGPoint(x: 300, y: 50)) { surface.spot(ray($0)) }
        #expect(Set(path.compactMap { $0?.at.pixel.x }).count == 16)
        #expect(path.first == .some(nil) && path.last == .some(nil))
    }

    @Test func reflectionsNeedACounterpart() {
        var project = wall(columns: 2)
        let reflection = Reflection(across: [0], at: .zero)
        #expect(surface(project).reflection(ray(CGPoint(x: 50, y: 50)), reflection) == nil)
        project.layers[0].mesh.updateVertices(project.layers[0].mesh.vertices.indices) { $1.position.x -= 1 }
        let other = surface(project).reflection(ray(CGPoint(x: 25, y: 50)), reflection)
        #expect(other?.at.face == 0 && other?.at.pixel.x == 12)
    }

    // MARK: Unique tiles

    @Test func strokesChangeEveryFaceWithTheSameTile() {
        let project = wall(columns: 3)
        let surface = surface(project)
        var stroke = stroke(project)
        stroke.add([surface.spot(ray(CGPoint(x: 50, y: 50)))], on: surface)
        #expect(stroke.project.sheets[0].layers[0].image[8, 8] == red)
        #expect(stroke.project.sheets[0].height == project.sheets[0].height)
        #expect(Set(stroke.bystanders(limit: 10).map(\.face)) == [1, 2])
    }

    @Test func uniqueTilesLeaveOtherFacesAlone() {
        let project = wall(columns: 3)
        let surface = surface(project)
        var stroke = stroke(project)
        stroke.add([surface.spot(ray(CGPoint(x: 150, y: 50)))], on: surface)
        let result = stroke.withUniqueTiles(), old = project.sheets[0], new = result.sheets[0]
        // The starter sheet is full, so it grows downward. Nothing that was there moves.
        #expect(new.height > old.height && new.width == old.width)
        #expect(new.layers[0].image.cropped(to: old.bounds).pixels == old.layers[0].image.pixels)
        #expect(result.layers[0].mesh.faces[0] == project.layers[0].mesh.faces[0])
        let area = result.layers[0].mesh.faces[1].pixelArea
        #expect(area.width == 16 && area.y >= old.height)
        #expect(new.layers[0].image.cropped(to: area).pixels.count { $0 == red } == 1)
        #expect(result.faces(sharingTileWith: FaceID(layer: result.layers[0].id, face: 1)).isEmpty)
    }

    @Test func unusedTilesAreFilledBeforeTheSheetGrows() {
        var project = wall(columns: 2)
        project.sheets[0].layers[0].image.clear(PixelRect(x: 48, y: 16, width: 16, height: 16))
        #expect(project.makeUnique(FaceID(layer: project.layers[0].id, face: 0)) == PixelPoint(x: 48, y: 16))
        #expect(project.sheets[0].height == 128)
        #expect(project.sheets[0].layers[0].image[50, 20] == project.sheets[0].layers[0].image[2, 4])
    }

    @Test func hiddenPixelsKeepATileFromBeingReused() {
        var project = wall(columns: 2)
        project.sheets[0].layers[0].image.clear(PixelRect(x: 48, y: 16, width: 16, height: 16))
        var hidden = PixelLayer(name: "", image: PixelImage(width: 128, height: 128))
        hidden.isVisible = false
        hidden.image[50, 20] = red
        project.sheets[0].layers.append(hidden)
        #expect((project.makeUnique(FaceID(layer: project.layers[0].id, face: 0))?.y ?? 0) >= 128)
    }

    /// The picture may end in the middle of a row. What is there stays, and the copy goes below it.
    @Test func sheetsWithHalfARowGrowToo() throws {
        var project = Project.starter()
        project.sheets = [Sheet(name: "Odd", image: PixelImage(width: 40, height: 40, fill: .black), tileSize: 16)]
        project.layers[0].mesh.addBlock(at: .zero, size: 1, uv: { _ in [SIMD2(0, 16), SIMD2(16, 16), SIMD2(16, 0), .zero] }, sheet: project.sheets[0].id)
        let moved = project.makeUnique(FaceID(layer: project.layers[0].id, face: 0)), way = try #require(moved)
        #expect(way == PixelPoint(x: 0, y: 48) && project.sheets[0].height == 64)
        #expect(project.sheets[0].composite[8, 39].a == 255 && project.sheets[0].composite[8, 44].a == 0 && project.sheets[0].composite[8, 50].a == 255)
    }

    @Test func paintingUniqueFacesOneByOneGivesTheSameResult() {
        let project = wall(columns: 4)
        let surface = surface(project)
        var direct = stroke(project, size: 3, makesUnique: true), later = stroke(project, size: 3)
        let start = CGPoint(x: 60, y: 40), path = surface.path(from: (start, surface.spot(ray(start))), to: CGPoint(x: 330, y: 60)) { surface.spot(ray($0)) }
        direct.add(path, on: surface)
        later.add(path, on: surface)
        let a = direct.project, b = later.withUniqueTiles()
        #expect(a.sheets[0].layers[0].image.pixels == b.sheets[0].layers[0].image.pixels)
        #expect(a.layers[0].mesh.faces.map(\.uv) == b.layers[0].mesh.faces.map(\.uv))
        // All four faces were touched, and the last one can keep the tile that nobody else shows any more.
        #expect(Set(a.layers[0].mesh.faces.map { $0.pixelArea }).count == 4)
        #expect(a.sheets[0].layers[0].image.pixels.count { $0 == red } == later.marks.values.reduce(0) { $0 + $1.count })
    }

    @Test func trianglesThatShareATileButNoPixelsAreNotShared() {
        var project = Project.starter()
        let sheet = project.sheets[0].id
        project.layers[0].mesh.setFace([.zero, .right, .up], uv: [SIMD2(0, 16), SIMD2(16, 16), SIMD2(0, 0)], sheet: sheet)
        project.layers[0].mesh.setFace([.right, .right + .up, .up], uv: [SIMD2(16, 16), SIMD2(16, 0), SIMD2(0, 0)], sheet: sheet)
        #expect(project.faces(sharingTileWith: FaceID(layer: project.layers[0].id, face: 0)).isEmpty)
    }

    @Test func thinLinesOnTheModelLoseTheirCorners() {
        let project = wall(columns: 1)
        let surface = surface(project)
        func spot(_ x: Int, _ y: Int) -> SurfaceSpot? { surface.spot(ray(CGPoint(x: (Double(x) + 0.5) * 6.25, y: 100 - (Double(y) + 0.5) * 6.25))) }
        var stroke = stroke(project)
        for (x, y) in [(2, 2), (3, 2), (3, 3), (4, 3), (4, 4)] { stroke.add([spot(x, y)], on: surface) }
        let image = stroke.project.sheets[0].layers[0].image
        #expect(image[2, 2] == red && image[3, 3] == red && image[4, 4] == red)
        #expect(image[3, 2] == project.sheets[0].layers[0].image[3, 2] && image[4, 3] == project.sheets[0].layers[0].image[4, 3])
        #expect(stroke.marks.values.first?.count == 3)
    }

    // MARK: Several objects

    /// A second wall of two tiles stands to the right. The middle of its object is where they meet.
    private func scene(tile: PixelPoint = PixelPoint(x: 0, y: 0)) -> Project {
        var project = wall(columns: 2), layer = wall(columns: 2) { _, _ in tile }.layers[0]
        layer.id = UUID()
        layer.mesh.updateVertices(layer.mesh.vertices.indices) { $1.position.x += 5 }
        for face in layer.mesh.faces.indices { layer.mesh.update(face: face) { $0.sheet = project.sheets[0].id } }
        project.objects.append(SceneObject(name: "Second", origin: SIMD3(6, 0, 0), layers: [layer]))
        project.sheets[0].layers[0].image.clear(PixelRect(x: 48, y: 16, width: 16, height: 16))
        return project
    }

    /// A place on the left tile of the second wall.
    private var place: Ray { ray(CGPoint(x: 525, y: 47)) }

    @Test func theBrushReachesOtherObjects() throws {
        let project = scene(), surface = surface(project), second = project.objects[1].layers[0].id
        let spot = try #require(surface.spot(place))
        #expect(spot.layer == second && spot.at.pixel == PixelPoint(x: 4, y: 8))
        let other = surface.reflection(place, Reflection(across: [0], at: SIMD3(6, 0, 0)))
        #expect(other?.at.face != spot.at.face && other?.at.pixel == PixelPoint(x: 12, y: 8))
        var hidden = project
        hidden.objects[1].isVisible = false
        #expect(self.surface(hidden).spot(place) == nil)

        var stroke = stroke(project)
        stroke.add([spot], on: surface)
        #expect(Set(stroke.bystanders(limit: 10).map(\.layer)) == [project.layers[0].id, second])
        let result = stroke.withUniqueTiles()
        #expect(result.objects[0].layers[0].mesh.faces == project.objects[0].layers[0].mesh.faces)
        let changed = zip(result.objects[1].layers[0].mesh.faces, project.objects[1].layers[0].mesh.faces).filter { $0 != $1 }
        #expect(changed.count == 1 && changed.first?.0.pixelArea == PixelRect(x: 48, y: 16, width: 16, height: 16))
        #expect(result.sheets[0].layers[0].image[48 + 4, 16 + 8] == red)
    }

    @Test func tilesOfOtherObjectsAreInUse() {
        // The only empty tile is shown by the second object, so a face of the first one cannot have it.
        var project = scene(tile: PixelPoint(x: 3, y: 1))
        #expect(project.usedTiles(of: project.sheets[0]) == [PixelPoint(x: 0, y: 0), PixelPoint(x: 3, y: 1)])
        #expect((project.makeUnique(FaceID(layer: project.layers[0].id, face: 0))?.y ?? 0) >= 128)
    }

    @Test func swappedTilesTakeEveryObjectAlong() {
        var project = scene(tile: PixelPoint(x: 3, y: 1))
        project.swapTiles(PixelPoint(x: 3, y: 1), PixelPoint(x: 5, y: 6), sheet: 0)
        #expect(project.objects[1].layers[0].mesh.faces.allSatisfy { $0.pixelArea == PixelRect(x: 80, y: 96, width: 16, height: 16) })
        #expect(project.objects[0].layers[0].mesh.faces.allSatisfy { $0.pixelArea == PixelRect(x: 0, y: 0, width: 16, height: 16) })
    }

    // MARK: Tiles

    @Test func swappingTilesLeavesTheModelAsItLooks() {
        var project = wall(columns: 2) { column, _ in PixelPoint(x: column * 2, y: column) }
        func look(_ project: Project) -> [[RGBA]] {
            project.layers[0].mesh.faces.map { project.sheets[0].composite.cropped(to: $0.pixelArea).pixels }
        }
        let before = look(project), first = project.sheets[0].layers[0].image[0, 0], second = project.sheets[0].layers[0].image[3 * 16, 5 * 16]
        project.swapTiles(PixelPoint(x: 0, y: 0), PixelPoint(x: 3, y: 5), sheet: 0)
        #expect(look(project) == before)
        #expect(project.sheets[0].layers[0].image[0, 0] == second && project.sheets[0].layers[0].image[3 * 16, 5 * 16] == first)
        #expect(project.usedTiles(of: project.sheets[0]) == [PixelPoint(x: 3, y: 5), PixelPoint(x: 2, y: 1)])
    }
}
