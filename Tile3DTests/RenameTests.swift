import Foundation
import Testing
import UIKit
import simd
@testable import Tile3D

/// Giving a project another name while it is open.
@MainActor @Suite(.serialized, .timeLimit(.minutes(1)))
struct RenameTests {
    private let store: ProjectStore

    init() throws {
        let folder = URL.temporaryDirectory.appending(path: "RenameTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        store = ProjectStore(folder: folder, defaults: UserDefaults(suiteName: folder.lastPathComponent))
    }

    private func open(_ item: ProjectItem) async throws -> ProjectSession {
        let file = ProjectFile(item.url)
        #expect(await file.openProject())
        return ProjectSession(file: file, item: item, store: store)
    }

    private func draw(_ session: ProjectSession, at x: Float) {
        let sheet = session.editor.project.sheets[0].id
        session.editor.change { $0.layers[0].mesh.addBlock(at: SIMD3(x, 0, 0), size: 1, uv: { _ in [SIMD2(0, 16), SIMD2(16, 16), SIMD2(16, 0), .zero] }, sheet: sheet) }
    }

    private func settle(_ session: ProjectSession) async throws {
        for _ in 0..<100 where session.name != session.item.name { try await Task.sleep(for: .milliseconds(20)) }
        // The file and the document agree about the place.
        #expect(session.file.fileURL.standardizedFileURL == session.item.url.standardizedFileURL)
    }

    private func names() throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: store.folder.path(percentEncoded: false)).filter { !$0.hasPrefix(".") }.sorted() }

    private func expectFine(_ session: ProjectSession, named name: String, faces: Int, _ comment: String) async throws {
        try await settle(session)
        #expect(session.editor.problem == nil, "\(comment): \(session.editor.problem?.message ?? "")")
        #expect(session.problem == nil, "\(comment): \(session.problem?.message ?? "")")
        #expect(session.name == name && session.item.name == name, "\(comment)")
        #expect(await session.close(), "\(comment)")
        #expect(try names() == ["\(name).tile3d"], "\(comment)")
        #expect(try ProjectPackage.read(FileWrapper(url: session.item.url)).layers[0].mesh.faces.count == faces, "\(comment)")
    }

    @Test func theFieldHandsOverTheNameTwice() async throws {
        let session = try await open(try store.create(.starter(), name: "Untitled"))
        session.name = "Tower"
        session.name = "Tower"
        try await expectFine(session, named: "Tower", faces: 0, "twice")
    }

    @Test func aChangeThatIsNotSavedYet() async throws {
        let session = try await open(try store.create(.starter(), name: "Untitled"))
        draw(session, at: 0)
        session.name = "Tower"
        draw(session, at: 3)
        try await expectFine(session, named: "Tower", faces: 12, "unsaved")
    }

    @Test func whileItIsBeingSaved() async throws {
        let session = try await open(try store.create(.starter(), name: "Untitled"))
        for round in 0..<6 {
            draw(session, at: Float(round) * 3)
            async let saved = session.save()
            session.name = "Tower \(round + 10)"
            _ = await saved
            draw(session, at: Float(round) * 3 + 100)
            #expect(await session.save())
            #expect(session.editor.project.layers[0].mesh.faces.count == (round + 1) * 12)
        }
        try await expectFine(session, named: "Tower 15", faces: 72, "saving")
    }

    /// Another app or another device has changed the file. That is news, unlike everything that this app has saved itself.
    @Test func changesFromElsewhereStillArrive() async throws {
        let item = try store.create(.starter(), name: "Untitled"), session = try await open(item)
        session.name = "Tower"
        try await settle(session)
        var other = session.editor.project
        other.objects[0].name = "Theirs"
        let place = session.item.url, package = try ProjectPackage.write(other)
        try await Task.detached {
            var problem: NSError?
            NSFileCoordinator().coordinate(writingItemAt: place, options: .forReplacing, error: &problem) { try? package.write(to: $0, options: .atomic, originalContentsURL: nil) }
            if let problem { throw problem }
        }.value
        for _ in 0..<200 where session.editor.project.objects[0].name != "Theirs" { try await Task.sleep(for: .milliseconds(20)) }
        #expect(session.editor.project.objects[0].name == "Theirs")
        #expect(await session.close())
    }

    /// Closing has to wait for the new name, too.
    @Test func closingRightAfterwards() async throws {
        let session = try await open(try store.create(.starter(), name: "Untitled"))
        draw(session, at: 0)
        session.name = "Tower"
        #expect(await session.close())
        try await settle(session)
        #expect(try names() == ["Tower.tile3d"] && session.editor.problem == nil && session.problem == nil)
        #expect(try ProjectPackage.read(FileWrapper(url: session.item.url)).layers[0].mesh.faces.count == 6)
    }

    /// Another project with that name stays what it is.
    @Test func aNameThatIsTakenGetsANumber() async throws {
        try store.create(.tileSet(), name: "Tower")
        let session = try await open(try store.create(.starter(), name: "Untitled"))
        session.name = "Tower"
        try await settle(session)
        #expect(session.name == "Tower 2" && session.editor.problem == nil)
        #expect(await session.close())
        #expect(try names() == ["Tower 2.tile3d", "Tower.tile3d"])
    }

    /// The old name comes back when the new one is impossible.
    @Test func aNameThatDoesNotWork() async throws {
        let session = try await open(try store.create(.starter(), name: "Untitled"))
        session.name = String(repeating: "x", count: 300)
        #expect(session.name.count == 300)
        for _ in 0..<100 where session.editor.problem == nil { try await Task.sleep(for: .milliseconds(20)) }
        try await Task.sleep(for: .milliseconds(20))
        #expect(session.name == "Untitled" && session.editor.problem != nil)
        // The next one works, and so does saving.
        draw(session, at: 0)
        (session.editor.problem, session.name) = (nil, "Tower")
        try await expectFine(session, named: "Tower", faces: 6, "after a failure")
    }

    @Test func oneNameAfterTheOther() async throws {
        let session = try await open(try store.create(.starter(), name: "Untitled"))
        draw(session, at: 0)
        session.name = "Tower"
        session.name = "Castle"
        try await expectFine(session, named: "Castle", faces: 6, "two names")
    }
}
