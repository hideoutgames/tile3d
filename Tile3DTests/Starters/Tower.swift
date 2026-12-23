import Foundation
import simd
@testable import Tile3D

/// A watchtower with a stair turret, a camp in front of it and a flag that waves.
enum Tower {
    typealias Point = SIMD3<Float>

    static func project() -> Project {
        var land = Land(radius: SIMD2(86, 82), depth: 72, salt: 23)
        land.addPath(columns: -1...0, rows: 1...2)
        land.addPath(columns: -1...1, rows: 3...3)
        land.addPath(columns: 0...1, rows: 4...6)
        (land.roots, land.reachOfRocks) = ([334, 150], 0.75)
        let plants = land.plants([
            (-33, 6, Tile.fern), (-20, 62, Tile.daisy), (66, 22, Tile.blueFlowers), (40, 14, Tile.tulip), (-72, 52, Tile.grass), (8, -66, Tile.fern), (62, -34, Tile.daisy), (-74, 14, Tile.grass)
        ])
        let place = Point(0, 0, -14), fire = Piece.campfire()
        var project = Scene.project("tower", [
            // People continue with the last part, which should not be one that moves.
            Thing("Tower", at: place, flag().reversed() + [.init("Banner", banner()), .init("Roof", roof()), .init("Battlements", battlements()), .init("Gate", gate()), .init("Walls", walls())]),
            Thing("Turret", at: place + Point(27, 0, -27), turret()),
            Thing("Ivy", at: place + Point(-24, 0, -10), ivy()),
            Thing("Campfire", at: Point(-45, 0, 38), [.init("Wood", fire.base), .init("Flames", fire.flames, hinge: Point(0, 3, 0))]),
            Thing("Log", at: Point(-64, 0, 34), quarters: 1, Piece.log(1, radius: 4)),
            Thing("Log 2", at: Point(-45, 0, 57), Piece.log(1, radius: 4)),
            Thing("Tent", at: Point(-53, 0, 4), tent()),
            Thing("Dummy", at: Point(47, 0, 42), dummy()),
            Thing("Tree", at: Point(-60, 0, -32), Piece.tree(trunk: 20, radius: 26, salt: 7)),
            Thing("Pine", at: Point(39, 0, -60), Piece.pine([15, 12, 8], salt: 8)),
            Thing("Bush", at: Point(-22, 0, -62), Piece.bush(11, salt: 3)),
            Thing("Barrel", at: Point(44, 0, -2), Piece.barrel()),
            Thing("Crate", at: Point(48, 0, -21), Piece.crate(13)),
            Thing("Crate 2", at: Point(47, 13, -21), quarters: 1, Piece.crate(9)),
            Thing("Rock", at: Point(66, 0, 4), Piece.rock(1, 0.8, height: 10, salt: 12)),
            Thing("Land", land.parts + [.init("Plants", plants)])
        ])
        project.clips = [waving(project.objects[0])]
        let camp = project.objects.firstIndex { $0.name == "Campfire" }!
        project.objects[camp].clips = [flicker(project.objects[camp].layers[1].id, scene: "tower")]
        return project
    }

    // MARK: Motion

    /// Every part of the flag turns against the one before it, and a little later.
    private static func waving(_ tower: SceneObject) -> Clip {
        var clip = Clip(name: "Wave", frameCount: 48, framesPerSecond: 24)
        clip.id = UUID(named: "tower wave")
        for (index, part) in tower.layers.filter({ $0.name.hasPrefix("Flag") }).enumerated() {
            clip.updateTrack(.layer(part.id)) { track in
                for frame in stride(from: 0, through: 48, by: 6) {
                    let angle = (index == 0 ? 0.12 : 0.36) * sin(Float(frame) / 48 * 2 * .pi - Float(index) * 1.8)
                    track.setKey(Keyframe(frame: frame, pose: Pose(rotation: simd_quatf(angle: angle, axis: Point(0, 1, 0)))))
                }
            }
        }
        return clip
    }

