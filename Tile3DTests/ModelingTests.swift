import Foundation
import simd
import Testing
import UIKit
@testable import Tile3D

/// Works with the tools the way fingers do: at places on the screen.
@MainActor struct ModelingTests {
    private static let size = CGSize(width: 1194, height: 834)
    private let editor: Editor
    private var modeling: ModelingController { editor.modeling }
    private var mesh: Mesh { editor.activeLayer!.mesh }

    init() {
        editor = Editor(document: ProjectDocument(project: .starter()))
        editor.camera = OrbitCamera(target: SIMD3(1.5, 0.5, 1.5), yaw: 0.6, pitch: 0.6, distance: 12)
        CanvasSettings.shared.placesOnCells = true
        CanvasSettings.shared.snapPixels = 1
        CanvasSettings.shared.snapsToTile = false
        CanvasSettings.shared.repeatsMovement = true
        CanvasSettings.shared.asksToConvert = false
        modeling.elementKind = .face
    }

    private func screen(_ place: SIMD3<Float>) -> CGPoint { editor.camera.project(place, in: Self.size)! }
    private func touch(_ point: CGPoint) -> CanvasTouch { CanvasTouch(location: point, size: Self.size, camera: editor.camera) }

    private func inOneStep(_ body: () -> Void) {
        editor.endMoment()
        body()
        editor.endMoment()
    }

    private func tap(_ place: SIMD3<Float>) { inOneStep { modeling.tap(touch(screen(place))) } }

    private func drag(_ start: CGPoint, _ end: CGPoint, steps: Int = 10) {
        inOneStep {
            modeling.beginStroke(touch(start))
            for step in 1...steps {
                let share = CGFloat(step) / CGFloat(steps)
                modeling.moveStroke(touch(CGPoint(x: start.x + (end.x - start.x) * share, y: start.y + (end.y - start.y) * share)))
            }
            modeling.endStroke()
        }
    }

    private func drag(_ start: SIMD3<Float>, _ end: SIMD3<Float>, steps: Int = 10) { drag(screen(start), screen(end), steps: steps) }

    private func buildBox(_ x: Float, _ y: Float, _ z: Float) {
        inOneStep {
            editor.changeMesh { mesh in
                mesh.addBlocks(at: .zero, count: SIMD3(Int(x), Int(y), Int(z)), size: 1, uv: { _, _ in [SIMD2(0, 16), SIMD2(16, 16), SIMD2(16, 0), .zero] }, sheet: editor.activeSheet!.id)
            }
        }
    }

    // MARK: Drawing

    @Test func aRectangleIsOneStep() {
        modeling.tool = .draw(.rectangle)
        drag(SIMD3(0.5, 0, 2.5), SIMD3(3.5, 0, 0.5))
        #expect(mesh.faces.count == 12)
        #expect(mesh.bounds!.max == SIMD3(4, 0, 3))
        editor.undo()
        #expect(mesh.isEmpty)
    }

    @Test func aLineFollowsTheLongerDirection() {
        modeling.tool = .draw(.line)
        drag(SIMD3(0.5, 0, 0.5), SIMD3(3.4, 0, 1.2))
        #expect(mesh.faces.count == 4)
        #expect(mesh.bounds!.max == SIMD3(4, 0, 1))
    }

    @Test func quickStrokesHaveNoGaps() {
        modeling.tool = .tile
        drag(SIMD3(0.5, 0, 0.5), SIMD3(5.5, 0, 0.5), steps: 1)
        #expect(mesh.faces.count == 6)
    }

    @Test func drawingContinuesTheSurfaceThatWasTouched() {
        buildBox(2, 2, 2)
        modeling.tool = .tile
        // From the front of the box out to the side. The camera would pick the floor on its own.
        drag(SIMD3(1.5, 1.5, 2), SIMD3(3.5, 1.5, 2))
        let new = mesh.faces { center, normal in center.x > 2 && abs(center.z - 2) < 1e-3 && abs(normal.z) > 0.9 }
        #expect(new.count == 2)
        #expect(mesh.faces.count == 26)
        // That was only for one stroke. The grid has not moved.
        #expect(modeling.plane == WorkPlane())
    }

    @Test func aChosenGridStaysWhereItIs() {
        buildBox(2, 2, 2)
        modeling.tool = .tile
        modeling.choose(.floor)
        for (yaw, pitch) in [(Float(0), Float(0)), (1.5, 0.1), (3, 1.4), (0.6, 0.6)] {
            editor.camera.yaw = yaw
            editor.camera.pitch = pitch
            let frame = editor.sceneFrame(camera: editor.camera, colors: CanvasColors(.current), size: Self.size, isPreview: false)
            #expect(frame.plane == WorkPlane())
        }
        tap(SIMD3(1.5, 1.5, 2))
        #expect(modeling.plane == WorkPlane())
    }

    @Test func aWallStandsWhereTheFloorIsTouched() {
        modeling.tool = .draw(.rectangle)
        drag(SIMD3(0.5, 0, 2.5), SIMD3(3.5, 0, 0.5))
        modeling.drawingPlane.lastPlace = nil
        editor.camera.target.z = 0.2
        modeling.choose(.front)
        #expect(modeling.plane.height == 0)
        tap(SIMD3(1.5, 0, 1.9))
        #expect(mesh.faces { center, normal in simd_distance(center, SIMD3(1.5, 0.5, 2)) < 1e-3 && abs(normal.z) > 0.9 }.count == 1)
        // The next row goes on top of it.
        tap(SIMD3(1.5, 1.5, 2))
        #expect(mesh.faces { center, _ in simd_distance(center, SIMD3(1.5, 1.5, 2)) < 1e-3 }.count == 1)
    }

    @Test func aPlaneInFrontOfTheModelIsUsed() {
        buildBox(2, 2, 2)
        modeling.tool = .tile
        modeling.choose(.floor)
        modeling.drawingPlane.move(by: 3)
        tap(SIMD3(1.5, 3, 1.5))
        #expect(mesh.faces { center, _ in center == SIMD3(1.5, 3, 1.5) }.count == 1)
    }

    // MARK: Shapes

    /// Every project opens with the tool for selecting, so that nobody changes anything by looking around.
    @Test func theFirstTapChangesNothing() {
        #expect(modeling.tool == .select && modeling.shape == .solid(.box))
        tap(SIMD3(1.5, 0, 1.5))
        #expect(mesh.faces.isEmpty && modeling.draft == nil && !editor.canUndo)
    }

    @Test func aTapPutsABoxOnTheFloor() throws {
        modeling.tool = modeling.shape
        tap(SIMD3(1.5, 0, 1.5))
        try #require(mesh.faces.count == 6)
        #expect(mesh.bounds!.min == SIMD3(1, 0, 1))
        #expect(modeling.draft != nil)
        #expect(modeling.solidHandles(editor.camera).count == 3)
    }

