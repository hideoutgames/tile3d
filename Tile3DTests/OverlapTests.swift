import Foundation
import simd
import Testing
@testable import Tile3D

/// Points and tiles that lie on top of each other become one.
struct OverlapTests {
    private static let uv: [SIMD2<Float>] = [SIMD2(0, 16), SIMD2(16, 16), SIMD2(16, 0), .zero]
    private static let sheet = UUID()
    private static let pixel: Float = 1 / 16

    private func box(_ size: SIMD3<Int> = .one, at place: SIMD3<Float> = .zero) -> Mesh {
        var mesh = Mesh()
        mesh.addBlocks(at: place, count: size, size: 1, uv: { _, _ in Self.uv }, sheet: Self.sheet)
        return mesh
    }

    /// Loose tiles, each with points of its own.
    private func tiles(_ corners: [[SIMD3<Float>]]) -> Mesh {
        var mesh = Mesh()
        for points in corners {
            var face = Face(corners: SIMD4(repeating: -1), uv: .zero, sheet: Self.sheet)
            for corner in points.indices {
                face[corner] = corner
                face.setUV(Self.uv[corner], at: corner)
            }
            mesh.append(Mesh(vertices: points.map { Vertex(position: $0) }, faces: [face]))
        }
        return mesh
    }

    /// Tiles in the plane between left and right, which look to the right.
    private func wall(_ columns: Int, _ rows: Int) -> [[SIMD3<Float>]] {
        (0..<columns).flatMap { z in (0..<rows).map { y in [SIMD3<Float>(0, 0, 1), SIMD3(0, 0, 0), SIMD3(0, 1, 0), SIMD3(0, 1, 1)].map { $0 + SIMD3(0, Float(y), Float(z)) } } }
    }

    private func together(_ meshes: Mesh...) -> Mesh { meshes.reduce(into: Mesh()) { $0.append($1) } }

    private func join(_ mesh: Mesh, pixels: Float = 0.5, only points: Set<Int>? = nil, mirror: Mirror? = nil) -> Mesh.Joined? {
        mesh.joiningOverlaps(within: pixels * Self.pixel, among: Set(mesh.faces.indices), only: points, pixel: Self.pixel, mirror: mirror)
    }

    private func isClosed(_ mesh: Mesh) -> Bool { EdgeTable(mesh).borders.isEmpty }

    // MARK: Tiles

    @Test(arguments: [SIMD3<Int>.one, SIMD3(2, 3, 3), SIMD3(1, 4, 5)]) func boxesSideBySideBecomeOne(_ size: SIMD3<Int>) throws {
        let mesh = together(box(size), box(size, at: SIMD3(Float(size.x), 0, 0))), joined = try #require(join(mesh)), wall = size.y * size.z
        #expect(joined.tileCount == wall * 2 && joined.pointCount == (size.y + 1) * (size.z + 1))
        #expect(joined.mesh.pieces.count == 1 && isClosed(joined.mesh))
        // The same as if one block had been added to the other.
        #expect(joined.mesh.faces.count == box(SIMD3(size.x * 2, size.y, size.z)).faces.count)
        #expect(joined.mesh.vertices.count == box(SIMD3(size.x * 2, size.y, size.z)).vertices.count)
        #expect(join(joined.mesh) == nil)
    }

    /// A small box in the corner of a larger one has something solid behind three of its sides.
    @Test func aBoxInACornerMeltsIn() throws {
        var step = box(SIMD3(3, 1, 3))
        step.addBlocks(at: SIMD3(0, 1, 0), count: SIMD3(1, 2, 3), size: 1, uv: { _, _ in Self.uv }, sheet: Self.sheet)
        #expect(isClosed(step))
        let joined = try #require(join(together(step, box(at: SIMD3(1, 1, 1)))))
        #expect(joined.tileCount == 4 && isClosed(joined.mesh) && joined.mesh.pieces.count == 1)
    }

