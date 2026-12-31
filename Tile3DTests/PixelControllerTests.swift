import Foundation
import Testing
import UIKit
import simd
@testable import Tile3D

@MainActor
struct PixelControllerTests {
    private let red = RGBA(r: 255, g: 0, b: 0, a: 255)
    private let size = CGSize(width: 1000, height: 800)

    private func makeEditor(_ project: Project = .starter()) -> Editor {
        let editor = Editor(document: ProjectDocument(project: project))
        editor.mode = .pixel
        editor.pixels.color = red
        return editor
    }

    /// An empty sheet of 64 by 64 pixels with one drawn block.
    private func makeSketch() -> Editor {
        var project = Project.starter()
        var image = PixelImage(width: 64, height: 64)
        image.recolor(PixelMask(PixelRect(x: 2, y: 2, width: 4, height: 4))) { x, y, _ in RGBA(r: UInt8(x * 20), g: UInt8(y * 20), b: 200, a: 255) }
        image.recolor(PixelMask(PixelRect(x: 20, y: 0, width: 1, height: 16))) { _, _, _ in .black }
        project.sheets = [Sheet(name: "Sketch", image: image, tileSize: 16)]
        return makeEditor(project)
    }

    /// Runs one undoable step the way the main run loop would.
    private func step(_ editor: Editor, _ body: () -> Void) {
        editor.endMoment()
        body()
        editor.endMoment()
    }

    private func image(_ editor: Editor) -> PixelImage { editor.project.sheets[0].layers[0].image }

    private func drag(_ editor: Editor, _ points: [(Int, Int)]) {
        let pixels = editor.pixels!
        pixels.begin(at: PixelPoint(x: points[0].0, y: points[0].1))
        for (x, y) in points.dropFirst() { pixels.move(to: PixelPoint(x: x, y: y)) }
        pixels.end()
    }

    // MARK: Drawing

    @Test func aStrokeChangesTheProjectOnceAndUndoesAtOnce() {
        let editor = makeSketch(), pixels = editor.pixels!, before = image(editor)
        step(editor) {
            pixels.begin(at: PixelPoint(x: 30, y: 30))
            pixels.move(to: PixelPoint(x: 40, y: 30))
            #expect(image(editor).revision == before.revision)
            #expect(pixels.shownSheet?.layers[0].image[35, 30] == red)
            pixels.end()
        }
        #expect(image(editor)[35, 30] == red)
        #expect(pixels.live == nil)
        #expect(pixels.recentColors == [red])
        editor.undo()
        #expect(image(editor).pixels == before.pixels)
        editor.redo()
        #expect(image(editor)[35, 30] == red)
    }

    /// A menu item that does nothing when it is tapped only leaves people guessing.
    @Test func anOutlineIsOnlyOfferedWhereThereIsRoomForOne() {
        let editor = makeSketch(), pixels = editor.pixels!
        pixels.tool = .pencil
        pixels.focus(on: PixelPoint(x: 2, y: 2))
        #expect(!pixels.canOutline)
        step(editor) { drag(editor, [(38, 38), (39, 38)]) }
        #expect(pixels.canOutline)
        pixels.color = .black
        step(editor) { pixels.outlineShapes() }
        let after = image(editor)
        #expect(after[37, 38] == .black && after[40, 38] == .black && after[38, 37] == .black && after[38, 38] == red && after[37, 37].a == 0)
        // Painted from edge to edge, there is no room around the shape any more.
        step(editor) {
            editor.change { $0.sheets[0].layers[0].image.recolor(PixelMask(PixelRect(x: 32, y: 32, width: 16, height: 16))) { _, _, _ in .black } }
        }
        #expect(!pixels.canOutline)
    }

    /// Painting on protected pixels does nothing, so it has to say why.
    @Test func protectedPixelsStayEmpty() {
        let editor = makeSketch(), pixels = editor.pixels!
        pixels.tool = .pencil
        editor.change { $0.sheets[0].layers[0].locksAlpha = true }
        let before = image(editor)
        step(editor) { drag(editor, [(40, 40), (42, 40)]) }
        #expect(image(editor).pixels == before.pixels && editor.notice != nil)
        #expect(!pixels.canOutline)
        editor.notice = nil
        step(editor) { drag(editor, [(3, 3), (4, 3)]) }
        #expect(image(editor)[3, 3] == red && editor.notice == nil)
    }

    @Test func cancelledAndEmptyStrokesLeaveNoTrace() {
        let editor = makeSketch(), pixels = editor.pixels!, before = image(editor)
        // Without an open group, registering an undo step would fail the test.
        pixels.begin(at: PixelPoint(x: 30, y: 30))
        pixels.cancel()
        pixels.tool = .eraser
        drag(editor, [(40, 40), (50, 50)])
        #expect(image(editor).revision == before.revision)
    }

