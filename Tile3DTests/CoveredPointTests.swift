import CoreGraphics
import Foundation
import simd
import Testing
import UIKit
@testable import Tile3D

/// Points and edges behind the model shine through, and a finger reaches them.
@MainActor struct CoveredPointTests {
    private static let size = CGSize(width: 1194, height: 834)
    private let editor: Editor
    private var modeling: ModelingController { editor.modeling }
    private var mesh: Mesh { editor.activeLayer!.mesh }

    /// A box of two tiles in every direction, seen from the front, the right and above. Its corner at zero is covered.
    init() {
        editor = Editor(document: ProjectDocument(project: .starter()))
        editor.camera = OrbitCamera(target: SIMD3(1, 1, 1), yaw: 0.5, pitch: 0.45, distance: 9)
        let sheet = editor.activeSheet!.id
        editor.changeMesh { mesh in
            mesh = Mesh()
            mesh.addBlocks(at: .zero, count: SIMD3(repeating: 2), size: 1, uv: { _, _ in [SIMD2(0, 16), SIMD2(16, 16), SIMD2(16, 0), .zero] }, sheet: sheet)
        }
        modeling.tool = .select
        modeling.elementKind = .point
        modeling.clearSelection()
    }

    private func touch(_ place: SIMD3<Float>) -> CanvasTouch { touch(editor.camera.project(place, in: Self.size)!) }
    private func touch(_ point: CGPoint) -> CanvasTouch { CanvasTouch(location: point, size: Self.size, camera: editor.camera) }
    private func point(_ place: SIMD3<Float>) throws -> Int { try #require(mesh.vertex(at: place)) }

    @Test func aFingerReachesWhatIsCovered() throws {
        for place in [SIMD3<Float>.zero, SIMD3(0, 1, 0), SIMD3(1, 0, 1)] {
            modeling.clearSelection()
            modeling.tap(touch(place))
            #expect(modeling.selection.points == [try point(place)])
        }
        // Up close, no other edge is near the middle of these.
        editor.camera.distance = 5
        modeling.elementKind = .edge
        for (a, b) in [(SIMD3<Float>.zero, SIMD3<Float>(0, 0, 1)), (SIMD3(0, 1, 0), SIMD3(0, 1, 1))] {
            modeling.clearSelection()
            modeling.tap(touch((a + b) / 2))
            #expect(modeling.selection.edges == [Edge(try point(a), try point(b))])
        }
    }

    /// Seen exactly from the front, every point covers another one.
    @Test func whatIsInFrontComesFirst() throws {
        editor.camera = OrbitCamera(target: SIMD3(1, 1, 1), yaw: 0, pitch: 0, distance: 9, isOrthographic: true)
        for (x, y) in [(Float(0), Float(0)), (1, 1), (2, 1)] {
            modeling.clearSelection()
            modeling.tap(touch(SIMD3(x, y, 2)))
            #expect(modeling.selection.points == [try point(SIMD3(x, y, 2))])
        }
        // A little to the side, the one behind is closer to the finger, but the one in front is still close enough.
        editor.camera.yaw = 0.06
        modeling.clearSelection()
        let front = editor.camera.project(SIMD3(1, 1, 2), in: Self.size)!, back = editor.camera.project(SIMD3(1, 1, 0), in: Self.size)!
        #expect(hypot(front.x - back.x, front.y - back.y) > 12)
        modeling.tap(touch(CGPoint(x: front.x * 0.4 + back.x * 0.6, y: front.y * 0.4 + back.y * 0.6)))
        #expect(modeling.selection.points == [try point(SIMD3(1, 1, 2))])
    }

    /// People see the floor of an open box. Where one of its edges comes close to the rim on the screen, nobody taps so precisely that it could be meant.
    @Test func theRimComesBeforeTheFloor() throws {
        editor.changeMesh { mesh in mesh.removeFaces(Set(mesh.faces.indices.filter { mesh.normal(of: $0).y > 0.9 })) }
        modeling.elementKind = .edge
        let rim = Edge(try point(SIMD3(0, 2, 2)), try point(SIMD3(1, 2, 2))), floor = Edge(try point(.zero), try point(SIMD3(1, 0, 0)))
        /// Taps some points above the rim, while the edge of the floor is somewhere above it as well.
        func tap(_ distance: CGFloat, floorAt gap: CGFloat) -> Set<Edge> {
            modeling.clearSelection()
            // At half of a right angle, both are in the same place.
            var camera = OrbitCamera(target: SIMD3(1, 1, 1), yaw: 0, pitch: .pi / 4, distance: 9, isOrthographic: true)
            let unit = camera.project(SIMD3(1, 1, 1), in: Self.size)!.x - camera.project(SIMD3(0, 1, 1), in: Self.size)!.x
            camera.pitch += Float(asin(gap / (unit * 8.0.squareRoot())))
            editor.camera = camera
            let place = camera.project(SIMD3(0.5, 2, 2), in: Self.size)!
            modeling.tap(touch(CGPoint(x: place.x, y: place.y - distance)))
            return modeling.selection.edges
        }
        // Never the same one twice in a row, because that would take the whole line.
        #expect(tap(2.5, floorAt: 4) == [rim])
        #expect(tap(14, floorAt: 14) == [floor])
        #expect(tap(4, floorAt: 4) == [rim])
        #expect(tap(12, floorAt: 14) == [floor])
        #expect(tap(2, floorAt: 14) == [rim])
    }

    @Test func somebodyCanSwitchItOff() throws {
        #expect(modeling.selectsThrough)
        modeling.selectsThrough = false
        modeling.tap(touch(.zero))
        #expect(modeling.selection.isEmpty)
        // Tiles have a switch of their own, because a box around a face would take the back of the model along.
        modeling.elementKind = .face
        #expect(!modeling.selectsThrough)
        modeling.selectsThrough = true
        modeling.elementKind = .edge
        #expect(!modeling.selectsThrough)
        // The project remembers it.
        let memory = editor.toolMemory
        modeling.selectsThrough = true
        editor.toolMemory = memory
        modeling.elementKind = .point
        #expect(!modeling.selectsThrough)
    }

    /// The canvas shows points or edges as soon as somebody chooses them, also when nothing is selected.
    @Test func theCanvasFollowsTheKind() {
        func shown() -> (points: Int, lines: Int) {
            var frame = SceneFrame(project: editor.project, camera: editor.camera, plane: WorkPlane(), colors: CanvasColors(UITraitCollection()))
            modeling.decorate(&frame, size: Self.size)
            return (frame.overlay.points.count + frame.overlay.topPoints.count, frame.overlay.topLines.count)
        }
        modeling.elementKind = .point
        #expect(shown().points == 52)
        modeling.elementKind = .edge
        #expect(shown().points == 0 && shown().lines == 48)
        modeling.elementKind = .face
        #expect(shown().points == 0 && shown().lines == 0)
        modeling.elementKind = .point
        modeling.selectsThrough = false
        #expect(shown().points == 26)
        modeling.selectsThrough = true
        modeling.tool = .cut(.point)
        #expect(shown().points == 26)
    }

    @Test func aBoxTakesThemAlong() {
        func box() -> Int {
            modeling.clearSelection()
            modeling.beginStroke(touch(CGPoint(x: 150, y: 90)))
            modeling.moveStroke(touch(CGPoint(x: 1040, y: 760)))
            modeling.endStroke()
            return modeling.selection.points.count
        }
        #expect(box() == 26)
        modeling.selectsThrough = false
        // Three sides can be seen, with seven points that nobody sees.
        #expect(box() == 19)
    }
}

/// Points, edges and tiles of a single part of a layer.
@MainActor struct PartInHandTests {
    private static let size = CGSize(width: 1194, height: 834)
    private let editor: Editor
    private var modeling: ModelingController { editor.modeling }
    private var layer: ModelLayer { editor.activeLayer! }

