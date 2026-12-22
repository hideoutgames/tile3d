import Foundation
import simd
@testable import Tile3D

/// A half timbered cottage on a floating piece of land, with a pond, a garden and smoke from its chimney.
enum Cottage {
    typealias Point = SIMD3<Float>

    static func project() -> Project {
        var land = Land(radius: SIMD2(100, 92), salt: 14)
        // The path bends on its way to the edge.
        for row in 0...2 { for column in -1...0 { land.paths.insert(SIMD2(column, row)) } }
        for row in 3...3 { for column in -2...0 { land.paths.insert(SIMD2(column, row)) } }
        land.paths.insert(SIMD2(0, 2))
        for column in -2...0 { land.paths.insert(SIMD2(column, 4)) }
        for row in 5...7 { for column in -2...(-1) { land.paths.insert(SIMD2(column, row)) } }
        let pond = Pond(at: SIMD2(-54, 30), radius: SIMD2(22, 17), salt: 5)
        land.pond = pond

        var plants = land.edgeGrass()
        for (x, z, skin) in [(26, 6, Tile.tulip), (36, 7, Tile.daisy), (45, 5, Tile.tulip), (-42, -4, Tile.blueFlowers), (-52, 4, Tile.daisy), (80, 8, Tile.grass), (-84, -4, Tile.fern),
                             (40, 70, Tile.daisy), (-56, 62, Tile.grass), (56, -66, Tile.fern), (-20, -74, Tile.daisy), (84, -20, Tile.blueFlowers), (-88, 16, Tile.grass)] {
            plants.plant(Point(Float(x), 0, Float(z)), skin, turned: x % 2 == 0)
        }
        var water = Sculptor()
        for (x, z, turned) in [(-73, 37, true), (-66, 43, false), (-77, 26, false)] { water.plant(Point(Float(x), -3, Float(z)), Tile.reeds, turned: turned) }
        for (x, z, dx, dy) in [(-52, 35, 0, 0), (-60, 25, 9, 6), (-45, 26, 10, 0)] {
            water.face(Self.flat(Point(Float(x), Pond.level + 0.4, Float(z)), SIMD2(dx == 0 ? 8 : 6, dx == 0 ? 8 : 6)), Skin(7, 20, dx, dy))
        }

        let house = Point(6, 0, -26)
        var project = Scene.project("cottage", [
            Thing("Cottage", at: house, [
                .init("House", walls()), .init("Roof", roof()), .init("Porch", porch()), .init("Ivy", ivy()),
                .init("Smoke 1", puff(7), at: Point(14, 109, -14)), .init("Smoke 2", puff(9), at: Point(17, 121, -15)), .init("Smoke 3", puff(8), at: Point(22, 133, -17))
            ]),
            Thing("Blossom Tree", at: Point(-68, 0, -34), Piece.tree(blossoms: true, trunk: 22, radius: 28, salt: 5)),
            Thing("Apple Tree", at: Point(74, 0, -42), Piece.tree(trunk: 20, radius: 25, fruits: true, salt: 2)),
            Thing("Bush", at: Point(-38, 0, -58), Piece.bush(12, salt: 9)),
            Thing("Garden", at: Point(49, 0, 36), [.init("Beds", beds()), .init("Vegetables", vegetables())]),
            Thing("Fence", at: Point(49, 0, 36), fence()),
            Thing("Gate", at: Point(29, 0, 28), gate()),
            Thing("Lamp", at: Point(24, 0, 73), Piece.lamp()),
            Thing("Sign", at: Point(-42, 0, 68), Piece.sign()),
            Thing("Barrel", at: Point(47, 0, -10), Piece.barrel()),
            Thing("Crate", at: Point(50, 0, -29), quarters: 1, Piece.crate(12)),
            Thing("Firewood", at: Point(-8, 0, -58), firewood()),
            Thing("Bench", at: Point(26, 0, -60), quarters: 2, bench()),
            Thing("Stones", at: Point(-54, 0, 30), pond.stones(salt: 3, open: 200...244).moved(Point(54, 0, -30))),
            Thing("Water Plants", at: Point(-62, 0, 33), water.moved(Point(62, 0, -33))),
            Thing("Land", land.parts + [.init("Plants", plants)])
        ])
        project.clips = [smoke(of: project.objects[0])]
        return project
    }

