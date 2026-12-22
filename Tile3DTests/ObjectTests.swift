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

    /// A block in the middle, and a second object with two blocks that stands three tiles to the right and is turned by a quarter.
    private func pair() -> Project {
        var project = Project.starter()
        block(in: &project)
        let first = project.activeObjectID
        var other = SceneObject.empty(named: "Tower")
        (other.position, other.turn) = (SIMD3(3, 0, 1), .pi / 2)
        project.add(other)
        block(in: &project)
        block(at: SIMD3(0, 1, 0), in: &project)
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
        #expect(loaded.objects[1].position == SIMD3(3, 0, 1) && loaded.objects[1].turn == .pi / 2)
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

    @Test func placesFollowFromBothSides() throws {
        var project = pair()
        let tower = project.objects[1]
        // A quarter turn to the left takes x to negative z.
        let corner = project.placement(of: tower).transform(point: SIMD3(1, 0, 0))
        #expect(distance(corner, SIMD3(3, 0, 0)) < 1e-5)
        let bounds = try #require(project.sceneBounds)
        #expect(distance(bounds.min, SIMD3(0, 0, 0)) < 1e-5 && distance(bounds.max, SIMD3(4, 2, 1)) < 1e-5)
        project.activate(tower.id)
        let back = project.placement(of: project.objects[0]).transform(point: SIMD3(3, 0, 0))
        #expect(distance(back, SIMD3(1, 0, 0)) < 1e-5)
        #expect(project.merged().layers.flatMap(\.mesh.faces).count == 16)
        let alone = project.isolating(tower.id)
        #expect(alone.objects.count == 1 && alone.activeObject.position == .zero && alone.activeObject.turn == 0)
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

    @Test func switchingObjectsKeepsTheView() throws {
        let editor = Editor(document: ProjectDocument(project: pair()))
        let size = CGSize(width: 1000, height: 700), tower = editor.project.objects[1]
        let before = try #require(editor.camera.project(editor.project.placement(of: tower).transform(point: SIMD3(0, 2, 0)), in: size))
        editor.activate(tower.id)
        #expect(editor.project.activeObjectID == tower.id)
        let after = try #require(editor.camera.project(SIMD3(0, 2, 0), in: size))
        #expect(hypot(before.x - after.x, before.y - after.y) < 0.01)
    }

    @Test func otherObjectsCanBeTouched() throws {
        let editor = Editor(document: ProjectDocument(project: pair()))
        let hit = try #require(editor.otherObject(hitBy: Ray(origin: SIMD3(3.5, 10, 0.5), direction: SIMD3(0, -1, 0))))
        #expect(hit.id == editor.project.objects[1].id)
        #expect(abs(hit.distance - 8) < 1e-4)
        #expect(editor.otherObject(hitBy: Ray(origin: SIMD3(0.5, 10, 0.5), direction: SIMD3(0, -1, 0))) == nil)
    }

    @Test func copiesHaveLayersOfTheirOwn() {
        let editor = Editor(document: ProjectDocument(project: pair()))
        editor.duplicateObject(editor.project.objects[1].id)
        #expect(editor.project.objects.count == 3)
        #expect(Set(editor.project.allLayers.map(\.id)).count == 3)
        #expect(editor.project.activeObject.name == "Tower 2")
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
        editor.undoManager?.beginUndoGrouping()
        body()
        editor.undoManager?.endUndoGrouping()
    }

    @Test func hundredsOfStepsCanBeTakenBack() {
        let editor = Editor(document: ProjectDocument(project: .starter()))
        let manager = UndoManager()
        manager.groupsByEvent = false
        editor.undoManager = manager
        var tile = Mesh()
        tile.setFace([.zero, .right, .right + .up, .up], uv: Self.uv, sheet: editor.project.sheets[0].id)
        for _ in 0..<500 { step(editor) { editor.changeMesh { $0.append(tile) } } }
        let full = editor.project.layers[0].mesh.faces
        #expect(full.count == 500)
        for _ in 0..<500 { manager.undo() }
        #expect(editor.project.isEmpty)
        #expect(!manager.canUndo)
        for _ in 0..<500 { manager.redo() }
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
