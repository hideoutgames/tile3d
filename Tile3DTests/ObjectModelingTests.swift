import CoreGraphics
import Foundation
import simd
import Testing
@testable import Tile3D

/// Works with whole objects the way fingers do.
@MainActor struct ObjectModelingTests {
    private static let size = CGSize(width: 1194, height: 834)
    private let editor: Editor
    private var modeling: ModelingController { editor.modeling }
    private var project: Project { editor.project }

    init() {
        editor = Editor(document: ProjectDocument(project: .starter()))
        editor.camera = OrbitCamera(target: SIMD3(2, 0.5, 1), yaw: 0.5, pitch: 0.6, distance: 16)
        modeling.elementKind = .point
        Self.useSettings()
    }

    /// Other tests run in between and share these settings, so all of them agree on the same values.
    private static func useSettings() {
        CanvasSettings.shared.placesOnCells = true
        CanvasSettings.shared.snapPixels = 1
        CanvasSettings.shared.snapsToTile = false
        CanvasSettings.shared.repeatsMovement = true
    }

    // MARK: Fingers

    private func screen(_ place: SIMD3<Float>) -> CGPoint { editor.camera.project(place, in: Self.size)! }
    private func touch(_ point: CGPoint) -> CanvasTouch { CanvasTouch(location: point, size: Self.size, camera: editor.camera) }

    /// Steps end with the event that they belong to.
    private func rest() async throws {
        try await Task.sleep(for: .milliseconds(25))
        Self.useSettings()
    }

    private func tap(_ place: SIMD3<Float>) async throws {
        modeling.tap(touch(screen(place)))
        try await rest()
    }

    /// Drags by whole tiles.
    private func drag(_ start: CGPoint, _ end: CGPoint) async throws {
        CanvasSettings.shared.snapsToTile = true
        modeling.beginStroke(touch(start))
        for step in 1...10 {
            let share = CGFloat(step) / 10
            modeling.moveStroke(touch(CGPoint(x: start.x + (end.x - start.x) * share, y: start.y + (end.y - start.y) * share)))
        }
        modeling.endStroke()
        CanvasSettings.shared.snapsToTile = false
        try await rest()
    }

    private func box(_ size: SIMD3<Int>, at place: SIMD3<Float>) -> Mesh {
        var mesh = Mesh()
        mesh.addBlocks(at: place, count: size, size: 1, uv: { _, _ in [SIMD2(0, 16), SIMD2(16, 16), SIMD2(16, 0), .zero] }, sheet: editor.activeSheet!.id)
        return mesh
    }

    /// Puts two boxes into the scene, each an object of its own. The second one is active.
    private func twoBoxes() async throws -> (first: UUID, second: UUID) {
        let first = project.activeObjectID
        editor.changeMesh { $0 = box(.one, at: .zero) }
        try await rest()
        editor.addObject()
        editor.change { [mesh = box(SIMD3(1, 2, 1), at: SIMD3(4, 0, 0))] in
            $0.layers[0].mesh = mesh
            $0.objects[1].origin = SIMD3(4.5, 0, 0.5)
        }
        try await rest()
        modeling.tool = .select
        return (first, project.activeObjectID)
    }

    /// Where an arrow or a knob of the handles is on the screen.
    private func grip(_ handle: TransformGizmo.Handle) throws -> CGPoint {
        let gizmo = try #require(modeling.handles(editor.camera, Self.size)), unit = editor.camera.unitsPerPoint(at: gizmo.center, in: Self.size)
        let axes: [SIMD3<Float>] = [.right, .up, .forward]
        let place: SIMD3<Float> = switch handle {
        case .move(let axis): gizmo.center + axes[axis] * 76 * unit
        case .stretch(let axis): gizmo.center - axes[axis] * 46 * unit
        case .scale: try #require(gizmo.scaleKnob(editor.camera, Self.size)).place
        default: gizmo.center
        }
        let point = screen(place)
        #expect(gizmo.handle(at: point, camera: editor.camera, size: Self.size) == handle)
        return point
    }

    private func bounds(_ id: UUID) -> BoundingBox { project.objects[project.objectIndex(id)!].bounds! }

    // MARK: Selecting

