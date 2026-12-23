import Foundation
import simd
@testable import Tile3D

/// A beach in a piece of sea, with palms that sway, a hammock between them, a treasure in the sand and a boat at a jetty.
enum Island {
    typealias Point = SIMD3<Float>

    /// Outlines from above. The water starts where the slope of the beach meets it.
    private static let sea = Land.softOutline(SIMD2(86, 78), step: 15, uneven: 0.022, salt: 31)
    private static let beach = Land.softOutline(SIMD2(56, 47), at: SIMD2(-7, -8), step: 13, uneven: 0.06, salt: 12)
    private static let hill = Land.softOutline(SIMD2(29, 17), at: SIMD2(-19, -20), step: 12, uneven: 0.05, salt: 9)
    private static let sand: Float = 5, grass: Float = 12, floor: Float = -34

    static func project() -> Project {
        let left = Point(-38, grass - 1, -17), right = Point(0, grass - 1, -23)
        var project = Scene.project("island", [
            Thing("Island", around: Point(-7, 0, -8), [.init("Plants", plants()), .init("Grass", meadow()), .init("Sand", dunes())]),
            Thing("Palm", at: left, palm(lean: SIMD2(-13, 5), height: 54, salt: 1)),
            Thing("Palm 2", at: right, palm(lean: SIMD2(12, -5), height: 44, salt: 2)),
            Thing("Hammock", at: (left + right) / 2, hammock(from: (left - right) / 2, to: (right - left) / 2)),
            Thing("Chest", at: Point(6, sand, 8), chest()),
            Thing("Shovel", at: Point(-32, sand, 7), shovel()),
            Thing("Starfish", at: Point(-5, sand, 17), Self.flat(Tile.shells, SIMD2(8, 9))),
            Thing("Shells", at: Point(-18, sand, 3), shells()),
            Thing("Crab", at: Point(-19, sand, 16), crab()),
            Thing("Barrel", at: Point(21, sand - 0.5, -9), Piece.barrel()),
            Thing("Jetty", at: Point(54, 0, 9), jetty()),
            Thing("Boat", at: Point(50, 0, 36), boat()),
            Thing("Buoy", at: Point(-8, 0, 60), buoy()),
            Thing("Rocks", at: Point(-55, -3, 40), rocks(false)),
            Thing("Rocks 2", at: Point(50, -3, -40), rocks(true)),
            Thing("Sea", around: Point(0, floor, 0), [
                .init("Water", water()), .init("Foam", foam(), hinge: Point(-7, 0, -8)), .init("Edge", edge()), .init("Weed", weed()),
                .init("Fish", fish(289, isSmall: false)), .init("Fish 2", fish(318, isSmall: true)), .init("Fish 3", fish(136, isSmall: false)), .init("Fish 4", fish(110, isSmall: true))
            ])
        ])
        for index in project.objects.indices {
            switch project.objects[index].name {
            case "Palm", "Palm 2":
                let late: Float = project.objects[index].name == "Palm" ? 0 : 1.3
                project.objects[index].addLoop("Sway", in: "island") { part, angle in
                    switch part {
                    case "Trunk": Pose(rotation: simd_quatf(angle: 0.018 * sin(angle - late), axis: Point(0, 0, -1)))
                    case "Leaves": lean(0.05 * sin(angle - late - 0.7), 0.035 * cos(angle - late))
                    default: lean(0.075 * sin(angle - late - 1.2), 0.05 * cos(angle - late - 0.5))
                    }
                }
            case "Boat":
                project.objects[index].addLoop("Rock", in: "island") { _, angle in lean(0.03 * sin(angle), 0.07 * cos(angle), up: 0.5 * sin(angle + 0.6)) }
            case "Crab":
                // Sideways, of course
                project.objects[index].addLoop("Walk", in: "island", every: 4) { _, angle in
                    Pose(translation: Point(4 * sin(angle), 0.6 * abs(sin(angle * 6)), 0) * Sculptor.pixel, rotation: simd_quatf(angle: 0.08 * sin(angle * 6), axis: Point(0, 0, 1)))
                }
            case "Buoy":
                project.objects[index].addLoop("Bob", in: "island", frames: 72, every: 6) { _, angle in lean(0.12 * sin(angle), 0.09 * cos(angle), up: 0.7 * sin(angle + 1)) }
            case "Sea":
                project.objects[index].addLoop("Waves", in: "island") { part, angle in
                    switch part {
                    case "Foam": Pose(scale: Point(1 + 0.016 * sin(angle), 1, 1 + 0.016 * sin(angle)))
                    case "Fish", "Fish 3": Pose(translation: Point(0, 1.2 * sin(angle), 0) * Sculptor.pixel)
                    case "Fish 2", "Fish 4": Pose(translation: Point(0, 1.4 * cos(angle), 0) * Sculptor.pixel)
                    default: nil
                    }
                }
            default: break
            }
        }
        return project
    }

