import CoreGraphics
import Foundation
import simd
import Testing
import UIKit
@testable import Tile3D

/// Level mode, used with fingers.
@MainActor
struct LevelControllerTests {
    private let editor: Editor
    private var levels: LevelController { editor.levels }
    private let size = CGSize(width: 1194, height: 834)

    init() {
        CanvasSettings.shared.showsLevels = true
        editor = Editor(document: ProjectDocument(project: Project.starter().withFirstCube()))
        editor.mode = .level
    }

    // MARK: Fingers

    /// A finger on a place in the scene, on the map or on the model, whichever is in front.
    private func touch(_ x: Float, _ z: Float, y: Float = 0) -> CanvasTouch {
        let camera = editor.frontCamera
        return CanvasTouch(location: camera.project(SIMD3(x, y, z), in: size)!, size: size, camera: camera)
    }

    private func tap(_ x: Float, _ z: Float, y: Float = 0) {
        levels.tap(touch(x, z, y: y))
        editor.endMoment()
    }

    private func drag(_ places: SIMD3<Float>...) {
        #expect(levels.tool == .select || !levels.isMapInFront || levels.canGrab(touch(places[0].x, places[0].z)))
        levels.beginStroke(touch(places[0].x, places[0].z, y: places[0].y))
        for place in places.dropFirst() { levels.moveStroke(touch(place.x, place.z, y: place.y)) }
        levels.endStroke()
        editor.endMoment()
    }

    private func at(_ x: Float, _ z: Float, _ y: Float = 0) -> SIMD3<Float> { SIMD3(x, y, z) }

    private var map: LevelMap { levels.layer!.level! }
    private func cell(_ x: Int, _ z: Int) -> LevelCell { map[SIMD2(x, z)] }
    private var count: Int {
        var count = 0
        map.forEachCell { _, _ in count += 1 }
        return count
    }

    /// Looks at the model from the front and from above.
    private func showModel() {
        levels.show(map: false)
        editor.camera = OrbitCamera(target: SIMD3(3, 0, 3), yaw: 0, pitch: 0.7, distance: 24)
    }

    private func floor(_ width: Float = 7.5, _ depth: Float = 7.5) {
        levels.tool = .tile(.rectangle)
        levels.choose { $0.area = PixelRect(x: 0, y: 0, width: 1, height: 1) }
        drag(at(0.5, 0.5), at(width, depth))
    }

    // MARK: Drawing

    @Test func theFirstTileMakesALevel() {
        // The first drag only looks around.
        #expect(levels.layer == nil && levels.tool == .select && !levels.canGrab(touch(0.5, 0.5)))
        levels.tool = .tile(.free)
        drag(at(0.5, 0.5), at(3.5, 0.5), at(3.5, 2.5))
        #expect(editor.project.objects.count == 1 && editor.project.activeObject.isLevel && editor.project.firstCubeTile == nil)
        #expect(count == 6)
        #expect(cell(2, 0).exists && cell(3, 2).exists && !cell(2, 2).exists)
        #expect(editor.project.layers[0].mesh.faces.count == 6)
        // Everything was one step, and the cube comes back with it.
        editor.undo()
        #expect(editor.project.firstCubeTile != nil && levels.layer == nil && !editor.canUndo)
        editor.redo()
        #expect(count == 6 && levels.layer != nil)
    }

    /// Grass and stone are easier to tell apart than two shades of the first color.
    @Test func plainColorsBeginWithGrassAndStone() throws {
        let sheet = try #require(editor.activeSheet), image = sheet.composite
        func color(_ choice: LevelController.Choice) -> RGBA { image[choice.brush.area.x * 16 + 8, choice.brush.area.y * 16 + 8] }
        let grass = color(levels.floor), stone = color(levels.wall)
        #expect(grass.g > grass.r && grass.g > grass.b && abs(Int(stone.r) - Int(stone.g)) < 24 && abs(Int(stone.g) - Int(stone.b)) < 24)
    }

    @Test func modelsStayWhenALevelComes() {
        editor.mode = .model
        editor.changeMesh { $0.removeFaces([0]) }
        editor.endMoment()
        editor.mode = .level
        tap(5.5, 5.5)
        #expect(editor.project.objects.count == 1)
        levels.tool = .tile(.free)
        tap(5.5, 5.5)
        #expect(editor.project.objects.count == 2 && editor.project.activeObject.isLevel)
    }

    @Test func rectanglesAndLinesFollowTheFinger() {
        floor()
        #expect(count == 64)
        levels.choose { $0.area = PixelRect(x: 3, y: 2, width: 1, height: 1) }
        levels.tool = .tile(.line)
        levels.beginStroke(touch(1.5, 1.5))
        levels.moveStroke(touch(1.5, 6.5))
        #expect(levels.dragLabel == "6")
        levels.moveStroke(touch(5.5, 2.5))
        levels.endStroke()
        // Only the last way counts.
        #expect(cell(5, 1).floor != cell(0, 0).floor && cell(1, 5).floor == cell(0, 0).floor && cell(5, 2).floor == cell(0, 0).floor)
        #expect(levels.recentTiles.count == 2)
    }

