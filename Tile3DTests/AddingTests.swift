import CoreGraphics
import Foundation
import simd
import Testing
@testable import Tile3D

/// New tiles that grow out of others, more points in between, and tiles that close what is open.
@MainActor struct AddingTests {
    private static let uv: [SIMD2<Float>] = [SIMD2(0, 16), SIMD2(16, 16), SIMD2(16, 0), .zero]
    private let sheet = UUID()

    private func box(_ places: [(SIMD3<Float>, SIMD3<Int>)]) -> Mesh {
        var mesh = Mesh()
        for (place, count) in places { mesh.addBlocks(at: place, count: count, size: 1, uv: { _, _ in Self.uv }, sheet: sheet) }
        return mesh
    }

    /// Tiles that lie on the floor, by their cells.
    private func floor(_ cells: [SIMD2<Int>], y: Float = 0) -> Mesh {
        var mesh = Mesh()
        for cell in cells {
            let x = Float(cell.x), z = Float(cell.y)
            mesh.setFace([SIMD3(x, y, z + 1), SIMD3(x + 1, y, z + 1), SIMD3(x + 1, y, z), SIMD3(x, y, z)], uv: Self.uv, sheet: sheet)
        }
        return mesh
    }

    private func faces(_ mesh: Mesh, _ isMeant: (SIMD3<Float>, SIMD3<Float>) -> Bool) -> Set<Int> { Set(mesh.faces.indices.filter { isMeant(mesh.center(of: $0), mesh.normal(of: $0)) }) }
    private func edges(_ mesh: Mesh, _ isMeant: (SIMD3<Float>) -> Bool) -> Set<Edge> { Set(mesh.uniqueEdges.filter { isMeant((mesh.position($0.a) + mesh.position($0.b)) / 2) }) }
    private func area(_ mesh: Mesh) -> Float {
        mesh.faces.indices.reduce(0) { sum, face in
            let p = mesh.positions(of: face)
            return sum + (1..<p.count - 1).reduce(0) { $0 + simd_length(cross(p[$1] - p[0], p[$1 + 1] - p[0])) / 2 }
        }
    }
    /// Every side of a closed body belongs to two tiles, which run along it in opposite directions.
    private func isClosed(_ mesh: Mesh) -> Bool {
        let table = EdgeTable(mesh)
        return mesh.uniqueEdges.allSatisfy { edge in
            let uses = table.uses(of: edge)
            return uses.count == 2 && mesh.faces[uses[0].face][uses[0].corner] != mesh.faces[uses[1].face][uses[1].corner]
        }
    }

    // MARK: Dividing

    @Test func aTileBecomesFour() throws {
        let mesh = floor([.zero]), division = try #require(mesh.divided(at: Set(mesh.uniqueEdges)))
        #expect(division.mesh.faces.count == 4 && division.mesh.vertices.count == 9 && division.middles.count == 4 && division.origins == [0, 0, 0, 0])
        for face in division.mesh.faces {
            let shown = face.uvBounds
            #expect(shown.max - shown.min == SIMD2(8, 8) && face.count == 4)
        }
        #expect(Set(division.mesh.faces.map { $0.uvBounds.min }) == [SIMD2(0, 0), SIMD2(8, 0), SIMD2(0, 8), SIMD2(8, 8)])
        // A point on two sides across from each other makes two, and one alone divides it as well.
        let across = try #require(mesh.divided(at: edges(mesh) { $0.z == 0.5 }))
        #expect(across.mesh.faces.count == 2 && across.mesh.faces.allSatisfy { $0.count == 4 } && abs(area(across.mesh) - 1) < 1e-5)
        let single = try #require(mesh.divided(at: edges(mesh) { $0 == SIMD3(0.5, 0, 0) }))
        #expect(single.mesh.vertices.count == 5 && abs(area(single.mesh) - 1) < 1e-5)
        #expect(mesh.divided(at: []) == nil)
    }

    /// Whatever is divided, nothing opens up and nothing looks different.
    @Test func dividingLeavesNoCracks() throws {
        var chance = SystemRandomNumberGenerator()
        for mesh in [box([(.zero, SIMD3(2, 2, 2))]), box([(.zero, SIMD3(3, 1, 2)), (SIMD3(0, 1, 0), SIMD3(1, 2, 1))])] {
            #expect(isClosed(mesh))
            for _ in 0..<30 {
                let chosen = Set(mesh.uniqueEdges.filter { _ in Int.random(in: 0..<3, using: &chance) == 0 })
                guard let division = mesh.divided(at: chosen) else { continue }
                #expect(isClosed(division.mesh) && abs(area(division.mesh) - area(mesh)) < 1e-3 && division.origins.count == division.mesh.faces.count)
                for origin in mesh.faces.indices {
                    let shown = division.origins.indices.filter { division.origins[$0] == origin }.reduce(Float(0)) { $0 + division.mesh.faces[$1].shownArea }
                    #expect(abs(shown - mesh.faces[origin].shownArea) < 0.01)
                }
            }
        }
    }

