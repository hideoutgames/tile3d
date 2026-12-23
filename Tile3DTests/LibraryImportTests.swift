import Foundation
import Testing
import UIKit
import UniformTypeIdentifiers
@testable import Tile3D

/// Bringing files into the library. What reads them is a stand-in.
@MainActor @Suite(.timeLimit(.minutes(1)))
struct LibraryImportTests {
    private let folder = URL.temporaryDirectory.appending(path: "LibraryImportTests-\(UUID().uuidString)", directoryHint: .isDirectory)
    private let library: ProjectStore

    init() { library = ProjectStore(folder: folder) }

    /// Files whose name begins with "bad" cannot be read.
    private func importer(slow: Bool = false) -> LibraryImport {
        let crate = SamplePiece.crate.project
        return LibraryImport(into: library, find: { files in files.filter(ModelImport.isModel).map { ModelSource(file: $0) } }, read: { source in
            if slow { try await Task.sleep(for: .milliseconds(30)) }
            guard !source.name.hasPrefix("bad") else { throw source.name.hasSuffix("empty") ? ImportError.empty : ImportError.unreadable }
            return ImportedModel(name: source.name, project: crate)
        })
    }

    private func files(_ names: String...) -> [URL] { names.map { URL(filePath: "/kit/\($0)") } }

    private func finish(_ importer: LibraryImport) async throws { while importer.isRunning { try await Task.sleep(for: .milliseconds(10)) } }

    @Test func filesBecomeObjectsInTheOrderOfTheirNames() async throws {
        let importer = importer()
        importer.add(files("Tree 10.glb", "Crate.obj", "Tree 9.glb", "Barrel.fbx"))
        #expect(importer.isRunning)
        try await finish(importer)
        #expect(importer.total == 4 && importer.done == 4 && importer.reports.isEmpty)
        #expect(library.items.map(\.name) == ["Barrel", "Crate", "Tree 9", "Tree 10"])
        #expect(importer.arrival == library.items.first?.id)
        #expect(library.items.allSatisfy { FileManager.default.fileExists(atPath: $0.url.appending(path: ProjectPackage.previewFile).path(percentEncoded: false)) })
        // They stay in this order when the folder is read again.
        await library.reload()
        #expect(library.items.map(\.name) == ["Barrel", "Crate", "Tree 9", "Tree 10"])
        #expect(try ProjectPackage.read(FileWrapper(url: library.items[1].url)).objects.count == 1)
    }

    @Test func whatDoesNotWorkIsToldOnceAndTheRestIsThere() async throws {
        let importer = importer()
        importer.add(files("Tree.glb", "bad 1.glb", "bad 2.glb", "Crate.glb", "bad and empty.glb"))
        try await finish(importer)
        #expect(library.items.map(\.name) == ["Crate", "Tree"] && importer.done == 5)
        let report = try #require(importer.takeReport())
        #expect(report.title == "3 files can’t be imported.")
        #expect(report.message.contains("bad 1.glb") && report.message.contains("bad 2.glb") && report.message.contains("bad and empty.glb"))
        #expect(report.message.components(separatedBy: ImportError.unreadable.localizedDescription).count == 2)
        #expect(report.message.contains(ImportError.empty.localizedDescription))
        #expect(importer.takeReport() == nil)
    }

    @Test func filesWithoutAModelAreToldToo() async throws {
        let importer = importer()
        importer.add(files("Textures"))
        try await finish(importer)
        let report = try #require(importer.takeReport())
        #expect(report.title == "“Textures” can’t be imported." && !report.message.isEmpty)
        #expect(library.items.isEmpty)
    }

    /// Nobody reads a list of a hundred files.
    @Test func longListsAreCutShort() {
        let report = LibraryImport.Report((1...100).map { LibraryImport.Failure(file: "\($0).glb", reason: "Broken.") })
        #expect(report.title == "100 files can’t be imported.")
        #expect(report.message.contains("5.glb") && !report.message.contains("6.glb") && report.message.contains("95 more"))
    }

    @Test func moreFilesCanBeAddedMeanwhile() async throws {
        let importer = importer(slow: true), names = (10..<30).map { "C \($0)" }
        importer.add(names.map { URL(filePath: "/kit/\($0).glb") })
        // Files that are opened together arrive one by one.
        importer.add(files("B.glb"))
        while importer.done == 0 { try await Task.sleep(for: .milliseconds(5)) }
        importer.add(files("A.glb"))
        try await finish(importer)
        #expect(importer.total == 22 && importer.done == 22)
        // They line up behind the others. Nothing that is there already has to move.
        #expect(library.items.map(\.name) == ["B"] + names + ["A"])
        await library.reload()
        #expect(library.items.map(\.name) == ["B"] + names + ["A"])
    }

