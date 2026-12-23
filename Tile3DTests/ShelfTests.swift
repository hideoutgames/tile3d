import Foundation
import Testing
@testable import Tile3D

@MainActor
struct ShelfTests {
    /// Names may contain spaces and letters that addresses write differently.
    @Test func keepsThingsWithTheSameName() throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        let shelf = Shelf(folder: folder), model = SamplePiece.crate.project
        for _ in 0..<3 { try shelf.save(model, name: "Große Kiste") }
        #expect(shelf.items.map(\.name) == ["Große Kiste", "Große Kiste 2", "Große Kiste 3"])
        shelf.rename(shelf.items[0], to: "Große Kiste 2")
        #expect(shelf.items.map(\.name) == ["Große Kiste 2", "Große Kiste 2 2", "Große Kiste 3"])
        #expect(shelf.items.allSatisfy { shelf.preview(of: $0) != nil })
        shelf.delete(shelf.items[2])
        #expect(shelf.items.count == 2)
    }
    /// The library belongs to the people who use it. The app only brings templates, and the clouds of its main menu.
    @Test func theLibraryStartsEmpty() {
        let names = (Bundle.main.urls(forResourcesWithExtension: StarterFile.pathExtension, subdirectory: nil) ?? []).map { $0.deletingPathExtension().lastPathComponent }
        #expect(Set(names) == Set(StarterScene.allCases.map(\.rawValue) + ["cloud"]))
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        #expect(Shelf(folder: folder).items.isEmpty)
        // Small libraries take little room.
        #expect(LibraryView.height(for: 0) < LibraryView.height(for: 1) && LibraryView.height(for: 1) == LibraryView.height(for: 3))
        #expect(LibraryView.height(for: 4) > LibraryView.height(for: 3))
    }
}