    /// Flames that grow, shrink and lean from side to side.
    static func flicker(_ layer: UUID, scene: String) -> Clip {
        var clip = Clip(name: "Burn", frameCount: 48, framesPerSecond: 24)
        clip.id = UUID(named: "\(scene) burn")
        let steps: [(size: Float, side: Float, front: Float)] = [(1, 0, 0), (1.12, 0.06, 0.03), (0.92, -0.05, 0.05), (1.06, 0.03, -0.06), (0.88, 0.07, -0.02), (1.14, -0.06, 0.05), (0.96, -0.02, 0.06), (1.08, 0.05, -0.05), (1, 0, 0)]
        clip.updateTrack(.layer(layer)) { track in
            for (index, step) in steps.enumerated() {
                let turn = simd_quatf(angle: step.side, axis: Point(0, 0, 1)) * simd_quatf(angle: step.front, axis: Point(1, 0, 0))
                track.setKey(Keyframe(frame: index * 6, pose: Pose(rotation: turn, scale: Point(2 - step.size, step.size, 2 - step.size))))
            }
        }
        return clip
    }

    // MARK: Walls

    private static let half: Float = 24
    /// Where the rows of tiles start, from the foot to the battlements. The band lies between the second and the third.
    private static let rows: [Float] = [14, 30, 50, 66]
    private static let top: Float = 82

    private static func walls() -> Sculptor {
        var part = Sculptor()
        for side in [BlockSide.front, .right, .back, .left] {
            let (right, up) = Sculptor.axes(side), out = cross(right, up)
            func at(_ x: Float, _ y: Float, _ far: Float = 0) -> Point { right * x + up * y + out * (half + far) }
            part.face([at(-29, 0, 5), at(29, 0, 5), at(half, 14), at(-half, 14)], Tile.mossyBrick, grid: at(-half, 14))
            for (row, y) in rows.enumerated() {
                for column in 0..<3 {
                    let x = Float(column) * 16 - half
                    part.face([at(x, y), at(x + 16, y), at(x + 16, y + 16), at(x, y + 16)], skin(side, column, row))
                }
            }
            // The band, and the top that gets wider
            part.face([at(-25.5, 46, 1.5), at(25.5, 46, 1.5), at(25.5, 50, 1.5), at(-25.5, 50, 1.5)], Tile.cornice)
            part.face([at(-half, top), at(half, top), at(28, 88.9, 4), at(-28, 88.9, 4)], Tile.cornice.at(0, 8), grid: at(-half, 88.9, 4))
        }
        part.rim(from: SIMD2(-25.5, -25.5), to: SIMD2(25.5, 25.5), y: 50, inset: 1.5, x: 64, line: 320)
        // Large stones on three corners. The turret covers the fourth one.
        for (x, z) in [(Float(-1), Float(1)), (1, 1), (-1, -1)] {
            for index in 0..<8 {
                let y = Float(index) * 8 + (index < 4 ? 14 : 18), isLong = index % 2 == 0, wide = SIMD2<Float>(isLong ? 10 : 6, isLong ? 6 : 10)
                let low = Point(x > 0 ? half - wide.x : -half - 0.9, y, z > 0 ? half - wide.y : -half - 0.9)
                let size = Point(wide.x + 0.9, 8, wide.y + 0.9), high = low + size
                if z > 0 { part.face([Point(low.x, low.y, high.z), Point(high.x, low.y, high.z), high, Point(low.x, high.y, high.z)], Tile.quoin.at(isLong ? 0 : 1, 0)) }
                if z < 0 { part.face([Point(high.x, low.y, low.z), low, Point(low.x, high.y, low.z), Point(high.x, high.y, low.z)], Tile.quoin.at(isLong ? 0 : 1, 0)) }
                if x > 0 { part.face([Point(high.x, low.y, high.z), Point(high.x, low.y, low.z), Point(high.x, high.y, low.z), high], Tile.quoin.at(isLong ? 1 : 0, 0)) }
                if x < 0 { part.face([low, Point(low.x, low.y, high.z), Point(low.x, high.y, high.z), Point(low.x, high.y, low.z)], Tile.quoin.at(isLong ? 1 : 0, 0)) }
            }
        }
        return part
    }

    private static func skin(_ side: BlockSide, _ column: Int, _ row: Int) -> Skin {
        if column == 1 {
            switch (side, row) {
            case (.right, 0), (.left, 1), (.back, 1), (.right, 3), (.left, 3): return Tile.slit
            case (.right, 1), (.right, 2), (.left, 2), (.back, 2): return Tile.archWindow
            default: break
            }
        }
        let start = side == .front ? 0 : side == .right ? 1 : side == .back ? 2 : 4, roll = (column * 5 + row * 3 + start) % 7
        return roll < 3 ? Tile.ashlar[0] : roll < 5 ? Tile.ashlar[1] : roll == 5 ? Tile.ashlar[2] : Tile.stoneBrick
    }

