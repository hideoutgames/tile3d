import Foundation
import simd
import Testing
@testable import Tile3D

/// Shapes that things bump into, the way this app and others write them.
struct ImportCollisionTests {
    typealias Format = ImportRoundTripTests.Format

    private static let namings: [CollisionNaming] = [.godot, .unreal, .plain]
    private static let uv: [SIMD2<Float>] = [SIMD2(0, 16), SIMD2(16, 16), SIMD2(16, 0), .zero]

    /// Where every shape is, in centimeters. The numbers never lie in the middle between two of them.
    private func places(_ meshes: [Mesh], moved offset: SIMD3<Float> = .zero) -> [String] {
        meshes.flatMap { mesh in
            mesh.pieces.map { piece in
                let bounds = mesh.extracting(piece).bounds!, low = bounds.min + offset, high = bounds.max + offset
                return [low.x, low.y, low.z, high.x, high.y, high.z].map { String(Int(($0 * 100 + 0.123).rounded())) }.joined(separator: " ")
            }
        }.sorted()
    }

    private func write(_ project: Project, _ format: Format, _ naming: CollisionNaming?) throws -> Data {
        var options = ExportOptions()
        options.collisions = naming
        return switch format {
        case .glb: try GLBExporter.data(for: project, name: "Test", options: options)
        case .fbx: try FBXExporter.data(for: project, name: "Test", options: options)
        case .text: try ImportSample.fbxText(FBXExporter.data(for: project, name: "Test", options: options))
        }
    }

    private func box(_ corner: SIMD3<Float>, _ count: SIMD3<Int>, sheet: UUID) -> Mesh {
        var mesh = Mesh()
        mesh.addBlocks(at: corner, count: count, size: 1, uv: { _, _ in Self.uv }, sheet: sheet)
        return mesh
    }

    /// A tower with walls around it, two of which share a whole side while a third one has a dent, and something in front of it.
    private var tower: Project {
        var project = Project.starter()
        let sheet = project.sheets[0].id
        project.layers[0].name = "Tower"
        project.layers[0].mesh = box(.zero, SIMD3(4, 7, 4), sheet: sheet)
        var angle = box(SIMD3(0, 5, 0), SIMD3(4, 1, 4), sheet: sheet)
        angle.addBlocks(at: SIMD3(0, 6, 0), count: SIMD3(1, 4, 4), size: 1, uv: { _, _ in Self.uv }, sheet: sheet)
        for (name, meshes) in [("Walls", [box(.zero, .one, sheet: sheet), box(.right, SIMD3(3, 1, 1), sheet: sheet), angle]), ("Trigger", [box(SIMD3(-1, 0, 5), SIMD3(6, 3, 2), sheet: sheet)])] {
            let id = project.addCollision(nil, to: project.activeObjectID)!, index = project.layerIndex(id)!
            project.layers[index].name = name
            for mesh in meshes { project.layers[index].mesh.append(mesh.withoutSeams()) }
        }
        return project
    }

    /// The model has to be the same as in a file without any of them.
    private func expectSameModel(_ project: Project, _ data: Data, _ format: Format, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        let plain = try await Importing.read(data, format.fileName), shown = project.objects[0].pictureLayers
        #expect(shown.map(\.name) == plain.layers.map(\.name) && shown.map(\.mesh.vertices) == plain.layers.map(\.mesh.vertices), sourceLocation: sourceLocation)
        #expect(shown.map { $0.mesh.faces.map(\.corners) } == plain.layers.map { $0.mesh.faces.map(\.corners) } && shown.map { $0.mesh.faces.map(\.uv) } == plain.layers.map { $0.mesh.faces.map(\.uv) }, sourceLocation: sourceLocation)
        #expect(project.palette == plain.palette && project.sheets.map(\.composite.pixels) == plain.sheets.map(\.composite.pixels), sourceLocation: sourceLocation)
        #expect(project.pixelsPerUnit == plain.pixelsPerUnit && project.skeleton.bones.map(\.head) == plain.skeleton.bones.map(\.head), sourceLocation: sourceLocation)
        #expect(project.clips.map(\.name) == plain.clips.map(\.name), sourceLocation: sourceLocation)
    }