    @Test func lockedAndHiddenLayersCannotBeDrawnOn() {
        let editor = makeSketch()
        editor.document.project.sheets[0].layers[0].isLocked = true
        drag(editor, [(40, 40), (50, 50)])
        #expect(image(editor)[45, 45] == .clear)
    }

    @Test func theTileInFocusProtectsEverythingElse() {
        let editor = makeSketch(), pixels = editor.pixels!
        pixels.focus(on: PixelPoint(x: 1, y: 1))
        drag(editor, [(10, 20), (40, 20)])
        #expect(image(editor)[15, 20] == .clear && image(editor)[16, 20] == red && image(editor)[31, 20] == red && image(editor)[32, 20] == .clear)
        pixels.isRepeating = true
        drag(editor, [(30, 25), (34, 25)])
        #expect(image(editor)[31, 25] == red && image(editor)[18, 25] == red && image(editor)[34, 25] == .clear)
        #expect(!pixels.canStep(x: 3, y: 0) && pixels.canStep(x: 1, y: 0))
        pixels.step(x: 1, y: 0)
        #expect(pixels.focus == PixelPoint(x: 2, y: 1))
    }

    @Test func fillAndReplaceRespectTheTile() {
        let editor = makeSketch(), pixels = editor.pixels!
        pixels.staysInTile = true
        pixels.tool = .fill
        drag(editor, [(17, 5)])
        // Left of the black line only.
        #expect(image(editor)[19, 15] == red && image(editor)[21, 5] == .clear && image(editor)[15, 5] == .clear && image(editor)[17, 16] == .clear)
        pixels.tool = .replace
        pixels.color = .white
        drag(editor, [(20, 3)])
        #expect(image(editor)[20, 15] == .white && image(editor)[19, 15] == red)
    }

    @Test func shapesFollowTheFingerWithoutLeavingAnythingBehind() {
        let editor = makeSketch(), pixels = editor.pixels!, before = image(editor)
        pixels.tool = .rectangle
        pixels.begin(at: PixelPoint(x: 0, y: 0))
        pixels.move(to: PixelPoint(x: 60, y: 60))
        pixels.move(to: PixelPoint(x: 9, y: 9))
        #expect(pixels.dragLabel == "10 × 10")
        pixels.end()
        let changed = image(editor).difference(from: before)
        #expect(changed == PixelRect(x: 0, y: 0, width: 10, height: 10))
        #expect(image(editor)[4, 4] == before[4, 4])
        #expect(pixels.dragLabel == nil)
    }

    @Test func gradientsStayInTheShapeAndThePalette() {
        let editor = makeSketch(), pixels = editor.pixels!
        pixels.tool = .gradient
        pixels.color = Palette.standard[0]
        pixels.secondColor = Palette.standard[32]
        drag(editor, [(2, 40), (2, 60)])
        let allowed = Set(Palette.standard)
        #expect(allowed.contains(image(editor)[2, 40]) && allowed.contains(image(editor)[2, 63]))
        #expect(image(editor)[2, 38] == pixels.color && image(editor)[2, 63] == pixels.secondColor)
        #expect(image(editor)[3, 3].b == 200)
    }

    // MARK: Selecting

    @Test func floatingPixelsLeaveWhatIsBelowThemAlone() {
        let editor = makeSketch(), pixels = editor.pixels!, before = image(editor)
        pixels.tool = .select
        drag(editor, [(2, 2), (5, 5)])
        #expect(pixels.selection == PixelMask(PixelRect(x: 2, y: 2, width: 4, height: 4)))
        // Across the black line and on to an empty place.
        step(editor) { drag(editor, [(3, 3), (20, 3)]) }
        #expect(image(editor)[20, 3] == before[3, 3] && image(editor)[3, 3] == .clear)
        step(editor) { drag(editor, [(20, 3), (40, 3)]) }
        #expect(image(editor)[20, 3] == .black)
        #expect(image(editor)[40, 3] == before[3, 3])
        #expect(pixels.selection?.bounds == PixelRect(x: 39, y: 2, width: 4, height: 4))
        editor.undo()
        #expect(pixels.selection?.bounds == PixelRect(x: 19, y: 2, width: 4, height: 4))
        editor.undo()
        #expect(pixels.selection?.bounds == PixelRect(x: 2, y: 2, width: 4, height: 4))
        #expect(image(editor).pixels == before.pixels)
    }

    @Test func deletingFloatingPixelsUncoversWhatWasBelow() {
        let editor = makeSketch(), pixels = editor.pixels!
        pixels.tool = .select
        drag(editor, [(2, 2), (5, 5)])
        drag(editor, [(3, 3), (20, 3)])
        pixels.deleteSelection()
        #expect(image(editor)[20, 3] == .black && image(editor)[19, 3] == .clear && image(editor)[3, 3] == .clear)
    }