    // MARK: Gate

    /// A small house of stone around the door, with an arch of large stones and three steps.
    private static func gate() -> Sculptor {
        var part = Sculptor()
        let front: Float = 35, wide: Float = 13, spring: Float = 25, open: Float = 7, high: Float = 36, steps = 6
        func at(_ x: Float, _ y: Float, _ z: Float = front) -> Point { Point(x, y, z) }
        let grid = at(-16, 48)
        for x in [-wide, open] { part.face([at(x, 0), at(x + wide - open, 0), at(x + wide - open, spring), at(x, spring)], Tile.stoneBrick, grid: grid) }
        func way(_ index: Int) -> SIMD2<Float> { SIMD2(cos(Float(index) / Float(steps) * .pi), sin(Float(index) / Float(steps) * .pi)) }
        func around(_ index: Int, _ radius: Float, _ z: Float = front) -> Point { at(way(index).x * radius, spring + way(index).y * radius, z) }
        /// Where a line from the middle of the arch meets the edge of the front.
        func edge(_ index: Int) -> Point {
            let way = way(index), far = min(abs(way.x) > 1e-4 ? wide / abs(way.x) : .infinity, way.y > 1e-4 ? (high - spring) / way.y : .infinity)
            return at(way.x * far, spring + way.y * far)
        }
        for index in 0..<steps {
            let a = edge(index), b = edge(index + 1), isCorner = (a.y < high - 0.01) != (b.y < high - 0.01)
            part.face([around(index, open), a] + (isCorner ? [at(a.x + b.x > 0 ? wide : -wide, high)] : []) + [b, around(index + 1, open)], Tile.stoneBrick, grid: grid)
            // The stones of the arch stand out a little.
            let low = around(index, open, front + 1), outer = around(index, open + 3.4, front + 1), next = around(index + 1, open, front + 1), nextOuter = around(index + 1, open + 3.4, front + 1), back = Point(0, 0, -1)
            part.face([low, outer, nextOuter, next], Tile.quoin.at(1 + index % 3, 0), along: outer - low)
            part.face([outer, outer + back, nextOuter + back, nextOuter], Tile.quoin.at(1, 0), along: nextOuter - outer)
            part.face([next, next + back * 4, low + back * 4, low], Tile.quoin.at(1, 1), along: back)
        }
        for x in [open, -open] {
            part.face([at(x, 4, front - 3), at(x, 4), at(x, spring), at(x, spring, front - 3)].turnedOver(x > 0), Tile.stoneBrick, grid: at(x, 48))
        }
        // The door itself, with a sill of stone
        for (tile, y) in [(Tile.archTop, Float(16)), (Tile.archBottom, 0)] { part.face([at(-8, y, front - 3), at(8, y, front - 3), at(8, y + 16, front - 3), at(-8, y + 16, front - 3)], tile) }
        for x in [wide, -wide] { part.face([at(x, 0), at(x, 0, half), at(x, high, half), at(x, high)].turnedOver(x < 0), Tile.stoneBrick, grid: Point(x, 48, x > 0 ? front : half)) }
        // Slate that reaches over the walls, with a light edge in front
        let ridge: Float = 47, run: Float = 16, near = front + 2, drop = (ridge - high - 0.8) / wide * run
        part.face([at(-wide, high), at(wide, high), at(0, ridge - 1)], Tile.ashlar[0], grid: grid)
        for side in [Float(1), -1] {
            let low = at(run * side, ridge - drop, near), top = at(0, ridge, near), back = Point(0, 0, half - near), thick = Point(0, -1.6, 0), up = simd_normalize(top - low)
            part.face([low, low + back, top + back, top].turnedOver(side < 0), grid: (side > 0 ? low : low + back) + up * 32) { _, row in Tile.slate(1 + row) }
            part.face([low + thick, low, top, top + thick].turnedOver(side < 0), Tile.cornice, along: up * -side)
            part.face([low + thick, low + thick + back, low + back, low].turnedOver(side < 0), Tile.cornice)
        }
        for step in 0..<3 {
            let y = 4.5 - Float(step) * 1.5, z = front + 1 + Float(step) * 4, x = 10 + Float(step) * 1.5
            part.face([at(-x, 0, z + 4), at(x, 0, z + 4), at(x, y, z + 4), at(-x, y, z + 4)], Tile.stoneCap.at(0, 1))
            part.face([at(-x, y, z + 4), at(x, y, z + 4), at(x, y, z), at(-x, y, z)], Tile.stoneCap)
            for side in [x, -x] { part.face([at(side, 0, z + 4), at(side, 0, z), at(side, y, z), at(side, y, z + 4)].turnedOver(side < 0), Tile.stoneCap.at(0, 1)) }
        }
        return part
    }

