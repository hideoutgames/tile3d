import CoreGraphics
import Foundation
import Testing
import UIKit
@testable import Tile3D

/// Sheets that take over what somebody changes in their files, such as in a drawing app beside this one.
@MainActor final class SheetFollowingTests {
    private static let red = RGBA(r: 220, g: 40, b: 30, a: 255), blue = RGBA(r: 20, g: 60, b: 210, a: 255), green = RGBA(r: 30, g: 180, b: 70, a: 255)

    private let folder: URL, file: URL, links: SheetFiles, editor: Editor
    /// What the other app shows.
    private var picture = SheetFollowingTests.start

    /// Two tiles by two, with a color for each pixel that no other one has.
    private static var start: PixelImage {
        let pixels = (0..<1024).map { (index: Int) -> RGBA in RGBA(r: UInt8(index % 32 * 6), g: UInt8(index / 32 * 6), b: 90, a: 255) }
        return PixelImage(width: 32, height: 32, pixels: pixels)
    }

    init() throws {
        folder = URL.temporaryDirectory.appending(path: "Following-\(UUID().uuidString)", directoryHint: .isDirectory)
        file = folder.appending(path: "Tiles.png")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        links = SheetFiles(defaults: UserDefaults(suiteName: "Following-\(UUID().uuidString)")!, versions: FileVersions(folder: folder.appending(path: "Versions")))
        var project = Project.starter()
        project.sheets = [Sheet(name: "Tiles", image: picture, tileSize: 16)]
        editor = Editor(document: ProjectDocument(project: project))
        try picture.pngData.write(to: file)
        links.note(file, for: project.sheets[0].id)
    }

    deinit { try? FileManager.default.removeItem(at: folder) }

    private var sheet: Sheet { editor.project.sheets[0] }
    private func color(_ x: Int, _ y: Int) -> RGBA { sheet.composite[x, y] }
    private var lastStep: String? { editor.document.history.states[editor.document.history.position].name.map { String(localized: $0.title) } }

    private func save(_ change: (inout PixelImage) -> Void) throws {
        change(&picture)
        try picture.pngData.write(to: file, options: .atomic)
    }

    /// Paints in this app.
    private func paint(_ x: Int, _ y: Int, _ color: RGBA) {
        editor.change { $0.sheets[0].layers[0].image[x, y] = color }
        editor.endMoment()
    }

    private func follow() async {
        await editor.followFiles(links: links)
        editor.endMoment()
    }

    @Test func bothSidesKeepWhatTheyPaint() async throws {
        let original = picture
        await follow()
        #expect(!editor.canUndo && links.follows(sheet.id))
        paint(5, 5, Self.green)
        try save { $0[1, 1] = Self.red }
        await follow()
        #expect(color(1, 1) == Self.red && color(5, 5) == Self.green && lastStep == "Reload")
        #expect(editor.notice.map { String(localized: $0.text) } == "“Tiles” Updated")

        // One step takes it back, and it does not come again.
        editor.undo()
        #expect(color(1, 1) == original[1, 1] && color(5, 5) == Self.green)
        await follow()
        #expect(color(1, 1) == original[1, 1])
        // The next one only brings what is new in it.
        try save { $0[2, 2] = Self.blue }
        await follow()
        #expect(color(2, 2) == Self.blue && color(1, 1) == original[1, 1] && color(5, 5) == Self.green)
        // Where both have painted, the file was later.
        try save { $0[5, 5] = Self.blue }
        await follow()
        #expect(color(5, 5) == Self.blue)

        // Reload shows the file the way it is.
        paint(6, 6, Self.green)
        await editor.reloadSheet(links: links)
        editor.endMoment()
        #expect(sheet.composite.pixels == picture.pixels)
        editor.notice = nil
        await follow()
        #expect(editor.notice == nil)
    }

    /// Nobody knows what is new in a file before somebody has looked into it once.
    @Test func theFirstLookChangesNothing() async throws {
        try save { $0[1, 1] = Self.red }
        await follow()
        #expect(!editor.canUndo && editor.sheetVersions.count == 1)
        try save { $0[2, 2] = Self.blue }
        await follow()
        #expect(color(2, 2) == Self.blue && color(1, 1) != Self.red)
    }

