import CoreGraphics
import Foundation
import simd
import Testing
import UIKit
@testable import Tile3D

/// Levels on a grid that is finer or coarser than a tile, heights between steps, and ground that slopes up. All of it with fingers.
@MainActor
struct LevelGridTests {
    private let editor: Editor
    private var levels: LevelController { editor.levels }
    private let size = CGSize(width: 1194, height: 834)

    init() {
        CanvasSettings.shared.showsLevels = true
        editor = Editor(document: ProjectDocument(project: Project.starter().withFirstCube()))
        editor.mode = .level
        // A lawn of eight by eight tiles.
        levels.tool = .tile(.rectangle)
        levels.choose { $0.area = PixelRect(x: 0, y: 0, width: 1, height: 1) }
        drag(at(0.5, 0.5), at(7.5, 7.5))
    }

    private func touch(_ x: Float, _ z: Float, y: Float = 0) -> CanvasTouch {
        let camera = editor.frontCamera
        return CanvasTouch(location: camera.project(SIMD3(x, y, z), in: size)!, size: size, camera: camera)
    }

    private func tap(_ x: Float, _ z: Float, y: Float = 0) {
        levels.tap(touch(x, z, y: y))
        editor.endMoment()
    }

    private func drag(_ places: SIMD3<Float>...) {
        levels.beginStroke(touch(places[0].x, places[0].z, y: places[0].y))
        for place in places.dropFirst() { levels.moveStroke(touch(place.x, place.z, y: place.y)) }
        levels.endStroke()
        editor.endMoment()
    }

    private func at(_ x: Float, _ z: Float, _ y: Float = 0) -> SIMD3<Float> { SIMD3(x, y, z) }
    /// As it is in the project.
    private var map: LevelMap { levels.layer?.level ?? LevelMap() }
    private func cell(_ x: Int, _ z: Int) -> LevelCell { map[SIMD2(x, z)] }
    private var mesh: Mesh { levels.layer?.mesh ?? Mesh() }

    /// How high the level is at a place.
    private func height(_ x: Float, _ z: Float) -> Float? { mesh.hit(Ray(origin: SIMD3(x, 40, z), direction: -.up)).map { 40 - $0.distance } }

    /// Which pixel of the sheet can be seen from above at a place.
    private func pixel(_ x: Float, _ z: Float) -> SIMD2<Int>? {
        guard let paint = map.paint(cell(Int((x * Float(map.tileCells)).rounded(.down)), Int((z * Float(map.tileCells)).rounded(.down))).floor) else { return nil }
        let place = SIMD2(x, z) * Float(map.tileCells)
        return SIMD2<Int>(paint.pixel(at: place - place.rounded(.down)).rounded(.down))
    }

    private func showModel() {
        levels.show(map: false)
        editor.camera = OrbitCamera(target: SIMD3(3, 0, 3), yaw: 0, pitch: 0.7, distance: 24)
    }

    // MARK: Finer

    @Test func onlyARealChangeDividesCells() {
        editor.setGridSize(0.5)
        #expect(map.cell == 16 && levels.ground.stack.cell == 8 && levels.span == 1 && levels.tileCells == 2 && editor.gridLength == 0.5)
        let steps = editor.changeCount, before = map.revision
        // Nothing is there that could go away.
        levels.tool = .erase
        tap(12.2, 3.2)
        #expect(editor.changeCount == steps && map.revision == before && map.cell == 16)
        levels.tool = .raise(.cell)
        tap(2.25, 2.25)
        #expect(map.cell == 8 && map.tile == 16 && cell(4, 4).height == 1 && cell(5, 4).height == 0 && cell(4, 5).height == 0)
        #expect(height(2.25, 2.25) == 1 && height(2.75, 2.25) == 0)
        // Everything else looks like before.
        #expect(pixel(5.3, 6.8) == SIMD2(4, 12) && pixel(5.8, 6.1) == SIMD2(12, 1))
        editor.undo()
        #expect(map.cell == 16 && map.revision == before && height(2.25, 2.25) == 0)
        editor.redo()
        #expect(map.cell == 8 && height(2.25, 2.25) == 1)
    }

