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
        let points = project.layers[0].mesh.vertices.map(\.position), box = project.objects[0].collisionMesh(.box, sheet: project.sheets[0].id)
        #expect(box.faces.count == 6 && box.vertices.count == 8 && holds(box, points))
        #expect(abs(volume(box) - 8) < 0.05)
        // Straight things stay straight.
        let straight = block(2).objects[0].collisionMesh(.box, sheet: project.sheets[0].id)
        #expect(straight.vertices.allSatisfy { $0.position == $0.position.rounded(.toNearestOrAwayFromZero) } && abs(volume(straight) - 8) < 1e-3)
    }

    @Test(arguments: [SolidKind.sphere, .cone, .cylinder, .pyramid, .ramp, .gem, .torus]) func simpleShapesAreConvexAndSmall(_ kind: SolidKind) {
        let editor = Editor(document: ProjectDocument(project: .starter())), sheet = editor.project.sheets[0].id
        editor.camera = OrbitCamera(target: SIMD3(0, 1, 0), yaw: 0.6, pitch: 0.7, distance: 20)
        editor.modeling.tool = .solid(kind)
        editor.inOneStep { editor.modeling.tap(CanvasTouch(location: CGPoint(x: 600, y: 400), size: Self.size, camera: editor.camera)) }
        let object = editor.project.objects[0], points = object.layers[0].mesh.vertices.map(\.position)
        #expect(!points.isEmpty)
        let hull = object.collisionMesh(.simple, sheet: sheet), box = object.collisionMesh(.box, sheet: sheet)
        #expect(holds(hull, points), "\(kind) sticks out")
        #expect(holds(hull, hull.vertices.map(\.position)), "\(kind) is not convex")
        #expect(volume(hull) > 0 && volume(hull) <= volume(box) + 1e-3 && hull.faces.count <= 60, "\(kind) has \(hull.faces.count) faces")
        if kind != .torus, kind != .cylinder { #expect(volume(hull) < volume(box) * 0.9, "\(kind) is no better than a box") }
    }

    @Test func flatThingsGetABody() {
        var project = Project.starter()
        project.layers[0].mesh.setFace([.zero, .right, .right + .up, .up], uv: Self.uv, sheet: project.sheets[0].id)
        for shape in [CollisionShape.box, .simple] {
            let mesh = project.objects[0].collisionMesh(shape, sheet: project.sheets[0].id)
            #expect(mesh.faces.count == 6 && volume(mesh) > 0.01)
        }
    }

    // MARK: Pictures

    /// The rule that matters most: pictures of a model are the same with and without collisions.
    @Test func noPictureShowsThem() throws {
        let plain = block(2)
        var project = plain
        for shape in [CollisionShape.box, .simple, .exact] { #expect(project.addCollision(shape, to: project.activeObjectID) != nil) }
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
