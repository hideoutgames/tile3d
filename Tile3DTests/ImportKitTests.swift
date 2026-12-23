import Foundation
import Testing
import simd
@testable import Tile3D

/// What real kits of models look like: many parts that have to fit together, and files that no app would write by the book.
struct ImportKitTests {
    private static let wall = ImportSample.photo(64)

    /// Reads everything in a folder the way the library does.
    private func read(_ files: [String: Data]) async throws -> [String: Project] {
        let folder = try Importing.folder(files)
        defer { try? FileManager.default.removeItem(at: folder) }
        var result: [String: Project] = [:]
        for source in await ModelImport.sources(in: [folder]) {
            result[source.name] = try await ModelImport.read(source).project
            try Importing.expectUsable(result[source.name]!, source.name)
        }
        return result
    }

    private func size(_ project: Project?) throws -> Float {
        let bounds = try #require(project?.objects.first?.bounds)
        return (bounds.max - bounds.min).max()
    }

    @Test func partsOfAKitKeepTheirSizes() async throws {
        // The same texture is stretched a little differently on every part. That must not change how large they are.
        let sizes: [String: Float] = ["Wall": 1, "Door": 1, "Window": 1, "Roof": 1.008, "Dumpster": 0.6, "Brick": 0.05, "Ground": 10]
        let files = Dictionary(uniqueKeysWithValues: sizes.map { ("Kit/\($0.key).glb", ImportSample.glbCrate(size: $0.value, picture: Self.wall).glb) })
        let models = try await read(files)
        #expect(models.count == sizes.count)
        for (name, size) in sizes {
            #expect(abs(try self.size(models[name]) - size) < 1e-4 * size, "\(name)")
            // They still fit together in a scene, which makes the pixels of everything equally large.
            #expect(models[name]?.pixelsPerUnit == 64, "\(name)")
        }
        // Nothing is known about a part that comes on its own. Its pixels decide then, but never about a percent or two.
        let roof = try await Importing.read(files["Kit/Roof.glb"]!, "Roof.glb")
        #expect(abs(try size(roof) - 1.008) < 1e-4 && roof.pixelsPerUnit == 64)
    }

    @Test func strangersKeepAScaleOfTheirOwn() async throws {
        let models = try await read([
            "Wall.glb": ImportSample.glbCrate(size: 1).glb, "Door.glb": ImportSample.glbCrate(size: 1).glb, "Table.glb": ImportSample.glbCrate(size: 0.5).glb,
            // One of them counts in centimeters, and another one in pixels.
            "Cupboard.glb": ImportSample.glbCrate(size: 180, isSharp: false).glb, "Block.glb": ImportSample.glbCrate(size: 16).glb
        ])
        #expect(try size(models["Table"]) == 0.5 && abs(size(models["Cupboard"]) - 1.8) < 1e-3 && abs(size(models["Block"]) - 1) < 1e-4)
    }

    @Test func groupsGoOnWhenTheirNameComesUpAgain() async throws {
        let crate = String(decoding: ImportSample.objCrate(), as: UTF8.self).replacing("o Crate", with: "g Crate")
        // Every face is there twice, in a second group with the same name.
        let faces = crate.split(separator: "\n").filter { $0.hasPrefix("f ") }.joined(separator: "\n")
        let others = ["crate.mtl": ImportSample.mtl(), "crate.png": ImportSample.crate().pngData]
        let project = try await Importing.read(Data((crate + "g Crate\nusemtl Wood\n" + faces + "\n").utf8), "Crate.obj", with: others)
        try Importing.expectUsable(project)
        #expect(project.layers.count == 1 && project.layers[0].mesh.faces.count == 6)
        // The same with triangles, which only become squares again without their doubles.
        let triangles = crate.split(separator: "\n").filter { $0.hasPrefix("f ") }.flatMap { face -> [String] in
            let corners = face.split(separator: " ").dropFirst().map(String.init)
            return Array(repeating: ["f \(corners[0]) \(corners[1]) \(corners[2])", "f \(corners[0]) \(corners[2]) \(corners[3])"], count: 2).flatMap(\.self)
        }
        let head = crate.split(separator: "\n").filter { !$0.hasPrefix("f ") }.joined(separator: "\n")
        let second = try await Importing.read(Data((head + "\n" + triangles.joined(separator: "\n") + "\n").utf8), "Crate.obj", with: others)
        #expect(second.layers.count == 1 && second.layers[0].mesh.faces.count == 6 && second.layers[0].mesh.faces.allSatisfy { $0.count == 4 })
    }