    private static func lean(_ side: Float, _ front: Float, up: Float = 0) -> Pose {
        Pose(translation: Point(0, up, 0) * Sculptor.pixel, rotation: simd_quatf(angle: side, axis: Point(0, 0, 1)) * simd_quatf(angle: front, axis: Point(1, 0, 0)))
    }

    // MARK: Sea

    /// Three calm surfaces on top of each other that get lighter toward the beach.
    private static func water() -> Sculptor {
        var part = Sculptor()
        part.ground(sea, y: 0) { column, row in Dice.at(Point(Float(column), 3, Float(row)), 0...9, salt: 5) < 8 ? Tile.calmWater : Tile.water }
        part.ground(beach.moved(out: 12), y: 0.3) { _, _ in Tile.shallow }
        part.ground(beach.moved(out: 5.5), y: 0.6) { _, _ in Tile.shore }
        return part
    }

    /// Where the water meets sand and stone, with parts of a second wave farther out.
    private static func foam() -> Sculptor {
        var part = Sculptor(), dice = Dice(77)
        /// Four pixels wide, or two for a broken line. The solid side points inward.
        func strip(_ outline: [SIMD2<Float>], wide: Float, line: Int, share: Int) {
            let inner = outline.at(0.9), outer = outline.moved(out: wide).at(0.9)
            for side in outline.indices where dice.roll(1...10) <= share {
                let next = (side + 1) % outline.count
                part.face([outer[side], outer[next], inner[next], inner[side]], Tile.foam.at(dice.roll(0...2), dice.roll(0...3) * 4 + line), along: inner[next] - inner[side])
            }
        }
        strip(beach.moved(out: -2.4), wide: 4, line: 0, share: 10)
        strip(beach.moved(out: 7), wide: 1.9, line: 2, share: 5)
        for (middle, radius) in [(SIMD2<Float>(-55, 40), SIMD2<Float>(11, 9.6)), (SIMD2(-42, 49), SIMD2(5, 4.6)), (SIMD2(50, -40), SIMD2(12.6, 11)), (SIMD2(36, -49), SIMD2(6.4, 5.8))] {
            strip(Land.softOutline(radius, at: middle, step: 9, uneven: 0.02, salt: 4), wide: 3.9, line: 0, share: 10)
        }
        return part
    }