    @Test func tilesKeepTheirSizeOnAFineGrid() {
        editor.setGridSize(0.5)
        levels.tool = .tile(.free)
        levels.choose { $0.area = PixelRect(x: 2, y: 3, width: 1, height: 1) }
        // The finger is in the middle of the first tile, and the others follow one by one.
        drag(at(3.05, 3.1), at(5.2, 3.1))
        #expect(map.cell == 8)
        for x in stride(from: Float(2.6), to: 5.5, by: 0.25) {
            for z in [Float(2.6), 2.9, 3.2, 3.4] {
                let inside = SIMD2((x - 2.5).truncatingRemainder(dividingBy: 1), z - 2.5) * 16
                #expect(pixel(x, z) == SIMD2(32, 48) &+ SIMD2<Int>(inside.rounded(.down)), "\(x) \(z)")
            }
        }
        #expect(pixel(2.4, 3)!.x < 16 && pixel(5.6, 3)!.x < 16 && pixel(4, 2.4)!.y < 16 && pixel(4, 3.6)!.y < 16)
        // A rectangle is made of whole tiles as well.
        levels.tool = .tile(.rectangle)
        levels.beginStroke(touch(1.0, 5.0))
        levels.moveStroke(touch(2.9, 6.1))
        #expect(levels.dragLabel == "3 × 2")
        levels.endStroke()
        #expect(pixel(0.6, 4.6) == SIMD2(33, 49) && pixel(3.4, 6.4)! == SIMD2(46, 62))
    }

    @Test func tilesBetweenOthersAreWholeOnesToo() {
        editor.setGridSize(0.5)
        levels.tool = .tile(.free)
        levels.choose { $0.area = PixelRect(x: 2, y: 3, width: 1, height: 1) }
        tap(3.05, 3.1)
        // Four tiles below it have lost a quarter each, and all others are single tiles.
        #expect(mesh.faces.count == 60 + 4 * 3 + 1)
        let own = mesh.faces.indices.filter { mesh.faces[$0].uvBounds.min == SIMD2(32, 48) && mesh.faces[$0].uvBounds.max == SIMD2(48, 64) }
        #expect(own.count == 1 && mesh.center(of: own[0]) == SIMD3(3, 0, 3))
        // Another picture goes on each of them right where it is.
        tap(6.0, 6.5)
        levels.tool = .fill(isEverywhere: true)
        levels.choose { $0.area = PixelRect(x: 5, y: 1, width: 1, height: 1) }
        tap(3.0, 3.0)
        #expect(pixel(2.6, 2.6) == SIMD2(81, 17) && pixel(3.4, 3.4) == SIMD2(94, 30) && pixel(5.6, 6.1) == SIMD2(81, 17) && pixel(6.4, 6.9) == SIMD2(94, 30))
    }

    @Test func wholeTilesStayWholeAfterThat() {
        editor.setGridSize(0.5)
        levels.tool = .raise(.cell)
        tap(0.2, 0.2)
        editor.setGridSize(1)
        #expect(levels.span == 2)
        // One tile is four cells now, and still goes up at once.
        tap(4.7, 4.3)
        #expect((8...9).allSatisfy { x in (8...9).allSatisfy { cell(x, $0).height == 1 } } && cell(7, 8).height == 0 && cell(10, 9).height == 0)
        // So does painting it.
        levels.tool = .tile(.free)
        levels.choose { $0.area = PixelRect(x: 4, y: 1, width: 1, height: 1) }
        tap(6.8, 2.2)
        #expect(pixel(6.1, 2.1) == SIMD2(65, 17) && pixel(6.9, 2.9) == SIMD2(78, 30) && pixel(5.9, 2.1)!.x < 16)
        // Filling goes over all tiles that look the same, and keeps them in place.
        levels.tool = .fill(isEverywhere: false)
        levels.choose { $0.area = PixelRect(x: 1, y: 1, width: 1, height: 1) }
        tap(2.7, 6.2)
        #expect(pixel(2.1, 6.1) == SIMD2(17, 17) && pixel(7.9, 0.9) == SIMD2(30, 30) && pixel(6.1, 2.1) == SIMD2(65, 17))
        // One tap selects a whole tile, and another one lets go of it.
        levels.tool = .select
        tap(3.2, 3.7)
        #expect(levels.selection == [SIMD2(6, 6), SIMD2(7, 6), SIMD2(6, 7), SIMD2(7, 7)])
        levels.lastTap = nil
        tap(3.8, 3.1)
        #expect(levels.selection.isEmpty)
    }

