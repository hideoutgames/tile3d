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
}