    /// The cut through the water down to the sea floor, and the rock below it.
    private static func edge() -> Sculptor {
        var part = Sculptor(), dice = Dice(19)
        for (tile, from, to) in [(Tile.seaTop, Float(0), Float(-14)), (Tile.seaMiddle.at(0, 4), -14, -26)] {
            part.band(sea.at(to), sea.at(from)) { _ in tile.at(dice.roll(0...1), tile.dy) }
        }
        let high = sea.at(-26), low = sea.at(floor)
        for side in sea.indices {
            // The floor starts at another place of its tile on every side, so that its waves have no rhythm.
            let next = (side + 1) % sea.count, along = simd_normalize(high[next] - high[side])
            part.face([low[side], low[next], high[next], high[side]], Tile.seaFloor, grid: high[side] - along * Float(dice.roll(0...15)))
        }
        // Stones of different sizes look out of the sand.
        let stones: [(angle: Float, y: Float, long: Float, tall: Float)] = [
            (236, -31, 3, 2), (262, -32, 2, 2), (281, -30, 4, 3), (293, -32.5, 2, 1), (315, -31, 3, 2), (322, -30, 2, 2), (347, -31.5, 4, 2), (12, -30.5, 3, 2),
            (41, -32, 2, 2), (77, -31, 4, 3), (93, -30, 2, 2), (128, -31.5, 3, 2), (141, -32, 2, 1), (169, -30.5, 4, 2), (206, -31, 3, 3)
        ]
        for (angle, y, long, tall) in stones {
            let (middle, along) = window(angle), place = middle + Point(0, y, 0)
            part.timber(from: place - along * long / 2, to: place + along * long / 2, wide: 1.4, thick: tall, Tile.boulder.at(Int(long), Int(tall) * 3), end: Tile.boulder, without: [.back])
        }
        let steps: [Underside.Step] = [(0.93, 0.24, 0.3), (0.81, 0.46, 0.8), (0.66, 0.62, 1), (0.5, 0.72, 1), (0.34, 0.78, 0.7), (0.17, 0.82, 0.4)]
        Underside(outline: sea, salt: 6, top: floor, depth: 44, steps: steps, reachOfRocks: 0.75).build(in: &part, below: sea.at(floor)) { level, side in
            level == 0 || level == 1 && side % 3 != 0 ? Tile.wetSand : level < 4 ? Tile.boulder : Tile.boulderShade
        }
        return part
    }

    /// The side of the sea at an angle in degrees, for things that hang in front of it.
    private static func window(_ angle: Float) -> (middle: Point, along: Point) {
        let side = Int((angle / 360 * Float(sea.count)).rounded(.down)) % sea.count, a = sea.at(0)[side], b = sea.at(0)[(side + 1) % sea.count], along = simd_normalize(b - a)
        return ((a + b) / 2 + cross(along, Point(0, 1, 0)) * 0.7, along)
    }

    /// Groups of one to three strands that all have their own height.
    private static func weed() -> Sculptor {
        var part = Sculptor()
        let places: [(angle: Float, y: Float, heights: [Float])] = [
            (240, -31, [11, 15]), (272, -30, [9, 16, 12]), (302, -31, [21]), (311, -30, [12, 7]), (337, -31, [7, 13, 16]), (5, -30, [14]),
            (62, -31, [10, 15]), (98, -30, [16, 9]), (121, -31, [8, 12, 15]), (146, -31, [20]), (178, -30, [12, 16]), (208, -31, [9])
        ]
        for (angle, y, heights) in places {
            let (middle, along) = window(angle), up = Point(0, 1, 0)
            for (index, height) in heights.enumerated() {
                // Every strand is four pixels wide. A tall one goes on with the upper part of the picture.
                let left = middle + along * (Float(index) * 4.6 - Float(heights.count) * 2.3) + up * y, dx = height > 16 ? 1 : 1 + (index + heights.count) % 3 * 4
                for from in stride(from: Float(0), to: height, by: 16) {
                    let to = min(from + 16, height), low = left + up * from, high = left + up * to
                    part.face([low, low + along * 4, high + along * 4, high], Tile.weed.at(dx, from > 0 ? 14 - Int(to - from) : 16 - Int(to - from)))
                }
            }
        }
        return part
    }

    /// One of two kinds of fish in the middle of the water.
    private static func fish(_ angle: Float, isSmall: Bool) -> Sculptor {
        var part = Sculptor()
        let (middle, along) = window(angle), low = middle + Point(0, isSmall ? -13 : -20, 0), up = Point(0, isSmall ? 7 : 8, 0)
        part.face([low - along * 7, low + along * 7, low + along * 7 + up, low - along * 7 + up], isSmall ? Tile.fish.at(2, 9) : Tile.fish)
        return part
    }

    // MARK: Land

    /// Rises gently out of the water, dark where it is wet, to a flat part.
    private static func dunes() -> Sculptor {
        var part = Sculptor()
        let under = beach.moved(out: 4).at(-1.5), wet = beach.moved(out: -5).at(2.3), dry = beach.moved(out: -14)
        part.grownBand(under, wet, Tile.wetSand)
        part.grownBand(wet, dry.at(sand), Tile.calmSand)
        part.ground(dry, y: sand) { column, row in Dice.at(Point(Float(column), 4, Float(row)), 0...9, salt: 2) < 6 ? Tile.calmSand : Tile.sandTop }
        return part
    }