    /// Two boxes in one layer.
    init() {
        editor = Editor(document: ProjectDocument(project: .starter()))
        editor.camera = OrbitCamera(target: SIMD3(2, 0.5, 0.5), yaw: 0.5, pitch: 0.45, distance: 9)
        let sheet = editor.activeSheet!.id
        editor.inOneStep {
            editor.changeMesh { mesh in
                mesh = Mesh()
                for x in [Float(0), 3] { mesh.addBlocks(at: SIMD3(x, 0, 0), count: .one, size: 1, uv: { _, _ in [SIMD2(0, 16), SIMD2(16, 16), SIMD2(16, 0), .zero] }, sheet: sheet) }
            }
        }
        modeling.tool = .select
        modeling.elementKind = .point
    }

    private func touch(_ place: SIMD3<Float>) -> CanvasTouch { CanvasTouch(location: editor.camera.project(place, in: Self.size)!, size: Self.size, camera: editor.camera) }
    /// The number of the part that begins here.
    private func part(at x: Float) -> Int { editor.parts(of: layer).firstIndex { $0.contains { layer.mesh.positions(of: $0).contains { $0.x == x } } }! }
    private func places() -> Set<Float> { Set(modeling.selection.points.map { layer.mesh.position($0).x }) }

    @Test func theListTakesOnePartInHand() {
        modeling.selectAll()
        #expect(modeling.selection.points.count == 16)
        for (x, kind) in [(Float(3), ElementKind.point), (0, .edge), (3, .face)] {
            modeling.elementKind = kind
            editor.selectPart(part(at: x), of: layer.id)
            #expect(modeling.selection.isEmpty && modeling.scope.heldLayer == layer.id && editor.hasMarkedPart(layer))
            #expect(editor.isPartMarked(part(at: x), of: layer) && !editor.isPartMarked(part(at: 3 - x), of: layer) && editor.markedRow == .part(layer.id, part(at: x)))
            modeling.selectAll()
            #expect(modeling.selection.points.count + modeling.selection.edges.count + modeling.selection.faces.count == [.point: 8, .edge: 12, .face: 6][kind])
            #expect(modeling.selectionBounds?.min.x == x && modeling.selectionBounds?.max.x == x + 1)
            modeling.clearSelection()
        }
    }