    /// Three corners on one line, or two in the same place, are nothing that anybody could see, select or paint.
    @Test func trianglesWithoutAreaAreLeftOut() async throws {
        let crate = String(decoding: ImportSample.objCrate(), as: UTF8.self)
        let more = "v 0.5 0 0\nv 0.2500001 0 0\nv 0 0 0\nv 0.5 0 0.00000001\nf 25/1 26/2 27/3\nf 25/1 28/2 27/3\nf 25/1 25/2 26/3\n"
        let project = try await Importing.read(Data((crate + more).utf8), "Crate.obj", with: ["crate.mtl": ImportSample.mtl(), "crate.png": ImportSample.crate().pngData])
        try Importing.expectUsable(project)
        #expect(project.layers[0].mesh.faces.count == 6)
    }

    /// Some pictures have lost a little of their alpha along the border. Formats that cannot say what is solid leave that to us.
    @Test func almostSolidPicturesAreSolid() async throws {
        func alphas(_ picture: PixelImage) async throws -> Set<UInt8> {
            let project = try await Importing.read(ImportSample.objCrate(), "Crate.obj", with: ["crate.mtl": ImportSample.mtl(), "crate.png": picture.pngData])
            return Set(project.sheets[0].composite.pixels.map(\.a))
        }
        func picture(_ border: UInt8) -> PixelImage { ImportSample.picture(16, 16) { x, y in RGBA(r: 90, g: 120, b: UInt8(x * 9 + y), a: x == 0 || y == 0 ? border : 255) } }
        #expect(try await alphas(picture(229)) == [255])
        // Glass and holes are meant.
        #expect(try await alphas(picture(120)) == [120, 255])
        #expect(try await alphas(picture(0)) == [0, 255])
    }

    /// Parts of a kit show different places of the same picture. Together in a scene they still need only one sheet.
    @Test func partsShareTheirSheets() async throws {
        let picture = ImportSample.picture(64, 64) { x, y in RGBA(r: UInt8(x * 3), g: UInt8(y * 3), b: 90, a: x == 0 || y == 0 || x == 63 || y == 63 ? 230 : 255) }
        func part(_ low: Float, _ high: Float) -> Data {
            var file = GLTFSample()
            let material = file.material("Wall", texture: file.picture(picture, name: "wall"))
            let side = [SIMD3(0, low, 0), SIMD3(1, low, 0), SIMD3(1, high, 0), SIMD3(0, high, 0)], uv = [SIMD2(0, 1 - low), SIMD2(1, 1 - low), SIMD2(1, 1 - high), SIMD2(0, 1 - high)]
            file.json["scenes"] = [["nodes": [file.node(["mesh": file.mesh("Wall", [file.primitive([side], uv: [uv], material: material)])])]]]
            return file.glb
        }
        let models = try await read(["Low.glb": part(0, 0.5), "High.glb": part(0.5, 1), "Whole.glb": part(0, 1)])
        var scene = Project.starter()
        let count = scene.sheets.count
        for name in ["Low", "High", "Whole"] { _ = scene.adoptObjects(of: try #require(models[name])) }
        #expect(scene.sheets.count == count + 1 && scene.sheets.last!.composite.pixels.allSatisfy { $0.a == 255 })
        // The same pixels with another grid are no reason for a second one.
        var other = try #require(models["Whole"])
        other.sheets[0].tileSize = 32
        let placed = scene.adoptObjects(of: other)
        #expect(scene.sheets.count == count + 1 && scene.sheets.last!.tileSize == 64 && placed[0].layers[0].mesh.faces.allSatisfy { $0.sheet == scene.sheets.last!.id })
    }

    /// A wall that shows its texture in strips says nothing about tiles, so one of them is as large as the wall.
    @Test func tilesAreAsLargeAsAUnitWithoutAnyHint() async throws {
        var file = GLTFSample()
        let material = file.material("Wall", texture: file.picture(Self.wall, name: "wall")), heights: [Float] = [0, 0.3, 0.72, 1]
        let strips = (0..<3).map { row in [SIMD3(0, heights[row], 0), SIMD3(1, heights[row], 0), SIMD3(1, heights[row + 1], 0), SIMD3(0, heights[row + 1], 0)] }
        let uvs = (0..<3).map { row in [SIMD2(0, 1 - heights[row]), SIMD2(1, 1 - heights[row]), SIMD2(1, 1 - heights[row + 1]), SIMD2(0, 1 - heights[row + 1])] }
        file.json["scenes"] = [["nodes": [file.node(["mesh": file.mesh("Wall", [file.primitive(strips, uv: uvs, material: material)])])]]]
        let project = try await Importing.read(file.glb, "Wall.glb")
        try Importing.expectUsable(project)
        #expect(project.pixelsPerUnit == 64 && project.sheets[0].tileSize == 64 && project.sheets[0].width == 64)
    }
}
