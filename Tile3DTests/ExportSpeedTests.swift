import simd
import SwiftUI
import Testing
@testable import Tile3D

/// Pictures and the export page with a scene of many objects.
@MainActor @Suite(.serialized) struct ExportSpeedTests {
    private static let uv: [SIMD2<Float>] = [SIMD2(0, 16), SIMD2(16, 16), SIMD2(16, 0), .zero]
    private static var editors: [Editor] = []
    private static let size = CGSize(width: 1210, height: 834)

    /// Trees that are linked, and rocks that all have tiles of their own.
    private static func forest(_ count: Int) -> Project {
        var project = Project.starter()
        let sheet = project.sheets[0].id, tree = project.objects[0].id
        for y in 0..<20 { project.layers[0].mesh.addBlock(at: SIMD3(0, Float(y), 0), size: 1, uv: { _ in uv }, sheet: sheet) }
        for index in 1..<count {
            let place = simd_float4x4(translation: SIMD3(Float(index % 30) * 3, 0, Float(index / 30) * 3))
            if index % 2 == 0 {
                let copy = project.addLinkedCopy(of: tree, named: "Tree \(index)")!
                project.updateObject(copy) { $0.transform(by: place) }
            } else {
                var rock = SceneObject.empty(named: "Rock \(index)")
                for x in 0..<8 { rock.layers[0].mesh.addBlock(at: SIMD3(0, 0, Float(x) / 4), size: 1, uv: { _ in uv }, sheet: sheet) }
                rock.transform(by: place)
                project.objects.append(rock)
            }
        }
        return project
    }

    private func export(_ project: Project, _ kind: ExportKind) -> (editor: Editor, frame: () -> SceneFrame) {
        let editor = Editor(document: ProjectDocument(project: project))
        Self.editors.append(editor)
        editor.frameModel()
        editor.mode = .export
        editor.export.kind = kind
        if kind != .model { editor.export.place(CGRect(x: 100, y: 100, width: 600, height: 600), in: Self.size) }
        return (editor, { editor.sceneFrame(camera: editor.camera, colors: CanvasColors(.current), size: Self.size, isPreview: false) })
    }

    // MARK: The same picture

    /// The castle in pieces, in between things that lie on each other, let light through, shine, or are hidden.
    private static func village() -> Project {
        var project = Castle.project(), next: [SceneObject] = []
        for number in 0..<14 {
            var object = project.objects[0].copied(named: "House \(number)")
            object.transform(by: simd_float4x4(translation: SIMD3(Float(number % 4) * 7, 0, Float(number / 4) * 7), rotation: simd_quatf(angle: Float(number), axis: .up), scale: .one))
            object.isVisible = number != 5
            next.append(object)
        }
        project.objects += next
        return project
    }

    @Test(arguments: [false, true]) func joinedScenesLookTheSame(isNight: Bool) throws {
        var project = Self.village()
        if !isNight { for index in project.sheets.indices { project.sheets[index].glow = nil } }
        let joined = StillScene().joined(project, moving: []), renderer = try #require(Renderer.pictures)
        #expect(joined.objects.count < project.objects.count && joined.objects.contains { $0.id == joined.activeObjectID } && joined.sheets.map(\.id) == project.sheets.map(\.id))
        let bounds = try #require(project.sceneBounds), other = try #require(joined.sceneBounds)
        #expect(bounds.min == other.min && bounds.max == other.max)
        var camera = OrbitCamera(yaw: 0.6, pitch: 0.5)
        camera.frame(bounds)
        func picture(_ project: Project) throws -> PixelImage {
            var frame = Look.frame(project, camera)
            frame.night = isNight ? 1 : 0
            return try #require(renderer.picture(of: frame, width: 500, height: 400))
        }
        let one = try picture(project), two = try picture(joined)
        let steps = zip(one.pixels, two.pixels).map { a, b -> Int in
            let red = abs(Int(a.r) - Int(b.r)), green = abs(Int(a.g) - Int(b.g)), blue = abs(Int(a.b) - Int(b.b)), alpha = abs(Int(a.a) - Int(b.a))
            return max(red, green, blue, alpha)
        }
        print("JOINED night \(isNight): \(project.objects.count) objects in \(joined.objects.count), different \(steps.count { $0 > 0 }), by more than 3 \(steps.count { $0 > 3 }), most \(steps.max()!)")
        #expect(steps.count { $0 > 3 } < 20 && one.pixels.contains { $0.a > 0 })
    }

    /// Whatever moves or shines stays by itself, and all others keep their order around it.
    @Test func onlyWhatStandsStillIsJoined() throws {
        var project = Self.forest(40)
        let still = StillScene(), moving = project.objects[20].id
        let joined = still.joined(project, moving: [moving])
        #expect(joined.objects.count == 3 && joined.objects[1].id == moving && joined.objects[0].layers.count == 1)
        func tiles(_ project: Project) -> Int { project.objects.flatMap(\.layers).reduce(0) { $0 + $1.mesh.faces.count } }
        #expect(tiles(joined) == tiles(project))
        // Nothing is put together again as long as nothing changes.
        #expect(still.joined(project, moving: [moving]).objects.map(\.id) == joined.objects.map(\.id))
        project.objects[3].isVisible = false
        let less = still.joined(project, moving: [moving])
        #expect(less.objects[0].id != joined.objects[0].id && tiles(less) < tiles(joined))
        project.sheets[0].setGlow(255, of: PixelMask(PixelRect(x: 2, y: 2, width: 4, height: 4)))
        #expect(still.joined(project, moving: []).objects.count == 39)
        // A few objects are drawn as they are.
        let few = Self.forest(5)
        #expect(still.joined(few, moving: []).objects.map(\.id) == few.objects.map(\.id))
    }

    // MARK: Speed

    /// An image takes about as long as one of a few objects.
    @Test func manyObjectsDoNotHoldUpPictures() throws {
        let clock = ContinuousClock()
        for kind in [ExportKind.picture, .video, .sprites] {
            let (editor, frame) = export(Self.forest(600), kind)
            #expect(frame().project.objects.count == 1)
            var time = Duration.zero
            for round in 0..<8 {
                editor.camera.yaw += 0.01
                let start = clock.now, (_, commands) = try Look.encode(frame())
                if round > 1 { time += clock.now - start }
                commands.commit()
                commands.waitUntilCompleted()
            }
            print("EXPORT \(kind) of 600 objects: \(time / 6) for each image")
            #expect(time / 6 < .milliseconds(3))
        }
    }

    @Test func manyObjectsDoNotHoldUpThePanel() throws {
        let (editor, _) = export(Self.forest(600), .picture), scene = try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let host = UIHostingController(rootView: ExportView(editor: editor)), window = UIWindow(windowScene: scene)
        window.rootViewController = host
        window.isHidden = false
        host.view.layoutIfNeeded()
        let time = ContinuousClock().measure {
            for step in 0..<10 {
                editor.updateObject(editor.project.activeObjectID) { $0.origin.x = Float(step) / 1000 }
                host.view.setNeedsLayout()
                host.view.layoutIfNeeded()
            }
        }
        window.isHidden = true
        print("EXPORT panel beside 600 objects: \(time / 10) for each change")
        #expect(time / 10 < .milliseconds(12) && editor.export.objects.count > SubjectChoice.most)
    }
}
