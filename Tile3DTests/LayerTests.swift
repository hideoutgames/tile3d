import Foundation
import simd
import Testing
@testable import Tile3D

struct LayerTreeTests {
    /// Boxes named after their places: a body with an arm that has a hand, and a hat on its own.
    private func family() -> (project: Project, ids: [String: UUID]) {
        var project = Project.starter()
        let sheet = project.sheets[0].id
        let boxes: [(String, SIMD3<Float>, SIMD3<Float>, String?)] = [
            ("Body", SIMD3(-4, 0, -2), SIMD3(4, 12, 2), nil), ("Arm", SIMD3(4, 4, -2), SIMD3(8, 12, 2), "Body"),
            ("Hand", SIMD3(4, 0, -2), SIMD3(8, 4, 2), "Arm"), ("Hat", SIMD3(-4, 12, -4), SIMD3(4, 16, 4), nil)
        ]
        project.layers = boxes.map { name, low, high, _ in
            var layer = ModelLayer(name: name)
            layer.mesh = Figure.box(low, high, sheet: sheet)
            return layer
        }
        let ids = Dictionary(uniqueKeysWithValues: project.layers.map { ($0.name, $0.id) })
        for (name, _, _, parent) in boxes { project.setParent(ofLayer: ids[name]!, to: parent.flatMap { ids[$0] }) }
        return (project, ids)
    }

    private func outline(_ project: Project) -> [String] { project.layerTree.map { String(repeating: "-", count: $0.depth) + $0.layer.name } }

    @Test func childrenAreListedBelowTheirParent() {
        let (project, ids) = family()
        #expect(outline(project) == ["Hat", "Body", "-Arm", "--Hand"])
        #expect(project.ancestors(ofLayer: ids["Hand"]!) == [ids["Arm"]!, ids["Body"]!])
        #expect(project.followers(ofLayer: ids["Body"]!) == [ids["Arm"]!, ids["Hand"]!])
    }

    @Test func nothingFollowsItself() {
        var (project, ids) = family()
        project.setParent(ofLayer: ids["Body"]!, to: ids["Hand"]!)
        #expect(outline(project) == ["Hat", "Body", "-Arm", "--Hand"])
        // A damaged file may hold a circle anyway, and still has to open.
        project.layers[project.layerIndex(ids["Body"])!].parent = ids["Hand"]
        #expect(Set(project.layerTree.map(\.id)) == Set(ids.values) && project.layerTree.count == 4)
        #expect(project.ancestors(ofLayer: ids["Hand"]!).count == 2)
        #expect(project.layerMatrices { _ in Pose(translation: .up) }.count == 4)
    }

    @Test func movingBetweenAndOntoRows() {
        var (project, ids) = family()
        project.moveLayer(ids["Hat"]!, under: ids["Body"], above: ids["Arm"])
        #expect(outline(project) == ["Body", "-Hat", "-Arm", "--Hand"])
        project.moveLayer(ids["Hand"]!, under: nil, above: ids["Body"])
        #expect(outline(project) == ["Hand", "Body", "-Hat", "-Arm"])
        project.moveLayer(ids["Hand"]!, under: nil, above: nil)
        #expect(outline(project) == ["Body", "-Hat", "-Arm", "Hand"])
        // A layer cannot go into something that follows it.
        project.moveLayer(ids["Body"]!, under: ids["Arm"], above: nil)
        #expect(outline(project) == ["Body", "-Hat", "-Arm", "Hand"])
    }

    @Test func copiesBringTheirFamilyAndTheirMotion() throws {
        var (project, ids) = family()
        var clip = Clip(name: "Test")
        clip.setPose(Pose(translation: .up), of: .layer(ids["Hand"]!), at: 4)
        project.clips = [clip]
        let copied = project.duplicateLayer(ids["Arm"]!) { $0 + " copy" }
        let copy = try #require(copied)
        #expect(outline(project) == ["Hat", "Body", "-Arm copy", "--Hand", "-Arm", "--Hand"])
        #expect(Set(project.layers.map(\.id)).count == 6)
        let hand = try #require(project.layers.first { $0.parent == copy })
        #expect(project.clips[0].track(.layer(hand.id))?.keys.map(\.frame) == [0, 4])
    }

    // MARK: Several objects

    /// The family, and a second object that holds the hat alone.
    private func scene() -> (project: Project, ids: [String: UUID]) {
        var (project, ids) = family()
        let hat = project.layers.first { $0.name == "Hat" }!
        project.layers.removeAll { $0.id == hat.id }
        project.objects[0].name = "Person"
        let first = project.objects[0].id
        project.add(SceneObject(name: "Wardrobe", layers: [hat]))
        for object in project.objects { ids[object.name] = object.id }
        project.activate(first)
        return (project, ids)
    }