    @Test func aPlaneIsDrawnOnTheFloorAndMadeLarger() throws {
        modeling.tool = .solid(.plane)
        drag(SIMD3(0.5, 0, 2.5), SIMD3(3.5, 0, 0.5))
        #expect(mesh.faces.count == 12)
        #expect(mesh.faces.indices.allSatisfy { mesh.normal(of: $0).y > 0.99 })
        let right = SolidHandle(axis: 0, isUpper: true), draft = try #require(modeling.draft)
        #expect(modeling.solidHandles(editor.camera).contains(right))
        let place = modeling.place(of: right, on: draft, editor.camera, Self.size)
        drag(place, place + SIMD3(1, 0, 0))
        #expect(mesh.faces.count == 15)
        #expect(mesh.bounds!.max == SIMD3(5, 0, 3))
    }

    @Test func aWallFollowsTheLineOfTheGrid() {
        modeling.tool = .solid(.wall)
        drag(SIMD3(0.5, 0, 1.9), SIMD3(3.5, 0, 1.6))
        #expect(mesh.faces.count == 4)
        #expect(mesh.bounds!.min == SIMD3(0, 0, 2))
        #expect(mesh.bounds!.max == SIMD3(4, 1, 2))
        #expect(mesh.faces.indices.allSatisfy { mesh.normal(of: $0).z > 0.99 })
        // A tap close to the right side of a cell puts the wall there.
        tap(SIMD3(5.9, 0, 0.5))
        #expect(mesh.faces { center, normal in center == SIMD3(6, 0.5, 0.5) && normal.x > 0.99 }.count == 1)
    }

    @Test func thingsAreDrawnUprightInAViewFromTheSide() throws {
        editor.camera = OrbitCamera(target: SIMD3(1.5, 1.5, 1.2), yaw: 0, pitch: 0, distance: 12)
        modeling.tool = .solid(.arch)
        modeling.choose(.automatic)
        #expect(modeling.plane.orientation == .front)
        drag(SIMD3(0.5, 0.5, 1), SIMD3(3.5, 3.5, 1))
        var solid = try #require(modeling.draft?.solid)
        #expect(solid.size == SIMD3(4, 4, 1))
        #expect(solid.origin == SIMD3(0, 0, 1))
        #expect(solid.turns == 0)
        // A plane lies in the view, and a wall is drawn from corner to corner.
        modeling.tool = .solid(.wall)
        drag(SIMD3(5.5, 0.5, 1), SIMD3(6.5, 2.5, 1))
        solid = try #require(modeling.draft?.solid)
        #expect(solid.size == SIMD3(2, 3, 0))
        modeling.tool = .solid(.plane)
        drag(SIMD3(-3.5, 0.5, 1), SIMD3(-2.5, 1.5, 1))
        solid = try #require(modeling.draft?.solid)
        #expect(solid.facing == .front)
        #expect(solid.size == SIMD3(2, 2, 0))
        // Boxes begin on the plane and come toward the viewer.
        modeling.tool = .solid(.box)
        tap(SIMD3(-5.5, 0.5, 1))
        #expect(modeling.draft?.solid.origin == SIMD3(-6, 0, 1))
        #expect(modeling.draft?.shape.side == .front)
    }

    @Test func nothingSinksBelowTheFloor() {
        editor.camera = OrbitCamera(target: SIMD3(1.5, 0.5, 0), yaw: 0, pitch: 0.2, distance: 12)
        modeling.tool = .tile
        modeling.choose(.automatic)
        #expect(modeling.plane == WorkPlane(.front))
        // The floor in front of the upright plane. The tile stands where the finger is.
        tap(SIMD3(1.5, 0, 3.1))
        #expect(mesh.bounds!.min == SIMD3(1, 0, 3))
        #expect(mesh.bounds!.max == SIMD3(2, 1, 3))
        #expect(modeling.plane.height == 3)
        modeling.tool = .solid(.stairs)
        tap(SIMD3(4.5, 0, 5.2))
        #expect(modeling.draft?.solid.origin.y == 0)
    }

    @Test func theSkyIsAPlaceToo() {
        editor.camera = OrbitCamera(target: SIMD3(1.5, 0.5, 1.5), yaw: 0, pitch: 0.4, distance: 12)
        modeling.tool = .tile
        #expect(modeling.plane.isFloor)
        inOneStep { modeling.tap(touch(CGPoint(x: Self.size.width / 2, y: 4))) }
        #expect(mesh.faces.count == 1)
        #expect(abs(mesh.normal(of: 0).z) > 0.99)
    }

    @Test func shapesStandOnTheSideOfAWall() {
        buildBox(2, 3, 2)
        modeling.tool = .solid(.cone)
        tap(SIMD3(0.5, 1.5, 2))
        #expect(modeling.draft?.solid.facing == .front)
        #expect(mesh.bounds!.max.z == 3)
        #expect(mesh.vertices.contains { simd_distance($0.position, SIMD3(0.5, 1.5, 3)) < 1e-4 })
        // Stairs stay upright and stand in front of it.
        modeling.tool = .solid(.stairs)
        tap(SIMD3(1.5, 0.5, 2))
        #expect(modeling.draft?.solid.facing == .top)
        #expect(modeling.draft?.solid.origin == SIMD3(1, 0, 2))
    }

    @Test func aBoxIsDrawnAndThenPulledUp() throws {
        modeling.tool = .solid(.box)
        drag(SIMD3(0.5, 0, 2.5), SIMD3(2.5, 0, 0.5))
        #expect(mesh.bounds!.max == SIMD3(3, 1, 3))
        let draft = try #require(modeling.draft)
        let up = SolidHandle(axis: 1, isUpper: true)
        let place = modeling.place(of: up, on: draft, editor.camera, Self.size)
        #expect(modeling.canGrab(touch(screen(place))))
        drag(place, place + SIMD3(0, 2, 0))
        #expect(mesh.bounds!.max == SIMD3(3, 3, 3))
        #expect(mesh.isClosed)
        #expect(mesh.faces.count == 9 * 6)
        // Undo brings the lower box back together with its handles.
        editor.undo()
        #expect(mesh.bounds!.max == SIMD3(3, 1, 3))
        #expect(modeling.draft?.solid.size == SIMD3(3, 1, 3))
        editor.undo()
        #expect(mesh.isEmpty)
        #expect(modeling.draft == nil)
    }

