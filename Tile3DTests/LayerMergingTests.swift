import Foundation
import simd
import Testing
import UIKit
@testable import Tile3D

/// Several layers that become one.
@MainActor struct LayerMergingTests {
    private static let sheet = UUID()

    private func box(_ x: Float, _ y: Float = 0, size: Float = 1) -> Mesh {
        var mesh = Mesh()
        mesh.addBlocks(at: SIMD3(x, y, 0), count: .one, size: size, uv: { _, _ in [SIMD2(0, 16), SIMD2(16, 16), SIMD2(16, 0), .zero] }, sheet: Self.sheet)
        return mesh
    }

    /// Objects with layers of one box each, all in different places.
    private func scene(_ content: [(String, [String])]) -> Project {
        var project = Project.starter(), place: Float = 0
        project.objects = content.map { name, layers in
            SceneObject(name: name, layers: layers.map { name in
                place += 3
                return ModelLayer(name: name, mesh: box(place))
            })
        }
        project.activeObjectID = project.objects[0].id
        return project
    }

    private func id(_ name: String, _ project: Project) -> UUID { project.allLayers.first { $0.name == name }!.id }
    private func ids(_ names: [String], _ project: Project) -> Set<UUID> { Set(names.map { id($0, project) }) }
    private func update(_ name: String, _ project: inout Project, _ change: (inout ModelLayer) -> Void) {
        for object in project.objects.indices { for layer in project.objects[object].layers.indices where project.objects[object].layers[layer].name == name { change(&project.objects[object].layers[layer]) } }
    }
    /// Every row with a dash for each step inside, and how many tiles it has.
    private func rows(_ project: Project) -> [String] {
        project.objects.flatMap { object in
            [object.name] + project.alone(object).layerTree.map { "\(String(repeating: "-", count: $0.depth + 1))\($0.layer.name) \($0.layer.mesh.faces.count)" }
        }
    }

    // MARK: One object

    @Test func severalLayersBecomeOne() {
        var project = scene([("Cart", ["Wheel", "Axle", "Box", "Load"])])
        #expect(project.mergeLayers(ids(["Wheel", "Box"], project), into: id("Box", project)) == id("Box", project))
        #expect(rows(project) == ["Cart", "-Load 6", "-Box 12", "-Axle 6"])
        // Without one in hand, the topmost stays.
        project.mergeLayers(ids(["Load", "Box", "Axle"], project))
        #expect(rows(project) == ["Cart", "-Load 24"])
        #expect(project.mergeLayers(ids(["Load"], project)) == nil)
    }

    @Test func whatNobodySeesOrMayChangeStaysOut() {
        var project = scene([("Cart", ["Wheel", "Old", "Fixed", "Box", "Shape"])])
        update("Old", &project) { $0.isVisible = false }
        update("Fixed", &project) { $0.isLocked = true }
        update("Shape", &project) { $0.collision = Collision() }
        let all = Set(project.layers.map(\.id))
        #expect(project.mergeable(all) == [id("Wheel", project), id("Box", project)])
        project.mergeLayers(all, into: id("Wheel", project))
        #expect(rows(project) == ["Cart", "-Shape 6", "-Fixed 6", "-Old 6", "-Wheel 12"])
        // With nothing but hidden layers, or nothing but collisions, those are meant.
        project = scene([("Cart", ["One", "Two", "Three", "Four"])])
        for name in ["One", "Two"] { update(name, &project) { $0.isVisible = false } }
        for name in ["Three", "Four"] { update(name, &project) { $0.collision = Collision() } }
        project.mergeLayers(ids(["One", "Two"], project))
        #expect(rows(project) == ["Cart", "-Four 6", "-Three 6", "-Two 12"] && project.layers.first { $0.name == "Two" }?.isVisible == false)
        project.mergeLayers(ids(["Three", "Four"], project))
        #expect(rows(project) == ["Cart", "-Four 12", "-Two 12"] && project.layers.last?.isCollision == true)
    }

