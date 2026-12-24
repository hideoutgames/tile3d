import Foundation
import simd
import Testing
@testable import Tile3D

/// Sprites that become objects, out of Pixel mode and out of picture files.
@MainActor struct SpriteObjectTests {
    private let editor = Editor(document: ProjectDocument(project: .tileSet()))
    private var object: SceneObject { editor.project.activeObject }
    private var mesh: Mesh { object.layers[0].mesh }

    init() { editor.camera = OrbitCamera(target: SIMD3(1.5, 0.5, 1.5), yaw: 0.3, pitch: 0.6, distance: 12) }

    // MARK: Pixel mode

    @Test func theTileInFocusBecomesAnObject() throws {
        editor.mode = .pixel
        editor.pixels.focus = SpriteTile.mushroom.area.corner
        editor.inOneStep { editor.pixels.makeSolid() }
        #expect(editor.mode == .model && editor.modeling.selection.objects == [object.id])
        #expect(editor.project.objects.count == 1 && mesh.isClosed)
        let bounds = try #require(mesh.bounds)
        #expect(bounds.min.y == 0 && abs(bounds.max.z - bounds.min.z - 2 / 16) < 1e-5)
        // It stands on whole pixels, in the middle of the view.
        let corner = bounds.min * 16, middle = (bounds.min + bounds.max) / 2
        #expect(corner == corner.rounded(.toNearestOrEven) && simd_distance(middle, editor.camera.target) < 1.2)
        editor.undo()
        #expect(editor.project.isSceneEmpty)
    }

    @Test func onlySelectedPixelsBecomeAnObject() throws {
        editor.mode = .pixel
        let tile = editor.activeSheet!.area(ofTile: SpriteTile.fish.area.corner), upper = PixelRect(x: tile.x, y: tile.y, width: 16, height: 7)
        editor.pixels.selection = PixelMask(upper)
        editor.inOneStep { editor.pixels.makeSolid() }
        let shown = mesh.faces.map(\.uvBounds)
        #expect(!shown.isEmpty && shown.allSatisfy { $0.min.y >= Float(upper.y) && $0.max.y <= Float(upper.maxY) })
        #expect(mesh.pieces.count == 1 && mesh.isClosed)
        #expect(editor.pixels.selection == nil || editor.mode == .model)
    }

    /// Whatever is in the way stays where it is, and the new object comes to stand beside it.
    @Test func itStandsBesideOthers() throws {
        editor.mode = .pixel
        editor.pixels.focus = SpriteTile.door.area.corner
        for _ in 0..<3 {
            editor.mode = .pixel
            editor.pixels.focus = SpriteTile.fence.area.corner
            editor.inOneStep { editor.pixels.makeSolid() }
        }
        let boxes = editor.project.objects.map { $0.bounds! }
        #expect(boxes.count == 3)
        for (index, box) in boxes.enumerated() {
            for other in boxes[..<index] { #expect(any(box.max .<= other.min + 1e-4) || any(box.min .>= other.max - 1e-4)) }
        }
        #expect(Set(editor.project.objects.map(\.name)).count == 3)
    }

    @Test func nothingComesOutOfClearPixels() {
        editor.mode = .pixel
        editor.add(SpriteSample.empty.sheet)
        editor.pixels.focus = .zero
        editor.pixels.makeSolid()
        #expect(editor.project.isSceneEmpty && editor.notice != nil && editor.mode == .pixel)
    }

    /// Only the first picture of a moving tile moves on a model, so that one is taken whichever is in focus.
    @Test func movingTilesKeepMoving() throws {
        let sheet = editor.activeSheet!, first = sheet.area(ofTile: SpriteTile.fire.area.corner), second = first.moved(x: 16, y: 0)
        editor.change { $0.sheets[0].moving = [MovingTile(width: 16, height: 16, frames: [first.corner, second.corner])] }
        editor.mode = .pixel
        editor.pixels.focus = PixelPoint(x: second.x / 16, y: second.y / 16)
        editor.inOneStep { editor.pixels.makeSolid() }
        #expect(!mesh.isEmpty && mesh.faces.allSatisfy { first.intersection($0.pixelArea) == $0.pixelArea })
    }

    // MARK: Pictures

    private let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)

