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
        editor.undoManager = UndoManager()
        editor.undoManager?.groupsByEvent = false
        editor.camera = OrbitCamera(target: SIMD3(1.5, 0.5, 1.5), yaw: 0.6, pitch: 0.6, distance: 12)
        CanvasSettings.shared.placesOnCells = true
        CanvasSettings.shared.snapPixels = 1
    }

    private func screen(_ place: SIMD3<Float>) -> CGPoint { editor.camera.project(place, in: Self.size)! }
    private func touch(_ point: CGPoint) -> CanvasTouch { CanvasTouch(location: point, size: Self.size, camera: editor.camera) }

    private func inOneStep(_ body: () -> Void) {
        editor.undoManager?.beginUndoGrouping()
        body()
        editor.undoManager?.endUndoGrouping()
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
        modeling.tool = .tile(.rectangle)
        drag(SIMD3(0.5, 0, 2.5), SIMD3(3.5, 0, 0.5))
        #expect(mesh.faces.count == 12)
        #expect(mesh.bounds!.max == SIMD3(4, 0, 3))
        editor.undo()
        #expect(mesh.isEmpty)
    }

    @Test func aLineFollowsTheLongerDirection() {
        modeling.tool = .tile(.line)
        drag(SIMD3(0.5, 0, 0.5), SIMD3(3.4, 0, 1.2))
        #expect(mesh.faces.count == 4)
        #expect(mesh.bounds!.max == SIMD3(4, 0, 1))
    }

    @Test func quickStrokesHaveNoGaps() {
        modeling.tool = .tile(.free)
        drag(SIMD3(0.5, 0, 0.5), SIMD3(5.5, 0, 0.5), steps: 1)
        #expect(mesh.faces.count == 6)
    }

    @Test func drawingContinuesTheSurfaceThatWasTouched() {
        buildBox(2, 2, 2)
        modeling.tool = .tile(.free)
        // From the front of the box out to the side. The camera would pick the floor on its own.
        drag(SIMD3(1.5, 1.5, 2), SIMD3(3.5, 1.5, 2))
        let new = mesh.faces { center, normal in center.x > 2 && abs(center.z - 2) < 1e-3 && abs(normal.z) > 0.9 }
        #expect(new.count == 2)
        #expect(mesh.faces.count == 26)
        // The next tap next to it stays in the same plane.
        tap(SIMD3(2.5, 0.5, 2))
        #expect(mesh.faces { center, _ in simd_distance(center, SIMD3(2.5, 0.5, 2)) < 1e-3 }.count == 1)
    }

    @Test func aWallStandsWhereTheFloorIsTouched() {
        modeling.tool = .tile(.rectangle)
        drag(SIMD3(0.5, 0, 2.5), SIMD3(3.5, 0, 0.5))
        modeling.setPlane(.front)
        tap(SIMD3(1.5, 0, 1.9))
        #expect(mesh.faces { center, normal in simd_distance(center, SIMD3(1.5, 0.5, 2)) < 1e-3 && abs(normal.z) > 0.9 }.count == 1)
    }

    @Test func aPlaneInFrontOfTheModelIsUsed() {
        buildBox(2, 2, 2)
        modeling.tool = .tile(.free)
        modeling.setPlane(.floor)
        modeling.plane.origin.y = 3
        tap(SIMD3(1.5, 3, 1.5))
        #expect(mesh.faces { center, _ in center == SIMD3(1.5, 3, 1.5) }.count == 1)
    }

    // MARK: Shapes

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

    @Test func stairsGoUpTheWayTheyAreDrawn() {
        modeling.tool = .solid(.stairs)
        drag(SIMD3(0.5, 0, 0.5), SIMD3(3.5, 0, 0.5))
        #expect(modeling.draft?.solid.turns == 3)
        let top = mesh.bounds!.max.y
        #expect(mesh.faces { center, normal in normal.y > 0.9 && center.y > top - 0.01 }.allSatisfy { mesh.center(of: $0).x > 2 })
    }

    @Test func everythingCanBeMirrored() {
        modeling.isMirrored = true
        modeling.tool = .solid(.ramp)
        tap(SIMD3(2.5, 0, 0.5))
        #expect(mesh.bounds!.min.x == -mesh.bounds!.max.x)
        #expect(mesh.isClosed)
        #expect(mesh.volume > 0.99)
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

    @Test func copiesCanBeRepeated() {
        buildBox(1, 1, 1)
        modeling.tool = .select
        modeling.selectAll()
        inOneStep { modeling.duplicateSelection() }
        #expect(!modeling.canRepeat)
        let gizmo = modeling.gizmo!, unit = editor.camera.unitsPerPoint(at: gizmo.center, in: Self.size)
        let handle = gizmo.center + SIMD3(80 * unit, 0, 0)
        drag(handle, handle + SIMD3(2, 0, 0))
        #expect(modeling.canRepeat)
        inOneStep { modeling.repeatCopy() }
        inOneStep { modeling.repeatCopy() }
        #expect(mesh.faces.count == 24)
        #expect(mesh.bounds!.max.x == 7)
        editor.undo()
        #expect(mesh.faces.count == 18)
        #expect(modeling.canRepeat)
    }

    @Test func mirroringIsOneStep() {
        buildBox(2, 1, 1)
        modeling.tool = .select
        modeling.selectAll()
        let before = mesh.faces
        inOneStep { modeling.mirrorSelection(axis: 0) }
        #expect(mesh.volume > 1.9)
        editor.undo()
        #expect(mesh.faces == before)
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
        modeling.tool = .erase(.tile)
        let place = screen(SIMD3(0.5, 2, 0.5))
        drag(place, place)
        #expect(mesh.faces.count == 23)
        modeling.tool = .erase(.area)
        drag(screen(SIMD3(1.5, 2, 1.5)), screen(SIMD3(1.5, 2, 1.4)))
        #expect(mesh.faces.count == 20)
    }

    @Test func paintReachesAsFarAsItShould() {
        buildBox(3, 2, 3)
        modeling.brush.area = PixelRect(x: 3, y: 0, width: 1, height: 1)
        func painted() -> Int { mesh.faces.filter { $0.uvBounds.min.x == 48 }.count }
        modeling.tool = .paint(.tile)
        tap(SIMD3(0.5, 2, 0.5))
        #expect(painted() == 1)
        modeling.tool = .paint(.area)
        tap(SIMD3(0.5, 2, 0.5))
        #expect(painted() == 9)
        modeling.brush.area = PixelRect(x: 5, y: 0, width: 1, height: 1)
        modeling.tool = .paint(.sameTile)
        tap(SIMD3(0.5, 2, 0.5))
        #expect(painted() == 0)
        #expect(mesh.faces.filter { $0.uvBounds.min.x == 80 }.count == 9)
        modeling.tool = .paint(.connected)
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