    /// The two halves of a bent tile stay where they are.
    @Test func bentTilesKeepTheirShape() throws {
        var mesh = floor([.zero])
        mesh.setPosition(SIMD3(1, 1, 1), of: mesh.vertex(at: SIMD3(1, 0, 1))!)
        let division = try #require(mesh.divided(at: Set(mesh.uniqueEdges)))
        for x in stride(from: Float(0.05), to: 1, by: 0.13) {
            for z in stride(from: Float(0.03), to: 1, by: 0.17) {
                let ray = Ray(origin: SIMD3(x, 5, z), direction: SIMD3(0, -1, 0))
                #expect(abs((mesh.hit(ray)?.distance ?? 0) - (division.mesh.hit(ray)?.distance ?? 9)) < 1e-4)
            }
        }
    }

    @Test func pointsAcrossFromEachOtherAreJoined() throws {
        let mesh = floor([.zero, SIMD2(1, 0)]), a = mesh.vertex(at: SIMD3(0, 0, 0))!, b = mesh.vertex(at: SIMD3(1, 0, 1))!, division = try #require(mesh.linked([a, b]))
        #expect(division.mesh.faces.count == 3 && division.mesh.uniqueEdges.contains(Edge(a, b)) && division.mesh.vertices.count == 6 && division.origins == [0, 0, 1])
        #expect(abs(area(division.mesh) - 2) < 1e-5 && division.mesh.faces.indices.allSatisfy { division.mesh.normal(of: $0).y > 0.99 })
        #expect(mesh.linked([a]) == nil && mesh.linked([a, mesh.vertex(at: SIMD3(2, 0, 1))!]) == nil)
    }

    // MARK: Filling

    @Test func whatIsMissingInAPlaneIsAdded() {
        // Two tiles with a gap, two corners, a ring, and a tile that is in between already.
        for (cells, count) in [([SIMD2(0, 0), SIMD2(4, 0)], 5), ([SIMD2(0, 0), SIMD2(2, 1)], 6), ([SIMD2(0, 0), SIMD2(1, 0), SIMD2(2, 0), SIMD2(0, 1), SIMD2(2, 1), SIMD2(0, 2), SIMD2(1, 2), SIMD2(2, 2)], 9)] {
            var mesh = floor(cells)
            let made = mesh.fill(between: Set(mesh.faces.indices), tile: 1)
            #expect(made.count == count - cells.count && mesh.faces.count == count && abs(area(mesh) - Float(count)) < 1e-4, "\(cells)")
            #expect(made.allSatisfy { mesh.normal(of: $0).y > 0.99 && mesh.faces[$0].uvBounds.max == SIMD2(16, 16) })
            #expect(EdgeTable(mesh).borders.count == 2 * (Int(mesh.bounds!.max.x - mesh.bounds!.min.x) + Int(mesh.bounds!.max.z - mesh.bounds!.min.z)))
            #expect(mesh.fill(between: Set(mesh.faces.indices), tile: 1).isEmpty)
        }
        var mesh = floor([SIMD2(0, 0), SIMD2(1, 0), SIMD2(3, 0)])
        #expect(mesh.fill(between: [0, 2], tile: 1).count == 1 && mesh.faces.count == 4)
        // A wall of small tiles is no different.
        var wall = Mesh()
        for x in [Float(0), 1.5] { wall.setFace([SIMD3(x, 0, 0), SIMD3(x + 0.5, 0, 0), SIMD3(x + 0.5, 0.5, 0), SIMD3(x, 0.5, 0)], uv: Self.uv, sheet: sheet) }
        #expect(wall.fill(between: [0, 1], tile: 1).count == 2 && wall.faces.count == 4)
    }

    @Test func holesBetweenTilesAreClosed() {
        // A box without a lid. Its sides are around the hole.
        var mesh = box([(.zero, SIMD3(2, 1, 2))])
        mesh.removeFaces(faces(mesh) { $1.y > 0.9 })
        #expect(!isClosed(mesh))
        let made = mesh.fill(between: faces(mesh) { abs($1.y) < 0.1 }, tile: 1)
        #expect(isClosed(mesh) && made.count == 4 && made.allSatisfy { mesh.normal(of: $0).y > 0.9 })
        // The outline of a floor that is bent is no hole, although it looks like one from below.
        var bent = floor([SIMD2(0, 0), SIMD2(1, 0)])
        bent.setPosition(SIMD3(2, 1, 0), of: bent.vertex(at: SIMD3(2, 0, 0))!)
        bent.setPosition(SIMD3(2, 1, 1), of: bent.vertex(at: SIMD3(2, 0, 1))!)
        #expect(bent.fill(between: [0, 1], tile: 1).isEmpty && bent.faces.count == 2)
    }

    /// Between two boxes, the sides that look at each other become a tunnel, and both are one body then.
    @Test func bodiesThatLookAtEachOtherGrowTogether() {
        var mesh = box([(.zero, SIMD3(1, 2, 2)), (SIMD3(4, 0, 0), SIMD3(1, 2, 2))])
        let inner = faces(mesh) { place, _ in place.x == 1 || place.x == 4 }
        #expect(inner.count == 8 && mesh.pieces.count == 2)
        let made = mesh.fill(between: inner, tile: 1)
        #expect(isClosed(mesh) && mesh.pieces.count == 1 && made.count == 24 && faces(mesh) { place, _ in place.x == 1 || place.x == 4 }.isEmpty)
        #expect(mesh.bounds! == (SIMD3(0, 0, 0), SIMD3(5, 2, 2)) && mesh.faces.count == 24 + 2 * (4 + 8))
        // Floor and ceiling stay, because there is an inside.
        var room = floor([.zero])
        room.append(floor([.zero], y: 3))
        room.flip([1])
        let walls = room.fill(between: [0, 1], tile: 1)
        #expect(walls.count == 12 && room.faces.count == 14 && isClosed(room))
        #expect(walls.allSatisfy { dot(room.normal(of: $0), SIMD3(0.5, room.center(of: $0).y, 0.5) - room.center(of: $0)) > 0 })
    }

