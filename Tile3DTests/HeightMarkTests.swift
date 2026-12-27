import CoreGraphics
import Foundation
import simd
import Testing
@testable import Tile3D

/// Numbers on the map that tell how high something is.
@MainActor struct HeightMarkTests {
    private func marks(_ rows: [[Float?]]) -> [LevelHeightMark] {
        LevelHeightMark.marks(ofTileAt: SIMD2(4, 8), cells: rows.count) { place in rows[place.y - 8][place.x - 4].map { Int32($0 * Float(LevelCell.parts)) } }
    }

    private func mark(_ x: Int, _ z: Int, _ width: Int, _ height: Int, _ level: Float) -> LevelHeightMark {
        LevelHeightMark(place: SIMD2(4 + x, 8 + z), size: SIMD2(width, height), height: Int32(level * Float(LevelCell.parts)))
    }

    @Test func everyTileHasOneNumber() {
        #expect(marks([[2]]) == [mark(0, 0, 1, 1, 2)])
        #expect(marks([[-1.5]]) == [mark(0, 0, 1, 1, -1.5)])
        #expect(marks([[1, 1], [1, 1]]) == [mark(0, 0, 2, 2, 1)])
        // The ground has none, and neither has anything that leans.
        #expect(marks([[0]]).isEmpty && marks([[nil]]).isEmpty && marks([[0, 0], [0, 0]]).isEmpty)
    }

    @Test func partsOfATileHaveTheirOwn() {
        // A thin wall around a corner is still one thing.
        #expect(marks([[3, 3, 3], [3, 0, 0], [3, 0, 0]]) == [mark(0, 0, 3, 1, 3)])
        #expect(marks([[0, 0, 3], [0, 0, 3], [3, 3, 3]]) == [mark(2, 0, 1, 3, 3)])
        // Two that only touch at a corner are not.
        #expect(marks([[1, 0], [0, 1]]) == [mark(0, 0, 1, 1, 1), mark(1, 1, 1, 1, 1)])
        #expect(marks([[1, 1], [-1, nil]]) == [mark(0, 0, 2, 1, 1), mark(0, 1, 1, 1, -1)])
    }

    // MARK: On the map

    private func digits(_ map: LevelMap, hidden: Set<Int> = [], numbersIn isSeen: (SIMD2<Int>) -> Bool = { _ in true }) -> [DigitInstance] {
        var contour = LevelContour()
        return contour.overlays(of: LevelStack(maps: [map], hidden: hidden), Look.colors(), numbersIn: isSeen).flatMap(\.digits)
    }

    private func ground(_ change: (inout LevelMap) -> Void = { _ in }) -> LevelMap {
        var map = LevelTests.floor(SIMD2(0, 0), SIMD2(39, 39))
        change(&map)
        return map
    }

    @Test func numbersStandInTheCornerOfTheirTile() throws {
        #expect(digits(ground()).isEmpty)
        let found = digits(ground { map in
            map[SIMD2(3, 5)].setHeight(2)
            map[SIMD2(20, 30)].setPeak(-49 * LevelCell.parts / 4)
        })
        // One digit, and -12.25.
        #expect(found.count == 7)
        let first = try #require(found.first { $0.corner.x == 3 }), second = found.filter { $0.corner.x == 20 }
        #expect(first.corner.z == 5 && abs(first.corner.y - 2) < 0.05 && first.right == SIMD3(1, 0, 0) && first.down == SIMD3(0, 0, 1))
        #expect(second.count == 6 && second.allSatisfy { $0.corner.z == 30 && abs($0.corner.y + 12.25) < 0.05 } && second[0].place.x < second[1].place.x)
        // It takes a closer look to have enough room for that.
        #expect(second[0].size.x > 3 * first.size.x && second[0].size.y == first.size.y && second[0].least == first.least)
    }

    @Test func rampsAndOpeningsHaveNone() {
        let found = digits(ground { map in
            map[SIMD2(3, 3)].slope = LevelSlope(side: .north)
            map[SIMD2(5, 3)].rise = SIMD4(0, 0, 960, 960)
            map[SIMD2(7, 3)].setHeight(3)
            map[SIMD2(7, 3)].open(0..<2)
        })
        #expect(found.isEmpty)
    }