    @Test func brokenFilesAreTriedAgain() async throws {
        await follow()
        picture[1, 1] = Self.red
        let data = picture.pngData
        try data.prefix(data.count / 2).write(to: file)
        await follow()
        #expect(!editor.canUndo && editor.problem == nil)
        try data.write(to: file)
        await follow()
        #expect(color(1, 1) == Self.red)
        // Without the file, everything stays, and it may come back.
        try FileManager.default.removeItem(at: file)
        await follow()
        #expect(color(1, 1) == Self.red && editor.problem == nil && links.name(of: sheet.id) == "Tiles.png")
        try save { $0[3, 3] = Self.blue }
        await follow()
        #expect(color(3, 3) == Self.blue)
    }

    /// Whatever is missing at the end of a picture is no change, in any kind of file.
    @Test func onlyWholePicturesCount() async throws {
        let noise = PixelImage(width: 200, height: 200, pixels: (0..<40_000).map { (index: Int) -> RGBA in RGBA(r: UInt8(index &* 7919 % 251), g: UInt8(index % 253), b: 90, a: 255) })
        var kinds: [(String, Data?)] = []
        for (name, image) in [("small", UIImage(cgImage: picture.cgImage)), ("large", UIImage(cgImage: noise.cgImage))] {
            kinds += [("\(name) PNG", image.pngData()), ("\(name) JPEG", image.jpegData(compressionQuality: 0.9)), ("\(name) HEIC", image.heicData())]
        }
        for (name, data) in kinds {
            let data = try #require(data)
            let whole = try? await PixelImage.forSheet(data)
            #expect(whole != nil, "\(name)")
            for share in [0.05, 0.3, 0.6, 0.9, 0.99] {
                let part = try? await PixelImage.forSheet(data.prefix(Int(Double(data.count) * share)))
                #expect(part?.image.width == nil, "\(name) \(share)")
            }
        }
    }

    @Test func sheetsCanStayAlone() async throws {
        await follow()
        links.setFollows(sheet.id, false)
        try save { $0[1, 1] = Self.red }
        await follow()
        #expect(!editor.canUndo && !links.follows(sheet.id))
        // The file is still known, and so is what has changed since.
        links.setFollows(sheet.id, true)
        await follow()
        #expect(color(1, 1) == Self.red)
        links.forget(sheet.id)
        #expect(links.name(of: sheet.id) == nil && !links.follows(sheet.id))
    }

    /// Copies of a project have the same sheets. Each of them gets everything that has changed since it was open.
    @Test func everyCopyOfAProjectCatchesUp() async throws {
        await follow()
        let copy = Editor(document: ProjectDocument(project: editor.project))
        copy.toolMemory = try JSONDecoder().decode(ToolMemory.self, from: JSONEncoder().encode(editor.toolMemory))
        #expect(copy.sheetVersions == editor.sheetVersions && !copy.sheetVersions.isEmpty)
        for (x, color) in [Self.red, Self.blue, Self.green].enumerated() {
            try save { $0[x, 0] = color }
            await follow()
        }
        await copy.followFiles(links: links)
        #expect(copy.project.sheets[0].composite.pixels == picture.pixels && copy.document.history.past.count == 1)
    }

    /// The sheet has neither the gaps between the tiles nor the squares that stand for one pixel.
    @Test func picturesWithGapsAreCutAgain() async throws {
        let grid = TileGrid(tileSize: 16, spacing: 2, margin: 1), scale = 3
        var small = PixelImage(width: 36, height: 36)
        for y in 0..<32 { for x in 0..<32 { small[1 + x + x / 16 * 2, 1 + y + y / 16 * 2] = picture[x, y] } }
        func write() throws {
            let large = (0..<108 * 108).map { (index: Int) -> RGBA in small[index % 108 / scale, index / 108 / scale] }
            try PixelImage(width: 108, height: 108, pixels: large).pngData.write(to: file, options: .atomic)
        }
        try write()
        var found = try #require(await SheetPicture.read(file))
        #expect(found.scale == scale && found.image.width == 36 && found.file == file)
        found.grid = grid
        let other = Editor(document: ProjectDocument(project: found.start(links: links).project))
        #expect(other.project.sheets[0].composite.pixels == picture.pixels && links.name(of: other.project.sheets[0].id) == "Tiles.png")
        await other.followFiles(links: links)
        small[1 + 18 + 3, 1 + 4] = Self.red
        try write()
        await other.followFiles(links: links)
        picture[19, 4] = Self.red
        #expect(other.project.sheets[0].composite.pixels == picture.pixels)
        await other.reloadSheet(links: links)
        #expect(other.project.sheets[0].composite.pixels == picture.pixels && other.notice?.text == Editor.Notice.upToDate.text)
    }

