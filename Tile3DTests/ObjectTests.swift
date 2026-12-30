import Foundation
import simd
import Testing
import UIKit
@testable import Tile3D

/// Several objects in one project, and an undo history that is long and small.
@MainActor
struct ObjectTests {
    private static let uv: [SIMD2<Float>] = [SIMD2(0, 16), SIMD2(16, 16), SIMD2(16, 0), .zero]

    private func block(at place: SIMD3<Float> = .zero, in project: inout Project) {
        let sheet = project.sheets[0].id
        project.layers[0].mesh.addBlock(at: place, size: 1, uv: { _ in Self.uv }, sheet: sheet)
    }

    /// A block in the middle, and a second object with two blocks that stands three tiles to the right.
    private func pair() -> Project {
        var project = Project.starter()
        block(in: &project)
        let first = project.activeObjectID
        project.add(.empty(named: "Tower"))
        block(at: SIMD3(3, 0, 0), in: &project)
        block(at: SIMD3(3, 1, 0), in: &project)
        project.updateObject(project.activeObjectID) { $0.origin = SIMD3(3.5, 0, 0.5) }
        project.activate(first)
        return project
    }

    @Test func oldFilesBecomeOneObject() throws {
        var project = Project.starter()
        block(in: &project)
        project.clips = [Clip(name: "Walk")]
        struct Old: Encodable {
            let version = 1, pixelsPerUnit = 16
            let sheets: [Sheet], palette: [RGBA], layers: [ModelLayer], skeleton: Skeleton, clips: [Clip]
        }
        let old = Old(sheets: project.sheets, palette: project.palette, layers: project.layers, skeleton: project.skeleton, clips: project.clips)
        let loaded = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(old))
        #expect(loaded.objects.count == 1)
        #expect(loaded.layers[0].mesh.faces == project.layers[0].mesh.faces)
        #expect(loaded.clips.map(\.name) == ["Walk"])
    }

    @Test func objectsSurviveSaving() throws {
        let project = pair()
        let loaded = try ProjectPackage.read(ProjectPackage.write(project))
        #expect(loaded.objects.map(\.name) == project.objects.map(\.name))
        #expect(loaded.activeObjectID == project.activeObjectID)
        #expect(loaded.objects[1].origin == SIMD3(3.5, 0, 0.5))
        #expect(loaded.objects[1].layers[0].mesh.faces.count == 10)
    }

    @Test func editingOnlyTouchesTheActiveObject() {
        var project = pair()
        let other = project.objects[1].id
        block(at: SIMD3(1, 0, 0), in: &project)
        #expect(project.objects[0].layers[0].mesh.faces.count == 10)
        #expect(project.objects[1].layers[0].mesh.faces.count == 10)
        project.activate(other)
        project.layers.append(ModelLayer(name: "Roof"))
        #expect(project.objects.map(\.layers.count) == [1, 2])
    }

    @Test func aSceneKeepsAtLeastOneObject() {
        var project = pair()
        let ids = project.objects.map(\.id)
        project.removeObject(ids[0])
        #expect(project.activeObjectID == ids[1])
        project.removeObject(ids[1])
        #expect(project.objects.map(\.id) == [ids[1]])
    }

    @Test func aloneAnObjectStandsInTheMiddle() throws {
        let project = pair(), tower = project.objects[1].id
        let bounds = try #require(project.sceneBounds)
        #expect(bounds.min == .zero && bounds.max == SIMD3(4, 2, 1))
        #expect(project.merged().layers.flatMap(\.mesh.faces).count == 16)
        let alone = project.isolating(tower)
        #expect(alone.objects.count == 1 && alone.activeObject.origin == .zero)
        #expect(alone.bounds?.min == SIMD3(-0.5, 0, -0.5) && alone.bounds?.max == SIMD3(0.5, 2, 0.5))
    }

    @Test func turningByRightAnglesStaysOnTheGrid() throws {
        var tower = pair().objects[1]
        let quarter = simd_float4x4(translation: .zero, rotation: simd_quatf(angle: .pi / 2, axis: .up))
        let before = tower.layers[0].mesh.vertices
        for turn in 1...4 {
            tower.transform(by: .around(tower.origin, quarter))
            #expect(tower.origin == SIMD3(3.5, 0, 0.5))
            if turn < 4 { #expect(tower.layers[0].mesh.vertices.allSatisfy { ($0.position * 16).rounded(.toNearestOrAwayFromZero) == $0.position * 16 }) }
        }
        #expect(tower.layers[0].mesh.vertices == before)
    }

    @Test func mirroringKeepsTheOutsideOutside() throws {
        var tower = pair().objects[1]
        tower.transform(by: simd_float4x4(scale: SIMD3(-1, 1, 1)))
        let mesh = tower.layers[0].mesh, middle = SIMD3<Float>(-3.5, 1, 0.5)
        for face in mesh.faces.indices { #expect(dot(mesh.normal(of: face), mesh.center(of: face) - middle) > 0) }
    }

    @Test func bonesAndMotionsTurnAlong() throws {
        var project = pair()
        let bone = project.skeleton.add(parent: nil, head: .zero, tail: .up)
        project.layers[0].mesh.updateVertices(project.layers[0].mesh.vertices.indices) { $1.setWeight(1, of: bone) }
        var clip = Clip(name: "Nod", frameCount: 10)
        let pose = Pose(translation: SIMD3(0.5, 0, 0), rotation: simd_quatf(angle: 0.8, axis: .right))
        clip.updateTrack(.bone(bone)) { $0.setKey(Keyframe(frame: 0, pose: pose)) }
        project.clips = [clip]
        let object = project.activeObject
        for angle in [Float.pi / 2, .pi / 6] {
            let turn = simd_float4x4(translation: SIMD3(2, 0, 1), rotation: simd_quatf(angle: angle, axis: simd_normalize(SIMD3(0.2, 1, 0.1))))
            var turned = object
            turned.transform(by: turn)
            let before = object.skeleton.skinMatrices { _ in object.clips[0].pose(of: .bone(bone), at: 0) }[0]
            let after = turned.skeleton.skinMatrices { _ in turned.clips[0].pose(of: .bone(bone), at: 0) }[0]
            for (old, new) in zip(object.layers[0].mesh.vertices, turned.layers[0].mesh.vertices) {
                #expect(distance(turn.transform(point: before.transform(point: old.position)), after.transform(point: new.position)) < 1e-4)
            }
        }
    }

    @Test func sheetsAreSharedByAllObjects() {
        var project = pair()
        let old = project.sheets[0].id, new = Sheet(name: "Large", width: 256, height: 256, tileSize: 32)
        project.sheets.append(new)
        #expect(project.usedSheets == [old])
        project.swapSheet(old, for: new.id, inLayers: Set(project.allLayers.map(\.id)))
        #expect(project.usedSheets == [new.id])
        #expect(project.objects[1].layers[0].mesh.faces[0].uvBounds.max == SIMD2(32, 32))
    }

    /// An object with several sheets keeps the others when one of them is exchanged, and so does everything else in the scene.
    @Test func sheetsAreExchangedOneByOne() throws {
        var project = pair()
        let wood = project.sheets[0], metal = Sheet(name: "Metal", width: 64, height: 64, tileSize: 16), snow = Sheet(name: "Snow", width: 64, height: 64, tileSize: 16)
        project.sheets += [metal, snow]
        project.objects[0].layers[0].mesh.edit { _, faces in faces[0].sheet = metal.id }
        let editor = Editor(document: ProjectDocument(project: project)), steps = editor.changeCount
        let first = editor.project.layerIDs(ofObjects: [editor.project.objects[0].id]), second = editor.project.layerIDs(ofObjects: [editor.project.objects[1].id])
        #expect(editor.project.sheets(ofLayers: first) == [wood.id, metal.id] && editor.project.sheets(ofLayers: second) == [wood.id])
        editor.exchangeSheet(wood.id, for: snow.id, inLayers: first)
        #expect(editor.project.sheets(ofLayers: first) == [snow.id, metal.id] && editor.project.sheets(ofLayers: second) == [wood.id])
        #expect(editor.activeSheet?.id == snow.id && editor.changeCount == steps + 1)
        // Choosing what is there already is no change.
        editor.exchangeSheet(metal.id, for: metal.id, inLayers: first)
        #expect(editor.changeCount == steps + 1)
    }

    @Test func otherObjectsCanBeTouched() throws {
        let editor = Editor(document: ProjectDocument(project: pair()))
        let hit = try #require(editor.otherObject(hitBy: Ray(origin: SIMD3(3.5, 10, 0.5), direction: SIMD3(0, -1, 0))))
        #expect(hit.id == editor.project.objects[1].id)
        #expect(abs(hit.tile.distance - 8) < 1e-4)
        #expect(editor.otherObject(hitBy: Ray(origin: SIMD3(0.5, 10, 0.5), direction: SIMD3(0, -1, 0))) == nil)
    }

    @Test func copiesHaveLayersOfTheirOwn() {
        let editor = Editor(document: ProjectDocument(project: pair()))
        editor.duplicateObject(editor.project.objects[1].id)
        #expect(editor.project.objects.count == 3)
        #expect(Set(editor.project.allLayers.map(\.id)).count == 3)
        #expect(editor.project.activeObject.name == "Tower 2")
        // Without a movement to repeat, the copy is in the same place.
        #expect(editor.project.activeObject.bounds?.min == editor.project.objects[1].bounds?.min)
    }

    /// A petal that is copied, turned by 36 degrees around the middle of a flower, and copied again and again.
    @Test func copiesRepeatTheLastMovement() throws {
        let settings = CanvasSettings.shared, old = settings.repeatsMovement
        defer { settings.repeatsMovement = old }
        settings.repeatsMovement = true
        let editor = Editor(document: ProjectDocument(project: pair()))
        let turn = simd_float4x4(translation: .zero, rotation: simd_quatf(angle: .pi / 5, axis: .forward)), rise = simd_float4x4(translation: SIMD3(0, 0, 5.0 / 16))
        func duplicate() { editor.duplicate(ModelSelection(objects: [editor.project.activeObjectID])) }
        editor.activate(editor.project.objects[1].id)
        duplicate()
        editor.transformObjects([editor.project.activeObjectID], by: turn)
        editor.transformObjects([editor.project.activeObjectID], by: rise)
        for _ in 2..<10 { duplicate() }
        let petals = editor.project.objects.filter { $0.name.hasPrefix("Tower") }
        #expect(petals.count == 10)
        let first = petals[0].layers[0].mesh.vertices, step = rise * turn
        var movement = matrix_identity_float4x4
        for petal in petals {
            for (a, b) in zip(first, petal.layers[0].mesh.vertices) { #expect(distance(movement.transform(point: a.position), b.position) < 1e-3) }
            movement = step * movement
        }
        settings.repeatsMovement = false
        let last = editor.project.activeObject
        duplicate()
        #expect(editor.project.activeObject.layers[0].mesh.vertices == last.layers[0].mesh.vertices)
    }

    /// Whoever lets go of a copy and takes it again only wants another one, right where it is.
    @Test func movementsAreForgottenWithTheSelection() throws {
        let settings = CanvasSettings.shared, old = settings.repeatsMovement
        defer { settings.repeatsMovement = old }
        settings.repeatsMovement = true
        let editor = Editor(document: ProjectDocument(project: pair())), modeling = editor.modeling!, way = simd_float4x4(translation: SIMD3(2, 0, 0))
        func step(_ body: () -> Void) { editor.endMoment(); body(); editor.endMoment() }
        func place() -> Float { editor.project.activeObject.bounds!.min.x }
        let first = editor.project.objects[1].id, start = editor.project.objects[1].bounds!.min.x
        step { modeling.select(objects: [first]) }
        step { modeling.duplicateSelection() }
        step { editor.transform(modeling.selection, by: way) }
        step { modeling.duplicateSelection() }
        #expect(place() == start + 4)
        // One too many is no reason to begin anew.
        editor.undo()
        #expect(place() == start + 2)
        step { modeling.duplicateSelection() }
        step { modeling.duplicateSelection() }
        #expect(place() == start + 6)
        // Something else was in hand meanwhile.
        let last = editor.project.activeObjectID
        step { modeling.clearSelection() }
        step { modeling.select(objects: [last]) }
        step { modeling.duplicateSelection() }
        #expect(place() == start + 6 && editor.project.activeObjectID != last)
        // From there on, it goes the way of the new one, and undo brings the old way back as well.
        step { editor.transform(modeling.selection, by: simd_float4x4(translation: SIMD3(-1, 0, 0))) }
        step { modeling.duplicateSelection() }
        #expect(place() == start + 4)
        step { modeling.clearSelection() }
        editor.undo()
        step { modeling.duplicateSelection() }
        #expect(place() == start + 3)
    }

    @Test func objectsCanBeCopiedToAnotherProject() throws {
        let first = Editor(document: ProjectDocument(project: pair()))
        first.copyObjects([first.project.objects[1].id])
        let second = Editor(document: ProjectDocument(project: .tileSet()))
        #expect(second.canPasteObjects)
        let pasted = second.pasteObjects()
        #expect(pasted.count == 1 && second.project.objects.count == 2 && second.project.sheets.count == 2)
        #expect(second.project.activeObject.layers[0].mesh.faces.count == 10)
        #expect(second.project.sheet(second.project.activeObject.layers[0].mesh.faces[0].sheet) != nil)
        // A second one stands beside the first.
        second.pasteObjects()
        #expect(second.project.activeObject.bounds?.min.x == 4)
        UIPasteboard.general.items = []
    }

    @Test func joiningPutsAllLayersIntoOneObject() {
        var project = pair()
        project.joinObjects(project.objects.map(\.id))
        #expect(project.objects.count == 1 && project.layers.count == 2)
    }

    @Test func allObjectsAreDrawn() throws {
        let project = pair()
        var frame = SceneFrame(project: project, camera: OrbitCamera(), plane: WorkPlane(), colors: CanvasColors(.current))
        frame.camera.frame(try #require(project.sceneBounds))
        let both = try #require(Renderer.pictures?.picture(of: frame, width: 300, height: 300))
        frame.project = project.isolating(project.activeObjectID)
        let one = try #require(Renderer.pictures?.picture(of: frame, width: 300, height: 300))
        func covered(_ image: PixelImage) -> Int { image.pixels.count { $0.a == 255 } }
        #expect(covered(both) > covered(one) * 2)
    }

    // MARK: Undo

    private func step(_ editor: Editor, _ body: () -> Void) {
        editor.endMoment()
        body()
        editor.endMoment()
    }

    @Test func hundredsOfStepsCanBeTakenBack() {
        let editor = Editor(document: ProjectDocument(project: .starter()))
        var tile = Mesh()
        tile.setFace([.zero, .right, .right + .up, .up], uv: Self.uv, sheet: editor.project.sheets[0].id)
        for _ in 0..<500 { step(editor) { editor.changeMesh { $0.append(tile) } } }
        let full = editor.project.layers[0].mesh.faces
        #expect(full.count == 500)
        for _ in 0..<500 { editor.undo() }
        #expect(editor.project.isEmpty)
        #expect(!editor.canUndo && editor.canRedo)
        for _ in 0..<500 { editor.redo() }
        #expect(editor.project.layers[0].mesh.faces == full)
    }

    @Test func stepsOnlyKeepWhatChanged() {
        var before = Project.starter()
        for x in 0..<8 { for z in 0..<8 { block(at: SIMD3(Float(x) * 2, 0, Float(z) * 2), in: &before) } }
        var after = before
        block(at: SIMD3(100, 0, 0), in: &after)
        let grown = ProjectMemory(before, comparedTo: after)
        #expect(grown.shapeCount == 0)
        #expect(grown.restored(from: after).layers[0].mesh.faces == before.layers[0].mesh.faces)
        #expect(grown.restored(from: after).layers[0].mesh.revision == before.layers[0].mesh.revision)

        after = before
        after.layers[0].mesh.updateVertices([300]) { $1.position.y += 0.5 }
        let moved = ProjectMemory(before, comparedTo: after)
        #expect(moved.shapeCount == 1)
        #expect(moved.restored(from: after).layers[0].mesh.vertices == before.layers[0].mesh.vertices)

        after.layers[0].mesh.removeFaces([0, 1, 2, 3, 4, 5])
        #expect(ProjectMemory(before, comparedTo: after).restored(from: after).layers[0].mesh.vertices == before.layers[0].mesh.vertices)
    }
}
