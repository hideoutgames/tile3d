import CoreGraphics
import Foundation
import ImageIO
import Testing
import UIKit
@testable import Tile3D

/// Sheets that come back from another app.
@MainActor
struct SheetUpdateTests {
    private static let red = RGBA(r: 220, g: 40, b: 30, a: 255), blue = RGBA(r: 20, g: 60, b: 210, a: 255), green = RGBA(r: 30, g: 180, b: 70, a: 255), glass = RGBA(r: 90, g: 200, b: 240, a: 120)

    /// Two tiles by two, with a color for each pixel that no other one has.
    private static func picture(_ width: Int = 32, _ height: Int = 32) -> PixelImage {
        PixelImage(width: width, height: height, pixels: (0..<width * height).map { RGBA(r: UInt8($0 % width * 6 % 256), g: UInt8($0 / width * 6 % 256), b: 90, a: 255) })
    }

    private static func changed(_ image: PixelImage, _ change: (inout PixelImage) -> Void) -> PixelImage {
        var image = image
        change(&image)
        return image
    }

    // MARK: Pixels

    @Test func onlyWhatDiffersChanges() {
        var sheet = Sheet(name: "Tiles", image: Self.picture(), tileSize: 16)
        let old = sheet.layers[0].image, new = Self.changed(old) {
            $0[3, 4] = Self.red
            $0[20, 9] = .clear
            $0[21, 9] = Self.glass
        }
        var isNew = sheet.take(new)
        #expect(isNew && sheet.composite.pixels == new.pixels)
        #expect(sheet.layers[0].image.area(changedSince: old.revision) == PixelRect(x: 3, y: 4, width: 19, height: 6))
        let revision = sheet.layers[0].image.revision
        isNew = sheet.take(new)
        #expect(!isNew && sheet.layers[0].image.revision == revision && sheet.layers.count == 1)
    }

