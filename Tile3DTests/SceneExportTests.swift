import Foundation
import simd
import Testing
import UIKit
@testable import Tile3D

/// Exporting a scene with several objects, as a whole, one by one, or only one of them.
@MainActor
struct SceneExportTests {
    /// Controllers do not keep their editor alive.
    private static var editors: [Editor] = []

    /// A walking hero, a dog that runs somewhere else, and an object that nobody has built yet.
    private func editor() -> Editor {
        var project = RigidPartTests.rigged(Body.grown, .person)
        func clip(_ motion: Motion, _ project: Project) -> Clip { motion.clip(named: "Move", skeleton: project.skeleton, meshes: project.layers.map(\.mesh))! }
        project.clips = [clip(.walk, project)]
        project.objects[0].name = "Hero"
        var animal = RigidPartTests.rigged(Body.dog(), .animal)
        animal.clips = [clip(.run, animal)]
        var dog = animal.activeObject.copied(named: "Dog: A/B")
        dog.transform(by: simd_float4x4(translation: SIMD3(4, 0, 0)))
        project.objects += [dog, .empty(named: "Nothing")]
        project.sheets += animal.sheets
        let editor = Editor(document: ProjectDocument(project: project))
        editor.mode = .export
        Self.editors.append(editor)
        return editor
    }

    private func files(_ editor: Editor, _ subject: ExportSubject) async throws -> [URL] {
        let export = editor.export!
        export.subject = subject
        export.start(named: "Village")
        while export.isWorking { try await Task.sleep(for: .milliseconds(5)) }
        #expect(export.editor.problem == nil)
        return try #require(export.sharedFile).urls
    }

    private func json(_ url: URL) throws -> [String: Any] {
        let data = try Data(contentsOf: url), length = Int(data[12]) + Int(data[13]) << 8 + Int(data[14]) << 16
        return try #require(JSONSerialization.jsonObject(with: data[20..<20 + length]) as? [String: Any])
    }

    private func names(_ list: String, in url: URL) throws -> [String] {
        try (json(url)[list] as? [[String: Any]] ?? []).map { $0["name"] as? String ?? "" }
    }

