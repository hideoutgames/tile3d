import SwiftUI
import Testing
import simd
import UIKit
@testable import Tile3D

/// Pictures of single views for looking at them closely. They only exist when TILE3D_PICTURES names a folder.
@MainActor
enum ViewPicture {
    nonisolated static var folder: String? { ProcessInfo.processInfo.environment["TILE3D_PICTURES"] }

    static func save(_ name: String, size: CGSize, style: UIUserInterfaceStyle = .light, wait: Duration = .milliseconds(900), _ view: some View) async throws {
        guard let folder, let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { return }
        let window = UIWindow(windowScene: scene)
        window.overrideUserInterfaceStyle = style
        window.frame = CGRect(origin: .zero, size: size)
        let host = UIHostingController(rootView: view.frame(width: size.width, height: size.height))
        host.safeAreaRegions = []
        host.view.backgroundColor = style == .dark ? UIColor(white: 0.16, alpha: 1) : UIColor(white: 0.97, alpha: 1)
        window.rootViewController = host
        window.isHidden = false
        try await Task.sleep(for: wait)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        let image = UIGraphicsImageRenderer(size: size, format: format).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
        window.isHidden = true
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        try image.pngData()?.write(to: URL(filePath: folder).appending(path: "\(name).png"))
    }
}

/// Takes other objects in hand while the list is on screen: the last one, and then the first one with its many layers.
private struct FollowingList: View {
    let editor: Editor

    var body: some View {
        LayersView(editor: editor).task {
            editor.activate(editor.project.objects.last!.id)
            try? await Task.sleep(for: .seconds(1))
            editor.activate(editor.project.objects[2].id)
        }
    }
}

@MainActor
@Suite(.serialized, .enabled(if: ViewPicture.folder != nil))
struct ViewPictures {
    /// Controllers do not keep their editor alive.
    private static var editors: [Editor] = []

    private func editor(_ project: Project) -> Editor {
        let editor = Editor(document: ProjectDocument(project: project))
        Self.editors.append(editor)
        return editor
    }

    private func figure() -> Editor {
        var project = Humanoid.project(isRigged: false)
        func id(_ name: String) -> UUID { project.layers.first { $0.name == name }!.id }
        for (child, parent) in [
            ("Forearm.L", "Upper Arm.L"), ("Forearm.R", "Upper Arm.R"), ("Upper Arm.L", "Spine"), ("Upper Arm.R", "Spine"), ("Head", "Spine"),
            ("Foot.L", "Shin.L"), ("Shin.L", "Thigh.L"), ("Foot.R", "Shin.R"), ("Shin.R", "Thigh.R")
        ] { project.setParent(ofLayer: id(child), to: id(parent)) }
        project.layers[project.layerIndex(id("Shin.R"))!].isVisible = false
        project.layers[project.layerIndex(id("Spine"))!].isLocked = true
        let editor = self.editor(project)
        editor.activeLayerID = id("Upper Arm.L")
        return editor
    }

    @Test func layers() async throws {
        try await ViewPicture.save("view-layers", size: CGSize(width: Metrics.panelWidth, height: 420), LayersView(editor: figure()))
        let editor = figure()
        editor.updateObject(editor.project.activeObjectID) { $0.name = "Hero" }
        for (name, project) in [("Guard Dog", Body.dog()), ("Bird", Body.bird), ("Treasure", Body.all.last!.project)] {
            var object = project.activeObject
            (object.id, object.name) = (UUID(), name)
            editor.change {
                $0.objects.append(object)
                $0.sheets += project.sheets
            }
        }
        editor.updateObject(editor.project.objects[2].id) { $0.isVisible = false }
        try await ViewPicture.save("view-scene", size: CGSize(width: Metrics.panelWidth, height: 560), wait: .seconds(2), LayersView(editor: editor))
        editor.activate(editor.project.objects[1].id)
        for _ in 0..<3 { editor.duplicateObject(editor.project.activeObjectID) }
        try await ViewPicture.save("view-scene-copies", size: CGSize(width: Metrics.panelWidth, height: 230), wait: .seconds(2), LayersView(editor: editor))
        try await ViewPicture.save("view-scene-follows", size: CGSize(width: Metrics.panelWidth, height: 230), wait: .seconds(3), FollowingList(editor: editor))
        try await ViewPicture.save("view-scene-dark", size: CGSize(width: Metrics.panelWidth, height: 300), style: .dark, wait: .seconds(2), LayersView(editor: editor))
    }

    @Test func export() async throws {
        var project = RigidPartTests.rigged(Body.grown, .person)
        project.objects[0].name = "Hero"
        project.clips = [Clip(name: "Walk")]
        var friend = project.activeObject.copied(named: "Friend")
        friend.transform(by: simd_float4x4(translation: SIMD3(2, 0, 0)))
        project.objects.append(friend)
        let editor = self.editor(project)
        editor.mode = .export
        try await ViewPicture.save("view-export", size: CGSize(width: 360, height: 560), ExportView(editor: editor).padding(14))
        editor.export.subject = .object(friend.id)
        editor.export.kind = .sprites
        try await ViewPicture.save("view-export-sprites", size: CGSize(width: 360, height: 660), style: .dark, ExportView(editor: editor).padding(14))
        editor.export.kind = .sheets
        try await ViewPicture.save("view-export-sheet", size: CGSize(width: 360, height: 230), ExportView(editor: editor).padding(14))
        editor.change { $0.sheets += [BuiltInSheet.stone, .sand].compactMap { $0.open() } }
        editor.export.toggle(editor.project.sheets[1])
        for (name, style) in [("light", UIUserInterfaceStyle.light), ("dark", .dark)] {
            try await ViewPicture.save("view-export-sheets-\(name)", size: CGSize(width: 360, height: 360), style: style, ExportView(editor: editor).padding(14))
        }
        editor.export.kind = .model
    }