    @Test func aTapSelectsAWholeObject() async throws {
        let (first, second) = try await twoBoxes()
        modeling.elementKind = .object
        #expect(modeling.selection.isEmpty)
        // The first tap only selects, wherever the handles are going to be.
        try await tap(SIMD3(4.5, 0.02, 1))
        #expect(modeling.selection.objects == [second])
        #expect(modeling.adjustableTransformation == nil)
        try await tap(SIMD3(0.5, 1, 0.5))
        #expect(modeling.selection.objects == [first])
        #expect(project.activeObjectID == first)
        try await tap(SIMD3(-3, 0, 3))
        #expect(modeling.selection.isEmpty)
        modeling.selectAll()
        #expect(modeling.selection.objects == [first, second])
    }

    @Test func aBoxSelectsSeveral() async throws {
        let (first, second) = try await twoBoxes()
        modeling.elementKind = .object
        modeling.clearSelection()
        try await drag(CGPoint(x: 60, y: 60), CGPoint(x: 1150, y: 800))
        #expect(modeling.selection.objects == [first, second])
        modeling.clearSelection()
        let corner = screen(SIMD3(0.5, 0.5, 0.5))
        try await drag(CGPoint(x: corner.x - 130, y: corner.y - 130), CGPoint(x: corner.x + 130, y: corner.y + 130))
        #expect(modeling.selection.objects == [first])
        #expect(project.activeObjectID == first)
    }