    private func rows(_ project: Project, folded: Set<UUID> = []) -> [String] {
        project.outline(folded: folded).map { row in
            let name = switch row.item {
            case .object(let id): project.objects.first { $0.id == id }!.name
            case .layer(let id): project.allLayers.first { $0.id == id }!.name
            case .folder(let id): project.folder(id)!.name
            case .part(_, let number): "Part \(number + 1)"
            }
            return String(repeating: "-", count: row.depth) + name
        }
    }

    /// The body is the person, and the hat is all that is in the wardrobe, so each of them has a single row.
    @Test func theOutlineOnlyHasLayers() {
        let (project, ids) = scene()
        #expect(rows(project) == ["Person", "-Arm", "--Hand", "Wardrobe"])
        #expect(rows(project, folded: [ids["Arm"]!]) == ["Person", "-Arm", "Wardrobe"] && rows(project, folded: [ids["Person"]!]) == ["Person", "Wardrobe"])
        #expect(project.outline(folded: []).map(\.object) == Array(repeating: ids["Person"]!, count: 3) + [ids["Wardrobe"]!])
        #expect(project.outline(folded: []).map(\.layer) == [ids["Body"]!, nil, nil, ids["Hat"]!])
        #expect(project.row(ofLayer: ids["Body"]!) == .object(ids["Person"]!) && project.row(ofLayer: ids["Arm"]!) == .layer(ids["Arm"]!))
        // Looking at an object does not take it in hand.
        #expect(project.activeObjectID == ids["Person"])
    }

    @Test func layersMoveBetweenObjects() throws {
        var (project, ids) = scene()
        var clip = Clip(name: "Test")
        clip.setPose(Pose(translation: .up), of: .layer(ids["Hand"]!), at: 4)
        clip.setPose(Pose(translation: .up), of: .layer(ids["Body"]!), at: 4)
        project.clips = [clip]
        project.moveLayer(ids["Arm"]!, toObject: ids["Wardrobe"]!, under: ids["Hat"], above: nil)
        #expect(rows(project) == ["Person", "Wardrobe", "-Arm", "--Hand"])
        // The motion of the arm belongs to the object it came from.
        #expect(project.clips[0].tracks.map(\.target) == [.layer(ids["Body"]!)])
        // A layer alone in its object takes the object with it, and the place it goes to takes over.
        project.moveLayer(ids["Body"]!, toObject: ids["Wardrobe"]!, under: nil, above: ids["Hat"])
        #expect(rows(project) == ["Wardrobe", "-Body", "-Hat", "--Arm", "---Hand"])
        #expect(project.activeObjectID == ids["Wardrobe"])
    }

    @Test func layersOfOtherObjectsKeepNoForeignBones() throws {
        var project = RigidPartTests.rigged(Body.grown, .person)
        let layer = project.layers[0].id
        project.layers.append(ModelLayer(name: "Empty"))
        project.add(.empty(named: "Other"))
        let other = project.activeObjectID
        project.moveLayer(layer, toObject: other, under: nil, above: nil)
        let moved = try #require(project.layers.first { $0.id == layer })
        #expect(moved.mesh.faces.allSatisfy { $0.bone < 0 } && !moved.mesh.vertices.contains(where: \.isWeighted))
    }

    @Test func objectsChangePlaces() {
        var (project, ids) = scene()
        project.place([ids["Wardrobe"]!], in: nil, above: ids["Person"])
        #expect(project.objects.map(\.name) == ["Wardrobe", "Person"])
        project.place([ids["Wardrobe"]!], in: nil, above: nil)
        #expect(project.objects.map(\.name) == ["Person", "Wardrobe"])
    }

    @Test @MainActor func theEditorFollowsLayersIntoOtherObjects() {
        let (project, ids) = scene()
        let editor = Editor(document: ProjectDocument(project: project))
        editor.activateLayer(ids["Hat"]!)
        #expect(editor.project.activeObjectID == ids["Wardrobe"] && editor.activeLayer?.id == ids["Hat"])
        editor.updateLayer(ids["Hand"]!) { $0.isLocked = true }
        #expect(editor.project.allLayers.first { $0.id == ids["Hand"] }?.isLocked == true)
        // Changing something elsewhere keeps what is in hand.
        #expect(editor.project.activeObjectID == ids["Wardrobe"] && editor.activeLayer?.id == ids["Hat"])
        editor.toggleLayer(ids["Arm"]!)
        #expect(editor.project.allLayers.filter { !$0.isVisible }.map(\.name).sorted() == ["Arm", "Hand"])
        editor.moveLayers([ids["Hand"]!], toObject: ids["Wardrobe"]!, under: ids["Hat"], above: nil)
        #expect(rows(editor.project) == ["Person", "-Arm", "Wardrobe", "-Hand"])
        #expect(editor.activeLayer?.id == ids["Hand"] && editor.activeLayer?.pivot != nil)
    }

