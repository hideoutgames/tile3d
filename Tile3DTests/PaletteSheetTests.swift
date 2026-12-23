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

    @Test func theSymbolExists() { #expect(UIImage(systemName: "swatchpalette") != nil) }
}
