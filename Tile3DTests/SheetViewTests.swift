import CoreGraphics
import Testing
import UIKit
@testable import Tile3D

/// The flat sheet stays where people moved it to.
@MainActor
struct SheetViewTests {
    private let editor: Editor
    private let view: PixelCanvasView

    init() {
        editor = Editor(document: ProjectDocument(project: .tileSet()))
        editor.mode = .pixel
        view = PixelCanvasView(editor: editor)
        view.frame = CGRect(x: 0, y: 0, width: 1180, height: 820)
        view.draw(in: view)
    }

    private var place: [CGFloat] { [view.scale, view.offset.x, view.offset.y].map { ($0 * 10).rounded() / 10 } }

    private func moveByHand() {
        view.zoom(by: 2.6, at: CGPoint(x: 420, y: 300))
        view.pan(by: CGPoint(x: -70, y: 45))
        view.draw(in: view)
    }

    @Test func itStaysOnTheWayToTheModelAndBack() {
        let whole = place
        moveByHand()
        let moved = place
        #expect(moved != whole)
        view.cornerScale = 0.2
        view.draw(in: view)
        #expect(place != moved)
        view.cornerScale = nil
        view.draw(in: view)
        #expect(place == moved)
        // Twice in a row works too.
        view.cornerScale = 0.2
        view.draw(in: view)
        view.cornerScale = nil
        view.draw(in: view)
        #expect(place == moved)
    }

    @Test func itStaysInANewView() {
        moveByHand()
        let next = PixelCanvasView(editor: editor)
        next.frame = view.frame
        next.draw(in: next)
        #expect(abs(next.scale - view.scale) < 0.01 && abs(next.offset.x - view.offset.x) < 0.5 && abs(next.offset.y - view.offset.y) < 0.5)
    }

    @Test func everySheetHasItsOwnPlace() throws {
        moveByHand()
        let first = try #require(editor.activeSheet?.id), moved = place
        let other = Sheet(name: "Other", image: PixelImage(width: 64, height: 64), tileSize: 16)
        editor.change { $0.sheets.append(other) }
        editor.activeSheetID = other.id
        view.draw(in: view)
        #expect(place != moved)
        editor.activeSheetID = first
        view.draw(in: view)
        #expect(place == moved)
    }

    @Test func showAllShowsAll() {
        let whole = place
        moveByHand()
        editor.pixels.showAll()
        view.draw(in: view)
        #expect(place == whole)
        view.cornerScale = 0.2
        view.draw(in: view)
        view.cornerScale = nil
        view.draw(in: view)
        #expect(place == whole)
    }

    @Test func aTileInFocusStaysWhereItIsToo() {
        moveByHand()
        let before = place
        editor.pixels.focus(on: PixelPoint(x: 2, y: 3))
        view.draw(in: view)
        let tile = place
        view.zoom(by: 1.4, at: CGPoint(x: 500, y: 400))
        view.draw(in: view)
        let moved = place
        #expect(moved != tile)
        view.cornerScale = 0.2
        view.draw(in: view)
        view.cornerScale = nil
        view.draw(in: view)
        #expect(place == moved)
        // Another look at a tile starts with the whole tile, and leaving it goes back to the place on the sheet.
        editor.pixels.leaveFocus()
        view.draw(in: view)
        #expect(place == before)
        editor.pixels.focus(on: PixelPoint(x: 2, y: 3))
        view.draw(in: view)
        #expect(place == tile)
    }

    // MARK: From tile to tile

    private var pixels: PixelController { editor.pixels }

    /// Where the tile in focus is on screen.
    private var spot: [CGFloat] {
        let area = view.rect(pixels.sheet!.workArea(ofTile: pixels.focus!))
        return [area.minX, area.minY, area.width].map { ($0 * 10).rounded() / 10 }
    }

    private var arrows: [UIButton] { view.subviews.compactMap { $0 as? UIButton } }
    /// Where they are, and where the tile is, give or take a tiny bit.
    private var arrowPlaces: [CGPoint] { arrows.map { CGPoint(x: $0.center.x.rounded(), y: $0.center.y.rounded()) } }

    private func isAt(_ place: [CGFloat]) -> Bool { zip(spot, place).allSatisfy { abs($0 - $1) < 0.6 } }