    /// The picture has no layers, but the sheet keeps its own.
    @Test func layersStay() {
        var sheet = Sheet(name: "Tiles", image: Self.picture(), tileSize: 16)
        func add(_ name: String, _ opacity: Float = 1, isVisible: Bool = true, _ draw: (inout PixelImage) -> Void) {
            var layer = PixelLayer(name: name, image: Self.changed(PixelImage(width: 32, height: 32), draw))
            (layer.opacity, layer.isVisible) = (opacity, isVisible)
            sheet.layers.append(layer)
        }
        sheet.layers[0].image[30, 30] = .clear
        add("Details") { image in for x in 0..<8 { image[x, 0] = Self.red } }
        add("Shade", 0.5) { image in for x in 4..<12 { image[x, 0] = .black } }
        add("Notes", isVisible: false) { image in for x in 0..<32 { image[x, 0] = Self.green } }
        let old = sheet
        let new = Self.changed(sheet.composite) {
            $0[1, 0] = Self.blue
            $0[5, 0] = Self.glass
            $0[10, 0] = Self.green
            $0[7, 0] = .clear
            $0[30, 30] = Self.blue
        }
        let isNew = sheet.take(new)
        #expect(isNew && sheet.composite.pixels == new.pixels && sheet.layers.map(\.name) == old.layers.map(\.name))
        // Each color is on the layer that showed something there, and nothing else moved.
        #expect(sheet.layers[1].image[1, 0] == Self.blue && sheet.layers[1].image[5, 0] == Self.glass && sheet.layers[0].image[10, 0] == Self.green && sheet.layers[0].image[30, 30] == Self.blue)
        #expect(sheet.layers[3].image.pixels == old.layers[3].image.pixels)
        let places = Set([1, 5, 7, 10, 30 * 32 + 30])
        for (layer, before) in zip(sheet.layers, old.layers) { #expect(layer.image.pixels.indices.allSatisfy { places.contains($0) || layer.image.pixels[$0] == before.image.pixels[$0] }) }
        #expect(sheet.layers[2].image[4, 0] == .black)
    }

    /// Nothing looks right behind layers that are all a little clear, so the new colors get one of their own.
    @Test func clearLayersGetAnotherOne() {
        var sheet = Sheet(name: "Tiles", image: Self.picture(), tileSize: 16)
        sheet.layers[0].opacity = 0.6
        let new = Self.changed(sheet.composite) { $0[2, 2] = Self.red }
        let isNew = sheet.take(new)
        #expect(isNew && sheet.layers.count == 2 && sheet.composite.pixels == new.pixels && sheet.layers[0].image[3, 3] == Self.picture()[3, 3])
    }

    // MARK: Sizes

    @Test func largerPicturesMakeRoom() {
        var project = Project.tileSet()
        project.animate(Waterside.water, onSheet: 0, with: .flow)
        var sheet = project.sheets[0]
        let old = sheet.composite, moving = sheet.moving
        let new = Self.changed(old.resized(width: old.width + 32, height: old.height + 16)) { $0[old.width + 5, 3] = Self.red }
        var isNew = sheet.take(new)
        #expect(isNew && sheet.width == old.width + 32 && sheet.height == old.height + 16 && sheet.composite.pixels == new.pixels)
        #expect(sheet.moving == moving && sheet.bitmaps.allSatisfy { $0.image.width == sheet.width && $0.image.height == sheet.height })
        // More room alone is a change as well.
        isNew = sheet.take(sheet.composite.resized(width: sheet.width, height: sheet.height + 16))
        #expect(isNew)
    }

    /// What a smaller picture does not show stays, because the model may use it.
    @Test func smallerPicturesOnlyChangeTheirPart() {
        var sheet = Sheet(name: "Tiles", image: Self.picture(), tileSize: 16)
        let new = Self.changed(Self.picture().cropped(to: PixelRect(x: 0, y: 0, width: 16, height: 32))) { $0[2, 2] = Self.red }
        let isNew = sheet.take(new)
        #expect(isNew && sheet.width == 32 && sheet.composite[2, 2] == Self.red && sheet.composite[20, 20] == Self.picture()[20, 20])
    }

    private static func enlarged(_ image: PixelImage, _ scale: Int) -> PixelImage {
        PixelImage(width: image.width * scale, height: image.height * scale, pixels: (0..<image.width * image.height * scale * scale).map { image[$0 % (image.width * scale) / scale, $0 / (image.width * scale) / scale] })
    }

    @Test(arguments: [2, 4, 10]) func enlargedPicturesShrinkBack(scale: Int) {
        var sheet = Sheet(name: "Tiles", image: Self.picture(), tileSize: 16)
        let new = Self.changed(Self.picture()) { image in for x in 0..<9 { image[x, 5] = Self.red } }
        var isNew = sheet.take(Self.enlarged(new, scale))
        #expect(isNew && sheet.width == 32 && sheet.composite.pixels == new.pixels)
        // Twice the room is something else.
        let wide = Self.changed(sheet.composite.resized(width: 32 * scale, height: 32 * scale)) { $0[40, 40] = Self.blue }
        isNew = sheet.take(wide)
        #expect(isNew && sheet.width == 32 * scale && sheet.composite.pixels == wide.pixels)
    }

    @Test func emptySheetsTakeEitherSize() {
        var drawn = PixelImage(width: 32, height: 32)
        for x in 0..<20 { drawn[x, 7] = Self.red }
        var small = Sheet(name: "", width: 32, height: 32, tileSize: 16), large = small
        var isNew = small.take(Self.enlarged(drawn, 4))
        #expect(isNew && small.composite.pixels == drawn.pixels)
        let wide = Self.changed(PixelImage(width: 128, height: 128)) { $0[70, 71] = Self.red }
        isNew = large.take(wide)
        #expect(isNew && large.width == 128 && large.composite[70, 71] == Self.red)
    }

    // MARK: Colors

    /// Many drawing apps save in the colors of the screen. Going there and back changes numbers a little, which is no change of the picture.
    @Test func otherColorSpacesChangeNothing() async throws {
        // Every kind of color, solid and see-through.
        let steps = stride(from: 0, through: 255, by: 17).map { UInt8($0) }, colors = [255, 128, 40].flatMap { alpha in steps.flatMap { r in steps.flatMap { g in steps.map { RGBA(r: r, g: g, b: $0, a: UInt8(alpha)) } } } }
        let image = PixelImage(width: 128, height: 96, pixels: colors)
        func saved(_ image: PixelImage) -> Data {
            let context = CGContext(data: nil, width: 128, height: 96, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.displayP3)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.draw(image.cgImage, in: CGRect(x: 0, y: 0, width: 128, height: 96))
            let data = NSMutableData(), file = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil)!
            CGImageDestinationAddImage(file, context.makeImage()!, nil)
            CGImageDestinationFinalize(file)
            return data as Data
        }
        var sheet = Sheet(name: "Tiles", image: image, tileSize: 16)
        let same = try await PixelImage.forSheet(saved(image))
        #expect(!same.isExact && same.image.pixels != image.pixels)
        var isNew = sheet.take(same.image, isExact: same.isExact)
        #expect(!isNew && sheet.composite.pixels == image.pixels)
        // What somebody has painted there still arrives.
        let other = try await PixelImage.forSheet(saved(Self.changed(image) { $0[5, 5] = Self.blue }))
        isNew = sheet.take(other.image, isExact: other.isExact)
        #expect(isNew && sheet.composite.pixels.indices.filter { sheet.composite.pixels[$0] != image.pixels[$0] } == [5 * 128 + 5])
        // In a file with the same colors, every little change is meant.
        let near = try await PixelImage.forSheet(Self.changed(sheet.composite) { $0[9, 9].b ^= 1 }.pngData)
        isNew = sheet.take(near.image, isExact: near.isExact)
        #expect(near.isExact && isNew && sheet.composite.pixels == near.image.pixels)
    }

    @Test func lightStaysWithItsPixels() {
        var sheet = Sheet(name: "Tiles", image: Self.picture(), tileSize: 16)
        sheet.setGlow(255, of: PixelMask(PixelRect(x: 4, y: 4, width: 2, height: 1)))
        _ = sheet.take(Self.changed(sheet.composite) {
            $0[4, 4] = Self.red
            $0[5, 4] = .clear
        })
        #expect(sheet.glow(at: PixelPoint(x: 4, y: 4)) == 255 && sheet.glow(at: PixelPoint(x: 5, y: 4)) == 0)
    }