    /// Others go on lying on a layer that nobody can see.
    @Test func hiddenLayersTellNothing() {
        let below = ground { $0[SIMD2(3, 3)].setHeight(2) }
        var above = LevelMap()
        above[SIMD2(3, 3)].floor = above.number(of: below.paint(1)!)
        var contour = LevelContour()
        func look(_ hidden: Set<Int>) -> SceneOverlay {
            contour.overlays(of: LevelStack(maps: [below, above], hidden: hidden), Look.colors()).reduce(into: SceneOverlay()) { ($0.digits, $0.lines) = ($0.digits + $1.digits, $0.lines + $1.lines) }
        }
        #expect(look([]).digits.count == 1 && look([]).lines.count == 4)
        #expect(look([0]).digits.count == 1 && look([0]).lines.count == 4)
        #expect(look([0, 1]).digits.isEmpty && look([0, 1]).lines.isEmpty)
        #expect(look([]).digits.count == 1)
    }

    /// The number stays with a tile, however small the cells of the grid are.
    @Test(arguments: [2, 4, 8, 16]) func finerGridsHaveTheSameNumbers(count: Int) {
        let map = ground { map in
            map[SIMD2(3, 5)].setHeight(2)
            map[SIMD2(15, 15)].setHeight(-1)
            map[SIMD2(16, 16)].setHeight(12)
        }
        let before = digits(map).map { SIMD4($0.corner, Float($0.picture)) }, after = digits(map.refined(by: count)).map { SIMD4($0.corner, Float($0.picture)) }
        #expect(before.count == 5 && Set(before) == Set(after) && before.count == after.count)
    }

    /// Tiles can lie between the others, and then so do their numbers.
    @Test func tilesBetweenOthersHaveOneNumberToo() {
        var map = ground().refined(by: 2)
        let paint = map.paint(map[.zero].floor)!.whole(2)
        for z in 0..<2 { for x in 0..<2 { map[SIMD2(7 + x, 9 + z)].floor = map.number(of: paint.part(x, z, 1, 1)); map[SIMD2(7 + x, 9 + z)].setHeight(4) } }
        let found = digits(map)
        #expect(found.count == 1 && found[0].corner.x == 3.5 && found[0].corner.z == 4.5 && found[0].right.x == 1)
    }

    /// In the middle of a large area they only repeat what the edge says.
    @Test(arguments: [1, 4]) func numbersInTheMiddleAreFainter(count: Int) {
        let found = digits(ground { map in for z in 10..<15 { for x in 13..<18 { map[SIMD2(x, z)].setHeight(1) } } }.refined(by: count)), full = found.map(\.color.w).max()!
        #expect(found.count == 25)
        for digit in found {
            let isInside = (14...16).contains(digit.corner.x) && (11...13).contains(digit.corner.z)
            #expect((digit.color.w < full * 0.7) == isInside, "\(digit.corner)")
        }
    }

    /// Doors and windows look the same on every grid.
    @Test(arguments: [2, 4]) func finerGridsHaveTheSameOpenings(count: Int) {
        let map = ground { map in
            for x in 2..<9 { map[SIMD2(x, 5)].setHeight(3) }
            for z in 6..<14 { map[SIMD2(2, z)].setHeight(3) }
            map[SIMD2(4, 5)].open(1..<2)
            map[SIMD2(7, 5)].open(0..<2)
            map[SIMD2(2, 9)].open(1..<2)
            map[SIMD2(2, 10)].open(1..<2)
        }
        /// Lines may be cut at other places, so this looks at short pieces of them.
        func look(_ map: LevelMap) -> (lines: Set<SIMD3<Float>>, area: Float) {
            var contour = LevelContour(), lines: Set<SIMD3<Float>> = [], area: Float = 0
            for overlay in contour.overlays(of: LevelStack(maps: [map]), Look.colors()) {
                for line in overlay.lines {
                    let count = max(Int((simd_distance(line.start, line.end) * 8).rounded()), 1)
                    for piece in 0..<count { lines.insert(((line.start + (line.end - line.start) * (Float(piece) + 0.5) / Float(count)) * 1000).rounded(.toNearestOrAwayFromZero)) }
                }
                for corner in stride(from: 0, to: overlay.solids.count, by: 3) { area += simd_length(cross(overlay.solids[corner + 1].position - overlay.solids[corner].position, overlay.solids[corner + 2].position - overlay.solids[corner].position)) / 2 }
            }
            return (lines, area)
        }
        let before = look(map), after = look(map.refined(by: count))
        #expect(before.lines == after.lines && abs(before.area - after.area) < 1e-3)
    }

