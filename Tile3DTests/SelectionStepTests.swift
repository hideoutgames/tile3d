import Foundation
import simd
import Testing
@testable import Tile3D

/// Undo takes back a selection as well, and a small label tells how much is selected.
@MainActor struct SelectionStepTests {
    private static let size = CGSize(width: 1200, height: 800)
    private static let uv: [SIMD2<Float>] = [SIMD2(0, 16), SIMD2(16, 16), SIMD2(16, 0), .zero]

    /// Three crates in one layer, and a post that stands on its own.
    private let editor: Editor = {
        var project = Project.starter()
        let sheet = project.sheets[0].id
        for x in [Float(0), 3, 6] { project.layers[0].mesh.addBlocks(at: SIMD3(x, 0, 0), count: SIMD3(1, 1, 2), size: 1, uv: { _, _ in Self.uv }, sheet: sheet) }
        var post = SceneObject.empty(named: "Post")
        post.layers[0].mesh.addBlock(at: SIMD3(-5, 0, 0), size: 1, uv: { _ in Self.uv }, sheet: sheet)
        project.objects.append(post)
        let editor = Editor(document: ProjectDocument(project: project))
        editor.camera = OrbitCamera(target: SIMD3(1, 0, 0), yaw: 0.5, pitch: 0.8, distance: 22)
        return editor
    }()
    private var modeling: ModelingController { editor.modeling }
    private var post: UUID { editor.project.objects[1].id }
    private var crates: UUID { editor.project.objects[0].id }

    private func touch(_ place: SIMD3<Float>) -> CanvasTouch { CanvasTouch(location: editor.camera.project(place, in: Self.size)!, size: Self.size, camera: editor.camera) }
    private func tap(_ place: SIMD3<Float>) {
        // Otherwise it would be the second tap on the same thing.
        modeling.lastTap = nil
        editor.inOneStep { modeling.tap(touch(place)) }
    }
    private func drag(from start: SIMD3<Float>, to end: SIMD3<Float>) {
        editor.inOneStep {
            modeling.beginStroke(touch(start))
            modeling.moveStroke(touch(simd_mix(start, end, SIMD3(repeating: 0.5))))
            modeling.moveStroke(touch(end))
            modeling.endStroke()
        }
    }
    private func count() -> String? { modeling.selectionCount.map { String(localized: $0) } }

    // MARK: One after the other

    @Test func everyTileThatWasSelectedCanBeTakenBack() {
        modeling.elementKind = .face
        #expect(!editor.canUndo && count() == nil)
        let tops = [SIMD3<Float>(0.5, 1, 0.5), SIMD3(3.5, 1, 0.5), SIMD3(6.5, 1, 0.5)]
        var known = [modeling.selection]
        for top in tops {
            tap(top)
            known.append(modeling.selection)
        }
        #expect(known.map(\.faces.count) == [0, 1, 2, 3] && count() == "3 Faces" && editor.canUndo && !editor.canRedo)
        for selection in known.dropLast().reversed() {
            editor.undo()
            #expect(modeling.selection == selection && editor.canRedo)
        }
        #expect(!editor.canUndo && count() == nil && modeling.elementKind == .face)
        for selection in known.dropFirst() {
            editor.redo()
            #expect(modeling.selection == selection)
        }
        #expect(!editor.canRedo)
        // Something else that is selected takes the place of what was taken back.
        editor.undo()
        editor.undo()
        tap(tops[2])
        #expect(modeling.selection.faces.count == 2 && !editor.canRedo && count() == "2 Faces")
        editor.undo()
        #expect(modeling.selection == known[1])
        // None of that is a step of the project.
        #expect(editor.document.history.isEmpty)
    }

    @Test func pointsAndEdgesAreTheSame() {
        modeling.elementKind = .point
        tap(SIMD3(0, 1, 2))
        #expect(count() == "1 Point")
        tap(SIMD3(1, 1, 2))
        #expect(count() == "2 Points")
        editor.undo()
        #expect(modeling.selection.points.count == 1)
        editor.undo()
        modeling.elementKind = .edge
        tap(SIMD3(0.5, 1, 2))
        #expect(count() == "1 Edge")
        tap(SIMD3(3.5, 1, 2))
        #expect(count() == "2 Edges")
        editor.undo()
        #expect(modeling.selection.edges.count == 1)
    }

    /// A tap beside everything is easily made by accident.
    @Test func whatWasLetGoComesBack() {
        modeling.elementKind = .face
        tap(SIMD3(0.5, 1, 0.5))
        tap(SIMD3(3.5, 1, 0.5))
        let chosen = modeling.selection
        tap(SIMD3(0, 0, 9))
        #expect(modeling.selection.isEmpty)
        editor.undo()
        #expect(modeling.selection == chosen)
        // The same goes for another tool that was taken by accident.
        modeling.tool = .paint
        modeling.tool = .select
        #expect(modeling.selection.isEmpty)
        tap(SIMD3(6.5, 1, 0.5))
        editor.undo()
        #expect(modeling.selection.isEmpty)
        editor.undo()
        #expect(modeling.selection == chosen)
    }