    @Test func theNextShapeFollowsTheLastOne() {
        modeling.tool = .solid(.cylinder)
        tap(SIMD3(0.5, 0, 0.5))
        inOneStep { modeling.setDetail(12, of: .cylinder) }
        #expect(mesh.faces { _, normal in abs(normal.y) < 0.1 }.count == 12)
        tap(SIMD3(3.5, 0, 0.5))
        #expect(mesh.faces { center, normal in abs(normal.y) < 0.1 && center.x > 2 }.count == 12)
    }

    @Test func aTapPlacesASmallShapeAfterALargeOneWasDrawn() {
        modeling.tool = .solid(.box)
        drag(SIMD3(0.5, 0, 2.5), SIMD3(2.5, 0, 0.5))
        tap(SIMD3(4.5, 0, 0.5))
        #expect(modeling.draft?.solid.size == .one)
    }

    @Test func aRoofCoversTheHouseThatIsTapped() {
        buildBox(4, 2, 3)
        modeling.tool = .solid(.roof)
        tap(SIMD3(1.2, 2, 1.7))
        #expect(modeling.draft?.solid.size == SIMD3(4, 2, 3))
        #expect(mesh.bounds!.min == SIMD3(0, 2, 0) && mesh.bounds!.max == SIMD3(4, 4, 3) && mesh.isClosed)
        // As one layer, the ceiling and the bottom of the roof are gone.
        inOneStep { editor.mergeLayers(Set(editor.project.allLayers.map(\.id))) }
        #expect(mesh.bounds!.min == .zero && mesh.bounds!.max == SIMD3(4, 4, 3))
        #expect(mesh.isClosed)
        #expect(mesh.faces { center, normal in center.y == 2 && abs(normal.y) > 0.9 }.isEmpty)
    }

    @Test func stairsGoUpTheWayTheyAreDrawn() {
        modeling.tool = .solid(.stairs)
        drag(SIMD3(0.5, 0, 0.5), SIMD3(3.5, 0, 0.5))
        #expect(modeling.draft?.solid.turns == 3)
        let top = mesh.bounds!.max.y
        #expect(mesh.faces { center, normal in normal.y > 0.9 && center.y > top - 0.01 }.allSatisfy { mesh.center(of: $0).x > 2 })
    }

    @Test func everythingCanBeMirrored() {
        editor.mirror.isOn = true
        modeling.tool = .solid(.ramp)
        tap(SIMD3(2.5, 0, 0.5))
        #expect(mesh.bounds!.min.x == -mesh.bounds!.max.x)
        #expect(mesh.isClosed)
        #expect(mesh.volume > 0.99)
    }

    // MARK: Snapping

    @Test func aStepOfOneTileFollowsTheSheet() {
        let settings = CanvasSettings.shared
        settings.snapsToTile = true
        #expect(modeling.snapStep == 1)
        inOneStep { editor.change { $0.sheets[0].tileSize = 8 } }
        #expect(modeling.snapStep == 0.5)
        #expect(modeling.pixelStep == 0.0625)
        settings.snapPixels = 0
        #expect(modeling.snapStep == 0)
        settings.snapPixels = 1
        settings.snapsToTile = false
        #expect(modeling.snapStep == 0.0625)
    }

    @Test func pullingByTilesStaysBlocky() {
        CanvasSettings.shared.snapsToTile = true
        buildBox(2, 1, 2)
        modeling.tool = .select
        tap(SIMD3(0.5, 1, 0.5))
        let gizmo = modeling.gizmo!, unit = editor.camera.unitsPerPoint(at: gizmo.center, in: Self.size)
        let handle = gizmo.center + SIMD3(0, 80 * unit, 0)
        drag(handle, handle + SIMD3(0, 1.3, 0))
        #expect(mesh.bounds!.max.y == 2)
        CanvasSettings.shared.snapsToTile = false
    }

    // MARK: Selecting

    @Test func tapsGatherUntilSomethingIsDone() {
        buildBox(3, 1, 3)
        modeling.tool = .select
        tap(SIMD3(0.5, 1, 1.5))
        tap(SIMD3(1.5, 1, 1.5))
        #expect(modeling.selection.faces.count == 2)
        let gizmo = modeling.gizmo!, unit = editor.camera.unitsPerPoint(at: gizmo.center, in: Self.size)
        let handle = gizmo.center + SIMD3(0, 80 * unit, 0)
        #expect(modeling.canGrab(touch(screen(handle))))
        drag(handle, handle + SIMD3(0, 1, 0))
        #expect(mesh.bounds!.max.y == 2)
        #expect(mesh.isClosed)
        #expect(modeling.selection.faces == mesh.faces { center, normal in normal.y > 0.9 && center.y > 1.9 })
        tap(SIMD3(2.5, 1, 2.5))
        #expect(modeling.selection.faces.count == 1)
    }

    @Test func undoBringsBackTheSelection() {
        buildBox(3, 1, 3)
        modeling.tool = .select
        tap(SIMD3(1.5, 1, 1.5))
        let selected = modeling.selection
        inOneStep { modeling.deleteSelection() }
        #expect(modeling.selection.isEmpty)
        editor.undo()
        #expect(modeling.selection == selected)
        editor.redo()
        #expect(modeling.selection.isEmpty)
    }

    @Test func copiesGoOnTheWayTheLastOneWasMoved() {
        buildBox(1, 1, 1)
        modeling.tool = .select
        modeling.selectAll()
        inOneStep { modeling.duplicateSelection() }
        #expect(mesh.bounds!.max.x == 1)
        let gizmo = modeling.gizmo!, unit = editor.camera.unitsPerPoint(at: gizmo.center, in: Self.size)
        let handle = gizmo.center + SIMD3(80 * unit, 0, 0)
        drag(handle, handle + SIMD3(2, 0, 0))
        inOneStep { modeling.duplicateSelection() }
        inOneStep { modeling.duplicateSelection() }
        #expect(mesh.faces.count == 24)
        #expect(mesh.bounds!.max.x == 7)
        editor.undo()
        #expect(mesh.faces.count == 18)
        CanvasSettings.shared.repeatsMovement = false
        inOneStep { modeling.duplicateSelection() }
        #expect(mesh.bounds!.max.x == 5)
        CanvasSettings.shared.repeatsMovement = true
    }

    @Test func flippingIsOneStep() {
        buildBox(2, 1, 1)
        modeling.tool = .select
        modeling.selectAll()
        let before = mesh.faces
        inOneStep { modeling.flipSelection(axis: 0) }
        #expect(mesh.volume > 1.9)
        editor.undo()
        #expect(mesh.faces == before)
    }