    // MARK: Top

    /// Teeth on every corner and two between them, with gaps as wide as the teeth.
    private static func battlements() -> Sculptor {
        var part = Sculptor()
        let low: Float = 88.9, wide: Float = 28, inner: Float = 24, floor: Float = 92, a = low + 8, b = low + 16
        let stone = Tile.quoin, edge = Tile.quoin.at(4, 0), wall = Tile.stoneBrick.at(0, 8), cap = Tile.stoneCap
        for side in [BlockSide.front, .right, .back, .left] {
            let (right, up) = Sculptor.axes(side), out = cross(right, up)
            func at(_ x: Float, _ y: Float, _ far: Float = wide) -> Point { right * x + up * y + out * far }
            /// Pieces that look outward, inward, along the wall and up.
            func outside(_ from: Float, _ to: Float) { part.face([at(from, a), at(to, a), at(to, b), at(from, b)], stone) }
            func inside(_ from: Float, _ to: Float) { part.face([at(to, a, inner), at(from, a, inner), at(from, b, inner), at(to, b, inner)], edge) }
            func end(_ x: Float, looksRight: Bool) { part.face([at(x, a), at(x, a, inner), at(x, b, inner), at(x, b)].turnedOver(!looksRight), edge) }
            func top(_ from: Float, _ to: Float, _ y: Float) { part.face([at(from, y), at(to, y), at(to, y, inner), at(from, y, inner)], cap) }
            part.face([at(-wide, low), at(wide, low), at(wide, a), at(-wide, a)], wall)
            part.face([at(inner, floor, inner), at(-inner, floor, inner), at(-inner, a, inner), at(inner, a, inner)], wall)
            for x in [Float(-12), 4] {
                outside(x, x + 8)
                inside(x, x + 8)
                end(x, looksRight: false)
                end(x + 8, looksRight: true)
                top(x, x + 8, b)
            }
            for x in [Float(-20), -4, 12] { top(x, x + 8, a) }
            // A corner belongs to two sides, and each of them builds what looks its way.
            outside(-wide, -20)
            outside(20, wide)
            inside(-inner, -20)
            inside(20, inner)
            end(-20, looksRight: true)
            end(20, looksRight: false)
            top(-wide, -20, b)
            top(20, inner, b)
        }
        part.face(Sculptor.flat(Point(0, floor, 0), SIMD2(48, 48)), Tile.floor, grid: Point(-24, 0, -24))
        return part
    }

    /// Slate on four posts, five rows of it from the eaves to the tip.
    private static func roof() -> Sculptor {
        var part = Sculptor()
        let eave: Float = 116, reach: Float = 26, rise: Float = 30.4, tip = Point(0, eave + rise, 0)
        for x in [Float(-18), 15] { for z in [Float(-18), 15] { part.box(Point(x, 92, z), Point(3, 25, 3)) { $0 == .top || $0 == .bottom ? nil : Tile.post } } }
        for side in [BlockSide.front, .right, .back, .left] {
            let (right, _) = Sculptor.axes(side), out = cross(right, Point(0, 1, 0))
            let a = right * -reach + out * reach + Point(0, eave, 0), b = right * reach + out * reach + Point(0, eave, 0), up = simd_normalize(tip - (a + b) / 2)
            part.face([a, b, tip], grid: tip + up * 8 - right * 32) { column, row in row == 2 ? Tile.slate(2) : (column + row) % 2 == 0 ? Tile.slate(1) : Tile.oldSlate }
            part.face([b - Point(0, 2, 0), a - Point(0, 2, 0), Point(0, eave - 2, 0)], Tile.darkPlanks, grid: a, along: right)
            part.face([a - Point(0, 2, 0), b - Point(0, 2, 0), b, a], Tile.plankEdge.at(0, 1))
            // A beam between the posts
            let beam = out * 17 + Point(0, 110, 0)
            part.face([beam - right * 15, beam + right * 15, beam + right * 15 + Point(0, 4, 0), beam - right * 15 + Point(0, 4, 0)], Tile.planks)
        }
        part.box(Point(-1, eave + rise - 3, -1), Point(2, 18, 2)) { $0 == .bottom ? nil : Tile.post }
        part.box(Point(-1.5, eave + rise + 15, -1.5), Point(3, 3, 3)) { _ in Tile.gold.at(3, 3) }
        return part
    }