    @Test func edgesOnlyMoveWithTheFile() async throws {
        await follow()
        editor.change { $0.sheets[0].resize(width: 32, height: 16) }
        editor.endMoment()
        try save { $0[1, 1] = Self.red }
        await follow()
        #expect(sheet.height == 16 && color(1, 1) == Self.red)
        // Below that edge, nothing is left to change.
        editor.notice = nil
        try save { $0[1, 20] = Self.red }
        await follow()
        #expect(sheet.height == 16 && editor.notice == nil)
        let old = picture
        picture = PixelImage(width: 32, height: 48)
        try save { image in
            for y in 0..<48 { for x in 0..<32 { image[x, y] = y < 32 ? old[x, y] : Self.green } }
        }
        await follow()
        #expect(sheet.height == 48 && color(4, 40) == Self.green && color(4, 20).a == 0 && color(1, 1) == Self.red)
    }

    /// Another app may save the same colors with slightly different numbers.
    @Test func roundingIsNoChange() async throws {
        await follow()
        paint(5, 5, Self.green)
        picture[1, 1] = Self.red
        let space = try #require(CGColorSpace(name: CGColorSpace.displayP3))
        let context = try #require(CGContext(
            data: nil, width: 32, height: 32, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(picture.cgImage, in: CGRect(x: 0, y: 0, width: 32, height: 32))
        let drawn = try #require(context.makeImage()), data = try #require(UIImage(cgImage: drawn).pngData())
        try data.write(to: file, options: .atomic)
        let old = sheet.composite
        await follow()
        #expect(color(5, 5) == Self.green)
        let changed = old.pixels.indices.filter { old.pixels[$0] != sheet.composite.pixels[$0] }
        #expect(changed == [33])
        let found = color(1, 1)
        #expect(abs(Int(found.r) - 220) < 4 && abs(Int(found.g) - 40) < 10 && abs(Int(found.b) - 30) < 10)
    }

    @Test func nothingChangesBelowAFinger() async throws {
        await follow()
        try save { $0[1, 1] = Self.red }
        editor.canvasFingers = 1
        let task = Task { await follow() }
        try await Task.sleep(for: .milliseconds(350))
        #expect(color(1, 1) != Self.red)
        editor.canvasFingers = 0
        await task.value
        #expect(color(1, 1) == Self.red)
    }

    /// Side by side, nobody has to come back to anything.
    @Test func savingIsNoticedRightAway() async throws {
        await follow()
        let stream = links.changes(of: [sheet.id]), arrived = Task { () -> Int in
            var count = 0
            for await _ in stream {
                count += 1
                if count == 2 { break }
            }
            return count
        }
        try await Task.sleep(for: .milliseconds(200))
        picture[1, 1] = Self.red
        let data = picture.pngData
        await Task.detached { [file] in
            NSFileCoordinator().coordinate(writingItemAt: file, options: .forReplacing, error: nil) { try? data.write(to: $0, options: .atomic) }
        }.value
        let guardian = Task { try await Task.sleep(for: .seconds(8)); arrived.cancel() }
        #expect(await arrived.value == 2)
        guardian.cancel()
        await follow()
        #expect(color(1, 1) == Self.red)
    }

    @Test func oldVersionsGoWhenNobodyNeedsThem() async throws {
        var versions = FileVersions(folder: folder.appending(path: "Few"))
        versions.most = 3
        var names: [String] = []
        for index in 0..<6 {
            names.append(await versions.keep(Data([UInt8(index)]), beside: names.first.map { [$0] } ?? []))
            try await Task.sleep(for: .milliseconds(15))
        }
        #expect(Set(names).count == 6)
        var left: [Bool] = []
        for name in names { left.append(await versions.data(of: name) != nil) }
        #expect(left == [true, false, false, true, true, true])
        #expect(await versions.keep(Data([5]), beside: []) == names[5])
    }

    @Test func symbolsExist() {
        #expect(["arrow.clockwise", "arrow.trianglehead.2.clockwise"].allSatisfy { UIImage(systemName: $0) != nil })
    }
}