    @Test func scalingBackAndForthKeepsTheDetail() {
        let editor = makeSketch(), pixels = editor.pixels!, before = image(editor)
        pixels.tool = .select
        drag(editor, [(2, 2), (5, 5)])
        for corner in [(3, 3), (12, 12), (6, 6)] {
            pixels.beginScaling(SelectionHandle(x: 1, y: 1))
            pixels.move(to: PixelPoint(x: corner.0, y: corner.1))
            pixels.end()
        }
        #expect(image(editor).pixels == before.pixels)
        pixels.turnSelection()
        #expect(image(editor)[5, 2] == before[2, 2])
        pixels.flipSelection(horizontally: true)
        #expect(image(editor)[2, 2] == before[2, 2] && image(editor)[2, 5] == before[5, 2])
    }

    @Test func tapsSelectATileAndDeselect() {
        let editor = makeSketch(), pixels = editor.pixels!
        pixels.tool = .select
        drag(editor, [(20, 20)])
        #expect(pixels.selection?.bounds == PixelRect(x: 16, y: 16, width: 16, height: 16))
        drag(editor, [(50, 50)])
        #expect(pixels.selection == nil)
        pixels.tool = .wand
        drag(editor, [(20, 4)])
        #expect(pixels.selection?.bounds == PixelRect(x: 20, y: 0, width: 1, height: 16))
        // The selection stays, and drawing only reaches what is selected.
        pixels.tool = .pencil
        drag(editor, [(18, 4), (22, 4)])
        #expect(image(editor)[20, 4] == red && image(editor)[19, 4] == .clear && image(editor)[21, 4] == .clear)
        #expect(editor.notice != nil)
        pixels.deselect()
        drag(editor, [(18, 6), (22, 6)])
        #expect(image(editor)[19, 6] == red)
    }

    // MARK: Moving around

    @Test func theMoveToolIsFirstAndNeverPaints() {
        let editor = makeBlocks(), pixels = editor.pixels!, before = image(editor)
        #expect(PixelController(editor: editor).tool == .move)
        pixels.tool = .move
        let place = touch(SIMD3(0.5, 0.5, 1), editor)
        #expect(!pixels.canGrab(place))
        pixels.tap(place)
        #expect(pixels.lastTile == PixelPoint(x: 0, y: 0) && pixels.markedTile == PixelPoint(x: 0, y: 0))
        #expect(image(editor).revision == before.revision)
    }

    @Test func thePencilKeepsDrawingWhileFingersMove() {
        let editor = makeBlocks(), pixels = editor.pixels!
        pixels.tool = .eraser
        pixels.tool = .move
        var place = touch(SIMD3(0.5, 0.5, 1), editor)
        place.isPencil = true
        pixels.tap(place)
        #expect(pixels.drawingTool == .eraser)
        #expect(image(editor).pixels.count { $0 == .clear } == 1)
        // A double tap changes what the Pencil does, and leaves the finger alone.
        editor.switchEraser()
        #expect(pixels.tool == .move && pixels.drawingTool == .pencil)
        pixels.tap(place)
        #expect(image(editor).pixels.count { $0 == red } == 1)
        editor.switchEraser()
        #expect(pixels.tool == .move && pixels.drawingTool == .eraser)
    }

    @Test func choosingAColorMeansDrawing() {
        let editor = makeSketch(), pixels = editor.pixels!
        pixels.tool = .move
        pixels.choose(.white)
        #expect(pixels.tool == .pencil && pixels.color == .white)
        pixels.tool = .fill
        pixels.tool = .move
        pixels.choose(red)
        #expect(pixels.tool == .fill)
        pixels.tool = .eraser
        pixels.choose(.white)
        #expect(pixels.tool == .eraser)
        pixels.tool = .move
        pixels.choose(red)
        #expect(pixels.tool == .pencil)
    }

    @Test func toolsThatNeedTheSheetGiveWayOnTheModel() {
        let editor = makeSketch(), pixels = editor.pixels!
        pixels.tool = .lasso
        pixels.paint(onModel: true)
        #expect(pixels.tool == .move && pixels.drawingTool == .pencil)
        pixels.paint(onModel: false)
        #expect(pixels.drawingTool == .lasso)
    }