    @Test func largeBrushesKeepTheirPattern() throws {
        levels.choose { $0.area = PixelRect(x: 0, y: 0, width: 2, height: 2) }
        levels.tool = .tile(.rectangle)
        drag(at(0.5, 0.5), at(3.5, 3.5))
        let paints = try [SIMD2(0, 0), SIMD2(1, 0), SIMD2(0, 1), SIMD2(1, 1)].map { try #require(map.paint(map[$0].floor)) }
        #expect(paints.map(\.x) == [0, 16, 0, 16] && paints.map(\.y) == [0, 0, 16, 16])
        #expect(cell(2, 2) == cell(0, 0) && cell(3, 0) == cell(1, 0))
    }

    @Test func fillingStopsAtOtherTilesAndHeights() {
        floor()
        levels.tool = .wall(.line)
        drag(at(0.5, 3.5), at(7.5, 3.5))
        levels.choose { $0.area = PixelRect(x: 5, y: 1, width: 1, height: 1) }
        levels.tool = .fill(isEverywhere: false)
        levels.choose { $0.area = PixelRect(x: 6, y: 1, width: 1, height: 1) }
        tap(4.5, 1.5)
        #expect(cell(0, 0).floor == cell(4, 1).floor && cell(0, 0).floor != cell(0, 5).floor)
        // The other tool finds the tile everywhere.
        levels.tool = .fill(isEverywhere: true)
        levels.choose { $0.area = PixelRect(x: 1, y: 1, width: 1, height: 1) }
        tap(0.5, 6.5)
        #expect(cell(7, 7).floor == cell(0, 5).floor && cell(0, 0).floor == cell(4, 1).floor && cell(0, 5).floor != cell(4, 1).floor)
    }

    // MARK: Walls

    @Test func roomsHaveWallsAndAFloor() {
        levels.tool = .wall(.room)
        drag(at(1.5, 1.5), at(6.5, 5.5))
        #expect(count == 30)
        #expect(cell(1, 1).height == 3 && cell(6, 3).height == 3 && cell(3, 5).height == 3 && cell(3, 3).height == 0 && cell(3, 3).floor != 0)
        levels.tool = .opening(isWindow: false)
        tap(3.5, 5.5)
        #expect(cell(3, 5).runs == [2..<3] && cell(3, 5).floor != 0 && cell(2, 5).height == 3 && cell(2, 5).solid == 7)
        // Once more closes it.
        tap(3.5, 5.5)
        #expect(cell(3, 5).solid == 7)
        levels.tool = .opening(isWindow: true)
        drag(at(6.5, 2.5), at(6.5, 3.5))
        #expect(cell(6, 2).solid == 0b101 && cell(6, 3).solid == 0b101 && cell(6, 4).solid == 7 && cell(5, 2).solid == 0)
    }

    @Test func wallsHaveNoGapsAtCorners() {
        levels.tool = .wall(.free)
        drag(at(0.5, 0.5), at(3.5, 3.5), at(5.5, 1.5))
        // From one end to the other without a step across a corner.
        let whole = map.wall(around: SIMD2(0, 0))
        #expect(whole.contains(SIMD2(3, 3)) && whole.contains(SIMD2(5, 1)) && whole.count == count)
    }

    @Test func holesFollowTheFingerOnAWall() {
        floor()
        levels.tool = .wall(.line)
        levels.wallHeight = 4
        drag(at(0.5, 2.5), at(7.5, 2.5))
        drag(at(0.5, 3.5), at(7.5, 3.5))
        showModel()
        levels.tool = .opening(isWindow: true)
        drag(at(2.5, 4, 1.5), at(4.5, 4, 2.5))
        // Through both rows of the wall.
        for z in 2...3 { for x in 2...4 { #expect(cell(x, z).solid == 0b1001) } }
        #expect(cell(1, 3).solid == 15 && cell(5, 2).solid == 15)
        levels.tool = .opening(isWindow: false)
        drag(at(6.5, 4, 0.5), at(6.5, 4, 2.5))
        #expect(cell(6, 3).solid == 0b1000)
        // A single side can show another tile, and nothing else changes.
        levels.tool = .tile(.free)
        levels.choose { $0.area = PixelRect(x: 2, y: 2, width: 1, height: 1) }
        tap(0.5, 4, y: 2.5)
        let paint = map.paint(map[SIMD2(0, 3), .south, 2])
        #expect(paint?.x == 32 && paint?.y == 32 && cell(0, 3).side == cell(1, 3).side)
    }

    @Test func aFilledWallChangesAsAWhole() throws {
        floor()
        levels.tool = .wall(.room)
        drag(at(1.5, 1.5), at(5.5, 4.5))
        showModel()
        let old = cell(1, 1).side
        levels.tool = .fill(isEverywhere: false)
        levels.choose { $0.area = PixelRect(x: 1, y: 2, width: 1, height: 3) }
        tap(3.5, 5, y: 1.5)
        #expect(cell(1, 1).side != old && cell(1, 1).side == cell(5, 4).side && cell(3, 3).solid == 0)
        // Three tiles above each other keep their order from the top down.
        let paint = try #require(map.paint(cell(1, 1).side))
        #expect(paint.height == 3 && paint.width == 1 && paint.x == 16 && paint.y == 32)
        // The ground is still what it was, because the finger was on the wall.
        #expect(cell(0, 0).floor == cell(7, 7).floor && cell(1, 1).floor == cell(0, 0).floor)
    }

    @Test func raisingWorksOnBothSides() {
        floor()
        levels.tool = .raise(.cell)
        levels.raisedHeight = 2
        drag(at(1.5, 1.5), at(3.5, 1.5))
        #expect(cell(1, 1).height == 2 && cell(3, 1).height == 2 && cell(4, 1).height == 0)
        #expect(cell(2, 1).side != 0 && cell(2, 1).top == 0)
        showModel()
        levels.tool = .raise(.connected)
        levels.beginStroke(touch(2.5, 1.5, y: 2))
        levels.moveStroke(touch(2.5, 1.5, y: 4))
        #expect(levels.dragLabel == "4")
        levels.endStroke()
        #expect((1...3).allSatisfy { cell($0, 1).height == 4 } && cell(4, 1).height == 0 && levels.raisedHeight == 4)
        // Down below the ground.
        levels.tool = .raise(.cell)
        levels.beginStroke(touch(5.5, 5.5))
        levels.moveStroke(touch(5.5, 5.5, y: -2))
        levels.endStroke()
        #expect(cell(5, 5).height == -2)
    }

    /// With a height below the ground, the same tool digs. Its name and the step in the history say so.
    @Test func raiseDigsBelowTheGround() {
        floor()
        var lastStep: String? { editor.lastStepName.map { String(localized: $0.title) } }
        var names: [String] { RaiseScope.allCases.map { String(localized: LevelTool.raise($0).title(at: levels.raisedHeight)) } }
        levels.tool = .raise(.area)
        #expect(names == ["Raise", "Raise Area", "Raise Connected", "Raise Same Tile"])
        drag(at(6.5, 6.5), at(7.5, 7.5))
        #expect(cell(7, 7).height == 1 && lastStep == "Raise Area")
        levels.raisedHeight = -1
        #expect(names == ["Lower", "Lower Area", "Lower Connected", "Lower Same Tile"])
        #expect(LevelTool.raise(.area).symbol(at: -1) != LevelTool.raise(.area).symbol && LevelTool.wall(.free).symbol(at: -1) == LevelTool.wall(.free).symbol)
        drag(at(1.5, 1.5), at(3.5, 2.5))
        #expect(cell(1, 1).height == -1 && cell(3, 2).height == -1 && cell(4, 1).height == 0 && lastStep == "Lower Area")
        // Zero brings the ground back.
        levels.raisedHeight = 0
        drag(at(1.5, 1.5), at(3.5, 2.5))
        #expect(cell(1, 1).height == 0 && cell(1, 1).isWhole && lastStep == "Raise Area")
        // Seen from the side, where a finger ends decides.
        showModel()
        levels.tool = .raise(.cell)
        levels.raisedHeight = 1
        levels.beginStroke(touch(5.5, 5.5))
        levels.moveStroke(touch(5.5, 5.5, y: -2))
        levels.endStroke()
        #expect(cell(5, 5).height == -2 && lastStep == "Lower" && levels.raisedHeight == -2)
    }

    @Test func rampsLeadUpToWhatIsHigher() {
        floor()
        levels.tool = .raise(.area)
        levels.raisedHeight = 2
        drag(at(0.5, 0.5), at(7.5, 1.5))
        levels.tool = .slope(isStairs: false)
        tap(3.5, 2.3)
        #expect(cell(3, 2).slope == LevelSlope(side: .north) && cell(3, 2).height == 1 && cell(3, 3).slope == LevelSlope(side: .north) && cell(3, 3).height == 0)
        // A longer way is less steep.
        levels.tool = .slope(isStairs: true)
        drag(at(6.5, 7.5), at(6.5, 1.5))
        let slopes = (2...7).map { cell(6, $0).slope }
        #expect(slopes.allSatisfy { $0?.side == .north && $0?.count == 3 && $0?.isStairs == true })
        #expect((2...7).map { cell(6, $0).height } == [1, 1, 1, 0, 0, 0])
        // Taps and drags that lead nowhere leave a single one.
        tap(1.5, 6.5)
        #expect(cell(1, 6).slope != nil)
    }

    // MARK: Erasing and marking

    @Test func erasersTakeWallsBeforeTheirFloor() {
        floor()
        levels.tool = .wall(.free)
        drag(at(2.5, 2.5), at(4.5, 2.5))
        levels.tool = .erase
        drag(at(2.5, 2.5), at(5.5, 2.5))
        #expect((2...5).allSatisfy { cell($0, 2).height == 0 && cell($0, 2).floor != 0 })
        drag(at(2.5, 2.5), at(3.5, 2.5))
        #expect(cell(2, 2).isEmpty && cell(3, 2).isEmpty && !cell(4, 2).isEmpty)
        levels.tool = .clear(.area)
        drag(at(0.5, 0.5), at(7.5, 7.5))
        #expect(count == 0)
        // A stroke over nothing is no step.
        let steps = editor.changeCount
        drag(at(0.5, 0.5), at(7.5, 7.5))
        #expect(editor.changeCount == steps)
    }

    // MARK: Collision

    private var shapes: ModelLayer? { editor.project.layers.first { $0.isCollision && !$0.isMade } }

    /// From the lowest to the highest corner of all shapes.
    private var shapeBounds: [SIMD3<Float>]? { shapes?.mesh.bounds.map { [$0.min, $0.max] } }

    @Test func aDragDrawsAShape() throws {
        // Without a level there is nothing that it could belong to.
        levels.tool = .collision
        tap(1.5, 1.5)
        #expect(editor.notice != nil && !editor.project.hasCollisions)
        floor()
        let ground = levels.layer?.id, tiles = map
        levels.tool = .collision
        let steps = editor.changeCount
        drag(at(1.5, 1.5), at(3.5, 2.5))
        // The layer came with the first shape, in one step, and the level is still the layer in hand.
        #expect(editor.changeCount == steps + 1 && shapeBounds == [SIMD3(1, 0, 1), SIMD3(4, 2, 3)] && shapes?.mesh.pieces.count == 1 && shapes?.mesh.faces.count == 6)
        #expect(!levels.hasCollision && editor.activeLayer?.id == ground && map.revision == tiles.revision && levels.heldShape?.faces == Set(0..<6))
        // It is in hand, so its height can be set right away, also on a map.
        levels.heightOfShape = 3
        editor.endMoment()
        #expect(shapes?.mesh.bounds?.max.y == 3 && levels.shapeHeight == 3)
        // The next one is as high. A tap makes one that fills a cell, but beside a shape in hand it only lets go.
        tap(6.5, 6.5)
        #expect(levels.heldShape == nil && shapes?.mesh.pieces.count == 1)
        tap(6.5, 6.5)
        #expect(shapes?.mesh.pieces.count == 2 && shapeBounds == [SIMD3(1, 0, 1), SIMD3(7, 3, 7)])
        for _ in 0..<3 { editor.undo() }
        #expect(!editor.project.hasCollisions && levels.heldShape == nil && levels.layer?.id == ground)
        editor.redo()
        #expect(levels.heldShape != nil && shapeBounds == [SIMD3(1, 0, 1), SIMD3(4, 2, 3)])
        // Other tools let go of it.
        levels.tool = .tile(.free)
        #expect(levels.heldShape == nil)
        drag(at(8.5, 0.5), at(9.5, 0.5))
        #expect(count == 66 && shapes?.mesh.pieces.count == 1)
    }

    @Test func shapesStandOnTheLevelAndCanBeMoved() throws {
        floor()
        levels.tool = .raise(.area)
        levels.raisedHeight = 2
        drag(at(4.5, 0.5), at(7.5, 7.5))
        levels.tool = .collision
        drag(at(1.5, 1.5), at(2.5, 1.5))
        #expect(shapeBounds == [SIMD3(1, 0, 1), SIMD3(3, 2, 2)] && levels.canGrab(touch(1.5, 1.5)))
        // Up on the hill it goes, and back again.
        drag(at(1.5, 1.5), at(5.5, 3.5))
        #expect(shapeBounds == [SIMD3(5, 2, 3), SIMD3(7, 4, 4)] && shapes?.mesh.pieces.count == 1)
        editor.undo()
        #expect(shapeBounds == [SIMD3(1, 0, 1), SIMD3(3, 2, 2)] && levels.heldShape != nil)
        // A drag that leaves it where it was is no step.
        let steps = editor.changeCount
        drag(at(1.5, 1.5), at(1.6, 1.6))
        #expect(editor.changeCount == steps)
        levels.turnShape()
        #expect(shapeBounds == [SIMD3(1, 0, 1), SIMD3(2, 2, 3)])
        editor.endMoment()
        levels.duplicateSelected()
        editor.endMoment()
        #expect(shapes?.mesh.pieces.count == 2 && shapeBounds == [SIMD3(1, 0, 1), SIMD3(3, 2, 3)])
        // The copy is the one in hand.
        levels.deleteSelection()
        editor.endMoment()
        #expect(shapeBounds == [SIMD3(1, 0, 1), SIMD3(2, 2, 3)] && levels.heldShape == nil)
        tap(1.5, 2.5)
        #expect(levels.heldShape != nil)
        levels.deleteSelection()
        #expect(!editor.project.hasCollisions && count == 64)
    }

    @Test func sidesCanBePulled() throws {
        floor()
        levels.tool = .collision
        drag(at(3.5, 3.5), at(4.5, 4.5))
        /// Where the arrow for a side ends, on the map or on the model.
        func handle(_ side: SIMD3<Float>, _ way: SIMD3<Float>) throws -> CanvasTouch {
            let camera = editor.frontCamera, tip = side + way * 40 * camera.unitsPerPoint(at: side, in: size)
            return CanvasTouch(location: try #require(camera.project(tip, in: size)), size: size, camera: camera)
        }
        func pull(_ side: SIMD3<Float>, _ way: SIMD3<Float>, by distance: Float) throws {
            let start = try handle(side, way), end = try handle(side + way * distance, way)
            #expect(levels.canGrab(start))
            levels.beginStroke(start)
            levels.moveStroke(end)
            levels.endStroke()
            editor.endMoment()
        }
        // From above, all four sides have one.
        try pull(SIMD3(5, 1, 4), .right, by: 2)
        #expect(shapeBounds == [SIMD3(3, 0, 3), SIMD3(7, 2, 5)])
        try pull(SIMD3(3, 1, 4), -.right, by: 1)
        #expect(shapeBounds == [SIMD3(2, 0, 3), SIMD3(7, 2, 5)])
        try pull(SIMD3(4.5, 1, 3), -.forward, by: -5)
        // It stops one cell before the side across from it.
        #expect(shapeBounds == [SIMD3(2, 0, 4), SIMD3(7, 2, 5)])
        showModel()
        try pull(SIMD3(4.5, 2, 4.5), .up, by: 3)
        #expect(shapeBounds == [SIMD3(2, 0, 4), SIMD3(7, 5, 5)] && levels.heightOfShape == 5)
        try pull(SIMD3(4.5, 2.5, 5), .forward, by: 2)
        #expect(shapeBounds == [SIMD3(2, 0, 4), SIMD3(7, 5, 7)])
        // A tap on an arrow changes nothing.
        let known = levels.heldShape
        levels.tap(try handle(SIMD3(4.5, 5, 5.5), .up))
        #expect(levels.heldShape == known && shapes?.mesh.pieces.count == 1)
    }

    @Test func shapesOfTheLevelCanBeTakenApart() throws {
        floor()
        levels.tool = .wall(.free)
        drag(at(1.5, 1.5), at(1.5, 3.5))
        drag(at(5.5, 5.5), at(6.5, 5.5))
        levels.hasCollision = true
        editor.endMoment()
        let made = try #require(editor.project.layers.first(where: \.isCollision)?.mesh)
        levels.tool = .collision
        // Nobody can change them as long as they follow the level.
        #expect(!levels.hasShapes)
        levels.editCollision()
        editor.endMoment()
        #expect(!levels.hasCollision && levels.hasShapes && shapes?.mesh.faces == made.faces)
        let pieces = made.pieces.count
        showModel()
        tap(5.7, 5.7, y: 2.9)
        #expect(levels.heldShape != nil)
        levels.deleteSelection()
        #expect(shapes?.mesh.pieces.count == pieces - 1)
        editor.undo()
        #expect(shapes?.mesh.faces == made.faces && levels.heldShape != nil)
        editor.undo()
        #expect(levels.hasCollision)
    }

    @Test func shapesAreFoundByAFingerAndByTheList() throws {
        floor()
        levels.tool = .collision
        drag(at(1.5, 1.5), at(5.5, 5.5))
        levels.hold(nil)
        drag(at(2.5, 2.5), at(3.5, 3.5))
        let inner = levels.heldShape
        // One lies inside of the other. Another tap takes the one behind it.
        tap(2.5, 2.5)
        let outer = levels.heldShape
        #expect(outer != nil && outer != inner)
        tap(2.5, 2.5)
        #expect(levels.heldShape == inner)
        let menu = try #require(levels.menu(touch(5.2, 5.2)))
        #expect(menu.children.map(\.title) == ["Turn", "Duplicate", "Delete"] && levels.heldShape == outer)
        levels.tool = .select
        #expect(levels.heldShape == nil)
        let layer = try #require(shapes), number = try #require(editor.parts(of: layer).firstIndex { inner!.faces.contains($0[0]) })
        editor.selectPart(number, of: layer.id)
        #expect(levels.tool == .collision && levels.heldShape == inner && editor.isPartMarked(number, of: layer) && editor.markedRow == .part(layer.id, number))
        // Other modes go on with the level.
        editor.mode = .model
        #expect(editor.activeLayer?.level != nil && levels.heldShape == nil)
    }

    /// Everything about collisions belongs to their tool. With any other one they are out of the way, on the map and in 3D.
    @Test func collisionsOnlyShowWithTheirTool() throws {
        let settings = CanvasSettings.shared, shows = settings.showsCollisions
        defer { settings.showsCollisions = shows }
        floor()
        levels.hasCollision = true
        editor.endMoment()
        let found = editor.project.layers.first(where: \.isCollision), made = try #require(found), ground = levels.layer?.id
        /// How much is drawn over the level, in the large view and in the small one.
        func marks() -> (large: Int, small: Int) {
            func count(_ camera: OrbitCamera, isPreview: Bool, isMap: Bool) -> Int {
                editor.sceneFrame(camera: camera, colors: Look.colors(), size: size, isPreview: isPreview, isMap: isMap).overlay.still.reduce(0) { $0 + $1.solids.count }
            }
            let isMap = levels.isMapInFront
            return (count(editor.frontCamera, isPreview: false, isMap: isMap), count(isMap ? editor.camera : levels.mapCamera, isPreview: true, isMap: !isMap))
        }
        for isShown in [true, false] {
            settings.showsCollisions = isShown
            for isMap in [true, false] {
                levels.show(map: isMap)
                for tool in LevelTool.groups.joined() where !tool.isCollision {
                    levels.tool = tool
                    #expect(marks() == (0, 0), "\(tool)")
                }
                levels.tool = .collision
                #expect(marks().large > 0 && marks().small > 0)
            }
            // Whatever people have chosen for models stays that way.
            #expect(settings.showsCollisions == isShown && !editor.offersCollisions)
        }
        // Somebody who picks one in the list wants to see it.
        levels.tool = .tile(.free)
        editor.activateLayer(made.id)
        #expect(levels.tool == .collision && !settings.showsCollisions && marks().large > 0)
        levels.tool = .select
        #expect(editor.activeLayer?.id == ground && marks().large == 0)
        editor.mode = .model
        #expect(editor.offersCollisions && !editor.showsCollisions)
        settings.showsCollisions = true
        #expect(editor.showsCollisions)
    }

    /// Tools that are gone by now are in many files.
    @Test func oldToolsDoNotCostTheOthers() throws {
        floor()
        levels.wallHeight = 7
        levels.latestTools = [.wall(.room), .erase]
        var text = try #require(String(data: JSONEncoder().encode(editor.toolMemory), encoding: .utf8))
        let known = try #require(String(data: JSONEncoder().encode(levels.memory.latest), encoding: .utf8))
        #expect(text.contains(known))
        text = text.replacing(known, with: #"[{"stand":{"_0":"cross"}},{"mark":{"isOpen":true}},{"wall":{"_0":"line"}}]"#)
        let memory = try JSONDecoder().decode(ToolMemory.self, from: Data(text.utf8))
        #expect(memory.levels?.latest.map(\.tool) == [.select, .select, .wall(.line)] && memory.levels?.wallHeight == 7)
    }

    // MARK: Selecting

    @Test func cellsCanBeMovedWithoutLosingAnything() {
        floor()
        levels.tool = .wall(.free)
        drag(at(1.5, 1.5), at(2.5, 1.5))
        levels.tool = .select
        tap(1.5, 1.5)
        tap(2.5, 1.5)
        #expect(levels.selection == [SIMD2(1, 1), SIMD2(2, 1)] && levels.selectedHeight == 3)
        // The ground stays below a wall.
        drag(at(1.5, 1.5), at(4.5, 3.5))
        #expect(cell(1, 1).height == 0 && cell(1, 1).floor != 0 && cell(4, 3).height == 3 && cell(5, 3).height == 3)
        drag(at(4.5, 3.5), at(6.5, 6.5))
        #expect(cell(4, 3) == cell(0, 0) && cell(7, 6).height == 3 && count == 64)
        editor.undo()
        editor.undo()
        #expect(cell(1, 1).height == 3 && levels.selection == [SIMD2(1, 1), SIMD2(2, 1)])
        levels.raiseSelection(by: 2)
        #expect(cell(1, 1).height == 5 && cell(2, 1).height == 5)
        levels.duplicateSelection()
        #expect(cell(3, 1).height == 5 && cell(4, 1).height == 5 && cell(1, 1).height == 5 && levels.selection == [SIMD2(3, 1), SIMD2(4, 1)])
        levels.turnSelection()
        #expect(cell(3, 1).height == 5 && cell(3, 2).height == 5 && cell(4, 1).height == 0)
        levels.deleteSelection()
        #expect(cell(3, 1).isEmpty && cell(3, 2).isEmpty && levels.selection.isEmpty)
    }

    @Test func arrowsMoveCellsOnTheModel() throws {
        floor()
        showModel()
        levels.tool = .select
        tap(3.5, 3.5)
        tap(4.5, 3.5)
        // Even from so low that the arrow is in front of the sky.
        editor.camera = OrbitCamera(target: SIMD3(4, 0, 3), yaw: 0, pitch: 0.12, distance: 12)
        let gizmo = try #require(levels.gizmo), unit = editor.camera.unitsPerPoint(at: gizmo.center, in: size)
        func pull(_ axis: SIMD3<Float>, by length: Float) {
            let start = gizmo.center + axis * 70 * unit
            func place(_ point: SIMD3<Float>) -> CanvasTouch { touch(point.x, point.z, y: point.y) }
            #expect(levels.canGrab(place(start)))
            levels.beginStroke(place(start))
            levels.moveStroke(place(start + axis * length))
            levels.endStroke()
            editor.endMoment()
        }
        pull(.up, by: 2)
        #expect(cell(3, 3).height == 2 && cell(4, 3).height == 2 && cell(5, 3).height == 0 && cell(3, 3).side != 0)
        editor.undo()
        #expect(cell(3, 3).height == 0 && levels.selection.count == 2)
        pull(.right, by: 2)
        #expect(cell(3, 3).isEmpty && cell(4, 3).isEmpty && cell(5, 3).exists && levels.selection == [SIMD2(5, 3), SIMD2(6, 3)])
    }

    @Test func fourTurnsChangeNothing() {
        floor(4.5, 3.5)
        levels.tool = .slope(isStairs: true)
        tap(1.5, 1.5)
        levels.tool = .select
        levels.selectAll()
        let before = editor.project.layers[0].mesh
        for turn in 1...4 {
            levels.turnSelection()
            #expect(editor.project.layers[0].mesh.faces.count == before.faces.count)
            if turn == 1 { #expect(cell(2, 1).slope?.side == .east && map.bounds!.high == SIMD2(3, 4)) }
        }
        #expect(editor.project.layers[0].mesh.faces.map(\.uv) == before.faces.map(\.uv) && editor.project.layers[0].mesh.vertices == before.vertices)
    }

    @Test func boxesAndDoubleTapsTakeMany() {
        floor()
        levels.tool = .select
        drag(at(1.5, 1.5), at(3.5, 4.5))
        #expect(levels.selection.count == 12)
        levels.choose { $0.area = PixelRect(x: 4, y: 4, width: 1, height: 1) }
        levels.finishChoosing()
        #expect(cell(2, 2).floor != cell(0, 0).floor && cell(1, 1).floor == cell(3, 4).floor)
        levels.clearSelection()
        tap(2.5, 2.5)
        tap(2.5, 2.5)
        #expect(levels.selection.count == 12)
        // Without anything selected, a new tile is for drawing, and so it is with an eraser in hand.
        for tool in [LevelTool.select, .erase, .objects] {
            levels.clearSelection()
            levels.tool = tool
            levels.finishChoosing()
            #expect(levels.tool == .tile(.free))
        }
    }

    // MARK: Layers

    @Test func layersLieOnTheGround() throws {
        floor()
        levels.tool = .raise(.cell)
        levels.raisedHeight = 2
        tap(2.5, 2.5)
        let ground = try #require(levels.layer?.id)
        editor.addLayer()
        #expect(editor.project.layers.count == 2 && levels.layer?.id == editor.project.layers[1].id && levels.layer?.level?.isEmpty == true)
        levels.tool = .tile(.free)
        drag(at(2.5, 2.5), at(3.5, 2.5))
        #expect(count == 2)
        #expect(abs(editor.project.layers[1].mesh.bounds!.max.y - 2) < 0.05 && editor.project.layers[1].mesh.bounds!.min.y < 0.05)
        // Tools that change something go on with the layer that has it.
        levels.tool = .raise(.cell)
        tap(5.5, 5.5)
        #expect(levels.layer?.id == ground && cell(5, 5).height == 2)
        // An eraser stays on its layer, so nobody loses the ground around a flower.
        let details = editor.project.layers[1].id
        editor.activateLayer(details)
        levels.tool = .erase
        drag(at(1.5, 2.5), at(2.5, 2.5))
        #expect(levels.layer?.id == details && count == 1)
        editor.activateLayer(ground)
        #expect(count == 64)
        levels.tool = .raise(.cell)
        editor.setLocked(true, ModelSelection(layers: [ground]))
        tap(6.5, 6.5)
        #expect(cell(6, 6).height == 0 && editor.notice != nil)
    }

    // MARK: Trees

    /// Two cells wide and three high, with nothing beside the trunk in its lowest row. The foot is in the cell at the left.
    private func plantTree(at x: Float, _ z: Float) {
        editor.inOneStep {
            let width = editor.project.sheets[0].width
            editor.change { project in
                project.sheets[0].layers[0].image.edit { pixels in
                    for y in 32..<48 { for x in 0..<32 where abs(x - 16) > 2 { pixels[y * width + x] = .clear } }
                }
            }
        }
        // Levels from before still have them, and maps from other apps.
        let paint = LevelPaint(sheet: editor.project.sheets[0].id, x: 0, y: 0, size: 16, width: 2, height: 3)
        levels.change { map in
            let number = map.number(of: paint)
            map.update([SIMD2(Int(x.rounded(.down)), Int(z.rounded(.down)))]) { ($1.picture, $1.stand) = (number, .front) }
        }
        editor.endMoment()
    }

    /// A tree is larger than its cell, and a finger means what it sees.
    @Test func fingersTakeTreesByTheirLeaves() throws {
        floor()
        plantTree(at: 3.5, 6.5)
        #expect(cell(3, 6).picture != 0 && cell(3, 6).stand == .front)
        // On the map it lies on its back, so its leaves are two cells farther up.
        #expect(levels.thing(at: touch(4.5, 4.5))?.cell == SIMD2(3, 6) && levels.thing(at: touch(4.5, 4.5))?.part == .picture)
        #expect(levels.thing(at: touch(3.2, 6.5))?.part == .ground && levels.thing(at: touch(5.5, 4.5))?.cell == SIMD2(5, 4))
        levels.tool = .select
        tap(4.5, 4.5)
        #expect(levels.selection == [SIMD2(3, 6)] && levels.canGrab(touch(4.5, 5.5)) && !levels.canGrab(touch(6.5, 5.5)))
        // Dragged by its leaves, it goes as far as the finger.
        drag(at(4.5, 4.5), at(5.5, 3.5))
        #expect(cell(4, 5).picture != 0 && cell(3, 6).picture == 0)
        editor.undo()
        // On the model, the ground can be seen beside the trunk, and below the leaves nothing is in the way.
        showModel()
        #expect(levels.thing(at: touch(4.5, 6.5, y: 2))?.cell == SIMD2(3, 6))
        #expect(levels.thing(at: touch(3.2, 6.5, y: 0.5))?.part == .ground)
        // The eraser takes the tree and leaves the grass.
        levels.tool = .erase
        drag(at(4.5, 6.5, 2.5), at(6.5, 6.5, 2.5))
        #expect(cell(3, 6).picture == 0 && count == 64 && cell(3, 6).floor != 0)
        editor.undo()
        // One on another layer stays, and so does the ground below it.
        levels.addLayer()
        drag(at(4.5, 6.5, 2.5), at(6.5, 6.5, 2.5))
        #expect(editor.project.layers[0].level?[SIMD2(3, 6)].picture != 0 && editor.project.layers[0].level?[SIMD2(3, 6)].floor != 0)
    }

    @Test func treesArePickedToGoOnWith() throws {
        floor()
        plantTree(at: 3.5, 6.5)
        levels.tool = .tile(.free)
        levels.choose { $0 = TileBrush(area: PixelRect(x: 4, y: 0, width: 1, height: 1)) }
        let menu = try #require(levels.menu(touch(4.5, 4.5))), pick = try #require(menu.children.first as? UIAction)
        pick.performWithSender(nil, target: nil)
        #expect(levels.tool == .tile(.free) && levels.floor.brush.area == PixelRect(x: 0, y: 0, width: 2, height: 3))
        // Beside the trunk, it is the grass.
        let other = try #require((levels.menu(touch(3.2, 6.5))?.children.first) as? UIAction)
        other.performWithSender(nil, target: nil)
        #expect(levels.tool == .tile(.free) && levels.floor.brush.area == PixelRect(x: 0, y: 0, width: 1, height: 1))
    }

    /// Large levels open with a part of them that is close enough to build on, and Focus shows all of one.
    @Test func largeLevelsCanBeSeenAsAWhole() throws {
        let bounds: BoundingBox = (SIMD3(0, 0, 0), SIMD3(900, 2, 600)), size = CGSize(width: 1210, height: 834)
        func isAllInSight(_ camera: OrbitCamera) -> Bool {
            [bounds.min, bounds.max].allSatisfy { camera.project($0, in: size).map(CGRect(origin: .zero, size: size).contains) ?? false }
        }
        #expect(!isAllInSight(LevelController.camera(around: bounds, tile: 1)) && isAllInSight(LevelController.camera(around: bounds, tile: 1, showsAll: true)))
        #expect(LevelController.camera(around: (.zero, SIMD3(20, 1, 20)), tile: 1) == LevelController.camera(around: (.zero, SIMD3(20, 1, 20)), tile: 1, showsAll: true))
    }

    // MARK: Models

    /// A block of two by one tiles.
    private func crate(_ size: SIMD3<Float> = SIMD3(2, 1, 1)) -> Project {
        var project = Project.starter()
        project.layers[0].mesh = Solid(kind: .box, origin: .zero, size: size, detail: 1).mesh(brush: TileBrush(), sheet: project.sheets[0], tileLength: 1)
        project.objects[0].name = "Crate"
        project.objects[0].settleOrigin()
        return project
    }

    @Test func modelsStandInCells() throws {
        floor()
        levels.tool = .wall(.free)
        levels.wallHeight = 2
        drag(at(4.5, 4.5), at(7.5, 4.5))
        let level = levels.layer?.id
        editor.place(crate(), name: "Crate", along: touch(2.3, 2.4).ray)
        editor.endMoment()
        let id = try #require(levels.held)
        // The list shows the model, and the level is still there for all tools.
        #expect(editor.mode == .level && editor.project.activeObjectID == id && levels.tool == .select && levels.layer?.id == level)
        func bounds() -> BoundingBox { editor.project.objects.first { $0.id == id }!.bounds! }
        #expect(bounds().min == SIMD3(1, 0, 2) && bounds().max == SIMD3(3, 1, 3))
        // Dragged onto the wall, it stands on top of it.
        drag(at(2, 2.5, 1), at(6, 4.5, 1))
        #expect(bounds().min == SIMD3(5, 2, 4) && bounds().max == SIMD3(7, 3, 5))
        levels.turnModel()
        #expect(bounds().max.x - bounds().min.x == 1 && bounds().max.z - bounds().min.z == 2 && bounds().min.x == bounds().min.x.rounded() && bounds().min.y == 2)
        editor.undo()
        levels.duplicateModel()
        #expect(editor.project.objects.count == 3 && levels.held != id && editor.project.activeObjectID == levels.held && levels.layer?.id == level)
        let copy = try #require(editor.project.objects.first { $0.id == levels.held }?.bounds)
        #expect(copy.min.x == 7 && copy.min.z == 4)
        levels.deleteSelection()
        #expect(editor.project.objects.count == 2 && levels.held == nil && editor.activeLayer?.id == level)
        // A tap takes it in hand again, and one beside it the ground.
        tap(6, 4.5, y: 3)
        #expect(levels.held == id)
        tap(1.5, 6.5)
        #expect(levels.held == nil && levels.selection == [SIMD2(1, 6)] && editor.activeLayer?.id == level)
        // The same from the list, and drawing goes on with the level.
        editor.activate(id)
        #expect(levels.held == id && levels.selection.isEmpty)
        levels.tool = .tile(.free)
        tap(10.5, 10.5)
        #expect(cell(10, 10).exists && editor.project.objects.count == 2 && levels.held == nil)
    }

    /// A house out of several layers does not fall apart. The first tap takes all of it, and the next one goes inside.
    @Test func foldersMoveAsAWhole() throws {
        floor()
        let level = levels.layer?.id
        for (place, name) in [(Float(2), "Wall"), (4, "Roof")] {
            editor.place(crate(), name: name, along: touch(place, 2.5).ray)
            editor.endMoment()
        }
        func object(_ name: String) -> SceneObject { editor.project.objects.first { $0.name == name }! }
        func left(_ names: String...) -> [Float] { names.map { object($0).bounds!.min.x } }
        #expect(left("Wall", "Roof") == [1, 3])
        editor.inOneStep { editor.change { _ = $0.addFolder(with: [object("Wall").id, object("Roof").id], named: "House") } }
        editor.activateLayer(try #require(level))
        tap(4, 2.5, y: 1)
        let house = try #require(editor.project.folders.first?.id)
        #expect(editor.heldFolder == house && levels.heldModels == [object("Wall").id, object("Roof").id])
        // The list still shows all of it with another tool, as it does with a single model.
        #expect(editor.project.outline(folded: []).filter(editor.isMarked).count == 3)
        levels.tool = .objects
        #expect(levels.held == nil && editor.project.outline(folded: []).filter(editor.isMarked).count == 3)
        levels.tool = .select
        editor.activateLayer(try #require(level))
        tap(4, 2.5, y: 1)
        drag(at(4, 2.5, 1), at(8, 2.5, 1))
        #expect(left("Wall", "Roof") == [5, 7])
        editor.endMoment()
        levels.turnModel()
        #expect(object("Wall").bounds!.min.x == object("Roof").bounds!.min.x && editor.heldFolder == house)
        editor.undo()
        levels.duplicateModel()
        editor.endMoment()
        #expect(editor.project.folders.map(\.name).sorted() == ["House", "House 2"] && editor.project.objects.count == 5 && levels.heldModels.count == 2 && editor.heldFolder != house)
        #expect(left("Wall 2", "Roof 2") == [9, 11])
        levels.deleteSelection()
        #expect(editor.project.folders.map(\.name) == ["House"] && editor.project.objects.count == 3 && levels.held == nil && editor.activeLayer?.id == level)
        // Inside of it, a tap means only what is under the finger.
        tap(8, 2.5, y: 1)
        tap(8, 2.5, y: 1)
        #expect(levels.heldModels == [object("Roof").id] && editor.heldFolder == nil)
        tap(6, 2.5, y: 1)
        #expect(levels.heldModels == [object("Wall").id])
        // The same from the list.
        editor.activateLayer(try #require(level))
        editor.takeFolder(house)
        #expect(levels.heldModels.count == 2)
    }

    /// Going back to a time without the level leaves the model in the list as the only one. Nobody has taken that in hand.
    @Test func nothingIsDeletedThatNobodyHasChosen() throws {
        editor.mode = .model
        editor.changeMesh { $0.removeFaces([0]) }
        editor.endMoment()
        let model = editor.project.activeObjectID
        editor.mode = .level
        floor()
        let level = try #require(levels.layer?.id)
        for _ in 0..<2 { editor.undo() }
        #expect(!editor.canUndo && editor.project.objects.count == 1)
        for _ in 0..<2 { editor.redo() }
        #expect(editor.activeLayer?.id == level && levels.held == nil && levels.tool == .tile(.rectangle))
        editor.deleteSelection()
        #expect(editor.project.objects.count == 2)

        // The same after the model was in hand, and somebody went on with the level in the list or in another mode.
        for isInList in [true, false] {
            editor.activate(model)
            #expect(levels.held == model)
            if isInList {
                editor.activateLayer(level)
            } else {
                editor.mode = .model
                editor.activateLayer(level)
                editor.mode = .level
            }
            #expect(levels.held == nil && editor.activeLayer?.id == level)
            editor.deleteSelection()
            #expect(editor.project.objects.count == 2)
        }
        // What is chosen can still be deleted, and comes back in hand.
        editor.activate(model)
        levels.turnModel()
        editor.endMoment()
        editor.undo()
        #expect(levels.held == model)
        editor.deleteSelection()
        #expect(editor.project.objects.count == 1 && levels.held == nil)
    }

    /// A level from the library or from a file goes on as a level, wherever it is brought in.
    @Test func levelsComeAsLevels() throws {
        editor.mode = .model
        editor.place(LevelPictures.village(), name: "Village", along: Ray(origin: SIMD3(0, 20, 0.2), direction: -.up))
        // Its own tiles are ready to go on with.
        #expect(editor.activeSheet?.name == LevelPictures.village().sheets[0].name && editor.project.sheets.count == 2)
        editor.endMoment()
        // The cube of the new project would only be in the way.
        #expect(editor.mode == .level && editor.project.objects.count == 1 && editor.project.activeObject.name == "Village")
        #expect(levels.layer?.name == "Ground" && levels.held == nil && levels.hasCollision)
        let bounds = try #require(editor.project.activeObject.bounds)
        #expect(bounds.min.x == bounds.min.x.rounded() && bounds.min.z == bounds.min.z.rounded())
        // Its water lies below the ground, which stays where the ground of the scene is.
        #expect(bounds.min.y == -1)
        // The grid is where its tiles are.
        levels.show(map: true)
        levels.tool = .raise(.cell)
        levels.raisedHeight = 7
        tap(bounds.min.x + 10.5, bounds.min.z + 14.5)
        #expect(editor.project.activeObject.bounds?.max.y == 7)
        editor.undo()
        editor.undo()
        #expect(editor.project.firstCubeTile != nil)
    }

    @Test func theObjectBrushFillsCells() throws {
        floor()
        editor.place(crate(SIMD3(1, 1, 1)), name: "Crate", along: touch(0.5, 7.5).ray)
        editor.endMoment()
        let first = try #require(levels.held)
        editor.modeling.paint(with: .object(first))
        #expect(levels.tool == .objects)
        drag(at(2.4, 2.6), at(5.6, 2.4))
        let places = Set(editor.project.objects.filter { !$0.isLevel }.map { $0.bounds!.min })
        #expect(places == [SIMD3(0, 0, 7), SIMD3(2, 0, 2), SIMD3(3, 0, 2), SIMD3(4, 0, 2), SIMD3(5, 0, 2)])
        // All of them follow the first one.
        #expect(editor.project.linkedCopies(of: first).count == 5)
        editor.undo()
        #expect(editor.project.objects.count == 2)
    }

    // MARK: Around it

    @Test func toolsAreRemembered() throws {
        floor()
        levels.tool = .wall(.room)
        levels.wallHeight = 5
        levels.choose { $0.area = PixelRect(x: 1, y: 3, width: 1, height: 2) }
        levels.mapCamera.target = SIMD3(4, 0, 2)
        levels.show(map: false)
        let saved = try JSONDecoder().decode(ToolMemory.self, from: JSONEncoder().encode(editor.toolMemory)), other = Editor(document: ProjectDocument(project: editor.project))
        other.toolMemory = saved
        other.mode = .level
        #expect(other.levels.wallHeight == 5 && other.levels.wall == levels.wall && !other.levels.isMapInFront && other.levels.mapCamera.target == SIMD3(4, 0, 2))
        #expect(other.levels.tool == .select && other.levels.layer != nil)
        // Whoever never built a level has nothing to remember.
        #expect(Editor(document: ProjectDocument(project: .starter())).toolMemory.levels == nil)
        // Whoever was building a level goes on with it. Any other mode is left to the person.
        #expect(other.mode == .level && other.levels.tool == .select && other.levels.layer != nil)
        editor.mode = .pixel
        let elsewhere = Editor(document: ProjectDocument(project: editor.project))
        elsewhere.toolMemory = editor.toolMemory
        #expect(elsewhere.mode == .model)
    }

    @Test func modelModeLeavesLevelsAlone() {
        floor()
        let mesh = editor.project.layers[0].mesh
        editor.mode = .model
        let modeling = editor.modeling!
        editor.camera = OrbitCamera(target: SIMD3(3, 0, 3), yaw: 0, pitch: 0.7, distance: 24)
        modeling.elementKind = .face
        modeling.tap(touch(3.5, 3.5))
        #expect(modeling.selection.isEmpty && editor.notice != nil)
        // As a whole it can be taken and moved like everything else.
        modeling.elementKind = .object
        modeling.tap(touch(3.5, 3.5))
        #expect(modeling.selection.objects == [editor.project.activeObjectID])
        // New tiles go to a layer of their own.
        modeling.tool = .tile
        modeling.tap(touch(3.5, 3.5))
        #expect(editor.project.objects.count == 2 && editor.project.allLayers.count == 2 && editor.project.allLayers.allSatisfy { !$0.mesh.isEmpty })
        #expect(editor.project.allLayers.first { $0.level != nil }?.mesh.faces == mesh.faces)
    }

    @Test func levelsCanBecomeModels() {
        floor()
        levels.hasCollision = true
        let id = levels.layer!.id, faces = levels.layer!.mesh.faces
        editor.turnIntoModel(id)
        #expect(editor.mode == .model && editor.activeLayer?.id == id && editor.activeLayer?.isEditable == true && editor.activeLayer?.mesh.faces == faces)
        #expect(editor.project.layers.allSatisfy { !$0.isMade })
        editor.undo()
        #expect(editor.project.layers.contains { $0.level != nil })
    }
}
