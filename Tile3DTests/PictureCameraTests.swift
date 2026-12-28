import CoreGraphics
import Foundation
import simd
import Testing
import UIKit
@testable import Tile3D

/// The camera that takes pictures: saved with the project, and something in the scene that people can move.
@MainActor @Suite(.serialized) struct PictureCameraTests {
    private static var editors: [Editor] = []
    private nonisolated static let size = CGSize(width: 1210, height: 834), frame = CGRect(x: 60, y: 100, width: 640, height: 640)

    private func editor(_ project: Project? = nil) -> Editor {
        let editor = Editor(document: ProjectDocument(project: project ?? Look.cube()))
        Self.editors.append(editor)
        editor.canvasFrame = CGRect(origin: .zero, size: Self.size)
        editor.export.render = RenderSettings()
        return editor
    }

    /// Goes to Export the way people do, and waits until the view has arrived.
    private func open(_ editor: Editor, _ area: CGRect = frame, _ size: CGSize = size) async throws {
        editor.export.kind = .picture
        editor.mode = .export
        editor.export.place(area, in: size)
        try await settle(editor)
    }

    private func settle(_ editor: Editor) async throws {
        for _ in 0..<100 where editor.camera != editor.settledCamera { try await Task.sleep(for: .milliseconds(20)) }
        try await Task.sleep(for: .milliseconds(400))
        #expect(editor.camera == editor.settledCamera)
    }

    /// Where some places of the scene are in the picture, from -1 to 1 along its shorter side.
    private func places(_ camera: OrbitCamera, _ area: CGRect, _ size: CGSize) -> [SIMD2<Float>] {
        let corners: [SIMD3<Float>] = [SIMD3(0.5, 1, 0.5), SIMD3(-0.5, 0, 0.5), SIMD3(0.5, 0, -0.5), SIMD3(0, 3, 0)]
        return corners.map { place in
            let point = camera.project(place, in: size)!, unit = min(area.width, area.height) / 2
            return SIMD2(Float((point.x - area.midX) / unit), Float((point.y - area.midY) / unit))
        }
    }

    private func areEqual(_ a: [SIMD2<Float>], _ b: [SIMD2<Float>], within limit: Float = 2e-3) -> Bool { zip(a, b).allSatisfy { simd_distance($0, $1) < limit } }

    // MARK: The same picture

    @Test(arguments: [false, true]) func everyCanvasShowsTheSamePicture(isOrthographic: Bool) {
        var camera = OrbitCamera(target: SIMD3(0.2, 0.6, -0.1), yaw: 0.9, pitch: 0.35, distance: 7, isOrthographic: isOrthographic)
        camera.offset = SIMD2(Float(Self.frame.midX / Self.size.width) * 2 - 1, 1 - Float(Self.frame.midY / Self.size.height) * 2)
        let kept = PictureCamera(camera, area: Self.frame, in: Self.size), before = places(camera, Self.frame, Self.size)
        let same = kept.view(in: Self.frame, of: Self.size)
        #expect(abs(same.wideness - 1) < 1e-4 && simd_distance(same.offset, camera.offset) < 1e-5 && areEqual(before, places(same, Self.frame, Self.size)))
        // On a smaller iPad, held upright, and all by itself in a corner.
        for (area, size) in [(CGRect(x: 20, y: 300, width: 400, height: 400), CGSize(width: 744, height: 1133)), (CGRect(x: 0, y: 0, width: 200, height: 200), CGSize(width: 200, height: 200))] {
            let other = kept.view(in: area, of: size)
            #expect(areEqual(before, places(other, area, size)) && simd_distance(other.position, camera.position) < 1e-4)
            #expect(PictureCamera(other, area: area, in: size).isClose(to: kept))
        }
    }