    /// What is drawn on top is what the finger touches.
    @Test func handlesWinOverWhatIsBehindThem() async throws {
        let (first, second) = try await twoBoxes()
        editor.transformObjects([first], by: simd_float4x4(translation: SIMD3(4, 0, 0)))
        try await rest()
        modeling.select(objects: [first])
        let unit = editor.camera.unitsPerPoint(at: project.activeObject.origin, in: Self.size), arrow = project.activeObject.origin + SIMD3(0, 70 * unit, 0)
        #expect(modeling.sceneHit(touch(screen(arrow)))?.object == second)
        try await tap(arrow)
        #expect(modeling.selection.objects == [first])
        #expect(modeling.adjustableTransformation?.amounts == [Transformation.Amount(axis: 1, value: 0, unit: .pixels)])
        // Beside the handles, the model is meant.
        let gizmo = try #require(modeling.objectGizmo(editor.camera, Self.size))
        let beside = try #require([SIMD3<Float>(4.9, 2, 0.1), SIMD3(4.5, 2, 0.5), SIMD3(5, 1.5, 0.5), SIMD3(4.9, 1.5, 1)].first {
            gizmo.handle(at: screen($0), camera: editor.camera, size: Self.size, isTap: true) == nil
        })
        try await tap(beside)
        #expect(modeling.selection.objects == [second])
    }

    @Test func allPointsOfAnObjectGoOnBeingSelected() async throws {
        let (_, second) = try await twoBoxes()
        modeling.select(objects: [second])
        modeling.elementKind = .point
        #expect(modeling.selection.points.count == 12)
        modeling.elementKind = .object
        modeling.elementKind = .face
        #expect(modeling.selection.faces.count == 10)
    }

    @Test func aTapOnAnotherObjectGoesThere() async throws {
        let (first, second) = try await twoBoxes()
        modeling.elementKind = .face
        try await tap(SIMD3(0.5, 1, 0.5))
        #expect(project.activeObjectID == first)
        #expect(modeling.selection.faces.count == 1)
        modeling.tool = .paint
        try await tap(SIMD3(4.5, 2, 0.5))
        #expect(project.activeObjectID == second)
        // A point at the rim is meant, and not what is behind it.
        modeling.tool = .select
        modeling.elementKind = .point
        try await tap(SIMD3(4, 2, 1))
        #expect(project.activeObjectID == second)
        #expect(modeling.selection.points.count == 1)
    }

    // MARK: Moving

    @Test func movingIsOneStep() async throws {
        let (_, second) = try await twoBoxes()
        modeling.select(objects: [second])
        let start = try grip(.move(1)), unit = editor.camera.unitsPerPoint(at: SIMD3(4.5, 0, 0.5), in: Self.size)
        try await drag(start, screen(SIMD3(4.5, 76 * unit + 2, 0.5)))
        #expect(bounds(second).min == SIMD3(4, 2, 0))
        #expect(project.activeObject.origin == SIMD3(4.5, 2, 0.5))
        #expect(modeling.objectMove == nil)
        editor.undo()
        #expect(bounds(second).min == SIMD3(4, 0, 0))
        #expect(modeling.selection.objects == [second])
    }

    @Test func objectsStretchAndScaleAroundTheirOrigin() async throws {
        let (_, second) = try await twoBoxes()
        modeling.select(objects: [second])
        let gizmo = try #require(modeling.objectGizmo(editor.camera, Self.size))
        modeling.prepare(.scale, gizmo, editor.camera)
        modeling.setAmount(200, at: 0)
        try await rest()
        #expect(bounds(second).min == SIMD3(3.5, 0, -0.5))
        #expect(bounds(second).max == SIMD3(5.5, 4, 1.5))
        let next = try #require(modeling.objectGizmo(editor.camera, Self.size))
        modeling.prepare(.stretch(1), next, editor.camera)
        modeling.setAmount(16, at: 0)
        #expect(bounds(second).max == SIMD3(5.5, 1, 1.5))
    }

    /// Petals that go around the middle of a flower, each one ten degrees farther and five pixels higher.
    @Test func duplicatesGoOnTheWayTheLastOneWasMoved() async throws {
        let (_, petal) = try await twoBoxes()
        editor.updateObject(petal) { $0.origin = SIMD3(0.5, 0, 0.5) }
        try await rest()
        modeling.select(objects: [petal])
        modeling.duplicateWhole()
        try await rest()
        let copy = try #require(modeling.selection.objects.first)
        #expect(copy != petal)
        modeling.prepare(.turn(1), try #require(modeling.objectGizmo(editor.camera, Self.size)), editor.camera)
        modeling.setAmount(10, at: 0)
        try await rest()
        modeling.prepare(.move(1), try #require(modeling.objectGizmo(editor.camera, Self.size)), editor.camera)
        modeling.setAmount(5, at: 0)
        try await rest()
        modeling.duplicateWhole()
        try await rest()
        modeling.duplicateWhole()
        try await rest()
        #expect(project.objects.count == 5)
        let last = project.activeObject, height = Float(15) / 16
        #expect(abs(last.bounds!.min.y - height) < 1e-3)
        let expected = simd_quatf(angle: .pi / 6, axis: .up).act(SIMD3(3.5, 0, -0.5)) + SIMD3(0.5, height, 0.5)
        #expect(last.layers[0].mesh.vertices.contains { simd_distance($0.position, expected) < 1e-3 })
        CanvasSettings.shared.repeatsMovement = false
        modeling.duplicateWhole()
        #expect(project.activeObject.bounds! == last.bounds!)
        CanvasSettings.shared.repeatsMovement = true
    }

    /// The knob belongs to the thing that it scales, so it never floats beside it on its own.
    @Test func theScaleKnobStaysWithTheOutline() async throws {
        let (first, second) = try await twoBoxes()
        modeling.select(objects: [second])
        let points = project.activeObject.layers[0].mesh.vertices.map(\.position)
        var isTied = false, isFree = false
        for distance in stride(from: Float(5), through: 60, by: 2.5) {
            for yaw in stride(from: Float(0), to: 6, by: 0.7) {
                let camera = OrbitCamera(target: SIMD3(4.5, 1, 0.5), yaw: yaw, pitch: 0.5, distance: distance)
                let knob = try #require(modeling.objectGizmo(camera, Self.size)?.scaleKnob(camera, Self.size))
                #expect(points.contains(knob.tie ?? knob.place))
                if knob.tie == nil { isFree = true } else { isTied = true }
            }
        }
        #expect(isTied && isFree)
        // While it is dragged, it follows the finger instead of changing places.
        modeling.select(objects: [first])
        let start = try grip(.scale), gizmo = try #require(modeling.objectGizmo(editor.camera, Self.size)), middle = screen(gizmo.center)
        modeling.beginStroke(touch(start))
        for share in [CGFloat(1.6), 1.1, 0.6] {
            modeling.moveStroke(touch(CGPoint(x: middle.x + (start.x - middle.x) * share, y: middle.y + (start.y - middle.y) * share)))
            guard case .transform(let transformation, _) = modeling.stroke else { break }
            let place = try #require(transformation.movedGizmo.scaleKnob(editor.camera, Self.size)).place
            let expected = gizmo.center + (try #require(gizmo.scaleKnob(editor.camera, Self.size)).place - gizmo.center) * transformation.change.scale.x
            #expect(simd_distance(place, expected) < 1e-3)
        }
        modeling.cancelStroke()
    }

    // MARK: Numbers

    @Test func typedNumbersReplaceTheDrag() async throws {
        let (_, second) = try await twoBoxes()
        modeling.select(objects: [second])
        let start = try grip(.move(0)), unit = editor.camera.unitsPerPoint(at: SIMD3(4.5, 0, 0.5), in: Self.size)
        try await drag(start, screen(SIMD3(4.5 + 76 * unit + 1, 0, 0.5)))
        #expect(modeling.adjustableTransformation?.amounts == [Transformation.Amount(axis: 0, value: 16, unit: .pixels)])
        for value in [Double(2), 24, -8] {
            modeling.setAmount(value, at: 0)
            try await rest()
            #expect(bounds(second).min.x == 4 + Float(value) / 16)
        }
        // All of that was one step.
        editor.undo()
        #expect(bounds(second).min.x == 4)
        #expect(modeling.adjustableTransformation == nil)
        try await rest()
        editor.undo()
        #expect(project.objects.count == 1)
    }

    @Test func numbersWorkForTilesToo() async throws {
        editor.changeMesh { $0 = box(.one, at: .zero) }
        try await rest()
        modeling.tool = .select
        modeling.elementKind = .face
        try await tap(SIMD3(0.5, 1, 0.5))
        let gizmo = try #require(modeling.gizmo), unit = editor.camera.unitsPerPoint(at: gizmo.center, in: Self.size)
        try await drag(screen(gizmo.center + SIMD3(0, 80 * unit, 0)), screen(gizmo.center + SIMD3(0, 80 * unit + 1, 0)))
        #expect(editor.activeLayer?.mesh.bounds?.max.y == 2)
        modeling.setAmount(40, at: 0)
        try await rest()
        #expect(editor.activeLayer?.mesh.bounds?.max.y == 3.5)
        #expect(modeling.selection.faces.count == 1)
        modeling.setAmount(0, at: 0)
        try await rest()
        #expect(editor.activeLayer?.mesh.faces.count == 6)
        modeling.setAmount(16, at: 0)
        try await rest()
        #expect(editor.activeLayer?.mesh.bounds?.max.y == 2)
        editor.undo()
        #expect(editor.activeLayer?.mesh.bounds?.max.y == 1)
    }

    /// Somebody can type forever. Things stop where they can still be found, and nothing gets larger than the way there.
    @Test(arguments: [1e45, -1e45, 1e12, 70_000, .infinity, .nan]) func numbersThatAreFarTooLongStopSomewhere(_ number: Double) async throws {
        let (_, second) = try await twoBoxes()
        for handle in [TransformGizmo.Handle.move(0), .slide, .turn(1), .stretch(1), .scale] {
            modeling.select(objects: [second])
            modeling.prepare(handle, try #require(modeling.objectGizmo(editor.camera, Self.size)), editor.camera)
            let typed = modeling.setAmount(number, at: 0)
            try await rest()
            let reach = Transformation.reach, bounds = bounds(second), size = bounds.max - bounds.min
            #expect(typed.isFinite && typed == modeling.adjustableTransformation?.amounts[0].value, "\(handle)")
            #expect(simd_abs(project.activeObject.origin).max() <= reach && size.max() <= reach * 1.01 && size.min() > 0, "\(handle) \(bounds)")
            // It goes on from there, and back again.
            modeling.setAmount(16, at: 0)
            try await rest()
            #expect(simd_abs(project.activeObject.origin).max() < 8, "\(handle)")
            editor.undo()
        }
    }

    @Test(arguments: [1e45, -1e45, 1e12, .infinity, .nan]) func wallsAreNotPulledForever(_ number: Double) async throws {
        editor.changeMesh { $0 = box(.one, at: .zero) }
        try await rest()
        modeling.select(faces: [try #require(editor.activeLayer?.mesh.faces.indices.first { editor.activeLayer!.mesh.normal(of: $0).y > 0.9 })])
        modeling.extrude()
        try await rest()
        #expect(editor.activeLayer?.mesh.bounds?.max.y == 2)
        modeling.setAmount(number, at: 0)
        try await rest()
        let bounds = try #require(editor.activeLayer?.mesh.bounds)
        #expect(bounds.max.y <= Transformation.reach && bounds.min.y >= -Transformation.reach)
        modeling.setAmount(16, at: 0)
        try await rest()
        #expect(editor.activeLayer?.mesh.bounds?.max.y == 2)
    }

    // MARK: Origin

    @Test func anOriginHoldsOnToTheMiddleOfAnotherObject() async throws {
        let (_, second) = try await twoBoxes()
        modeling.select(objects: [second])
        modeling.movesOrigin = true
        let middle = screen(SIMD3(0.5, 0.5, 0.5))
        try await drag(try grip(.slide), CGPoint(x: middle.x + 9, y: middle.y - 7))
        #expect(project.activeObject.origin == SIMD3(0.5, 0.5, 0.5))
        // The object itself stays.
        #expect(project.activeObject.bounds!.min == SIMD3(4, 0, 0))
        modeling.moveOriginToBottom()
        #expect(project.activeObject.origin == SIMD3(4.5, 0, 0.5))
    }

    /// With several objects in hand, all of them get the same origin. The menu gives each of them its own back.
    @Test func originsOfAllObjectsMoveTogether() async throws {
        _ = try await twoBoxes()
        modeling.elementKind = .object
        modeling.selectAll()
        #expect(modeling.selection.objects.count == 2)
        modeling.movesOrigin = true
        let before = project.objects.map(\.origin), bounds = project.objects.map { $0.bounds!.min }, middle = screen(SIMD3(0.5, 0.5, 0.5))
        try await drag(try grip(.slide), CGPoint(x: middle.x + 9, y: middle.y - 7))
        #expect(project.objects.map(\.origin) == [SIMD3(0.5, 0.5, 0.5), SIMD3(0.5, 0.5, 0.5)] && project.objects.map { $0.bounds!.min } == bounds)
        // That is one step, like everything.
        editor.undo()
        #expect(project.objects.map(\.origin) == before)
        editor.redo()
        modeling.moveOriginToBottom()
        try await rest()
        #expect(project.objects.map(\.origin) == project.objects.map { SIMD3(($0.bounds!.min.x + $0.bounds!.max.x) / 2, $0.bounds!.min.y, ($0.bounds!.min.z + $0.bounds!.max.z) / 2) })
        modeling.moveOriginToMiddle()
        try await rest()
        #expect(project.objects.map(\.origin) == project.objects.map { ($0.bounds!.min + $0.bounds!.max) / 2 })
        editor.undo()
        editor.undo()
        #expect(project.objects.map(\.origin) == [SIMD3(0.5, 0.5, 0.5), SIMD3(0.5, 0.5, 0.5)])
    }

    /// Only the handles move an origin. A tap does what it does everywhere else.
    @Test func tapsNeverMoveAnOrigin() async throws {
        let (first, second) = try await twoBoxes()
        modeling.select(objects: [second])
        modeling.movesOrigin = true
        let origins = project.objects.map(\.origin), steps = editor.changeCount
        // On the object itself, and on one of the handles.
        try await tap(SIMD3(4.9, 1.7, 1))
        #expect(modeling.selection == ModelSelection(objects: [second]) && modeling.movesOrigin)
        modeling.tap(touch(try grip(.slide)))
        #expect(modeling.selection == ModelSelection(objects: [second]) && modeling.movesOrigin && modeling.lastTransformation == nil)
        // Another object is the next one whose origin can be moved.
        try await tap(SIMD3(0.5, 1, 0.5))
        #expect(modeling.selection == ModelSelection(objects: [first]) && modeling.movesOrigin)
        // A blank place takes nothing in hand, and then handles move objects again.
        try await tap(SIMD3(-6, 0, 6))
        #expect(modeling.selection.isEmpty && !modeling.movesOrigin)
        #expect(project.objects.map(\.origin) == origins && editor.changeCount == steps)
    }

    /// Nobody has chosen anything yet when a project opens, and nothing that happens by itself changes that.
    @Test func selectingStartsWithObjectsAndNothingSelected() async throws {
        let editor = Editor(document: ProjectDocument(project: try #require(Starter.empty.project))), modeling = editor.modeling!
        #expect(modeling.tool == .select && modeling.elementKind == .object && modeling.selection.isEmpty)
        editor.toolMemory = editor.toolMemory
        editor.validate()
        for mode in [EditorMode.pixel, .rig, .animate, .model] { editor.mode = mode }
        modeling.tool = .tile
        modeling.tool = .select
        editor.projectWasReplaced()
        #expect(modeling.elementKind == .object && modeling.selection.isEmpty && !editor.canUndo)
        // Whoever worked on tiles goes on with them, as long as the project is open.
        modeling.elementKind = .face
        modeling.tool = .tile
        modeling.tool = .select
        #expect(modeling.elementKind == .face)
    }

    @Test func newObjectsStandWhereTheyBegin() async throws {
        modeling.tool = .solid(.box)
        try await tap(SIMD3(0.5, 0, 0.5))
        #expect(project.activeObject.origin == .zero)
        editor.addObject()
        try await rest()
        modeling.tool = .solid(.box)
        try await tap(SIMD3(4.5, 0, 2.5))
        #expect(project.activeObject.origin == SIMD3(4.5, 0, 2.5))
    }

    // MARK: Building

    @Test func thingsStandOnOtherObjects() async throws {
        let (first, second) = try await twoBoxes()
        modeling.tool = .solid(.box)
        try await tap(SIMD3(0.5, 1, 0.5))
        #expect(project.activeObjectID == second)
        #expect(modeling.draft?.solid.origin == SIMD3(0, 1, 0))
        // Tiles on the sides of another object belong to the one in hand as well, however many there are.
        modeling.tool = .tile
        let count = project.activeObject.layers[0].mesh.faces.count, old = project.objects.first { $0.id == first }!.layers[0].mesh.revision
        for (number, place) in [SIMD3<Float>(0.6, 0.5, 1), SIMD3(1, 0.5, 0.4)].enumerated() {
            try await tap(place)
            #expect(project.activeObjectID == second && project.activeObject.layers[0].mesh.faces.count == count + number + 1)
        }
        #expect(project.objects.first { $0.id == first }!.layers[0].mesh.revision == old)
    }

    @Test func tilesBecomeAnObjectOfTheirOwn() async throws {
        let (_, second) = try await twoBoxes()
        modeling.elementKind = .face
        modeling.selection = ModelSelection(faces: Set(project.layers[0].mesh.faces.indices.filter { project.layers[0].mesh.center(of: $0).y > 1 }))
        modeling.moveSelectionToNewObject()
        #expect(project.objects.count == 3)
        #expect(modeling.elementKind == .object)
        #expect(modeling.selection.objects == [project.activeObjectID])
        #expect(project.activeObject.bounds!.min.y == 1)
        #expect(project.activeObject.origin == SIMD3(4.5, 1, 0.5))
        #expect(bounds(second).max.y == 1)
    }

    @Test func joinedObjectsAreOne() async throws {
        let (first, _) = try await twoBoxes()
        modeling.elementKind = .object
        modeling.selectAll()
        modeling.joinObjects()
        #expect(project.objects.map(\.id) == [first])
        #expect(project.layers.count == 2)
        #expect(modeling.selection.objects == [first])
    }

    @Test func mirroringGoesAroundTheOrigin() async throws {
        let (_, second) = try await twoBoxes()
        editor.updateObject(second) { $0.origin = .zero }
        modeling.select(objects: [second])
        modeling.flipWhole(axis: 0)
        #expect(bounds(second).min == SIMD3(-5, 0, 0))
        let mesh = project.activeObject.layers[0].mesh, middle = SIMD3<Float>(-4.5, 1, 0.5)
        #expect(mesh.faces.indices.allSatisfy { dot(mesh.normal(of: $0), mesh.center(of: $0) - middle) > 0 })
    }
}