    @Test func theCornerFollowsTheBrush() {
        var project = Project.starter()
        let sheet = project.sheets[0].id
        for x in 0..<2 {
            let left = Float(x * 48), top = Float(32)
            project.layers[0].mesh.setFace(
                [SIMD3(Float(x), 0, 0), SIMD3(Float(x + 1), 0, 0), SIMD3(Float(x + 1), 1, 0), SIMD3(Float(x), 1, 0)],
                uv: [SIMD2(left, top + 16), SIMD2(left + 16, top + 16), SIMD2(left + 16, top), SIMD2(left, top)], sheet: sheet)
        }
        let editor = makeEditor(project), pixels = editor.pixels!
        pixels.paintsOnModel = true
        pixels.tool = .pencil
        editor.camera = OrbitCamera(target: SIMD3(1, 0.5, 0), yaw: 0, pitch: 0, distance: 4)
        pixels.beginStroke(touch(SIMD3(0.3, 0.5, 0), editor))
        pixels.moveStroke(touch(SIMD3(0.6, 0.5, 0), editor))
        #expect(pixels.markedTile == PixelPoint(x: 0, y: 2))
        pixels.moveStroke(touch(SIMD3(1.5, 0.5, 0), editor))
        #expect(pixels.markedTile == PixelPoint(x: 3, y: 2))
        pixels.endStroke()
    }

    @Test func placedPicturesFloatUntilTheyAreInPlace() {
        let editor = makeSketch(), pixels = editor.pixels!, before = image(editor)
        pixels.focus(on: PixelPoint(x: 1, y: 0))
        pixels.place(PixelImage(width: 3, height: 3, fill: red))
        #expect(pixels.tool == .select)
        #expect(image(editor)[16, 0] == red && image(editor)[18, 2] == red && image(editor)[19, 0] == .clear)
        drag(editor, [(17, 1), (18, 6)])
        #expect(image(editor)[16, 0] == before[16, 0] && image(editor)[19, 7] == red)
    }

    @Test func movingWrapsWhileTheTileRepeats() {
        let editor = makeSketch(), pixels = editor.pixels!
        pixels.focus(on: PixelPoint(x: 0, y: 0))
        pixels.isRepeating = true
        pixels.selectAll()
        drag(editor, [(8, 8), (20, 8)])
        // Two pixels moved twelve to the right come back in on the left.
        #expect(image(editor)[14, 2].b == 200 && image(editor)[1, 2].b == 200 && image(editor)[2, 2] == .clear)
        #expect(image(editor).pixels.count { $0.b == 200 } == 16)
    }

    // MARK: Tiles and colors

    @Test func tileActionsTouchEveryLayer() {
        let editor = makeSketch(), pixels = editor.pixels!
        editor.document.project.sheets[0].layers.append(PixelLayer(name: "", image: PixelImage(width: 64, height: 64)))
        editor.document.project.sheets[0].layers[1].image[0, 0] = red
        pixels.focus(on: PixelPoint(x: 0, y: 0))
        pixels.turnTile()
        #expect(editor.project.sheets[0].layers[1].image[15, 0] == red)
        pixels.shiftTile(x: 1, y: 0)
        #expect(editor.project.sheets[0].layers[1].image[0, 0] == red)
        #expect(image(editor)[20, 3] == .black)
        pixels.clearTile()
        #expect(editor.project.sheets[0].layers.allSatisfy { $0.image[0, 0] == .clear })
        #expect(image(editor)[20, 3] == .black)
    }

    @Test func adjustingShowsTheResultBeforeItCounts() {
        let editor = makeSketch(), pixels = editor.pixels!, before = image(editor)
        pixels.beginAdjusting()
        pixels.adjustment?.brightness = -1
        #expect(pixels.shownSheet?.layers[0].image[3, 3] == .black)
        #expect(image(editor).revision == before.revision)
        pixels.finishAdjusting(keeping: false)
        #expect(pixels.shownSheet?.layers[0].image.revision == before.revision)
        pixels.beginAdjusting()
        pixels.adjustment?.brightness = -1
        pixels.adjustment?.brightness = 0
        pixels.adjustment?.hue = 0.5
        // A touch on the canvas must not throw the adjustment away.
        pixels.tool = .pencil
        drag(editor, [(30, 30), (40, 40)])
        pixels.finishAdjusting(keeping: true)
        #expect(image(editor)[35, 35] == .clear)
        #expect(image(editor)[3, 3] == ColorAdjustment(hue: 0.5).apply(to: before[3, 3]))
        #expect(pixels.adjustment == nil && pixels.live == nil)
    }

    @Test func rampsAndMovesChangeThePalette() {
        let editor = makeEditor(), pixels = editor.pixels!
        editor.document.project.palette = [.black, .white]
        pixels.color = .white
        pixels.addRamp(from: .black, steps: 3)
        #expect(editor.project.palette.count == 5 && editor.project.palette.first == .black && editor.project.palette.last == .white)
        pixels.movePaletteColor(.white, before: .black)
        #expect(editor.project.palette.first == .white)
        pixels.movePaletteColor(.white, before: nil)
        #expect(editor.project.palette.last == .white)
        pixels.addColorToPalette()
        #expect(editor.project.palette.count == 5)
    }

