import Foundation
import simd
import Testing
@testable import Tile3D

/// Groups in files become folders, for objects and for layers.
struct ImportFolderTests {
    typealias Format = ImportRoundTripTests.Format

    /// A layer with a single block.
    private func block(_ name: String, _ x: Float, in project: Project) -> ModelLayer {
        var layer = ModelLayer(name: name)
        layer.mesh.addBlock(at: SIMD3(x, 0, 0), size: 1, uv: { _ in [SIMD2(0, 16), SIMD2(16, 16), SIMD2(16, 0), .zero] }, sheet: project.sheets[0].id)
        return layer
    }

    /// Every layer the way the list shows it, the topmost first.
    private func rows(_ project: Project) -> [String] { project.layerTree.map { String(repeating: "- ", count: $0.depth) + $0.layer.name + ($0.layer.isFolder ? ":" : "") } }

    private func rows(_ items: [Project.SceneItem], in project: Project, _ depth: Int = 0) -> [String] {
        items.flatMap { item -> [String] in
            let start = String(repeating: "- ", count: depth)
            guard let children = item.children else { return [start + project.objects.first { $0.id == item.id }!.name] }
            return ["\(start)\(project.folder(item.id)!.name):"] + rows(children, in: project, depth + 1)
        }
    }

    // MARK: From here