    /// Hangs from the pole on top of the roof, in four parts that hold on to each other.
    private static func flag() -> [Thing.Part] {
        (0..<4).map { index in
            var part = Sculptor()
            let wide: Float = 4, x = Float(index) * wide + 1, low = Point(x, 147.4, 0), across = Point(wide, 0, 0), high = Point(0, 13, 0)
            part.face([low, low + across, low + across + high, low + high], Tile.flag.at(index * 4, 0))
            return .init("Flag \(index + 1)", part, hinge: Point(x, 154, 0), follows: index > 0 ? "Flag \(index)" : nil)
        }
    }

    private static func banner() -> Sculptor {
        var part = Sculptor()
        for (tile, y) in [(Tile.bannerTop, Float(66)), (Tile.bannerBottom, 50)] {
            part.face([Point(-8, y, half + 1.6), Point(8, y, half + 1.6), Point(8, y + 16, half + 1.6), Point(-8, y + 16, half + 1.6)], tile)
        }
        return part
    }

    // MARK: Turret

    /// Eight sided, with its own pointed roof. It leans against a corner of the tower.
    private static func turret() -> Sculptor {
        var part = Sculptor()
        let sides = 8, reach: Float = 12
        func ring(_ radius: Float, _ y: Float) -> [Point] { Sculptor.ring(sides, radius, y: y, turn: 0.5) }
        let rings = [ring(16, 0), ring(reach, 14), ring(reach, 30), ring(reach, 46), ring(reach, 62)]
        for (level, (low, high)) in zip(rings, rings.dropFirst()).enumerated() {
            part.band(low, high) { side in
                level == 0 ? Tile.mossyBrick.at(side % 2 * 6, 0) : (side + level) % 5 == 0 ? Tile.ashlar[2].at(side % 2 * 7, 0) : Tile.ashlar[0].at(side % 2 * 7, 0)
            }
        }
        part.band(ring(reach, 62), ring(reach + 2.5, 65.5)) { _ in Tile.cornice.at(2, 9) }
        part.band(ring(reach + 2.5, 65.5), ring(reach + 2.5, 69)) { _ in Tile.cornice.at(1, 0) }
        // Narrow windows follow the stairs inside.
        for (side, y) in [(7, Float(20)), (0, 32), (1, 44), (3, 30)] {
            let a = rings[1][side], b = rings[1][(side + 1) % sides], along = simd_normalize((b - a) * Point(1, 0, 1)), out = cross(along, Point(0, 1, 0))
            let middle = (a + b) / 2 * Point(1, 0, 1) + out * 0.5 + Point(0, y, 0)
            part.face([middle - along * 3, middle + along * 3, middle + along * 3 + Point(0, 10, 0), middle - along * 3 + Point(0, 10, 0)], Tile.archWindow.at(5, 3))
        }
        // Four rows of slate
        let eave = ring(reach + 5, 68), tip = Point(0, 68 + 27.8, 0)
        for side in 0..<sides {
            let a = eave[side], b = eave[(side + 1) % sides]
            part.face([a, b, tip], grid: tip - simd_normalize(b - a) * 8) { _, row in row == 1 ? Tile.slate(2) : side % 2 == 0 ? Tile.slate(1) : Tile.oldSlate }
            part.face([b, a, Point(0, 67, 0)], Tile.darkPlanks)
        }
        part.box(Point(-1, 94, -1), Point(2, 7, 2)) { $0 == .bottom ? nil : Tile.gold.at(3, 3) }
        return part
    }

    /// Up the left wall and around the corner to the back, seen from its foot.
    private static func ivy() -> Sculptor {
        var part = Sculptor()
        for (index, height) in [Float(20), 34, 58, 44, 26, 14].enumerated() {
            let z = Float(index) * 7 - 14, x: Float = -1.2 - Float(index % 2) * 0.5
            part.face([Point(x, 12, z), Point(x, 12, z + 7), Point(x, 12 + height, z + 7), Point(x, 12 + height, z)], Tile.ivy, grid: Point(x, 12, -14))
        }
        for (index, height) in [Float(38), 26, 12].enumerated() {
            let x = Float(index) * 7, z: Float = -15.2 - Float(index % 2) * 0.5
            part.face([Point(x + 7, 12, z), Point(x, 12, z), Point(x, 12 + height, z), Point(x + 7, 12 + height, z)], Tile.ivy, grid: Point(0, 12, z))
        }
        return part
    }