    private func file(_ image: PixelImage, _ name: String) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: name + ".png")
        try image.pngData.write(to: url)
        return url
    }

    private func wait(_ condition: () -> Bool) async throws {
        for _ in 0..<400 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
        try #require(condition())
    }

    @Test func aPictureFileBecomesASolidObject() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let before = editor.project.sheets.count
        editor.place([try file(SpriteSample.sword.image, "Sword")])
        try await wait { !editor.project.isSceneEmpty }
        #expect(object.name == "Sword" && mesh.isClosed && editor.modeling.selection.objects == [object.id])
        #expect(editor.project.sheets.count == before + 1)
        let sheet = try #require(editor.activeSheet)
        #expect(sheet.name == "Sword" && sheet.tileSize == 16 && sheet.columns == 1 && sheet.composite.pixels == SpriteSample.sword.image.pixels)
        #expect(mesh.faces.allSatisfy { $0.sheet == sheet.id } && editor.modeling.brush.area == PixelRect(x: 0, y: 0, width: 1, height: 1))
        editor.undo()
        #expect(editor.project.isSceneEmpty && editor.project.sheets.count == before)
    }

    /// Asset shops like to sell pixel art four times as large.
    @Test func enlargedPicturesGetTheirRealPixelsBack() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let small = SpriteSample.sword.image
        var large = PixelImage(width: 64, height: 64)
        for y in 0..<64 { for x in 0..<64 { large[x, y] = small[x / 4, y / 4] } }
        editor.place([try file(large, "Large")])
        try await wait { !editor.project.isSceneEmpty }
        #expect(mesh.faces.count == SpriteSample.sword.body().faces.count)
    }

    @Test func severalPicturesShareASheet() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let before = editor.project.sheets.count, tiles = [SpriteTile.mushroom, .fence, .door].map(\.image)
        editor.place(try tiles.enumerated().map { try file($1, "Thing \($0)") })
        try await wait { !editor.project.isSceneEmpty }
        #expect(editor.project.objects.count == 3 && editor.project.sheets.count == before + 1)
        #expect(editor.activeSheet?.tileSize == 32 && editor.modeling.selection.objects.count == 3)
        for object in editor.project.objects { #expect(object.layers[0].mesh.isClosed && object.bounds!.min.y == 0) }
        editor.undo()
        #expect(editor.project.isSceneEmpty && editor.project.sheets.count == before)
    }

    /// A sheet full of tiles is no thing. It comes with its first tile in hand.
    @Test func sheetsStaySheets() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        editor.place([try file(Sheet.tileSet.composite.cropped(to: PixelRect(x: 0, y: 0, width: 128, height: 128)), "Ground")])
        try await wait { editor.activeSheet?.name == "Ground" }
        #expect(editor.project.isSceneEmpty && editor.modeling.tool == .tile && editor.activeSheet?.tileSize == 16)

        var stamps = PixelImage(width: 48, height: 48)
        for index in 0..<9 { stamps.stamp(SpriteSample.dagger.image, x: index % 3 * 16, y: index / 3 * 16) }
        editor.place([try file(stamps, "Daggers")])
        try await wait { editor.activeSheet?.name == "Daggers" }
        #expect(editor.project.isSceneEmpty && editor.modeling.tool == .solid(.sprite) && editor.activeSheet?.tileSize == 16)
    }

    /// The level stays in hand. A thing stands in it, and a sheet is ready to draw with.
    @Test func picturesComeIntoALevelToo() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        CanvasSettings.shared.showsLevels = true
        editor.place(LevelPictures.village(), name: "Village", along: Ray(origin: SIMD3(0, 20, 0.2), direction: -.up))
        let levels: LevelController = editor.levels, level = try #require(levels.layer?.id), sheets = editor.project.sheets.count
        try #require(editor.mode == .level && editor.project.objects.count == 1)
        editor.place([try file(SpriteSample.sword.image, "Sword")])
        try await wait { editor.project.objects.count == 2 }
        let sword = try #require(editor.project.objects.first { $0.name == "Sword" })
        #expect(editor.mode == .level && levels.held == sword.id && levels.layer?.id == level)
        #expect(sword.layers[0].mesh.isClosed && sword.bounds!.min.y >= 0 && editor.project.sheets.count == sheets + 1)
        editor.undo()
        #expect(editor.project.objects.count == 1 && editor.project.sheets.count == sheets && levels.layer?.id == level)

        editor.place([try file(Sheet.tileSet.composite.cropped(to: PixelRect(x: 0, y: 0, width: 128, height: 128)), "Ground")])
        try await wait { editor.activeSheet?.name == "Ground" }
        #expect(editor.mode == .level && editor.project.objects.count == 1 && levels.layer?.id == level)
    }

    @Test func wholeKitsOnlyBecomeASheet() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let count = PictureImport.limit + 1
        editor.place(try (0..<count).map { try file(SpriteSample.sword.image, "Sword \($0)") })
        try await wait { editor.modeling.tool == .solid(.sprite) }
        #expect(editor.project.isSceneEmpty && editor.activeSheet?.columns == 4 && editor.activeSheet?.rows == 4)
    }

    @Test func largePicturesGetSeveralTiles() throws {
        var image = PixelImage(width: 300, height: 180)
        for y in 0..<180 { for x in 0..<300 where hypot(Float(x) - 150, (Float(y) - 90) * 1.5) < 130 { image[x, y] = .black } }
        #expect(image.showsThing(upTo: 512))
        let (sheet, places) = Sheet.collecting([image], name: "Large")
        #expect(sheet.tileSize == 16 && sheet.width == 304 && sheet.width % 16 == 0 && places == [sheet.bounds])
        #expect(sheet.composite.pixels.count { $0.a > 0 } == image.pixels.count { $0.a > 0 })
    }

    @Test func onlyThingsAreThings() {
        for sample in SpriteSample.allCases { #expect(sample.image.showsThing(upTo: 512) == ![.full, .empty].contains(sample)) }
        for tile in SpriteTile.allCases { #expect(tile.image.showsThing(upTo: 512), "\(tile)") }
        #expect(!Sheet.tileSet.composite.showsThing(upTo: 512))
    }

    @Test func brokenPicturesAreReported() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let good = try file(SpriteSample.sword.image, "Sword"), broken = try file(SpriteSample.sword.image, "Broken")
        try Data("nothing".utf8).write(to: broken)
        let found = await PictureImport([broken, good], depth: nil, turns: 0, pixelsPerUnit: 16)
        #expect(found.failures.map(\.file) == ["Broken.png"] && found.models.map(\.name) == ["Sword"] && found.sheets.isEmpty)
    }
}