    /// A level piece around a middle.
    static func flat(_ middle: Point, _ size: SIMD2<Float>) -> [Point] {
        let x = size.x / 2, z = size.y / 2
        return [middle + Point(-x, 0, z), middle + Point(x, 0, z), middle + Point(x, 0, -z), middle + Point(-x, 0, -z)]
    }

    // MARK: Smoke

    /// Three cubes that stick together.
    private static func puff(_ size: Float) -> Sculptor {
        var part = Sculptor()
        for (place, share) in [(Point(0, 0, 0), Float(1)), (Point(0.55, 0.42, 0.3), 0.72), (Point(-0.5, 0.3, -0.35), 0.62)] {
            let side = (size * share).rounded(), corner = (place * size - side / 2).rounded(.toNearestOrAwayFromZero)
            part.box(corner, Point(repeating: side)) { _ in Skin(6, 19, 3, 3) }
        }
        return part
    }

    /// Every puff leaves the chimney small, grows on its way up and fades away. When one is gone, it starts again below.
    private static func smoke(of house: SceneObject) -> Clip {
        var clip = Clip(name: "Smoke", frameCount: 96, framesPerSecond: 24)
        clip.id = UUID(named: "cottage smoke")
        let puffs = house.layers.filter { $0.name.hasPrefix("Smoke") }
        func way(_ t: Float) -> Point { Point(10 * t * t + sin(t * 6) * 1.2, 46 * t, -5 * t) / 16 }
        func size(_ t: Float) -> Float { max(min(t / 0.3, 1) * min((1 - t) / 0.45, 1), 0.01) * (0.75 + t * 0.6) }
        for (index, puff) in puffs.enumerated() {
            let rest = [Float(0.2), 0.46, 0.72][index]
            clip.updateTrack(.layer(puff.id)) { track in
                for frame in stride(from: 0, through: 96, by: 4) {
                    let t = (rest + Float(frame) / 96).truncatingRemainder(dividingBy: 1)
                    track.setKey(Keyframe(frame: frame, pose: Pose(translation: way(t) - way(rest), scale: SIMD3(repeating: size(t) / size(rest))), easing: .linear))
                }
                // The way back down happens while nothing can be seen.
                let turn = Int(((1 - rest) * 96).rounded(.up))
                track.setKey(Keyframe(frame: turn - 1, pose: Pose(translation: way(1) - way(rest), scale: SIMD3(repeating: 0.01)), easing: .hold))
                track.setKey(Keyframe(frame: turn, pose: Pose(translation: way(0) - way(rest), scale: SIMD3(repeating: 0.01)), easing: .linear))
            }
        }
        return clip
    }

    // MARK: House

    /// The roof line from the ridge over the bend to the eaves, as distance from the middle and height. The parts are five and three rows
    /// of shingles long.
    private static let line = [SIMD2<Float>(0, 91), SIMD2(21, 57), SIMD2(40, 42.3)]
    private static let half = SIMD2<Float>(32, 24)
    private static let floor: Float = 6