    @Test func aBoxIsOneStep() {
        modeling.elementKind = .point
        tap(SIMD3(0, 1, 2))
        let first = modeling.selection
        // Far enough from the handles of the first one.
        drag(from: SIMD3(-7, 0, 6), to: SIMD3(12, 0, -4))
        #expect(modeling.selection.points.count > first.points.count)
        editor.undo()
        #expect(modeling.selection == first)
    }

    /// The first of two taps already selects something, but nobody means that.
    @Test func twoTapsAreOneStep() {
        modeling.elementKind = .face
        let place = SIMD3<Float>(0.5, 1, 0.5)
        tap(SIMD3(6.5, 1, 0.5))
        let before = modeling.selection
        editor.inOneStep { modeling.tap(touch(place)) }
        editor.inOneStep { modeling.tap(touch(place)) }
        #expect(modeling.selection.faces.count == before.faces.count + 10)
        editor.undo()
        #expect(modeling.selection == before)
    }

    /// The project can be closed in the same moment, while something else still holds on to its tools.
    @Test func closingAtOnceDoesNoHarm() async throws {
        var other: Editor? = Editor(document: ProjectDocument(project: editor.project))
        let tools = try #require(other?.modeling)
        tools.select(faces: [0])
        other = nil
        try await Task.sleep(for: .milliseconds(50))
        #expect(tools.selection.faces == [0])
    }

    // MARK: Between changes

    @Test func selectionsAndChangesAreTakenBackInTurn() {
        modeling.elementKind = .face
        let start = editor.project.layers[0].mesh
        tap(SIMD3(0.5, 1, 0.5))
        tap(SIMD3(3.5, 1, 0.5))
        let two = modeling.selection
        editor.inOneStep { modeling.extrude() }
        let pulled = modeling.selection, mesh = editor.project.layers[0].mesh
        #expect(pulled.faces.count == 2 && mesh.faces.count > start.faces.count)
        tap(SIMD3(6.5, 1, 0.5))
        #expect(modeling.selection.faces.count == 1)
        editor.undo()
        #expect(modeling.selection == pulled && editor.project.layers[0].mesh.revision == mesh.revision)
        editor.undo()
        #expect(modeling.selection == two && editor.project.layers[0].mesh.revision == start.revision)
        editor.undo()
        #expect(modeling.selection.faces.count == 1)
        // And all the way forward again.
        editor.redo()
        #expect(modeling.selection == two)
        editor.redo()
        #expect(modeling.selection == pulled && editor.project.layers[0].mesh.revision == mesh.revision)
        editor.redo()
        #expect(modeling.selection.faces.count == 1 && !editor.canRedo)
    }

    /// Nobody sees selections with another tool, so undo goes right to the last change.
    @Test func otherToolsOnlyTakeBackChanges() {
        modeling.elementKind = .face
        editor.inOneStep { editor.changeMesh { $0.updateVertices([0]) { $1.position.y += 0.25 } } }
        tap(SIMD3(0.5, 1, 0.5))
        tap(SIMD3(3.5, 1, 0.5))
        modeling.tool = .paint
        #expect(editor.canUndo && !editor.canRedo)
        editor.undo()
        #expect(editor.document.history.past.isEmpty && !editor.canUndo && editor.canRedo && modeling.tool == .paint)
        // Another mode has nothing to do with it either.
        modeling.tool = .select
        tap(SIMD3(0.5, 1, 0.5))
        #expect(editor.canUndo)
        editor.mode = .pixel
        #expect(!editor.canUndo)
        editor.mode = .model
        #expect(editor.canUndo)
    }

    @Test func goingFarBackSelectsWhatWasSelectedThere() {
        modeling.elementKind = .face
        tap(SIMD3(0.5, 1, 0.5))
        let first = modeling.selection
        editor.inOneStep { modeling.extrude() }
        editor.inOneStep { modeling.extrude() }
        modeling.elementKind = .point
        editor.endMoment()
        for _ in 0..<2 { editor.undoStep() }
        #expect(!editor.canUndo || editor.document.history.position == 0)
        #expect(modeling.selection == first && modeling.elementKind == .face)
        // From there, something else can be done.
        editor.inOneStep { modeling.deleteSelection() }
        #expect(modeling.selection.isEmpty && !editor.canRedo)
        editor.undo()
        #expect(modeling.selection == first)
    }

    // MARK: Whole layers