    @Test func wallsAreRaisedFromTheRimOfAFloor() {
        modeling.tool = .solid(.plane)
        drag(SIMD3(0.5, 0, 2.5), SIMD3(3.5, 0, 0.5))
        modeling.tool = .select
        modeling.elementKind = .edge
        tap(SIMD3(1.5, 0, 3))
        // One edge can go on outward or up.
        #expect(modeling.gizmo?.pulls.count == 2)
        // All around, up is the only way.
        for place in [SIMD3<Float>(4, 0, 1.5), SIMD3(1.5, 0, 0), SIMD3(0, 0, 1.5)] { tap(place) }
        modeling.selectLoop()
        #expect(modeling.selection.edges.count == 14)
        #expect(modeling.gizmo?.pulls == [.up])
        inOneStep { modeling.extrude() }
        inOneStep { modeling.extrude() }
        #expect(mesh.faces.count == 12 + 28)
        #expect(mesh.bounds!.max == SIMD3(4, 2, 3))
        #expect(EdgeTable(mesh).borders.count == 14)
    }

    @Test func theKnobBehindATileStretchesItsWalls() {
        buildBox(2, 1, 1)
        modeling.tool = .select
        tap(SIMD3(0.5, 1, 0.5))
        tap(SIMD3(1.5, 1, 0.5))
        let gizmo = modeling.gizmo!, unit = editor.camera.unitsPerPoint(at: gizmo.center, in: Self.size)
        let knob = gizmo.center - SIMD3(0, 46 * unit, 0)
        #expect(gizmo.handle(at: screen(knob), camera: editor.camera, size: Self.size) == .stretch(1))
        drag(knob, knob + SIMD3(0, 1, 0))
        #expect(mesh.bounds!.max.y == 2)
        #expect(mesh.faces.count == 10)
        #expect(mesh.isClosed)
    }

    @Test func extrudingGoesUpByOneTile() {
        buildBox(2, 1, 1)
        modeling.tool = .select
        tap(SIMD3(0.5, 1, 0.5))
        inOneStep { modeling.extrude() }
        inOneStep { modeling.extrude() }
        #expect(mesh.bounds!.max.y == 3)
        #expect(mesh.faces.count == 10 + 8)
        #expect(modeling.selection.faces.count == 1)
    }

    @Test func theFarSideFollowsWhenStretching() {
        buildBox(2, 1, 1)
        modeling.tool = .select
        modeling.selectAll()
        let gizmo = modeling.gizmo!, unit = editor.camera.unitsPerPoint(at: gizmo.center, in: Self.size)
        let knob = gizmo.center - SIMD3(46 * unit, 0, 0)
        #expect(gizmo.handle(at: screen(knob), camera: editor.camera, size: Self.size) == .stretch(0))
        drag(knob, knob - SIMD3(1, 0, 0))
        #expect(mesh.bounds!.max.x == 2)
        #expect(abs(mesh.bounds!.min.x + 1) < 1e-4)
    }

    // MARK: Painting, cutting and shading

    @Test func erasingDoesNotDigDeeper() {
        buildBox(2, 2, 2)
        modeling.tool = .erase
        let place = screen(SIMD3(0.5, 2, 0.5))
        drag(place, place)
        #expect(mesh.faces.count == 23)
        modeling.tool = .clear(.area)
        drag(screen(SIMD3(1.5, 2, 1.5)), screen(SIMD3(1.5, 2, 1.4)))
        #expect(mesh.faces.count == 20)
    }

    /// Undo always has something to take back that people can see.
    @Test(arguments: 0..<4) func strokesThatChangeNothingAreNoSteps(index: Int) {
        let tool = [ModelTool.erase, .paint, .shade(.shadow), .tile][index]
        buildBox(1, 1, 1)
        modeling.brush.area = PixelRect(x: 0, y: 0, width: 1, height: 1)
        modeling.tool = tool
        let steps = editor.changeCount, revision = mesh.revision
        // Far beside the box, or onto a tile that already looks like this.
        if tool == .tile || tool == .paint { inOneStep { modeling.tap(touch(screen(SIMD3(0.5, 1, 0.5)))) } }
        if tool != .tile { inOneStep { modeling.tap(touch(CGPoint(x: 40, y: 40))) } }
        #expect(editor.changeCount == steps)
        #expect(mesh.revision == revision)
        #expect(mesh.faces.count == 6)
    }

    // MARK: Locked and hidden

    private var note: String? { editor.notice.map { String(localized: $0.text) } }

    /// Every tool that puts something into the layer in hand says why it cannot.
    @Test(arguments: [ModelTool.tile, .draw(.line), .draw(.rectangle), .block]) func nothingIsDrawnWhereNobodySeesIt(_ tool: ModelTool) {
        buildBox(1, 1, 1)
        let layer = editor.activeLayer!.id, object = editor.project.activeObjectID, count = mesh.faces.count
        func draw() -> String? {
            editor.notice = nil
            modeling.tool = tool
            tap(SIMD3(3.5, 0, 2.5))
            drag(SIMD3(3.5, 0, 2.5), SIMD3(3.5, 0, 0.5))
            return note
        }
        inOneStep { editor.updateLayer(layer) { $0.isVisible = false } }
        #expect(draw() == "This layer is hidden" && mesh.faces.count == count)
        inOneStep { editor.updateLayer(layer) { $0.isVisible = true } }
        inOneStep { editor.updateObject(object) { $0.isVisible = false } }
        #expect(draw() == "This layer is hidden" && mesh.faces.count == count)
        // None of that is a step, and neither is something that cannot be pasted.
        modeling.tool = .select
        inOneStep { editor.updateObject(object) { $0.isVisible = true } }
        modeling.elementKind = .face
        modeling.select(faces: [0])
        modeling.copySelection()
        inOneStep { editor.updateLayer(layer) { $0.isVisible = false } }
        editor.notice = nil
        inOneStep { modeling.paste() }
        #expect(note == "This layer is hidden" && mesh.faces.count == count && editor.document.history.past.count == 6)
        inOneStep { editor.updateLayer(layer) { $0.isVisible = true } }
        UIPasteboard.general.items = []
        #expect(draw() == nil && mesh.faces.count > count)
    }

    // MARK: On top of locked things

    /// Three by three tiles that hover two tiles above the ground and are locked, with an empty layer beside them in hand. Returns the locked one.
    private func lockPlatform() -> UUID {
        inOneStep {
            editor.changeMesh { mesh in
                var builder = MeshBuilder(mesh)
                for place in 0..<9 {
                    let corner = SIMD3<Float>(Float(place % 3), 2, Float(place / 3))
                    builder.add([corner + SIMD3(0, 0, 1), corner + SIMD3(1, 0, 1), corner + SIMD3(1, 0, 0), corner], uv: [SIMD2(0, 16), SIMD2(16, 16), SIMD2(16, 0), .zero], sheet: editor.activeSheet!.id)
                }
                mesh = builder.mesh
            }
        }
        let layer = editor.activeLayer!.id
        inOneStep { editor.updateLayer(layer) { $0.isLocked = true } }
        inOneStep { editor.addLayer() }
        return layer
    }

