import Testing
import UIKit
@testable import Tile3D

/// Plain colors to build with.
@MainActor
struct PaletteSheetTests {
    private let editor = Editor(document: ProjectDocument(project: .starter()))

    private func palette(_ name: String) throws -> BuiltInPalette { try #require(BuiltInPalette.all.first { $0.id == name }) }

    @Test func anEmptyProjectOnlyHasColors() {
        #expect(editor.project.sheets.map(\.name) == ["Colors"])
        #expect(editor.project.sheets[0].rows == 8 && editor.project.palette == Palette.standard)
    }

    @Test func anotherPaletteTakesThePlaceOfUnusedColors() throws {
        editor.use(try palette("PICO-8"))
        #expect(editor.project.sheets.map(\.name) == ["PICO-8"] && editor.activeSheet?.name == "PICO-8")
        #expect(editor.project.sheets[0].columns == 8 && editor.project.sheets[0].rows == 2)
        #expect(editor.project.palette == (try palette("PICO-8")).colors)
        // Every color has a tile of its own, in the order of the palette.
        let image = editor.project.sheets[0].composite
        #expect(image[5, 5] == .black && image[8 + 16, 16 + 8] == RGBA(r: 255, g: 163, b: 0, a: 255))
        editor.use(try palette("Apollo"))
        #expect(editor.project.sheets.map(\.name) == ["Apollo"] && editor.project.sheets[0].rows == 6)
    }

    @Test func colorsOnTheModelStay() throws {
        let sheet = editor.project.sheets[0].id
        editor.changeMesh { $0.addBlock(at: .zero, size: 1, uv: { _ in [SIMD2(0, 16), SIMD2(16, 16), SIMD2(16, 0), .zero] }, sheet: sheet) }
        editor.use(try palette("Sweetie 16"))
        #expect(editor.project.sheets.map(\.name) == ["Colors", "Sweetie 16"] && editor.project.usedSheets == [sheet])
        // Choosing it again goes back to it instead of adding it twice.
        editor.showSheet(sheet)
        editor.use(try palette("Sweetie 16"))
        #expect(editor.project.sheets.count == 2 && editor.activeSheet?.name == "Sweetie 16")
    }

    @Test func paintedSheetsAndOwnPalettesStay() throws {
        editor.change { project in
            project.palette = [.black, .white]
            project.sheets[0].layers[0].image.recolor(PixelMask(PixelRect(x: 0, y: 0, width: 3, height: 3))) { _, _, _ in .white }
        }
        editor.use(try palette("Endesga 32"))
        #expect(editor.project.sheets.count == 2 && editor.project.palette == [.black, .white])
    }

    /// Colors have the same size as the tiles that people build with, or they would not fit next to them.
    @Test func newColorsAreAsLargeAsOtherTiles() throws {
        let editor = Editor(document: ProjectDocument(project: .starter(Sheet(name: "Stone", image: PixelImage(width: 36, height: 36, fill: .black), tileSize: 18))))
        editor.use(try palette("PICO-8"))
        let sheet = try #require(editor.activeSheet)
        #expect(sheet.name == "PICO-8" && sheet.tileSize == 18 && sheet.columns == 8 && sheet.rows == 2 && editor.project.tileLength(of: sheet) == 1)
        editor.use(try palette("PICO-8"))
        #expect(editor.project.sheets.count == 2)
    }

    // MARK: In the place of a sheet

    /// A sheet with brick, grass, a tile that is half clear, and an empty one.
    private func painted() -> Editor {
        let brick = RGBA(r: 190, g: 70, b: 50, a: 255), dark = RGBA(r: 150, g: 50, b: 40, a: 255), grass = RGBA(r: 70, g: 170, b: 60, a: 255), sky = RGBA(r: 90, g: 160, b: 240, a: 255)
        var image = PixelImage(width: 32, height: 32)
        image.edit { out in
            for y in 0..<32 {
                for x in 0..<32 { out[y * 32 + x] = y < 16 ? (x < 16 ? ((x + y) % 3 == 0 ? dark : brick) : grass) : x < 8 ? sky : .clear }
            }
        }
        var project = Project.starter(Sheet(name: "Own", image: image, tileSize: 16))
        let id = project.sheets[0].id
        for (number, place) in [SIMD2<Float>(0, 0), SIMD2(16, 0), SIMD2(0, 16), SIMD2(16, 16)].enumerated() {
            let x = Float(number)
            project.layers[0].mesh.setFace([SIMD3(x, 0, 1), SIMD3(x + 1, 0, 1), SIMD3(x + 1, 0, 0), SIMD3(x, 0, 0)], uv: [SIMD2(0, 16), SIMD2(16, 16), SIMD2(16, 0), .zero].map { $0 + place }, sheet: id)
        }
        // This one shows both of the upper tiles, and only a part of them.
        project.layers[0].mesh.setFace([SIMD3(0, 0, 3), SIMD3(2, 0, 3), SIMD3(2, 0, 2), SIMD3(0, 0, 2)], uv: [SIMD2(12, 8), SIMD2(32, 8), SIMD2(32, 0), SIMD2(12, 0)], sheet: id)
        return Editor(document: ProjectDocument(project: project))
    }

    /// What a tile of the model looks like in its middle, and at all of its corners.
    private func colors(_ editor: Editor, _ face: Int) -> Set<RGBA> {
        let mesh = editor.project.layers[0].mesh, shown = mesh.faces[face], image = editor.project.sheet(shown.sheet)!.composite, middle = (shown.uvBounds.min + shown.uvBounds.max) / 2
        return Set(((0..<4).map { shown.uv(at: $0) } + [middle]).map { place in
            let inner = middle + (place - middle) * 0.9
            return image[Int(inner.x), Int(inner.y)]
        })
    }

    @Test func modelsKeepTheirColorsWhenAPaletteReplacesTheirSheet() throws {
        let editor = painted(), old = editor.project, pico = try palette("PICO-8")
        editor.modeling.brush.area = PixelRect(x: 1, y: 1, width: 1, height: 1)
        editor.replaceSheet(with: pico)
        editor.endMoment()
        let sheet = editor.project.sheets[0], red = RGBA(r: 255, g: 0, b: 77, a: 255), green = RGBA(r: 0, g: 228, b: 54, a: 255), dark = RGBA(r: 0, g: 135, b: 81, a: 255), blue = RGBA(r: 41, g: 173, b: 255, a: 255)
        #expect(editor.project.sheets.count == 1 && sheet.id == old.sheets[0].id && sheet.name == "PICO-8" && sheet.tileSize == 16 && sheet.rows == 2 && editor.project.palette == pico.colors)
        #expect(editor.modeling.brush == TileBrush() && editor.pixels.layer?.id == sheet.layers[0].id)
        // Every tile has one plain color now, and brick is still red, grass green and the sky blue.
        let shown = (0..<5).map { colors(editor, $0) }
        #expect(shown.allSatisfy { $0.count == 1 })
        #expect(shown[0].isSubset(of: [red, RGBA(r: 171, g: 82, b: 54, a: 255), RGBA(r: 126, g: 37, b: 83, a: 255)]) && shown[1].isSubset(of: [green, dark]) && shown[2] == [blue], "\(shown)")
        #expect(editor.project.layers[0].mesh.faces.prefix(4).allSatisfy { $0.uvBounds.max - $0.uvBounds.min == SIMD2(16, 16) } && editor.document.history.past.count == 1)
        editor.undo()
        #expect(editor.project.sheets[0].name == "Own" && editor.project.layers[0].mesh.faces == old.layers[0].mesh.faces && editor.project.sheets[0].composite.pixels == old.sheets[0].composite.pixels)
    }

    @Test func aLevelKeepsItsColorsAsWell() throws {
        var project = painted().project, map = LevelMap()
        let id = project.sheets[0].id
        for paint in [LevelPaint(sheet: id, x: 16, y: 0, size: 16), LevelPaint(sheet: id, x: 0, y: 0, size: 16, width: 2)] { _ = map.number(of: paint) }
        project.layers[0].level = map
        project.replaceSheet(at: 0, with: try palette("PICO-8"))
        let paints = try #require(project.layers[0].level).paints, sheet = project.sheets[0], image = sheet.composite
        #expect(paints.count == 2 && paints.allSatisfy { paint in Set([(1, 1), (paint.area.width - 2, paint.area.height - 2)].map { image[paint.x + $0.0, paint.y + $0.1] }).count == 1 })
        #expect(paints[0].size == 16 && paints[1].size == 8 && paints[1].width == 2)
    }

    // MARK: On a layer

    /// The colors go where nothing is, so nobody sees a difference on the model.
    @Test func aPaletteFindsRoomOnALayer() throws {
        let editor = painted(), old = editor.project, pico = try palette("PICO-8"), before = old.sheets[0].composite
        editor.mode = .pixel
        editor.addPixelLayer(with: pico)
        editor.endMoment()
        let sheet = editor.project.sheets[0], image = sheet.composite
        #expect(sheet.layers.map(\.name) == ["Layer 1", "PICO-8"] && editor.pixels.layer?.name == "PICO-8" && sheet.layers.allSatisfy { $0.image.width == sheet.width && $0.image.height == sheet.height })
        #expect(sheet.columns == 8 && editor.notice.map { String(localized: $0.text) } == "Made the sheet bigger to fit" && editor.project.palette == old.palette)
        #expect((0..<32).allSatisfy { y in (0..<32).allSatisfy { image[$0, y] == before[$0, y] } } && editor.project.layers[0].mesh.revision == old.layers[0].mesh.revision)
        // Every color has a whole tile that nothing shows yet.
        let used = editor.project.usedTiles(of: sheet), plain = (0..<sheet.rows).flatMap { y in (0..<sheet.columns).map { PixelPoint(x: $0, y: y) } }.compactMap { tile -> RGBA? in
            let area = sheet.area(ofTile: tile), colors = Set((area.y..<area.maxY).flatMap { y in (area.x..<area.maxX).map { image[$0, y] } })
            return colors.count == 1 && !used.contains(tile) && colors.first!.a > 0 ? colors.first : nil
        }
        #expect(plain == pico.colors)
        editor.undo()
        #expect(editor.project.sheets[0].layers.count == 1 && editor.project.sheets[0].width == 32)
    }

    /// With enough room, the sheet stays as large as it is.
    @Test func freeTilesAreUsedFirst() throws {
        let editor = Editor(document: ProjectDocument(project: .starter(Sheet(name: "Large", image: PixelImage(width: 160, height: 160), tileSize: 16))))
        editor.addPixelLayer(with: try palette("PICO-8"))
        #expect(editor.project.sheets[0].width == 160 && editor.project.sheets[0].height == 160 && editor.project.sheets[0].layers.count == 2 && editor.notice == nil)
        #expect(editor.project.sheets[0].composite[8, 8] == .black)
    }

    /// The colors that somebody has put together are there for a sheet as well.
    @Test func ownColorsCanBeChosen() {
        #expect(BuiltInPalette.current(in: editor.project) == nil)
        editor.change { $0.palette = [.black, .white, RGBA(r: 9, g: 8, b: 7, a: 255)] }
        let own = BuiltInPalette.current(in: editor.project)!
        #expect(own.colors.count == 3 && own.title == "Colors")
        editor.replaceSheet(with: own)
        #expect(editor.project.sheets.map(\.name) == ["Colors"] && editor.project.sheets[0].rows == 1 && editor.project.sheets[0].composite[40, 8] == RGBA(r: 9, g: 8, b: 7, a: 255))
    }

    @Test func theSymbolExists() { #expect(UIImage(systemName: "swatchpalette") != nil) }
}