    private static func walls() -> Sculptor {
        var part = Sculptor()
        for side in [BlockSide.front, .right, .back, .left] {
            part.box(Point(-half.x - 2, 0, -half.y - 2), Point(half.x * 2 + 4, floor, half.y * 2 + 4)) { $0 == side ? Tile.stoneCap : nil }
        }
        part.rim(from: -half - 2, to: half + 2, y: floor, inset: 2, x: 48, line: 49)

        // Three rows of tiles, the upper one only half a tile high.
        let walls: [(side: BlockSide, width: Int, holes: [SIMD2<Int>: Skin])] = [
            (.front, 64, [SIMD2(1, 1): Tile.doorTop, SIMD2(1, 2): Tile.doorBottom, SIMD2(2, 1): Tile.litWindow]),
            (.back, 64, [SIMD2(1, 1): Tile.window, SIMD2(2, 1): Tile.window]),
            (.right, 48, [SIMD2(1, 1): Tile.litWindow]),
            (.left, 48, [SIMD2(1, 1): Tile.litWindow])
        ]
        for wall in walls {
            let (right, up) = Sculptor.axes(wall.side), out = cross(right, up)
            let start = out * (abs(out.x) > 0.5 ? half.x : half.y) - right * Float(wall.width) / 2
            for (row, y, height) in [(0, Float(38), 7), (1, 22, 16), (2, floor, 16)] {
                part.panel(start + up * y, right: right, up: up, width: wall.width, height: height) { column, _ in
                    let last = wall.width / 16 - 1
                    return wall.holes[SIMD2(column, row)] ?? Tile.plaster(column == 0 ? 0 : column == last ? 2 : 1, row)
                }
            }
        }

        // The gables reach up into the roof, with a beam below them and a small window.
        for side in [BlockSide.front, .back] {
            let (right, up) = Sculptor.axes(side), out = cross(right, up)
            func at(_ x: Float, _ y: Float, _ far: Float = 0) -> Point { right * x + up * y + out * (half.y + far) }
            let bend = line[1].y - 3
            part.face([at(-32, 45), at(32, 45), at(21, bend), at(-21, bend)], Tile.plaster(1, 1), grid: at(-32, bend))
            part.face([at(-21, bend), at(21, bend), at(0, line[0].y - 3)], Tile.plaster(1, 1), grid: at(-32, bend))
            beam(&part, from: at(-33, 43, -1), to: at(33, 43, -1), out: out, wide: 3, deep: 3)
            beam(&part, from: at(1.5, 72, -1), to: at(1.5, 85, -1), out: out, wide: 3, deep: 1.6)
            beam(&part, from: at(-8.5, 70, -1), to: at(8.5, 70, -1), out: out, wide: 3, deep: 2)
            part.framed(at(-6, 53, 1), right: right, up: up, width: 12, height: 13, x: 50, y: 98)
        }
        return part
    }

    /// A straight piece of wood on a wall. It lies along the way from one point to the other, with its lower or left edge there, which
    /// nobody can see from above.
    private static func beam(_ part: inout Sculptor, from a: Point, to b: Point, out: Point, wide: Float, deep: Float) {
        let along = simd_normalize(b - a), side = cross(out, along) * wide, front = out * deep, wood = Tile.board
        part.face([a + front, b + front, b + side + front, a + side + front], wood, along: along)
        part.face([a + side + front, b + side + front, b + side, a + side], Skin(5, 4, 0, 0), along: along)
        part.face([b + front, b, b + side, b + side + front], Skin(5, 0, 6, 6))
        part.face([a, a + front, a + side + front, a + side], Skin(5, 0, 6, 6))
    }