    @Test func undoingAShorterSheetDropsWhatIsGone() {
        let editor = makeSketch(), pixels = editor.pixels!
        step(editor) { editor.updateSheet(editor.project.sheets[0].id, name: "", tileSize: 16, columns: 4, rows: 8) }
        pixels.focus(on: PixelPoint(x: 0, y: 7))
        editor.undo()
        #expect(pixels.focus == nil)
    }

    /// A new name or more room changes nothing about the tile that somebody has chosen.
    @Test func theChosenTileStaysWhenItsSheetGrows() {
        let editor = makeSketch(), sheet = editor.project.sheets[0], tile = TileBrush(area: PixelRect(x: 2, y: 1, width: 1, height: 1))
        func change(tileSize: Int = 16, rows: Int) -> TileBrush {
            editor.modeling.brush = tile
            step(editor) { editor.updateSheet(sheet.id, name: "Wall", tileSize: tileSize, columns: 4, rows: rows) }
            return editor.modeling.brush
        }
        #expect(change(rows: 8) == tile && change(rows: 2) == tile)
        // It is cut off, or means another part of the picture.
        #expect(change(rows: 1) == TileBrush() && change(tileSize: 8, rows: 8) == TileBrush())
    }

    // MARK: Mirror

    /// Pixels that changed, by row.
    private func drawn(_ editor: Editor, row: Int) -> [Int] { (0..<64).filter { image(editor)[$0, row] == red } }

    @Test func theLineComesAlongFromTileToTile() {
        let editor = makeSketch(), pixels = editor.pixels!
        pixels.sheetMirror.isOn = true
        drag(editor, [(33, 40), (35, 40)])
        #expect(drawn(editor, row: 40) == [33, 34, 35, 44, 45, 46])
        // It shows in the middle of the tile that was drawn on.
        #expect(pixels.mirrorLine(0)?.place == 2 * 40)
        #expect(pixels.mirrorLine(0)?.area == PixelRect(x: 32, y: 32, width: 16, height: 16))
        #expect(pixels.mirrorLine(1) == nil)
        drag(editor, [(50, 40)])
        #expect(drawn(editor, row: 40).suffix(2) == [50, 61])
        #expect(pixels.mirrorLine(0)?.place == 2 * 56)
    }

    @Test func aLineBetweenTwoTilesMirrorsOneOntoTheOther() {
        let editor = makeSketch(), pixels = editor.pixels!
        pixels.sheetMirror.isOn = true
        pixels.lastTile = PixelPoint(x: 1, y: 1)
        // Close to the border is close enough.
        pixels.moveMirror(0, to: 32.7, reach: 1)
        #expect(pixels.mirrorLine(0)?.place == 64)
        #expect(pixels.mirrorLine(0)?.area == pixels.sheet?.bounds)
        #expect(pixels.dragLabel == String(localized: "Between Tiles"))
        drag(editor, [(20, 40), (22, 40)])
        #expect(drawn(editor, row: 40) == [20, 21, 22, 41, 42, 43])
        // It works from the other side too, also when strokes stay inside of their tile.
        pixels.staysInTile = true
        drag(editor, [(33, 44), (50, 44)])
        #expect(drawn(editor, row: 44) == Array(16...30) + Array(33...47))
        // Even brushes land on the matching pixels.
        pixels.brushSize = 2
        drag(editor, [(20, 50)])
        #expect(drawn(editor, row: 50) == [20, 21, 42, 43])
    }

    @Test func aLineCanGoThroughPixels() {
        let editor = makeSketch(), pixels = editor.pixels!
        pixels.sheetMirror.isOn = true
        pixels.sheetMirror.axes = [0, 1]
        pixels.moveMirror(0, to: 26.6, reach: 0.4)
        pixels.moveMirror(1, to: 45, reach: 0.4)
        #expect(pixels.mirrorLine(0)?.place == 53 && pixels.mirrorLine(1)?.place == 90)
        drag(editor, [(24, 40)])
        #expect(drawn(editor, row: 40) == [24, 28] && drawn(editor, row: 49) == [24, 28])
        // Nothing can be put outside of the sheet.
        pixels.moveMirror(0, to: -20, reach: 0.4)
        #expect(pixels.mirrorLine(0)?.place == 1)
        pixels.moveMirror(0, to: 900, reach: 0.4)
        #expect(pixels.mirrorLine(0)?.place == 127)
    }

    @Test func inTheMiddleOfATileTheLineGoesAlongAgain() {
        let editor = makeSketch(), pixels = editor.pixels!
        pixels.sheetMirror.isOn = true
        pixels.lastTile = PixelPoint(x: 0, y: 2)
        pixels.moveMirror(0, to: 32, reach: 1)
        pixels.moveMirror(0, to: 39.6, reach: 1)
        #expect(pixels.dragLabel == String(localized: "Middle"))
        #expect(pixels.lastTile == PixelPoint(x: 2, y: 2))
        #expect(pixels.mirrorLine(0)?.place == 2 * 40)
        drag(editor, [(1, 40)])
        #expect(drawn(editor, row: 40) == [1, 14])
    }

