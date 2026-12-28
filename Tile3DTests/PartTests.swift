import Foundation
import simd
import Testing
@testable import Tile3D

/// Parts of a layer that share no point with each other can be taken like objects.
@MainActor struct PartTests {
    private static let size = CGSize(width: 1200, height: 800)
    private static let uv: [SIMD2<Float>] = [SIMD2(0, 16), SIMD2(16, 16), SIMD2(16, 0), .zero]

    /// Three crates in one layer, and a post in another one.
    private func editor(hasPost: Bool = true) -> Editor {
        var project = Project.starter()
        let sheet = project.sheets[0].id
        project.layers[0].name = "Crates"
        for x in [Float(0), 3, 6] { project.layers[0].mesh.addBlocks(at: SIMD3(x, 0, 0), count: SIMD3(1, 1, 2), size: 1, uv: { _, _ in Self.uv }, sheet: sheet) }
        if hasPost {
            var post = ModelLayer(name: "Post")
            post.mesh.addBlocks(at: SIMD3(0, 0, -4), count: SIMD3(1, 3, 1), size: 1, uv: { _, _ in Self.uv }, sheet: sheet)
            project.layers.append(post)
        }
        var other = SceneObject.empty(named: "Other")
        other.layers[0].mesh.addBlock(at: SIMD3(-5, 0, 0), size: 1, uv: { _ in Self.uv }, sheet: sheet)
        project.objects.append(other)
        let editor = Editor(document: ProjectDocument(project: project))
        editor.camera = OrbitCamera(target: SIMD3(3, 0, 0), yaw: 0.5, pitch: 0.8, distance: 22)
        editor.modeling.tool = .select
        editor.modeling.elementKind = .object
        editor.modeling.clearSelection()
        CanvasSettings.shared.snapsToTile = true
        CanvasSettings.shared.repeatsMovement = false
        return editor
    }

    private func touch(_ place: SIMD3<Float>, _ editor: Editor) -> CanvasTouch {
        CanvasTouch(location: editor.camera.project(place, in: Self.size)!, size: Self.size, camera: editor.camera)
    }

    private func tap(_ place: SIMD3<Float>, _ editor: Editor) { editor.inOneStep { editor.modeling.tap(touch(place, editor)) } }

    private var crates: [SIMD3<Float>] { [SIMD3(0.5, 1, 1), SIMD3(3.5, 1, 1), SIMD3(6.5, 1, 1)] }

    /// Every tap on the same thing goes one level deeper, and another object starts over.
    @Test func tapsGoFromTheObjectToThePart() {
        let editor = editor(), modeling = editor.modeling!, object = editor.project.activeObjectID, layer = editor.project.layers[0].id
        // The handles are drawn over the middle, so the crate at the end is the one to tap.
        tap(crates[2], editor)
        #expect(modeling.selection == ModelSelection(objects: [object]))
        tap(crates[2], editor)
        #expect(modeling.selection == ModelSelection(layers: [layer]))
        tap(crates[2], editor)
        #expect(modeling.takesParts && modeling.selectionBounds?.min == SIMD3(6, 0, 0) && modeling.selectionBounds?.max == SIMD3(7, 1, 2))
        #expect(editor.markedRow == .part(layer, 2) && editor.isPartMarked(2, of: editor.activeLayer!) && !editor.isPartMarked(0, of: editor.activeLayer!))
        tap(crates[0], editor)
        #expect(modeling.takesParts && modeling.selectionBounds?.min.x == 0)
        // The post is a layer with only one part.
        tap(SIMD3(0.5, 3, -3.5), editor)
        #expect(modeling.selection == ModelSelection(layers: [editor.project.layers[1].id]))
        tap(SIMD3(-4.5, 1, 0.5), editor)
        #expect(modeling.selection.objects.count == 1 && editor.project.activeObject.name == "Other")
        // Nothing is inside of it, so it stays what it is.
        tap(SIMD3(-4.5, 1, 0.5), editor)
        #expect(modeling.selection.objects == [editor.project.activeObjectID])
    }

    @Test func objectsWithOneLayerGoRightToTheirParts() {
        let editor = editor(hasPost: false), modeling = editor.modeling!
        tap(crates[2], editor)
        tap(crates[2], editor)
        #expect(modeling.takesParts && modeling.selectionBounds?.max == SIMD3(7, 1, 2))
    }

    private func move(_ editor: Editor, _ way: SIMD3<Float>) {
        let gizmo = editor.modeling.gizmo!, unit = editor.camera.unitsPerPoint(at: gizmo.center, in: Self.size), axis = simd_normalize(way), start = gizmo.center + axis * 70 * unit
        editor.inOneStep {
            editor.modeling.beginStroke(touch(start, editor))
            for step in 1...8 { editor.modeling.moveStroke(touch(start + way * Float(step) / 8, editor)) }
            editor.modeling.endStroke()
        }
    }

