import CoreGraphics
import Testing
@testable import Tile3D

/// The sheet always shows all of its columns, and ends on a whole row.
struct SheetFitTests {
    private static let width: CGFloat = 272

    @Test(arguments: [(8, 16, 16), (8, 8, 16), (9, 9, 18), (5, 3, 16), (40, 2, 16), (32, 32, 16), (3, 40, 8)])
    func everyColumnFits(columns: Int, rows: Int, tileSize: Int) {
        for maxHeight in [CGFloat(160), 320, 372, 560] {
            let fit = SheetFit(columns: columns, rows: rows, tileSize: tileSize, width: Self.width, maxHeight: maxHeight)
            #expect(abs(fit.pixels.width * fit.scale + SheetFit.margin * 2 - Self.width) < 0.01)
            let tile = fit.scale * CGFloat(tileSize), shown = (fit.height - SheetFit.margin * 2) / tile
            let isWhole = fit.height >= fit.pixels.height * fit.scale + SheetFit.margin * 2 - 0.01
            // Either everything is there, or it stops between two rows.
            #expect(isWhole || abs(shown - shown.rounded()) < 0.01)
            #expect(isWhole || fit.height <= maxHeight)
        }
    }

    @Test func theTileSetIsCrisp() {
        let fit = SheetFit(columns: 8, rows: 16, tileSize: 16, width: Self.width, maxHeight: 372)
        #expect(fit.scale == 2)
        #expect(fit.height == 368)
    }

    @Test func narrowSheetsStaySmall() {
        let fit = SheetFit(columns: 1, rows: 1, tileSize: 16, width: Self.width, maxHeight: 372)
        #expect(fit.pixels.width * fit.scale == 128)
        #expect(fit.height == 144)
    }

    @Test func longStripsLeaveRoomForZooming() {
        #expect(SheetFit(columns: 40, rows: 2, tileSize: 16, width: Self.width, maxHeight: 372).height == 80)
        #expect(SheetFit(columns: 40, rows: 1, tileSize: 16, width: Self.width, maxHeight: 372).height == 48)
    }
}