    @Test(arguments: [1, 3]) func leavesWithTwoSidesStay(_ size: Int) throws {
        let front = tiles(wall(size, size)), back = tiles(wall(size, size).map { [$0[0], $0[3], $0[2], $0[1]] })
        let joined = try #require(join(together(front, back)))
        #expect(joined.tileCount == 0 && joined.mesh.faces.count == size * size * 2 && joined.mesh.vertices.count == (size + 1) * (size + 1))
        // Even on a pole, or with one side on a wall.
        let pole = box(SIMD3(1, 5, 1), at: SIMD3(-0.5, 0, -1)), flag = try #require(join(together(front, back, pole)))
        #expect(flag.tileCount == 0 && flag.mesh.faces.count == size * size * 2 + pole.faces.count)
    }

    /// People stand inside of a room, so its walls look at them. The one between two rooms has two sides that both can be seen.
    @Test func wallsBetweenRoomsStay() throws {
        var rooms = together(box(SIMD3(2, 2, 2)), box(SIMD3(2, 2, 2), at: SIMD3(2, 0, 0)))
        rooms.flip(Set(rooms.faces.indices))
        let joined = try #require(join(rooms))
        #expect(joined.tileCount == 0 && joined.mesh.faces.count == rooms.faces.count && joined.mesh.pieces.count == 1)
    }

    /// Without the tile and the bottom, somebody could look into the box from below.
    @Test func aBoxOnATileStaysClosed() throws {
        func floor(_ size: Int) -> Mesh {
            tiles((0..<size).flatMap { x in (0..<size).map { z in [SIMD3<Float>(0, 0, 1), SIMD3(1, 0, 1), SIMD3(1, 0, 0), SIMD3(0, 0, 0)].map { $0 + SIMD3(Float(x), 0, Float(z)) } } })
        }
        let single = try #require(join(together(floor(1), box())))
        #expect(single.tileCount == 0 && single.mesh.faces.count == 7)
        // In the middle of a larger floor the surface goes on around it.
        let middle = try #require(join(together(floor(3), box(at: SIMD3(1, 0, 1)))))
        #expect(middle.tileCount == 2 && middle.mesh.faces.count == 9 + 6 - 2)
        #expect(EdgeTable(middle.mesh).borders.count == 12)
    }

    @Test func theUpperTileStays() throws {
        var mesh = tiles(Array(repeating: wall(1, 1)[0], count: 3))
        for (index, x) in [Float(0), 32, 64].enumerated() { mesh.update(face: index) { face in for corner in 0..<4 { face.setUV(Self.uv[corner] + SIMD2(x, 0), at: corner) } } }
        let joined = try #require(join(mesh))
        #expect(joined.tileCount == 2 && joined.pointCount == 8 && joined.mesh.faces.count == 1 && joined.mesh.faces[0].uvBounds.min.x == 64)
        #expect(joined.faces == [nil, nil, 0])
        // With points in common there is nothing to join but the tiles.
        var twice = tiles(wall(1, 1))
        twice.edit { _, faces in faces.append(faces[0]) }
        let one = try #require(join(twice))
        #expect(one.pointCount == 0 && one.tileCount == 1 && one.mesh.faces.count == 1)
        #expect(join(one.mesh) == nil)
    }

    // MARK: Points

    /// The points of a tile, moved by some pixels.
    private func moved(_ corners: [SIMD3<Float>], _ pixels: SIMD3<Float>) -> [SIMD3<Float>] { corners.map { $0 + pixels * Self.pixel } }

    @Test func pointsMeetOnTheGrid() throws {
        let corners = wall(2, 1), near = tiles([moved(corners[0], SIMD3(0.3, 0, 0.1)), corners[1]])
        let joined = try #require(join(near))
        #expect(joined.pointCount == 2 && joined.mesh.vertices.count == 6)
        let shared = joined.mesh.vertices.filter { $0.position.z == 1 }
        #expect(shared.count == 2 && shared.allSatisfy { $0.position.x == 0 })
        // The points that met nobody are where they were.
        #expect(joined.mesh.vertices.count { $0.position.x > 0 } == 2)
        #expect(join(tiles([moved(corners[0], SIMD3(0.5, 0, 0)), corners[1]])) == nil)
        #expect(join(tiles([moved(corners[0], SIMD3(1, 0, 0)), corners[1]]), pixels: 1) == nil)
        #expect(join(tiles([moved(corners[0], SIMD3(1, 0, 0)), corners[1]]), pixels: 1.5)?.pointCount == 2)
        // Without any distance only what is in the very same place.
        #expect(join(near, pixels: 0) == nil && join(tiles(corners), pixels: 0)?.pointCount == 2)
    }