    @Test func aFingerChangesToAnotherPart() {
        editor.selectPart(part(at: 0), of: layer.id)
        // The middle of a tile of the other box, far from its points.
        modeling.tap(touch(SIMD3(3.5, 0.5, 1)))
        #expect(modeling.selection.isEmpty && editor.isPartMarked(part(at: 3), of: layer))
        modeling.tap(touch(SIMD3(3, 1, 1)))
        #expect(places() == [3] && modeling.selection.points.count == 1)
        // Beside everything, the first tap lets go of the points and the next one of the part.
        let nowhere = CanvasTouch(location: CGPoint(x: 20, y: 20), size: Self.size, camera: editor.camera)
        modeling.tap(nowhere)
        #expect(modeling.selection.isEmpty && modeling.scope.isActive)
        modeling.tap(nowhere)
        #expect(!modeling.scope.isActive && !editor.hasMarkedPart(layer))
        modeling.selectAll()
        #expect(modeling.selection.points.count == 16)
    }

    /// Somebody who has a part in hand and goes on to its points means those of this part, for as long as they work on it.
    @Test func aSelectedPartStaysInHand() throws {
        modeling.elementKind = .object
        editor.selectPart(part(at: 3), of: layer.id)
        #expect(modeling.takesParts && editor.hasMarkedPart(layer))
        modeling.elementKind = .point
        modeling.selectAll()
        #expect(places() == [3, 4])
        // It is still the same part after a change, and after going back.
        editor.inOneStep { modeling.setNumber(80, SelectionNumbers.Field(row: .location, axis: 0)) }
        #expect(modeling.selectionBounds?.min.x == 4.5)
        modeling.clearSelection()
        modeling.selectAll()
        #expect(places() == [4.5, 5.5] && editor.isPartMarked(part(at: 4.5), of: layer))
        editor.undo()
        modeling.clearSelection()
        modeling.selectAll()
        #expect(places() == [3, 4])
        // Other tools and whole objects have nothing to do with it.
        modeling.tool = .paint
        #expect(!modeling.scope.isActive)
    }

    @Test func partsCanBeHidden() throws {
        let steps = editor.changeCount, one = part(at: 0), other = part(at: 3), revision = layer.mesh.revision
        editor.selectPart(other, of: layer.id)
        editor.togglePart(one, of: layer)
        #expect(editor.isolation.hides(part: one, of: layer) && !editor.isolation.hides(part: other, of: layer))
        // Whoever works on one part can hide the others.
        #expect(editor.isPartMarked(other, of: layer))
        modeling.scope.end()
        modeling.selectAll()
        #expect(places() == [3, 4])
        // Then nothing is left, and nothing is in hand.
        editor.togglePart(other, of: layer)
        #expect(modeling.selection.isEmpty && editor.isolation.hides(part: other, of: layer))
        editor.togglePart(other, of: layer)
        editor.togglePart(one, of: layer)
        #expect(!editor.isolation.isActive)
        // This is only a way of looking at it. The model has not changed, and there is nothing to undo.
        #expect(editor.changeCount == steps && layer.mesh.revision == revision && layer.isVisible)
        // The eye of a part in a hidden layer shows the layer.
        editor.inOneStep { editor.toggleLayer(layer.id) }
        editor.togglePart(one, of: layer)
        #expect(layer.isVisible)
    }

    @Test func hidingThePartInHandLetsGoOfIt() {
        editor.selectPart(part(at: 0), of: layer.id)
        editor.togglePart(part(at: 0), of: layer)
        #expect(!modeling.scope.isActive && !editor.hasMarkedPart(layer))
        editor.isolation.end()
        modeling.elementKind = .object
        modeling.select(objects: [editor.project.activeObjectID])
        editor.togglePart(part(at: 0), of: layer)
        #expect(modeling.selection.isEmpty)
    }

    /// Copies of objects are linked, unless somebody wants them to go their own way.
    @Test func copiesOfObjectsAreLinked() throws {
        let first = editor.project.activeObjectID
        modeling.elementKind = .object
        modeling.select(objects: [first])
        editor.inOneStep { modeling.duplicateSelection() }
        let copy = try #require(modeling.selection.objects.first)
        #expect(Set(editor.project.linkedCopies(of: first)) == [first, copy])
        editor.inOneStep { modeling.duplicateWhole() }
        let alone = try #require(modeling.selection.objects.first)
        #expect(editor.project.objects.count == 3 && editor.project.linkedCopies(of: alone) == [alone] && editor.project.linkedCopies(of: first).count == 2)
        // The numbers panel closes together with the selection, and does not come back by itself.
        modeling.showsNumbers = true
        modeling.clearSelection()
        modeling.select(objects: [first])
        #expect(!modeling.showsNumbers)
    }
}