    @Test func anImportCanBeStopped() async throws {
        let importer = importer(slow: true)
        importer.add((0..<200).map { URL(filePath: "/kit/\($0).glb") })
        while importer.done < 3 { try await Task.sleep(for: .milliseconds(5)) }
        importer.stop()
        #expect(!importer.isRunning)
        let count = library.items.count
        #expect(count >= 3 && count < 60)
        try await Task.sleep(for: .milliseconds(200))
        #expect(library.items.count == count && importer.reports.isEmpty)
        // The next one starts from the beginning.
        importer.add(files("Tree.glb"))
        try await finish(importer)
        #expect(importer.total == 1 && library.items.first?.name == "Tree" && library.items.count == count + 1)
    }

    @Test func newObjectsComeBeforeOlderOnes() async throws {
        try await library.save(SamplePiece.crate.project, name: "Old")
        let importer = importer()
        importer.add(files("B.glb", "A.glb"))
        try await finish(importer)
        try await importer.save(SamplePiece.crate.project, name: "New")
        await library.reload()
        #expect(library.items.map(\.name) == ["New", "A", "B", "Old"])
    }

    @Test func objectsOfTheAppNeedNoTranslation() async throws {
        let place = TemporaryFolder(), file = place.url.appending(path: "Lamp.tile3d", directoryHint: .isDirectory)
        try ProjectPackage.write(SamplePiece.lamp.project).write(to: file, originalContentsURL: nil)
        try FileManager.default.createDirectory(at: place.url.appending(path: "Broken.tile3d"), withIntermediateDirectories: true)
        let importer = importer()
        importer.add([file, place.url.appending(path: "Broken.tile3d")], in: place)
        try await finish(importer)
        #expect(library.items.map(\.name) == ["Lamp"])
        #expect(importer.takeReport()?.title == "“Broken.tile3d” can’t be imported.")
        #expect(FileManager.default.fileExists(atPath: file.path(percentEncoded: false)))
    }

    /// Somebody may hand over their whole library.
    @Test func foldersWithObjectsOfTheApp() async throws {
        let theirs = TemporaryFolder(), shelf = ProjectStore(folder: theirs.url.appending(path: "Library", directoryHint: .isDirectory))
        for name in ["Lamp", "Crate"] { try await shelf.save(SamplePiece.crate.project, name: name) }
        let importer = importer()
        importer.add([theirs.url] + files("Tree.glb"))
        try await finish(importer)
        #expect(library.items.map(\.name) == ["Crate", "Lamp", "Tree"] && importer.reports.isEmpty)
    }