    @Test func wallsAndDoorsCanBeThin() {
        editor.setGridSize(0.5)
        levels.tool = .wall(.line)
        drag(at(0.25, 3.25), at(7.75, 3.25))
        #expect(height(3, 3.25) == 3 && height(3, 3.75) == 0 && (0..<16).allSatisfy { cell($0, 6).height == 3 && cell($0, 7).height == 0 })
        // A door is still as wide as a tile, around the finger.
        levels.tool = .opening(isWindow: false)
        tap(4.0, 3.25)
        #expect((0..<16).filter { cell($0, 6).solid != 7 } == [7, 8] && cell(7, 6).runs == [2..<3])
        tap(4.0, 3.25)
        #expect((0..<16).allSatisfy { cell($0, 6).solid == 7 })
        // A ramp up to it is as steep as always.
        levels.tool = .slope(isStairs: false)
        editor.setGridSize(1)
        levels.tool = .raise(.area)
        levels.raisedHeight = 1
        drag(at(0.5, 6.5), at(7.5, 7.5))
        levels.tool = .slope(isStairs: false)
        tap(2.5, 5.5)
        #expect(cell(4, 10).slope == LevelSlope(side: .south, part: 0, count: 2) && cell(5, 11).slope == LevelSlope(side: .south, part: 1, count: 2) && cell(4, 9).slope == nil && cell(6, 10).slope == nil)
        #expect(abs(height(2.5, 5.5)! - 0.5) < 1e-3)
    }

    @Test func sidesShowWholeTiles() throws {
        editor.setGridSize(0.5)
        levels.tool = .wall(.line)
        drag(at(0.25, 3.25), at(7.75, 3.25))
        showModel()
        levels.tool = .tile(.free)
        levels.choose { $0.area = PixelRect(x: 2, y: 3, width: 1, height: 1) }
        tap(3.0, 3.5, y: 1.5)
        let left = try #require(map.paint(map[SIMD2(5, 6), .south, 1])), right = try #require(map.paint(map[SIMD2(6, 6), .south, 1]))
        #expect(left.x == 32 && right.x == 40 && left.y == 48 && left.width == 1 && left.height == 2 && left.size == 8)
        #expect(map[SIMD2(4, 6), .south, 1] == 0 && map[SIMD2(7, 6), .south, 1] == 0 && map[SIMD2(5, 6), .south, 0] == 0)
    }

    // MARK: Coarser

    @Test func aCoarseGridChangesManyTilesAtOnce() {
        editor.setGridSize(2)
        #expect(map.cell == 16 && levels.span == 2)
        levels.tool = .raise(.cell)
        tap(3.5, 2.5)
        #expect(map.cell == 16 && (2...3).allSatisfy { x in (2...3).allSatisfy { cell(x, $0).height == 1 } } && cell(1, 2).height == 0 && cell(4, 3).height == 0)
        levels.tool = .tile(.free)
        levels.choose { $0.area = PixelRect(x: 5, y: 1, width: 1, height: 1) }
        tap(5.5, 5.5)
        #expect([SIMD2(4, 4), SIMD2(5, 4), SIMD2(4, 5), SIMD2(5, 5)].allSatisfy { map.paint(map[$0].floor)?.x == 80 } && map.paint(cell(6, 5).floor)?.x == 0)
        levels.tool = .select
        levels.beginStroke(touch(0.5, 0.5))
        levels.moveStroke(touch(2.5, 0.5))
        #expect(levels.dragLabel == "4 × 2")
        levels.endStroke()
        #expect(levels.selection.count == 8)
    }

    @Test func oddGridsWorkToo() {
        editor.setGridSize(1.5)
        #expect(levels.ground.stack.cell == 8 && levels.span == 3)
        levels.tool = .raise(.cell)
        tap(2, 2)
        #expect(height(1.6, 1.6) == 1 && height(2.9, 2.9) == 1 && height(1.4, 2) == 0 && height(3.1, 2) == 0)
        // Too fine for the pixels of the level, or for its size.
        editor.setGridSize(1.0 / 64)
        #expect(editor.gridPixels == 1 && map.tile == 16)
    }

