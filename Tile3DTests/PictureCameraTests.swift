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

    /// Something long fits from every side, also when somebody looks at its end. It fills the picture, so the camera is not too far away either.
    @Test(arguments: [1, 16.0 / 9, 9.0 / 16] as [CGFloat], [SIMD3(13, 3, 4), SIMD3(40, 2, 3), SIMD3(2, 30, 2), SIMD3(1, 1, 1)] as [SIMD3<Float>]) func somethingLongFitsFromEverySide(aspect: CGFloat, body: SIMD3<Float>) {
        let corners = (0..<8).map { (SIMD3<Float>(Float($0 & 1), Float($0 >> 1 & 1), Float($0 >> 2)) - 0.5) * body }
        let size = CGSize(width: 600 * aspect, height: 600), area = CGRect(origin: .zero, size: size)
        for step in 0..<96 {
            var camera = PictureCamera.first
            (camera.yaw, camera.pitch, camera.isOrthographic) = (Float(step) / 24 * 2 * .pi, [0, 0.45, 1.2, -0.4][step / 24], step % 5 == 0)
            camera.fit(corners, around: .zero, aspect: aspect)
            let view = camera.view(in: area, of: size), places = corners.compactMap { view.project($0, in: size) }
            let left = places.map(\.x).min() ?? 0, right = places.map(\.x).max() ?? 0, top = places.map(\.y).min() ?? 0, bottom = places.map(\.y).max() ?? 0
            let share = max((right - left) / size.width, (bottom - top) / size.height)
            #expect(places.count == 8 && abs(share - 0.8) < 0.01, "yaw \(camera.yaw), pitch \(camera.pitch): \(places.count) corners, \(share)")
            #expect(abs((left + right) / 2 - area.midX) < 3 && abs((top + bottom) / 2 - area.midY) < 3)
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
        #expect(camera.pitch < .pi / 2 && camera.distance == OrbitCamera.distanceRange.upperBound && camera.width == PictureCamera.usualWidth && camera.isFitted && camera.isVisible)
    }

    /// Projects from before say of nearly every camera that it is hidden, and where nobody has turned it, it stands right in front of the canvas.
    @Test func oldCamerasGetTheNewStart() throws {
        func read(_ camera: [String: Any]) throws -> PictureCamera { try JSONDecoder().decode(PictureCamera.self, from: JSONSerialization.data(withJSONObject: camera)) }
        var old: [String: Any] = ["target": [0, 1, 0], "yaw": 0.6, "pitch": 0.5, "distance": 7.4, "width": 0.525, "isOrthographic": false, "isFitted": true, "isVisible": false]
        var camera = try read(old)
        #expect(camera.isVisible && camera.isFitted && camera.yaw == PictureCamera.first.yaw && camera.pitch == PictureCamera.first.pitch)
        // Somebody has turned this one, and somebody else has placed the next one.
        old["yaw"] = 1.2
        camera = try read(old)
        #expect(camera.isVisible && camera.yaw == 1.2 && camera.pitch == 0.5)
        (old["yaw"], old["isFitted"]) = (0.6, false)
        camera = try read(old)
        #expect(camera.yaw == 0.6 && camera.distance == 7.4 && camera.width == 0.525)
        // Whoever hides it now does not want to see it the next time either.
        camera.isVisible = false
        #expect(try JSONDecoder().decode(PictureCamera.self, from: JSONEncoder().encode(camera)) == camera)
        camera.isVisible = true
        #expect(try JSONDecoder().decode(PictureCamera.self, from: JSONEncoder().encode(camera)) == camera)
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

    /// The marks that the canvas shows, apart from the camera in hand.
    private func surfaces(_ editor: Editor, _ view: OrbitCamera? = nil) -> [SolidVertex] {
        editor.sceneFrame(camera: view ?? editor.camera, colors: CanvasColors(.current), size: Self.size, isPreview: false).overlay.solids
    }

    /// A new project shows it right beside the cube. It takes a good picture from there, and is not in front of anything.
    @Test func everyProjectStartsWithItBesideTheCube() throws {
        let editor = editor(Project.starter().withFirstCube()), camera = editor.pictureCamera!
        editor.references.layout.area = CGRect(x: 82, y: 94, width: 830, height: 720)
        editor.panels = [CGRect(x: 922, y: 94, width: 272, height: 193)]
        #expect(editor.project.camera == nil && camera.isVisible && !surfaces(editor).isEmpty)
        let shown = editor.export.camera, corners = [-1, 1].flatMap { x in [0, 2].flatMap { y in [-1, 1].map { SIMD3(Float(x), Float(y), Float($0)) } } }
        #expect(simd_distance(shown.place, SIMD3(0, 1, 0)) < 4.5)
        let mark = try #require(editor.camera.project(shown.place, in: Self.size)), points = corners.map { editor.camera.project($0, in: Self.size)! }
        let left = points.map(\.x).min()!
        #expect(mark.x < left - 30 && mark.x > left - 90 && mark.y > 300 && mark.y < 600, "\(mark), the cube begins at \(left)")
        // All of the cube is in the picture, and three of its sides are.
        let square = CGSize(width: 100, height: 100), view = shown.view(in: CGRect(origin: .zero, size: square), of: square)
        for corner in corners { #expect(CGRect(x: 8, y: 8, width: 84, height: 84).contains(try #require(view.project(corner, in: square)))) }
        #expect(shown.place.x > 1.05 && shown.place.y > 2.4 && shown.place.z > 1.2)

        // A tap takes it in hand, and nothing has to move for that.
        let before = editor.camera
        #expect(!camera.takes(CanvasTouch(location: CGPoint(x: mark.x - 60, y: mark.y), size: Self.size, camera: editor.camera)))
        #expect(camera.takes(CanvasTouch(location: mark, size: Self.size, camera: editor.camera)))
        #expect(camera.adjusted != nil && editor.settledCamera == before)
    }

    @Test func itIsThereUntilSomebodyHidesIt() {
        let editor = editor(), camera = editor.pictureCamera!, touch = { CanvasTouch(location: editor.camera.project(editor.export.camera.place, in: Self.size)!, size: Self.size, camera: editor.camera) }
        #expect(SceneExtras.count(in: editor) == 1 && camera.isVisible && camera.adjusted == nil && !surfaces(editor).isEmpty)
        camera.toggle()
        #expect(!camera.isVisible && surfaces(editor).isEmpty && !camera.takes(touch()) && !editor.canUndo)
        // It can be taken in hand all the same, and Delete does nothing to it, and nothing to the model meanwhile.
        editor.modeling.select(objects: [editor.project.activeObjectID])
        camera.adjust()
        editor.deleteSelection()
        #expect(camera.adjusted != nil && !editor.project.activeObject.isEmpty && !camera.isVisible)
        _ = camera.putAway()
        camera.toggle()
        #expect(camera.isVisible && !surfaces(editor).isEmpty)
        // Its mark only shows where models are built, but its row is in Export as well.
        editor.mode = .export
        #expect(SceneExtras.count(in: editor) == 1 && surfaces(editor).isEmpty && !camera.takes(touch()))
    }

    /// Like any other thing, it can be behind the model, and nobody wants to hit it there.
    @Test func theModelCoversIt() throws {
        let editor = editor(Project.starter().withFirstCube()), camera = editor.pictureCamera!, place = editor.export.camera.place
        func takes(from yaw: Float, _ pitch: Float = 0.3) -> Bool {
            let view = OrbitCamera(target: SIMD3(0, 1, 0), yaw: yaw, pitch: pitch, distance: 12)
            return camera.takes(CanvasTouch(location: view.project(place, in: Self.size)!, size: Self.size, camera: view))
        }
        let first = PictureCamera.first
        #expect(!takes(from: first.yaw + .pi, -first.pitch))
        #expect(takes(from: first.yaw + .pi / 2) && camera.putAway())
        // In front of the model, there is less of it to see.
        func strength(_ view: OrbitCamera) -> Float { surfaces(editor, view).map(\.color.w).max() ?? 0 }
        var behind = OrbitCamera(target: SIMD3(0, 1, 0), yaw: first.yaw, pitch: first.pitch, distance: 12)
        #expect(strength(behind) < 0.4)
        behind.yaw += 0.6
        #expect(strength(behind) > 0.8)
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

    // MARK: In Export

    /// Two fingers do everything but turn the view, and whatever is between them stays there.
    @Test(arguments: [false, true]) func thePictureFollowsTheFingers(isOrthographic: Bool) throws {
        var view = PictureCamera(target: SIMD3(0.3, 1, -0.2), yaw: 0.7, pitch: 0.4, distance: 6, isOrthographic: isOrthographic).view(in: Self.frame, of: Self.size)
        let finger = CGPoint(x: 300, y: 520), ray = view.ray(through: finger, in: Self.size)
        let place = ray.point(at: try #require(ray.distance(toPlaneAt: view.target, normal: view.back)))
        view.slide(by: CGPoint(x: 40, y: -70), in: Self.size)
        view.zoom(by: 1.6, around: CGPoint(x: 340, y: 450), in: Self.size)
        var now = try #require(view.project(place, in: Self.size))
        #expect(hypot(now.x - 340, now.y - 450) < 0.1 && abs(view.distance - 6 / 1.6) < 1e-4)
        // Nothing gets closer than the closest place, and even then it stays between the fingers.
        view.zoom(by: 1000, around: now, in: Self.size)
        now = try #require(view.project(place, in: Self.size))
        #expect(hypot(now.x - 340, now.y - 450) < 0.5 && view.distance == OrbitCamera.distanceRange.lowerBound)
    }

    /// In Export the camera can be taken in hand as well. The canvas shows the scene then, and afterwards the picture that comes out of it.
    @Test func peopleStepOutOfThePicture() async throws {
        let editor = editor(), camera = editor.pictureCamera!, export = editor.export!, modeling = editor.camera
        editor.references.layout.area = CGRect(x: 20, y: 94, width: 830, height: 720)
        try await open(editor)
        #expect(export.isFraming && export.slidesUpright && export.slidesWithTwoFingers)
        let inside = editor.camera
        camera.adjust()
        #expect(!export.isFraming && !export.slidesUpright)
        try await settle(editor)
        #expect(editor.sceneFrame(camera: editor.camera, colors: CanvasColors(.current), size: Self.size, isPreview: false).picture == nil)
        // The frame may still move on its way out. That is of no interest anymore.
        export.place(CGRect(x: 0, y: 0, width: 300, height: 300), in: Self.size)
        #expect(!export.isFraming && editor.settledCamera.wideness == 1)
        let start = try #require(editor.project.camera)
        editor.inOneStep { editor.change(.camera) { $0.camera?.look(at: start.target, from: start.place + SIMD3(1, 0.5, 0)) } }
        #expect(camera.putAway() && export.isFraming)
        try await open(editor)
        let moved = try #require(editor.project.camera), seen = PictureCamera(editor.camera, area: Self.frame, in: Self.size)
        #expect(simd_distance(seen.place, moved.place) < 1e-3 && simd_distance(seen.place, start.place) > 0.9 && editor.camera != inside && !export.isFitted)
        // Building goes on where it was.
        editor.mode = .model
        try await settle(editor)
        #expect(editor.camera.hasSamePlace(as: modeling))
    }

    @Test func aTabShowsWhatItMakes() async throws {
        let editor = editor(), camera = editor.pictureCamera!, export = editor.export!
        try await open(editor)
        for kind in [ExportKind.video, .sprites, .picture, .model, .picture] {
            camera.adjust()
            #expect(camera.isHeld && !export.isFraming)
            export.kind = kind
            #expect(!camera.isHeld && export.isFraming == (export.tab == .render))
        }
        // The same goes for whoever comes to Export with the camera in hand, or leaves with it.
        editor.mode = .model
        camera.adjust()
        editor.mode = .export
        #expect(export.isFraming)
        camera.adjust()
        editor.mode = .model
        #expect(!camera.isHeld)
    }

    /// Whoever looks for the camera does not lose the view for building.
    @Test func theViewComesBackAfterwards() async throws {
        let editor = editor(), camera = editor.pictureCamera!
        editor.remember(PictureCamera(target: SIMD3(0, 0.5, 0), yaw: editor.camera.yaw, pitch: editor.camera.pitch, distance: 30, isFitted: false))
        let start = editor.camera
        camera.adjust()
        #expect(!editor.settledCamera.hasSamePlace(as: start) && camera.putAway() && editor.settledCamera.hasSamePlace(as: start))
        try await settle(editor)
        camera.adjust()
        try await settle(editor)
        #expect(camera.putAway() && editor.settledCamera.hasSamePlace(as: start))
        try await settle(editor)
        // It stays with those who have looked around meanwhile, and with those who want a picture of exactly this.
        for change in [{ editor.camera.yaw += 0.2 }, { editor.inOneStep { camera.takeView() } }] {
            editor.remember(PictureCamera(target: SIMD3(0, 0.5, 0), yaw: editor.camera.yaw, pitch: editor.camera.pitch, distance: 30, isFitted: false))
            camera.adjust()
            try await settle(editor)
            change()
            let now = editor.camera
            #expect(camera.putAway() && editor.settledCamera.hasSamePlace(as: now))
        }
    }

    /// A file that is written while the camera is in hand has the picture of the camera, and not the one of the canvas.
    @Test func aPictureFromOutsideIsTheSame() async throws {
        let editor = editor(), export = editor.export!
        export.render.pictureSide = 256
        editor.remember(PictureCamera(target: SIMD3(0, 0.6, 0), yaw: 0.8, pitch: 0.3, distance: 4.5, isFitted: false))
        try await open(editor, CGRect(x: 60, y: 100, width: 640, height: 640 / export.aspect))
        var pictures: [PixelImage] = []
        for isOutside in [false, true] {
            if isOutside { editor.pictureCamera.adjust() }
            try await settle(editor)
            export.start(named: "Picture")
            for _ in 0..<500 where export.isWorking { try await Task.sleep(for: .milliseconds(10)) }
            let file = try #require(export.sharedFile), image = try #require(UIImage(data: Data(contentsOf: file.url))?.cgImage)
            pictures.append(PixelImage(image))
        }
        #expect(pictures[0].width == pictures[1].width && pictures[0].width == 256)
        let different = zip(pictures[0].pixels, pictures[1].pixels).count { a, b in abs(Int(a.r) - Int(b.r)) + abs(Int(a.g) - Int(b.g)) + abs(Int(a.b) - Int(b.b)) > 24 }
        #expect(different < pictures[0].pixels.count / 100, "\(different)")
    }

    /// The canvas asks for the camera in every image, and a finger that is still drawing does not move it.
    @Test func itStandsStillWhileSomebodyDraws() {
        let editor = editor(), start = editor.export.camera
        editor.beginChange()
        editor.change { $0.layers[0].mesh.addBlock(at: SIMD3(6, 0, 0), size: 1, uv: { _ in Look.tile(1, 2) }, sheet: $0.sheets[0].id) }
        #expect(editor.export.camera == start)
        editor.endChange()
        let after = editor.export.camera
        #expect(after.distance > start.distance * 1.5 && after.yaw == start.yaw)
        editor.undo()
        #expect(editor.export.camera == start)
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