    private static func meadow() -> Sculptor {
        var part = Sculptor(), dice = Dice(3)
        part.band(hill.moved(out: 1.6).at(sand - 0.5), hill.at(grass)) { _ in Tile.grassSide.at(dice.roll(0...3), 0) }
        part.ground(hill, y: grass) { column, row in Dice.at(Point(Float(column), 7, Float(row)), 0...9, salt: 1) < 6 ? Tile.calmGrass : Tile.grassTop }
        return part
    }

    private static func plants() -> Sculptor {
        var part = Sculptor()
        for (x, z, skin) in [(Float(-28), Float(-11), Tile.fern), (-8, -31, Tile.fern), (-38, -26, Tile.grass), (2, -13, Tile.blueFlowers), (-22, -30, Tile.tulip)] { part.plant(Point(x, grass, z), skin, turned: x < -20) }
        for (x, z) in [(Float(-47), Float(-12)), (18, -24)] { part.plant(Point(x, sand - 0.5, z), Tile.grass) }
        return part
    }

    // MARK: Palms

    /// A trunk in rings that bends to one side, and two layers of leaves that move on their own.
    private static func palm(lean: SIMD2<Float>, height: Float, salt: UInt64) -> [Thing.Part] {
        var trunk = Sculptor()
        let count = Int((height / 10.4).rounded()), sides = 6
        func middle(_ t: Float) -> Point { Point(lean.x * t * t, height * t, lean.y * t * t) }
        for index in 0..<count {
            // Every ring sits in the one below it.
            let from = Float(index) / Float(count), to = Float(index + 1) / Float(count), wide = 4.5 - from * 1.6, foot: Float = index == 0 ? 1.5 : 0
            let low = Sculptor.ring(sides, wide + foot, y: 0, at: middle(from)), high = Sculptor.ring(sides, wide - 0.9, y: 0.4, at: middle(to))
            trunk.band(low, high) { Tile.palmBark.at($0 * 5 % 11, 0) }
        }
        let top = middle(1)
        for turn in [Float(0.5), 2.7, 4.6] {
            trunk.box(top + Point(cos(turn) * 4 - 2.5, -5.5, sin(turn) * 4 - 2.5), Point(5, 5, 5)) { _ in Tile.rope.at(0, 2) }
        }
        return [
            .init("Trunk", trunk, hinge: .zero),
            .init("Leaves", leaves(6, bend: [0.28, -0.16, -0.62, -1.05], salt: salt).moved(top), hinge: top, follows: "Trunk"),
            .init("Young Leaves", leaves(4, bend: [0.98, 0.52, 0.02, -0.5], salt: salt + 4).moved(top), hinge: top, follows: "Trunk")
        ]
    }

    /// Leaves around the origin. Each one bends down in steps, and its halves hang down on both sides of the rib.
    private static func leaves(_ count: Int, bend: [Float], salt: UInt64) -> Sculptor {
        var part = Sculptor(), dice = Dice(salt &* 13 &+ 5)
        for index in 0..<count {
            let turn = (Float(index) + Float(dice.roll(-18...18)) / 100) / Float(count) * 2 * .pi + Float(salt), lift = Float(dice.roll(-12...12)) / 100
            let out = Point(cos(turn), 0, sin(turn)), side = Point(-out.z, 0, out.x)
            var rib = out * 1.5
            for (step, angle) in bend.enumerated() {
                let way = (out * cos(angle + lift) + Point(0, sin(angle + lift), 0)) * 8, up = simd_normalize(cross(side, way))
                for half in [Float(1), -1] {
                    let edge = (side * half * cos(0.45) - up * sin(0.45)) * 8, corners = [rib, rib + edge, rib + edge + way, rib + way]
                    part.face(half > 0 ? corners : [corners[1], corners[0], corners[3], corners[2]], (step < 2 ? Tile.frond : Tile.frondTip).at(half > 0 ? 8 : 0, step % 2 == 0 ? 8 : 0), along: edge * half)
                }
                rib += way
            }
        }
        return part
    }

    // MARK: On the beach

