import Foundation
import simd
import Testing
@testable import Tile3D

/// Files as other apps write them.
struct ImportFormatTests {
    private let picture = ImportSample.crate().pngData, red = RGBA(r: 240, g: 60, b: 60, a: 255)

    /// Six tiles that each show the whole picture the right way up, with its red mark at the top left.
    private func expectCrate(_ project: Project, sourceLocation: SourceLocation = #_sourceLocation) throws {
        try Importing.expectUsable(project, sourceLocation: sourceLocation)
        let mesh = project.layers[0].mesh, size = mesh.bounds!.max - mesh.bounds!.min
        #expect(project.layers.map(\.name) == ["Crate"] && mesh.faces.count == 6 && mesh.faces.allSatisfy { $0.count == 4 } && mesh.vertices.count == 8, sourceLocation: sourceLocation)
        #expect(simd_distance(size, .one) < 1e-4 && project.pixelsPerUnit == 16, "\(size)", sourceLocation: sourceLocation)
        let sheet = try #require(project.sheets.first, sourceLocation: sourceLocation)
        #expect(project.sheets.count == 1 && sheet.width == 16 && sheet.tileSize == 16 && sheet.composite.pixels == ImportSample.crate().pixels, sourceLocation: sourceLocation)
        for (index, face) in mesh.faces.enumerated() where abs(mesh.normal(of: index).y) < 0.5 {
            let top = face.indices.max { mesh.position($0).y - 0.01 * dot(mesh.position($0), Mesh.surfaceAxes(normal: mesh.normal(of: index)).right) < mesh.position($1).y - 0.01 * dot(mesh.position($1), Mesh.surfaceAxes(normal: mesh.normal(of: index)).right) }!
            #expect(face.uv(at: face.indices.firstIndex(of: top)!) == .zero, "The mark is at the top left", sourceLocation: sourceLocation)
        }
    }

    // MARK: Crates

    @Test func everyFormatMakesTheSameCrate() async throws {
        try expectCrate(await Importing.read(ImportSample.glbCrate().glb, "Crate.glb"))
        try expectCrate(await Importing.read(ImportSample.glbCrate().text, "Crate.gltf"))
        try expectCrate(await Importing.read(ImportSample.glbCrate().text(buffer: "Crate%20Data.bin"), "Crate.gltf", with: ["Crate Data.bin": ImportSample.glbCrate().binary]))
        try expectCrate(await Importing.read(ImportSample.objCrate(), "Crate.obj", with: ["crate.mtl": ImportSample.mtl(), "crate.png": picture]))
        try expectCrate(await Importing.read(ImportSample.usdCrate, "Crate.usda", with: ["crate.png": picture]))
        let fbx = try FBXExporter.data(for: await Importing.read(ImportSample.glbCrate().glb, "Crate.glb"), name: "Crate", options: ExportOptions())
        try expectCrate(await Importing.read(fbx, "Crate.fbx"))
        try expectCrate(await Importing.read(ImportSample.fbxText(fbx), "Crate.fbx"))
    }

    /// Names are written with other capitals, in other folders and with other signs on other computers.
    @Test func texturesAreFoundByName() async throws {
        for path in ["C:\\\\Users\\\\Somebody\\\\Textures\\\\CRATE.PNG", "../textures/crate.png", "crate.tga", "-clamp on crate.png"] {
            try expectCrate(await Importing.read(ImportSample.objCrate(library: "Other.mtl"), "Crate.obj", with: ["OTHER.MTL": ImportSample.mtl(picture: path), "Textures/Crate.png": picture]))
        }
        // The file mentions no picture at all, but somebody has chosen one along with it.
        try expectCrate(await Importing.read(ImportSample.objCrate(), "Crate.obj", with: ["crate.png": picture]))
        try expectCrate(await Importing.read(ImportSample.objCrate(), "Crate.obj", with: ["crate.mtl": ImportSample.mtl(picture: nil), "wood.png": picture]))
    }

