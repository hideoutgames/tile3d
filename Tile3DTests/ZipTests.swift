import CoreGraphics
import Foundation
import Testing
import simd
@testable import Tile3D

/// Makes ZIP files byte by byte, even those that no app should make.
struct ZipMaker {
    struct File {
        var name: String
        var data: Data
        /// 8 is packed, 0 is not. Everything else is rare.
        var method: UInt16 = 8
        /// Numbers that need more room than ZIP files had in the beginning.
        var isLong = false
        /// Written by an app that did not know the size before it was done.
        var isStreamed = false
        var isLocked = false
        /// What the archive claims.
        var size: Int?
        var checksum: UInt32?
        /// The bytes of a name that is not in Unicode.
        var oldName: [UInt8]?
        var isLink = false
    }

    private var data = Data()

    private mutating func add<Number: FixedWidthInteger>(_ number: Number) { withUnsafeBytes(of: number.littleEndian) { data.append(contentsOf: $0) } }

    static func archive(_ files: [File], comment: Data = Data()) -> Data {
        var archive = ZipMaker(), list = ZipMaker()
        for file in files {
            let name = file.oldName ?? Array(file.name.utf8), start = archive.data.count, size = file.size ?? file.data.count
            let content = file.method == 0 || file.data.isEmpty ? file.data : try! (file.data as NSData).compressed(using: .zlib) as Data
            let method = file.data.isEmpty ? 0 : file.method, flags: UInt16 = (file.isLocked ? 1 : 0) | (file.isStreamed ? 8 : 0)
            let checksum = file.checksum ?? PNG.crc32(file.data)
            archive.add(UInt32(0x0403_4B50))
            for number in [20, flags, method, 0, 0] as [UInt16] { archive.add(number) }
            for number in file.isStreamed ? [0, 0, 0] : [checksum, UInt32(content.count), UInt32(clamping: size)] { archive.add(number) }
            archive.add(UInt16(name.count))
            archive.add(UInt16(4))
            archive.data.append(contentsOf: name + [0x34, 0x12, 0, 0])
            archive.data.append(content)
            if file.isStreamed { for number in [0x0807_4B50, checksum, UInt32(content.count), UInt32(clamping: size)] { archive.add(number) } }

            list.add(UInt32(0x0201_4B50))
            for number in [0x31E, 20, flags, method, 0, 0] as [UInt16] { list.add(number) }
            for number in [checksum, file.isLong ? .max : UInt32(content.count), file.isLong ? .max : UInt32(clamping: size)] { list.add(number) }
            for number in [name.count, file.isLong ? 36 : 0, 0, 0, 0] { list.add(UInt16(number)) }
            list.add(UInt32(file.isLink ? 0xA1FF : 0x81A4) << 16)
            list.add(file.isLong ? UInt32.max : UInt32(start))
            list.data.append(contentsOf: name)
            if file.isLong {
                // Something else comes first, as it often does.
                for number in [0x5455, 4, 0, 0, 1, 24] as [UInt16] { list.add(number) }
                for number in [size, content.count, start] { list.add(UInt64(number)) }
            }
        }
        let start = archive.data.count, end = start + list.data.count, isLong = files.contains(where: \.isLong)
        archive.data.append(list.data)
        if isLong {
            archive.add(UInt32(0x0606_4B50))
            archive.add(UInt64(44))
            for number in [45, 45] as [UInt16] { archive.add(number) }
            for number in [0, 0] as [UInt32] { archive.add(number) }
            for number in [files.count, files.count, list.data.count, start] { archive.add(UInt64(number)) }
            archive.add(UInt32(0x0706_4B50))
            archive.add(UInt32(0))
            archive.add(UInt64(end))
            archive.add(UInt32(1))
        }
        archive.add(UInt32(0x0605_4B50))
        for number in [0, 0] as [UInt16] { archive.add(number) }
        for _ in 0..<2 { archive.add(isLong ? UInt16.max : UInt16(files.count)) }
        archive.add(UInt32(list.data.count))
        archive.add(isLong ? UInt32.max : UInt32(start))
        archive.add(UInt16(comment.count))
        archive.data.append(comment)
        return archive.data
    }

