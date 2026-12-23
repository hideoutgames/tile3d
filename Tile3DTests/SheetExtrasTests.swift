import Foundation
import Testing
@testable import Tile3D

/// Everything that belongs to a sheet besides its colors: light and motion.
struct SheetExtrasTests {
    private func sheet() -> Sheet {
        var sheet = Sheet.starter(palette: Palette.standard)
        var glow = PixelLayer(name: "", image: PixelImage(width: sheet.width, height: sheet.height))
        glow.image[3, 4] = .white
        sheet.glow = glow
        sheet.moving = [MovingTile(width: 16, height: 16, frames: [PixelPoint(x: 0, y: 0), PixelPoint(x: 16, y: 0), PixelPoint(x: 0, y: 32)], rate: 6)]
        return sheet
    }

    @Test func lightAndMotionAreSaved() throws {
        var project = Project.starter()
        project.sheets = [sheet()]
        let saved = try ProjectPackage.read(ProjectPackage.write(project))
        #expect(saved.sheets[0].glow?.image.pixels == project.sheets[0].glow?.image.pixels)
        #expect(saved.sheets[0].moving == project.sheets[0].moving)
        #expect(saved.sheets[0].composite.pixels == project.sheets[0].composite.pixels)
    }

    /// Sheets without any of it are saved the way they always were, and older files know nothing about it.
    @Test func plainSheetsStayPlain() throws {
        let data = try JSONEncoder().encode(Sheet.starter(palette: Palette.standard)), text = String(decoding: data, as: UTF8.self)
        #expect(!text.contains("glow") && !text.contains("moving"))
        let sheet = try JSONDecoder().decode(Sheet.self, from: data)
        #expect(sheet.glow == nil && sheet.moving.isEmpty)
    }

    @Test func undoBringsLightBack() {
        var before = Project.starter()
        before.sheets = [sheet()]
        var after = before
        after.sheets[0].glow?.image[3, 4] = .clear
        after.sheets[0].moving = []
        let restored = ProjectMemory(before, comparedTo: after).restored(from: after)
        #expect(restored.sheets[0].glow?.image.pixels == before.sheets[0].glow?.image.pixels)
        #expect(restored.sheets[0].glow?.image.revision == before.sheets[0].glow?.image.revision)
        #expect(restored.sheets[0].moving == before.sheets[0].moving)
    }

    @Test func sheetsOnlyMatchWithTheSameLight() {
        var project = Project.starter()
        project.sheets = [sheet()]
        var other = sheet()
        #expect(project.sheet(like: other) != nil)
        other.glow?.image[0, 0] = .white
        #expect(project.sheet(like: other) == nil)
        other = sheet()
        other.moving[0].rate = 3
        #expect(project.sheet(like: other) == nil)
    }

    @Test func picturesTakeTurns() {
        var tile = MovingTile(width: 16, height: 16, frames: [0, 16, 32].map { PixelPoint(x: $0, y: 0) }, rate: 10)
        #expect((0..<7).map { tile.frame(at: Double($0) / 10 + 0.01) } == [0, 1, 2, 0, 1, 2, 0])
        #expect(tile.offset(to: 2) == SIMD2(32, 0) && tile.duration == 0.3)
        tile.swings = true
        #expect((0..<7).map { tile.frame(at: Double($0) / 10 + 0.01) } == [0, 1, 2, 1, 0, 1, 2])
        #expect(tile.frame(at: -0.05) == 1)
    }

    /// A smaller sheet takes the pictures along that no longer fit.
    @Test func smallerSheetsLosePictures() {
        var sheet = sheet()
        sheet.resize(width: sheet.width, height: 32)
        #expect(sheet.moving.first?.frames.count == 2)
        sheet.resize(width: 16, height: 32)
        #expect(sheet.moving.isEmpty)
        #expect(sheet.glow?.image.width == 16)
    }
}