    private func locked(_ id: UUID) -> ModelLayer { editor.project.allLayers.first { $0.id == id }! }
    /// The corners of all tiles in the layer in hand that are closest to the origin.
    private var corners: Set<SIMD3<Float>> { Set(mesh.faces.indices.map { face in mesh.positions(of: face).reduce(SIMD3(repeating: 99), simd_min) }) }

    /// A drag that begins at the rim of something locked goes on in the same plane, right beside it.
    @Test(arguments: [(DrawStyle.free, 3), (.line, 3), (.rectangle, 9)]) func newTilesGoOnFromLockedOnes(_ style: DrawStyle, _ count: Int) {
        let platform = lockPlatform(), before = locked(platform).mesh.revision, steps = editor.document.history.past.count
        modeling.tool = .draw(style)
        modeling.hover(touch(screen(SIMD3(2.5, 2, 0.5))))
        guard case .tiles(let preview)? = modeling.preview else { Issue.record("Nothing hovers"); return }
        #expect(preview.bounds?.min == SIMD3(2, 2, 0) && preview.bounds?.max == SIMD3(3, 2, 1))
        let end = SIMD3<Float>(5.5, 2, style == .rectangle ? 2.5 : 0.5)
        drag(SIMD3(2.5, 2, 0.5), end, steps: 24)
        let expected = (0..<count).map { SIMD3<Float>(Float(3 + $0 % 3), 2, Float($0 / 3)) }
        #expect(corners == Set(expected) && mesh.faces.count == count)
        #expect(locked(platform).mesh.revision == before && editor.document.history.past.count == steps + 1)
        // The other way, toward the viewer, is the same.
        editor.undo()
        drag(SIMD3(1.5, 2, 2.5), SIMD3(1.5, 2, 4.5), steps: 24)
        #expect(corners == [SIMD3(1, 2, 3), SIMD3(1, 2, 4)])
    }

    /// Whoever stays on what is locked puts something on top of it, such as a carpet. That can also go over the rim in the end.
    @Test func newTilesCanCoverLockedOnes() {
        let platform = lockPlatform(), before = locked(platform).mesh.revision
        modeling.tool = .tile
        tap(SIMD3(2.5, 2, 0.5))
        #expect(corners == [SIMD3(2, 2, 0)])
        editor.undo()
        drag(SIMD3(0.5, 2, 0.5), SIMD3(4.5, 2, 0.5), steps: 24)
        #expect(corners == Set((0..<5).map { SIMD3<Float>(Float($0), 2, 0) }))
        // A drag that begins on one of its own tiles is about those.
        drag(SIMD3(2.5, 2, 0.5), SIMD3(2.5, 2, 1.5), steps: 24)
        #expect(corners.count == 6 && corners.contains(SIMD3(2, 2, 1)))
        editor.undo()
        editor.undo()
        // A finger that comes back to where it began has only been there.
        modeling.tool = .draw(.line)
        inOneStep {
            modeling.beginStroke(touch(screen(SIMD3(2.5, 2, 0.5))))
            modeling.moveStroke(touch(screen(SIMD3(4.5, 2, 0.5))))
            #expect(corners == [SIMD3(3, 2, 0), SIMD3(4, 2, 0)] && modeling.dragLabel == "2")
            modeling.moveStroke(touch(screen(SIMD3(2.5, 2, 0.5))))
            #expect(corners == [SIMD3(2, 2, 0)] && modeling.dragLabel == "1")
            modeling.endStroke()
        }
        #expect(locked(platform).mesh.revision == before)
    }

    /// A brush with several tiles starts with its first one right beside what is locked.
    @Test(arguments: [DrawStyle.free, .line, .rectangle]) func thePatternBeginsBesideLockedTiles(_ style: DrawStyle) {
        _ = lockPlatform()
        modeling.brush.area = PixelRect(x: 2, y: 1, width: 2, height: 1)
        modeling.tool = .draw(style)
        drag(SIMD3(2.5, 2, 0.5), SIMD3(6.5, 2, 0.5), steps: 32)
        let first = mesh.faces.indices.first { face in mesh.positions(of: face).reduce(SIMD3(repeating: 99), simd_min) == SIMD3(3, 2, 0) }
        #expect(first.map { mesh.faces[$0].uvBounds.min } == SIMD2(32, 16) && corners.allSatisfy { $0.x >= 3 })
    }

    /// With the locked layer itself in hand, new tiles get a layer beside it, and that is the same step.
    @Test(arguments: [ModelTool.tile, .draw(.line), .draw(.rectangle), .block]) func aLockedLayerInHandGetsANeighbor(_ tool: ModelTool) {
        let platform = lockPlatform()
        editor.undo()
        #expect(editor.activeLayer?.id == platform)
        let before = locked(platform).mesh.revision, steps = editor.document.history.past.count, layers = editor.project.allLayers.count
        modeling.tool = tool
        modeling.hover(touch(screen(SIMD3(2.5, 2, 0.5))))
        #expect(modeling.preview != nil)
        editor.notice = nil
        drag(SIMD3(2.5, 2, 0.5), SIMD3(4.5, 2, 0.5), steps: 24)
        #expect(!mesh.isEmpty && mesh.bounds?.min.y == 2 && editor.activeLayer?.id != platform && locked(platform).mesh.revision == before)
        #expect(note == editor.activeLayer?.name && editor.project.allLayers.count == layers + 1)
        #expect(editor.document.history.past.count == steps + 1 && editor.lastStepName == tool.stepName)
        editor.undo()
        #expect(editor.activeLayer?.id == platform && editor.project.allLayers.count == layers)
        // Copied tiles do the same.
        inOneStep { editor.updateLayer(platform) { $0.isLocked = false } }
        modeling.select(faces: [0])
        modeling.copySelection()
        inOneStep { editor.updateLayer(platform) { $0.isLocked = true } }
        inOneStep { modeling.paste() }
        #expect(mesh.faces.count == 1 && editor.activeLayer?.id != platform && editor.project.allLayers.count == layers + 1)
        UIPasteboard.general.items = []
    }