    /// Writes an archive to a place of its own.
    static func write(_ files: [File], named name: String = "Kit", comment: Data = Data(), cut: Int = 0) throws -> (file: URL, folder: TemporaryFolder) {
        let folder = TemporaryFolder(), file = folder.url.appending(path: "\(name).zip")
        try archive(files, comment: comment).dropLast(cut).write(to: file)
        return (file, folder)
    }
}

struct ZipTests {
    private static let noise = Data((0..<700_000).map { UInt8(truncatingIfNeeded: ($0 &* 2_654_435_761) >> 13) })
    private static let text = Data(String(repeating: "v 0 0 0\n", count: 60_000).utf8)

    /// Everything that comes out of an archive, by its path.
    private func content(of file: URL) async throws -> [String: Data] {
        let (folder, room) = try await ZipArchive.unpack(file)
        defer { withExtendedLifetime(room) {} }
        #expect(folder.lastPathComponent == file.deletingPathExtension().lastPathComponent)
        let start = folder.standardizedFileURL.pathComponents.count, options: FileManager.DirectoryEnumerationOptions = []
        let files = try #require(FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil, options: options)).compactMap { $0 as? URL }.filter { !$0.hasDirectoryPath }
        return try Dictionary(uniqueKeysWithValues: files.map { ($0.standardizedFileURL.pathComponents.dropFirst(start).joined(separator: "/"), try Data(contentsOf: $0)) })
    }

    @Test(arguments: [0, 8] as [UInt16], [false, true]) func filesComeOutTheWayTheyWentIn(method: UInt16, isLong: Bool) async throws {
        let wanted = ["Kit/Models/wall.glb": Self.noise, "Kit/Models/träd ☂.obj": Self.text, "Kit/empty.png": Data(), "small.png": Data([7])]
        for isStreamed in [false, true] {
            let files = wanted.map { ZipMaker.File(name: $0.key, data: $0.value, method: method, isLong: isLong, isStreamed: isStreamed) }
            // The end of the archive may come up in its comment as well.
            let (file, folder) = try ZipMaker.write(files, comment: Data([0x50, 0x4B, 5, 6]) + Data(repeating: 0x63, count: 900))
            #expect(try await content(of: file) == wanted)
            withExtendedLifetime(folder) {}
        }
    }