    private static func roof() -> Sculptor {
        var part = Sculptor()
        let end: Float = 32, thick: Float = 3
        for side in [Float(1), -1] {
            func at(_ index: Int, _ z: Float, _ drop: Float = 0) -> Point { Point(line[index].x * side, line[index].y - drop, z * side) }
            var run: Float = 0
            for part_ in 0..<2 {
                let low = part_ + 1, corners = [at(low, end), at(low, -end), at(part_, -end), at(part_, end)]
                let slope = simd_normalize(at(low, 0) - at(part_, 0)), long = simd_distance(at(low, 0), at(part_, 0))
                // The rows of shingles go on below the bend.
                part.face(corners, grid: at(part_, end) - slope * run) { column, row in
                    let edge = column == 0 ? 0 : column == 3 ? 2 : 1
                    if edge == 1, row == 1 || row == 2, (column * 5 + row * 3 + (side > 0 ? 0 : 1)) % 3 == 0 { return Tile.oldRoof }
                    return Tile.roof(edge, row == 0 ? 0 : row == 3 ? 2 : 1)
                }
                // From below, only what reaches over the walls can be seen.
                for z in [end, -end + 8] {
                    let under = [at(part_, z, thick), at(part_, z - 8, thick), at(low, z - 8, thick), at(low, z, thick)]
                    part.face(side > 0 ? under : under.map { Point($0.x, $0.y, -$0.z) }.reversed(), Tile.darkPlanks, grid: under[0])
                }
                for z in [end, -end] {
                    let board = [at(part_, z, thick), at(low, z, thick), at(low, z), at(part_, z)]
                    part.face((z > 0) ? board : [board[1], board[0], board[3], board[2]], Skin(5, 3, 0, 1), along: slope * (z > 0 ? 1 : -1))
                }
                run += long
            }
            part.face([at(2, end, thick), at(2, -end, thick), at(2, -end), at(2, end)], Skin(5, 3, 0, 1))
            let wall = Point((half.x + 1) * side, line[2].y + (line[2].x - half.x - 1) * (line[1].y - line[2].y) / (line[2].x - line[1].x) - thick, 0), eave = at(2, 0, thick)
            part.face([wall + Point(0, 0, 24 * side), wall - Point(0, 0, 24 * side), eave - Point(0, 0, 24 * side), eave + Point(0, 0, 24 * side)], Tile.darkPlanks, grid: wall + Point(0, 0, 24 * side))
        }
        // A beam along the ridge
        let ridge = line[0].y - 1, long: Float = 34
        for side in [Float(1), -1] {
            part.face([Point(1.5 * side, ridge, long * side), Point(1.5 * side, ridge, -long * side), Point(1.5 * side, ridge + 2, -long * side), Point(1.5 * side, ridge + 2, long * side)], Tile.board)
            part.face([Point(-1.5, ridge, long * side), Point(1.5, ridge, long * side), Point(1.5, ridge + 2, long * side), Point(-1.5, ridge + 2, long * side)].turnedOver(side < 0), Skin(5, 0, 6, 6))
        }
        part.face([Point(-1.5, ridge + 2, long), Point(1.5, ridge + 2, long), Point(1.5, ridge + 2, -long), Point(-1.5, ridge + 2, -long)], Skin(5, 3, 0, 0), along: Point(0, 0, 1))
        chimney(&part)
        return part
    }

    /// Stands on the upper part of the right slope, on the far half of the roof.
    private static func chimney(_ part: inout Sculptor) {
        let low = Point(8, 0, -20), size = Point(11, 0, 12), top: Float = 98
        let up = Point(34, 21, 0) / simd_length(Point(34, 21, 0))
        func onRoof(_ x: Float, _ z: Float) -> Point { Point(x, line[0].y - x * 34 / 21, z) + up * 0.8 }
        part.box(Point(low.x, onRoof(low.x + size.x, 0).y - 6, low.z), Point(size.x, top - onRoof(low.x + size.x, 0).y + 6, size.z).rounded(.down)) { $0 == .top || $0 == .bottom ? nil : Tile.brick }
        // A collar of metal keeps the rain out.
        let outer = [onRoof(low.x + size.x + 2, low.z + size.z + 2), onRoof(low.x + size.x + 2, low.z - 2), onRoof(low.x - 1.5, low.z - 2), onRoof(low.x - 1.5, low.z + size.z + 2)]
        let inner = [onRoof(low.x + size.x, low.z + size.z), onRoof(low.x + size.x, low.z), onRoof(low.x, low.z), onRoof(low.x, low.z + size.z)]
        for side in 0..<4 {
            let next = (side + 1) % 4
            part.face([outer[side], outer[next], inner[next], inner[side]], Skin(3, 9, 0, 4), along: outer[next] - outer[side])
        }
        let edge = (onRoof(low.x + size.x, 0).y - 6 + (top - onRoof(low.x + size.x, 0).y + 6).rounded(.down))
        part.box(Point(low.x - 1, edge, low.z - 1), Point(size.x + 2, 3, size.z + 2)) { $0 == .top ? nil : Tile.stoneCap }
        part.rim(from: SIMD2(low.x - 1, low.z - 1), to: SIMD2(low.x + size.x + 1, low.z + size.z + 1), y: edge + 3, inset: 3, x: 48, line: 48)
        part.box(Point(low.x + 2, edge + 1, low.z + 2), Point(size.x - 4, 0, size.z - 4)) { $0 == .top ? Skin(5, 23, 5, 5) : nil }
        for side in [BlockSide.front, .right, .back, .left] {
            // The inside of the opening
            let (right, up) = Sculptor.axes(side), out = cross(right, up), wide = abs(out.x) > 0.5 ? size.z - 4 : size.x - 4
            let far = (abs(out.x) > 0.5 ? size.x : size.z) / 2 - 2, middle = Point(low.x + size.x / 2, edge + 1, low.z + size.z / 2)
            let start = middle + out * far + right * wide / 2
            part.face([start, start - right * wide, start - right * wide + up * 2, start + up * 2], Skin(5, 23, 2, 2))
        }
    }