    /// Blocks and shapes stand on locked things like on anything else, and every other tool still goes through.
    @Test func lockedThingsAreSomethingToStandOn() {
        let platform = lockPlatform()
        for tool in [ModelTool.block, .solid(.box)] {
            modeling.tool = tool
            tap(SIMD3(1.5, 2, 1.5))
            #expect(mesh.bounds?.min == SIMD3(1, 2, 1) && mesh.bounds?.max == SIMD3(2, 3, 2), "\(tool)")
            editor.undo()
        }
        let titles = { (menu: UIMenu?) in menu?.children.map(\.title) ?? [] }
        #expect(titles(modeling.menu(touch(screen(SIMD3(1.5, 2, 1.5))))) == [String(localized: "Pick Tile"), String(localized: "Draw Here")])
        inOneStep { editor.updateLayer(platform) { $0.isLocked = false } }
        #expect(titles(modeling.menu(touch(screen(SIMD3(1.5, 2, 1.5))))).count == 3)
        inOneStep { editor.updateLayer(platform) { $0.isLocked = true } }
        modeling.tool = .select
        for kind in [ElementKind.object, .face] {
            modeling.elementKind = kind
            tap(SIMD3(1.5, 2, 1.5))
            #expect(modeling.selection.isEmpty, "\(kind)")
        }
        // Another mode has nothing to build.
        modeling.tool = .tile
        editor.mode = .rig
        #expect(editor.otherObject(hitBy: touch(screen(SIMD3(1.5, 2, 1.5))).ray) == nil)
    }

    /// A shape brings a layer of its own, so it does not matter whether the one in hand is locked or hidden.
    @Test(arguments: [ModelTool.solid(.box), .solid(.sprite)]) func shapesNeedNoOtherLayer(_ tool: ModelTool) {
        buildBox(1, 1, 1)
        let layer = editor.activeLayer!.id, object = editor.project.activeObjectID, revision = mesh.revision
        for hide in [{ $0.updateLayer(layer) { $0.isLocked = true } }, { $0.updateLayer(layer) { ($0.isLocked, $0.isVisible) = (false, false) } }, { $0.updateObject(object) { $0.isVisible = false } }] as [(Editor) -> Void] {
            editor.activateLayer(layer)
            inOneStep { hide(editor) }
            editor.notice = nil
            modeling.tool = tool
            tap(SIMD3(3.5, 0, 2.5))
            #expect(note == nil && editor.project.objects.count == 2 && editor.project.activeObject.isShown && !mesh.isEmpty && editor.project.objects[0].layers[0].mesh.revision == revision)
            editor.undoStep()
            editor.undoStep()
        }
    }

    /// Tools for surfaces work on whatever is under the finger, so only that can be locked.
    @Test(arguments: [ModelTool.paint, .fill(.connected), .erase, .cut(.loop), .shade(.shadow), .shade(.glow)]) func lockedTilesSayWhyTheyStay(_ tool: ModelTool) {
        buildBox(2, 2, 2)
        let layer = editor.activeLayer!.id, before = mesh
        modeling.brush.area = PixelRect(x: 3, y: 1, width: 1, height: 1)
        inOneStep { editor.updateLayer(layer) { $0.isLocked = true } }
        modeling.tool = tool
        tap(SIMD3(1.4, 1.3, 2))
        #expect(note == "This layer is locked" && mesh.revision == before.revision)
        editor.notice = nil
        // There is nothing beside it that could be locked.
        tap(SIMD3(4.5, 0, 0.5))
        #expect(note == nil)
        // Something in front of it that can be changed takes the tool.
        var front = ModelLayer(name: "Front")
        front.mesh.addBlocks(at: SIMD3(0, 0, 3), count: SIMD3(2, 2, 1), size: 1, uv: { _, _ in [SIMD2(0, 16), SIMD2(16, 16), SIMD2(16, 0), .zero] }, sheet: editor.activeSheet!.id)
        inOneStep { editor.change { $0.layers.append(front) } }
        tap(SIMD3(1.4, 1.3, 4))
        #expect(note == nil && editor.project.layers[0].mesh.revision == before.revision)
        // The other way around, nobody would see what happens behind it.
        inOneStep { editor.updateLayer(layer) { $0.isLocked = false } }
        inOneStep { editor.updateLayer(front.id) { $0.isLocked = true } }
        let meshes = editor.project.layers.map(\.mesh.revision), steps = editor.document.history.past.count
        modeling.hover(touch(screen(SIMD3(1.4, 1.3, 4))))
        #expect(modeling.preview == nil)
        tap(SIMD3(1.4, 1.3, 4))
        #expect(note == "This layer is locked" && editor.project.layers.map(\.mesh.revision) == meshes && editor.document.history.past.count == steps)
    }

    /// A folder has no place for tiles, and neither has a level. What is added for them goes away together with them.
    @Test(arguments: [ModelTool.tile, .block, .solid(.box)]) func aLayerThatHasToBeAddedIsNoStepOfItsOwn(_ tool: ModelTool) {
        let folder = editor.addLayerFolder()
        editor.endMoment()
        let steps = editor.document.history.past.count, layers = editor.project.layers.count
        modeling.tool = tool
        tap(SIMD3(1.5, 0, 1.5))
        #expect(editor.project.layers.count == layers + 1 && editor.activeLayer?.parent == folder && !mesh.isEmpty)
        #expect(editor.document.history.past.count == steps + 1 && editor.lastStepName == tool.stepName)
        editor.undo()
        #expect(editor.project.layers.count == layers && editor.document.history.position == steps)
        // A touch that puts nothing down leaves nothing behind.
        editor.activateLayer(folder)
        inOneStep { editor.updateObject(editor.project.activeObjectID) { $0.isVisible = false } }
        tap(SIMD3(1.5, 0, 1.5))
        #expect(note == "This layer is hidden" && editor.project.layers.count == layers && editor.document.history.past.count == steps + 1)
    }

    /// An empty folder in hand is where the next tiles go. The layer for them is a part of the same step.
    @Test(arguments: [ModelTool.tile, .block, .solid(.box)]) func whatIsBuiltGoesIntoTheFolderInHand(_ tool: ModelTool) {
        let old = editor.project.activeObjectID, folder = editor.inOneStep { editor.addEmptyFolder() }, steps = editor.document.history.past.count
        modeling.tool = tool
        modeling.hover(touch(screen(SIMD3(1.5, 0, 1.5))))
        #expect(modeling.preview != nil)
        tap(SIMD3(1.5, 0, 1.5))
        #expect(editor.project.contents(ofFolder: folder) == [editor.project.activeObjectID] && !mesh.isEmpty && editor.project.objects.first { $0.id == old }?.isEmpty == true)
        #expect(editor.document.history.past.count == steps + 1 && editor.lastStepName == tool.stepName)
        editor.undo()
        #expect(editor.project.contents(ofFolder: folder).isEmpty && editor.heldFolder == folder && editor.document.history.position == steps)
        // Copied tiles go there as well.
        buildBox(1, 1, 1)
        modeling.select(faces: [0])
        modeling.copySelection()
        editor.inOneStep { editor.takeFolder(folder) }
        editor.inOneStep { modeling.paste() }
        #expect(editor.project.contents(ofFolder: folder) == [editor.project.activeObjectID] && mesh.faces.count == 1)
        UIPasteboard.general.items = []
    }