    /// The system packs folders when they are sent somewhere.
    @Test func whatTheSystemPacksCanBeUnpacked() async throws {
        let place = TemporaryFolder(), folder = place.url.appending(path: "Things", directoryHint: .isDirectory), file = place.url.appending(path: "Things.zip")
        let wanted = ["Wall.glb": Self.noise, "Textures/Größe.png": Self.text]
        for (name, data) in wanted {
            let target = folder.appending(path: name)
            try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: target)
        }
        var problem: NSError?
        NSFileCoordinator().coordinate(readingItemAt: folder, options: .forUploading, error: &problem) { try? FileManager.default.copyItem(at: $0, to: file) }
        #expect(problem == nil)
        let content = try await content(of: file)
        #expect(Dictionary(uniqueKeysWithValues: content.map { ($0.key.precomposedStringWithCanonicalMapping, $0.value) }) == Dictionary(uniqueKeysWithValues: wanted.map { ("Things/\($0.key)", $0.value) }))
    }

    @Test func nothingLeavesItsFolder() async throws {
        let names = [
            "../out.png", "a/../../out.png", "..\\out.png", "/rooted.png", "Win\\Textures\\wood.png", "./here.png", "a//b.png", "__MACOSX/._a.glb", ".hidden.png", "a/.git/x.png",
            String(repeating: "x", count: 300) + ".png", "Folder.png/", "read me.txt", "movie.mp4"
        ]
        var files = names.map { ZipMaker.File(name: $0, data: Data([1])) }
        files.append(ZipMaker.File(name: "link.png", data: Data("/etc/hosts".utf8), isLink: true))
        files.append(ZipMaker.File(name: "", data: Data([1]), oldName: Array("gr".utf8) + [0x81] + Array("n.png".utf8)))
        let (file, folder) = try ZipMaker.write(files)
        #expect(try await Set(content(of: file).keys) == ["rooted.png", "Win/Textures/wood.png", "here.png", "a/b.png", "grün.png"])
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.url.path(percentEncoded: false)) == ["Kit.zip"])
    }

    @Test func damageIsNoticed() async throws {
        func problem(_ file: ZipMaker.File, cut: Int = 0) async throws -> ImportError? {
            let (url, folder) = try ZipMaker.write([file], cut: cut)
            defer { withExtendedLifetime(folder) {} }
            do { _ = try await ZipArchive.unpack(url) } catch { return error as? ImportError }
            return nil
        }
        let good = ZipMaker.File(name: "wall.glb", data: Self.noise)
        #expect(try await problem(good) == nil)
        for cut in [30, 700_000] { #expect(try await problem(good, cut: cut) == .unreadable) }
        for method in [0, 8] as [UInt16] {
            var file = good
            file.method = method
            file.checksum = 5
            #expect(try await problem(file) == .unreadable)
            // Says that it is small, and would go on forever.
            (file.checksum, file.size) = (nil, 1000)
            #expect(try await problem(file) == .unreadable)
            file.size = 3 << 30
            #expect(try await problem(file) == .unreadable)
        }
        #expect(try await problem(ZipMaker.File(name: "wall.glb", data: Self.noise, isLong: true, size: 8 << 30)) == .unpackFirst)
        #expect(try await problem(ZipMaker.File(name: "wall.glb", data: Self.noise, method: 14)) == .unpackFirst)
        #expect(try await problem(ZipMaker.File(name: "wall.glb", data: Self.noise, isLocked: true)) == .locked)
        // Nobody needs the locked file here.
        #expect(try await problem(ZipMaker.File(name: "secret.txt", data: Self.noise, isLocked: true)) == nil)
        // Anything at all may be called a ZIP file.
        let folder = TemporaryFolder(), file = folder.url.appending(path: "Page.zip")
        for data in [Data(), Data("<html>".utf8), Self.text] {
            try data.write(to: file)
            await #expect(throws: ImportError.unreadable) { _ = try await ZipArchive.unpack(file) }
        }
    }

    /// Some sites put what somebody has uploaded into another archive. More than that is a trap.
    @Test func archivesInArchives() async throws {
        let deep = ZipMaker.archive([.init(name: "deep.glb", data: Self.text)])
        let inner = ZipMaker.archive([.init(name: "chair.glb", data: Self.text), .init(name: "deep.zip", data: deep)])
        let (file, folder) = try ZipMaker.write([.init(name: "source/chair.zip", data: inner), .init(name: "source/broken.zip", data: Data([1])), .init(name: "textures/wood.png", data: Self.noise)])
        #expect(try await content(of: file) == ["source/chair/chair.glb": Self.text, "textures/wood.png": Self.noise])
        withExtendedLifetime(folder) {}
    }

    // MARK: Importing

    /// A model that needs a file beside it for its texture.
    private static func crate(_ picture: String) -> Data {
        var file = ImportSample.glbCrate()
        file.json["images"] = [["uri": picture]]
        return file.glb
    }

    @MainActor private func importer() -> (LibraryImport, ProjectStore) {
        let library = ProjectStore(folder: URL.temporaryDirectory.appending(path: "ZipTests-\(UUID().uuidString)", directoryHint: .isDirectory))
        return (LibraryImport(into: library), library)
    }

    @MainActor private func finish(_ importer: LibraryImport) async throws { while importer.isRunning { try await Task.sleep(for: .milliseconds(10)) } }

    @MainActor @Test(.timeLimit(.minutes(1))) func kitsComeWithTheirTexturesAndLeaveNothingBehind() async throws {
        let picture = ImportSample.crate().pngData, name = "Kit \(UUID().uuidString)", lamp = TemporaryFolder(), (importer, library) = importer()
        try ProjectPackage.write(SamplePiece.lamp.project).write(to: lamp.url.appending(path: "Lamp.tile3d", directoryHint: .isDirectory), originalContentsURL: nil)
        let parts = try #require(FileManager.default.enumerator(at: lamp.url, includingPropertiesForKeys: nil)).compactMap { $0 as? URL }.filter { !$0.hasDirectoryPath }
        let (file, folder) = try ZipMaker.write([
            .init(name: "Models/GLB format/Wall.glb", data: Self.crate("Textures/wood.png")), .init(name: "Models/GLB format/Roof.glb", data: Self.crate("Textures/wood.png")),
            .init(name: "Models/GLB format/Textures/wood.png", data: picture),
            // The same once more in another format, and something that can only be read by one app.
            .init(name: "Models/OBJ format/Wall.obj", data: ImportSample.objCrate()), .init(name: "Models/Wall.blend", data: Self.text), .init(name: "License.txt", data: Data([1]))
        ] + parts.map { part in
            let place = part.standardizedFileURL.pathComponents.drop { $0 != "Lamp.tile3d" }.joined(separator: "/")
            return .init(name: "Objects/\(place)", data: try Data(contentsOf: part))
        }, named: name)
        importer.add([file], in: folder)
        try await finish(importer)
        #expect(library.items.map(\.name) == ["Lamp", "Roof", "Wall"] && importer.reports.isEmpty && importer.note == nil)
        for item in library.items.dropFirst() { try Importing.expectUsable(try await ProjectPackage.load(item.url), item.name) }
        // Nothing that was unpacked stays, no matter how large it was.
        let rooms = try FileManager.default.contentsOfDirectory(at: TemporaryFolder.home, includingPropertiesForKeys: nil)
        #expect(!rooms.contains { FileManager.default.fileExists(atPath: $0.appending(path: name).path(percentEncoded: false)) })
    }

    @MainActor @Test(.timeLimit(.minutes(1))) func whatCannotBeOpenedIsToldAndTheRestIsThere() async throws {
        let (importer, library) = importer(), crate = ImportSample.glbCrate().glb
        let (good, first) = try ZipMaker.write([.init(name: "Crate.glb", data: crate)], named: "Good")
        let (locked, second) = try ZipMaker.write([.init(name: "Crate.glb", data: crate, isLocked: true)], named: "Locked")
        importer.add([good, locked])
        try await finish(importer)
        #expect(library.items.map(\.name) == ["Crate"])
        let report = try #require(importer.takeReport())
        #expect(report.title.contains("Locked.zip") && report.message == ImportError.locked.localizedDescription && importer.takeReport() == nil)
        // Pictures alone are no model.
        let (pictures, third) = try ZipMaker.write([.init(name: "Grass.png", data: ImportSample.crate().pngData)], named: "Pictures")
        importer.add([pictures])
        try await finish(importer)
        #expect(importer.takeReport()?.title.contains("Pictures.zip") == true && library.items.count == 1)
        withExtendedLifetime([first, second, third]) {}
    }

    /// Many downloads have the same name for every model. The archive or the folder then says what it is.
    @Test func modelsWithoutANameGetTheOneOfTheirFolder() async throws {
        let crate = ImportSample.glbCrate().glb
        let folder = try Importing.folder([
            "Cool Chair/scene.glb": crate, "Tower/source/Model.glb": crate, "Tower/textures/scene.png": Data([1]), "Pack/table/glTF/scene.glb": crate, "Pack/Lamp.glb": crate
        ])
        defer { try? FileManager.default.removeItem(at: folder) }
        for (name, expected) in ["Cool Chair": ["Cool Chair"], "Tower": ["Tower"], "Pack": ["Lamp", "table"]] {
            #expect(await ModelImport.sources(in: [folder.appending(path: name, directoryHint: .isDirectory)]).map(\.name).sorted() == expected)
        }
    }

    /// The scene takes ZIP files as well, and puts the model to where people look.
    @MainActor @Test(.timeLimit(.minutes(1))) func modelsGoRightIntoTheScene() async throws {
        let editor = Editor(document: ProjectDocument(project: .tileSet())), steps = editor.changeCount
        let (file, folder) = try ZipMaker.write([.init(name: "chair/scene.glb", data: Self.crate("wood.png")), .init(name: "chair/wood.png", data: ImportSample.crate().pngData)])
        editor.place([file], in: folder)
        while editor.changeCount == steps { try await Task.sleep(for: .milliseconds(10)) }
        #expect(editor.changeCount == steps + 1 && editor.project.objects.map(\.name) == ["chair"])
        #expect(editor.modeling.selection.objects == Set(editor.project.objects.map(\.id)))
        let bounds = try #require(editor.project.objects[0].bounds), middle = (bounds.min + bounds.max) / 2
        #expect(abs(bounds.min.y) < 0.01 && simd_distance(SIMD2(middle.x, middle.z), SIMD2(editor.camera.target.x, editor.camera.target.z)) < 2)
        // Its texture is what people see next, but only as long as there is nothing else.
        let sheet = try #require(editor.activeSheet)
        #expect(editor.project.sheets(ofLayers: editor.project.layerIDs(ofObjects: editor.modeling.selection.objects)) == [sheet.id])
        let own = try #require(editor.project.sheets.first { $0.id != sheet.id }), next = editor.changeCount
        editor.showSheet(own.id)
        editor.place([file], in: folder)
        while editor.changeCount == next { try await Task.sleep(for: .milliseconds(10)) }
        try await Task.sleep(for: .milliseconds(20))
        #expect(editor.project.objects.count == 2 && editor.activeSheet?.id == own.id)
    }

    // MARK: Sheets

    /// Kits of tiles bring the whole sheet, every tile on its own, and pictures to look at.
    @Test func sheetsComeBeforeEverythingElse() async throws {
        func picture(_ width: Int, _ height: Int, _ color: UInt8) -> Data { PixelImage(width: width, height: height, pixels: Array(repeating: RGBA(r: color, g: 9, b: 9, a: 255), count: width * height)).pngData }
        let tile = picture(16, 16, 1)
        let (file, folder) = try ZipMaker.write([
            .init(name: "Preview.png", data: picture(900, 500, 2)), .init(name: "Tiles/tile_0002.png", data: picture(16, 16, 200)), .init(name: "Tiles/tile_0001.png", data: tile),
            .init(name: "Copy/tile_0001.png", data: tile), .init(name: "Background.png", data: picture(256, 64, 3)), .init(name: "Tilemap/tilemap_packed.png", data: picture(128, 80, 4)),
            .init(name: "Tilemap/tilemap.png", data: picture(135, 84, 5)), .init(name: "Broken.png", data: Data([1, 2, 3])), .init(name: "Crate.glb", data: Data([1]))
        ], named: "tiny-town")
        let pictures = try await PackedPictures(in: file)
        #expect(pictures.all.map(\.name) == ["tilemap", "tilemap_packed", "Background", "tile_0001", "tile_0002", "Preview"])
        #expect(pictures.all.map(pictures.title(of:)) == ["tiny-town", "tiny-town", "Background", "tile_0001", "tile_0002", "Preview"])
        for (picture, width) in [(pictures.all[5], 320), (pictures.all[3], 16)] { #expect(await PackedPictures.thumbnail(of: picture)?.width == width) }
        withExtendedLifetime(folder) {}
        // They are there for as long as somebody can choose one of them.
        #expect(try Data(contentsOf: pictures.all[3].file) == tile)
        let (empty, second) = try ZipMaker.write([.init(name: "Crate.glb", data: Data([1]))])
        #expect(try await PackedPictures(in: empty).all.isEmpty)
        withExtendedLifetime(second) {}
    }
}