    /// Between the tops of two boxes of different height, a ramp goes from one to the other.
    @Test func gapsBetweenGroupsAreBridged() {
        var mesh = box([(.zero, SIMD3(1, 1, 2)), (SIMD3(3, 0, 0), SIMD3(1, 2, 2))])
        let tops = faces(mesh) { $1.y > 0.9 }, count = mesh.faces.count
        #expect(tops.count == 4)
        let made = mesh.fill(between: tops, tile: 1)
        #expect(made.count == 4 && mesh.faces.count == count + 4 && made.allSatisfy { mesh.normal(of: $0).y > 0.8 && mesh.normal(of: $0).x < 0 })
        let places = made.map(mesh.center(of:))
        #expect(places.allSatisfy { 1...3 ~= $0.x && 1...2 ~= $0.y } && mesh.pieces.count == 1)
        // Three in a row are joined one after the other.
        var row = floor([.zero])
        row.append(floor([SIMD2(2, 0)], y: 1))
        row.append(floor([SIMD2(4, 0)], y: 0))
        #expect(row.fill(between: [0, 1, 2], tile: 1).count == 2 && row.pieces.count == 1)
    }

    @Test func tilesComeBetweenPoints() throws {
        // Three points of two boxes, and four of them.
        var mesh = box([(.zero, .one), (SIMD3(3, 0, 0), .one)])
        let count = mesh.faces.count, points = [SIMD3<Float>(1, 1, 0), SIMD3(1, 1, 1), SIMD3(3, 1, 1), SIMD3(3, 1, 0)].map { mesh.vertex(at: $0)! }
        var other = mesh
        #expect(other.fill(points: Set(points.prefix(3)), tile: 1, toward: .up).count == 1 && other.faces.last!.count == 3)
        let made = mesh.fill(points: Set(points), tile: 1, toward: SIMD3(0, -1, 0))
        // The tops beside it look up, so it does as well, wherever the viewer is.
        #expect(made.count == 1 && mesh.faces.count == count + 1 && mesh.normal(of: made.first!).y > 0.99)
        #expect(mesh.fill(points: Set(points), tile: 1, toward: .up).isEmpty, "It is there already")
        // Without any side in common, it looks at the viewer.
        var loose = floor([.zero, SIMD2(3, 0), SIMD2(1, 3)])
        let far = Set([SIMD3<Float>(1, 0, 1), SIMD3(3, 0, 1), SIMD3(1, 0, 3)].map { loose.vertex(at: $0)! }), below = loose.fill(points: far, tile: 1, toward: SIMD3(0, -1, 0))
        #expect(below.count == 1 && loose.normal(of: below.first!).y < -0.99)
        // More than four make several, and points around a hole close it with whole tiles.
        var ring = floor([SIMD2(0, 0), SIMD2(1, 0), SIMD2(2, 0), SIMD2(3, 0), SIMD2(0, 1), SIMD2(3, 1), SIMD2(0, 2), SIMD2(1, 2), SIMD2(2, 2), SIMD2(3, 2)])
        let rim = Set(ring.vertices.indices.filter { 1...3 ~= ring.position($0).x && 1...2 ~= ring.position($0).z })
        #expect(rim.count == 6 && ring.fill(points: rim, tile: 1, toward: .up).count == 2 && EdgeTable(ring).borders.count == 14)
        #expect(ring.fill(points: [0, 1], tile: 1, toward: .up).isEmpty)
    }

    // MARK: Growing

    @Test func edgesKnowWhereTheyCanGrow() {
        let cube = box([(.zero, SIMD3(2, 2, 2))]), table = EdgeTable(cube)
        func ways(_ isMeant: (SIMD3<Float>) -> Bool) -> Set<SIMD3<Float>> { Set(cube.growths(from: edges(cube, isMeant), table).map { $0.rounded(.toNearestOrAwayFromZero) + 0 }) }
        // On with the front, or on with the top.
        #expect(ways { $0.y == 2 && $0.z == 2 } == [.up, SIMD3(0, 0, 1)])
        // All around the top there is only one way.
        #expect(ways { $0.y == 2 && ($0.z == 2 || $0.z == 0 || $0.x == 0 || $0.x == 2) } == [.up])
        // In the middle of a wall, only away from it.
        #expect(ways { $0.y == 1 && $0.z == 2 } == [SIMD3(0, 0, 1)])
        #expect(ways { _ in true }.isEmpty)
        // Between floor and wall, tiles are everywhere but in the middle.
        var corner = floor([.zero])
        corner.setFace([SIMD3(0, 0, 0), SIMD3(1, 0, 0), SIMD3(1, 1, 0), SIMD3(0, 1, 0)], uv: Self.uv, sheet: sheet)
        let grown = corner.growths(from: edges(corner) { $0 == SIMD3(0.5, 0, 0) }, EdgeTable(corner))
        #expect(!grown.isEmpty && grown.allSatisfy { way in !(way.y > 0.97 || way.z > 0.97) })
    }

