import Foundation
import Testing
import UIKit
@testable import Tile3D

/// The pictures on the cards in the main menu.
@MainActor @Suite(.timeLimit(.minutes(1)))
struct ProjectPictureTests {
    private let folder = URL.temporaryDirectory.appending(path: "ProjectPictureTests-\(UUID().uuidString)", directoryHint: .isDirectory)

    /// Projects that only consist of a file and a picture in one color, because nothing else matters here.
    private func fill(_ count: Int, side: Int = 64, isSaved: (Int) -> Bool = { _ in true }) throws -> ProjectStore {
        for number in 0..<count {
            let place = folder.appending(path: "Project \(number).tile3d", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
            try JSONEncoder().encode(Project(layers: [ModelLayer(name: "")], sheets: [], palette: [])).write(to: place.appending(path: ProjectPackage.projectFile))
            if isSaved(number) { try PixelImage(width: side, height: side, fill: RGBA(r: UInt8(number), g: 90, b: 160, a: 255)).pngData.write(to: place.appending(path: ProjectPackage.previewFile)) }
            ProjectStore.setModificationDate(.now.addingTimeInterval(Double(-number) * 60), of: place)
        }
        return ProjectStore(folder: folder)
    }

    /// Whoever builds the menu keeps the main thread busy. Pictures that were asked for before are there all the same.
    @Test func picturesArriveWhileTheMainThreadIsBusy() throws {
        let store = try fill(12, side: 512), clock = ContinuousClock(), start = clock.now
        store.pictures.prepare(store.items, .userInitiated)
        // Nothing here lets anybody else use the main thread.
        while store.items.contains(where: { store.picture(of: $0) == nil }), clock.now - start < .seconds(10) { Thread.sleep(forTimeInterval: 0.002) }
        #expect(store.items.allSatisfy { store.picture(of: $0) != nil && !store.isEmpty($0) })
    }

    @Test func newPicturesShowBeforeTheProjectIsSaved() async throws {
        let store = ProjectStore(folder: folder), item = try await store.save(SamplePiece.crate.project, name: "Crate"), file = ProjectFile(item.url)
        while store.picture(of: item) == nil { try await Task.sleep(for: .milliseconds(5)) }
        let old = try #require(store.picture(of: item))
        #expect(await file.openProject())
        let session = ProjectSession(file: file, item: item, store: store)
        session.editor.changeMesh { $0.updateVertices($0.vertices.indices) { $1.position.y *= 3 } }
        var early: UIImage?
        let watch = Task {
            while !Task.isCancelled, early == nil {
                // As long as the list has the old date, nothing new is on disk.
                if store.items.first?.modified == item.modified, let now = store.picture(of: item), now !== old { early = now }
                try? await Task.sleep(for: .milliseconds(1))
            }
        }
        #expect(await session.close())
        watch.cancel()
        #expect(early != nil)
        // What was saved is the same picture.
        let saved = try #require(store.items.first)
        #expect(saved.modified > item.modified)
        while store.picture(of: saved) === early { try await Task.sleep(for: .milliseconds(5)) }
        #expect(store.picture(of: saved)?.pngData()?.count == early?.pngData()?.count)
    }

    /// The app only draws a missing picture once, and only once finds out that there is nothing to draw.
    @Test func missingPicturesAreDrawnOnce() async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var store = ProjectStore(folder: folder)
        // A whole number of seconds, because a date that is set by hand loses the finest parts of it.
        let date = Date(timeIntervalSinceReferenceDate: 800_000_000)
        for (name, project) in [("Tower", try #require(StarterScene.tower.open())), ("Empty", .tileSet())] { ProjectStore.setModificationDate(date, of: try store.create(project, name: name).url) }
        store = ProjectStore(folder: folder)
        let tower = try #require(store.item(named: "Tower")), empty = try #require(store.item(named: "Empty"))
        while store.picture(of: tower) == nil || store.picture(of: empty) != nil || !store.isEmpty(empty) { try await Task.sleep(for: .milliseconds(10)) }
        for item in [tower, empty] { while case .missing = DrawnPictures.find(item) { try await Task.sleep(for: .milliseconds(10)) } }
        // The next start finds both without looking into the projects.
        for item in [tower, empty] { try FileManager.default.removeItem(at: item.url.appending(path: "Images")) }
        for item in [tower, empty] { ProjectStore.setModificationDate(date, of: item.url) }
        store = ProjectStore(folder: folder)
        #expect(store.items.allSatisfy { $0.modified == date })
        while store.picture(of: tower) == nil || store.picture(of: empty) != nil || !store.isEmpty(empty) { try await Task.sleep(for: .milliseconds(10)) }
        #expect(store.picture(of: tower)?.size.width == 512)
        // Another version of the project needs another picture.
        guard case .missing = DrawnPictures.find(ProjectItem(url: tower.url, modified: .now)) else { Issue.record("A picture of an older version was taken"); return }
    }

    /// Somebody can take everything out of a project again. Its card must not show what was there.
    @Test func emptiedProjectsLoseTheirPicture() async throws {
        let store = ProjectStore(folder: folder), item = try await store.save(SamplePiece.crate.project, name: "Crate"), file = ProjectFile(item.url)
        while store.picture(of: item) == nil { try await Task.sleep(for: .milliseconds(5)) }
        #expect(await file.openProject())
        let session = ProjectSession(file: file, item: item, store: store)
        session.editor.changeMesh { $0.removeFaces(Set($0.faces.indices)) }
        #expect(await session.close())
        let saved = try #require(store.items.first)
        while store.picture(of: saved) != nil || !store.isEmpty(saved) { try await Task.sleep(for: .milliseconds(5)) }
    }

    /// Many projects do not fit into memory at once. Those on screen stay, and whoever scrolls finds the next ones there.
    @Test func picturesOnScreenStay() async throws {
        let store = try fill(150, side: 16), items = store.items, seen = Array(items.prefix(20))
        for item in seen { while store.picture(of: item) == nil { try await Task.sleep(for: .milliseconds(1)) } }
        store.pictures.prepare(items)
        for item in items.dropFirst(20).prefix(3) { store.preparePictures(after: item, in: items) }
        #expect(seen.allSatisfy { store.picture(of: $0) != nil })
        // Scrolling to the end brings everything along.
        for item in items {
            store.preparePictures(after: item, in: items)
            while store.picture(of: item) == nil { try await Task.sleep(for: .milliseconds(1)) }
        }
        #expect(items.suffix(20).allSatisfy { store.picture(of: $0) != nil })
    }
}