    // MARK: Moving

    @Test func cellsMoveAndRiseByHalves() throws {
        editor.setGridSize(0.5)
        levels.tool = .select
        tap(2.2, 2.2)
        #expect(levels.selection == [SIMD2(4, 4)] && map.cell == 16)
        levels.raiseSelection(by: levels.heightStep)
        editor.endMoment()
        #expect(levels.heightStep == 0.5 && map.cell == 8 && height(2.2, 2.2) == 0.5 && levels.selectedHeight == 0.5)
        levels.setHeightOfSelection(1.25)
        editor.endMoment()
        #expect(height(2.2, 2.2) == 1.25 && levels.selectedHeight == 1.25)
        // The cell itself follows the finger.
        levels.beginStroke(touch(2.2, 2.2))
        levels.moveStroke(touch(4.7, 2.2))
        #expect(levels.dragLabel == "2\(NumberEntry.separator)5, 0")
        levels.endStroke()
        editor.endMoment()
        #expect(levels.selection == [SIMD2(9, 4)] && height(4.7, 2.2) == 1.25 && height(2.2, 2.2) == nil)
        editor.undo()
        editor.undo()
        editor.undo()
        // Back to large cells, and the same small one is still selected.
        #expect(map.cell == 16 && levels.selection == [SIMD2(4, 4)])
        editor.setGridSize(1)
        #expect(levels.selection.isEmpty)
    }

    @Test func cellsOfAnySizeCanBePasted() throws {
        levels.tool = .raise(.cell)
        tap(1.5, 1.5)
        levels.tool = .select
        tap(1.5, 1.5)
        levels.copySelected()
        // Into a level with smaller cells.
        editor.setGridSize(0.5)
        levels.tool = .raise(.cell)
        tap(6.2, 6.2)
        #expect(map.cell == 8)
        levels.tool = .select
        levels.paste()
        editor.endMoment()
        #expect(levels.selection.count == 4 && map.cell == 8 && height(2.5, 1.5) == 1)
        // And small ones into another level.
        levels.clearSelection()
        tap(6.2, 6.2)
        levels.copySelected()
        let other = Editor(document: ProjectDocument(project: .starter()))
        other.mode = .level
        other.levels.tool = .tile(.rectangle)
        let camera = other.frontCamera
        func touch(_ x: Float, _ z: Float) -> CanvasTouch { CanvasTouch(location: camera.project(SIMD3(x, 0, z), in: size)!, size: size, camera: camera) }
        other.levels.beginStroke(touch(0.5, 0.5))
        other.levels.moveStroke(touch(3.5, 3.5))
        other.levels.endStroke()
        other.endMoment()
        #expect(other.levels.layer?.level?.cell == 16)
        other.levels.paste()
        #expect(other.levels.layer?.level?.cell == 8 && other.levels.layer?.level?.tile == 16 && other.levels.selection.count == 1)
        other.undo()
        #expect(other.levels.layer?.level?.cell == 16)
    }

    @Test func shapesFollowTheGrid() throws {
        editor.setGridSize(0.5)
        levels.tool = .collision
        levels.shapeHeight = 0.5
        drag(at(2.2, 2.2), at(3.6, 2.7))
        let shape = try #require(editor.project.layers.first { $0.isCollision && !$0.isMade }), bounds = try #require(shape.mesh.bounds)
        #expect(simd_distance(bounds.min, SIMD3(2, 0, 2)) < 1e-4 && simd_distance(bounds.max, SIMD3(4, 0.5, 3)) < 1e-4)
        drag(at(3, 2.5, 0.5), at(3.5, 2.5, 0.5))
        let moved = try #require(editor.project.layers.first { $0.isCollision && !$0.isMade }?.mesh.bounds)
        #expect(simd_distance(moved.min, SIMD3(2.5, 0, 2)) < 1e-4)
        #expect(map.cell == 16)
    }

    // MARK: Heights and slopes