    @Test func itGoesOnLookingAtTheSamePlace() {
        var camera = PictureCamera(target: SIMD3(1, 1, 0), yaw: 0.3, pitch: 0.2, distance: 5)
        let start = camera.place
        camera.look(at: camera.target, from: start + SIMD3(2, 1, 0))
        #expect(simd_distance(camera.place, start + SIMD3(2, 1, 0)) < 1e-4 && camera.target == SIMD3(1, 1, 0) && !camera.isFitted)
        let place = camera.place
        camera.look(at: SIMD3(0, 0, 0), from: place)
        #expect(simd_distance(camera.place, place) < 1e-4 && camera.target == .zero)
        // Right above, it does not turn around itself.
        let yaw = camera.yaw
        camera.look(at: .zero, from: SIMD3(0, 6, 0))
        #expect(camera.yaw == yaw && camera.pitch < .pi / 2 && abs(camera.distance - 6) < 1e-4)
        camera.look(at: .zero, from: .zero)
        #expect(abs(camera.distance - 6) < 1e-4)
    }

    // MARK: Saving

    @Test func exportComesBackToTheChosenView() async throws {
        let editor = editor(), modeling = editor.camera
        #expect(editor.project.camera == nil)
        try await open(editor)
        #expect(editor.export.isFitted)
        editor.camera.yaw += 0.6
        editor.camera.distance *= 0.7
        editor.camera.target.y += 0.2
        let chosen = editor.camera, picture = places(chosen, Self.frame, Self.size)
        #expect(!editor.export.isFitted)
        editor.mode = .model
        try await settle(editor)
        #expect(editor.camera == modeling && editor.project.camera?.isFitted == false && !editor.canUndo)

        // It is a part of the file, and another window has its own frame for it.
        let saved = try ProjectPackage.read(ProjectPackage.write(editor.project)), area = CGRect(x: 30, y: 200, width: 500, height: 500), size = CGSize(width: 820, height: 1180)
        #expect(saved.camera == editor.project.camera)
        let other = self.editor(saved)
        other.canvasFrame.size = size
        try await open(other, area, size)
        #expect(areEqual(picture, places(other.camera, area, size)) && !other.export.isFitted)
        // A frame of another shape shows the same as well.
        let wide = CGRect(x: 30, y: 200, width: 700, height: 400)
        other.export.place(wide, in: size)
        try await settle(other)
        #expect(areEqual(picture, places(other.camera, wide, size)))
    }

    /// As long as nobody has chosen how close it is, everything stays in the picture.
    @Test func aFittedCameraFollowsTheModel() async throws {
        let editor = editor()
        try await open(editor)
        editor.camera.yaw = 1.1
        await editor.export.keepFitted()
        try await settle(editor)
        editor.mode = .model
        try await settle(editor)
        let before = try #require(editor.project.camera)
        #expect(before.isFitted && abs(before.yaw - 1.1) < 1e-3)
        editor.inOneStep { editor.transformObjects([editor.project.activeObjectID], by: simd_float4x4(scale: SIMD3(repeating: 4))) }
        #expect(editor.export.camera.distance > before.distance * 3)
        try await open(editor)
        #expect(editor.export.isFitted && abs(editor.camera.yaw - 1.1) < 1e-3 && editor.camera.distance > before.distance * 3)
    }

    @Test func damagedCamerasAreNoReasonToLoseAProject() throws {
        var project = Look.cube()
        project.camera = PictureCamera(target: .zero, yaw: 1, pitch: 0.4, distance: 6)
        let data = try JSONEncoder().encode(project)
        var object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        object["camera"] = ["target": "nowhere"]
        #expect(try JSONDecoder().decode(Project.self, from: JSONSerialization.data(withJSONObject: object)).camera == nil)
        object["camera"] = ["target": [0, 1, 0], "yaw": 1, "pitch": 9, "distance": 1e9, "width": 0]
        let camera = try #require(JSONDecoder().decode(Project.self, from: JSONSerialization.data(withJSONObject: object)).camera)
        #expect(camera.pitch < .pi / 2 && camera.distance == OrbitCamera.distanceRange.upperBound && camera.width == PictureCamera.usualWidth && camera.isFitted && !camera.isVisible)
    }

    // MARK: Undo