    /// Every move of a line is a step, also from the middle of one tile to the middle of another.
    @Test func movingALineIsAStep() {
        let editor = makeSketch(), pixels = editor.pixels!
        func move(_ axis: Int = 0, to places: Double...) {
            editor.inOneStep {
                for place in places { pixels.moveMirror(axis, to: place, reach: 1) }
                pixels.settleMirror()
            }
        }
        var steps: Int { editor.document.history.past.count }
        pixels.sheetMirror.isOn = true
        pixels.sheetMirror.axes = [0, 1]
        editor.inOneStep { drag(editor, [(20, 20)]) }
        let start = steps
        #expect(pixels.mirrorLine(0)?.place == 2 * 24)
        move(to: 27, 30, 32.4)
        #expect(steps == start + 1 && editor.lastStepName == .moveMirror && pixels.mirrorLine(0)?.place == 64 && pixels.mirrorLine(1)?.place == 2 * 24)
        move(1, to: 40)
        #expect(steps == start + 2 && pixels.mirrorLine(0)?.place == 64 && pixels.mirrorLine(1)?.place == 2 * 40 && pixels.lastTile == PixelPoint(x: 1, y: 2))
        move(to: 56)
        #expect(steps == start + 3 && pixels.mirrorLine(0)?.place == 2 * 56 && pixels.lastTile == PixelPoint(x: 3, y: 2))
        // Back where it was, nothing has happened.
        move(to: 50, 56)
        #expect(steps == start + 3)
        editor.undo()
        #expect(pixels.mirrorLine(0)?.place == 64 && pixels.mirrorLine(1)?.place == 2 * 40 && pixels.lastTile == PixelPoint(x: 1, y: 2))
        editor.undo()
        #expect(pixels.mirrorLine(0)?.place == 64 && pixels.mirrorLine(1)?.place == 2 * 24)
        editor.undo()
        #expect(pixels.mirrorLine(0)?.place == 2 * 24 && steps == start)
        editor.redo()
        editor.redo()
        editor.redo()
        #expect(pixels.mirrorLine(0)?.place == 2 * 56 && pixels.mirrorLine(1)?.place == 2 * 40)
        // A finger that is taken away leaves everything as it was.
        pixels.moveMirror(0, to: 8, reach: 1)
        #expect(pixels.mirrorLine(0)?.place == 2 * 8)
        pixels.cancelMirror()
        #expect(pixels.mirrorLine(0)?.place == 2 * 56 && steps == start + 3)
    }

    @Test func aSingleTileOnlyKnowsLinesThatGoThroughIt() {
        let editor = makeSketch(), pixels = editor.pixels!
        pixels.sheetMirror.isOn = true
        pixels.moveMirror(0, to: 36, reach: 0.4)
        pixels.focus = PixelPoint(x: 1, y: 1)
        #expect(pixels.mirrorLine(0)?.place == 2 * 24)
        pixels.focus = PixelPoint(x: 2, y: 1)
        #expect(pixels.mirrorLine(0)?.place == 2 * 36)
        #expect(pixels.mirrorLine(0)?.area == PixelRect(x: 32, y: 16, width: 16, height: 16))
        pixels.moveMirror(0, to: 90, reach: 0.4)
        #expect(pixels.mirrorLine(0)?.place == 2 * 48 - 1)
    }

    @Test func touchesGoToTheCanvasOfTheMode() {
        let editor = makeSketch(), old = SceneCanvasView(editor: editor), stage = PixelStageView(editor: editor)
        for view in [old, stage] as [UIView] {
            view.frame = CGRect(origin: .zero, size: size)
            view.layoutIfNeeded()
        }
        let middle = CGPoint(x: 300, y: 300)
        #expect(old.hitTest(middle, with: nil) == nil && stage.hitTest(middle, with: nil) is PixelCanvasView)
        editor.mode = .model
        #expect(old.hitTest(middle, with: nil) == old && stage.hitTest(middle, with: nil) == nil)
    }

    // MARK: Painting on the model

    /// Two blocks side by side that mirror each other, all sides with the same tile.
    private func makeBlocks() -> Editor {
        var project = Project.starter()
        let sheet = project.sheets[0].id
        for x in [Float(-1), 0] {
            project.layers[0].mesh.addBlock(at: SIMD3(x, 0, 0), size: 1, uv: { _ in [SIMD2(0, 16), SIMD2(16, 16), SIMD2(16, 0), SIMD2(0, 0)] }, sheet: sheet)
        }
        let editor = makeEditor(project)
        editor.pixels.paintsOnModel = true
        editor.pixels.tool = .pencil
        editor.camera = OrbitCamera(target: SIMD3(0, 0.5, 0.5), yaw: 0, pitch: 0, distance: 5)
        return editor
    }