    @Test func heightsBelowOneStep() {
        levels.tool = .raise(.cell)
        levels.raisedHeight = 0.25
        tap(2.5, 2.5)
        #expect(map.cell == 16 && height(2.5, 2.5) == 0.25 && height(3.5, 2.5) == 0)
        levels.tool = .wall(.free)
        levels.wallHeight = 1.5
        tap(5.5, 2.5)
        #expect(height(5.5, 2.5) == 1.5)
        // Seen from the side, a drag goes by whole steps, or as fine as the grid.
        showModel()
        levels.tool = .raise(.cell)
        levels.beginStroke(touch(3.5, 5.5))
        levels.moveStroke(touch(3.5, 5.5, y: 2.2))
        #expect(levels.dragLabel == "2")
        editor.setGridSize(0.25)
        levels.moveStroke(touch(3.5, 5.5, y: 2.3))
        #expect(levels.dragLabel == "2\(NumberEntry.separator)25")
        levels.endStroke()
        editor.endMoment()
        #expect(levels.raisedHeight == 2.25)
        let memory = levels.memory
        levels.raisedHeight = 1
        levels.memory = memory
        #expect(levels.raisedHeight == 2.25 && levels.wallHeight == 1.5)
    }

    @Test func theGroundSlopesUp() {
        levels.tool = .raise(.cell)
        levels.raisesSlopes = true
        tap(3.5, 3.5)
        #expect(height(3.5, 3.5) == 1 && height(2.5, 3.5) == 0.5 && height(3.5, 4.5) == 0.5 && height(1.5, 3.5) == 0 && cell(3, 3).solid == 0)
        // Nobody has made a wall, and all ground is still one piece.
        #expect(mesh.faces.indices.allSatisfy { mesh.normal(of: $0).y > 0.5 } && mesh.pieces.count == 1)
        // The next one beside it makes a hill with a flat top.
        tap(4.5, 3.5)
        #expect(height(4, 3.5) == 1 && height(4.5, 3.5) == 1 && height(5.5, 3.5) == 0.5 && height(4.5, 4.5) == 0.5)
        // Going back to the ground takes the slopes along.
        levels.tool = .erase
        drag(at(3.5, 3.5), at(4.5, 3.5))
        #expect(mesh.bounds?.max.y == 0 && map.chunks.values.allSatisfy { $0.cells.allSatisfy(\.isWhole) })
        // A whole area at once, and down as well.
        levels.tool = .raise(.area)
        levels.raisedHeight = -0.5
        drag(at(1.5, 1.5), at(3.5, 2.5))
        #expect(height(2.5, 2.5) == -0.5 && height(2.5, 3.5) == -0.25 && mesh.bounds?.min.y == -0.5)
    }

    @Test func housesStandOnHills() {
        levels.tool = .raise(.area)
        levels.raisesSlopes = true
        levels.raisedHeight = 2
        drag(at(2.5, 2.5), at(5.5, 5.5))
        levels.tool = .wall(.free)
        levels.wallHeight = 3
        tap(3.5, 3.5)
        #expect(height(3.5, 3.5) == 5 && height(4.5, 3.5) == 2 && cell(3, 3).height == 3 && cell(3, 3).lift == 1920)
        levels.tool = .opening(isWindow: false)
        tap(3.5, 3.5)
        #expect(cell(3, 3).runs == [2..<3])
        // Without the wall, the hill is still there.
        levels.tool = .erase
        tap(3.5, 3.5)
        #expect(height(3.5, 3.5) == 2 && cell(3, 3).solid == 0)
        // Raising with walls to a height counts from the ground of the level, as always.
        levels.tool = .raise(.cell)
        levels.raisesSlopes = false
        levels.raisedHeight = 3
        tap(3.5, 3.5)
        #expect(height(3.5, 3.5) == 3 && cell(3, 3).isWhole)
    }