    @Test func wholeLayersComeBackWithTheOneInHand() {
        tap(SIMD3(-4.5, 1, 0.5))
        #expect(modeling.selection.objects == [post] && editor.project.activeObjectID == post && count() == "1 Layer")
        editor.inOneStep { modeling.select(objects: [crates]) }
        #expect(editor.project.activeObjectID == crates)
        editor.inOneStep { modeling.select(objects: [crates, post]) }
        #expect(count() == "2 Layers")
        editor.undo()
        #expect(modeling.selection.objects == [crates])
        editor.undo()
        #expect(modeling.selection.objects == [post] && editor.project.activeObjectID == post)
        editor.undo()
        #expect(modeling.selection.isEmpty && editor.document.history.isEmpty)
        editor.redo()
        #expect(modeling.selection.objects == [post])
    }

    /// Whoever goes on with the points of a layer comes back to the whole layer.
    @Test func anotherKindOfThingIsAStep() {
        editor.inOneStep { modeling.select(objects: [crates]) }
        editor.inOneStep { modeling.elementKind = .edge }
        #expect(modeling.selection.edges.count > 30)
        editor.undo()
        #expect(modeling.elementKind == .object && modeling.selection.objects == [crates])
        editor.redo()
        #expect(modeling.elementKind == .edge && modeling.selection.edges.count > 30)
    }

    /// Tiles of one layer, and then those of another one.
    @Test func theLayerInHandComesBack() {
        modeling.elementKind = .face
        editor.inOneStep { editor.activate(crates) }
        tap(SIMD3(0.5, 1, 0.5))
        let first = modeling.selection
        tap(SIMD3(-4.5, 1, 0.5))
        #expect(editor.project.activeObjectID == post && modeling.selection.faces.count == 1)
        editor.undo()
        #expect(editor.project.activeObjectID == crates && modeling.selection == first)
        editor.redo()
        #expect(editor.project.activeObjectID == post && modeling.selection.faces.count == 1)
    }

    /// One crate in hand, with nothing but its own points to choose from.
    @Test func thePartInHandComesBack() {
        let layer = editor.project.layers[0]
        editor.inOneStep { modeling.select(parts: Set(editor.parts(of: layer)[1]), of: layer.id) }
        #expect(count() == "1 Part")
        editor.inOneStep { modeling.elementKind = .point }
        #expect(modeling.selection.points.count == 12 && modeling.scope.heldLayer == layer.id)
        editor.inOneStep { modeling.clearSelection() }
        editor.undo()
        #expect(modeling.selection.points.count == 12 && modeling.scope.heldLayer == layer.id)
        editor.undo()
        #expect(modeling.elementKind == .object && modeling.takesParts && count() == "1 Part" && modeling.scope.heldLayer == nil)
        editor.redo()
        #expect(modeling.scope.heldLayer == layer.id && modeling.seenLayer?.faces.count == 10)
    }

    // MARK: Counting

    @Test func foldersCountTheirLayers() {
        editor.inOneStep { editor.group(ModelSelection(objects: [crates, post])) }
        editor.inOneStep { modeling.select(objects: [crates, post]) }
        #expect(count() == "2 Layers")
        // Collisions come along with a layer, and are none that anybody has chosen.
        editor.addCollision(nil, to: post)
        editor.inOneStep { modeling.select(objects: [post]) }
        #expect(count() == "1 Layer")
        modeling.tool = .paint
        #expect(count() == nil)
    }

    // MARK: Lists

    private func step(_ faces: Set<Int>, layer: UUID = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!) -> SelectionSteps.Step {
        SelectionSteps.Step(kind: .face, selection: ModelSelection(faces: faces), object: layer, layer: layer, scope: nil, folder: nil, size: SIMD2(9, 9))
    }

    @Test func aNewChangeForgetsWhatCameLater() {
        var steps = SelectionSteps()
        steps.begin(with: step([1]), at: 3)
        steps.add(step([1, 2]), after: step([1]), at: 3)
        steps.begin(with: step([5]), at: 4)
        #expect(steps.current(at: 4) == step([5]) && steps.current(at: 3) == step([1, 2]) && steps.canGoBack(at: 3) && !steps.canGoBack(at: 4))
        steps.begin(with: step([]), at: 3)
        #expect(steps.current(at: 4) == nil && steps.current(at: 3) == step([]) && !steps.canGoBack(at: 3))
        #expect(steps.go(by: -1, at: 3) == nil && steps.go(by: 1, at: 7) == nil)
    }

    /// Very large selections must not fill the memory.
    @Test func theOldestAreForgottenFirst() {
        var steps = SelectionSteps(), last = step([])
        for number in 1...30 {
            let next = step(Set(0..<100_000 + number))
            steps.add(next, after: last, at: 0)
            last = next
        }
        var count = 0
        while steps.go(by: -1, at: 0) != nil { count += 1 }
        #expect((10..<20).contains(count))
        steps = SelectionSteps()
        for number in 0..<500 { steps.add(step([number + 1]), after: step([number]), at: 0) }
        #expect(steps.current(at: 0) == step([500]))
        count = 0
        while steps.go(by: -1, at: 0) != nil { count += 1 }
        #expect(count == 199)
    }
}