    @Test func aSceneIsOneFileOrOnePerObject() async throws {
        let editor = editor(), export = editor.export!
        export.destination = .godot
        #expect(export.hasChoice && export.objects.map(\.name) == ["Hero", "Dog: A/B"] && export.subject == .scene)
        let whole = try await files(editor, .scene)
        #expect(whole.map(\.lastPathComponent) == ["Village.glb"])
        #expect(try names("animations", in: whole[0]) == ["Hero Move", "Dog: A/B Move"])
        #expect(try names("skins", in: whole[0]) == ["Hero", "Dog: A/B"])

        let each = try await files(editor, .each)
        #expect(each.map(\.lastPathComponent) == ["Hero.glb", "Dog- A-B.glb"])
        for url in each { #expect(try names("animations", in: url) == ["Move"] && names("skins", in: url).count == 1) }
        #expect(try names("images", in: each[1]).count == 1)

        let dog = editor.project.objects[1].id
        let alone = try await files(editor, .object(dog))
        #expect(alone.map(\.lastPathComponent) == ["Dog- A-B.glb"])
        #expect(try names("animations", in: alone[0]) == ["Move"])
    }

    /// A house in a folder is one model with an origin of its own, and the scene stays the way it is.
    @Test func everyFolderIsAFile() async throws {
        var project = Project.starter()
        let sheet = project.sheets[0].id
        project.objects = ["Wall", "Roof", "Rock"].enumerated().map { number, name in
            var layer = ModelLayer(name: name)
            layer.mesh.addBlock(at: SIMD3(Float(number) * 2 + 4, 0, 0), size: 1, uv: { _ in [SIMD2(0, 16), SIMD2(16, 16), SIMD2(16, 0), .zero] }, sheet: sheet)
            return SceneObject(name: name, layers: [layer])
        }
        project.activeObjectID = project.objects[0].id
        let folder = project.addFolder(with: Set(project.objects.prefix(2).map(\.id)), named: "House"), editor = Editor(document: ProjectDocument(project: project)), before = editor.project
        editor.export.destination = .godot
        // The next export takes the files of the last one away.
        let each = try await files(editor, .each).map(\.lastPathComponent), folders = try await files(editor, .folders), nodes = try folders.map { try names("nodes", in: $0) }
        #expect(each == ["Wall.glb", "Roof.glb", "Rock.glb"] && folders.map(\.lastPathComponent) == ["House.glb", "Rock.glb"])
        #expect(nodes == [["Roof", "Wall"], ["Rock"]])
        let house = try await files(editor, .object(folder))
        #expect(try house.map(\.lastPathComponent) == ["House.glb"] && names("nodes", in: house[0]) == nodes[0])
        // It stands in the middle of its own file.
        #expect(editor.export.project.activeObject.origin == SIMD3(5.5, 0, 0.5))
        #expect(editor.project.hasSameOrder(as: before) && editor.project.folders.map(\.name) == ["House"])
    }

    @Test func theChoiceFollowsTheScene() {
        let editor = editor(), export = editor.export!, dog = editor.project.objects[1].id
        export.subject = .object(dog)
        #expect(export.clips.map(\.name) == ["Move"] && export.project.objects.map(\.id) == [dog])
        var frame = SceneFrame(project: editor.project, camera: editor.camera, plane: WorkPlane(), colors: CanvasColors(.current))
        export.decorate(&frame, size: CGSize(width: 800, height: 600))
        #expect(frame.project.objects.map(\.id) == [dog])
        // Someone hides the dog, so there is nothing left to choose.
        editor.updateObject(dog) { $0.isVisible = false }
        #expect(!export.hasChoice && export.subject == .scene && export.project.objects.count == 3)
        editor.updateObject(dog) { $0.isVisible = true }
        #expect(export.subject == .object(dog))
        // Pictures never come one per object.
        export.subject = .each
        #expect(export.subject == .each)
        export.kind = .picture
        #expect(export.subject == .scene)
    }

    // MARK: Pictures

    private static let size = CGSize(width: 1000, height: 700)
    private static let area = CGRect(x: 40, y: 90, width: 560, height: 560)

    /// Where the outermost corners of all tiles are on the canvas, for everyone in the picture.
    private func reach(_ editor: Editor, at shot: RenderPlan.Shot) -> CGRect {
        let export = editor.export!, plan = export.plan
        var frame = SceneFrame(project: export.project, camera: editor.camera, plane: WorkPlane(), colors: CanvasColors(.current))
        plan.apply(shot, to: &frame)
        var places: [CGPoint] = []
        for object in export.project.objects where object.isVisible {
            let clip = plan.clips[object.id], moment = shot.frames[object.id] ?? 0, pose: (TrackTarget) -> Pose = { clip?.pose(of: $0, at: moment) ?? .rest }
            let bones = Dictionary(uniqueKeysWithValues: zip(object.skeleton.bones.map { Int32($0.id) }, object.skeleton.skinMatrices { pose(.bone($0)) }))
            let layers = export.project.focusing(on: object.id).layerMatrices { pose(.layer($0)) }
            for layer in object.layers {
                let mesh = layer.mesh.takenApart().posed(bones, layer: layers[layer.id] ?? .identity)
                places += mesh.vertices.compactMap { frame.camera.project($0.position, in: Self.size) }
            }
        }
        let xs = places.map(\.x), ys = places.map(\.y)
        return CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
    }

    /// Arms that stretch out must not leave the picture, no matter who they belong to.
    @Test(arguments: [ExportKind.picture, .video, .sprites]) func everyoneFitsIntoThePicture(kind: ExportKind) async throws {
        let editor = editor(), export = editor.export!, hero = editor.project.objects[0].id
        editor.updateObject(hero) { object in
            // Both arms go up and to the sides, far beyond where they are at rest.
            var clip = Clip(name: "Reach", frameCount: 12)
            for (name, angle) in [("Upper Arm.L", Float(2)), ("Upper Arm.R", -2)] {
                let bone = object.skeleton.bones.first { $0.name == name }!.id
                clip.setPose(Pose(rotation: simd_quatf(angle: angle, axis: .forward)), of: .bone(bone), at: 6)
            }
            object.clips = [clip]
        }
        export.kind = kind
        export.choose(clip: editor.project.objects[0].clips[0].id)
        if kind == .picture { export.clipFrame = 6 }
        export.place(Self.area, in: Self.size)
        export.fitPicture()
        try await Task.sleep(for: .milliseconds(450))
        for subject in [ExportSubject.scene, .object(hero)] {
            export.subject = subject
            if kind == .picture { export.clipFrame = 6 }
            export.fitPicture()
            try await Task.sleep(for: .milliseconds(450))
            let plan = export.plan, count = plan.count, steps = Array(stride(from: 0, to: count, by: max(count / 12, 1)))
            let areas = steps.map { reach(editor, at: plan.shot($0)) }, all = areas.reduce(areas[0]) { $0.union($1) }
            #expect(Self.area.contains(all), "\(kind) \(subject)")
            // And it is not too small either.
            #expect(max(all.width / Self.area.width, all.height / Self.area.height) > 0.6, "\(kind) \(subject)")
        }
    }

    @Test func layersThatFollowOthersFitIntoThePicture() async throws {
        var project = Humanoid.project(isRigged: false)
        func id(_ name: String) -> UUID { project.layers.first { $0.name == name }!.id }
        project.setParent(ofLayer: id("Forearm.L"), to: id("Upper Arm.L"))
        var clip = Clip(name: "Reach", frameCount: 12)
        // A fist that flies off sideways, with the lower part of the arm in front.
        clip.setPose(Pose(translation: SIMD3(2, 0, 0), rotation: simd_quatf(angle: .pi / 2, axis: .forward)), of: .layer(id("Upper Arm.L")), at: 6)
        project.layers[project.layerIndex(id("Upper Arm.L"))!].pivot = project.naturalPivot(ofLayer: id("Upper Arm.L"), on: id("Spine"))
        project.clips = [clip]
        let editor = Editor(document: ProjectDocument(project: project)), export = editor.export!
        Self.editors.append(editor)
        editor.mode = .export
        export.kind = .picture
        export.choose(clip: clip.id)
        export.playsClip = false
        export.clipFrame = 6
        export.place(Self.area, in: Self.size)
        export.fitPicture()
        try await Task.sleep(for: .milliseconds(450))
        // The room around the model is a tenth of the picture, and nothing reaches into it.
        let reach = reach(editor, at: export.plan.still)
        #expect(Self.area.insetBy(dx: 50, dy: 50).contains(reach), "\(reach)")
    }

    @Test(arguments: [(1.0, 1.0), (0.5, 1.25), (2, 0.75), (1.37, 4)]) func everyoneIsBackAtTheStartWhenAVideoRepeats(speeds: (Double, Double)) {
        let editor = editor(), export = editor.export!, hero = editor.project.objects[0].id, dog = editor.project.objects[1].id
        editor.updateObject(hero) { $0.clips[0].speed = speeds.0 }
        editor.updateObject(dog) { $0.clips[0].speed = speeds.1 }
        export.kind = .video
        export.render = RenderSettings()
        export.choose(clip: editor.project.objects[0].clips[0].id)
        let plan = export.plan
        #expect(Set(plan.clips.keys) == [hero, dog] && plan.leader == hero)
        #expect(plan.shot(0).frames == [hero: 0, dog: 0] && plan.shot(plan.count).frames == plan.shot(0).frames)
        // The last step is as long as all the others.
        for (object, clip) in plan.clips {
            let steps = (0..<plan.count).map { plan.shot($0).frames[object]! }
            let first = steps[1] - steps[0], last = Double(clip.frameCount) - steps.last!
            #expect(abs(first - last) < 1e-6)
            // Nobody is much faster or slower than in Animate mode.
            #expect(abs(first / clip.rate * plan.framesPerSecond - 1) < 0.08, "\(first) of \(clip.name)")
        }
        #expect(Double(plan.count) / plan.framesPerSecond >= 3 && Double(plan.count) / plan.framesPerSecond <= 10.5)
    }

    @Test func aPictureShowsTheMomentOfAnimateMode() {
        let editor = editor(), export = editor.export!, animation = editor.animation!
        let dog = editor.project.objects[1].id
        editor.mode = .animate
        animation.setTime(18)
        editor.mode = .export
        export.prepare()
        let still = export.plan.still
        #expect(export.clipFrame == 18 && still.frames[editor.project.activeObjectID] == 18)
        let leg = TrackTarget.bone(editor.project.objects[1].skeleton.bones.last!.id), clip = editor.project.objects[1].clips[0]
        #expect(clip.pose(of: leg, at: still.frames[dog]!).matches(animation.otherPoses[dog]!(leg)))
        // Without animations everyone rests.
        export.choose(clip: nil)
        #expect(export.plan.still.frames.isEmpty && export.plan.clip == nil && export.movingObjects.count == 2)
        // The clip of somebody else can be chosen, and Animate mode shows the same one.
        editor.updateObject(dog) { $0.clips.append(Clip(name: "Sit")) }
        let sit = editor.project.objects[1].clips[1].id
        export.choose(clip: sit, of: dog)
        #expect(export.plan.clips[dog]?.name == "Sit" && export.plan.clips.count == 2 && animation.clip(of: editor.project.objects[1])?.id == sit)
    }

    @Test func aSpriteSheetOfOneCharacterShowsNobodyElse() async throws {
        let editor = editor(), export = editor.export!
        func colors(_ subject: ExportSubject) async throws -> Int {
            export.kind = .sprites
            export.render = RenderSettings()
            export.render.spriteSide = 64
            export.place(Self.area, in: Self.size)
            export.subject = subject
            try await Task.sleep(for: .milliseconds(450))
            export.start(named: "Test")
            while export.isWorking { try await Task.sleep(for: .milliseconds(5)) }
            let url = try #require(export.sharedFile).url, image = try #require(PixelImage(data: Data(contentsOf: url)))
            // The fur of the dog is brown, and nothing about the hero is.
            return image.pixels.count { $0.a == 255 && $0.r > $0.g && $0.g > $0.b && $0.r < 175 && $0.r > 60 }
        }
        let alone = try await colors(.object(editor.project.objects[0].id)), together = try await colors(.scene)
        #expect(alone < 20 && together > 300, "\(alone) and \(together)")
        #expect(export.sharedFile?.urls.count == 1)
    }
}