    /// Striped cloth that hangs through, on ropes around two trunks.
    private static func hammock(from a: Point, to b: Point) -> Sculptor {
        var part = Sculptor()
        let along = simd_normalize(b - a), side = Point(-along.z, 0, along.x)
        func place(_ t: Float) -> Point { a + (b - a) * t + Point(0, 17 - 30 * t * (1 - t), 0) }
        let steps = (0...4).map { 0.18 + Float($0) * 0.16 }
        for (from, to) in zip(steps, steps.dropFirst()) {
            let p = place(from), q = place(to), up = simd_normalize(cross(side, q - p)) * (dot(cross(side, q - p), Point(0, 1, 0)) < 0 ? -1 : 1)
            // The middle, and a border on both sides that stands up
            for (low, high, dx) in [(side * -4, side * 4, 4), (side * 4, side * 6.6 + up * 3, 12), (side * -6.6 + up * 3, side * -4, 0)] {
                let corners = [p + low, p + high, q + high, q + low]
                part.face(corners.turnedOver(Sculptor.normal(corners).y < 0), Tile.awning.at(dx, 5), along: high - low)
            }
        }
        for (end, near, trunk) in [(steps[0], steps[1], Float(0.05)), (steps[4], steps[3], 0.95)] {
            for turn in [Float(-6), -2, 2, 6] { part.rope([place(trunk) + Point(0, 2, 0), place(end) + side * turn + (place(end) - place(near)) * 0.02 + Point(0, max(abs(turn) - 4, 0), 0)], wide: 1) }
        }
        return part
    }

    /// It sank into the sand on one side. The lid is open.
    private static func chest() -> [Thing.Part] {
        let chest = Piece.chest(), hinge = Point(0, 9, -6), down = Point(0, -2.5, 0)
        let turn = simd_quatf(angle: 0.12, axis: Point(1, 0, 0)) * simd_quatf(angle: -0.2, axis: Point(0, 0, 1)) * simd_quatf(angle: 0.35, axis: Point(0, 1, 0))
        func sunken(_ part: Sculptor) -> Sculptor { part.rotated(turn).moved(down) }
        let lid = chest.lid.moved(-hinge).rotated(simd_quatf(angle: -1.75, axis: Point(1, 0, 0))).moved(hinge)
        var heap = Sculptor()
        heap.add(mound(SIMD2(10, 8), height: 5, salt: 5), at: Point(9, -0.4, 4))
        heap.add(mound(SIMD2(8, 7), height: 3.4, salt: 6), at: Point(-8, -0.4, -5))
        return [.init("Chest", sunken(chest.body)), .init("Lid", sunken(lid), hinge: turn.act(hinge) + down), .init("Sand", heap)]
    }

    /// A low heap of sand.
    private static func mound(_ radius: SIMD2<Float>, height: Float, salt: UInt64) -> Sculptor {
        var part = Sculptor(), dice = Dice(salt)
        let turn = Float(dice.roll(0...99)) / 100, foot = Sculptor.ring(8, radius, y: 0, turn: turn), shoulder = Sculptor.ring(8, radius * 0.52, y: height * 0.8, turn: turn)
        part.grownBand(foot, shoulder, Tile.calmSand)
        part.tip(shoulder, Point(1, height, 0), Tile.calmSand)
        return part
    }

    /// Stands in the hole that it dug.
    private static func shovel() -> Sculptor {
        var part = mound(SIMD2(8, 6.8), height: 4.4, salt: 8).moved(Point(0, -0.4, 0))
        let foot = Point(0, 2, 0), way = simd_normalize(Point(-0.3, 1, -0.12)), grip = foot + way * 24, side = simd_normalize(cross(way, Point(0.3, 0, 1)))
        part.timber(from: foot + way * 5, to: grip, wide: 2, thick: 2, up: Point(0, 0, 1), without: [.left, .right])
        part.timber(from: grip - side * 3.5, to: grip + side * 3.5, wide: 2, thick: 2)
        part.timber(from: foot - way * 1, to: foot + way * 7, wide: 7, thick: 1, up: cross(side, way), Tile.iron.at(4, 4), end: Tile.iron.at(4, 4), without: [.left])
        return part
    }