    /// A deck in front of the door with a roof on four posts.
    private static func porch() -> Sculptor {
        var part = Sculptor()
        let door: Float = -8, wall = half.y + 2, reach: Float = 16, wide: Float = 48
        part.box(Point(door - 22, 0, wall), Point(44, floor, reach)) { $0 == .bottom || $0 == .back ? nil : $0 == .top ? Tile.floor : Tile.stoneCap }
        for step in 0..<2 {
            part.box(Point(door - 11, 0, wall + reach + Float(step) * 5), Point(22, 4 - Float(step) * 2, 5)) { $0 == .bottom || $0 == .back ? nil : Tile.stoneCap }
        }
        part.face(flat(Point(door, floor + 0.3, wall + 8), SIMD2(14, 10)), Skin(4, 19, 1, 3))
        for x in [door - 22, door + 19] {
            part.box(Point(x, floor, wall + reach - 4), Point(3, 29, 3)) { $0 == .top || $0 == .bottom ? nil : Tile.post }
            part.box(Point(x, floor, wall), Point(3, 34, 2)) { $0 == .top || $0 == .bottom || $0 == .back ? nil : Tile.post }
        }
        // Railings leave the way to the steps open.
        for x in [door - 19, door + 13] { part.box(Point(x, 14, wall + reach - 3), Point(6, 2, 1)) { $0 == .left || $0 == .right ? nil : Tile.board } }
        for x in [door - 21, door + 20] { part.box(Point(x, 14, wall + 2), Point(1, 2, 10)) { $0 == .front || $0 == .back ? nil : Tile.board } }
        // One and a half tiles of shingles
        let high = SIMD2<Float>(half.y, 47), low = SIMD2<Float>(half.y + 22, 37.4)
        func at(_ x: Float, _ place: SIMD2<Float>, _ drop: Float = 0) -> Point { Point(door - wide / 2 + x, place.y - drop, place.x) }
        let slope = simd_normalize(at(0, low) - at(0, high))
        part.face([at(0, low), at(wide, low), at(wide, high), at(0, high)], grid: at(0, high) - slope * 8) { column, row in Tile.roof(column == 0 ? 0 : column == 2 ? 2 : 1, row == 0 ? 1 : 2) }
        part.face([at(wide, low, 2), at(0, low, 2), at(0, high, 2), at(wide, high, 2)], Tile.darkPlanks, grid: at(0, high, 2))
        part.face([at(0, low, 2), at(wide, low, 2), at(wide, low), at(0, low)], Skin(5, 3, 0, 1))
        for (x, isRight) in [(Float(0), false), (wide, true)] {
            let board = [at(x, low, 2), at(x, high, 2), at(x, high), at(x, low)]
            part.face(isRight ? board : [board[1], board[0], board[3], board[2]], Skin(5, 3, 0, 1), along: slope * (isRight ? -1 : 1))
        }
        // Flowers in a pot next to the door
        part.taper(Point(door + 15, floor, wall + 4), bottom: SIMD2(4, 4), top: SIMD2(6, 6), height: 5, skin: Skin(4, 4, 2, 1), cap: Tile.dirt)
        part.plant(Point(door + 15, floor + 4, wall + 4), Tile.tulip, turned: true)
        return part
    }