    // MARK: Camp

    /// Striped cloth over a pole, open toward the fire, with a bed of straw inside.
    private static func tent() -> Sculptor {
        var part = Sculptor()
        let wide: Float = 13, high: Float = 18, long: Float = 13
        for side in [Float(1), -1] {
            let low = [Point(wide * side, 0, long), Point(wide * side, 0, -long)], ridge = [Point(0, high, -long), Point(0, high, long)]
            part.face((low + ridge).turnedOver(side < 0), Tile.awning, grid: Point(0, high, long * side))
            // A flap that is folded back
            part.face([Point(wide * side, 0, long), Point(1.2 * side, high - 1.6, long), Point((wide + 1) * side * 0.72, 0, long + 5)].turnedOver(side < 0), Tile.awning)
        }
        part.face([Point(wide, 0, -long), Point(-wide, 0, -long), Point(0, high, -long)], Tile.awning, grid: Point(16, high, -long))
        for z in [long, -long] { part.box(Point(-1, 0, z - (z > 0 ? 1 : 0)), Point(2, high + 4, 1)) { $0 == .bottom ? nil : Tile.post } }
        part.box(Point(-6, 0, -11), Point(12, 2.5, 20).rounded(.down)) { $0 == .bottom ? nil : Tile.straw }
        return part
    }

    /// A stuffed sack on a post, with a helmet, a shield and a sword of wood.
    private static func dummy() -> Sculptor {
        var part = Sculptor()
        let sack = Tile.path(1, 1), sides = 8
        func ring(_ radius: Float, _ y: Float) -> [Point] { Sculptor.ring(sides, radius, y: y, turn: 0.5) }
        part.box(Point(-7, 0, -1), Point(14, 2, 2)) { $0 == .bottom ? nil : Tile.board }
        for z in [Float(-7), 1] { part.box(Point(-1, 0, z), Point(2, 2, 6)) { $0 == .bottom ? nil : Tile.board } }
        part.box(Point(-1, 2, -1), Point(2, 8, 2)) { $0 == .bottom || $0 == .top ? nil : Tile.post }
        // Straw looks out of the sack, and a belt holds it together.
        let body = [ring(4.4, 9), ring(5.9, 14), ring(6.1, 16), ring(5.6, 21), ring(3, 25)]
        for (level, (low, high)) in zip(body, body.dropFirst()).enumerated() { part.band(low, high) { level == 1 ? Tile.leather : sack.at($0 * 3 % 11, level) } }
        part.band(ring(5, 7), ring(3.6, 9.4)) { Tile.straw.at($0 * 3 % 11, 5) }
        part.box(Point(-13, 20, -1), Point(26, 2, 2)) { side in side == .left || side == .right ? Tile.logEnd.at(6, 6) : Tile.board }
        // The head under its helmet
        part.box(Point(-3, 25, -3), Point(6, 6, 6)) { $0 == .bottom || $0 == .top ? nil : sack.at(4, 6) }
        let brim = ring(5, 30), crown = ring(4.2, 33.5)
        part.band(brim, crown) { _ in Tile.iron.at(3, 2) }
        part.tip(crown, Point(0, 37, 0), Tile.iron)
        part.box(Point(-0.5, 27, 3.6), Point(1, 5, 1)) { _ in Tile.iron.at(3, 3) }
        // The shield on one arm
        let shield = Point(10, 19, 3.4), front = Sculptor.upright(8, 7.5, at: shield), back = front.map { $0 - Point(0, 0, 1.4) }
        part.face(front, Tile.barrelTop)
        part.face(back.reversed(), Tile.barrelTop)
        for index in 0..<8 { part.face([front[index], back[index], back[(index + 1) % 8], front[(index + 1) % 8]], Tile.iron.at(3, 3)) }
        part.box(shield + Point(-1.5, -1.5, 0), Point(3, 3, 1.4)) { $0 == .back ? nil : Tile.iron.at(3, 3) }
        // The sword on the other one
        part.box(Point(-12, 17, 1), Point(2, 5, 1)) { _ in Tile.leather }
        part.box(Point(-14, 22, 0.5), Point(6, 1, 2)) { _ in Tile.board }
        part.box(Point(-12, 23, 1), Point(2, 13, 1)) { $0 == .bottom ? nil : Tile.floor.at(5, 2) }
        return part
    }
}