    /// Nobody wants to lose a view because they take back something else.
    @Test func undoOnlyMovesACameraThatWasMoved() throws {
        let editor = editor()
        editor.remember(PictureCamera(target: .zero, yaw: 0.1, pitch: 0.3, distance: 5, isFitted: false))
        editor.inOneStep { editor.updateObject(editor.project.activeObjectID, .rename) { $0.name = "Box" } }
        let second = PictureCamera(target: .one, yaw: 2, pitch: 0.5, distance: 8, isFitted: false)
        editor.remember(second)
        editor.undo()
        #expect(editor.project.activeObject.name != "Box" && editor.project.camera == second)
        editor.redo()
        #expect(editor.project.activeObject.name == "Box" && editor.project.camera == second)

        // Dragging it in the scene is a step like any other.
        var moved = second
        moved.look(at: second.target, from: second.place + SIMD3(1, 0, 0))
        editor.inOneStep { editor.change(.camera) { $0.camera = moved } }
        editor.undo()
        #expect(editor.project.camera?.hasSamePlace(as: second) == true && editor.project.activeObject.name == "Box")
        editor.redo()
        #expect(editor.project.camera?.hasSamePlace(as: moved) == true)
        // The same after the project has been closed.
        let steps = try StoredSteps([ProjectMemory(second.project(editor.project), comparedTo: editor.project), ProjectMemory(editor.project, comparedTo: editor.project)])
        let read = try JSONDecoder().decode(StoredSteps.self, from: JSONEncoder().encode(steps)).memories
        var present = editor.project
        present.camera?.yaw = 0.77
        #expect(read[0].restored(from: present).camera == second && read[1].restored(from: present).camera?.yaw == 0.77)
    }

    // MARK: In the scene

    @Test func itIsAlwaysThereAndHiddenAtFirst() {
        let editor = editor(), camera = editor.pictureCamera!
        #expect(SceneExtras.count(in: editor) == 1 && !camera.isVisible && camera.adjusted == nil)
        var frame = editor.sceneFrame(camera: editor.camera, colors: CanvasColors(.current), size: Self.size, isPreview: false)
        let without = frame.overlay.topLines.count
        camera.toggle()
        frame = editor.sceneFrame(camera: editor.camera, colors: CanvasColors(.current), size: Self.size, isPreview: false)
        #expect(camera.isVisible && frame.overlay.topLines.count > without && !editor.canUndo)
        camera.toggle()
        #expect(!camera.isVisible)
        // Delete does nothing to it, and nothing to the model meanwhile.
        editor.modeling.select(objects: [editor.project.activeObjectID])
        camera.adjust()
        editor.deleteSelection()
        #expect(camera.adjusted != nil && !editor.project.activeObject.isEmpty)
        // People look through it in Export, so there it is no thing.
        editor.mode = .export
        #expect(SceneExtras.count(in: editor) == 0 && camera.adjusted == nil)
    }

    /// Wherever somebody stands, all of the camera can be reached and is large enough to work with.
    @Test(arguments: 0..<12) func nothingCoversTheArrows(turn: Int) throws {
        let editor = editor(), camera = editor.pictureCamera!
        editor.references.layout.area = CGRect(x: 82, y: 94, width: 830, height: 720)
        editor.panels = [CGRect(x: 922, y: 94, width: 272, height: 600)]
        camera.adjust()
        _ = camera.putAway()
        editor.camera.yaw = try #require(editor.project.camera).yaw + Float(turn) / 12 * 2 * .pi
        editor.camera.distance = 6
        camera.adjust()
        let mark = try #require(editor.project.camera), view = editor.settledCamera
        let place = try #require(view.project(mark.place, in: Self.size)), target = try #require(view.project(mark.target, in: Self.size))
        let preview = camera.previewFrame
        #expect(preview.width > 100 && !preview.insetBy(dx: -70, dy: 0).union(preview.offsetBy(dx: 0, dy: 100)).contains(place))
        #expect(CGRect(x: 160, y: 170, width: 700, height: 580).contains(place) && hypot(place.x - target.x, place.y - target.y) > 120, "\(place) \(target)")
    }