    /// Climbs up the left wall and around the corner to the back. It ends at a different height everywhere.
    private static func ivy() -> Sculptor {
        var part = Sculptor()
        func climb(_ side: BlockSide, far: Float, _ heights: [Float], from start: Float, wide: Float) {
            let (right, up) = Sculptor.axes(side), out = cross(right, up)
            for (index, height) in heights.enumerated() where height > 0 {
                let left = right * (start + Float(index) * wide) + out * (far + 0.8 + Float(index % 2) * 0.5) + up * floor
                part.face([left, left + right * wide, left + right * wide + up * height, left + up * height], Tile.ivy, grid: right * start + out * far)
            }
        }
        climb(.left, far: half.x, [30, 38, 24, 12, 0, 0], from: -24, wide: 8)
        climb(.back, far: half.y, [8, 14, 20, 34], from: 0, wide: 8)
        return part
    }

    // MARK: Garden

    /// Three raised rows of soil in a frame of planks.
    private static func beds() -> Sculptor {
        var part = Sculptor()
        part.face(flat(Point(0, 0.4, 0), SIMD2(36, 32)), Tile.dirt, grid: Point(-18, 0, -16))
        for row in 0..<3 {
            let z = Float(row) * 11 - 14.5
            part.box(Point(-17, 0, z), Point(34, 3, 7)) { $0 == .bottom ? nil : $0 == .top ? Skin(0, 19, 0, 1) : Skin(0, 19, 0, 8) }
        }
        return part
    }

    private static func vegetables() -> Sculptor {
        var part = Sculptor()
        for index in 0..<3 {
            part.plant(Point(Float(index) * 11.5 - 11.5, 3, -11), Tile.tomatoes, turned: index % 2 == 0)
            part.plant(Point(Float(index) * 11 - 11, 3, 0.5), Tile.carrots, turned: index % 2 == 1)
            part.box(Point(Float(index) * 11 - 12.5, 3, -1), Point(3, 2, 3)) { $0 == .bottom ? nil : Skin(6, 18, 7, 2) }
        }
        for index in 0..<4 {
            // A head of cabbage between its outer leaves
            let place = Point(Float(index) * 9 - 13.5, 3, 11.5), low = Sculptor.ring(7, 3.4, y: 0, at: place), high = Sculptor.ring(7, 2.4, y: 3, at: place)
            part.face(flat(place + Point(0, 0.8 + Float(index % 2) * 0.3, 0), SIMD2(10, 10)), Skin(1, 19, 3, 2))
            part.grownBand(low, high, Tile.leafTop)
            part.tip(high, place + Point(0, 4.2, 0), Tile.leafTop)
        }
        return part
    }

    /// Pickets around the beds. The side toward the house stays open for the gate.
    private static func fence() -> Sculptor {
        var part = Sculptor()
        /// From one post to the next, with the pickets on the outside.
        func run(_ from: SIMD2<Float>, _ to: SIMD2<Float>, isAcross: Bool, out: Float) {
            let long = isAcross ? to.x - from.x : to.y - from.y
            for y in [Float(3), 8] {
                part.box(Point(from.x, y, from.y), isAcross ? Point(long, 2, 1) : Point(1, 2, long)) { side in
                    side == .bottom || (isAcross ? side == .left || side == .right : side == .front || side == .back) ? nil : Tile.board
                }
            }
            let count = Int((long / 8.7).rounded(.down)), gap = long / Float(count)
            for index in 0..<count {
                let at = (Float(index) + 0.5) * gap - 1.5, height: Float = index % 2 == 0 ? 11 : 10
                let corner = isAcross ? Point(from.x + at, 1, from.y + out) : Point(from.x + out, 1, from.y + at)
                part.box(corner, isAcross ? Point(3, height, 1) : Point(1, height, 3)) { side in
                    side == .bottom || (isAcross ? side == .left : side == .back) ? nil : Tile.post
                }
            }
        }
        run(SIMD2(-18, 19), SIMD2(19, 19), isAcross: true, out: 1)
        run(SIMD2(20, -18), SIMD2(20, 18), isAcross: false, out: 1)
        run(SIMD2(-18, -20), SIMD2(19, -20), isAcross: true, out: -1)
        run(SIMD2(-20, 5), SIMD2(-20, 18), isAcross: false, out: -1)
        for (x, z) in [(Float(-21), Float(18)), (19, 18), (19, -21), (-21, -21)] {
            part.box(Point(x, 0, z), Point(3, 14, 3)) { $0 == .bottom ? nil : $0 == .top ? Skin(5, 0, 6, 6) : Tile.post }
        }
        return part
    }