    /// A picture that lies on the sand.
    private static func flat(_ skin: Skin, _ size: SIMD2<Float>, at place: Point = .zero) -> Sculptor {
        var part = Sculptor()
        part.face(Sculptor.flat(place + Point(0, 0.3, 0), size), skin)
        return part
    }

    private static func crab() -> Sculptor {
        var part = Sculptor()
        let shell = Tile.rope.at(11, 2), leg = Tile.rope.at(12, 5)
        part.box(Point(-3, 1.5, -2), Point(6, 3, 4)) { $0 == .bottom ? nil : shell }
        for side in [Float(1), -1] {
            for z in [Float(-1.5), 0.5] { part.box(Point(side > 0 ? 3 : -5, 0, z), Point(2, 2, 1)) { $0 == .bottom ? nil : leg } }
            part.box(Point(side > 0 ? 3 : -5, 2.5, 2), Point(2, 3, 2)) { _ in shell }
            part.box(Point(side > 0 ? 1 : -2, 4.5, 1), Point(1, 2, 1)) { $0 == .bottom ? nil : $0 == .top ? Tile.seaBottom.at(0, 14) : Tile.snowTop }
        }
        return part
    }

    private static func shells() -> Sculptor {
        var part = flat(Tile.shells.at(8, 0), SIMD2(6, 7))
        part.add(flat(Tile.shells.at(8, 8), SIMD2(6, 6)), at: Point(9, 0, 3))
        part.add(flat(Tile.shells.at(0, 11), SIMD2(8, 5)), at: Point(-3, 0, 6))
        return part
    }

    // MARK: On the water

    /// Planks of different length on posts, from the sand to deep water, with the rope for the boat.
    private static func jetty() -> Sculptor {
        var part = Sculptor(), dice = Dice(21)
        for index in 0..<11 {
            let x = Float(index) * 4.5 - 25, low = Float(dice.roll(-8 ... -7)), high = Float(dice.roll(7...8))
            part.timber(from: Point(x, 6, low), to: Point(x, 6, high), wide: 4, thick: 1.6, Tile.planks.at(0, dice.roll(0...3) * 4), without: [.bottom])
        }
        for z in [Float(-6), 6] { part.timber(from: Point(-22, 4, z), to: Point(22, 4, z), wide: 2, thick: 2.4, without: [.top, .bottom]) }
        for x in [Float(-10), 7, 20] {
            for z in [Float(-10.5), 7.5] { part.box(Point(x, -3, z), Point(3, 15, 3)) { $0 == .bottom ? nil : $0 == .top ? Tile.logEnd.at(6, 6) : Tile.post } }
        }
        part.rope([Point(8.5, 9, 10.5), Point(10.4, 6.4, 15.5), Point(12.4, 6.2, 20.5), Point(14.5, 9.4, 25.6)], wide: 1)
        return part
    }

