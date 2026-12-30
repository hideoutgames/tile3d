import Foundation
import simd
import Testing
import UIKit
@testable import Tile3D

/// Shapes that players bump into, and that nobody ever sees in a picture.
@MainActor struct CollisionTests {
    private static let size = CGSize(width: 1200, height: 800)
    private static let uv: [SIMD2<Float>] = [SIMD2(0, 16), SIMD2(16, 16), SIMD2(16, 0), .zero]

    private func block(_ size: Float = 1, at place: SIMD3<Float> = .zero) -> Project {
        var project = Project.starter()
        let sheet = project.sheets[0].id
        project.layers[0].mesh.addBlock(at: place, size: size, uv: { _ in Self.uv }, sheet: sheet)
        return project
    }

    /// Whether a closed shape holds all points, seen from every one of its faces.
    private func holds(_ mesh: Mesh, _ points: [SIMD3<Float>]) -> Bool {
        mesh.faces.indices.allSatisfy { face in
            let normal = mesh.normal(of: face), center = mesh.center(of: face)
            return points.allSatisfy { dot($0 - center, normal) < 1e-3 }
        }
    }

    private func volume(_ mesh: Mesh) -> Float {
        mesh.faces.indices.reduce(0) { sum, index in
            let points = mesh.positions(of: index)
            return sum + (1..<points.count - 1).reduce(0) { $0 + dot(points[0], cross(points[$1], points[$1 + 1])) / 6 }
        }
    }

    // MARK: Shapes

    @Test func boxesFitThingsThatAreTurned() {
        var project = block(2)
        project.objects[0].transform(by: simd_float4x4(translation: .zero, rotation: simd_quatf(angle: 0.5, axis: .up), scale: SIMD3(1, 2, 0.5)))
        let points = project.layers[0].mesh.vertices.map(\.position), box = project.objects[0].collisionMesh(.box, sheets: project.sheets)
        #expect(box.faces.count == 6 && box.vertices.count == 8 && holds(box, points))
        #expect(abs(volume(box) - 8) < 0.05)
        // Straight things stay straight.
        let straight = block(2).objects[0].collisionMesh(.box, sheets: project.sheets)
        #expect(straight.vertices.allSatisfy { $0.position == $0.position.rounded(.toNearestOrAwayFromZero) } && abs(volume(straight) - 8) < 1e-3)
    }