    private func touch(_ point: SIMD3<Float>, _ editor: Editor) -> CanvasTouch {
        CanvasTouch(location: editor.camera.project(point, in: size)!, size: size, camera: editor.camera)
    }

    @Test func aStrokeOnASharedTileOffersToMakeItUnique() throws {
        let editor = makeBlocks(), pixels = editor.pixels!, before = editor.project
        step(editor) {
            pixels.beginStroke(touch(SIMD3(0.2, 0.5, 1), editor))
            pixels.moveStroke(touch(SIMD3(0.8, 0.5, 1), editor))
            pixels.endStroke()
        }
        #expect(image(editor).difference(from: before.sheets[0].layers[0].image).width >= 9)
        let offer = try #require(pixels.offer)
        #expect(offer.bystanders.count == 9)
        step(editor) { pixels.acceptOffer() }
        #expect(pixels.offer == nil)
        #expect(image(editor).cropped(to: before.sheets[0].bounds).pixels == before.sheets[0].layers[0].image.pixels)
        #expect(editor.project.sheets[0].height > before.sheets[0].height)
        editor.undo()
        editor.undo()
        #expect(image(editor).pixels == before.sheets[0].layers[0].image.pixels)
        #expect(editor.project.layers[0].mesh.faces == before.layers[0].mesh.faces)
        #expect(editor.project.sheets[0].height == before.sheets[0].height)
    }

    @Test func strokesRunFromOneObjectToTheNext() throws {
        let start = makeBlocks()
        var project = start.project, layer = project.layers[0]
        layer.id = UUID()
        layer.mesh.updateVertices(layer.mesh.vertices.indices) { $1.position += SIMD3(2, 0, -1) }
        project.objects.append(SceneObject(name: "Second", layers: [layer]))
        let editor = makeEditor(project), pixels = editor.pixels!
        pixels.paintsOnModel = true
        pixels.tool = .pencil
        editor.camera = start.camera
        step(editor) {
            pixels.beginStroke(touch(SIMD3(0.5, 0.5, 1), editor))
            pixels.moveStroke(touch(SIMD3(1.5, 0.5, 0), editor))
            pixels.endStroke()
        }
        let offer = try #require(pixels.offer)
        #expect(Set(offer.stroke.marks.keys.map(\.layer)) == [project.layers[0].id, layer.id])
        step(editor) { pixels.acceptOffer() }
        for object in editor.project.objects.indices {
            let faces = zip(editor.project.objects[object].layers[0].mesh.faces, project.objects[object].layers[0].mesh.faces)
            #expect(faces.contains { $0 != $1 })
        }
        #expect(editor.project.activeObjectID == project.activeObjectID)
        editor.undo()
        editor.undo()
        #expect(editor.project.objects[1].layers[0].mesh.faces == layer.mesh.faces)
    }

    @Test func theOfferGoesAwayAndDoesNotNag() {
        let editor = makeBlocks(), pixels = editor.pixels!
        for index in 0..<4 {
            pixels.color = Palette.standard[index + 1]
            pixels.tap(touch(SIMD3(0.5, 0.5, 1), editor))
            #expect((pixels.offer != nil) == (index < 2))
        }
        pixels.makesUnique = true
        pixels.color = .white
        pixels.tap(touch(SIMD3(0.5, 0.5, 1), editor))
        #expect(pixels.offer == nil)
        #expect(Set(editor.project.layers[0].mesh.faces.map(\.pixelArea)).count == 2)
    }

    @Test func mirroringPaintsTheOtherSideOfTheModel() {
        let editor = makeBlocks(), pixels = editor.pixels!
        pixels.makesUnique = true
        editor.mirror.isOn = true
        pixels.tap(touch(SIMD3(0.25, 0.75, 1), editor))
        let mesh = editor.project.layers[0].mesh, changed = mesh.faces.indices.filter { mesh.faces[$0].pixelArea.y >= 128 }
        #expect(changed.count == 2)
        #expect(Set(changed.map { mesh.center(of: $0).x }) == [-0.5, 0.5])
        // Both faces read from left to right, so the dot is on opposite sides of their tiles.
        let dots = changed.map { index -> Int in
            let tile = image(editor).cropped(to: mesh.faces[index].pixelArea)
            return tile.pixels.firstIndex(of: red)! % 16
        }
        #expect(dots.reduce(0, +) == 15)
    }

