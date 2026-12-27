import Foundation
import simd
import Testing
@testable import Tile3D

/// Cells of the grid that are larger or smaller than a tile.
@MainActor struct GridSizeTests {
    private static let size = CGSize(width: 1194, height: 834)
    private let editor: Editor
    private var modeling: ModelingController { editor.modeling }
    private var mesh: Mesh { editor.activeLayer!.mesh }

    init() {
        editor = Editor(document: ProjectDocument(project: .starter()))
        editor.camera = OrbitCamera(target: SIMD3(1.5, 0.5, 1.5), yaw: 0.6, pitch: 0.7, distance: 12)
        CanvasSettings.shared.placesOnCells = true
        CanvasSettings.shared.snapPixels = 1
        CanvasSettings.shared.snapsToTile = true
    }

    private func touch(_ x: Float, _ y: Float, _ z: Float) -> CanvasTouch {
        CanvasTouch(location: editor.camera.project(SIMD3(x, y, z), in: Self.size)!, size: Self.size, camera: editor.camera)
    }

    private func tap(_ x: Float, _ y: Float, _ z: Float) {
        modeling.tap(touch(x, y, z))
        editor.endMoment()
    }

    private func drag(_ start: SIMD3<Float>, _ end: SIMD3<Float>) {
        modeling.beginStroke(touch(start.x, start.y, start.z))
        for step in 1...10 {
            let place = simd_mix(start, end, SIMD3(repeating: Float(step) / 10))
            modeling.moveStroke(touch(place.x, place.y, place.z))
        }
        modeling.endStroke()
        editor.endMoment()
    }

    private var box: [SIMD3<Float>] { mesh.bounds.map { [$0.min, $0.max] } ?? [] }

    // MARK: Numbers

    @Test func fractionsAreAsShortAsTheyCanBe() {
        let point = NumberEntry.separator
        #expect([1, 0.5, 0.25, 0.0625, 2, 12, 0.3125, 1.0 / 3].map(Fraction.write) == ["1", "0\(point)5", "0\(point)25", "0\(point)0625", "2", "12", "0\(point)3125", "0\(point)333"])
        #expect(Fraction.read("0\(point)5") == 0.5 && Fraction.read("3") == 3 && Fraction.read("") == nil && Fraction.read("0\(point)") == 0)
    }

    @Test func placesFallIntoCells() {
        let half = BuildGrid(size: 0.5), whole = BuildGrid(), large = BuildGrid(size: 2)
        #expect(whole.tile(SIMD2(3.7, -0.2)) == SIMD2(3, -1) && whole.cell(SIMD2(3.7, -0.2)) == SIMD2(3, -1))
        #expect(half.cell(SIMD2(3.7, 3.2)) == SIMD2(3.5, 3) && large.cell(SIMD2(3.7, -0.2)) == SIMD2(2, -2))
        // On a fine grid, a tile goes where the finger is in its middle.
        #expect(half.tile(SIMD2(3.8, 3.2)) == SIMD2(3.5, 2.5) && half.tile(SIMD2(3.5, 3.45)) == SIMD2(3, 3))
        for place in stride(from: Float(-3), to: 3, by: 0.07) {
            let corner = half.tile(SIMD2(place, place)).x
            #expect(place >= corner + 0.24 && place <= corner + 0.76)
        }
        #expect(half.holds(SIMD3(1.5, 2, -0.5)) && !half.holds(SIMD3(1.25, 2, 0)) && !whole.holds(SIMD3(1.5, 2, 0)))
    }

    @Test func theGridKeepsToWholePixels() throws {
        #expect(editor.gridSize == 1 && editor.gridPixels == 16 && editor.gridLength == 1 && editor.toolMemory.gridSize == nil)
        editor.setGridSize(0.5)
        #expect(editor.gridPixels == 8 && editor.gridLength == 0.5 && editor.exactGridSize == 0.5)
        // There is no third of 16 pixels.
        editor.setGridSize(1.0 / 3)
        #expect(editor.gridPixels == 5 && editor.exactGridSize == 0.3125)
        editor.setGridSize(0.001)
        #expect(editor.gridPixels == 1)
        editor.setGridSize(500)
        #expect(editor.gridPixels == 256)
        editor.setGridSize(0)
        #expect(editor.gridPixels == 256)
        // Every project keeps its own.
        editor.setGridSize(0.25)
        let memory = try JSONDecoder().decode(ToolMemory.self, from: JSONEncoder().encode(editor.toolMemory)), other = Editor(document: ProjectDocument(project: .starter()))
        #expect(other.gridSize == 1)
        other.toolMemory = memory
        #expect(other.gridSize == 0.25)
        let frame = editor.sceneFrame(camera: editor.camera, colors: Look.colors(), size: Self.size, isPreview: false)
        #expect(frame.gridLength == 0.25)
    }