    /// Parts of a locked layer cannot be taken, so nothing can happen to them. As a whole it can still be chosen in the list.
    @Test func lockedTilesStayOutOfHand() {
        buildBox(1, 1, 1)
        let layer = editor.activeLayer!.id
        modeling.select(faces: [0])
        inOneStep { editor.updateObject(editor.project.activeObjectID, .rename) { $0.name = "Crate" } }
        inOneStep { editor.setLocked(true, ModelSelection(layers: [layer])) }
        #expect(modeling.selection.isEmpty)
        for kind in [ElementKind.face, .edge, .point] {
            modeling.elementKind = kind
            for (name, action) in [
                ("all", { modeling.selectAll() }), ("invert", { modeling.invertSelection() }), ("tap", { tap(SIMD3(0.4, 0.4, 1)) }),
                ("box", { drag(SIMD3(-1, 0, 2), SIMD3(2, 2, 0)) })
            ] as [(String, () -> Void)] {
                editor.notice = nil
                action()
                #expect(note == "This layer is locked" && modeling.selection.isEmpty, "\(kind) \(name)")
            }
        }
        // Neither the list nor undo brings one back.
        editor.selectPart(0, of: layer)
        #expect(modeling.selection.isEmpty)
        inOneStep { editor.updateObject(editor.project.activeObjectID, .rename) { $0.name = "Box" } }
        editor.undo()
        #expect(modeling.selection.isEmpty && editor.activeLayer?.isLocked == true)

        modeling.select(layers: [layer])
        editor.notice = nil
        inOneStep { modeling.deleteSelection() }
        #expect(note == "This layer is locked" && mesh.faces.count == 6 && modeling.selection.objects == [editor.project.activeObjectID])
        inOneStep { editor.setLocked(false, ModelSelection(layers: [layer])) }
        modeling.elementKind = .face
        modeling.select(faces: [0])
        inOneStep { modeling.deleteSelection() }
        #expect(mesh.faces.count == 5)
    }

    /// Nobody can see what would happen to it.
    @Test func hiddenObjectsAreLeftAlone() {
        buildBox(1, 1, 1)
        let object = editor.project.activeObjectID, before = mesh.revision
        modeling.select(faces: [0])
        inOneStep { editor.toggleObjects([object]) }
        #expect(modeling.selection.isEmpty)
        for tool in [ModelTool.select, .paint, .erase, .cut(.loop), .shade(.shadow)] {
            modeling.tool = tool
            tap(SIMD3(0.4, 0.4, 1))
            #expect(modeling.selection.isEmpty && mesh.revision == before, "\(tool)")
        }
        modeling.tool = .select
        editor.notice = nil
        modeling.selectAll()
        #expect(note == "This layer is hidden" && modeling.selection.isEmpty)
        #expect(modeling.shownPoints == 0)
        inOneStep { editor.toggleObjects([object]) }
        tap(SIMD3(0.4, 0.4, 1))
        #expect(modeling.selection.faces.count == 1)
        // The eye of another object leaves the selection alone.
        inOneStep { editor.change { $0.add(SceneObject.empty(named: "Other")) } }
        let other = editor.project.activeObjectID
        editor.activate(object)
        modeling.select(faces: [0])
        inOneStep { editor.toggleObjects([other]) }
        #expect(modeling.selection.faces == [0])
    }

    @Test func paintReachesAsFarAsItShould() {
        buildBox(3, 2, 3)
        modeling.brush.area = PixelRect(x: 3, y: 0, width: 1, height: 1)
        func painted() -> Int { mesh.faces.filter { $0.uvBounds.min.x == 48 }.count }
        modeling.tool = .paint
        tap(SIMD3(0.5, 2, 0.5))
        #expect(painted() == 1)
        modeling.tool = .fill(.area)
        tap(SIMD3(0.5, 2, 0.5))
        #expect(painted() == 9)
        modeling.brush.area = PixelRect(x: 5, y: 0, width: 1, height: 1)
        modeling.tool = .fill(.sameTile)
        tap(SIMD3(0.5, 2, 0.5))
        #expect(painted() == 0)
        #expect(mesh.faces.filter { $0.uvBounds.min.x == 80 }.count == 9)
        modeling.tool = .fill(.connected)
        tap(SIMD3(0.5, 2, 0.5))
        #expect(mesh.faces.allSatisfy { $0.uvBounds.min.x == 80 })
        #expect(modeling.recentTiles.map(\.area.x) == [5, 3])
    }

    @Test func aTapCutsAllAround() {
        buildBox(2, 1, 2)
        modeling.tool = .cut(.loop)
        tap(SIMD3(0.25, 0.05, 2))
        #expect(mesh.faces.count == 16 + 6)
        #expect(mesh.vertices.contains { $0.position == SIMD3(0.25, 0, 2) })
        editor.undo()
        #expect(mesh.faces.count == 16)
    }

    @Test func shadowsStayOnTheirSide() {
        buildBox(2, 2, 2)
        modeling.tool = .shade(.shadow)
        tap(SIMD3(1.9, 2, 1.9))
        let shaded = mesh.faces.indices.filter { mesh.faces[$0].isTinted }
        #expect(!shaded.isEmpty)
        #expect(shaded.allSatisfy { mesh.normal(of: $0).y > 0.9 })
        inOneStep { modeling.bakeShading() }
        #expect(modeling.isShaded)
        inOneStep { modeling.clearShading() }
        #expect(!modeling.isShaded)
    }

