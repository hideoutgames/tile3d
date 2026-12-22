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
        #expect(export.errorMessage == nil)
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
}