    @Test func theButtonsGoToSizesThatFit() {
        func sizes(isLarger: Bool) -> [Int] {
            var result = [editor.gridPixels]
            while let next = editor.nextGridSize(isLarger: isLarger) {
                editor.setGridSize(next)
                result.append(editor.gridPixels)
            }
            return result
        }
        #expect(sizes(isLarger: false) == [16, 8, 4, 2, 1] && sizes(isLarger: true) == [1, 2, 4, 8, 16, 32, 64, 128, 256])
        // From any other size, the next one that fits.
        editor.setGridSize(0.3)
        #expect(editor.gridPixels == 5 && editor.nextGridSize(isLarger: true) == 0.5 && editor.nextGridSize(isLarger: false) == 0.25)
        // Levels only know sizes that fit, or their cells would become much too small.
        CanvasSettings.shared.showsLevels = true
        editor.mode = .level
        #expect(editor.gridPixels == 4 && editor.exactGridSize == 0.25)
        editor.setGridSize(1.3)
        #expect(editor.gridPixels == 24 && editor.exactGridSize == 1.5)
        editor.setGridSize(3)
        #expect(editor.gridPixels == 48)
    }

    // MARK: Building

    @Test func tilesLandOnAFineGridAndKeepTheirSize() {
        modeling.tool = .tile
        editor.setGridSize(0.5)
        tap(1.45, 0, 1.55)
        #expect(box == [SIMD3(1, 0, 1), SIMD3(2, 0, 2)])
        editor.undo()
        tap(1.8, 0, 1.3)
        #expect(box == [SIMD3(1.5, 0, 1), SIMD3(2.5, 0, 2)] || box == [SIMD3(1.5, 0, 0.5), SIMD3(2.5, 0, 1.5)])
        #expect(mesh.faces.count == 1)
        editor.undo()
        // A stroke goes on tile by tile from there.
        drag(SIMD3(0.6, 0, 1.5), SIMD3(3.4, 0, 1.5))
        #expect(mesh.faces.count == 3 || mesh.faces.count == 4)
        #expect(box[0].x == 0 && box[1].x - box[0].x == Float(mesh.faces.count) && box[1].z - box[0].z == 1)
    }

    @Test func aCoarseGridOnlyDecidesWhereThingsBegin() {
        modeling.tool = .tile
        editor.setGridSize(2)
        tap(3.4, 0, 1.5)
        #expect(box == [SIMD3(2, 0, 1), SIMD3(3, 0, 2)])
        editor.undo()
        modeling.brush.area = PixelRect(x: 0, y: 0, width: 2, height: 2)
        tap(3.4, 0, 1.5)
        #expect(box == [SIMD3(2, 0, 0), SIMD3(4, 0, 2)] && mesh.faces.count == 4)
    }

    @Test func boxesAreDrawnFromCellToCell() {
        modeling.tool = .solid(.box)
        editor.setGridSize(0.5)
        drag(SIMD3(1.1, 0, 1.1), SIMD3(2.3, 0, 1.3))
        #expect(box == [SIMD3(1, 0, 1), SIMD3(2.5, 1, 1.5)])
        // A tap still makes a whole one, around the finger.
        modeling.tool = .select
        modeling.tool = .solid(.box)
        editor.undo()
        tap(2.05, 0, 2.05)
        #expect(box == [SIMD3(1.5, 0, 1.5), SIMD3(2.5, 1, 2.5)])
        // Sides snap to the grid as well.
        #expect(modeling.placingStep == 0.5 && modeling.snapStep == 0.5)
    }

    @Test func tilesMeetOnAllSidesOfABox() {
        for (width, height, depth) in [(Float(1.5), Float(1), Float(0.5)), (2.5, 1.5, 1.5), (0.75, 0.5, 2.25), (3, 2, 1)] {
            let size = SIMD3(width, height, depth), mesh = Solid(kind: .box, origin: .zero, size: size, detail: 1, turns: 0).mesh(brush: TileBrush(), sheet: editor.activeSheet!, tileLength: 1)
            let tiles = SIMD3<Int>(size.rounded(.up)), count = 2 * (tiles.x * tiles.y + tiles.x * tiles.z + tiles.y * tiles.z)
            // No tile has to be split for a corner of another one.
            #expect(mesh.faces.count == count && mesh.faces.allSatisfy { $0.count == 4 }, "\(size) \(mesh.faces.count)")
            #expect(mesh.bounds!.min == .zero && mesh.bounds!.max == size)
        }
    }

    @Test func blocksAndWallsStandOnTheGrid() {
        editor.setGridSize(0.5)
        modeling.tool = .block
        drag(SIMD3(1.05, 0, 1.05), SIMD3(3.05, 0, 1.05))
        #expect(box == [SIMD3(0.5, 0, 0.5), SIMD3(3.5, 1, 1.5)])
        // Three blocks in a row have melted into one, without anything in between.
        #expect(mesh.faces.count == 14)
        editor.undo()
        modeling.tool = .solid(.wall)
        drag(SIMD3(1.1, 0, 1.45), SIMD3(2.8, 0, 1.45))
        #expect(box[0].x == 1 && box[1].x == 3 && box[0].z == 1.5 && box[1].z == 1.5)
    }

    @Test func theSnapPanelFollowsTheGrid() {
        #expect(modeling.snapStep == 1)
        editor.setGridSize(0.25)
        #expect(modeling.snapStep == 0.25)
        CanvasSettings.shared.snapsToTile = false
        CanvasSettings.shared.snapPixels = 2
        #expect(modeling.snapStep == 0.125 && modeling.placingStep == 0.25)
        CanvasSettings.shared.placesOnCells = false
        #expect(modeling.placingStep == 0.125)
        CanvasSettings.shared.placesOnCells = true
        CanvasSettings.shared.snapsToTile = true
        CanvasSettings.shared.snapPixels = 1
    }
}