    @Test func missingTexturesLeavePlainColors() async throws {
        let blue = try await Importing.read(ImportSample.objCrate(), "Crate.obj", with: ["crate.mtl": ImportSample.mtl(color: "0.2 0.4 0.8")])
        try Importing.expectUsable(blue)
        #expect(blue.layers[0].mesh.faces.count == 6 && blue.palette == [RGBA(r: 51, g: 102, b: 204, a: 255)])
        // Blender writes amounts of light instead of colors.
        let light = try await Importing.read(ImportSample.objCrate(), "Crate.obj", with: ["crate.mtl": Data("# Blender 4.2 MTL File\n".utf8) + ImportSample.mtl(color: "0.2 0.4 0.8")])
        #expect(light.palette == [RGBA(r: 124, g: 170, b: 231, a: 255)])
        // Without any color at all, there is a palette to go on with.
        let plain = try await Importing.read(ImportSample.objCrate(), "Crate.obj")
        #expect(plain.palette == Palette.standard && plain.sheets[0].composite.pixels == Sheet.starter(palette: Palette.standard).composite.pixels)
    }

    // MARK: Which way is up

    /// A tower with a nose at its front. In these files z is up, and the front looks along negative y.
    private static let tower = ImportSample.box(SIMD3(-1, -1, 0), SIMD3(1, 1, 6)) + ImportSample.box(SIMD3(-0.25, -2, 4), SIMD3(0.25, -1, 5))

    private func expectUpright(_ project: Project, scale: Float = 1, sourceLocation: SourceLocation = #_sourceLocation) throws {
        try Importing.expectUsable(project, sourceLocation: sourceLocation)
        let bounds = project.objects[0].bounds!
        #expect(simd_distance(bounds.max - bounds.min, SIMD3(2, 6, 3) * scale) < 1e-3, "\(bounds)", sourceLocation: sourceLocation)
        let nose = project.layers[0].mesh.vertices.filter { $0.position.z > bounds.max.z - 0.01 }
        #expect(nose.count == 4 && nose.allSatisfy { $0.position.y > 3.9 * scale }, sourceLocation: sourceLocation)
        #expect(project.layers.flatMap(\.mesh.faces).count == 12, sourceLocation: sourceLocation)
    }

    @Test func printedThingsStandUpright() async throws {
        try expectUpright(await Importing.read(ImportSample.stl(Self.tower), "Tower.stl"))
        try expectUpright(await Importing.read(ImportSample.stlText(Self.tower), "Tower.stl"))
        // Millimeters
        try expectUpright(await Importing.read(ImportSample.stl(Self.tower.map { $0.map { $0 * 10 } }), "Tower.stl"))
        for format in ["ascii", "binary_little_endian", "binary_big_endian"] {
            let project = try await Importing.read(ImportSample.ply(Self.tower, colors: (0..<12).map { RGBA(r: UInt8($0 * 20), g: 200, b: 40, a: 255) }, format: format), "Tower.ply")
            try expectUpright(project)
            #expect(project.palette.count == 12)
        }
    }

    /// Every FBX file says which way is up and how long a unit is.
    @Test func filesWithOtherAxesAndUnitsStandUpright() async throws {
        let project = try await Importing.read(ImportSample.stl(Self.tower), "Tower.stl")
        var text = try String(decoding: ImportSample.fbxText(FBXExporter.data(for: project, name: "Tower", options: ExportOptions())), as: UTF8.self)
        try expectUpright(await Importing.read(Data(text.utf8), "Tower.fbx"))
        // The same numbers mean something else when z is up: what was up points to the back then.
        text = text.replacing("P: \"UpAxis\",\"int\",\"Integer\",\"\",1", with: "P: \"UpAxis\",\"int\",\"Integer\",\"\",2")
            .replacing("P: \"FrontAxis\",\"int\",\"Integer\",\"\",2", with: "P: \"FrontAxis\",\"int\",\"Integer\",\"\",1")
            .replacing("P: \"FrontAxisSign\",\"int\",\"Integer\",\"\",1", with: "P: \"FrontAxisSign\",\"int\",\"Integer\",\"\",-1")
            .replacing("P: \"UnitScaleFactor\",\"double\",\"Number\",\"\",1.0", with: "P: \"UnitScaleFactor\",\"double\",\"Number\",\"\",50.0")
        let turned = try await Importing.read(Data(text.utf8), "Tower.fbx"), bounds = turned.objects[0].bounds!
        #expect(simd_distance(bounds.max - bounds.min, SIMD3(1, 1.5, 3)) < 1e-3, "\(bounds)")
    }

    // MARK: Voxels