    /// Two crates that were moved together are still two crates, whatever happens to the third one.
    @Test func partsThatMeetStayApart() {
        let editor = editor(hasPost: false), modeling = editor.modeling!
        tap(crates[1], editor)
        tap(crates[1], editor)
        move(editor, SIMD3(-2, 0, 0))
        #expect(editor.project.layers[0].mesh.bounds?.min.x == 0 && editor.parts(of: editor.activeLayer!).count == 3)
        #expect(modeling.takesParts && modeling.selectionBounds?.min.x == 1)
        // Changing a point somewhere else joins nothing that was not touched.
        modeling.elementKind = .point
        modeling.clearSelection()
        tap(SIMD3(7, 1, 2), editor)
        #expect(modeling.selection.points.count == 1)
        move(editor, SIMD3(0, 1, 0))
        #expect(editor.parts(of: editor.activeLayer!).count == 3 && editor.activeLayer?.mesh.bounds?.max.y == 2)
    }

    @Test func partsAreCopiedFlippedAndDeleted() {
        let editor = editor(hasPost: false), modeling = editor.modeling!
        tap(crates[1], editor)
        tap(crates[1], editor)
        editor.inOneStep { modeling.duplicateSelection() }
        #expect(modeling.takesParts && editor.parts(of: editor.activeLayer!).count == 4)
        editor.inOneStep { modeling.flipSelection(axis: 0) }
        #expect(modeling.takesParts && editor.parts(of: editor.activeLayer!).count == 4)
        editor.inOneStep { modeling.deleteSelection() }
        #expect(editor.parts(of: editor.activeLayer!).count == 3 && modeling.selection.isEmpty)
        // A box takes several parts at once.
        tap(crates[1], editor)
        tap(crates[1], editor)
        let touches = [CGPoint(x: 4, y: 4), CGPoint(x: 8, y: 8), CGPoint(x: 1195, y: 795)].map { CanvasTouch(location: $0, size: Self.size, camera: editor.camera) }
        editor.inOneStep {
            modeling.beginStroke(touches[0])
            for touch in touches[1...] { modeling.moveStroke(touch) }
            modeling.endStroke()
        }
        #expect(modeling.takesParts && modeling.selection.faces.count == editor.activeLayer?.mesh.faces.count)
        // Seen as points and back, everything together is the object again.
        modeling.elementKind = .point
        modeling.elementKind = .object
        #expect(modeling.selection.objects == [editor.project.activeObjectID])
    }

    // MARK: The list

    @Test func theListShowsPartsWhenSomebodyOpensALayer() throws {
        let editor = editor(), layer = editor.project.layers[0].id, post = editor.project.layers[1].id
        let closed = editor.project.outline(folded: [])
        #expect(closed.first { $0.item == .layer(layer) }?.parts == 3 && closed.first { $0.item == .layer(post) }?.parts == 1)
        let open = editor.project.outline(folded: [], openParts: [layer, post])
        #expect(open.filter { if case .part = $0.item { true } else { false } }.map(\.item) == (0..<3).map { .part(layer, $0) })
        #expect(open.first { $0.item == .part(layer, 0) }?.depth == 2)
        editor.selectPart(2, of: layer)
        #expect(editor.modeling.takesParts && editor.modeling.selectionBounds?.min.x == 6)
        // The camera circles what was asked for.
        #expect(editor.project.part(.part(layer, 2))?.bounds?.min.x == 6)
        editor.focus(on: .part(layer, 1))
        #expect(simd_distance(editor.settledCamera.target, SIMD3(3.5, 0.5, 1)) < 0.2)
    }

    @Test func partsMoveIntoOtherLayers() {
        let editor = editor(), crates = editor.project.layers[0].id, post = editor.project.layers[1].id, first = editor.project.activeObjectID
        editor.inOneStep { editor.moveParts([1], of: crates, to: .layer(post)) }
        #expect(editor.parts(of: editor.project.layers[0]).count == 2 && editor.parts(of: editor.project.layers[1]).count == 2)
        #expect(editor.activeLayer?.id == post && editor.modeling.takesParts && editor.modeling.selectionBounds?.min.x == 3)
        editor.undo()
        #expect(editor.parts(of: editor.project.layers[0]).count == 3)
        let other = editor.project.objects[1].id
        editor.inOneStep { editor.moveParts([0], of: crates, to: .object(other)) }
        #expect(editor.project.activeObjectID == other && editor.project.layers.count == 2 && editor.activeLayer?.mesh.bounds?.min == .zero)
        #expect(editor.project.objects.first { $0.id == first }!.layers[0].mesh.pieces.count == 2)
    }

    /// A layer can consist of thousands of loose tiles, and the list still has to follow every change.
    @Test func thousandsOfPartsAreCountedQuickly() {
        var mesh = Mesh()
        let sheet = UUID()
        mesh.edit { vertices, faces in
            for index in 0..<5000 {
                let base = SIMD3(Float(index % 100) * 2, 0, Float(index / 100) * 2), first = vertices.count
                vertices += [base, base + .right, base + .right + .forward, base + .forward].map { Vertex(position: $0) }
                faces.append(Face(corners: SIMD4(Int32(first), Int32(first + 1), Int32(first + 2), Int32(first + 3)), uv: .zero, sheet: sheet))
            }
        }
        let time = ContinuousClock().measure { #expect(mesh.pieces.count == 5000) }
        print("PARTS 5000 loose tiles: \(time)")
        #expect(time < .milliseconds(60))
    }
}