    /// Whatever hangs on a layer goes on hanging on what it has become, and nothing ever hangs on itself.
    @Test(arguments: ["Arm", "Finger"]) func followersStay(_ target: String) {
        var project = scene([("Person", ["Body", "Arm", "Hand", "Finger", "Ring"])])
        for (name, parent) in [("Arm", "Body"), ("Hand", "Arm"), ("Finger", "Hand"), ("Ring", "Finger")] { let parent = id(parent, project); update(name, &project) { $0.parent = parent } }
        func parent(_ name: String, _ project: Project) -> String? { project.ancestors(ofLayer: id(name, project)).first.flatMap { id in project.layers.first { $0.id == id }?.name } }
        var some = project
        some.mergeLayers(ids(["Arm", "Finger"], some), into: id(target, some))
        #expect(some.layers.count == 4 && parent(target, some) == "Body" && parent("Hand", some) == target && parent("Ring", some) == target)
        project.mergeLayers(ids(["Arm", "Hand", "Finger"], project), into: id(target, project))
        #expect(rows(project) == ["Person", "-Body 6", "--\(target) 18", "---Ring 6"])
    }

    @Test func foldersGiveTheirNameAndPlace() {
        var project = scene([("Cart", ["Wheel", "Axle", "Box", "Load", "Shape"])])
        update("Shape", &project) { $0.collision = Collision() }
        let inner = project.addLayerFolder(with: ids(["Wheel", "Shape"], project)), outer = project.addLayerFolder(with: [inner, id("Box", project)])
        #expect(rows(project) == ["Cart", "-Folder 2 0", "--Folder 0", "---Shape 6", "---Wheel 6", "--Box 6", "-Load 6", "-Axle 6"])
        var whole = project
        whole.mergeLayers([outer], into: outer)
        #expect(rows(whole) == ["Cart", "-Folder 2 12", "-Shape 6", "-Load 6", "-Axle 6"], "\(rows(whole))")
        // Together with something outside, a hidden layer keeps its folder.
        update("Wheel", &project) { $0.isVisible = false }
        project.mergeLayers([outer, id("Axle", project)], into: id("Axle", project))
        #expect(rows(project).contains("-Axle 12") && rows(project).contains { $0.hasSuffix("Wheel 6") } && project.layers.count(where: \.isFolder) == 2, "\(rows(project))")
    }

    /// A door goes on turning around its hinge.
    @Test func motionStaysTheSame() {
        var project = scene([("House", ["Wall", "Door", "Knob"])])
        let door = id("Door", project), knob = id("Knob", project), middle = project.layers[1].pivotPoint
        var clip = Clip(name: "Open"), track = Track(target: .layer(door)), other = Track(target: .layer(knob))
        track.setKey(Keyframe(frame: 0, pose: .rest))
        track.setKey(Keyframe(frame: 10, pose: Pose(rotation: simd_quatf(angle: 1, axis: .up))))
        other.setKey(Keyframe(frame: 0, pose: Pose(translation: .up)))
        clip.tracks = [track, other]
        project.clips = [clip]
        project.mergeLayers([door, knob], into: door)
        #expect(project.layers.count == 2 && project.clips[0].tracks.map(\.target) == [.layer(door)] && project.layers[1].pivotPoint == middle)
        #expect(project.layers[1].mesh.bounds!.max.x > middle.x + 2)
    }

    // MARK: Several objects