    @Test func voxelsBecomePixels() async throws {
        // A block with a pattern, a lamp in front of it, and a pane of glass on top.
        let content = ImportSample.voxels(SIMD3(16, 17, 17)) { p in
            if p.y == 0 { return p.x == 3 && p.z == 5 ? 7 : 0 }
            if p.z == 16 { return p.x < 4 ? 9 : 0 }
            return (p.x + p.z) % 2 == 0 ? 20 : 30
        }
        var colors = Data()
        for index in 1...256 { colors.append(contentsOf: [UInt8(index % 256), 100, 50, 255]) }
        let notes = ImportSample.chunk("MATL", ImportSample.numbers(7) + ImportSample.dictionary(["_type": "_emit", "_emit": "0.5"]))
            + ImportSample.chunk("MATL", ImportSample.numbers(9) + ImportSample.dictionary(["_type": "_glass", "_trans": "0.5"]))
        let project = try await Importing.read(ImportSample.vox(content + ImportSample.chunk("RGBA", colors) + notes), "Block.vox")
        try Importing.expectUsable(project)
        let mesh = project.layers[0].mesh, bounds = mesh.bounds!, sheet = project.sheets[0]
        // One unit has sixteen voxels.
        #expect(project.pixelsPerUnit == 16 && simd_distance(bounds.max - bounds.min, SIMD3(1, 17 / 16, 17 / 16)) < 1e-5)
        // The lamp is at the front, on the left, and shines.
        let lamp = try #require(mesh.faces.indices.first { mesh.normal(of: $0).z > 0.9 && mesh.center(of: $0).z > bounds.max.z - 0.01 })
        #expect(abs(mesh.center(of: lamp).x - bounds.min.x - 3.5 / 16) < 1e-4 && abs(mesh.center(of: lamp).y - 5.5 / 16) < 1e-4)
        let pixel = mesh.faces[lamp].pixelArea
        #expect(sheet.composite[pixel.x, pixel.y].r > 7 && sheet.glow?.image[pixel.x, pixel.y].a ?? 0 > 100)
        #expect(sheet.composite.pixels.contains { $0.a > 0 && $0.a < 255 } && sheet.composite.pixels.contains { $0 == RGBA(r: 20, g: 100, b: 50, a: 255) })
        // The back is one tile with all of its pixels, seen from behind.
        let back = try #require(mesh.faces.indices.first { mesh.normal(of: $0).z < -0.9 && mesh.faces[$0].pixelArea.width == 16 && mesh.faces[$0].pixelArea.height == 16 })
        for (x, y) in [(0, 0), (5, 2), (15, 15)] {
            let shown = Importing.color(project, mesh, back, (SIMD2(Float(x), Float(y)) + 0.5) / 16)
            // From behind, right is where x gets smaller.
            #expect(shown.color.r == ((15 - x + y) % 2 == 0 ? 20 : 30))
        }
        #expect(mesh.faces.count < 40)
    }

    /// Voxel editors build scenes from several models, and turn them by packing a whole matrix into one number.
    @Test func voxelScenesKeepTheirPlaces() async throws {
        let model = ImportSample.voxels(SIMD3(4, 2, 6)) { _ in 80 }
        func place(_ id: Int, child: Int, name: String, _ frame: KeyValuePairs<String, String>) -> Data {
            ImportSample.chunk("nTRN", ImportSample.numbers(id) + ImportSample.dictionary(["_name": name]) + ImportSample.numbers(child, -1, 0, 1) + ImportSample.dictionary(frame))
        }
        func shape(_ id: Int) -> Data { ImportSample.chunk("nSHP", ImportSample.numbers(id) + ImportSample.dictionary([:]) + ImportSample.numbers(1, 0) + ImportSample.dictionary([:])) }
        let tree = place(0, child: 1, name: "", [:]) + ImportSample.chunk("nGRP", ImportSample.numbers(1) + ImportSample.dictionary([:]) + ImportSample.numbers(2, 2, 4))
            + place(2, child: 3, name: "Post", ["_t": "0 0 3"]) + shape(3)
            // A quarter turn around z: x becomes y, and y becomes negative x.
            + place(4, child: 5, name: "Turned", ["_t": "10 0 3", "_r": "\(1 | 0 << 2 | 1 << 4)"]) + shape(5)
        let project = try await Importing.read(ImportSample.vox(model + tree), "Posts.vox")
        try Importing.expectUsable(project)
        #expect(project.layers.map(\.name) == ["Post", "Turned"])
        let sizes = project.layers.map { ($0.mesh.bounds!.max - $0.mesh.bounds!.min) * 16 }
        #expect(simd_distance(sizes[0], SIMD3(4, 6, 2)) < 1e-3 && simd_distance(sizes[1], SIMD3(2, 6, 4)) < 1e-3)
        let gap = (project.layers[1].mesh.bounds!.min.x + project.layers[1].mesh.bounds!.max.x - project.layers[0].mesh.bounds!.min.x - project.layers[0].mesh.bounds!.max.x) / 2
        #expect(abs(gap * 16 - 10) < 1.01)
    }