    /// A folder for dropped files is gone when nobody needs it any more, and has room for files with the same name.
    @Test func droppedFilesDoNotStay() async throws {
        var folder: TemporaryFolder? = TemporaryFolder(), files: [URL] = []
        for number in 1...2 {
            let file = URL.temporaryDirectory.appending(path: "Drop \(UUID().uuidString)").appending(path: "Tree.glb")
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data([UInt8(number)]).write(to: file)
            files.append(try #require(try folder?.take(file)))
        }
        #expect(Set(files).count == 2 && files.allSatisfy { $0.lastPathComponent == "Tree.glb" })
        #expect(try files.map { try Data(contentsOf: $0) } == [Data([1]), Data([2])])
        let importer = importer(slow: true), place = try #require(folder?.url)
        importer.add(files, in: folder)
        folder = nil
        #expect(FileManager.default.fileExists(atPath: place.path(percentEncoded: false)))
        try await finish(importer)
        #expect(library.items.map(\.name) == ["Tree", "Tree 2"])
        #expect(!FileManager.default.fileExists(atPath: place.path(percentEncoded: false)))
    }

    /// What another app hands over in a drag is a file of the system's own, which is gone right after.
    @MainActor @Test(.timeLimit(.minutes(1))) func droppedArchivesAreImported() async throws {
        let (file, place) = try ZipMaker.write([.init(name: "chair/scene.glb", data: ImportSample.glbCrate().glb)], named: "Chairs")
        let provider = try #require(NSItemProvider(contentsOf: file)), editor = Editor(document: ProjectDocument(project: .tileSet())), steps = editor.changeCount
        #expect(provider.registeredContentTypes.first == .zip && provider.registeredContentTypes.contains { type in ModelDrop.types.contains(where: type.conforms) })
        let folder = TemporaryFolder()
        let dropped = try await withCheckedThrowingContinuation { (answer: CheckedContinuation<URL, any Error>) in
            _ = provider.loadFileRepresentation(for: .zip) { @Sendable file, _, error in answer.resume(with: Result { try folder.take(file ?? { throw error ?? ImportError.unreadable }()) }) }
        }
        editor.place([dropped], in: folder, along: Ray(origin: SIMD3(3.5, 9, 2.5), direction: SIMD3(0, -1, 0)))
        while editor.changeCount == steps { try await Task.sleep(for: .milliseconds(10)) }
        #expect(editor.project.objects.map(\.name) == ["chair"])
        let bounds = try #require(editor.project.objects[0].bounds)
        #expect(bounds.min.x > 2.5 && bounds.max.x < 4.5 && bounds.min.z > 1.5 && bounds.max.z < 3.5)
        withExtendedLifetime(place) {}
    }

    /// Cards that come in while the folder is being read do not get lost.
    @Test func readingTheFolderMeanwhileDoesNoHarm() async throws {
        let importer = importer()
        importer.add((100..<160).map { URL(filePath: "/kit/\($0).glb") })
        var counts = [0]
        while importer.isRunning {
            await library.reload()
            #expect(library.items.count >= counts.last!)
            counts.append(library.items.count)
        }
        #expect(library.items.map(\.name) == (100..<160).map(String.init))
    }

    /// Kits often keep one texture beside all models. Whoever chooses only the models hears about it, once.
    @Test func missingTexturesAreTold() async throws {
        let importer = LibraryImport(into: library, find: { $0.map { ModelSource(file: $0) } }, read: { source in
            ImportedModel(name: source.name, project: .starter(), missing: source.name == "Tree" ? [] : ["colormap.png"])
        })
        importer.add(files("Tree.glb"))
        try await finish(importer)
        #expect(importer.note == nil && importer.reports.isEmpty)
        importer.add(files("Barrel.glb", "Crate.glb"))
        try await finish(importer)
        #expect(library.items.count == 3 && importer.reports.isEmpty && importer.note?.contains("colormap.png") == true)
        importer.add(files("Tree.glb"))
        #expect(importer.note == nil)
        try await finish(importer)
    }

    /// Whatever can be imported can also be opened from Files and from other apps.
    @Test func everyFormatOpensFromOtherApps() throws {
        let documents = try #require(Bundle.main.object(forInfoDictionaryKey: "CFBundleDocumentTypes") as? [[String: Any]])
        let declared = documents.flatMap { $0["LSItemContentTypes"] as? [String] ?? [] }.compactMap { UTType($0) }
        #expect(ModelDrop.types.count > 5 && ModelDrop.types.contains(.folder) && ModelDrop.types.contains(.zip) && !ModelDrop.types.contains(.image))
        for type in ModelDrop.types where type != .folder {
            #expect(!type.isDynamic && declared.contains { type.conforms(to: $0) }, "\(type)")
        }
        #expect(UTType(filenameExtension: "vox")?.conforms(to: .threeDContent) == true)
    }

    @Test func savedObjectsGetAPictureInTheBackground() async throws {
        let importer = importer()
        try await importer.save(SamplePiece.tree.project, name: "Tree")
        let tree = try #require(library.items.first)
        #expect(importer.arrival == tree.id && importer.reports.isEmpty)
        while library.picture(of: tree) == nil { try await Task.sleep(for: .milliseconds(10)) }
        #expect(library.picture(of: tree)?.size.width == 512)
        // A file is in the way of the folder.
        let blocked = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try Data([1]).write(to: blocked)
        let other = LibraryImport(into: ProjectStore(folder: blocked))
        await #expect(throws: (any Error).self) { try await other.save(SamplePiece.tree.project, name: "Tree") }
    }

    @Test func filesCanBeReadWithoutTheLibrary() async throws {
        let importer = importer()
        let models = try #require(await importer.models(in: files("Tree.glb", "bad.glb", "Crate.glb"), limit: 3))
        #expect(models.map(\.name) == ["Crate", "Tree"] && library.items.isEmpty)
        #expect(importer.takeReport()?.title == "“bad.glb” can’t be imported.")
        #expect(await importer.models(in: files("Tree.glb", "bad.glb", "Crate.glb"), limit: 2) == nil && importer.reports.isEmpty)
    }
}