    @Test func tilesThatCollapseAreGone() throws {
        let corners = wall(1, 1)[0]
        // One side is shorter than the distance, so the tile becomes a triangle. Another one is that thin everywhere.
        let step = SIMD3<Float>(0, 0, Self.pixel)
        let wedge = [corners[0], corners[1], corners[2], corners[2] + step], thin = [corners[1], corners[1] - step, corners[2] - step, corners[2]]
        let joined = try #require(join(tiles([wedge, thin]), pixels: 1.5))
        #expect(joined.mesh.faces.count == 1 && joined.mesh.faces[0].count == 3 && joined.faces == [0, nil])
        #expect(joined.mesh.vertices.count == 3 && joined.tileCount == 0)
    }

    /// In a row of points with little space between them, each has a close neighbor. They still do not all end up in one place.
    @Test func longRowsDoNotCollapse() throws {
        func strip(_ step: Int) -> [SIMD3<Float>] {
            let near = Float(step + 1) * Self.pixel, far = Float(step) * Self.pixel
            return [SIMD3(0, 0, near), SIMD3(0, 0, far), SIMD3(0, 2, far), SIMD3(0, 2, near)]
        }
        let row = (0..<40).map(strip)
        let joined = try #require(join(tiles(row), pixels: 1.5))
        let places = Set(joined.mesh.vertices.map { $0.position }), bounds = try #require(joined.mesh.bounds), length = bounds.max.z - bounds.min.z
        #expect(places.count == joined.mesh.vertices.count && length >= 38 * Self.pixel)
        #expect(joined.mesh.faces.count == 20 || joined.mesh.faces.count == 19)
    }

    @Test func onlyWhatWasSelectedIsJoined() throws {
        let corners = wall(3, 1), mesh = tiles(corners)
        // The lower corner between the first and the second tile.
        let chosen = mesh.vertices.indices.first { mesh.position($0) == SIMD3(0, 0, 1) }!
        let joined = try #require(join(mesh, only: [chosen]))
        #expect(joined.pointCount == 1 && joined.mesh.vertices.count == 11)
        #expect(joined.vertices[chosen] >= 0 && Set(joined.vertices).count == 11)
        // Tiles somewhere else stay, even if there are two of them.
        let doubled = tiles(corners + [corners[2]])
        #expect(join(doubled, only: [chosen])?.mesh.faces.count == 4 && join(doubled)?.mesh.faces.count == 3)
    }

    /// Both sides of a mirror stay the same, and what is close to it meets on it.
    @Test func bothSidesOfAMirrorJoinTheSameWay() throws {
        let mirror = Mirror(axes: [0], place: SIMD3(0.5 * Self.pixel, 0, 0)), other = mirror.reflections[0]
        var random = SeededGenerator(seed: 11)
        for _ in 0..<40 {
            let half = (0..<12).map { _ -> [SIMD3<Float>] in
                let place = SIMD3<Float>.random(in: 0...24, using: &random).rounded(.down) * Self.pixel + SIMD3(0.5 * Self.pixel, 0, 0)
                return [SIMD3<Float>(0, 0, 0), SIMD3(6, 0, 0), SIMD3(6, 6, 0), SIMD3(0, 6, 0)].map { corner in
                    let shift = (SIMD3<Float>.random(in: -2...2, using: &random) * 4).rounded(.towardZero) / 4
                    return simd_max(place + (corner + shift) * Self.pixel, SIMD3(0.5 * Self.pixel, -9, -9))
                }
            }
            let mesh = tiles(half + half.map { $0.reversed().map { other($0) } })
            let joined = join(mesh, pixels: 2.5, mirror: mirror)?.mesh ?? mesh
            #expect(joined.missing(across: mirror).isEmpty)
        }
    }