    // MARK: Problems

    @Test func problemsHaveAName() async throws {
        func problem(_ data: Data, _ name: String) async -> ImportError? {
            do {
                _ = try await Importing.read(data, name)
                return nil
            } catch { return error as? ImportError }
        }
        for name in ["Test.glb", "Test.gltf", "Test.fbx", "Test.ply", "Test.vox", "Test.usda"] {
            #expect(await problem(Data("This is no model.".utf8), name) == .unreadable, "\(name)")
            #expect(await problem(Data(), name) == .unreadable, "\(name)")
        }
        #expect(await problem(Data("# Nothing\n".utf8), "Test.obj") == .empty)
        #expect(await problem(ImportSample.glbCrate().text(buffer: "Data/crate.bin"), "Test.gltf") == .missing("crate.bin"))
        #expect(ImportError.missing("crate.bin").errorDescription?.contains("crate.bin") == true)

        var camera = GLTFSample()
        camera.json["scenes"] = [["nodes": [camera.node(["name": "Camera"])]]]
        #expect(await problem(camera.glb, "Test.glb") == .empty)
        for name in ["KHR_draco_mesh_compression", "EXT_meshopt_compression"] {
            var packed = ImportSample.glbCrate()
            packed.json["extensionsRequired"] = [name]
            #expect(await problem(packed.glb, "Test.glb") == .compressed)
        }
        // A model for games with far too many triangles
        let box = ImportSample.stl(ImportSample.box(.zero, .one)), many = 100_001
        var data = box.prefix(80) + Data()
        data.append(littleEndian: UInt32(many))
        for _ in 0..<many / 12 + 1 { data.append(box.dropFirst(84)) }
        #expect(await problem(data.prefix(84 + many * 50), "Test.stl") == .tooLarge)
    }