    @Test func layersOfOtherObjectsComeAlong() {
        var project = scene([("Tree", ["Trunk", "Crown"]), ("Rock", ["Stone", "Moss"]), ("Bush", ["Leaves"])])
        update("Moss", &project) { $0.collision = Collision() }
        let folder = project.addFolder(with: [project.objects[1].id], named: "Ground")
        // The crown alone, with everything of the others. A tree without a crown is still a tree.
        project.mergeLayers(ids(["Crown", "Stone", "Moss", "Leaves"], project), into: id("Leaves", project))
        #expect(rows(project) == ["Tree", "-Trunk 6", "Bush", "-Leaves 18", "-Moss 6"])
        #expect(project.activeObject.name == "Bush" && project.folder(folder) != nil && project.objects(inFolder: folder).isEmpty)
        // A hidden object stays the way it is.
        project.objects[0].isVisible = false
        #expect(project.mergeLayers(ids(["Trunk", "Leaves"], project)) == nil)
    }

    @Test func linkedCopiesStayWhatTheyWere() {
        var project = scene([("Tree", ["Crown"]), ("Rock", ["Stone"])])
        let tree = project.objects[0].id, second = project.addLinkedCopy(of: tree, named: "Second")!, third = project.addLinkedCopy(of: tree, named: "Third")!
        let editor = Editor(document: ProjectDocument(project: project))
        func layer(_ object: UUID) -> ModelLayer { editor.project.objects.first { $0.id == object }!.layers[0] }
        let before = layer(third).mesh.faces.count
        editor.inOneStep { editor.mergeLayers([layer(tree).id, layer(second).id, id("Stone", editor.project)], into: layer(tree).id) }
        #expect(editor.project.objects.count == 2 && layer(tree).mesh.faces.count == 18 && layer(third).mesh.faces.count == before)
        #expect(editor.project.objects.first { $0.id == tree }?.link == nil && editor.project.linkedCopies(of: third) == [third])
        editor.undo()
        // Two layers of one copy are the same two in all others.
        editor.inOneStep { editor.change { $0.updateObject(tree) { $0.layers.append(ModelLayer(name: "Bird", mesh: box(0, 2))) } } }
        #expect(editor.project.objects.filter { $0.link != nil }.allSatisfy { $0.layers.count == 2 })
        editor.inOneStep { editor.mergeLayers(editor.project.layerIDs(ofObjects: [tree])) }
        #expect(editor.project.objects.filter { $0.link != nil }.map(\.layers.count) == [1, 1, 1] && layer(third).mesh.faces.count == 12)
    }

    /// Only the bones of one object can stay. Everything that followed others starts over, or it would follow the wrong ones.
    @Test func bonesComeFromOneObject() {
        func rigged(_ name: String, at x: Float, bone: Int32) -> SceneObject {
            var object = SceneObject(name: name, layers: [ModelLayer(name: name, mesh: box(x))])
            for step in 0...bone { object.skeleton.add(parent: nil, head: SIMD3(x, Float(step), 0), tail: SIMD3(x, Float(step) + 1, 0)) }
            object.skeleton.weightStyle = .rigid
            object.layers[0].mesh.attach(Set(object.layers[0].mesh.faces.indices), to: Int(bone))
            var clip = Clip(name: "Wave"), track = Track(target: .bone(Int(bone)))
            track.setKey(Keyframe(frame: 0, pose: Pose(translation: .up)))
            clip.tracks = [track]
            object.clips = [clip]
            return object
        }
        var project = scene([("Hat", ["Hat"])])
        project.objects += [rigged("One", at: 20, bone: 0), rigged("Two", at: 30, bone: 1)]
        var joined = project
        joined.joinObjects(project.objects.map(\.id))
        #expect(joined.skeleton.bones.count == 1 && joined.layers.map { Set($0.mesh.faces.map(\.bone)) } == [[-1], [0], [-1]])
        project.mergeLayers(Set(project.allLayers.map(\.id)), into: id("Hat", project))
        #expect(project.objects.count == 1 && project.skeleton.bones.count == 1 && project.clips.first?.tracks.map(\.target) == [.bone(0)])
        #expect(project.layers[0].mesh.faces.map(\.bone).sorted() == Array(repeating: -1, count: 12) + Array(repeating: 0, count: 6))
        #expect(project.isMissingWeights)
    }