    /// Stands a little open.
    private static func gate() -> Sculptor {
        var part = Sculptor(), door = Sculptor()
        for z in [Float(-12), 9] { part.box(Point(-1, 0, z), Point(3, 17, 3)) { $0 == .bottom ? nil : $0 == .top ? Skin(5, 0, 6, 6) : Tile.post } }
        for y in [Float(3), 9] { door.box(Point(0, y, 0), Point(1, 2, 17)) { $0 == .bottom ? nil : Tile.board } }
        for index in 0..<4 { door.box(Point(-1, 1, Float(index) * 4 + 1), Point(1, 12 - Float((index + 1) / 2 % 2), 3)) { $0 == .bottom || $0 == .right ? nil : Tile.post } }
        part.add(door.rotated(-0.6), at: Point(0, 0, -9))
        return part
    }

    // MARK: Behind the house

    /// Split logs between two stakes, below a small roof of planks.
    private static func firewood() -> Sculptor {
        var part = Sculptor()
        part.box(Point(-16, 1, -5), Point(32, 13, 11)) { side in
            switch side {
            case .front, .back: Tile.firewood
            case .top: Tile.bark
            case .bottom: nil
            default: Tile.bark
            }
        }
        for x in [Float(-19), 16] {
            for z in [Float(-6), 4] { part.box(Point(x, 0, z), Point(3, z < 0 ? 18 : 21, 3)) { $0 == .bottom || $0 == .top ? nil : Tile.post } }
        }
        let low = SIMD2<Float>(-10, 17), high = SIMD2<Float>(8.8, 22.4)
        func at(_ x: Float, _ place: SIMD2<Float>, _ drop: Float = 0) -> Point { Point(x, place.y - drop, place.x) }
        part.face([at(22, low), at(-22, low), at(-22, high), at(22, high)], Tile.planks, grid: at(22, high))
        part.face([at(-22, low, 1), at(22, low, 1), at(22, high, 1), at(-22, high, 1)], Tile.darkPlanks, grid: at(-22, high, 1))
        part.face([at(22, low, 1), at(-22, low, 1), at(-22, low), at(22, low)], Skin(5, 4, 0, 0))
        for (x, isRight) in [(Float(-22), false), (22, true)] {
            let board = [at(x, low, 1), at(x, high, 1), at(x, high), at(x, low)]
            part.face(isRight ? [board[1], board[0], board[3], board[2]] : board, Skin(5, 4, 0, 0), along: (board[1] - board[0]) * (isRight ? -1 : 1))
        }
        return part
    }

    private static func bench() -> Sculptor {
        var part = Sculptor()
        for x in [Float(-7), 5] {
            part.box(Point(x, 0, -3), Point(2, 7, 7)) { $0 == .bottom || $0 == .top ? nil : Tile.post }
            part.box(Point(x, 7, -4), Point(2, 9, 2)) { $0 == .bottom ? nil : Tile.post }
        }
        for z in [Float(-3), 1] { part.box(Point(-8, 7, z), Point(16, 1, 3)) { $0 == .bottom ? nil : Tile.board } }
        for y in [Float(10), 13] { part.box(Point(-8, y, -2), Point(16, 2, 1)) { $0 == .bottom ? nil : Tile.board } }
        return part
    }
}