    /// Files from the wild are cut off, have numbers that make no sense, or lead around in circles.
    @Test func damagedFilesNeverStopTheApp() async throws {
        let person = KitSample.person(), hero = try #require(StarterScene.hero.open()), fbx = try FBXExporter.data(for: hero, name: "Hero", options: ExportOptions())
        let block = ImportSample.vox(ImportSample.voxels(SIMD3(8, 8, 8)) { UInt8(20 + $0.x) }), sides = ImportSample.box(.zero, .one), colors = Array(repeating: RGBA.white, count: 6)
        let files: [(name: String, data: Data)] = [
            ("a.gltf", person.text), ("b.glb", person.glb), ("c.fbx", fbx), ("d.fbx", try ImportSample.fbxText(fbx)), ("e.obj", ImportSample.objCrate()), ("f.stl", ImportSample.stl(sides)),
            ("g.stl", ImportSample.stlText(sides)), ("h.ply", ImportSample.ply(sides, colors: colors)), ("i.ply", ImportSample.ply(sides, colors: colors, format: "binary_little_endian")), ("j.vox", block)
        ]
        let words = ["-1", "0", "3", "1e39", "-1e300", "99999999999999999999", "4294967295", "65535", "0.0000001", "5126", "nan"].map { Data($0.utf8) }
        for (name, data) in files {
            var state = UInt64(data.count)
            func roll(_ limit: Int) -> Int {
                state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                return Int((state >> 33) % UInt64(max(limit, 1)))
            }
            for round in 0..<40 {
                var damaged = data
                if round % 8 == 0 { damaged = damaged.prefix(roll(damaged.count)) + Data() }
                for _ in 0..<2 where damaged.count > 64 {
                    let start = roll(damaged.count), digit = damaged[start...].firstIndex { (48...57).contains($0) }
                    if ["gltf", "obj"].contains(name.suffix(3)) || round % 2 == 0, let digit {
                        let end = damaged[digit...].firstIndex { !(48...57).contains($0) } ?? damaged.endIndex
                        damaged.replaceSubrange(digit..<end, with: words[roll(words.count)])
                    } else {
                        damaged[start] = UInt8(roll(256))
                    }
                }
                guard let project = try? await Importing.read(damaged, name) else { continue }
                for layer in project.layers { #expect(layer.mesh.vertices.allSatisfy { $0.position.isFinite } && layer.mesh.faces.allSatisfy { project.sheet($0.sheet) != nil }) }
                #expect(throws: Never.self) { try JSONEncoder().encode(project) }
            }
        }
    }

    @Test func circlesAndEndlessListsEnd() async throws {
        var file = ImportSample.glbCrate()
        var nodes = file.json["nodes"] as! [GLTFSample.JSON]
        nodes[0]["children"] = [1]
        nodes += [["children": [2], "mesh": 0], ["children": [0, 1, 7, -3]]]
        file.json["nodes"] = nodes
        #expect(try await Importing.read(file.glb, "Loop.glb").layers.count == 2)
        // One node inside of the other, a thousand times
        file.json["nodes"] = (0..<1000).map { index -> GLTFSample.JSON in index < 999 ? ["children": [index + 1], "mesh": 0, "translation": [0, 0.1, 0]] : ["mesh": 0] }
        try Importing.expectUsable(await Importing.read(file.glb, "Deep.glb"))

        // A star with thousands of corners in one polygon
        var star = "", list = "f"
        for index in 0..<6000 {
            let angle = Float(index) / 6000 * 2 * .pi, radius: Float = index % 2 == 0 ? 2 : 1.9
            star += "v \(cos(angle) * radius) \(sin(angle) * radius) 0\n"
            list += " \(index + 1)"
        }
        let start = ContinuousClock.now, project = try await Importing.read(Data((star + list + "\n").utf8), "Star.obj")
        #expect(project.layers[0].mesh.triangleCount > 5000 && ContinuousClock.now - start < .seconds(3))
    }

    // MARK: Choosing files

    @Test func foldersBringEveryModelOnce() async throws {
        let crate = ImportSample.objCrate(), folder = try Importing.folder([
            "Kit/Models/GLB format/Crate.glb": ImportSample.glbCrate().glb, "Kit/Models/OBJ format/crate.obj": crate, "Kit/Models/OBJ format/crate.mtl": ImportSample.mtl(),
            "Kit/Models/OBJ format/Textures/crate.png": picture, "Kit/Models/OBJ format/Barrel.obj": crate, "Kit/Models/FBX(Unity)/Crate.fbx": Data(), "Kit/Trees/Large.obj": crate, "Kit/Rocks/Large.stl": Data(),
            "Kit/.hidden/Old.glb": Data(), "Kit/Saved.tile3d/Image.obj": Data(), "Kit/Read Me.txt": Data()
        ])
        defer { try? FileManager.default.removeItem(at: folder) }
        let sources = await ModelImport.sources(in: [folder.appending(path: "Kit")])
        #expect(Set(sources.map { $0.file.deletingLastPathComponent().lastPathComponent + "/" + $0.file.lastPathComponent }) == ["GLB format/Crate.glb", "OBJ format/Barrel.obj", "Trees/Large.obj", "Rocks/Large.stl"])
        // The texture is somewhere among everything else.
        let barrel = try #require(sources.first { $0.name == "Barrel" })
        #expect(try await ModelImport.read(barrel).project.sheets[0].width == 16)
        // Whoever chooses single files gets all of them.
        let files = ["Kit/Models/GLB format/Crate.glb", "Kit/Models/OBJ format/crate.obj", "Kit/Models/OBJ format/crate.mtl"].map { folder.appending(path: $0) }
        #expect(await ModelImport.sources(in: files + files).map(\.name) == ["Crate", "crate"])
        #expect(await ModelImport.sources(in: [folder.appending(path: "Kit/Read Me.txt")]).isEmpty)
    }

    @Test func everythingThatCanBeReadCanBeChosen() {
        for name in ["a.glb", "a.GLTF", "a.fbx", "a.obj", "a.stl", "a.ply", "a.vox", "a.usdz", "a.usda"] { #expect(ModelImport.isModel(URL(filePath: name)), "\(name)") }
        #expect(!ModelImport.isModel(URL(filePath: "a.png")) && ModelImport.contentTypes.count == 12)
    }
}
