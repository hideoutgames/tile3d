import Foundation
import simd
import Testing
import UIKit
@testable import Tile3D

/// Exports that go into the same folder again and again.
@MainActor final class ExportPlaceTests {
    private let folder: URL, editor: Editor
    private var export: ExportController { editor.export }

    init() throws {
        folder = URL.temporaryDirectory.appending(path: "Props-\(UUID().uuidString.prefix(6))", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        editor = Editor(document: ProjectDocument(project: Project.starter().withFirstCube()))
        editor.mode = .export
        (export.kind, export.destination) = (.model, .haptic)
    }

    deinit { try? FileManager.default.removeItem(at: folder) }

    private func finish(_ export: ExportController) async throws {
        for _ in 0..<400 where export.isWorking { try await Task.sleep(for: .milliseconds(10)) }
        #expect(!export.isWorking)
    }

    private func run(_ name: String = "Rock") async throws {
        export.start(named: name)
        try await finish(export)
    }

    /// The one that repeats an export belongs to nobody, so only its note tells when it is done.
    private func again(_ name: String = "Rock") async throws -> String? {
        editor.notice = nil
        editor.exportAgain(name)
        for _ in 0..<400 where editor.notice == nil && editor.problem == nil { try await Task.sleep(for: .milliseconds(10)) }
        return note
    }

    private var note: String? { editor.notice.map { String(localized: $0.text) } }
    private var files: [String] { ((try? FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false))) ?? []).sorted() }
    private func contents(_ name: String) -> Data? { try? Data(contentsOf: folder.appending(path: name)) }

    private func raise() {
        editor.change { $0.layers[0].mesh.updateVertices([0]) { $1.position.y += 0.25 } }
        editor.endMoment()
    }

    @Test func oneTapDoesItAgain() async throws {
        #expect(editor.lastExport(of: "Rock") == nil)
        try await run()
        // Without a folder, the share sheet asks.
        #expect(export.sharedFile?.urls.map(\.lastPathComponent) == ["Rock.glb"] && files.isEmpty)
        export.sharedFile = nil

        editor.exportPlace = ExportPlaces.shared.add(folder)
        #expect(editor.lastExport(of: "Rock") == nil)
        try await run()
        #expect(export.sharedFile == nil && files == ["Rock.glb"] && note == "Saved in “\(folder.lastPathComponent)”")
        let first = try #require(contents("Rock.glb"))

        // The panel may show something else by now, and the editor another mode.
        (export.kind, export.destination) = (.picture, .unity)
        editor.mode = .model
        let same = try await again()
        #expect(same == "Already up to date" && contents("Rock.glb") == first)
        raise()
        let changed = try await again()
        #expect(changed == "Saved in “\(folder.lastPathComponent)”")
        #expect(contents("Rock.glb") != first && files == ["Rock.glb"])
        #expect(export.kind == .picture && export.destination == .unity && editor.mode == .model)

        // It is still there when the project is opened the next time, which knows nothing about the place.
        let memory = try JSONEncoder().encode(editor.toolMemory), written = String(decoding: memory, as: UTF8.self)
        #expect(!written.contains(folder.lastPathComponent) && !written.contains("bookmark"))
        let next = Editor(document: ProjectDocument(project: editor.project))
        next.toolMemory = try JSONDecoder().decode(ToolMemory.self, from: memory)
        #expect(next.lastExport(of: "Rock")?.settings.format == .glb && next.lastExport(of: "Rock")?.destination == .haptic)
    }

    /// Something of somebody else may have the same name.
    @Test func otherFilesAreSafe() async throws {
        let other = Data("from another app".utf8)
        try other.write(to: folder.appending(path: "Rock.glb"))
        editor.exportPlace = ExportPlaces.shared.add(folder)
        try await run()
        #expect(export.asksAboutStrangers && export.strangers == ["Rock.glb"] && contents("Rock.glb") == other && editor.lastExport(of: "Rock") == nil && export.errorMessage == nil)
        export.asksAboutStrangers = false
        export.replaceStrangers()
        try await finish(export)
        #expect(!export.asksAboutStrangers && contents("Rock.glb") != other && editor.lastExport(of: "Rock") != nil)
        // From now on it belongs to the project.
        raise()
        try await run()
        #expect(!export.asksAboutStrangers)
    }

    /// The same question comes up in every mode, when an object has the name of a file that is there already.
    @Test func oneTapAsksAsWell() async throws {
        editor.exportPlace = ExportPlaces.shared.add(folder)
        addTree()
        export.subject = .each
        try await run()
        let other = Data("from another app".utf8)
        try other.write(to: folder.appending(path: "Bush.glb"))
        editor.change { $0.objects[$0.objects.count - 1].name = "Bush" }
        editor.endMoment()
        editor.mode = .model
        editor.exportAgain("Rock")
        let again = try #require(editor.repeatedExport)
        // A second tap in the meantime does nothing.
        editor.exportAgain("Rock")
        #expect(editor.repeatedExport === again)
        try await finish(again)
        #expect(again.asksAboutStrangers && again.strangers == ["Bush.glb"] && contents("Bush.glb") == other && !export.asksAboutStrangers && editor.problem == nil)
        again.asksAboutStrangers = false
        again.replaceStrangers()
        try await finish(again)
        #expect(contents("Bush.glb") != other && note == "Saved in “\(folder.lastPathComponent)”")
    }

    /// People go over to the app that waits for the file, and close the project before.
    @Test func aClosedProjectIsStillExported() async throws {
        weak var closed: Editor?
        do {
            let editor = Editor(document: ProjectDocument(project: Project.starter().withFirstCube()))
            closed = editor
            (editor.export.kind, editor.export.destination) = (.model, .haptic)
            editor.exportPlace = ExportPlaces.shared.add(folder)
            editor.export.start(named: "Rock")
            try await finish(editor.export)
            try FileManager.default.removeItem(at: folder.appending(path: "Rock.glb"))
            editor.exportAgain("Rock")
        }
        for _ in 0..<400 where closed != nil || files.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        #expect(files == ["Rock.glb"] && closed == nil)
    }

    /// Choosing a folder once more, or for another project, does not make it forget what came from where.
    @Test func theSameFolderIsKnown() async throws {
        editor.exportPlace = ExportPlaces.shared.add(folder)
        try await run()
        let place = editor.exportPlace, other = Editor(document: ProjectDocument(project: editor.project))
        editor.exportPlace = nil
        editor.exportPlace = ExportPlaces.shared.add(folder)
        #expect(editor.exportPlace == place && editor.lastExport(of: "Rock") != nil)
        raise()
        try await run()
        #expect(!export.asksAboutStrangers)

        other.exportPlace = ExportPlaces.shared.add(folder)
        #expect(other.exportPlace == place && other.lastExport(of: "Tree") == nil)
        (other.export.kind, other.export.destination) = (.model, .blender)
        other.export.start(named: "Tree")
        try await finish(other.export)
        #expect(files == ["Rock.glb", "Tree.glb"] && editor.lastExport(of: "Rock")?.destination == .haptic && other.lastExport(of: "Tree")?.destination == .blender)
    }

    /// On another device, or after somebody has moved the files, nothing is lost by writing the same once more.
    @Test func identicalFilesNeedNoQuestion() async throws {
        editor.exportPlace = ExportPlaces.shared.add(folder)
        try await run()
        let second = folder.appending(path: "Moved", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: second, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: folder.appending(path: "Rock.glb"), to: second.appending(path: "Rock.glb"))
        editor.exportPlace = ExportPlaces.shared.add(second)
        #expect(editor.lastExport(of: "Rock") == nil)
        try await run()
        #expect(!export.asksAboutStrangers && note == "Already up to date" && editor.lastExport(of: "Rock") != nil)
        raise()
        try await run()
        #expect(!export.asksAboutStrangers && note == "Saved in “Moved”")
    }

    /// A copy of a project knows the folder, and must not replace what the first one has put there.
    @Test func copiesOfAProjectHaveTheirOwnFiles() async throws {
        editor.exportPlace = ExportPlaces.shared.add(folder)
        try await run()
        let first = contents("Rock.glb")
        raise()
        #expect(editor.lastExport(of: "Rock 2") == nil)
        editor.exportAgain("Rock 2")
        try await Task.sleep(for: .milliseconds(150))
        #expect(files == ["Rock.glb"] && contents("Rock.glb") == first)
        try await run("Rock 2")
        #expect(files == ["Rock 2.glb", "Rock.glb"] && contents("Rock.glb") == first)
        // Objects have the same names in both, so somebody has to say yes.
        addTree()
        export.subject = .each
        try await run()
        let tree = try #require(contents("Tree.glb"))
        raise()
        try await run("Rock 2")
        #expect(export.asksAboutStrangers && export.strangers.contains("Tree.glb") && contents("Tree.glb") == tree)
    }

    private func addTree() {
        editor.change { project in
            var tree = SceneObject(name: "Tree", layers: project.layers)
            tree.layers[0].id = UUID()
            project.add(tree)
        }
        editor.endMoment()
    }

    @Test func aLostFolderIsReported() async throws {
        editor.exportPlace = ExportPlaces.shared.add(folder)
        try await run()
        try FileManager.default.removeItem(at: folder)
        let lost = try await again()
        #expect(lost == nil)
        #expect(editor.problem?.message.contains("Choose another one") == true)
        editor.problem = nil
        try await run()
        #expect(export.errorMessage?.contains(folder.lastPathComponent) == true && editor.problem == nil && export.sharedFile == nil)
    }

    /// Out to a drawing app and back, without choosing the file ever again.
    @Test func exportedSheetsAreFollowed() async throws {
        editor.exportPlace = ExportPlaces.shared.add(folder)
        export.kind = .sheets
        try await run()
        let sheet = editor.project.sheets[0], name = try #require(files.first), file = folder.appending(path: name)
        defer { SheetFiles.shared.forget(sheet.id) }
        #expect(files.count == 1 && SheetFiles.shared.name(of: sheet.id) == name && SheetFiles.shared.follows(sheet.id))
        var picture = sheet.composite
        picture[3, 3] = RGBA(r: 1, g: 2, b: 3, a: 255)
        try picture.pngData.write(to: file, options: .atomic)
        await editor.followFiles()
        editor.endMoment()
        #expect(editor.project.sheets[0].composite[3, 3] == picture[3, 3])
        // Writing it from here is no news for the sheet.
        editor.change { $0.sheets[0].layers[0].image[5, 5] = RGBA(r: 9, g: 9, b: 9, a: 255) }
        editor.endMoment()
        let steps = editor.document.history.stateCount
        _ = try await again()
        await editor.followFiles()
        editor.endMoment()
        let written = try #require(contents(name))
        #expect(editor.document.history.stateCount == steps && PixelImage(data: written)?[5, 5] == RGBA(r: 9, g: 9, b: 9, a: 255))
    }

    @Test func symbolsExist() { #expect([ExportAgainButton.symbol, "folder", "checkmark"].allSatisfy { UIImage(systemName: $0) != nil }) }
}
