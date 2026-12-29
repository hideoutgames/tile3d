import CoreGraphics
import simd
import Testing
import UIKit
@testable import Tile3D

/// Bones can be hidden in Rig and Animate, and hidden ones never get in the way of a finger.
@MainActor
struct BoneVisibilityTests {
    private let editor: Editor
    private let size = CGSize(width: 1000, height: 800)

    init() throws {
        editor = Editor(document: ProjectDocument(project: try #require(StarterScene.hero.open())))
        editor.camera.frame(try #require(editor.project.sceneBounds))
        editor.camera.yaw = 0
    }

    /// Runs with hidden or visible bones, and leaves the setting as it was.
    private func with<T>(bones: Bool, _ body: () throws -> T) rethrows -> T {
        let old = CanvasSettings.shared.showsBones
        defer { CanvasSettings.shared.showsBones = old }
        CanvasSettings.shared.showsBones = bones
        return try body()
    }

    private func overlay(_ mode: EditorMode) -> SceneOverlay {
        editor.mode = mode
        return editor.sceneFrame(camera: editor.camera, colors: CanvasColors(.current), size: size, isPreview: false).overlay
    }

    private func touch(_ place: SIMD3<Float>) throws -> CanvasTouch {
        CanvasTouch(location: try #require(editor.camera.project(place, in: size)), size: size, camera: editor.camera)
    }

    @Test(arguments: [EditorMode.rig, .animate]) func hiddenBonesAreNotDrawn(mode: EditorMode) {
        func dots() -> Int { let overlay = overlay(mode); return overlay.points.count + overlay.topPoints.count }
        let shown = with(bones: true, dots), hidden = with(bones: false, dots)
        #expect(shown > 10 && hidden == 0)
    }

    /// With several objects, the one that gets the bones has a line around it. As soon as it has some, they show which one it is.
    @Test func anOutlineShowsWhoGetsTheBones() throws {
        let editor = Editor(document: ProjectDocument(project: Look.cube())), first = editor.project.activeObjectID, sheet = editor.project.sheets[0].id
        func outline(_ editor: Editor) -> [SIMD3<Float>] {
            let frame = editor.sceneFrame(camera: editor.camera, colors: CanvasColors(.current), size: size, isPreview: false)
            return frame.overlay.lines.filter { $0.color == frame.colors.selection }.map(\.start)
        }
        // Alone, it can only be this one.
        editor.mode = .rig
        #expect(outline(editor).isEmpty)
        editor.mode = .model
        editor.inOneStep { editor.addObject() }
        editor.inOneStep { editor.changeMesh { $0.addBlock(at: SIMD3(4, 0, 0), size: 1, uv: { _ in Look.tile(1, 2) }, sheet: sheet) } }
        let second = editor.project.activeObjectID
        editor.mode = .rig
        #expect(first != second && !outline(editor).isEmpty && outline(editor).allSatisfy { $0.x > 3.9 })
        editor.activate(first)
        #expect(!outline(editor).isEmpty && outline(editor).allSatisfy { $0.x < 1 })
        editor.inOneStep { editor.change { $0.replaceSkeleton(with: Skeleton(bones: [Bone(id: 0, name: "Bone", head: .zero, tail: SIMD3(0, 1, 0))])) } }
        #expect(outline(editor).isEmpty)
    }

    @Test func aTapOnTheModelStillChoosesAPartToPose() throws {
        editor.mode = .animate
        let animation = editor.animation!
        try with(bones: false) {
            // In the middle of the body, where nothing but the model is.
            animation.tap(try touch(SIMD3(0, 1.05, 0)))
            guard case .bone = animation.selection else { return #expect(Bool(false), "nothing chosen") }
            #expect(animation.gizmo != nil)
            // Beside the model there is nothing to mean.
            animation.tap(try touch(SIMD3(3, 1, 0)))
            #expect(animation.selection == nil)
        }
    }

    @Test func hiddenBonesCannotBeDragged() throws {
        editor.mode = .rig
        let rigging = editor.rigging!
        rigging.tool = .select
        let joint = try #require(editor.project.skeleton.bones.first { $0.name.contains("Hand") || $0.name.contains("Arm") }).tail
        #expect(try with(bones: true) { rigging.pick(try touch(joint)) } != nil)
        try with(bones: false) {
            #expect(rigging.pick(try touch(joint)) == nil)
            #expect(rigging.canGrab(try touch(joint)) == false && rigging.gizmo == nil)
            // The tile under the finger still tells which bone is meant.
            rigging.tap(try touch(SIMD3(0, 1.05, 0)))
            #expect(rigging.selection != nil)
        }
    }

    @Test func addingBonesShowsThem() {
        with(bones: false) {
            editor.mode = .rig
            editor.rigging.tool = .add
            #expect(CanvasSettings.shared.showsBones)
        }
    }

    @Test func theSymbolExists() { #expect(UIImage(systemName: "point.3.connected.trianglepath.dotted") != nil) }
}
