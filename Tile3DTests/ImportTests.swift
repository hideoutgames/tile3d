import Foundation
import simd
import Testing
@testable import Tile3D

/// Reads files the way the app does, from a folder of their own.
enum Importing {
    static func folder(_ files: [String: Data]) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "Import \(UUID().uuidString)", directoryHint: .isDirectory)
        for (name, data) in files {
            let url = folder.appending(path: name)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url)
        }
        return folder
    }

    /// Chooses a file together with others.
    static func read(_ data: Data, _ name: String, with others: [String: Data] = [:]) async throws -> Project {
        let folder = try folder(others.merging([name: data]) { $1 })
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = try #require(await ModelImport.sources(in: ([name] + others.keys).map { folder.appending(path: $0) }).first)
        return try await ModelImport.read(source).project
    }

    /// What has to be true for everything that comes from a file, whatever it was.
    static func expectUsable(_ project: Project, _ name: String = "", sourceLocation: SourceLocation = #_sourceLocation) throws {
        #expect(!project.objects.isEmpty && !project.sheets.isEmpty && !project.palette.isEmpty, sourceLocation: sourceLocation)
        for object in project.objects {
            #expect(Set(object.layers.map(\.name)).count == object.layers.count && !object.layers.contains { $0.name.isEmpty }, sourceLocation: sourceLocation)
            #expect(object.layers.count { !$0.isFolder } <= 30, sourceLocation: sourceLocation)
            let ids = Set(object.layers.map(\.id)), folders = object.layers.filter(\.isFolder)
            #expect(object.layers.allSatisfy { $0.parent.map(ids.contains) ?? true } && folders.allSatisfy { folder in object.layers.contains { $0.parent == folder.id } }, sourceLocation: sourceLocation)
        }
        // A scene stays where it was, even when it reaches below the floor.
        if project.objects.count == 1 { #expect((-5e-3...1e-4).contains(project.objects[0].bounds!.min.y), "It stands on the floor", sourceLocation: sourceLocation) }
        var problems: Set<String> = []
        for layer in project.allLayers {
            if layer.isCollision, !layer.mesh.faces.allSatisfy({ project.sheet($0.sheet) != nil }) { problems.insert("a shape without a sheet") }
            for (index, face) in layer.mesh.faces.enumerated() where !layer.isCollision {
                guard let sheet = project.sheet(face.sheet) else {
                    problems.insert("no sheet")
                    continue
                }
                let area = face.uvBounds
                if area.min.min() < 0 || area.max.x > Float(sheet.width) || area.max.y > Float(sheet.height) { problems.insert("shows something beyond the sheet") }
                if layer.mesh.normal(of: index) == .zero { problems.insert("no surface") }
                if (area.max - area.min).min() <= 0 { problems.insert("nobody can paint there") }
            }
            if !layer.isCollision, !layer.mesh.vertices.contains(where: \.isWeighted) {
                var welded = layer.mesh
                welded.weld()
                if welded.vertices.count != layer.mesh.vertices.count { problems.insert("points at the same place") }
            }
        }
        #expect(problems.isEmpty, "\(name) \(problems.sorted())", sourceLocation: sourceLocation)
        let saved = try ProjectPackage.read(ProjectPackage.write(project))
        #expect(saved.allLayers.map(\.mesh.faces) == project.allLayers.map(\.mesh.faces) && saved.clips.count == project.clips.count, sourceLocation: sourceLocation)
    }

    /// The color that a face shows at a share of the way along its first and last side, with its tint.
    static func color(_ project: Project, _ mesh: Mesh, _ index: Int, _ share: SIMD2<Float>) -> (place: SIMD3<Float>, color: RGBA) {
        let face = mesh.faces[index], sheet = project.sheet(face.sheet)!, last = face.count - 1
        let uv = face.uv(at: 0) + (face.uv(at: 1) - face.uv(at: 0)) * share.x + (face.uv(at: last) - face.uv(at: 0)) * share.y
        let place = mesh.position(face[0]) + (mesh.position(face[1]) - mesh.position(face[0])) * share.x + (mesh.position(face[last]) - mesh.position(face[0])) * share.y
        return (place, sheet.composite[Int(uv.x), Int(uv.y)] * face.tint(at: 0))
    }

    /// Where the app shows every corner at a moment.
    static func shown(_ project: Project, _ clip: Clip? = nil, frame: Double = 0) -> [SIMD3<Float>] {
        let skin = project.skeleton.skinMatrices { clip?.pose(of: .bone($0), at: frame) ?? .rest }
        let places = project.layerMatrices { clip?.pose(of: .layer($0), at: frame) ?? .rest }
        return project.layers.filter(\.isVisible).flatMap { layer in
            let place = places[layer.id] ?? .identity, mesh = project.hasRig ? layer.mesh.takenApart() : layer.mesh
            return mesh.faces.flatMap(\.indices).map { index in
                let vertex = mesh.vertices[index]
                guard vertex.isWeighted else { return place.transform(point: vertex.position) }
                return place.transform(point: (0..<4).filter { vertex.weights[$0] > 0 }.reduce(.zero) { sum, slot in
                    sum + skin[project.skeleton.index(of: Int(vertex.bones[slot]))!].transform(point: vertex.position) * vertex.weights[slot]
                })
            }
        }
    }

    /// The largest distance between two projects at a moment. Corners are matched by where they are at rest. Files put tiles that lie on others
    /// a fiftieth of a pixel in front of them.
    static func gap(_ a: Project, _ clipA: Clip?, _ frameA: Double, _ b: Project, _ clipB: Clip?, _ frameB: Double) -> Float {
        let restA = shown(a), restB = shown(b), nowA = shown(a, clipA, frame: frameA), nowB = shown(b, clipB, frame: frameB)
        func cell(_ place: SIMD3<Float>) -> SIMD3<Int32> { SIMD3<Int32>((place * 20).rounded(.down)) }
        let cells = Dictionary(grouping: restA.indices) { cell(restA[$0]) }
        return restB.indices.reduce(0) { worst, index in
            let own = cell(restB[index]), around = [-1, 0, 1] as [Int32]
            let near = around.flatMap { x in around.flatMap { y in around.flatMap { z in cells[own &+ SIMD3(x, y, z)] ?? [] } } }.filter { simd_distance(restA[$0], restB[index]) < 5e-3 }
            return max(worst, near.map { simd_distance(nowA[$0], nowB[index]) }.min() ?? 9)
        }
    }
}