    @Test func removingAndMergingKeepTheRest() throws {
        var (project, ids) = family()
        var other = project
        project.removeLayer(ids["Arm"]!)
        #expect(outline(project) == ["Hat", "Body", "-Hand"])
        #expect(other.mergeTarget(ofLayer: ids["Hat"]!) == ids["Body"])
        #expect(other.mergeTarget(ofLayer: ids["Arm"]!) == ids["Body"])
        #expect(other.mergeTarget(ofLayer: ids["Body"]!) == nil)
        let faces = other.layers.reduce(0) { $0 + $1.mesh.faces.count }
        other.mergeLayers([ids["Arm"]!, ids["Body"]!], into: ids["Body"]!)
        #expect(outline(other) == ["Hat", "Body", "-Hand"])
        #expect(other.layers.reduce(0) { $0 + $1.mesh.faces.count } == faces)
    }

    @Test func childrenMoveWithTheirParents() throws {
        var (project, ids) = family()
        project.layers[project.layerIndex(ids["Arm"])!].pivot = SIMD3(6, 12, 0) * Figure.pixel
        let turn = simd_quatf(angle: .pi / 2, axis: .forward)
        let matrices = project.layerMatrices { $0 == ids["Arm"] ? Pose(rotation: turn) : $0 == ids["Body"] ? Pose(translation: .up) : .rest }
        #expect(matrices[ids["Hat"]!] == nil)
        // The hand hangs twelve pixels below the shoulder and swings out to the side with the arm, on top of the raised body.
        let hand = try #require(matrices[ids["Hand"]!]).transform(point: SIMD3(6, 0, 0) * Figure.pixel)
        #expect(simd_distance(hand, SIMD3(18, 12, 0) * Figure.pixel + .up) < 1e-4)
    }

    @Test func pivotsLandWherePartsMeet() throws {
        let (project, ids) = family()
        let shoulder = try #require(project.naturalPivot(ofLayer: ids["Arm"]!, on: ids["Body"]!)) / Figure.pixel
        #expect(simd_distance(shoulder, SIMD3(6, 10.4, 0)) < 0.01)
        let wrist = try #require(project.naturalPivot(ofLayer: ids["Hand"]!, on: ids["Arm"]!)) / Figure.pixel
        #expect(simd_distance(wrist, SIMD3(6, 4, 0)) < 0.01)
        let brim = try #require(project.naturalPivot(ofLayer: ids["Hat"]!, on: ids["Body"]!)) / Figure.pixel
        #expect(simd_distance(brim, SIMD3(0, 12, 0)) < 0.01)
    }

    /// Takes away everything that version 1 did not write.
    @Test func filesFromVersionOneLoad() throws {
        var project = Humanoid.project()
        project.clips = [Humanoid.walk(in: project)]
        let all = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(project)) as? [String: Any])
        // There were no objects yet, so everything of the only one was on top.
        var json = all.filter { !["objects", "activeObject"].contains($0.key) }
        json.merge(try #require((all["objects"] as? [[String: Any]])?.first)) { old, _ in old }
        json["version"] = 1
        var skeleton = try #require(json["skeleton"] as? [String: Any])
        for key in ["direction", "weightStyle", "isPainted", "center"] { skeleton[key] = nil }
        skeleton["bones"] = (skeleton["bones"] as? [[String: Any]])?.map { bone in bone.filter { $0.key != "role" } }
        json["skeleton"] = skeleton
        json["layers"] = (json["layers"] as? [[String: Any]])?.map { layer in
            var layer = layer.filter { !["parent", "ignoresBones", "pivot"].contains($0.key) }
            layer["mesh"] = (layer["mesh"] as? [String: Any])?.filter { !["faceBones", "tints"].contains($0.key) }
            return layer
        }
        let old = try JSONDecoder().decode(Project.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(old.layers.count == project.layers.count && old.skeleton.bones.count == project.skeleton.bones.count)
        #expect(old.layers[0].parent == nil && old.skeleton.facing == .front && old.skeleton.middle == 0)
        #expect(old.clips[0].keyFrames == project.clips[0].keyFrames)
        // What it looked like is what it looks like.
        #expect(old.weightStyle == .smooth && !old.isMissingWeights)
    }
}

@MainActor
struct LayerEditingTests {
    @Test func droppingALayerOntoAnotherGivesItAJoint() throws {
        let editor = Editor(document: ProjectDocument(project: Humanoid.project(isRigged: false)))
        func id(_ name: String) -> UUID { editor.project.layers.first { $0.name == name }!.id }
        editor.moveLayers([id("Forearm.L")], under: id("Upper Arm.L"), above: nil)
        let hand = editor.project.layers[editor.project.layerIndex(id("Forearm.L"))!]
        #expect(hand.parent == id("Upper Arm.L"))
        #expect(simd_distance(try #require(hand.pivot), SIMD3(0.75, 2, 0)) < 1e-4)
        editor.toggleLayer(id("Upper Arm.L"))
        #expect(!editor.project.layers[editor.project.layerIndex(id("Forearm.L"))!].isVisible)
        editor.activateLayer(id("Upper Arm.L"))
        editor.addLayer()
        #expect(editor.activeLayer?.parent == nil && editor.project.layerTree.map(\.layer.name).contains(editor.activeLayer!.name))
    }
}