    @Test func aHillFollowsTheFinger() {
        levels.raisesSlopes = true
        showModel()
        levels.tool = .raise(.cell)
        levels.beginStroke(touch(3.5, 3.5))
        levels.moveStroke(touch(3.5, 3.5, y: 2))
        #expect(levels.dragLabel == "2" && height(3.5, 3.5) == 2 && height(2.5, 3.5) == 1)
        levels.moveStroke(touch(3.5, 3.5, y: 1))
        levels.endStroke()
        editor.endMoment()
        #expect(height(3.5, 3.5) == 1 && height(2.5, 3.5) == 0.5)
        editor.undo()
        #expect(mesh.bounds?.max.y == 0)
        editor.redo()
        // Drawing over it stays on the ground, up and down the hill.
        levels.tool = .tile(.free)
        levels.choose { $0.area = PixelRect(x: 4, y: 1, width: 1, height: 1) }
        drag(at(0.5, 3.5), at(1.5, 3.5), at(2.5, 3.5, 0.5), at(3.5, 3.5, 1), at(4.5, 3.5, 0.5), at(6.5, 3.5))
        #expect((0...6).allSatisfy { map.paint(cell($0, 3).floor)?.x == 64 } && [2, 4].allSatisfy { z in (0...7).allSatisfy { map.paint(cell($0, z).floor)?.x == 0 } })
    }

    @Test func selectedCellsSlopeUp() {
        levels.tool = .select
        tap(3.5, 3.5)
        levels.raisesSlopes = true
        levels.raiseSelection(by: 1)
        #expect(height(3.5, 3.5) == 1 && height(4.5, 3.5) == 0.5 && levels.selectedHeight == 1)
        levels.raiseSelection(by: 1)
        #expect(height(3.5, 3.5) == 2 && height(4.5, 3.5) == 1)
        // Two steps back, and nothing is left of it.
        levels.raiseSelection(by: -2)
        #expect(mesh.bounds?.max.y == 0)
        // Cells of different heights come to the same one.
        levels.lastTap = nil
        levels.raiseSelection(by: 1)
        levels.clearSelection()
        tap(3.5, 3.5, y: 1)
        levels.lastTap = nil
        tap(6.5, 6.5)
        #expect(levels.selectedHeight == nil && levels.selection.count == 2)
        levels.setHeightOfSelection(0.5)
        #expect(height(3.5, 3.5) == 0.5 && height(6.5, 6.5) == 0.5 && levels.selectedHeight == 0.5)
    }

    @Test func aTypedHeightIsOneStep() {
        levels.tool = .select
        tap(3.5, 3.5)
        let steps = editor.changeCount
        levels.typeHeight(true)
        for height in [Float(1), 12, 1, 1.5] {
            levels.setHeightOfSelection(height)
            editor.endMoment()
        }
        levels.typeHeight(false)
        editor.endMoment()
        #expect(height(3.5, 3.5) == 1.5 && editor.changeCount == steps + 1 && levels.selection == [SIMD2(3, 3)])
        editor.undo()
        #expect(height(3.5, 3.5) == 0 && levels.selection == [SIMD2(3, 3)])
        // Keys that open and close again leave no step.
        levels.typeHeight(true)
        levels.setHeightOfSelection(0)
        levels.typeHeight(false)
        #expect(editor.canRedo && levels.selection == [SIMD2(3, 3)])
    }

    @Test func rampsLeadToAnyHeight() {
        levels.tool = .raise(.area)
        levels.raisedHeight = 1.5
        drag(at(0.5, 0.5), at(7.5, 1.5))
        for isStairs in [false, true] {
            levels.tool = .slope(isStairs: isStairs)
            tap(2.5, 2.5)
            #expect(cell(2, 2).slope != nil && cell(2, 3).slope != nil && cell(2, 4).slope == nil)
            // It meets the upper ground, and begins on the lower one.
            #expect(abs(height(2.5, 2.01)! - 1.5) < 0.02 && height(2.5, 3.98)! < (isStairs ? 0.26 : 0.02) && abs(height(2.5, 3)! - 0.75) < (isStairs ? 0.26 : 0.02), "\(isStairs)")
            editor.undo()
        }
        levels.tool = .slope(isStairs: false)
        drag(at(5.5, 7.5), at(5.5, 1.5))
        #expect(abs(height(5.5, 2.01)! - 1.5) < 0.02 && height(5.5, 7.98)! < 0.02 && abs(height(5.5, 5)! - 0.75) < 0.02)
    }
}