    /// Nothing looks different afterwards, not even where tiles lie on others.
    @Test func thePictureStaysTheSame() throws {
        var project = Project.tileSet()
        let sheet = project.sheets[0].id
        func floor(_ column: Float, _ x: Float) -> Mesh {
            var mesh = Mesh()
            let uv = [SIMD2(column * 16, 16), SIMD2(column * 16 + 16, 16), SIMD2(column * 16 + 16, 0), SIMD2(column * 16, 0)] as [SIMD2<Float>]
            mesh.setFace([SIMD3(x, 0, 2), SIMD3(x + 2, 0, 2), SIMD3(x + 2, 0, 0), SIMD3(x, 0, 0)], uv: uv, sheet: sheet)
            return mesh
        }
        project.objects = [
            SceneObject(name: "A", layers: [ModelLayer(name: "1", mesh: floor(0, 0)), ModelLayer(name: "2", mesh: floor(1, 1))]),
            SceneObject(name: "B", layers: [ModelLayer(name: "3", mesh: floor(2, 0.5))])
        ]
        project.activeObjectID = project.objects[0].id
        func picture(_ project: Project) throws -> PixelImage {
            var frame = SceneFrame(project: project, camera: OrbitCamera(yaw: 0.4, pitch: 1.1), plane: WorkPlane(), colors: CanvasColors(.current))
            frame.camera.frame(try #require(project.sceneBounds))
            return try #require(Renderer.pictures?.picture(of: frame, width: 240, height: 240))
        }
        let before = try picture(project)
        for target in ["1", "2", "3"] {
            var next = project
            next.mergeLayers(Set(project.allLayers.map(\.id)), into: id(target, project))
            #expect(next.allLayers.count == 1 && next.allLayers[0].name == target)
            let after = try picture(next)
            #expect(zip(before.pixels, after.pixels).count { $0 != $1 } == 0, "\(target)")
        }
    }

    // MARK: By hand

    @Test func whatWasMergedIsInHand() {
        let editor = Editor(document: ProjectDocument(project: scene([("Cart", ["Wheel", "Axle", "Box"]), ("Horse", ["Body"]), ("Dog", ["Fur"])]))), modeling = editor.modeling!
        editor.mode = .model
        modeling.select(layers: ids(["Wheel", "Axle"], editor.project))
        let steps = editor.changeCount, hand = editor.activeLayer?.name
        editor.inOneStep { editor.mergeLayers(modeling.selection.layers) }
        #expect(editor.changeCount == steps + 1 && editor.activeLayer?.name == hand && modeling.selection.layers == [editor.activeLayer!.id] && editor.activeLayer?.mesh.faces.count == 12)
        // Whole objects become one with a single layer.
        modeling.select(objects: Set(editor.project.objects.map(\.id)))
        editor.inOneStep { editor.mergeLayers(editor.project.layerIDs(ofObjects: modeling.selection.objects)) }
        #expect(editor.project.objects.count == 1 && editor.project.layers.count == 1 && editor.project.layers[0].mesh.faces.count == 30)
        #expect(modeling.selection.objects == [editor.project.activeObjectID] && editor.project.activeObject.name == "Cart")
        editor.undoStep()
        editor.undoStep()
        #expect(editor.project.objects.map(\.layers.count) == [3, 1, 1])
        // A folder with nothing else in it gives its name to what it has become.
        var folder = UUID()
        editor.inOneStep { folder = editor.addFolder(with: [editor.project.objects[1].id, editor.project.objects[2].id]) }
        editor.inOneStep { editor.updateFolder(folder) { $0.name = "Animals" } }
        editor.inOneStep { editor.mergeLayers(editor.project.layerIDs(ofObjects: Set(editor.project.objects(inFolder: folder))), inFolder: folder) }
        #expect(editor.project.folders.isEmpty && editor.project.objects.map(\.name) == ["Cart", "Animals"] && editor.project.objects[1].layers.map(\.mesh.faces.count) == [12])
    }
}
