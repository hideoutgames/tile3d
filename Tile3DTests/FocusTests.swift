import CoreGraphics
import Foundation
import simd
import Testing
@testable import Tile3D

/// Looking closely at one object or layer of a scene.
@MainActor
struct FocusTests {
    private let size = CGSize(width: 1000, height: 800)

    private func editor(_ project: Project) -> Editor { Editor(document: ProjectDocument(project: project)) }

    /// A crate in the middle, and a tree far away from it.
    private func scene() -> (project: Project, crate: SceneObject, tree: SceneObject) {
        var project = SamplePiece.crate.project, tree = SamplePiece.tree.project.activeObject
        let crate = project.activeObject
        tree.transform(by: simd_float4x4(translation: SIMD3(14, 2, -6)))
        project.add(tree)
        return (project, crate, tree)
    }

    private func middle(_ bounds: (min: SIMD3<Float>, max: SIMD3<Float>)) -> SIMD3<Float> { (bounds.min + bounds.max) / 2 }

    @Test func theCameraCirclesAnObject() throws {
        let scene = scene(), editor = editor(scene.project)
        (editor.camera.yaw, editor.camera.pitch, editor.camera.distance) = (1.2, 0.3, 9.5)
        for object in [scene.tree, scene.crate] {
            editor.focus(on: .object(object.id))
            let camera = editor.settledCamera, bounds = try #require(object.bounds)
            #expect(simd_distance(camera.target, middle(bounds)) < 0.05)
            // It looks from the same side as before, and from just as far away.
            #expect(camera.yaw == 1.2 && camera.pitch == 0.3 && camera.distance == 9.5)
            let place = try #require(camera.project(middle(bounds), in: size))
            #expect(hypot(place.x - 500, place.y - 400) < 8)
        }
        // Whoever turns the view now goes around the crate.
        let before = editor.settledCamera
        editor.withCameraAnimation { $0.orbit(by: CGPoint(x: 300, y: 0)) }
        #expect(editor.settledCamera.target == before.target)
        // Nothing else has changed.
        #expect(editor.project.activeObjectID == scene.tree.id && !editor.canUndo)
    }

    @Test func aLayerBringsWhatIsAttachedToIt() throws {
        let cat = SamplePiece.cat.project, editor = editor(cat)
        let head = try #require(cat.layers.first { $0.name == "Head" }), ear = try #require(cat.layers.first { $0.name == "Ear" })
        let part = try #require(cat.part(.layer(head.id)))
        #expect(Set(part.layers.filter(\.isVisible).map(\.name)).isSuperset(of: ["Head", "Ear"]))
        editor.focus(on: .layer(ear.id))
        #expect(simd_distance(editor.settledCamera.target, middle(try #require(ear.mesh.bounds))) < 0.02)
        editor.focus(on: .object(cat.activeObjectID))
        #expect(simd_distance(editor.settledCamera.target, middle(try #require(cat.bounds))) < 0.05)
    }

    @Test func hiddenThingsCanBeFound() throws {
        var (project, _, tree) = scene()
        project.updateObject(tree.id) { $0.isVisible = false; $0.layers[0].isVisible = false }
        let editor = editor(project)
        editor.focus(on: .layer(tree.layers[0].id))
        #expect(simd_distance(editor.settledCamera.target, middle(try #require(tree.bounds))) < 0.05)
    }

    @Test func nothingHappensWithoutTiles() {
        let editor = editor(.starter()), camera = editor.camera
        #expect(editor.project.part(.object(editor.project.activeObjectID)) == nil && editor.project.part(.layer(UUID())) == nil)
        editor.focus(on: .object(editor.project.activeObjectID))
        #expect(editor.settledCamera == camera)
    }

    /// While animating, a part may be far away from where it was built.
    @Test func thingsThatMoveAreFoundWhereTheyAre() throws {
        var (project, crate, tree) = scene()
        var clip = Clip(name: "Rise")
        clip.setPose(Pose(translation: SIMD3(0, 5, 0)), of: .layer(tree.layers[0].id), at: 0)
        project.updateObject(tree.id) { $0.clips = [clip] }
        let editor = editor(project), bounds = try #require(tree.bounds)
        editor.mode = .animate
        editor.focus(on: .object(tree.id))
        #expect(simd_distance(editor.settledCamera.target, middle(bounds) + SIMD3(0, 5, 0)) < 0.05)
        editor.focus(on: .object(crate.id))
        #expect(simd_distance(editor.settledCamera.target, middle(try #require(crate.bounds))) < 0.05)
        editor.mode = .model
        editor.focus(on: .object(tree.id))
        #expect(simd_distance(editor.settledCamera.target, middle(bounds)) < 0.05)
    }

    @Test func aFrameOnItsWayOutChangesNothing() {
        let scene = scene(), editor = editor(scene.project), export = editor.export!, area = CGRect(x: 100, y: 150, width: 500, height: 500)
        editor.mode = .export
        export.kind = .model
        let before = editor.settledCamera
        export.kind = .sprites
        export.place(area, in: size)
        #expect(editor.settledCamera != before)
        export.kind = .model
        // Panels are still moving, so the frame reports once more although it is not there anymore.
        export.place(area.offsetBy(dx: 40, dy: 0), in: size)
        #expect(editor.settledCamera == before)
        export.kind = .sprites
        export.place(area, in: size)
        editor.mode = .model
        export.place(area.offsetBy(dx: 40, dy: 0), in: size)
        #expect(editor.settledCamera == before)
    }

    @Test func aPictureShowsTheObjectInItsMiddle() throws {
        let scene = scene(), editor = editor(scene.project), export = editor.export!, area = CGRect(x: 100, y: 150, width: 500, height: 500)
        editor.mode = .export
        export.kind = .picture
        export.place(area, in: size)
        let before = editor.settledCamera
        editor.focus(on: .object(scene.crate.id))
        let camera = editor.settledCamera, bounds = try #require(scene.crate.bounds), place = try #require(camera.project(middle(bounds), in: size))
        #expect(hypot(place.x - area.midX, place.y - area.midY) < 8)
        #expect(camera.distance == before.distance && camera.yaw == before.yaw && camera.pitch == before.pitch)
    }
}