    @Test func theMirrorOfTheModelCanStandAnywhere() {
        let editor = makeBlocks(), pixels = editor.pixels!
        pixels.makesUnique = true
        editor.mirror.isOn = true
        // Through the middle of the right block: both halves of one tile, and the block on the left stays as it is.
        editor.mirror.put(at: SIMD3(0.5, 0, 0))
        pixels.tap(touch(SIMD3(0.28, 0.72, 1), editor))
        let mesh = editor.project.layers[0].mesh, changed = mesh.faces.indices.filter { mesh.faces[$0].pixelArea.y >= 128 }
        #expect(changed.map { mesh.center(of: $0).x } == [0.5])
        let tile = image(editor).cropped(to: mesh.faces[changed[0]].pixelArea)
        #expect(tile.pixels.indices.filter { tile.pixels[$0] == red }.map { $0 % 16 } == [4, 11])
        // Up and down as well, which makes four of them.
        editor.mirror.axes = [0, 1]
        editor.mirror.put(at: SIMD3(0.5, 0.5, 0))
        pixels.tap(touch(SIMD3(0.4, 0.9, 1), editor))
        let after = image(editor).cropped(to: editor.project.layers[0].mesh.faces[changed[0]].pixelArea)
        #expect(after.pixels.count { $0 == red } == 2 + 4)
    }

    @Test func theMirrorIsTakenBeforeThePaint() {
        let editor = makeBlocks(), pixels = editor.pixels!, before = image(editor)
        editor.camera = OrbitCamera(target: SIMD3(0, 0.5, 0.5), yaw: 0.4, pitch: 0.4, distance: 9)
        editor.mirror.isOn = true
        let place = editor.mirror.handle(0, editor.camera, size), start = touch(place, editor)
        #expect(pixels.canGrab(start))
        pixels.beginStroke(start)
        pixels.moveStroke(touch(place + SIMD3(1, 0, 0), editor))
        #expect(pixels.dragLabel != nil)
        pixels.endStroke()
        #expect(pixels.dragLabel == nil)
        #expect(editor.mirror.current?.place.x == 1)
        #expect(image(editor).revision == before.revision)
    }

    @Test func restingAFingerPicksAColor() async throws {
        let editor = makeBlocks(), pixels = editor.pixels!, before = image(editor)
        let place = touch(SIMD3(0.5, 0.5, 1), editor)
        pixels.beginStroke(place)
        try await Task.sleep(for: .milliseconds(320))
        #expect(pixels.loupe?.color == before[8, 8])
        pixels.cancelStroke()
        #expect(pixels.menu(place) == nil)
        #expect(pixels.color == before[8, 8])
        #expect(!pixels.isPicking && pixels.loupe == nil)
        #expect(image(editor).revision == before.revision)
    }

    @Test func aSlowTapIsStillATap() {
        let editor = makeBlocks(), pixels = editor.pixels!
        let place = touch(SIMD3(0.5, 0.5, 1), editor)
        // What the canvas does when a finger rests for a moment and lifts without moving.
        pixels.beginStroke(place)
        pixels.cancelStroke()
        #expect(pixels.menu(place) == nil)
        #expect(image(editor).pixels.count { $0 == red } == 1)
    }

    @Test func strokesMayStartNextToTheModel() {
        let editor = makeBlocks(), pixels = editor.pixels!
        var start = touch(SIMD3(3, 0.5, 1), editor), end = touch(SIMD3(0.2, 0.5, 1), editor)
        (start.isPencil, end.isPencil) = (true, true)
        pixels.beginStroke(start)
        for step in 0...10 {
            var next = start
            next.location.x += (end.location.x - start.location.x) * Double(step) / 10
            pixels.moveStroke(next)
        }
        pixels.endStroke()
        #expect(image(editor).pixels.count { $0 == red } > 6)
    }

    @Test func fillingAFaceStaysOnItsTile() {
        let editor = makeBlocks(), pixels = editor.pixels!
        pixels.tool = .fill
        pixels.tap(touch(SIMD3(0.5, 0.5, 1), editor))
        #expect(image(editor).pixels.count { $0 == red } == 256)
        #expect(image(editor)[16, 0] != red)
    }

    // MARK: Symbols

    @Test func everySymbolExists() {
        let names = PixelTool.allCases.map(\.symbol) + [
            Symbols.flipHorizontally, Symbols.flipVertically, Symbols.outline, "square.grid.3x3.fill", "cube.fill", "arrow.up.left.and.down.right.magnifyingglass", "xmark.square", "plus.magnifyingglass", "square.grid.3x3", "repeat", "square.on.square.dashed",
            "arrow.up.and.down.and.arrow.left.and.right", "square.split.2x2", "square.dashed", "arrow.left.arrow.right", "applepencil.gen1",
            "checkmark.square", "drop.halffull", "paintpalette", "sun.max", "circle.lefthalf.filled", "rectangle.2.swap", "eyedropper", "checkerboard.shield",
            "lock.square", "lock.square.fill", "link", "arrow.up.left.and.arrow.down.right", "rectangle.fill", "circle.fill", "cube", "scissors"
        ]
        for name in names { #expect(UIImage(systemName: name) != nil, "\(name)") }
    }
}