/// Files that this app has written, read back again.
struct ImportRoundTripTests {
    enum Format: String, CaseIterable, CustomTestStringConvertible {
        case glb, fbx, text

        var testDescription: String { rawValue }

        func write(_ project: Project) throws -> Data {
            switch self {
            case .glb: try GLBExporter.data(for: project, name: "Test", options: ExportOptions())
            case .fbx: try FBXExporter.data(for: project, name: "Test", options: ExportOptions())
            case .text: try ImportSample.fbxText(FBXExporter.data(for: project, name: "Test", options: ExportOptions()))
            }
        }

        var fileName: String { self == .glb ? "Test.glb" : "Test.fbx" }
    }

    @Test(arguments: Format.allCases) func theHeroComesBackTheSame(format: Format) async throws {
        let hero = try #require(StarterScene.hero.open()), back = try await Importing.read(format.write(hero), format.fileName)
        try Importing.expectUsable(back)
        #expect(back.pixelsPerUnit == hero.pixelsPerUnit && back.objects[0].name == "Test")
        #expect(back.layers.map(\.name) == hero.layers.map(\.name))
        #expect(back.layers.map(\.mesh.faces.count) == hero.layers.map(\.mesh.faces.count))
        #expect(back.sheets.map(\.name) == ["Hero"] && back.sheets[0].tileSize == 32)
        #expect(back.sheets[0].composite.pixels == Sheet.hero.composite.pixels)
        // Every tile is at its place and shows the same.
        for (old, new) in zip(hero.layers, back.layers) {
            func key(_ mesh: Mesh, _ face: Int) -> Set<[Int]> {
                Set((0..<mesh.faces[face].count).map { corner in
                    let place = mesh.position(mesh.faces[face][corner]) * 160, uv = mesh.faces[face].uv(at: corner) * 10
                    return [place.x, place.y, place.z, uv.x, uv.y].map { Int($0.rounded()) }
                })
            }
            #expect(Set(old.mesh.faces.indices.map { key(old.mesh, $0) }) == Set(new.mesh.faces.indices.map { key(new.mesh, $0) }), "\(old.name)")
        }

        #expect(back.skeleton.bones.map(\.name) == hero.skeleton.bones.map(\.name) && back.skeleton.weightStyle == .rigid)
        for (old, new) in zip(hero.skeleton.bones, back.skeleton.bones) {
            #expect(simd_distance(old.head, new.head) < 1e-4 && hero.skeleton.bone(old.parent)?.name == back.skeleton.bone(new.parent)?.name, "\(old.name)")
            // Files do not know where a bone ends, but most of them lead to the next one.
            if !hero.skeleton.children(of: old.id).isEmpty { #expect(simd_distance(old.tail, new.tail) < 0.02, "\(old.name)") }
        }
        #expect(back.clips.map(\.name) == hero.clips.map(\.name) && back.clips.map(\.loops) == hero.clips.map(\.loops))
        for (old, new) in zip(hero.clips, back.clips) {
            #expect(new.framesPerSecond == old.framesPerSecond && new.frameCount == old.frameCount)
            for step in 0..<8 {
                let frame = Double(old.frameCount) * Double(step) / 8
                #expect(Importing.gap(hero, old, frame, back, new, frame) < 0.04, "\(old.name) at \(frame)")
            }
            // Nobody can edit a key on every frame.
            #expect(new.tracks.reduce(0) { $0 + $1.keys.count } < old.tracks.reduce(0) { $0 + $1.keys.count } * 5 / 4)
        }
    }

    /// The export takes a body apart where two bones meet, and closes both sides. All of that has to be gone again.
    @Test(arguments: Format.allCases) func bodiesGrowTogetherAgain(format: Format) async throws {
        var body = RigidPartTests.rigged(Body.grown, .person)
        body.clips = [Motion.walk, .jump].compactMap { $0.clip(named: $0.rawValue, skeleton: body.skeleton, meshes: body.layers.map(\.mesh)) }
        let back = try await Importing.read(format.write(body), format.fileName)
        try Importing.expectUsable(back)
        #expect(back.layers[0].mesh.faces.count == body.layers[0].mesh.faces.count && back.layers[0].mesh.vertices.count == body.layers[0].mesh.vertices.count)
        #expect(back.layers[0].mesh.takenApart().faces.count == body.layers[0].mesh.takenApart().faces.count)
        #expect(back.clips.map(\.loops) == [true, false])
        for (old, new) in zip(body.clips, back.clips) {
            for step in 0..<6 { #expect(Importing.gap(body, old, Double(old.frameCount) * Double(step) / 6, back, new, Double(old.frameCount) * Double(step) / 6) < 0.03) }
        }
    }

    @Test(arguments: [StarterScene.cottage, .island, .room], Format.allCases) func scenesComeBackWithTheirObjects(scene: StarterScene, format: Format) async throws {
        let project = try #require(scene.open()), back = try await Importing.read(format.write(project), format.fileName)
        try Importing.expectUsable(back)
        #expect(back.sheets.count == 1 && back.sheets[0].tileSize == 16 && back.pixelsPerUnit == 16)
        #expect(back.objects.map(\.name) == project.objects.map(\.name) && back.folders.isEmpty)
        for (old, new) in zip(project.objects, back.objects) {
            let shown = old.layers.filter { $0.isVisible && !$0.mesh.isEmpty }
            #expect(Set(new.layers.map(\.name)) == Set(shown.map(\.name)) && simd_distance(new.origin, old.origin) < 1e-3, "\(old.name)")
            #expect(simd_distance(old.bounds!.min, new.bounds!.min) < 5e-3 && simd_distance(old.bounds!.max, new.bounds!.max) < 5e-3, "\(old.name)")
            let before = shown.reduce(0) { $0 + $1.mesh.faces.count }, after = new.layers.reduce(0) { $0 + $1.mesh.faces.count }
            #expect(abs(after - before) <= 2 + before / 25, "\(before) tiles of \(old.name) became \(after)")
            #expect(new.clips.map(\.name) == old.clips.map(\.name) && new.clips.map(\.loops) == old.clips.map(\.loops), "\(old.name)")
            // Everything moves the same way.
            for (clip, other) in zip(old.clips, new.clips) {
                var (first, second) = (project, back)
                (first.objects, first.activeObjectID, second.objects, second.activeObjectID) = ([old], old.id, [new], new.id)
                for step in 0..<4 {
                    let share = Double(step) / 4
                    #expect(Importing.gap(first, clip, Double(clip.frameCount) * share, second, other, Double(other.frameCount) * share) < 0.04, "\(old.name) \(clip.name)")
                }
            }
        }
    }

    /// Easing, held poses and layers that follow others.
    @Test(arguments: Format.allCases) func layersGoOnMovingTheSameWay(format: Format) async throws {
        var project = Project.starter()
        let sheet = project.sheets[0].id
        func layer(_ name: String, _ low: SIMD3<Float>, pivot: SIMD3<Float>, parent: UUID? = nil) -> ModelLayer {
            var layer = ModelLayer(name: name)
            layer.mesh.addBlock(at: low, size: 1, uv: { _ in [SIMD2(0, 16), SIMD2(16, 16), SIMD2(16, 0), SIMD2(0, 0)] }, sheet: sheet)
            (layer.pivot, layer.parent) = (pivot, parent)
            return layer
        }
        let body = layer("Body", SIMD3(-0.5, 0, -0.5), pivot: SIMD3(0, 0.5, 0)), arm = layer("Arm", SIMD3(0.5, 0, -0.5), pivot: SIMD3(0.5, 1, 0), parent: body.id)
        project.layers = [body, arm, layer("Lamp", SIMD3(-1.5, 0, -0.5), pivot: SIMD3(-1, 0, 0))]
        func turn(_ degrees: Float, _ axis: SIMD3<Float>) -> Pose { Pose(rotation: simd_quatf(angle: degrees * .pi / 180, axis: axis)) }
        var clip = Clip(name: "Move", frameCount: 24, framesPerSecond: 12)
        clip.updateTrack(.layer(body.id)) {
            $0.setKey(Keyframe(frame: 0, pose: .rest, easing: .linear))
            $0.setKey(Keyframe(frame: 12, pose: turn(90, .up), easing: .linear))
        }
        clip.updateTrack(.layer(arm.id)) {
            $0.setKey(Keyframe(frame: 0, pose: .rest))
            $0.setKey(Keyframe(frame: 7, pose: turn(70, .forward)))
            $0.setKey(Keyframe(frame: 15, pose: turn(-30, .forward)))
        }
        clip.updateTrack(.layer(project.layers[2].id)) {
            $0.setKey(Keyframe(frame: 0, pose: .rest, easing: .hold))
            $0.setKey(Keyframe(frame: 8, pose: Pose(translation: SIMD3(0, 1, 0)), easing: .hold))
            $0.setKey(Keyframe(frame: 16, pose: Pose(translation: SIMD3(0, 0.5, 0), scale: SIMD3(1, 2, 1)), easing: .hold))
        }
        project.clips = [clip]
        let back = try await Importing.read(format.write(project), format.fileName), new = try #require(back.clips.first)
        #expect(back.layers.map(\.name) == ["Body", "Arm", "Lamp"] && back.layers[1].parent == back.layers[0].id)
        #expect(new.frameCount == 24 && new.framesPerSecond == 12 && new.loops)
        for frame in stride(from: 0.5, to: 24, by: 1) { #expect(Importing.gap(project, clip, frame, back, new, frame) < 0.03, "\(frame)") }
        #expect(new.track(.layer(back.layers[0].id))?.keys.map(\.easing) == [.linear, .linear])
        #expect(new.track(.layer(back.layers[2].id))?.keys.map(\.frame) == [0, 8, 16])
        #expect(new.track(.layer(back.layers[2].id))?.keys.allSatisfy { $0.easing == .hold } == true)
    }
}
