import Foundation
import Testing
@testable import Tile3D

@MainActor
struct ShelfTests {
    /// Names may contain spaces and letters that addresses write differently.
    @Test func keepsThingsWithTheSameName() throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        let shelf = Shelf(folder: folder), model = try #require(StarterObject.crate.open())
        for _ in 0..<3 { try shelf.save(model, name: "Große Kiste") }
        #expect(shelf.items.map(\.name) == ["Große Kiste", "Große Kiste 2", "Große Kiste 3"])
        shelf.rename(shelf.items[0], to: "Große Kiste 2")
        #expect(shelf.items.map(\.name) == ["Große Kiste 2", "Große Kiste 2 2", "Große Kiste 3"])
        #expect(shelf.items.allSatisfy { shelf.preview(of: $0) != nil })
        shelf.delete(shelf.items[2])
        #expect(shelf.items.count == 2)
    }
}