    // MARK: From here

    @Test(arguments: Format.allCases, namings) func shapesComeBackToTheirPlaces(format: Format, naming: CollisionNaming) async throws {
        let tower = tower, back = try await Importing.read(write(tower, format, naming), format.fileName)
        try Importing.expectUsable(back)
        try await expectSameModel(back, write(tower, format, nil), format)
        let collisions = back.layers.filter(\.isCollision), old = tower.layers.filter(\.isCollision)
        #expect(back.layers.prefix(collisions.count).allSatisfy(\.isCollision) && collisions.allSatisfy { $0.ignoresBones == true && $0.isVisible })
        // One of these engines only takes shapes without a dent, so the third wall has become two.
        let expected = naming == .unreal ? old.map { layer in Mesh.joined(layer.mesh.separated.flatMap(\.convexParts)) } : old.map(\.mesh)
        #expect(places(collisions.map(\.mesh)) == places(expected) && places(expected).count == (naming == .unreal ? 5 : 4))
        #expect(collisions.reduce(0) { $0 + $1.mesh.separated.count { $0.isConvex } } == places(expected).count - (naming == .unreal ? 0 : 1))
        switch naming {
        case .godot: #expect(collisions.map(\.name) == ["Trigger", "Walls"] && Set(collisions.map { $0.collision!.hue }).count == 2)
        case .unreal: #expect(collisions.map(\.name) == ["Collision"])
        case .plain: #expect(collisions.map(\.name) == ["Trigger Collision", "Walls Collision"] && collisions.map { $0.collision!.hue } == old.map { $0.collision!.hue })
        }
    }

    /// Generated shapes have tiny sides and touch each other everywhere.
    @Test(arguments: Format.allCases, namings) func scenesKeepAllShapes(format: Format, naming: CollisionNaming) async throws {
        var project = try #require(StarterScene.island.open())
        for object in project.objects where !object.isEmpty { _ = project.addCollision(.automatic, to: object.id) }
        let back = try await Importing.read(write(project, format, naming), format.fileName)
        try Importing.expectUsable(back)
        func low(_ layers: [ModelLayer]) -> SIMD3<Float> { layers.filter(\.isShown).compactMap { $0.mesh.bounds?.min }.reduce(SIMD3(repeating: .infinity), simd_min) }
        // The whole island stands on the floor now.
        let old = places(project.allLayers.filter(\.isCollision).map(\.mesh), moved: low(back.layers) - low(project.allLayers))
        #expect(places(back.layers.filter(\.isCollision).map(\.mesh)) == old && old.count > 30)
        // Nobody wants sixteen more layers.
        #expect(back.layers.filter(\.isCollision).map(\.name) == ["Collision"])
    }

    @Test(arguments: Format.allCases, namings) func everyObjectKeepsItsOwn(format: Format, naming: CollisionNaming) async throws {
        var project = tower
        project.layers.removeAll(where: \.isCollision)
        project.objects[0].name = "House"
        let first = project.activeObjectID
        var wall = SceneObject.empty(named: "Wall")
        wall.origin = SIMD3(6, 0, 2)
        wall.layers[0].name = "Bricks"
        wall.layers[0].mesh = box(SIMD3(6, 0, 2), .one, sheet: project.sheets[0].id)
        project.add(wall)
        #expect(project.addCollision(.box, to: first) != nil && project.addCollision(.box, to: wall.id) != nil)
        let back = try await Importing.read(write(project, format, naming), format.fileName), collisions = back.layers.filter(\.isCollision)
        #expect(places(collisions.map(\.mesh)) == places(project.allLayers.filter(\.isCollision).map(\.mesh)))
        #expect(Set(collisions.map(\.name)) == (naming == .unreal ? ["Tower Collision", "Bricks Collision"] : ["House Collision", "Wall Collision"]))
        #expect(Set(collisions.map { $0.collision!.hue }).count == (naming == .plain ? 1 : 2))
    }

