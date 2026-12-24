import Foundation
import simd
import Testing
import UniformTypeIdentifiers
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

    /// Somebody who picks only the model wants to know why it has no texture.
    @Test func missingTexturesHaveAName() async throws {
        func read(_ files: [String: Data], _ name: String) async throws -> ImportedModel {
            let folder = try Importing.folder(files)
            defer { try? FileManager.default.removeItem(at: folder) }
            return try await ModelImport.read(ModelSource(file: folder.appending(path: name), companions: files.keys.filter { $0 != name }.map { folder.appending(path: $0) }))
        }
        let alone = try await read(["Crate.obj": ImportSample.objCrate(), "crate.mtl": ImportSample.mtl(picture: "C:\\Art\\crate.png")], "Crate.obj")
        #expect(alone.missing == ["crate.png"] && alone.note?.contains("crate.png") == true)
        let complete = try await read(["Crate.obj": ImportSample.objCrate(), "crate.mtl": ImportSample.mtl(), "crate.png": picture], "Crate.obj")
        #expect(complete.missing.isEmpty && complete.note == nil)
        // Kits often keep one texture beside all of their models.
        var file = ImportSample.glbCrate()
        file.json["images"] = [["uri": "Textures/colormap.png"]]
        #expect(try await read(["Crate.glb": file.glb], "Crate.glb").missing == ["colormap.png"])
        #expect(try await read(["Crate.glb": file.glb, "Textures/colormap.png": picture], "Crate.glb").missing.isEmpty)
        #expect(try await read(["Crate.glb": ImportSample.glbCrate().glb], "Crate.glb").missing.isEmpty)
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

    /// Apps for modeling turn and scale around points of their own, and move a shape apart from its children.
    @Test(arguments: [1, 2]) func pivotsAndChildrenAreWhereTheyBelong(up: Int) async throws {
        func move(_ v: SIMD3<Float>) -> simd_float4x4 { simd_float4x4(translation: v) }
        func turn(_ degrees: SIMD3<Float>, _ axes: [SIMD3<Float>] = [.right, .up, .forward]) -> simd_float4x4 {
            axes.reduce(.identity) { simd_float4x4(simd_quatf(angle: dot(degrees, simd_abs($1)) * .pi / 180, axis: simd_abs($1))) * $0 }
        }
        let place = SIMD3<Float>(3, 1, 2), angles = SIMD3<Float>(20, 40, -35), before = SIMD3<Float>(-90, 10, 0), after = SIMD3<Float>(0, 0, 25), size = SIMD3<Float>(1, 2, 0.5)
        let turnPivot = SIMD3<Float>(1, 0, 0.5), turnOffset = SIMD3<Float>(0.25, 0, 0), sizePivot = SIMD3<Float>(0, 1, 0), sizeOffset = SIMD3<Float>(0, 0, 0.75)
        let own = SIMD3<Float>(0, 0, 4), ownTurn = SIMD3<Float>(0, 90, 0), child = SIMD3<Float>(-2, 0, 1)
        let objects = ImportSample.fbxBox(1, .zero, SIMD3(1, 2, 3)) + ImportSample.fbxBox(2, .zero, SIMD3(0.5, 0.25, 2)) + ImportSample.fbxModel(3, "Crane", [
            "Lcl Translation": place, "Lcl Rotation": angles, "Lcl Scaling": size, "PreRotation": before, "PostRotation": after, "RotationPivot": turnPivot, "RotationOffset": turnOffset,
            "ScalingPivot": sizePivot, "ScalingOffset": sizeOffset, "GeometricTranslation": own, "GeometricRotation": ownTurn
        ]) + ImportSample.fbxModel(4, "Hook", ["Lcl Translation": child])
        let data = ImportSample.fbx(up: up, unit: 100, objects: objects, connections: [("OO", 3, 0, ""), ("OO", 1, 3, ""), ("OO", 4, 3, ""), ("OO", 2, 4, "")])
        let project = try await Importing.read(data, "Crane.fbx")
        try Importing.expectUsable(project)
        #expect(project.layers.map(\.name) == ["Crane", "Hook"] && project.layers[1].parent == project.layers[0].id)

        // The order in which all of this happens is part of the format.
        let crane = move(place) * move(turnOffset) * move(turnPivot) * turn(before) * turn(angles) * turn(after).inverse * move(-turnPivot) * move(sizeOffset) * move(sizePivot)
            * simd_float4x4(scale: size) * move(-sizePivot)
        func corners(_ high: SIMD3<Float>, _ matrix: simd_float4x4) -> [SIMD3<Float>] {
            Set(ImportSample.box(.zero, high).joined()).map { point in
                let p = matrix.transform(point: point)
                return up == 2 ? SIMD3(p.x, p.z, -p.y) : p
            }
        }
        let expected = corners(SIMD3(1, 2, 3), crane * move(own) * turn(ownTurn)) + corners(SIMD3(0.5, 0.25, 2), crane * move(child))
        let low = expected.reduce(expected[0], simd_min), offset = project.objects[0].bounds!.min - low, points = project.layers.flatMap { $0.mesh.vertices.map(\.position) }
        #expect(points.count == 16)
        for point in expected { #expect(points.contains { simd_distance($0, point + offset) < 2e-3 }, "\(point)") }
    }

    @Test func curvesOfOtherAppsAreFollowed() async throws {
        // A door that opens gently, waits, and falls shut in a straight line. Its handle jumps.
        let keys: [(time: Double, value: Double, flags: Int, leave: Double, arrive: Double)] = [(0, 0, 8 | 1024, 0, 0), (1, 90, 2, 0, 0), (1.5, 90, 4, 0, 0), (2, 0, 4, 0, 0)]
        let steps: [(time: Double, value: Double, flags: Int, leave: Double, arrive: Double)] = [(0, 0, 2, 0, 0), (0.5, 30, 2, 0, 0), (1.5, 0, 2, 0, 0), (2, 0, 2, 0, 0)]
        let objects = ImportSample.fbxBox(1, .zero, SIMD3(100, 200, 10)) + ImportSample.fbxBox(2, .zero, SIMD3(20, 5, 5)) + ImportSample.fbxModel(3, "Door", [:]) + ImportSample.fbxModel(4, "Handle", ["Lcl Translation": SIMD3(70, 100, 10)])
            + "\tAnimationStack: 5, \"AnimStack::Take 001|Swing\", \"\" {\n\t}\n\tAnimationLayer: 6, \"AnimLayer::Base\", \"\" {\n\t}\n"
            + "\tAnimationCurveNode: 7, \"AnimCurveNode::R\", \"\" {\n\t}\n\tAnimationCurveNode: 8, \"AnimCurveNode::R\", \"\" {\n\t}\n" + ImportSample.fbxCurve(9, keys) + ImportSample.fbxCurve(10, steps)
        let project = try await Importing.read(ImportSample.fbx(objects: objects, connections: [
            ("OO", 3, 0, ""), ("OO", 1, 3, ""), ("OO", 4, 3, ""), ("OO", 2, 4, ""), ("OO", 6, 5, ""), ("OO", 7, 6, ""), ("OO", 8, 6, ""),
            ("OP", 7, 3, "Lcl Rotation"), ("OP", 8, 4, "Lcl Rotation"), ("OP", 9, 7, "d|Y"), ("OP", 10, 8, "d|Z")
        ]), "Door.fbx")
        let clip = try #require(project.clips.first), door = try #require(project.layers.first { $0.name == "Door" }), handle = try #require(project.layers.first { $0.name == "Handle" })
        #expect(clip.name == "Swing" && clip.framesPerSecond == 24 && clip.frameCount == 48 && handle.parent == door.id)
        for frame in 0...48 {
            let time = Double(frame) / 24, t = min(time, 1), angle = time < 1 ? 90 * (3 * t * t - 2 * t * t * t) : time < 1.5 ? 90 : 90 * (2 - time) * 2
            func difference(_ layer: ModelLayer, _ wanted: Double, _ axis: SIMD3<Float>) -> Float {
                (clip.pose(of: .layer(layer.id), at: Double(frame)).rotation.inverse * simd_quatf(angle: Float(wanted) * .pi / 180, axis: axis)).turnVector.length * 180 / .pi
            }
            #expect(difference(door, angle, .up) < 2, "\(frame)")
            #expect(difference(handle, time >= 0.5 && time < 1.5 ? 30 : 0, -.forward) < 0.5 || difference(handle, time >= 0.5 && time < 1.5 ? 30 : 0, .forward) < 0.5, "\(frame)")
        }
        #expect(clip.track(.layer(handle.id))?.keys.map(\.frame) == [0, 12, 36] && clip.track(.layer(door.id))?.keys.count ?? 99 < 9)
    }

    // MARK: Text

    /// Numbers that count backward, groups, colors of points, and pictures that are moved and sized.
    @Test func rareLinesOfTextFilesAreUnderstood() async throws {
        let text = """
            # Something
            mtllib a file.mtl
            g first
            v 0 0 0 1 0 0
            v 1 0 0 1 0 0
            v 1 1 0 1 0 0
            v 0 1 0 1 0 0
            f -4 -3 -2 \\
              -1
            g second
            usemtl Plain Color
            v 3 0 0
            v 4 0 0
            v 4 1 0
            v 3 1 0
            vt 0 0
            vt 0.5 0
            vt 0.5 0.5
            vt 0 0.5
            f 5/1 6/2 7/3 8/4
            g third
            usemtl Bricks
            v 6 0 0
            v 7 0 0
            v 7 1 0
            v 6 1 0
            f 9/1 10/2 11/3 12/4
            l 1 2

            """, materials = "newmtl Plain Color\n Kd 0 1 0\nnewmtl Bricks\nKd 1 1 1\nmap_Kd -s 2 2 1 -o 0 0 0 my wall.png\n"
        let project = try await Importing.read(Data(text.utf8), "Test.obj", with: ["a file.mtl": Data(materials.utf8), "my wall.png": picture])
        try Importing.expectUsable(project)
        #expect(project.layers.map(\.name) == ["first", "second", "third"] && project.layers.allSatisfy { $0.mesh.faces.count == 1 })
        func color(_ layer: Int, _ share: SIMD2<Float>) -> RGBA { Importing.color(project, project.layers[layer].mesh, 0, share).color }
        #expect(color(0, SIMD2(0.5, 0.5)) == RGBA(r: 255, g: 0, b: 0, a: 255) && color(1, SIMD2(0.5, 0.5)) == RGBA(r: 0, g: 255, b: 0, a: 255))
        // Half of the picture in both directions, twice as often, is all of it.
        #expect(color(2, SIMD2(0.05, 0.95)) == red && project.layers[2].mesh.faces[0].pixelArea.width == 16)
    }

    /// Scans and voxel editors write PLY files, some with a picture.
    @Test func pointListsCanHavePictures() async throws {
        let header = "ply\nformat ascii 1.0\ncomment TextureFile crate.png\nelement vertex 4\nproperty float x\nproperty float y\nproperty float z\n"
        let onPoints = header + "property float s\nproperty float t\nelement face 1\nproperty list uchar int vertex_indices\nend_header\n0 0 0 0 0\n1 0 0 1 0\n1 0 1 1 1\n0 0 1 0 1\n4 0 1 2 3\n"
        let onCorners = header + "element face 1\nproperty list uchar uint vertex_index\nproperty list uchar float texcoord\nend_header\n0 0 0\n1 0 0\n1 0 1\n0 0 1\n4 0 1 2 3 8 0 0 1 0 1 1 0 1\n"
        for text in [onPoints, onCorners] {
            let project = try await Importing.read(Data(text.utf8), "Wall.ply", with: ["crate.png": picture]), mesh = project.layers[0].mesh
            try Importing.expectUsable(project)
            #expect(mesh.faces.count == 1 && mesh.normal(of: 0).z > 0.99 && Importing.color(project, mesh, 0, SIMD2(0.05, 0.95)).color == red)
        }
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
        var walls = try #require(StarterScene.room.open())
        for object in walls.objects.prefix(4) { _ = walls.addCollision(.automatic, to: object.id) }
        var options = ExportOptions()
        options.collisions = .plain
        let block = ImportSample.vox(ImportSample.voxels(SIMD3(8, 8, 8)) { UInt8(20 + $0.x) }), sides = ImportSample.box(.zero, .one), colors = Array(repeating: RGBA.white, count: 6)
        let files: [(name: String, data: Data)] = [
            ("a.gltf", person.text), ("b.glb", person.glb), ("c.fbx", fbx), ("d.fbx", try ImportSample.fbxText(fbx)), ("e.obj", ImportSample.objCrate()), ("f.stl", ImportSample.stl(sides)),
            ("g.stl", ImportSample.stlText(sides)), ("h.ply", ImportSample.ply(sides, colors: colors)), ("i.ply", ImportSample.ply(sides, colors: colors, format: "binary_little_endian")), ("j.vox", block),
            ("m.glb", try GLBExporter.data(for: #require(StarterScene.cottage.open()), name: "Scene", options: options)),
            ("k.glb", try GLBExporter.data(for: walls, name: "Walls", options: options)), ("l.fbx", try FBXExporter.data(for: walls, name: "Walls", options: options))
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

    /// Every point should have one of each, but nothing makes sure of that.
    @Test func listsCanBeTooShort() async throws {
        for name in ["NORMAL", "TEXCOORD_0", "COLOR_0", "WEIGHTS_0"] {
            var file = KitSample.arm()
            var meshes = file.json["meshes"] as! [GLTFSample.JSON]
            var primitive = (meshes[0]["primitives"] as! [GLTFSample.JSON])[0], attributes = primitive["attributes"] as! [String: Int]
            attributes[name] = name == "NORMAL" ? file.points([.up, .up]) : name == "TEXCOORD_0" ? file.uvs([.zero]) : file.wide([.one])
            primitive["attributes"] = attributes
            meshes[0]["primitives"] = [primitive]
            file.json["meshes"] = meshes
            #expect(try await Importing.read(file.glb, "Arm.glb").layers[0].mesh.faces.count > 90, "\(name)")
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
        for name in ["a.glb", "a.GLTF", "a.fbx", "a.obj", "a.stl", "a.ply", "a.vox", "a.usdz", "a.usda", "a.tmx", "a.TMJ", "a.ldtk"] { #expect(ModelImport.isModel(URL(filePath: name)), "\(name)") }
        #expect(!ModelImport.isModel(URL(filePath: "a.png")) && !ModelImport.canImport(URL(filePath: "a.png")) && ModelImport.contentTypes.count == 16)
        // A ZIP file is no model itself, but brings some.
        #expect(!ModelImport.isModel(URL(filePath: "a.zip")) && ModelImport.canImport(URL(filePath: "a.ZIP")) && ModelImport.contentTypes.contains(.zip))
    }
}

private extension SIMD3 where Scalar == Float {
    var length: Float { simd_length(self) }
}