    @Test(arguments: [false, true]) func theNextTileTakesThePlaceOfTheLastOne(isRepeating: Bool) {
        pixels.focus(on: PixelPoint(x: 2, y: 3))
        pixels.isRepeating = isRepeating
        view.draw(in: view)
        let first = spot
        pixels.step(x: 1, y: 0)
        view.draw(in: view)
        #expect(isAt(first) && pixels.focus == PixelPoint(x: 3, y: 3))
        view.zoom(by: 1.7, at: CGPoint(x: 420, y: 300))
        view.pan(by: CGPoint(x: 160, y: -90))
        view.draw(in: view)
        let moved = spot, places = arrowPlaces
        #expect(!isAt(first))
        for (x, y) in [(1, 0), (0, -1), (-1, 0), (-1, 0), (0, 1)] {
            pixels.step(x: x, y: y)
            view.draw(in: view)
            // The arrows stay below the finger too.
            #expect(isAt(moved) && zip(arrowPlaces, places).allSatisfy { hypot($0.x - $1.x, $0.y - $1.y) < 2 })
        }
        // Quick taps, and a look at the model in between.
        pixels.step(x: 1, y: 0)
        pixels.step(x: 0, y: 1)
        view.draw(in: view)
        #expect(isAt(moved) && pixels.focus == PixelPoint(x: 3, y: 4))
        view.cornerScale = 0.2
        view.draw(in: view)
        view.cornerScale = nil
        view.draw(in: view)
        #expect(isAt(moved))
    }

    /// Whoever taps a tile sees it already.
    @Test func nothingMovesForATileThatWasTapped() {
        pixels.focus(on: PixelPoint(x: 2, y: 3))
        view.draw(in: view)
        let first = spot
        pixels.go(to: PixelPoint(x: 3, y: 3))
        view.draw(in: view)
        #expect(spot == first)
        view.zoom(by: 0.7, at: CGPoint(x: 420, y: 300))
        view.pan(by: CGPoint(x: -60, y: 20))
        view.draw(in: view)
        let moved = place
        pixels.go(to: PixelPoint(x: 4, y: 2))
        view.draw(in: view)
        #expect(place == moved && pixels.focus == PixelPoint(x: 4, y: 2))
    }

    @Test func arrowsStayInSight() {
        pixels.focus(on: PixelPoint(x: 2, y: 3))
        view.draw(in: view)
        let whole = view.rect(pixels.sheet!.area(ofTile: PixelPoint(x: 2, y: 3)))
        // Next to a tile that is there as a whole.
        #expect(Set(arrowPlaces) == Set([
            CGPoint(x: whole.minX - 34, y: whole.midY), CGPoint(x: whole.maxX + 34, y: whole.midY), CGPoint(x: whole.midX, y: whole.minY - 34), CGPoint(x: whole.midX, y: whole.maxY + 34)
        ].map { CGPoint(x: $0.x.rounded(), y: $0.y.rounded()) }))
        for (factor, x, y) in [(2.5, 0.0, 0.0), (1, 700, 0), (1, -1500, 300), (0.6, 0, -900), (3, 400, 1200)] {
            view.zoom(by: factor, at: CGPoint(x: 500, y: 400))
            view.pan(by: CGPoint(x: x, y: y))
            view.draw(in: view)
            #expect(arrows.count == 4 && arrows.allSatisfy { !$0.isHidden && view.clearArea.contains($0.frame.insetBy(dx: 8, dy: 8)) })
            for (index, arrow) in arrows.enumerated() {
                for other in arrows[(index + 1)...] { #expect(hypot(arrow.center.x - other.center.x, arrow.center.y - other.center.y) > 60) }
            }
        }
    }

    /// Nobody could follow a tile that is out of sight, so the next one comes back.
    @Test func theNextTileOfALostOneComesBack() {
        pixels.focus(on: PixelPoint(x: 2, y: 3))
        view.draw(in: view)
        let first = spot
        view.pan(by: CGPoint(x: 5000, y: 0))
        view.draw(in: view)
        #expect(!pixels.seesFocus)
        pixels.step(x: 1, y: 0)
        view.draw(in: view)
        #expect(spot == first)
    }
}