    @Test(arguments: Format.allCases, [CollisionNaming.godot, .plain]) func hitBoxesHangFromTheirBones(format: Format, naming: CollisionNaming) async throws {
        var hero = try #require(StarterScene.hero.open())
        let sheet = hero.sheets[0].id, bones = hero.skeleton.bones.filter { ["Head", "Chest", "Forearm.L", "Shin.R"].contains($0.name) }
        let id = hero.addCollision(nil, to: hero.activeObjectID)!, index = hero.layerIndex(id)!
        hero.layers[index].ignoresBones = nil
        for bone in bones {
            var mesh = Mesh()
            mesh.addBlock(at: (bone.head + bone.tail) / 2 - 0.15, size: 0.3, uv: { _ in Self.uv }, sheet: sheet)
            mesh.updateFaces { $1.bone = Int32(bone.id) }
            mesh.updateVertices(mesh.vertices.indices) { ($1.bones[0], $1.weights[0]) = (Int32(bone.id), 1) }
            hero.layers[index].mesh.append(mesh)
        }
        // Another one stays with the hero as a whole.
        #expect(hero.addCollision(.simple, to: hero.activeObjectID) != nil)
        let back = try await Importing.read(write(hero, format, naming), format.fileName)
        try Importing.expectUsable(back)
        try await expectSameModel(back, write(hero, format, nil), format)
        let held = try #require(back.layers.first { $0.isCollision && $0.ignoresBones != true }), whole = try #require(back.layers.first { $0.isCollision && $0.ignoresBones == true })
        #expect(back.layers.count(where: \.isCollision) == 2 && !whole.mesh.hasWeights && whole.mesh.pieces.count == 1 && !back.isMissingWeights)
        #expect(held.mesh.pieces.count == 4 && Set(held.mesh.pieces.map { back.skeleton.bone(Int(held.mesh.faces[$0[0]].bone))?.name }) == Set(bones.map(\.name)))
        var old = hero, new = back
        old.layers.removeAll { $0.id != id }
        new.layers.removeAll { $0.id != held.id }
        for (clip, other) in zip(hero.clips, back.clips) {
            for step in 0..<4 { #expect(Importing.gap(old, clip, Double(clip.frameCount * step) / 4, new, other, Double(clip.frameCount * step) / 4) < 0.04, "\(clip.name)") }
        }
    }

    /// An invisible wall is worth a file of its own.
    @Test(arguments: Format.allCases) func nothingButAShapeStaysOne(format: Format) async throws {
        var project = tower
        project.layers.removeAll { !$0.isCollision }
        let back = try await Importing.read(write(project, format, .godot), format.fileName)
        #expect(back.layers.map(\.name) == ["Trigger", "Walls"] && back.layers.allSatisfy(\.isCollision) && back.palette == Palette.standard)
        #expect(back.layers.reduce(0) { $0 + $1.mesh.pieces.count } == 4)
    }

    // MARK: From elsewhere

    @Test func enginesHaveTheirOwnNames() {
        for (name, clean, isConvex, isShown) in [
            ("Tree-colonly", "Tree", false, false), ("Tree-convcolonly", "Tree", true, false), ("Tree_colonly.001", "Tree", false, false), ("Tree 2$convcolonly_3", "Tree 2", true, false),
            ("Tree-col", "Tree", false, true), ("Tree-ConvCol 12", "Tree", true, true), ("-colonly", "", false, false)
        ] {
            let collider = ImportCollider(named: name)
            #expect(collider?.name == clean && collider?.isConvex == isConvex && collider?.isShown == isShown && collider?.owner == nil, "\(name)")
        }
        for (name, owner) in [("UCX_Rock_01", "Rock_01"), ("ubx_Rock", "Rock"), ("USP_Rock.001", "Rock.001"), ("UCP_a", "a")] { #expect(ImportCollider(named: name)?.owner == owner, "\(name)") }
        for name in ["Protocol", "Color", "Column_col_L", "Col", "UCX_", "Collision", "colonly", "", "12", "Scroll-collar"] { #expect(ImportCollider(named: name) == nil, "\(name)") }
        for name in ["Collision", "Tree Collision 2", "SM_Tree_Collision.001", "TreeCollider"] { #expect(ImportCollider.isPlainName(name), "\(name)") }
        for name in ["Collision Course", "Tree"] { #expect(!ImportCollider.isPlainName(name), "\(name)") }
        #expect(ImportCollider.hue(ofMaterial: "Collision Pink.001") == .pink && ImportCollider.hue(ofMaterial: "Collision") == nil && ImportCollider.hue(ofMaterial: "Green") == nil)
    }

    /// Boxes one meter wide, side by side, each with a name of its own.
    private func row(_ names: [String], _ change: (inout GLTFSample, inout [GLTFSample.JSON]) -> Void = { _, _ in }) async throws -> Project {
        var file = GLTFSample()
        let material = file.material("Paint", color: [0.2, 0.4, 0.1, 1]), mesh = file.mesh("", [file.primitive(ImportSample.box(.zero, .one), material: material)])
        var nodes: [GLTFSample.JSON] = names.enumerated().map { ["name": $1, "mesh": mesh, "translation": [Double($0), 0, 0]] }
        change(&file, &nodes)
        for node in nodes { _ = file.node(node) }
        file.json["scenes"] = [["nodes": Array(nodes.indices)]]
        let project = try await Importing.read(file.glb, "Row.glb")
        try Importing.expectUsable(project)
        return project
    }

    private func layers(_ project: Project) -> [String] { project.layers.map { "\($0.name)\($0.isCollision ? " \($0.mesh.pieces.count)" : "")" } }

    @Test func meshesCanBeBoth() async throws {
        let project = try await row(["Floor-col", "Wall", "Wall-colonly", "Wall-colonly.001"])
        #expect(layers(project) == ["Floor Collision 1", "Wall Collision 2", "Floor", "Wall"])
        #expect(project.layers[0].parent == project.layers[2].id && project.layers[1].parent == nil)
        #expect(places([project.layers[0].mesh]) == places([project.layers[2].mesh]) && project.sheets.count == 1 && project.palette.count == 1)
        #expect(project.layers[0].collision?.hue == .green && project.layers[1].collision?.hue == .blue)
        // Some names could mean anything, unless there is a mesh that they speak of.
        #expect(try await layers(row(["USP_Grip", "Barrel", "UBX_Barrel_01", "UCX_Handle"])) == ["Barrel Collision 1", "Handle 1", "USP_Grip", "Barrel"])
        #expect(try await layers(row(["Tree", "Tree_Collision"])) == ["Tree_Collision 1", "Tree"])
        // Somebody who opens nothing but such a shape wants to see it.
        #expect(try await layers(row(["Rock-colonly"])) == ["Rock-colonly"])
        #expect(try await layers(row(["Collision"])) == ["Collision"])
    }

    @Test func notesCountMoreThanNames() async throws {
        let project = try await row(["Anything", "Tree", "Thing"]) { _, nodes in
            nodes[0]["extras"] = ["collision": "convex"]
            nodes[2]["extras"] = ["collision": 3, "other": "mesh"]
        }
        #expect(layers(project) == ["Anything 1", "Tree", "Thing"])
    }

    /// Nobody can see them, so a mistake in one of them must not make the model small or stop anything.
    @Test func shapesFarAwayAreLeftOut() async throws {
        let project = try await row(["Tree", "Tree-colonly", "Tree-colonly.001"]) { _, nodes in nodes[2]["translation"] = [1e11, 0, 0] }
        #expect(layers(project) == ["Collision 1", "Tree"] && project.objects[0].bounds!.max.y == 1)
    }

    @Test func shapesFollowTheMeshTheyAreNamedAfter() async throws {
        let project = try await row(["Door", "Frame", "UCX_Door_01", "UCX_Door_02"]) { file, nodes in
            nodes[2]["translation"] = [0, 0, 0]
            nodes[3]["translation"] = [0, 1, 0]
            let turned = simd_quatf(angle: -1, axis: .up).vector, still = simd_quatf(angle: 0, axis: .up).vector
            let sampler: GLTFSample.JSON = ["input": file.accessor([0, 1], "SCALAR", 1), "output": file.wide([still, turned])]
            _ = file.add(["name": "Open", "samplers": [sampler], "channels": [["sampler": 0, "target": ["node": 0, "path": "rotation"]]]], to: "animations")
        }
        let door = try #require(project.layers.first { $0.name == "Door" }), collision = try #require(project.layers.first { $0.isCollision }), clip = try #require(project.clips.first)
        #expect(layers(project) == ["Collision 2", "Door", "Frame"] && collision.parent == door.id && !clip.loops && clip.tracks.count == 1)
        let open = project.layerMatrices { clip.pose(of: .layer($0), at: Double(clip.frameCount)) }
        #expect(open[collision.id] == open[door.id] && open[door.id] != .identity)
    }

    /// An engine that asks for a shape without a dent makes one, whatever the mesh looks like.
    @Test func dentsAreFilledWhereTheEngineDoesSo() async throws {
        // Three cells that form a corner, without the sides between them
        let cells: [SIMD3<Float>] = [.zero, .right, .up]
        let corner = cells.flatMap { cell in
            ImportSample.box(cell, cell + 1).filter { side in
                let middle = side.reduce(.zero, +) / 4
                return !cells.contains { $0 != cell && simd_distance(middle, $0 + 0.5) < 0.6 }
            }
        }
        func shape(_ name: String) async throws -> Mesh {
            let project = try await row(["Wall", name]) { file, nodes in nodes[1]["mesh"] = file.mesh("", [file.primitive(corner)]) }
            return try #require(project.layers.first { $0.isCollision }).mesh
        }
        let hull = try await shape("Wall-convcolonly"), exact = try await shape("Wall-colonly")
        #expect(hull.pieces.count == 1 && hull.isConvex && hull.bounds!.max - hull.bounds!.min == SIMD3(2, 2, 1))
        #expect(exact.pieces.count == 1 && !exact.isConvex && exact.faces.count == 14)
    }

    /// Boxes share all of their corners with their neighbors here, and files repeat every point.
    @Test func boxesInOneMeshStayApart() async throws {
        let boxes = (0..<5).flatMap { x in (0..<4).flatMap { y in (0..<3).map { z in SIMD3(Float(x), Float(y), Float(z)) } } }
        let project = try await row(["Floor", "Floor-colonly"]) { file, nodes in
            nodes[1]["mesh"] = file.mesh("", [file.primitive(boxes.flatMap { ImportSample.box($0, $0 + 1) })])
        }
        let mesh = try #require(project.layers.first { $0.isCollision }).mesh
        #expect(mesh.pieces.count == 60 && mesh.pieces.allSatisfy { mesh.extracting($0).isConvex && $0.count == 6 })
    }

    @Test func wholeLevelsGetOneLayer() async throws {
        let names = (0..<30).flatMap { ["Part\(Character(UnicodeScalar(65 + $0 % 26)!))\($0)x", "Part\(Character(UnicodeScalar(65 + $0 % 26)!))\($0)x-colonly"] }
        let project = try await row(names)
        #expect(project.layers.filter(\.isCollision).map(\.name) == ["Collision"] && project.layers[0].mesh.pieces.count == 30)
        #expect(project.layers.count(where: \.isShown) <= 24)
    }
}

private extension Mesh {
    static func joined(_ meshes: [Mesh]) -> Mesh { meshes.reduce(into: Mesh()) { $0.append($1) } }
}
