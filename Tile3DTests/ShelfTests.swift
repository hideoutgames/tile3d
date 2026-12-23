import Foundation
import Testing
import UIKit
@testable import Tile3D

@MainActor @Suite(.timeLimit(.minutes(1)))
struct ShelfTests {
    private let folder = URL.temporaryDirectory.appending(path: "ShelfTests-\(UUID().uuidString)", directoryHint: .isDirectory)

    /// The library belongs to the people who use it. The app only brings templates, and the clouds of its main menu.
    @Test func theLibraryStartsEmpty() {
        let names = (Bundle.main.urls(forResourcesWithExtension: StarterFile.pathExtension, subdirectory: nil) ?? []).map { $0.deletingPathExtension().lastPathComponent }
        #expect(Set(names) == Set(StarterScene.allCases.map(\.rawValue) + ["cloud"]))
        #expect(ProjectStore(folder: folder).items.isEmpty)
        // Small libraries take little room.
        #expect(LibraryView.height(for: 0) < LibraryView.height(for: 1) && LibraryView.height(for: 1) == LibraryView.height(for: 3))
        #expect(LibraryView.height(for: 4) > LibraryView.height(for: 3))
    }

    /// Names may contain spaces and letters that addresses write differently. The folder appears with the first thing in it.
    @Test func keepsThingsWithTheSameName() async throws {
        let shelf = ProjectStore(folder: folder), model = SamplePiece.crate.project
        for _ in 0..<3 { try await shelf.save(model, name: "Große Kiste") }
        #expect(shelf.items.map(\.name) == ["Große Kiste 3", "Große Kiste 2", "Große Kiste"])
        #expect(shelf.items(in: .name).map(\.name) == ["Große Kiste", "Große Kiste 2", "Große Kiste 3"])
        let renamed = try await shelf.rename(shelf.items[2], to: "Große Kiste 2")
        #expect(renamed.name == "Große Kiste 4" && shelf.items(in: .name).last == renamed)
        try shelf.delete(shelf.items[0])
        #expect(shelf.items(in: .name).map(\.name) == ["Große Kiste 2", "Große Kiste 4"])
    }

    /// A copy is as old as its original for the file system, and would go back to it as soon as the folder is read again.
    @Test func copiesStayInFront() async throws {
        let shelf = ProjectStore(folder: folder)
        for name in ["Crate", "Barrel", "Tree"] { try await shelf.save(SamplePiece.crate.project, name: name) }
        let copy = try shelf.duplicate(#require(shelf.items.last))
        await shelf.reload()
        #expect(shelf.items.map(\.name) == ["Crate 2", "Tree", "Barrel", "Crate"] && shelf.items.first == copy)
    }

    @Test func aProjectCanStartWithAnObject() async throws {
        let shelf = ProjectStore(folder: folder.appending(path: "Library")), projects = ProjectStore(folder: folder)
        let object = try await shelf.save(SamplePiece.cat.project, name: "Cat")
        let project = try projects.duplicate(object)
        #expect(projects.items == [project] && shelf.items == [object])
        #expect(try ProjectPackage.read(FileWrapper(url: project.url)).objects.map(\.name) == ["Cat"])
    }

    /// Whatever its age is, people look for it at the beginning.
    @Test func projectsFromElsewhereComeFirst() async throws {
        let old = TemporaryFolder(), file = old.url.appending(path: "Old.tile3d", directoryHint: .isDirectory), projects = ProjectStore(folder: folder)
        try ProjectPackage.write(SamplePiece.crate.project).write(to: file, originalContentsURL: nil)
        ProjectStore.setModificationDate(.now.addingTimeInterval(-1e6), of: file)
        try await projects.save(SamplePiece.crate.project, name: "New")
        try projects.add([PackedProject(name: "Old", file: file)])
        await projects.reload()
        #expect(projects.items.map(\.name) == ["Old", "New"])
    }

    /// Somebody may import a kit with hundreds of models.
    @Test func hundredsOfObjects() async throws {
        var shelf = ProjectStore(folder: folder, pictureSize: 64)
        let crate = try await shelf.save(SamplePiece.crate.project, name: "Crate"), clock = ContinuousClock()
        for number in 0..<300 { try FileManager.default.copyItem(at: crate.url, to: folder.appending(path: "Object \(number * 7919 % 1000).tile3d", directoryHint: .isDirectory)) }
        #expect(clock.measure { shelf = ProjectStore(folder: folder, pictureSize: 64) } < .milliseconds(100))
        #expect(shelf.items.count == 301)
        // Sorting is only done once, because the main menu asks all the time.
        let first = shelf.items(in: .name)
        #expect(first[1].name.localizedStandardCompare(first[2].name) == .orderedAscending)
        #expect(clock.measure { for _ in 0..<100 { _ = shelf.items(in: .name) } } < .milliseconds(5))
        for item in first { _ = shelf.picture(of: item) }
        while shelf.picture(of: first[300]) == nil { try await Task.sleep(for: .milliseconds(5)) }
        #expect(shelf.picture(of: first[300])?.size.width == 64)
        #expect(try clock.measure { try shelf.delete(Array(first.dropFirst())) } < .milliseconds(400))
        #expect(shelf.items.map(\.name) == ["Crate"])
        await shelf.reload()
        #expect(shelf.items.map(\.name) == ["Crate"])
    }
}