    /// The bow points along x. Its floor lies above the water, so that none of it can be seen inside.
    private static func boat() -> Sculptor {
        var part = Sculptor()
        let stations: [(x: Float, top: Float, wide: Float, low: Float, narrow: Float)] = [
            (-17, 8.4, 5.4, -2, 3.6), (-8, 7.4, 7.1, -2.4, 4.8), (2, 7.2, 7.3, -2.4, 5), (11, 8, 5.4, -2, 3.4), (17, 9.2, 2.6, -1, 1.4), (20, 10.4, 0.4, 1, 0.3)
        ]
        for side in [Float(1), -1] {
            for (a, b) in zip(stations, stations.dropFirst()) {
                func at(_ station: (x: Float, top: Float, wide: Float, low: Float, narrow: Float), _ share: Float, _ inset: Float = 0) -> Point {
                    Point(station.x, station.low + (station.top - station.low) * share, (station.narrow + (station.wide - station.narrow) * share - inset) * side)
                }
                let way = at(b, 1) - at(a, 1)
                part.face([at(a, 0), at(b, 0), at(b, 1), at(a, 1)].turnedOver(side < 0), Tile.planks.at(0, 5), along: way * side)
                part.face([at(b, 0.45, 0.8), at(a, 0.45, 0.8), at(a, 1, 1), at(b, 1, 1)].turnedOver(side < 0), Tile.darkPlanks, along: -way * side)
                // The rail
                part.face([at(a, 1) + Point(0, 0.8, 0.5 * side), at(b, 1) + Point(0, 0.8, 0.5 * side), at(b, 1, 1.4) + Point(0, 0.8, 0), at(a, 1, 1.4) + Point(0, 0.8, 0)].turnedOver(side < 0), Tile.plankEdge, along: way * side)
                part.face([at(a, 1) + Point(0, -0.4, 0.5 * side), at(b, 1) + Point(0, -0.4, 0.5 * side), at(b, 1) + Point(0, 0.8, 0.5 * side), at(a, 1) + Point(0, 0.8, 0.5 * side)].turnedOver(side < 0), Tile.plankEdge.at(0, 1), along: way * side)
            }
        }
        // The stern, the bottom and the floor
        let stern = stations[0]
        part.face([Point(stern.x, stern.low, -stern.narrow), Point(stern.x, stern.low, stern.narrow), Point(stern.x, stern.top + 0.8, stern.wide), Point(stern.x, stern.top + 0.8, -stern.wide)], Tile.planks.at(0, 5))
        part.face([Point(stern.x + 1, 2, stern.narrow), Point(stern.x + 1, 2, -stern.narrow), Point(stern.x + 1, stern.top + 0.8, -stern.wide), Point(stern.x + 1, stern.top + 0.8, stern.wide)], Tile.darkPlanks)
        part.face([Point(stern.x, stern.top + 0.8, stern.wide), Point(stern.x + 1, stern.top + 0.8, stern.wide), Point(stern.x + 1, stern.top + 0.8, -stern.wide), Point(stern.x, stern.top + 0.8, -stern.wide)], Tile.plankEdge, along: Point(0, 0, 1))
        for (a, b) in zip(stations, stations.dropFirst()) {
            part.face([Point(a.x, a.low, -a.narrow), Point(b.x, b.low, -b.narrow), Point(b.x, b.low, b.narrow), Point(a.x, a.low, a.narrow)], Tile.darkPlanks, along: Point(1, 0, 0))
        }
        part.ground(stations.dropLast().map { SIMD2($0.x, $0.narrow + 0.8) } + stations.dropLast().reversed().map { SIMD2($0.x, -$0.narrow - 0.8) }, y: 2.4) { _, _ in Tile.darkPlanks }
        for x in [Float(-9), 3] { part.timber(from: Point(x, 6, -6.4), to: Point(x, 6, 6.4), wide: 4, thick: 1, without: [.left, .right]) }
        // Oars that lie on a seat and on the stern
        for z in [Float(-2.8), 2.6] {
            let end = Point(8, 6.5, z * 0.5), rail = Point(-17.5, 10.2, z), blade = Point(-26, 11.4, z * 1.2)
            part.timber(from: rail, to: end, wide: 1, thick: 1, Tile.planks.at(0, 2), without: [.bottom])
            part.timber(from: blade, to: rail, wide: 3.6, thick: 1, Tile.plankEdge)
        }
        return part
    }

    /// Red and white, with a small light.
    private static func buoy() -> Sculptor {
        var part = Sculptor()
        let rings = [(Float(4.4), Float(-3)), (4.9, 0), (4.9, 4), (4.2, 7), (1.9, 12)].map { Sculptor.ring(6, $0, y: $1) }
        for (level, (low, high)) in zip(rings, rings.dropFirst()).enumerated() { part.band(low, high) { _ in level == 2 ? Tile.snowTop : Tile.rope.at(11, 2) } }
        part.box(Point(-2, 12, -2), Point(4, 4, 4)) { $0 == .bottom ? nil : $0 == .top ? Tile.iron.at(5, 5) : Tile.glow }
        return part
    }

    /// A large rock with a small one next to it.
    private static func rocks(_ isBehind: Bool) -> Sculptor {
        var part = isBehind ? Piece.rock(1.55, 1.35, height: 17, salt: 8) : Piece.rock(1.35, 1.15, height: 15, salt: 6)
        part.add(isBehind ? Piece.rock(0.78, 0.7, height: 9, salt: 2) : Piece.rock(0.6, 0.55, height: 7, salt: 3), at: isBehind ? Point(-14, 0, -9) : Point(13, 0, 9))
        return part
    }
}