    /// Every way that is free has an arrow, and none of them goes back over what is there.
    @Test func everyWayThatIsFreeIsOffered() {
        func round(_ ways: [SIMD3<Float>]) -> Set<SIMD3<Float>> { Set(ways.map { ($0 * 100).rounded(.toNearestOrAwayFromZero) / 100 + 0 }) }
        let front = SIMD3<Float>(0, 0, 1), right = SIMD3<Float>(1, 0, 0), cube = box([(.zero, SIMD3(2, 2, 2))]), table = EdgeTable(cube)
        // An edge of a box goes on with one of its two sides.
        var ways = cube.ways(from: edges(cube) { $0.y == 2 && $0.z == 2 }, table)
        #expect(round(ways.main) == [.up, front] && ways.other.isEmpty)
        // One on a wall leaves it to either side. One at the rim of a floor goes on with it, and up or down.
        ways = cube.ways(from: edges(cube) { $0.y == 1 && $0.z == 2 }, table)
        #expect(round(ways.main) == [front] && round(ways.other) == [-front])
        let ground = floor([.zero, SIMD2(1, 0)]), groundTable = EdgeTable(ground)
        ways = ground.ways(from: edges(ground) { $0.z == 1 }, groundTable)
        #expect(round(ways.main) == [.up, front] && round(ways.other) == [-.up])
        #expect(ground.ways(from: [] as Set<Edge>, groundTable).all.isEmpty)

        // A tile goes up and down, and to every side without a neighbor.
        ways = ground.ways(from: [0], groundTable)
        #expect(round(ways.main) == [.up] && round(ways.other) == [-.up, front, -front, -right] && !ways.hasSides)
        ways = cube.ways(from: faces(cube) { $1.y > 0.9 || $1.x > 0.9 }, table)
        #expect(round(ways.main) == [.up, right] && round(ways.other) == [front, -front] && ways.hasSides)
        // All around a body there is no way in common.
        ways = cube.ways(from: Set(cube.faces.indices), table)
        #expect(ways.all.isEmpty && ways.hasSides)
        // A slope goes away from itself, and along the axes.
        var slope = Mesh()
        slope.setFace([SIMD3(0, 0, 1), SIMD3(1, 0, 1), SIMD3(1, 1, 0), SIMD3(0, 1, 0)], uv: Self.uv, sheet: sheet)
        ways = slope.ways(from: [0], EdgeTable(slope))
        #expect(round(ways.main) == [SIMD3(0, 0.71, 0.71)] && round(ways.other) == [.up, -.up, front, -front, right, -right])
        #expect(round(slope.ways(from: edges(slope) { $0.y == 1 }, EdgeTable(slope)).all).isSuperset(of: [SIMD3(0, 0.71, -0.71), .up, -front]))
    }