    @Test func itCanBeDraggedAndAimed() async throws {
        let editor = editor(), camera = editor.pictureCamera!
        camera.adjust()
        try await settle(editor)
        let start = try #require(editor.project.camera), target = start.target
        func touch(_ place: SIMD3<Float>, _ x: CGFloat = 0, _ y: CGFloat = 0) -> CanvasTouch {
            let point = editor.camera.project(place, in: Self.size)!
            return CanvasTouch(location: CGPoint(x: point.x + x, y: point.y + y), size: Self.size, camera: editor.camera)
        }
        // Both ends are in sight, wherever the view was before.
        for place in [start.place, target] { #expect(CGRect(origin: .zero, size: Self.size).contains(try #require(editor.camera.project(place, in: Self.size)))) }
        #expect(editor.canvasController === editor.modeling && camera.canGrab(touch(start.place)) && camera.canGrab(touch(target)))

        editor.inOneStep {
            camera.beginStroke(touch(start.place))
            camera.moveStroke(touch(start.place, 60, -40))
            camera.endStroke()
        }
        let moved = try #require(editor.project.camera)
        #expect(simd_distance(moved.place, start.place) > 0.1 && simd_distance(moved.target, target) < 1e-4 && !moved.isFitted)
        editor.inOneStep {
            camera.beginStroke(touch(moved.target))
            camera.moveStroke(touch(moved.target, 50, 10))
            camera.endStroke()
        }
        let aimed = try #require(editor.project.camera)
        #expect(simd_distance(aimed.target, target) > 0.05 && simd_distance(aimed.place, moved.place) < 1e-3)
        editor.undo()
        #expect(editor.project.camera?.hasSamePlace(as: moved) == true)
        editor.undo()
        #expect(editor.project.camera?.hasSamePlace(as: start) == true && !editor.canUndo)
        #expect(camera.putAway() && camera.adjusted == nil)
    }

    @Test func itTakesTheViewOfTheCanvas() async throws {
        let editor = editor(), camera = editor.pictureCamera!
        editor.camera = OrbitCamera(target: SIMD3(0, 0.5, 0), yaw: 1.3, pitch: 0.7, distance: 4)
        editor.inOneStep { camera.takeView() }
        let kept = try #require(editor.project.camera)
        #expect(simd_distance(kept.place, editor.camera.position) < 1e-3 && !kept.isFitted)
        editor.inOneStep { camera.fit() }
        #expect(editor.project.camera?.isFitted == true && editor.project.camera?.yaw == kept.yaw)
        camera.lookThrough()
        #expect(editor.mode == .export && editor.export.tab == .render)
    }

    /// What the small picture shows is what will be saved.
    @Test func thePreviewIsThePicture() async throws {
        let editor = editor(), renderer = try #require(Renderer.pictures)
        editor.export.render.isLit = true
        editor.remember(PictureCamera(target: SIMD3(0, 0.6, 0), yaw: 0.8, pitch: 0.3, distance: 4.5, isFitted: false))
        let side = CGSize(width: 220, height: 220 / editor.export.plan.aspect), small = editor.export.preview(in: side)
        let framed = try #require(small.picture)
        #expect(framed.area.size == side)
        func picture(_ frame: SceneFrame, _ style: PictureStyle) async throws -> PixelImage {
            Renderer.image(from: try await renderer.texture(of: frame, style: style, width: 220, height: Int(side.height.rounded())))
        }
        var alone = small
        alone.picture = nil
        let preview = try await picture(alone, framed.style)
        try await open(editor, CGRect(x: 60, y: 100, width: 640, height: 640 / editor.export.plan.aspect))
        var canvas = editor.sceneFrame(camera: editor.camera, colors: CanvasColors(.current), size: Self.size, isPreview: false)
        let shown = try #require(canvas.picture)
        canvas.window = SceneWindow(area: shown.area, in: Self.size)
        canvas.picture = nil
        let export = try await picture(canvas, shown.style)
        let different = zip(preview.pixels, export.pixels).count { a, b in abs(Int(a.r) - Int(b.r)) + abs(Int(a.g) - Int(b.g)) + abs(Int(a.b) - Int(b.b)) > 24 }
        #expect(different < preview.pixels.count / 100, "\(different)")
    }
}

private extension PictureCamera {
    /// A project that only differs in its camera.
    func project(_ other: Project) -> Project {
        var result = other
        result.camera = self
        return result
    }
}