    @Test(arguments: Format.allCases) func objectsComeBackInTheirFolders(format: Format) async throws {
        var project = Project.starter()
        project.objects = ["House", "Tree", "Bush", "Pond", "Fence"].enumerated().map { index, name in
            var object = SceneObject(name: name, layers: [block("\(name) Tiles", Float(index) * 2, in: project)])
            object.origin = SIMD3(Float(index) * 2, 0, 0)
            return object
        }
        project.activeObjectID = project.objects[0].id
        func id(_ name: String) -> UUID { project.objects.first { $0.name == name }!.id }
        let plants = project.addFolder(with: [id("Tree"), id("Bush")], named: "Plants")
        _ = project.addFolder(with: [plants, id("Pond")], named: "Garden")
        _ = project.addFolder(with: [id("Fence")], named: "Border")
        let before = rows(project.sceneTree, in: project)
        #expect(before == ["House", "Garden:", "- Plants:", "- - Tree", "- - Bush", "- Pond", "Border:", "- Fence"])
        let back = try await Importing.read(format.write(project), format.fileName)
        try Importing.expectUsable(back)
        #expect(rows(back.sceneTree, in: back) == before)
        for (old, new) in zip(project.objects, back.objects) { #expect(new.origin == old.origin && new.layers.map(\.name) == old.layers.map(\.name) && new.bounds!.min == old.bounds!.min) }
    }

    /// The way from the library into a scene
    @MainActor @Test func scenesBringTheirFoldersAlong() throws {
        var model = Project.starter()
        model.objects = ["Tree", "Bush", "Stone"].enumerated().map { SceneObject(name: $1, layers: [block($1, Float($0) * 2, in: model)]) } + [.empty(named: "Nothing")]
        model.activeObjectID = model.objects[0].id
        let plants = model.addFolder(with: Set(model.objects.prefix(2).map(\.id)), named: "Plants")
        _ = model.addFolder(with: [plants], named: "Garden")
        _ = model.addFolder(with: [model.objects[3].id], named: "Empty")
        let editor = Editor(document: ProjectDocument(project: .starter()))
        editor.inOneStep { editor.place(model, name: "Park") }
        // The stone is in none of them, so all of it gets a folder with the name of the file.
        #expect(rows(editor.project.sceneTree, in: editor.project) == ["Park:", "- Garden:", "- - Plants:", "- - - Tree", "- - - Bush", "- Stone"])
        // A second one is another park.
        editor.inOneStep { editor.place(model, name: "Park") }
        #expect(editor.project.folders.map(\.name).sorted() == ["Garden", "Garden 2", "Park", "Park 2", "Plants", "Plants 2"] && editor.project.objects.count == 6)
        // A single folder is enough.
        model.removeObjects([model.objects.first { $0.name == "Stone" }!.id])
        editor.inOneStep { editor.place(model, name: "Park") }
        #expect(editor.project.folders.count == 8 && !editor.project.folders.contains { $0.name == "Park 3" })
    }

    @Test(arguments: Format.allCases) func layersComeBackInTheirFolders(format: Format) async throws {
        var project = Project.starter()
        project.layers = ["Floor", "Wall", "Roof", "Chimney", "Door"].enumerated().map { block($1, Float($0) * 2 - 4, in: project) }
        func id(_ name: String) -> UUID { project.layers.first { $0.name == name }!.id }
        func rename(_ folder: UUID, _ name: String) { project.layers[project.layerIndex(folder)!].name = name }
        let top = project.addLayerFolder(with: [id("Roof"), id("Chimney")])
        rename(top, "Top")
        let house = project.addLayerFolder(with: [top, id("Wall")])
        rename(house, "House")
        let single = project.addLayerFolder(with: [id("Door")])
        rename(single, "Doors")
        project.settleFolders()
        // One of them turns around a corner that somebody has chosen, and one is animated.
        project.layers[project.layerIndex(top)!].pivot = SIMD3(0, 1, 0)
        var clip = Clip(name: "Open", frameCount: 24, framesPerSecond: 24)
        clip.updateTrack(.layer(single)) {
            $0.setKey(Keyframe(frame: 0, pose: .rest, easing: .linear))
            $0.setKey(Keyframe(frame: 12, pose: Pose(rotation: simd_quatf(angle: 1, axis: .up)), easing: .linear))
        }
        project.clips = [clip]
        let back = try await Importing.read(format.write(project), format.fileName)
        try Importing.expectUsable(back)
        #expect(rows(back) == rows(project) && rows(project) == ["Doors:", "- Door", "House:", "- Top:", "- - Chimney", "- - Roof", "- Wall", "Floor"])
        for old in project.layers where old.isFolder {
            let new = try #require(back.layers.first { $0.name == old.name })
            #expect(simd_distance(new.pivotPoint, old.pivotPoint) < 1e-4 && (new.pivot == new.folder?.middle) == (old.pivot == old.folder?.middle && old.id != single), "\(old.name)")
        }
        let new = try #require(back.clips.first)
        #expect(new.tracks.map(\.target) == [.layer(back.layers.first { $0.name == "Doors" }!.id)])
        for frame in stride(from: 0.0, to: 24, by: 3) { #expect(Importing.gap(project, clip, frame, back, new, frame) < 0.02) }
    }

    /// Bones move these layers, wherever they are in the file.
    @Test(arguments: Format.allCases) func foldersOfCharactersStay(format: Format) async throws {
        var hero = try #require(StarterScene.hero.open())
        let chosen = hero.layers.filter { ["Head", "Hair"].contains($0.name) }.map(\.id), folder = hero.addLayerFolder(with: Set(chosen))
        hero.layers[hero.layerIndex(folder)!].name = "Face"
        hero.settleFolders()
        let back = try await Importing.read(format.write(hero), format.fileName)
        try Importing.expectUsable(back)
        #expect(rows(back) == rows(hero) && back.skeleton.bones.count == hero.skeleton.bones.count)
        for (clip, new) in zip(hero.clips, back.clips) { #expect(Importing.gap(hero, clip, Double(clip.frameCount) / 3, back, new, Double(new.frameCount) / 3) < 0.04, "\(clip.name)") }
    }

    // MARK: From elsewhere

    /// Nodes that only hold others, some of them around everything or around the same as another one.
    @Test func groupsBecomeFolders() async throws {
        var file = GLTFSample()
        let mesh = file.mesh("", [file.primitive(ImportSample.box(.zero, .one), material: file.material("Paint", color: [0.2, 0.4, 0.1, 1]))])
        var count = 0
        func part(_ name: String) -> Int {
            count += 1
            return file.node(["name": name, "mesh": mesh, "translation": [count * 2, 0, 0]])
        }
        func group(_ name: String, _ children: [Int]) -> Int { file.node(["name": name, "children": children]) }
        let house = group("House", [group("Geometry", [part("Walls"), part("Roof"), group("Windows", [part("Left"), part("Right")])])])
        let root = group("Scene", [group("", [house, group("Tree", [part("Object_7")]), part("Stone")])])
        file.json["scenes"] = [["nodes": [root]]]
        let project = try await Importing.read(file.glb, "Village.glb")
        try Importing.expectUsable(project)
        #expect(rows(project) == ["Stone", "Tree", "House:", "- Windows:", "- - Right", "- - Left", "- Roof", "- Walls"])
        // They turn around the middle of what is in them.
        let folder = try #require(project.layers.first { $0.name == "House" })
        #expect(folder.pivot != nil && folder.pivot == folder.folder?.middle)
    }

    /// Hundreds of parts are joined, and what is around them stays a folder.
    @Test func joinedPartsKeepTheirFolders() async throws {
        var file = GLTFSample()
        let mesh = file.mesh("", [file.primitive(ImportSample.box(.zero, .one), material: file.material("Paint", color: [0.2, 0.4, 0.1, 1]))])
        var count = 0
        func parts(_ name: String, _ number: Int) -> Int {
            let children = (0..<number).map { index -> Int in
                count += 1
                return file.node(["name": "\(name) \(index)", "mesh": mesh, "translation": [count % 20 * 2, count / 20 * 2, 0]])
            }
            return file.node(["name": name, "children": children])
        }
        let house = file.node(["name": "House", "children": [parts("Wall", 30), parts("Roof", 20)]]), root = file.node(["name": "All", "children": [house, parts("Fence", 12)]])
        file.json["scenes"] = [["nodes": [root]]]
        let project = try await Importing.read(file.glb, "Village.glb")
        try Importing.expectUsable(project)
        #expect(rows(project) == ["Fence", "House:", "- Roof", "- Wall"] && project.layers.filter { !$0.isFolder }.map(\.mesh.faces.count) == [180, 120, 72])
    }
}