    /// A project to open in the simulator, with two animated characters and a crate.
    @Test func scene() throws {
        func object(_ name: String, _ body: Project, _ kind: SkeletonKind, _ motions: [Motion], at place: SIMD3<Float>, turned degrees: Float, in project: inout Project) {
            var body = RigidPartTests.rigged(body, kind)
            let meshes = body.layers.map(\.mesh)
            body.clips = motions.compactMap { $0.clip(named: String(localized: $0.title), skeleton: body.skeleton, meshes: meshes) }
            var object = body.activeObject.copied(named: name)
            object.transform(by: simd_float4x4(translation: place, rotation: simd_quatf(angle: degrees * .pi / 180, axis: .up)))
            project.objects.append(object)
            project.sheets += body.sheets
        }
        var project = Project.starter()
        object("Hero", Body.grown, .person, [.walk, .wave], at: .zero, turned: 0, in: &project)
        object("Dog", Body.dog(), .animal, [.run, .idle], at: SIMD3(2.2, 0, 0.3), turned: 30, in: &project)
        object("Crate", Body.all.last!.project, .object, [], at: SIMD3(-1.6, 0, 0), turned: 0, in: &project)
        project.objects.removeFirst()
        project.sheets.removeFirst()
        project.activeObjectID = project.objects[0].id
        let url = URL(filePath: ViewPicture.folder!).appending(path: "Motion Scene.tile3d")
        try ProjectPackage.write(project).write(to: url, options: .atomic, originalContentsURL: nil)
    }

    /// The hero of the app, whose many small bones are the hardest case for everything on the canvas.
    @Test func hero() throws {
        let url = URL(filePath: ViewPicture.folder!).appending(path: "Motion Hero.tile3d")
        try ProjectPackage.write(try #require(StarterScene.hero.open())).write(to: url, options: .atomic, originalContentsURL: nil)
    }

    /// The canvas of Animate mode with everything that it can show.
    @Test func posing() async throws {
        let editor = self.editor(RigidPartTests.rigged(Body.grown, .person))
        editor.mode = .animate
        let animation = editor.animation!, size = CGSize(width: 520, height: 520)
        editor.camera.distance *= 0.75
        func picture(_ change: () -> Void) -> PixelImage? {
            change()
            var frame = SceneFrame(project: editor.project, camera: editor.camera, plane: WorkPlane(), colors: CanvasColors(UITraitCollection(userInterfaceStyle: .light)))
            animation.decorate(&frame, size: size)
            return Renderer.pictures?.picture(of: frame, width: 1040, height: 1040, background: RGBA(r: 237, g: 237, b: 237, a: 255))
        }
        func bone(_ name: String) -> TrackTarget { Humanoid.bone(name, in: editor.project) }
        animation.add(.walk)
        let pictures = [
            picture { animation.setTime(4) },
            picture { animation.select(bone("Forearm.L")) },
            picture { animation.showsGhosts = true },
            picture {
                animation.showClip(animation.clips[0].id)
                animation.select(bone("Spine"))
            }
        ]
        animation.showsGhosts = false
        try Body.save("view-posing", pictures, columns: 2)
    }

    @Test func gallery() async throws {
        let editor = self.editor(RigidPartTests.rigged(Body.grown, .person))
        editor.mode = .animate
        try await ViewPicture.save("view-gallery", size: CGSize(width: 410, height: 470), wait: .seconds(5), MotionGallery(animation: editor.animation) {})
        for (name, body, kind) in [("animal", Body.dog(), SkeletonKind.animal), ("bird", Body.bird, .bird)] {
            let editor = self.editor(RigidPartTests.rigged(body, kind))
            editor.mode = .animate
            try await ViewPicture.save("view-gallery-\(name)", size: CGSize(width: 540, height: 340), wait: .seconds(5), MotionGallery(animation: editor.animation) {})
        }
        // Somebody who looks the other way still shows the face.
        var turned = RigidPartTests.rigged(Body.armed(), .person)
        turned.updateObject(turned.activeObjectID) { $0.transform(by: simd_float4x4(simd_quatf(angle: 2.6, axis: .up))) }
        try await ViewPicture.save("view-gallery-turned", size: CGSize(width: 410, height: 470), wait: .seconds(5), MotionGallery(animation: self.editor(turned).animation) {})
        let plain = self.editor(Body.grown)
        try await ViewPicture.save("view-gallery-start", size: CGSize(width: 440, height: 190), MotionGallery(animation: plain.animation) {})
    }

    @Test func timeline() async throws {
        let editor = self.editor(RigidPartTests.rigged(Body.grown, .person))
        editor.mode = .animate
        let animation = editor.animation!
        animation.add(.walk)
        animation.setTime(6)
        animation.isExpanded = true
        animation.select(Humanoid.bone("Thigh.L", in: editor.project))
        animation.selectKeys(animation.shownClip.allKeys.filter { $0.target == animation.selection && $0.frame > 2 && $0.frame < 20 })
        animation.setSelectedEasing(.overshoot)
        try await ViewPicture.save("view-timeline", size: CGSize(width: 1178, height: 284), TimelinePanel(animation: animation))
        try await ViewPicture.save("view-timeline-narrow", size: CGSize(width: 712, height: 284), style: .dark, TimelinePanel(animation: animation))
    }
}