    // MARK: Files

    private func folder() throws -> URL {
        let folder = URL.temporaryDirectory.appending(path: "Sheets-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private func links() -> SheetFiles {
        SheetFiles(
            defaults: UserDefaults(suiteName: "SheetUpdateTests-\(UUID().uuidString)")!, versions: FileVersions(folder: .temporaryDirectory.appending(path: "Versions-\(UUID().uuidString)")))
    }

    @Test func filesFindTheirSheets() {
        let sheets = ["Stone", "Stone", "Wood/Floor", "Wood", ""].map { Sheet(name: $0, width: 16, height: 16, tileSize: 16) }
        var project = Project.starter()
        project.sheets = sheets
        func found(_ files: String...) -> [Int?] {
            let result = project.sheets(named: files)
            return files.indices.map { file in result.first { $0.file == file }.flatMap { way in sheets.firstIndex { $0.id == way.sheet } } }
        }
        #expect(Project.fileNames(of: sheets) == ["Stone", "Stone 2", "Wood-Floor", "Wood", "Tiles"])
        #expect(found("Stone 2", "stone", "Wood-Floor", "Wood", "Tiles") == [1, 0, 2, 3, 4])
        // Copies have more in their name.
        #expect(found("Wood-Floor-edited", "Wood (1)", "Stone 2 copy") == [2, 3, 1])
        #expect(found("Sand", "Wood") == [nil, 3])
    }

    /// Out with the export and back again. The model shows the new picture right away, and one step takes it back.
    @Test func editedFilesComeBack() async throws {
        var project = Project.tileSet()
        project.animate(Waterside.water, onSheet: 0, with: .flow)
        project.sheets.append(Sheet(name: "Second", image: Self.picture(), tileSize: 16))
        let editor = Editor(document: ProjectDocument(project: project)), links = links(), folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let names = Project.fileNames(of: project.sheets), files = names.map { folder.appending(path: "\($0).png") }
        func save(_ index: Int, _ change: (inout PixelImage) -> Void) throws { try Self.changed(editor.project.sheets[index].composite, change).pngData.write(to: files[index]) }

        try save(0) { image in for x in 0..<16 { image[Waterside.water.x + x, Waterside.water.y + 2] = Self.red } }
        try save(1) { $0[1, 1] = Self.blue }
        let before = editor.project
        await editor.replaceSheets(with: files, links: links)
        #expect(editor.problem == nil && editor.notice?.symbol == "checkmark")
        #expect(editor.project.sheets[1].composite[1, 1] == Self.blue && editor.project.sheets[0].composite[Waterside.water.x, Waterside.water.y + 2] == Self.red)
        // The other pictures of the water follow.
        let tile = editor.project.sheets[0].moving[0]
        #expect(tile.motion == .flow && tile.areas.dropFirst().allSatisfy { area in (area.y..<area.maxY).contains { y in (area.x..<area.maxX).contains { editor.project.sheets[0].composite[$0, y] == Self.red } } })
        editor.undo()
        #expect(editor.project.sheets.map(\.composite.pixels) == before.sheets.map(\.composite.pixels) && !editor.canUndo)

        // From now on, the file is known.
        editor.showSheet(project.sheets[1].id)
        #expect(links.name(of: project.sheets[1].id) == "Second.png")
        try save(1) { $0[2, 2] = Self.green }
        await editor.reloadSheet(links: links)
        #expect(editor.project.sheets[1].composite[2, 2] == Self.green)
        await editor.reloadSheet(links: links)
        #expect(editor.notice?.text == Editor.Notice.upToDate.text && editor.problem == nil)
        try FileManager.default.removeItem(at: files[1])
        await editor.reloadSheet(links: links)
        #expect(editor.problem?.message == SheetUpdateError.fileIsGone.localizedDescription)
    }

    @Test func otherFilesAreRefused() async throws {
        let editor = Editor(document: ProjectDocument(project: .tileSet())), links = links(), folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let files = ["Sand.png", "Snow.png"].map { folder.appending(path: $0) }
        for file in files { try Self.picture().pngData.write(to: file) }
        await editor.replaceSheets(with: files, links: links)
        #expect(editor.problem?.message == SheetUpdateError.unknownNames.localizedDescription && !editor.canUndo)
        // One alone needs no name.
        editor.problem = nil
        await editor.replaceSheets(with: [files[0]], links: links)
        #expect(editor.problem == nil && editor.canUndo && links.name(of: editor.activeSheet!.id) == "Sand.png")
        try Data("no picture".utf8).write(to: files[0])
        await editor.replaceSheets(with: [files[0]], links: links)
        #expect(editor.problem?.message == SheetUpdateError.unreadable.localizedDescription)
        #expect(["photo.badge.arrow.down", "arrow.clockwise", "equal"].allSatisfy { UIImage(systemName: $0) != nil })
    }
}