    @Test func sidesAreToldApart() {
        let cube = box([(.zero, SIMD3(2, 2, 2))]), sides = cube.sides(of: Set(cube.faces.indices))
        #expect(sides.count == 6 && sides.allSatisfy { $0.faces.count == 4 && $0.way != nil })
        // What looks the same way belongs together, wherever it is.
        let two = box([(.zero, .one), (SIMD3(3, 0, 0), .one)])
        #expect(two.sides(of: faces(two) { $1.y > 0.9 || $1.z > 0.9 }).map(\.faces.count) == [2, 2])
        let brush = TileBrush(), pillar = Solid(kind: .cylinder, origin: .zero, size: SIMD3(2, 3, 2), detail: 8).mesh(brush: brush, sheet: .starter(palette: Palette.standard), tileLength: 1)
        let around = faces(pillar) { abs($1.y) < 0.1 }, turned = pillar.sides(of: around)
        #expect(turned.count == 1 && turned[0].way == nil && turned[0].faces == around)
        // It gets thicker, and stays closed.
        let (thick, moved) = pillar.thickened(around, by: 0.5)
        #expect(isClosed(pillar) && isClosed(thick) && moved == around && thick.faces.count > pillar.faces.count)
        #expect(moved.allSatisfy { face in
            let middle = thick.center(of: face) - SIMD3(1, 0, 1)
            return abs(dot(middle, thick.normal(of: face)) - dot(pillar.center(of: face) - SIMD3(1, 0, 1), pillar.normal(of: face)) - 0.5) < 0.01
        })
    }

    // MARK: Tools

    private func editor(_ mesh: Mesh) -> Editor {
        var project = Project.starter()
        project.layers[0].mesh = mesh
        project.layers[0].mesh.updateFaces { [id = project.sheets[0].id] in $1.sheet = id }
        let editor = Editor(document: ProjectDocument(project: project))
        editor.camera = OrbitCamera(target: SIMD3(1, 1, 1), yaw: 0.3, pitch: 0.35, distance: 12)
        CanvasSettings.shared.snapsToTile = true
        return editor
    }

    private func mesh(_ editor: Editor) -> Mesh { editor.activeLayer!.mesh }

    @Test func edgesOfABoxGrowTheWayThatIsSeenBest() {
        let editor = editor(box([(.zero, SIMD3(2, 2, 2))])), modeling = editor.modeling!, start = mesh(editor)
        modeling.elementKind = .edge
        modeling.selection = ModelSelection(edges: edges(start) { $0.y == 2 && $0.z == 2 })
        #expect(modeling.canExtrude && modeling.extrudeNeeds == nil)
        editor.inOneStep { modeling.extrude() }
        // From the front, a wall can be seen best.
        #expect(mesh(editor).faces.count == start.faces.count + 2 && mesh(editor).bounds!.max == SIMD3(2, 3, 2) && modeling.selection.edges.count == 2)
        // Its length can still be typed.
        modeling.setAmount(40, at: 0)
        #expect(mesh(editor).bounds!.max == SIMD3(2, 4.5, 2) && modeling.selection.edges.count == 2)
        #expect(faces(mesh(editor)) { place, _ in place.y > 2 }.allSatisfy { mesh(editor).normal(of: $0).z > 0.9 })
        editor.undo()
        #expect(mesh(editor).revision == start.revision && modeling.selection.edges.count == 2)
        // From above, the top goes on.
        editor.camera.pitch = 1.3
        editor.inOneStep { modeling.extrude() }
        #expect(mesh(editor).bounds!.max == SIMD3(2, 2, 3) && faces(mesh(editor)) { place, _ in place.z > 2 }.allSatisfy { mesh(editor).normal(of: $0).y > 0.9 })
    }

    @Test func pointsGrowWithTheEdgesBetweenThem() {
        let editor = editor(floor([.zero, SIMD2(1, 0)])), modeling = editor.modeling!, start = mesh(editor)
        modeling.elementKind = .point
        func point(_ x: Float, _ z: Float) -> Int { mesh(editor).vertex(at: SIMD3(x, 0, z))! }
        modeling.selection = ModelSelection(points: [point(0, 1)])
        #expect(modeling.canExtrude && modeling.extrudeNeeds.map { String(localized: $0) } == "Select two points or more")
        modeling.extrude()
        #expect(mesh(editor).revision == start.revision)
        modeling.selection = ModelSelection(points: [point(0, 1), point(2, 1)])
        #expect(modeling.extrudeNeeds.map { String(localized: $0) } == "Select points next to each other")
        modeling.selection = ModelSelection(points: [point(0, 1), point(1, 1), point(2, 1)])
        editor.inOneStep { modeling.extrude() }
        #expect(mesh(editor).faces.count == 4 && modeling.selection.points.count == 3 && modeling.selection.edges.isEmpty)
        let ends = modeling.selection.points.map(mesh(editor).position)
        #expect(ends.allSatisfy { !start.vertices.map(\.position).contains($0) } && modeling.elementKind == .point)
        // Once more goes on from there.
        editor.inOneStep { modeling.extrude() }
        #expect(mesh(editor).faces.count == 6 && modeling.selection.points.count == 3)
        editor.undo()
        editor.undo()
        #expect(mesh(editor).revision == start.revision && modeling.selection.points.count == 3)
    }

    // MARK: Arrows

    private static let size = CGSize(width: 1194, height: 834)

    /// A finger on the arrow for a way: a tap, or a drag over a distance.
    private func pull(_ editor: Editor, _ way: SIMD3<Float>, by distance: Float? = nil, _ location: SourceLocation = #_sourceLocation) {
        func touch(_ place: SIMD3<Float>) -> CanvasTouch { CanvasTouch(location: editor.camera.project(place, in: Self.size)!, size: Self.size, camera: editor.camera) }
        guard let gizmo = editor.modeling.handles(editor.camera, Self.size) else { Issue.record("There are no handles", sourceLocation: location); return }
        let start = gizmo.center + way * 70 * editor.camera.unitsPerPoint(at: gizmo.center, in: Self.size)
        #expect(gizmo.onlyPulls && gizmo.pulls.contains { dot($0, way) > 0.99 }, sourceLocation: location)
        editor.inOneStep {
            guard let distance else { return editor.modeling.tap(touch(start)) }
            #expect(editor.modeling.canGrab(touch(start)), sourceLocation: location)
            editor.modeling.beginStroke(touch(start))
            for step in 1...8 { editor.modeling.moveStroke(touch(start + way * distance * Float(step) / 8)) }
            editor.modeling.endStroke()
        }
    }

    /// Extrude turns the handles into arrows. A tap on one adds a tile that way, and the arrows go along, so that the next one can go somewhere else.
    @Test func arrowsChooseTheWay() {
        let editor = editor(box([(.zero, SIMD3(1, 1, 1))])), modeling = editor.modeling!, start = mesh(editor)
        editor.camera = OrbitCamera(target: SIMD3(1, 1, 1), yaw: 0.6, pitch: 0.4, distance: 12)
        modeling.elementKind = .edge
        modeling.selection = ModelSelection(edges: edges(start) { $0.y == 1 && $0.z == 1 })
        modeling.toggleExtruding()
        #expect(modeling.showsWays && mesh(editor).revision == start.revision && editor.document.history.isEmpty)
        pull(editor, SIMD3(0, 0, 1))
        #expect(mesh(editor).bounds! == (.zero, SIMD3(1, 1, 2)) && mesh(editor).faces.count == start.faces.count + 1 && modeling.selection.edges.count == 1 && editor.lastStepName == .extrude)
        pull(editor, .up)
        #expect(mesh(editor).bounds! == (.zero, SIMD3(1, 2, 2)) && modeling.showsWays && editor.document.history.past.count == 2)
        // A drag goes as far as the finger, and never back over what is there.
        pull(editor, .up, by: 3)
        #expect(mesh(editor).bounds! == (.zero, SIMD3(1, 5, 2)) && mesh(editor).faces.count == start.faces.count + 5)
        pull(editor, .up, by: -2)
        #expect(mesh(editor).bounds! == (.zero, SIMD3(1, 5, 2)) && editor.document.history.past.count == 3)
        editor.undo()
        editor.undo()
        editor.undo()
        #expect(mesh(editor).revision == start.revision && modeling.selection.edges.count == 1)
    }

    /// Points do the same with the edges between them.
    @Test func pointsHaveArrowsToo() {
        let editor = editor(floor([.zero, SIMD2(1, 0)])), modeling = editor.modeling!
        editor.camera = OrbitCamera(target: SIMD3(1, 0, 1), yaw: 0.6, pitch: 0.5, distance: 12)
        modeling.elementKind = .point
        modeling.selection = ModelSelection(points: Set([Float(0), 1, 2].map { mesh(editor).vertex(at: SIMD3($0, 0, 1))! }))
        modeling.toggleExtruding()
        pull(editor, -.up)
        #expect(mesh(editor).bounds! == (SIMD3(0, -1, 0), SIMD3(2, 0, 1)) && modeling.selection.points.count == 3 && modeling.elementKind == .point && modeling.showsWays)
        // With a single one left there is nothing that could grow.
        modeling.selection = ModelSelection(points: [0])
        #expect(!modeling.showsWays && modeling.handles(editor.camera, Self.size)?.onlyPulls == false)
        modeling.toggleExtruding()
        #expect(!modeling.showsWays)
    }

    /// A tile goes up as a block, and beside itself as another tile. The new ones are selected, so that it goes on from them.
    @Test func tilesGoUpOrBesideThemselves() {
        let editor = editor(floor([.zero, SIMD2(1, 0)])), modeling = editor.modeling!, start = mesh(editor)
        editor.camera = OrbitCamera(target: SIMD3(1, 0, 1), yaw: 0.6, pitch: 0.5, distance: 12)
        modeling.elementKind = .face
        modeling.selection = ModelSelection(faces: [0, 1])
        modeling.toggleExtruding()
        pull(editor, SIMD3(0, 0, 1))
        #expect(mesh(editor).faces.count == 4 && mesh(editor).bounds! == (.zero, SIMD3(2, 0, 2)) && modeling.selection.faces.count == 2)
        #expect(modeling.selection.faces.allSatisfy { mesh(editor).center(of: $0).z == 1.5 && mesh(editor).normal(of: $0).y > 0.9 })
        pull(editor, SIMD3(0, 0, 1), by: 3)
        #expect(mesh(editor).faces.count == 10 && mesh(editor).bounds!.max == SIMD3(2, 0, 5) && modeling.selection.faces.allSatisfy { mesh(editor).center(of: $0).z == 4.5 } && modeling.selection.faces.count == 2)
        pull(editor, .up)
        #expect(mesh(editor).bounds! == (.zero, SIMD3(2, 1, 5)) && modeling.selection.faces.allSatisfy { mesh(editor).center(of: $0).y == 1 })
        for _ in 0..<3 { editor.undo() }
        #expect(mesh(editor).revision == start.revision && modeling.selection.faces == [0, 1])
        // Straight into it is the way of the large arrow turned around.
        pull(editor, .up, by: -2)
        #expect(mesh(editor).bounds!.min.y == -2)
    }

    /// The arrows go away with the selection, with another tool, and when somebody wants other handles. Until then they stay.
    @Test func arrowsStayUntilSomethingElseIsWanted() {
        let editor = editor(box([(.zero, SIMD3(2, 2, 2))])), modeling = editor.modeling!, start = mesh(editor)
        let ends: [(String, () -> Void)] = [
            ("again", { modeling.toggleExtruding() }), ("handles", { modeling.handleMode = .all }), ("tool", { modeling.tool = .tile }), ("nothing", { modeling.clearSelection() }),
            ("layers", { modeling.elementKind = .object }), ("mode", { editor.mode = .rig })
        ]
        for (name, end) in ends {
            editor.mode = .model
            modeling.tool = .select
            modeling.elementKind = .face
            modeling.selection = ModelSelection(faces: faces(start) { $1.y > 0.9 })
            modeling.toggleExtruding()
            #expect(modeling.showsWays, "\(name)")
            // Something else that can grow gets them as well.
            modeling.selection = ModelSelection(faces: faces(start) { $1.z > 0.9 })
            modeling.elementKind = .edge
            #expect(modeling.showsWays, "\(name)")
            end()
            #expect(!modeling.extrudes && !modeling.showsWays, "\(name)")
        }
        // Where there is nothing to choose, every side goes its own way right away.
        editor.mode = .model
        modeling.elementKind = .face
        modeling.selection = ModelSelection(faces: Set(start.faces.indices))
        editor.inOneStep { modeling.toggleExtruding() }
        #expect(!modeling.extrudes && mesh(editor).bounds! == (SIMD3(-1, -1, -1), SIMD3(3, 3, 3)))
    }

    /// With a mirror, the other side goes the other way.
    @Test func arrowsWorkOnBothSidesOfAMirror() {
        let editor = editor(floor([SIMD2(-3, 0), SIMD2(2, 0)])), modeling = editor.modeling!
        editor.camera = OrbitCamera(target: SIMD3(1, 0, 1), yaw: 0.6, pitch: 0.5, distance: 14)
        editor.mirror.isOn = true
        modeling.elementKind = .face
        modeling.selection = ModelSelection(faces: faces(mesh(editor)) { place, _ in place.x > 0 })
        modeling.toggleExtruding()
        pull(editor, SIMD3(1, 0, 0))
        #expect(mesh(editor).faces.count == 4 && mesh(editor).bounds! == (SIMD3(-4, 0, 0), SIMD3(4, 0, 1)))
        #expect(modeling.selection.faces.count == 1 && modeling.selection.faces.allSatisfy { mesh(editor).center(of: $0).x == 3.5 })
    }

    /// Tiles that look into several directions grow one side after the other, in one step.
    @Test func everySideOfACornerGrows() {
        let editor = editor(box([(.zero, SIMD3(2, 2, 2))])), modeling = editor.modeling!, start = mesh(editor)
        modeling.elementKind = .face
        modeling.selection = ModelSelection(faces: faces(start) { $1.y > 0.9 || $1.z > 0.9 })
        editor.inOneStep { modeling.extrude() }
        #expect(isClosed(mesh(editor)) && mesh(editor).bounds! == (SIMD3(0, 0, 0), SIMD3(2, 3, 3)) && modeling.selection.faces.count == 8)
        #expect(modeling.selection.faces.allSatisfy { [SIMD3(0, 1, 0), SIMD3(0, 0, 1)].contains(mesh(editor).normal(of: $0)) })
        #expect(editor.document.history.past.count == 1)
        // All around, in all six directions.
        editor.undo()
        modeling.selection = ModelSelection(faces: Set(start.faces.indices))
        editor.inOneStep { modeling.extrude() }
        #expect(isClosed(mesh(editor)) && mesh(editor).bounds! == (SIMD3(-1, -1, -1), SIMD3(3, 3, 3)) && modeling.selection.faces.count == 24)
    }

    @Test func bothSidesOfAMirrorGrow() {
        let editor = editor(box([(SIMD3(-3, 0, 0), .one), (SIMD3(2, 0, 0), .one)])), modeling = editor.modeling!
        editor.mirror.axes = [0]
        editor.mirror.isOn = true
        let start = mesh(editor)
        modeling.elementKind = .edge
        modeling.selection = ModelSelection(edges: edges(start) { $0 == SIMD3(3, 0.5, 1) })
        editor.inOneStep { modeling.extrude() }
        #expect(mesh(editor).faces.count == start.faces.count + 2 && modeling.isSymmetric && modeling.selection.edges.count == 1)
        editor.undo()
        modeling.elementKind = .face
        modeling.selection = ModelSelection(faces: faces(start) { place, normal in place.x > 0 && (normal.x > 0.9 || normal.y > 0.9) })
        editor.inOneStep { modeling.extrude() }
        #expect(modeling.isSymmetric && isClosed(mesh(editor)) && mesh(editor).bounds! == (SIMD3(-4, 0, 0), SIMD3(4, 2, 1)))
        editor.undo()
        modeling.selection = ModelSelection(faces: faces(start) { place, normal in place.x > 0 && normal.y > 0.9 })
        editor.inOneStep { modeling.divideSelection() }
        #expect(modeling.isSymmetric && isClosed(mesh(editor)) && modeling.selection.faces.count == 4)
    }

    @Test func dividingSelectsWhatBecameOfIt() {
        let editor = editor(box([(.zero, .one)])), modeling = editor.modeling!, start = mesh(editor)
        modeling.elementKind = .edge
        modeling.selection = ModelSelection(edges: edges(start) { $0 == SIMD3(0.5, 1, 1) })
        editor.inOneStep { modeling.divideSelection() }
        #expect(modeling.selection.edges.count == 2 && isClosed(mesh(editor)) && mesh(editor).vertices.count == 9)
        editor.inOneStep { modeling.divideSelection() }
        #expect(modeling.selection.edges.count == 4 && isClosed(mesh(editor)))
        editor.undo()
        editor.undo()
        modeling.elementKind = .face
        modeling.selection = ModelSelection(faces: faces(start) { $1.y > 0.9 })
        editor.inOneStep { modeling.divideSelection() }
        #expect(modeling.selection.faces.count == 4 && isClosed(mesh(editor)) && modeling.selection.faces.allSatisfy { mesh(editor).center(of: $0).y == 1 })
        editor.undo()
        modeling.elementKind = .point
        func point(_ place: SIMD3<Float>) -> Int { start.vertex(at: place)! }
        modeling.selection = ModelSelection(points: [point(SIMD3(0, 1, 1)), point(SIMD3(1, 1, 1))])
        editor.inOneStep { modeling.divideSelection() }
        #expect(modeling.selection.points.map(mesh(editor).position) == [SIMD3(0.5, 1, 1)])
        editor.undo()
        modeling.selection = ModelSelection(points: [point(SIMD3(0, 1, 0)), point(SIMD3(1, 1, 1))])
        editor.inOneStep { modeling.divideSelection() }
        #expect(modeling.selection.points.count == 2 && mesh(editor).faces.count == 7 && mesh(editor).vertices.count == 8)
        // Nothing is between two points far apart.
        editor.undo()
        modeling.selection = ModelSelection(points: [point(SIMD3(0, 0, 0)), point(SIMD3(1, 1, 1))])
        let steps = editor.changeCount
        editor.inOneStep { modeling.divideSelection() }
        #expect(editor.changeCount == steps && editor.notice.map { String(localized: $0.text) } == "Select points on the same tile")
    }

    /// Only a part of the model can be seen. Pieces of what is hidden stay hidden.
    @Test func hiddenTilesStayHiddenWhenTheyAreDivided() {
        let editor = editor(box([(.zero, .one)])), modeling = editor.modeling!, start = mesh(editor)
        modeling.elementKind = .face
        modeling.selection = ModelSelection(faces: faces(start) { $1.y > 0.9 })
        editor.isolation.begin()
        #expect(editor.isolation.seen(editor.activeLayer!).faces.count == 1)
        editor.inOneStep { modeling.divideSelection() }
        #expect(editor.isolation.seen(editor.activeLayer!).faces.count == 4 && mesh(editor).faces.count > 9)
    }

    @Test func fillingSelectsTheNewTiles() {
        let editor = editor(floor([.zero, SIMD2(3, 0)])), modeling = editor.modeling!
        modeling.elementKind = .face
        modeling.selection = ModelSelection(faces: [0])
        #expect(modeling.fillNeeds.map { String(localized: $0) } == "Select tiles with a gap in between")
        modeling.selection = ModelSelection(faces: [0, 1])
        #expect(modeling.fillNeeds == nil)
        editor.inOneStep { modeling.fillSelection() }
        #expect(mesh(editor).faces.count == 4 && modeling.selection.faces == [2, 3] && editor.document.history.past.count == 1)
        editor.inOneStep { modeling.selection = ModelSelection(faces: [0, 1, 2, 3]) }
        editor.inOneStep { modeling.fillSelection() }
        #expect(editor.document.history.past.count == 1 && editor.notice.map { String(localized: $0.text) } == "Nothing to fill in between")
        modeling.elementKind = .point
        modeling.selection = ModelSelection(points: [0, 1])
        #expect(modeling.fillNeeds.map { String(localized: $0) } == "Select three points or more")
    }

    /// Points stay points and edges stay edges, whatever is made between them.
    @Test func fillingNeverChangesWhatIsSelected() {
        let editor = editor(box([(.zero, .one), (SIMD3(3, 0, 0), .one)])), modeling = editor.modeling!
        modeling.elementKind = .point
        modeling.selection = ModelSelection(points: Set([SIMD3<Float>(1, 1, 0), SIMD3(1, 1, 1), SIMD3(3, 1, 1), SIMD3(3, 1, 0)].map { mesh(editor).vertex(at: $0)! }))
        editor.inOneStep { modeling.fillSelection() }
        #expect(modeling.elementKind == .point && modeling.selection.points.count == 4 && modeling.selection.faces.isEmpty)
        // A hole that is closed from its rim
        editor.inOneStep { editor.changeMesh { mesh in mesh.removeFaces(Set(mesh.faces.indices.filter { mesh.normal(of: $0).y < -0.9 && mesh.center(of: $0).x < 2 })) } }
        modeling.elementKind = .edge
        modeling.selection = ModelSelection(edges: Set(EdgeTable(mesh(editor)).borders.filter { mesh(editor).position($0.a).y == 0 && mesh(editor).position($0.b).y == 0 }))
        let count = mesh(editor).faces.count
        #expect(modeling.canFill)
        editor.inOneStep { modeling.fillSelection() }
        #expect(mesh(editor).faces.count == count + 1 && modeling.elementKind == .edge && modeling.selection.edges.count == 4 && modeling.selection.faces.isEmpty)
    }

    /// The rims of two boxes can be joined, although there are tiles on both sides of them.
    @Test func bridgesGoFromOneBoxToAnother() {
        let editor = editor(box([(.zero, .one), (SIMD3(3, 0, 0), .one)])), modeling = editor.modeling!, start = mesh(editor)
        modeling.elementKind = .edge
        modeling.selection = ModelSelection(edges: edges(start) { $0 == SIMD3(1, 1, 0.5) || $0 == SIMD3(3, 1, 0.5) })
        #expect(modeling.canBridge && !modeling.canFill)
        editor.inOneStep { modeling.bridgeSelection() }
        #expect(mesh(editor).faces.count == start.faces.count + 2 && mesh(editor).pieces.count == 1)
        // Whoever works with edges goes on with edges, and the next tap begins with something else.
        #expect(modeling.elementKind == .edge && modeling.selection.edges.count == 7 && modeling.selection.faces.isEmpty && modeling.isSelectionUsed)
        editor.undo()
        // Two sides of the same tile have nothing between them that could be filled.
        modeling.elementKind = .edge
        modeling.selection = ModelSelection(edges: edges(start) { $0 == SIMD3(1, 1, 0.5) || $0 == SIMD3(0, 1, 0.5) })
        #expect(!modeling.canBridge)
    }
}