    /// The shades of the four corners of a tile.
    private func shades(_ place: SIMD3<Float>) throws -> [RGBA] {
        let tile = try #require(mesh.faces.indices.first { face in
            let corners = (0..<4).map { mesh.position(mesh.faces[face][$0]) }
            return simd_distance(corners.reduce(.zero, +) / 4, place) < 1e-3
        })
        return (0..<4).map { mesh.faces[tile].tint(at: $0) }
    }

    /// Close up, a finger is much smaller than a tile. A touch in the middle still darkens all of it, and one at a corner nothing else.
    @Test func shadowsReachFromTheMiddleOfATile() throws {
        buildBox(3, 1, 3)
        (editor.camera.target, editor.camera.distance) = (SIMD3(1.5, 1, 1.5), 2.5)
        modeling.tool = .shade(.shadow)
        tap(SIMD3(1.5, 1, 1.5))
        let middle = try shades(SIMD3(1.5, 1, 1.5))
        #expect(middle.allSatisfy { $0 == middle[0] && $0 != .white })
        // The tiles around it fade out, and those that are farther away stay as they are.
        #expect(try shades(SIMD3(2.5, 1, 1.5)).count { $0 == .white } == 2)
        #expect(try shades(SIMD3(2.5, 1, 2.5)).count { $0 == .white } == 3)
        inOneStep { modeling.clearShading() }
        tap(SIMD3(1.1, 1, 1.1))
        #expect(try shades(SIMD3(1.5, 1, 1.5)).count { $0 == .white } == 3)
    }

    /// Stretched tiles and models from elsewhere have corners that are much farther apart.
    @Test func shadowsReachTheCornersOfLargeTiles() throws {
        buildBox(3, 1, 3)
        inOneStep { editor.changeMesh { mesh in mesh.updateVertices(mesh.vertices.indices) { _, vertex in vertex.position *= 5 } } }
        (editor.camera.target, editor.camera.distance) = (SIMD3(7.5, 5, 7.5), 14)
        modeling.tool = .shade(.shadow)
        tap(SIMD3(7.5, 5, 7.5))
        let middle = try shades(SIMD3(7.5, 5, 7.5))
        #expect(middle.allSatisfy { $0 == middle[0] && $0 != .white })
        inOneStep { modeling.clearShading() }
        tap(SIMD3(6, 5, 6.5))
        #expect(try shades(SIMD3(7.5, 5, 7.5)).contains { $0 != .white })
    }

    @Test func texturesMoveByWholePixels() {
        buildBox(1, 1, 1)
        modeling.tool = .select
        tap(SIMD3(0.5, 1, 0.5))
        let area = modeling.textureArea!
        #expect(area.size == SIMD2(16, 16))
        inOneStep {
            modeling.beginTextureDrag()
            modeling.dragTexture(from: area, to: TextureArea(min: area.min + 3, max: area.max + 3))
            modeling.dragTexture(from: area, to: TextureArea(min: area.min + 5, max: area.max + 5))
            modeling.endTextureDrag()
        }
        #expect(modeling.textureArea?.min == area.min + 5)
        inOneStep { modeling.fitTexture() }
        #expect(modeling.textureArea?.min == area.min)
        editor.undo()
        editor.undo()
        #expect(modeling.textureArea == area)
        #expect(modeling.selection.faces.count == 1)
    }

    @Test func cornersMoveOnTheSheet() {
        buildBox(1, 1, 1)
        modeling.tool = .select
        tap(SIMD3(0.5, 1, 0.5))
        let area = modeling.textureArea!, corner = area.max
        func corners() -> Set<SIMD2<Float>> { Set(modeling.selection.faces.flatMap { face in (0..<4).map { mesh.faces[face].uv(at: $0) } }) }
        func drag(_ old: SIMD2<Float>, _ new: SIMD2<Float>) {
            inOneStep {
                modeling.beginTextureDrag()
                modeling.dragTextureCorner(from: old, to: (old + new) / 2)
                modeling.dragTextureCorner(from: old, to: new)
                modeling.endTextureDrag()
            }
        }
        drag(corner, corner - SIMD2(5, 2))
        #expect(corners() == [area.min, SIMD2(area.max.x, area.min.y), SIMD2(area.min.x, area.max.y), corner - SIMD2(5, 2)])
        // Two that were put on top of each other can be pulled apart again.
        drag(corner - SIMD2(5, 2), area.min)
        #expect(corners().count == 3)
        drag(area.min, corner)
        #expect(corners() == [area.min, SIMD2(area.max.x, area.min.y), SIMD2(area.min.x, area.max.y), corner] || corners().count == 4)
        for _ in 0..<3 { editor.undo() }
        #expect(modeling.textureArea == area && corners().count == 4)
    }

    /// Only the sides of a box around its front stay where they are, and there is a word for it when that is not possible.
    @Test func selectedTilesUnfold() {
        buildBox(1, 1, 1)
        modeling.tool = .select
        modeling.elementKind = .face
        modeling.selection.faces = Set(mesh.faces.indices)
        inOneStep { modeling.unfoldTexture() }
        #expect(modeling.textureArea?.size == SIMD2(64, 48) && modeling.textureOutlines.count == 6 && editor.notice?.text != Editor.Notice.sheetIsTooSmall.text)
        let before = mesh
        editor.change { project in
            var small = Sheet(name: "Small", image: PixelImage(width: 32, height: 32), tileSize: 16)
            small.id = project.sheets[0].id
            project.sheets[0] = small
        }
        editor.endMoment()
        // Without room for the net, the sheet grows. One step takes both back.
        inOneStep { modeling.unfoldTexture() }
        let sheet = editor.project.sheets[0]
        #expect(sheet.width == 64 && sheet.height == 32 + 48 && modeling.textureArea == TextureArea(min: SIMD2(0, 32), max: SIMD2(64, 80)))
        #expect(editor.notice.map { String(localized: $0.text) } == "Made the sheet bigger to fit")
        editor.undo()
        #expect(mesh.faces == before.faces && editor.project.sheets[0].height == 32)
        editor.change { project in
            var full = Sheet(name: "Full", image: PixelImage(width: 32, height: Project.largestSheet, fill: .black), tileSize: 16)
            full.id = project.sheets[0].id
            project.sheets[0] = full
        }
        editor.endMoment()
        let steps = editor.document.history.stateCount
        inOneStep { modeling.unfoldTexture() }
        #expect(mesh.faces == before.faces && editor.document.history.stateCount == steps && editor.notice.map { String(localized: $0.text) } == "Not enough room on the sheet")
    }

    @Test func aMovedCornerIsExportedTheWayItLooks() {
        buildBox(1, 1, 1)
        modeling.tool = .select
        modeling.elementKind = .point
        tap(SIMD3(1, 1, 1))
        #expect(modeling.selection.points.count == 1)
        let gizmo = modeling.gizmo!, unit = editor.camera.unitsPerPoint(at: gizmo.center, in: Self.size)
        let handle = gizmo.center + SIMD3(0, 80 * unit, 0)
        drag(handle, handle + SIMD3(0, 0.75, 0))
        let corner = mesh.vertex(at: SIMD3(1, 1.75, 1))!
        // On the walls, the cut lies beside the corner, so that half of each tile keeps its shape.
        let walls = mesh.faces(using: [corner]).filter { abs(mesh.normal(of: $0).y) < 0.1 }
        #expect(walls.count == 2)
        #expect(walls.allSatisfy { mesh.faces[$0][0] != corner && mesh.faces[$0][2] != corner })
    }
}

private extension ModelingController {
    /// How many points of the layer in hand the canvas shows.
    var shownPoints: Int {
        let old = elementKind
        defer { elementKind = old }
        elementKind = .point
        return editor.sceneFrame(camera: editor.camera, colors: CanvasColors(.current), size: CGSize(width: 800, height: 600), isPreview: false).overlay.points.count
    }
}