    /// Whatever the model looks like: afterwards no two points are closer than the distance, and doing it again changes nothing.
    @Test(arguments: [Float(0.5), 1, 3, 9]) func nothingOverlapsAfterwards(_ pixels: Float) throws {
        var random = SeededGenerator(seed: UInt64(pixels * 10)), mesh = Mesh()
        for _ in 0..<300 {
            let place = (SIMD3<Float>.random(in: -3...3, using: &random) * 32).rounded(.toNearestOrAwayFromZero) / 32, size = SIMD3<Float>.random(in: 0.1...1, using: &random)
            let corners = [.zero, SIMD3(size.x, 0, 0), SIMD3(size.x, size.y, 0), SIMD3(0, size.y, size.z)].map { place + $0 }
            // Every tile is there twice, not quite in the same place.
            mesh.append(tiles([corners, corners.map { $0 + SIMD3<Float>.random(in: -0.01...0.01, using: &random) }]))
        }
        let joined = try #require(join(mesh, pixels: pixels)), points = joined.mesh.vertices.map(\.position)
        for first in points.indices { for second in points.indices.dropFirst(first + 1) { #expect(simd_distance(points[first], points[second]) > pixels * Self.pixel * 0.97) } }
        #expect(Set(points).isSubset(of: mesh.vertices.map(\.position)))
        #expect(joined.mesh.isSound && joined.mesh.faces.allSatisfy { Set($0.indices).count == $0.count })
        // Points only give way to others nearby.
        for (old, new) in joined.vertices.enumerated() where new >= 0 { #expect(simd_distance(mesh.position(old), points[new]) < pixels * Self.pixel) }
        let again = join(joined.mesh, pixels: pixels)
        #expect(again == nil || again?.pointCount == 0)
    }

    @Test func largeModelsTakeAMoment() throws {
        var mesh = Mesh()
        for x in 0..<58 { for z in 0..<58 { mesh.append(box(at: SIMD3(Float(x), Float((x * z) % 3), Float(z)))) } }
        #expect(mesh.faces.count > 20_000)
        for pixels in [Float(0.5), 8, 400] {
            var joined: Mesh.Joined?
            let time = ContinuousClock().measure { joined = join(mesh, pixels: pixels) }
            print("OVERLAPS \(mesh.faces.count) tiles within \(pixels) px: \(time.formatted(.units(allowed: [.milliseconds], fractionalPart: .show(length: 1)))), \(joined?.mesh.faces.count ?? 0) left")
            #expect(time < .milliseconds(400))
        }
    }
}

/// The tool in the menus, for everything that can be selected.
@MainActor struct MergeOverlappingTests {
    private static let uv: [SIMD2<Float>] = [SIMD2(0, 16), SIMD2(16, 16), SIMD2(16, 0), .zero]
    private let editor: Editor
    private var modeling: ModelingController { editor.modeling }
    private var mesh: Mesh { editor.activeLayer!.mesh }

    /// Two crates side by side in one layer, two more in another one, and an object with a crate at the same place.
    init() {
        var project = Project.starter()
        let sheet = project.sheets[0].id
        func crate(_ x: Float, _ y: Float = 0) -> Mesh {
            var mesh = Mesh()
            mesh.addBlock(at: SIMD3(x, y, 0), size: 1, uv: { _ in Self.uv }, sheet: sheet)
            return mesh
        }
        project.layers[0].mesh.append(crate(0))
        project.layers[0].mesh.append(crate(1))
        project.layers.append(ModelLayer(name: "Upper", mesh: crate(0, 1)))
        project.layers[1].mesh.append(crate(1, 1))
        var other = SceneObject.empty(named: "Other")
        other.layers[0].mesh = crate(0)
        project.objects.append(other)
        editor = Editor(document: ProjectDocument(project: project))
        editor.activeLayerID = project.layers[0].id
        editor.modeling.tool = .select
        editor.modeling.elementKind = .object
        editor.modeling.clearSelection()
        CanvasSettings.shared.clipsTexture = false
    }

    private func merge(_ selection: ModelSelection, _ kind: ElementKind) {
        modeling.elementKind = kind
        modeling.selection = selection
        editor.inOneStep { modeling.mergeOverlapping() }
    }

    private var counts: [Int] { editor.project.allLayers.map(\.mesh.faces.count) }
    private var notice: String { editor.notice.map { String(localized: $0.text) } ?? "" }

    @Test func wholeThingsAreJoinedLayerByLayer() {
        #expect(counts == [12, 12, 6])
        merge(ModelSelection(layers: [editor.project.layers[1].id]), .object)
        #expect(counts == [12, 10, 6] && modeling.selection.layers.count == 1)
        editor.undo()
        merge(ModelSelection(objects: Set(editor.project.objects.map(\.id))), .object)
        // Layers and objects never melt into each other.
        #expect(counts == [10, 10, 6] && modeling.selection.objects.count == 2)
        #expect(notice == "8 points joined")
        editor.undo()
        #expect(counts == [12, 12, 6] && editor.document.history.past.isEmpty)
    }

    @Test func partsBecomeOne() {
        #expect(editor.parts(of: editor.activeLayer!).count == 2)
        merge(ModelSelection(faces: Set(0..<6)), .object)
        #expect(counts == [12, 12, 6] && notice == "Nothing overlaps" && editor.document.history.past.isEmpty)
        merge(ModelSelection(faces: Set(0..<12)), .object)
        #expect(counts == [10, 12, 6] && editor.parts(of: editor.activeLayer!).count == 1)
        #expect(modeling.selection.faces == Set(0..<10) && modeling.takesParts)
        editor.undo()
        #expect(modeling.selection.faces == Set(0..<12))
    }

    @Test func pointsJoinWhateverTheyTouch() {
        // All points of the first crate reach the second one.
        merge(ModelSelection(points: Set(0..<8)), .point)
        #expect(counts == [10, 12, 6] && mesh.vertices.count == 12)
        #expect(modeling.selection.points.count == 8 && modeling.selection.points.allSatisfy { mesh.position($0).x <= 1 })
        editor.undo()
        let one = mesh.vertices.indices.first { mesh.position($0) == SIMD3(1, 1, 1) }!
        merge(ModelSelection(points: [one]), .point)
        #expect(counts == [12, 12, 6] && mesh.vertices.count == 15 && notice == "1 point joined")
        editor.undo()
        merge(ModelSelection(edges: [mesh.uniqueEdges.first { mesh.position($0.a).x == 1 && mesh.position($0.b).x == 1 }!]), .edge)
        #expect(mesh.vertices.count == 14 && modeling.selection.edges.count == 1)
        editor.undo()
        merge(ModelSelection(faces: Set(0..<6)), .face)
        #expect(counts == [10, 12, 6] && modeling.selection.faces.count == 5)
    }

    /// Right after the tap the distance can be changed, and everything together stays one step.
    @Test func theDistanceCanBeChanged() throws {
        editor.inOneStep { editor.changeMesh { $0.updateVertices(8..<16) { $1.position.x += 0.125 } } }
        merge(ModelSelection(faces: Set(0..<12)), .object)
        // Two pixels are too far, but the bar is there.
        #expect(notice == "Nothing overlaps" && counts[0] == 12)
        #expect(modeling.adjustableMerge?.amount == Transformation.Amount(value: 0.5, unit: .pixels) && modeling.showsAmounts)
        let steps = editor.document.history.past.count
        editor.inOneStep { modeling.setMergeDistance(2) }
        #expect(counts[0] == 12 && editor.document.history.past.count == steps)
        editor.inOneStep { modeling.setMergeDistance(2.5) }
        #expect(counts[0] == 10 && editor.document.history.past.count == steps + 1 && modeling.selection.faces.count == 10)
        editor.inOneStep { modeling.setMergeDistance(3) }
        #expect(counts[0] == 10 && editor.document.history.past.count == steps + 1)
        editor.inOneStep { modeling.setMergeDistance(1) }
        #expect(counts[0] == 12 && editor.document.history.past.count == steps && modeling.selection.faces.count == 12)
        editor.inOneStep { modeling.setMergeDistance(-4) }
        #expect(modeling.adjustableMerge?.distance == 0)
        editor.inOneStep { modeling.setMergeDistance(4) }
        editor.undo()
        #expect(counts[0] == 12 && modeling.adjustableMerge == nil)
        editor.redo()
        #expect(counts[0] == 10)
        // Another selection is another matter.
        modeling.clearSelection()
        #expect(!modeling.showsAmounts)
    }

    /// Points that are that far apart have nothing to do with each other.
    @Test(arguments: [1e45, 1e12, .infinity, .nan]) func theDistanceEndsSomewhere(_ number: Double) throws {
        merge(ModelSelection(faces: Set(0..<12)), .object)
        editor.inOneStep { modeling.setMergeDistance(number) }
        let distance = try #require(modeling.adjustableMerge?.distance)
        #expect(distance.isFinite && distance <= OverlapMerge.farthest)
        editor.inOneStep { modeling.setMergeDistance(0.5) }
        #expect(modeling.adjustableMerge?.distance == 0.5)
    }

    /// Shapes of a collision stay apart, unless somebody asks for it.
    @Test func shapesOfACollisionAreJoined() {
        let layer = editor.project.layers[0].id
        editor.inOneStep { editor.updateLayer(layer) { $0.collision = Collision() } }
        editor.activeLayerID = layer
        merge(ModelSelection(faces: Set(0..<12)), .object)
        #expect(counts[0] == 10 && editor.parts(of: editor.activeLayer!).count == 1)
    }

    @Test func theListOffersItToo() {
        let first = editor.project.activeObjectID, upper = editor.project.layers[1].id
        editor.mode = .rig
        modeling.tool = .tile
        editor.inOneStep { editor.mergeOverlapping(in: ModelSelection(layers: [upper])) }
        #expect(counts == [12, 10, 6] && editor.mode == .model && modeling.selection.layers == [upper] && modeling.adjustableMerge != nil)
        editor.inOneStep { editor.mergeOverlapping(in: ModelSelection(objects: [first])) }
        #expect(counts == [10, 10, 6] && modeling.selection.objects == [first])
        // A locked layer stays the way it is.
        editor.undo()
        editor.inOneStep { editor.setLocked(true, ModelSelection(layers: [editor.project.layers[0].id])) }
        editor.inOneStep { editor.mergeOverlapping(in: ModelSelection(layers: [editor.project.layers[0].id])) }
        #expect(counts == [12, 10, 6] && notice == "This layer is locked")
    }

    /// Hidden tiles take no part, and stay hidden when a point that they share moves.
    @Test func hiddenTilesStayOutOfIt() {
        modeling.elementKind = .object
        modeling.selection = ModelSelection(faces: Set(0..<6))
        editor.isolation.begin()
        #expect(editor.visibleProject.layers[0].mesh.faces.count == 6)
        editor.inOneStep { modeling.mergeOverlapping() }
        #expect(counts[0] == 12 && notice == "Nothing overlaps")
        editor.isolation.end()

        // Of one block, only the top can be seen, and it has a second tile a little above it.
        editor.inOneStep {
            editor.changeMesh { mesh in
                mesh = mesh.extracting(0..<6)
                let top = mesh.faces.indices.first { mesh.normal(of: $0).y > 0.5 }!
                var other = mesh.extracting([top])
                other.updateVertices(other.vertices.indices) { $1.position += SIMD3(0.01, 0.02, 0) }
                mesh.append(other)
                mesh.updateVertices(mesh.vertices(of: [top])) { $1.position.x += 0.02 }
            }
        }
        let shown = mesh.faces(where: { _, normal in normal.y > 0.5 })
        modeling.elementKind = .face
        modeling.selection = ModelSelection(faces: shown)
        editor.isolation.begin()
        editor.inOneStep { modeling.mergeOverlapping() }
        #expect(mesh.faces.count == 6 && mesh.vertices.count == 8 && EdgeTable(mesh).borders.isEmpty)
        #expect(editor.visibleProject.layers[0].mesh.faces.count == 1 && modeling.selection.faces.count == 1)
        editor.undo()
        #expect(editor.visibleProject.layers[0].mesh.faces.count == 2)
    }

    /// The other half joins the same way, although only one was selected.
    @Test func aMirrorJoinsBothSides() {
        editor.inOneStep {
            editor.changeMesh { mesh in
                let first = mesh
                mesh.append(first.reflected(Reflection(across: [0], at: SIMD3(3, 0, 0))))
            }
        }
        editor.mirror.axes = [0]
        editor.mirror.isOn = true
        editor.mirror.put(at: SIMD3(3, 0, 0))
        merge(ModelSelection(faces: Set(0..<12)), .face)
        #expect(counts[0] == 20 && modeling.selection.faces.count == 10 && modeling.isSymmetric)
    }
}