    @Test(arguments: [SolidKind.sphere, .cone, .cylinder, .pyramid, .ramp, .gem, .torus]) func simpleShapesAreConvexAndSmall(_ kind: SolidKind) {
        let editor = Editor(document: ProjectDocument(project: .starter())), sheets = editor.project.sheets
        editor.camera = OrbitCamera(target: SIMD3(0, 1, 0), yaw: 0.6, pitch: 0.7, distance: 20)
        editor.modeling.tool = .solid(kind)
        editor.inOneStep { editor.modeling.tap(CanvasTouch(location: CGPoint(x: 600, y: 400), size: Self.size, camera: editor.camera)) }
        let object = editor.project.objects[0], points = object.layers[0].mesh.vertices.map(\.position)
        #expect(!points.isEmpty)
        let hull = object.collisionMesh(.simple, sheets: sheets), box = object.collisionMesh(.box, sheets: sheets)
        #expect(holds(hull, points), "\(kind) sticks out")
        #expect(holds(hull, hull.vertices.map(\.position)), "\(kind) is not convex")
        #expect(volume(hull) > 0 && volume(hull) <= volume(box) + 1e-3 && hull.faces.count <= 60, "\(kind) has \(hull.faces.count) faces")
        if kind != .torus, kind != .cylinder { #expect(volume(hull) < volume(box) * 0.9, "\(kind) is no better than a box") }
    }

    @Test func flatThingsGetABody() {
        var project = Project.starter()
        project.layers[0].mesh.setFace([.zero, .right, .right + .up, .up], uv: Self.uv, sheet: project.sheets[0].id)
        for shape in [CollisionShape.box, .simple] {
            let mesh = project.objects[0].collisionMesh(shape, sheets: project.sheets)
            #expect(mesh.faces.count == 6 && volume(mesh) > 0.01)
        }
    }

    /// Points of all kinds: in clouds, on a ball, in a thin slab, on a grid with many in one plane, and turned a little so that nothing is straight.
    @Test(arguments: 0..<300) func shapesAroundPointsAreClosedAndHoldThem(_ round: Int) throws {
        // The same ones every time, so that a failure can be looked at.
        var random = SeededRandom(seed: UInt64(round))
        func number(_ range: ClosedRange<Float>) -> Float { Float.random(in: range, using: &random) }
        let turn = simd_quatf(angle: Float(round), axis: simd_normalize(SIMD3(1, 2, 3)))
        let points = (0..<[5, 40, 600][round % 3]).map { _ -> SIMD3<Float> in
            let cloud = SIMD3(number(-3...3), number(-3...3), number(-3...3))
            switch round % 5 {
            case 0: return cloud
            case 1: return simd_normalize(cloud) * 4
            case 2: return SIMD3(cloud.x, cloud.y * 0.01, cloud.z)
            case 3: return cloud.rounded(.toNearestOrAwayFromZero)
            default: return turn.act(cloud.rounded(.toNearestOrAwayFromZero)) + SIMD3(100, -40, 7)
            }
        }
        // Few points can lie in one plane, and that is no shape.
        guard let shape = ConvexShape(around: points) else { return #expect(points.count == 5) }
        let first = points[0], size = simd_length(points.reduce(first, simd_max) - points.reduce(first, simd_min)), slack = size * 1e-3
        var sides: [Way: Int] = [:]
        for side in shape.sides {
            let normal = ConvexShape.normal(of: side), reach = dot(side[0], normal)
            #expect(points.allSatisfy { dot($0, normal) <= reach + slack } && side.allSatisfy { abs(dot($0, normal) - reach) < slack })
            for index in side.indices { sides[Way(from: side[index], to: side[(index + 1) % side.count]), default: 0] += 1 }
        }
        // Every edge is there once in each direction, so there is no gap.
        #expect(sides.allSatisfy { $0.value == 1 && sides[Way(from: $0.key.to, to: $0.key.from)] == 1 })
        #expect(shape.volume > 0)
    }

    private struct Way: Hashable {
        var from: SIMD3<Float>
        var to: SIMD3<Float>
    }

    /// Where a surface leans and is almost flat, there is hardly anything between its sides. Games must not fall through it all the same.
    @Test func almostFlatThingsKeepACollision() {
        var random = SeededRandom(seed: 7)
        for round in 0..<3000 {
            let turn = simd_quatf(angle: Float(round), axis: simd_normalize(SIMD3(1, 2, 3)))
            let points = (0..<[4, 5, 8][round % 3]).map { _ in
                turn.act(SIMD3(.random(in: -3...3, using: &random), .random(in: -1...1, using: &random) * [0.03, 0.003, 0.001][round / 3 % 3], .random(in: -3...3, using: &random)))
            }
            if let shape = ConvexShape(around: points), shape.sides.count < 4 || shape.volume <= 0 { Issue.record("\(points)") }
            let mesh = Mesh(hullAround: points, sheet: UUID())
            if mesh.faces.count < 4 || volume(mesh) <= 0 { Issue.record("\(points)") }
        }
    }

    // MARK: Following a model

    private func tiles(_ mesh: Mesh) -> [ConvexParts.Tile] { mesh.faces.indices.map { ConvexParts.Tile(points: mesh.positions(of: $0), normal: mesh.normal(of: $0)) } }

    /// A scene of boxes, each of them given by a corner and a size.
    private func boxes(_ all: [(SIMD3<Float>, SIMD3<Float>)]) -> SceneObject {
        var object = SceneObject.empty(named: "Boxes")
        for (corner, size) in all {
            object.layers[0].mesh.addBlocks(at: corner, count: SIMD3<Int>(size), size: 1, uv: { _, _ in Self.uv }, sheet: UUID())
        }
        return object
    }

    /// The bounds of every shape, sorted.
    private func shapes(_ mesh: Mesh) -> [String] {
        mesh.pieces.map { piece in
            let bounds = mesh.extracting(piece).bounds!, low = bounds.min, high = bounds.max
            return [low.x, low.y, low.z, high.x, high.y, high.z].map { String(Int(($0 * 100).rounded())) }.joined(separator: " ")
        }.sorted()
    }

    private func automatic(_ object: SceneObject, _ sheets: [Sheet] = Project.starter().sheets) -> Mesh { object.collisionMesh(.automatic, sheets: sheets) }

    @Test func simpleThingsGetOneShape() {
        #expect(shapes(automatic(boxes([(.zero, SIMD3(3, 2, 4))]))) == ["0 0 0 300 200 400"])
        #expect(automatic(boxes([(.zero, SIMD3(3, 2, 4))])).faces.count == 6)
        // Without a bottom it is still a block, and nobody falls into it from below.
        var open = boxes([(.zero, SIMD3(3, 2, 4))])
        open.layers[0].mesh.removeFaces(Set(open.layers[0].mesh.faces.indices.filter { open.layers[0].mesh.normal(of: $0).y < -0.5 }))
        #expect(shapes(automatic(open)) == ["0 0 0 300 200 400"])
        // Stairs become a ramp, because nobody wants to stumble over every step.
        let stairs = automatic(boxes([(.zero, SIMD3(3, 1, 4)), (SIMD3(0, 1, 1), SIMD3(3, 1, 3)), (SIMD3(0, 2, 2), SIMD3(3, 1, 2)), (SIMD3(0, 3, 3), SIMD3(3, 1, 1))]))
        #expect(stairs.pieces.count == 1 && stairs.faces.indices.contains { let normal = stairs.normal(of: $0); return normal.y > 0.5 && normal.z < -0.5 })
    }

    @Test func roomsStayOpen() {
        let room = automatic(boxes([(.zero, SIMD3(8, 1, 8)), (SIMD3(0, 1, 0), SIMD3(1, 4, 8)), (SIMD3(1, 1, 0), SIMD3(7, 4, 1))]))
        #expect(room.pieces.count == 3)
        // There is nothing in the middle of the room.
        for piece in room.pieces { #expect(!holds(room.extracting(piece), [SIMD3(4, 3, 4)])) }
        #expect(room.pieces.contains { holds(room.extracting($0), [SIMD3(4, 0.9, 4)]) } && room.pieces.contains { holds(room.extracting($0), [SIMD3(0.5, 4, 4)]) })
    }

    @Test func treesAndTablesComeApart() {
        let tree = automatic(boxes([(SIMD3(2, 0, 2), SIMD3(1, 4, 1)), (SIMD3(0, 4, 0), SIMD3(5, 4, 5))]))
        #expect(shapes(tree) == ["0 400 0 500 800 500", "200 0 200 300 400 300"])
        let table = automatic(boxes([(SIMD3(0, 3, 0), SIMD3(6, 1, 4))] + [(0, 0), (5, 0), (0, 3), (5, 3)].map { (SIMD3(Float($0.0), 0, Float($0.1)), SIMD3(1, 3, 1)) }))
        #expect(shapes(table) == ["0 0 0 100 300 100", "0 0 300 100 300 400", "0 300 0 600 400 400", "500 0 0 600 300 100", "500 0 300 600 300 400"])
        // Things that stand apart are apart.
        #expect(automatic(boxes([(.zero, .one), (SIMD3(6, 0, 0), .one)])).pieces.count == 2)
    }

    /// Whatever it is made for, a shape has no dent, and all of them together hold the whole model.
    @Test(arguments: StarterScene.allCases) func generatedShapesHoldTheModel(_ scene: StarterScene) throws {
        let project = try #require(scene.open()), clock = ContinuousClock()
        for object in project.objects where !object.isEmpty {
            var mesh = Mesh()
            let time = clock.measure { mesh = automatic(object, project.sheets) }
            let pieces = mesh.pieces.map { mesh.extracting($0) }
            print("COLLISION \(scene) \(object.name): \(object.layers.reduce(0) { $0 + $1.mesh.faces.count }) tiles, \(pieces.count) shapes, \(mesh.faces.count) faces, \(time)")
            #expect((1...10).contains(pieces.count) && mesh.faces.count <= pieces.count * 40)
            for piece in pieces where !piece.isConvex {
                let length = simd_length(piece.bounds!.max - piece.bounds!.min)
                let excess = piece.faces.indices.map { face in piece.vertices.map { dot($0.position - piece.center(of: face), piece.normal(of: face)) }.max()! / length }.max()!
                Issue.record("A shape of \(object.name) has a dent of \(excess), \(EdgeTable(piece).borders.count) open edges and \(piece.faces.count) faces")
            }
            let reach = simd_length(object.bounds!.max - object.bounds!.min) * 0.01
            let points = SceneObject.solidTiles(of: object.layers.filter(\.isShown).map(\.mesh), sheets: project.sheets).flatMap(\.points)
            let missed = points.filter { point in
                !pieces.contains { piece in piece.faces.indices.allSatisfy { dot(point - piece.center(of: $0), piece.normal(of: $0)) < reach } }
            }
            #expect(missed.isEmpty, "\(object.name): \(missed.count) of \(points.count) points stick out")
        }
    }

    @Test(.enabled(if: Look.folder != nil), arguments: StarterScene.allCases) func picturesOfGeneratedShapes(_ scene: StarterScene) throws {
        var project = try #require(scene.open())
        for object in project.objects where !object.isEmpty { _ = project.addCollision(.automatic, to: object.id) }
        let editor = Editor(document: ProjectDocument(project: project))
        CanvasSettings.shared.showsCollisions = true
        for (name, yaw) in [("front", Float(0.6)), ("back", 3.7)] {
            let frame = editor.sceneFrame(camera: Look.camera(project, yaw: yaw, closer: 1.3), colors: CanvasColors(.current), size: CGSize(width: 1210, height: 834), isPreview: false)
            let (texture, commands) = try Look.encode(frame, scale: 1)
            commands.commit()
            commands.waitUntilCompleted()
            try Look.save(Renderer.image(from: texture), "collision-\(scene)-\(name)")
        }
    }

    // MARK: Pictures

    /// The rule that matters most: pictures of a model are the same with and without collisions.
    @Test func noPictureShowsThem() throws {
        let plain = block(2)
        var project = plain
        for shape in [CollisionShape.automatic, .simple, .exact] { #expect(project.addCollision(shape, to: project.activeObjectID) != nil) }
        let large = project.addCollision(.box, to: project.activeObjectID)!
        project.within(project.activeObjectID) { $0.layers[$0.layerIndex(large)!].mesh.transform(by: simd_float4x4(scale: SIMD3(repeating: 5))) }
        #expect(project.layers.count == 5 && project.hasCollisions && !project.isEmpty)
        #expect(project.bounds?.max == plain.bounds?.max && project.sceneBounds?.max == plain.sceneBounds?.max && project.activeObject.bounds?.max == plain.activeObject.bounds?.max)
        #expect(Renderer.thumbnail(of: project, size: 96)?.pixels == Renderer.thumbnail(of: plain, size: 96)?.pixels)
        #expect(project.merged().layers.count == 1)
        for tab in [EditorMode.export, .pixel] {
            let editor = Editor(document: ProjectDocument(project: project))
            editor.mode = tab
            let frame = editor.sceneFrame(camera: editor.camera, colors: CanvasColors(.current), size: Self.size, isPreview: false)
            #expect(frame.bodies.flatMap(\.layers).count == 1 && frame.overlay.still.isEmpty)
        }
        var only = project
        only.layers.removeAll { !$0.isCollision }
        // Without a model, the picture shows the sheet.
        #expect(only.isEmpty && Renderer.thumbnail(of: only, size: 96)?.pixels == only.sheets[0].composite.pixels)
        // Files of the model stay the same too, until they are asked to have collisions.
        #expect(try GLBExporter.data(for: project, name: "A", options: ExportOptions()) == GLBExporter.data(for: plain, name: "A", options: ExportOptions()))
    }

    // MARK: Working on them

    private func editor() -> Editor {
        let editor = Editor(document: ProjectDocument(project: block(2)))
        editor.camera = OrbitCamera(target: SIMD3(1, 1, 1), yaw: 0.6, pitch: 0.6, distance: 14)
        CanvasSettings.shared.snapsToTile = true
        CanvasSettings.shared.snapPixels = 1
        CanvasSettings.shared.placesOnCells = true
        CanvasSettings.shared.showsCollisions = true
        return editor
    }

    private func touch(_ place: SIMD3<Float>, _ editor: Editor) -> CanvasTouch {
        CanvasTouch(location: editor.camera.project(place, in: Self.size)!, size: Self.size, camera: editor.camera)
    }

    @Test func aCollisionIsOneStepAndInHand() {
        let editor = editor(), model = editor.project.layers[0].mesh.revision
        editor.inOneStep { editor.addCollision(.box, to: editor.project.activeObjectID) }
        #expect(editor.activeLayer?.isCollision == true && editor.modeling.selection.layers == [editor.activeLayer!.id])
        #expect(editor.project.layers.map(\.isCollision) == [true, false] && editor.activeLayer?.collision?.hue == .green)
        let frame = editor.sceneFrame(camera: editor.camera, colors: CanvasColors(.current), size: Self.size, isPreview: false)
        #expect(frame.overlay.still.first?.solids.isEmpty == false)
        editor.inOneStep { editor.addCollision(.simple, to: editor.project.activeObjectID) }
        #expect(editor.activeLayer?.collision?.hue == .blue && editor.activeLayer?.name == "Collision 2")
        editor.undo()
        editor.undo()
        #expect(editor.project.layers.count == 1 && editor.activeLayer?.isCollision == false && editor.project.layers[0].mesh.revision == model)
    }

    @Test func toolsOnlyTouchWhatIsInHand() {
        let editor = editor(), object = editor.project.activeObjectID
        editor.inOneStep { editor.addCollision(.box, to: object) }
        let collision = editor.activeLayer!.id, model = editor.project.layers[1].mesh.revision
        // The eraser takes a side of the box, and not the tile of the model at the same place.
        editor.modeling.tool = .erase
        editor.inOneStep { editor.modeling.tap(touch(SIMD3(1, 2, 1), editor)) }
        #expect(editor.project.layers[0].mesh.faces.count == 5 && editor.project.layers[1].mesh.revision == model)
        // Paint has nothing to do here.
        editor.modeling.tool = .paint
        editor.inOneStep { editor.modeling.tap(touch(SIMD3(2, 1, 1), editor)) }
        #expect(editor.project.layers[1].mesh.revision == model && editor.notice != nil && !editor.modeling.showsTiles)
        // New shapes go into the collision, and stand on the model.
        editor.modeling.tool = .solid(.box)
        editor.inOneStep { editor.modeling.tap(touch(SIMD3(0.5, 2, 0.5), editor)) }
        #expect(editor.project.layers[0].mesh.bounds!.max.y > 2.9 && editor.project.layers[1].mesh.revision == model)
        // With the model in hand, the collision is not in the way.
        editor.activateLayer(editor.project.layers[1].id)
        editor.modeling.tool = .erase
        editor.inOneStep { editor.modeling.tap(touch(SIMD3(1, 2, 1), editor)) }
        #expect(editor.project.layers[1].mesh.faces.count == 5 && editor.modeling.showsTiles == false)
        #expect(editor.project.layers.first { $0.id == collision }!.mesh.faces.count > 5)
    }

    // MARK: Changing shapes

    private func gizmoSpot(_ editor: Editor, _ offset: SIMD3<Float>) -> SIMD3<Float> {
        let gizmo = editor.modeling.gizmo!, unit = editor.camera.unitsPerPoint(at: gizmo.center, in: Self.size)
        return gizmo.center + offset * unit
    }

    private func drag(_ editor: Editor, _ start: SIMD3<Float>, _ way: SIMD3<Float>) {
        editor.inOneStep {
            editor.modeling.beginStroke(touch(start, editor))
            for step in 1...8 { editor.modeling.moveStroke(touch(start + way * Float(step) / 8, editor)) }
            editor.modeling.endStroke()
        }
    }

    private func collision(_ editor: Editor) -> Mesh { editor.activeLayer!.mesh }

    /// Shapes are the whole things in a collision, like objects are in the scene.
    @Test func oneTapTakesOneShape() {
        let editor = editor(), modeling = editor.modeling!, model = editor.project.layers[0].mesh.revision
        editor.inOneStep { editor.addCollision(to: editor.project.activeObjectID) }
        #expect(shapes(collision(editor)) == ["0 0 0 200 200 200"] && modeling.takesWhole)
        modeling.tool = .solid(.box)
        editor.inOneStep { modeling.tap(touch(SIMD3(3.5, 0, 0.5), editor)) }
        #expect(shapes(collision(editor)) == ["0 0 0 200 200 200", "300 0 0 400 100 100"] && collision(editor).faces.count == 12)
        // Nothing is chosen yet. Then the first tap takes the whole shape, and the next one another.
        modeling.tool = .select
        modeling.elementKind = .object
        modeling.clearSelection()
        editor.inOneStep { modeling.tap(touch(SIMD3(3.5, 1, 0.5), editor)) }
        #expect(modeling.takesParts && modeling.selection.faces.count == 6 && modeling.selectionBounds?.min == SIMD3(3, 0, 0))
        editor.inOneStep { modeling.tap(touch(SIMD3(1, 2, 1), editor)) }
        #expect(modeling.selection.faces.count == 6 && modeling.selectionBounds?.max == SIMD3(2, 2, 2))
        // Choosing the layer in the list takes everything, and a tap goes back to one shape.
        modeling.select(layers: [editor.activeLayer!.id])
        #expect(modeling.takesWhole && modeling.selectsObjects)
        editor.inOneStep { modeling.tap(touch(SIMD3(3.5, 1, 0.5), editor)) }
        #expect(modeling.takesParts && modeling.selection.faces.count == 6)

        // It moves, and still is a shape of its own when it touches the other one.
        drag(editor, gizmoSpot(editor, SIMD3(70, 0, 0)), SIMD3(-1, 0, 0))
        #expect(shapes(collision(editor)) == ["0 0 0 200 200 200", "200 0 0 300 100 100"])
        editor.inOneStep { modeling.duplicateSelection() }
        #expect(collision(editor).pieces.count == 3 && modeling.takesParts)
        editor.inOneStep { modeling.deleteSelection() }
        #expect(collision(editor).pieces.count == 2)
        // Without anything else in the object, the model is still never touched.
        #expect(editor.project.layers[1].mesh.revision == model)
        // What was selected in between is taken back as well.
        while editor.document.history.position > 0 { editor.undo() }
        #expect(editor.project.layers.count == 1 && editor.activeLayer?.isCollision == false)
        while editor.document.history.position < 5 { editor.redo() }
        #expect(editor.project.layers[0].isCollision && editor.project.layers[0].mesh.pieces.count == 2 && !editor.canRedo)
    }

    @Test func boxesTakeShapesTogether() {
        let editor = editor(), modeling = editor.modeling!
        editor.inOneStep { editor.addCollision(to: editor.project.activeObjectID) }
        modeling.tool = .solid(.box)
        editor.inOneStep { modeling.tap(touch(SIMD3(3.5, 0, 0.5), editor)) }
        modeling.tool = .select
        modeling.elementKind = .object
        // From outside of everything to the other side.
        let start = CanvasTouch(location: CGPoint(x: 5, y: 5), size: Self.size, camera: editor.camera)
        let end = CanvasTouch(location: CGPoint(x: 1190, y: 790), size: Self.size, camera: editor.camera)
        editor.inOneStep {
            modeling.beginStroke(start)
            modeling.moveStroke(end)
            modeling.endStroke()
        }
        #expect(modeling.takesParts && modeling.selection.faces.count == 12)
        modeling.invertSelection()
        #expect(modeling.selection.faces.isEmpty)
        modeling.selectAll()
        #expect(modeling.selection.faces.count == 12)
        // The same things in hand, seen as points, and back.
        modeling.elementKind = .point
        #expect(modeling.selection.points.count == 16)
        modeling.selection.points = [modeling.selection.points.min()!]
        modeling.elementKind = .object
        #expect(modeling.selection.faces.count == 6 && modeling.takesParts)
    }

    /// All tools of a normal layer, one after the other.
    @Test func pointsEdgesAndTilesCanBeChanged() {
        let editor = editor(), modeling = editor.modeling!, model = editor.project.layers[0].mesh.revision
        editor.inOneStep { editor.addCollision(to: editor.project.activeObjectID) }
        modeling.elementKind = .point
        modeling.clearSelection()
        editor.inOneStep { modeling.tap(touch(SIMD3(2, 2, 2), editor)) }
        #expect(modeling.selection.points.count == 1)
        drag(editor, gizmoSpot(editor, SIMD3(0, 70, 0)), SIMD3(0, 1, 0))
        #expect(collision(editor).bounds?.max == SIMD3(2, 3, 2) && collision(editor).vertices.count == 8)

        modeling.elementKind = .face
        modeling.clearSelection()
        editor.inOneStep { modeling.tap(touch(SIMD3(2, 1, 1), editor)) }
        #expect(modeling.selection.faces.count == 1)
        editor.inOneStep { modeling.extrude() }
        #expect(collision(editor).bounds?.max.x == 3 && collision(editor).pieces.count == 1)
        editor.inOneStep { modeling.deleteSelection() }
        modeling.elementKind = .edge
        modeling.selection = ModelSelection(edges: Set(collision(editor).uniqueEdges.filter { collision(editor).position($0.a).x == 3 && collision(editor).position($0.b).x == 3 }))
        #expect(modeling.canFill)
        editor.inOneStep { modeling.fillSelection() }
        #expect(EdgeTable(collision(editor)).borders.isEmpty)
        modeling.elementKind = .edge
        modeling.selection = ModelSelection(edges: [collision(editor).uniqueEdges[0]])
        let before = collision(editor).faces.count
        editor.inOneStep { modeling.bevelSelection() }
        #expect(collision(editor).faces.count > before)

        modeling.tool = .cut(.loop)
        let uncut = collision(editor).faces.count
        editor.inOneStep { modeling.tap(touch(SIMD3(1, 1, 2), editor)) }
        #expect(collision(editor).faces.count > uncut)
        modeling.tool = .erase
        editor.inOneStep { modeling.tap(touch(SIMD3(0.4, 1, 2), editor)) }
        #expect(!EdgeTable(collision(editor)).borders.isEmpty)
        #expect(editor.project.layers[1].mesh.revision == model)
    }

    /// Everything in the gallery can be drawn into a collision, next to what is there, and is as simple as it gets. Sprites are not in it then.
    @Test(arguments: SolidKind.allCases.filter { $0 != .sprite }) func everyShapeCanBeAdded(_ kind: SolidKind) {
        let editor = editor(), modeling = editor.modeling!, before = editor.project.layers[0].mesh.revision
        editor.inOneStep { editor.addCollision(to: editor.project.activeObjectID) }
        modeling.tool = .solid(kind)
        // Right beside the shape that is there already.
        editor.inOneStep { modeling.tap(touch(SIMD3(2.5, 0, 0.5), editor)) }
        let mesh = collision(editor), added = mesh.pieces.map { mesh.extracting($0) }.filter { $0.bounds?.max != SIMD3(2, 2, 2) }
        #expect(mesh.pieces.count > 1 && !added.isEmpty, "\(kind)")
        #expect(shapes(mesh).contains("0 0 0 200 200 200"), "\(kind) changed the first shape")
        let model = editor.project.layers[1].mesh, whole = Solid(kind: kind, origin: .zero, size: modeling.options(for: kind).size, detail: modeling.options(for: kind).detail, turns: 0)
        let tiles = whole.mesh(brush: modeling.brush, sheet: editor.activeSheet!, tileLength: 1).faces.count
        print("COLLISION \(kind): \(added.reduce(0) { $0 + $1.faces.count }) faces instead of \(tiles)")
        #expect(added.reduce(0) { $0 + $1.faces.count } <= tiles && model.revision == before)
        // Its handles still work, and it stays one step.
        editor.undo()
        #expect(shapes(collision(editor)) == ["0 0 0 200 200 200"])
    }

    @Test func readyMadeShapesCanBeAddedLater() {
        let editor = editor(), object = editor.project.activeObjectID
        editor.inOneStep { editor.addCollision(nil, to: object) }
        let id = editor.activeLayer!.id
        #expect(editor.activeLayer?.isCollision == true && collision(editor).isEmpty && editor.modeling.tool.places)
        for (index, shape) in CollisionShape.allCases.enumerated() {
            editor.inOneStep { editor.addShape(shape, toCollision: id) }
            #expect(editor.modeling.takesParts && !editor.modeling.selection.isEmpty)
            #expect(collision(editor).pieces.count == index + 1)
        }
        editor.undo()
        #expect(collision(editor).pieces.count == CollisionShape.allCases.count - 1)
    }

    @Test func tilesInOnePlaneBecomeOne() {
        var mesh = Mesh()
        mesh.addBlocks(at: .zero, count: SIMD3(4, 2, 3), size: 1, uv: { _, _ in Self.uv }, sheet: UUID())
        #expect(mesh.withoutSeams().faces.count == 6 && mesh.withoutSeams().vertices.count == 8 && abs(volume(mesh.withoutSeams()) - 24) < 1e-3)
        // Sides with a dent are divided, and nothing opens up beside them.
        mesh.addBlocks(at: SIMD3(0, 2, 0), count: SIMD3(2, 1, 3), size: 1, uv: { _, _ in Self.uv }, sheet: UUID())
        let simple = mesh.withoutSeams()
        #expect(simple.faces.count <= 14 && EdgeTable(simple).borders.isEmpty && abs(volume(simple) - 30) < 1e-3)
    }

    /// Whoever comes back to a project works on what can be seen.
    @Test func hiddenOnesAreNotInHandLater() {
        let settings = CanvasSettings.shared, shows = settings.showsCollisions, editor = editor()
        defer { settings.showsCollisions = shows }
        editor.inOneStep { editor.addCollision(to: editor.project.activeObjectID) }
        let memory = editor.toolMemory
        #expect(editor.activeLayer?.isCollision == true)
        for isShown in [true, false] {
            settings.showsCollisions = isShown
            let later = Editor(document: ProjectDocument(project: editor.project))
            later.toolMemory = memory
            #expect(later.activeLayer?.isCollision == isShown)
        }
    }

    @Test func hidingThemPutsThemOutOfReach() {
        let editor = editor()
        editor.inOneStep { editor.addCollision(.exact, to: editor.project.activeObjectID) }
        CanvasSettings.shared.showsCollisions = false
        defer { CanvasSettings.shared.showsCollisions = true }
        editor.leaveCollision()
        #expect(editor.activeLayer?.isCollision == false && editor.modeling.selection.isEmpty)
        #expect(editor.sceneFrame(camera: editor.camera, colors: CanvasColors(.current), size: Self.size, isPreview: false).overlay.still.isEmpty)
        editor.activateLayer(editor.project.layers[0].id)
        #expect(CanvasSettings.shared.showsCollisions)
    }

    @Test func theyAreSavedAndLinkedAndStayAwayFromBones() throws {
        var project = block(2)
        let id = project.activeObjectID, copy = project.addLinkedCopy(of: id, named: "Second")!
        let editor = Editor(document: ProjectDocument(project: project))
        editor.inOneStep { editor.addCollision(.box, to: id) }
        #expect(editor.project.objects.first { $0.id == copy }?.layers.first?.collision?.hue == .green)
        let saved = try ProjectPackage.read(ProjectPackage.write(editor.project))
        #expect(saved.objects.allSatisfy { $0.layers[0].isCollision && $0.layers[0].ignoresBones == true })
        #expect(saved.objects.allSatisfy { $0.pictureLayers.count == 1 })
    }

    /// An exact shape of a large model must not slow down the canvas.
    @Test func largeShapesDrawQuickly() {
        var project = Project.starter()
        let sheet = project.sheets[0].id
        project.layers[0].mesh.edit { vertices, faces in
            for index in 0..<20_000 {
                let base = SIMD3(Float(index % 200), sin(Float(index)), Float(index / 200)), first = vertices.count
                vertices += [base, base + .right, base + .right + SIMD3(0, 0.3, 1), base + SIMD3(0, 0, 1)].map { Vertex(position: $0) }
                faces.append(Face(corners: SIMD4(Int32(first), Int32(first + 1), Int32(first + 2), Int32(first + 3)), uv: .zero, sheet: sheet))
            }
        }
        let editor = Editor(document: ProjectDocument(project: project)), clock = ContinuousClock()
        func image() { _ = editor.sceneFrame(camera: editor.camera, colors: CanvasColors(.current), size: Self.size, isPreview: false) }
        image()
        let before = clock.measure { for _ in 0..<10 { image() } }
        let making = clock.measure { editor.inOneStep { editor.addCollision(.exact, to: editor.project.activeObjectID) } }
        editor.leaveCollision()
        image()
        let time = clock.measure { for _ in 0..<10 { image() } }
        print("COLLISION exact shape of 20000 tiles: \(making) to make, \(time / 10) for every image, \(before / 10) without it")
        #expect(time / 10 < before / 10 + .milliseconds(2))
    }
}