    /// In a level that was turned, numbers still stand upright in the upper left corner.
    @Test(arguments: [1, 2, 3]) func turnedLevelsKeepNumbersUpright(quarters: Int) throws {
        var map = ground { $0[SIMD2(3, 5)].setHeight(2) }
        let matrix = simd_float4x4(simd_quatf(angle: .pi / 2 * Float(quarters), axis: .up))
        map.placement = SceneObject.Movement(matrix)
        let digit = try #require(digits(map).first), ends = [SIMD3<Float>(3, 0, 5), SIMD3(4, 0, 6)].map { matrix.transform(point: $0) }
        #expect(simd_distance(digit.corner * SIMD3(1, 0, 1), simd_min(ends[0], ends[1]) * SIMD3(1, 0, 1)) < 1e-4)
        #expect(simd_distance(digit.right, SIMD3(1, 0, 0)) < 1e-4 && simd_distance(digit.down, SIMD3(0, 0, 1)) < 1e-4)
    }

    @Test func onlyWhatIsOnTheScreenHasNumbers() {
        let map = ground { map in for z in 0..<40 { for x in 0..<40 { map[SIMD2(x, z)].setHeight(1) } } }
        #expect(digits(map).count == 1600)
        #expect(digits(map) { $0 == .zero }.count == 256)
        let editor = Editor(document: ProjectDocument(project: .starter())), size = CGSize(width: 1000, height: 800)
        editor.mode = .level
        editor.levels.addLevel()
        editor.levels.change { $0 = map }
        func count(distance: Float, around place: SIMD3<Float> = SIMD3(16, 0, 16)) -> Int {
            editor.levels.mapCamera = OrbitCamera(target: place, yaw: 0, pitch: .pi / 2 - 0.001, distance: distance, isOrthographic: true)
            return editor.sceneFrame(camera: editor.levels.mapCamera, colors: Look.colors(), size: size, isPreview: false, isMap: true).overlay.still.reduce(0) { $0 + $1.digits.count }
        }
        // Close up, that is the part of the level around the middle of the screen. From far away nobody could read them.
        #expect(count(distance: 12) == 256 * 4)
        #expect(count(distance: 400) == 0)
        // Nothing is beyond the last cell that a level can have, but numbers right before it still show.
        editor.levels.change { map in
            map = LevelTests.floor(SIMD2(2040, 0), SIMD2(2047, 7))
            map[SIMD2(2044, 3)].setHeight(2)
        }
        #expect(count(distance: 12, around: SIMD3(2046, 0, 4)) == 1)
        editor.levels.show(map: false)
        #expect(editor.sceneFrame(camera: editor.camera, colors: Look.colors(), size: size, isPreview: false).overlay.still.allSatisfy { $0.digits.isEmpty })
    }

    /// What people type can be drawn, whatever their region writes for a point.
    @Test func everyNumberHasItsDigits() {
        for value in [0.0625, -0.5, 12, -15, 31.75, 0.3333] {
            let text = Fraction.write(value), line = CanvasDigits.shared.line(text)
            #expect(line.digits.count == text.count && line.size.x > 0 && line.digits.map(\.place.x) == line.digits.map(\.place.x).sorted())
        }
        #expect(CanvasDigits.shared.line("1").size.x < CanvasDigits.shared.line("-1").size.x)
    }
}
