import simd
@testable import Tile3D

/// Trees, bushes, stones and whatever else grows or lies around. Everything stands on the ground at the origin.
extension Piece {
    /// What leaves look like in the shade, on the side and in the sun. Every tone has a tile with small groups of leaves for the outline.
    struct Cover {
        var inside: [Skin]
        var groups: [Skin]

        static let leaves = Cover(inside: [Tile.leafShade, Tile.leaf, Tile.leafTop], groups: [Skin(2, 16), Skin(1, 16), Skin(0, 16)])
        static let blossoms = Cover(inside: [Tile.blossomShade, Tile.blossom, Tile.blossomTop], groups: [Skin(5, 16), Skin(4, 16), Skin(3, 16)])
    }

    /// A round part of a crown.
    struct Clump {
        var middle: SIMD3<Float>
        /// To the sides and up.
        var radius: SIMD2<Float>

        /// 1 on its surface, and less inside.
        func distance(_ p: SIMD3<Float>) -> Float { simd_length((p - middle) / SIMD3(radius.x, radius.y, radius.x)) }
    }

    // MARK: Leaves

    /// Clumps that grow into each other. It is light on top, dark below and where two of them meet. Groups of leaves stick out in all
    /// directions, so that no outline is a straight line. Whatever is inside of another clump or below the ground is left out.
    static func foliage(_ clumps: [Clump], cover: Cover, groups: Int = 8, salt: UInt64) -> Sculptor {
        var part = Sculptor(), dice = Dice(salt &* 131 &+ 17)
        let low = clumps.map { $0.middle.y - $0.radius.y }.min()!, high = clumps.map { $0.middle.y + $0.radius.y }.max()!
        /// How much light reaches a place that looks in some direction.
        func tone(_ place: SIMD3<Float>, _ normal: SIMD3<Float>, _ own: Int) -> Int {
            var light = normal.y * 0.62 + (place.y - low) / (high - low) * 0.62
            let gap = clumps.indices.filter { $0 != own && clumps[$0].middle.y > place.y - 2 }.map { clumps[$0].distance(place) }.min() ?? 9
            if gap < 1.3 { light -= (1.3 - gap) * 1.6 }
            return light > 0.6 ? 2 : light > 0.14 ? 1 : 0
        }
        func isHidden(_ place: SIMD3<Float>, _ own: Int) -> Bool { place.y < 0 || clumps.indices.contains { $0 != own && clumps[$0].distance(place) < 0.94 } }
        for (own, clump) in clumps.enumerated() {
            let sides = min(max(Int((clump.radius.x * 2 * .pi / 12.5).rounded()), 6), 9), start = Float(dice.roll(0...99)) / 100
            let rings = [(Float(0.66), Float(-0.74)), (0.97, -0.2), (0.93, 0.36), (0.6, 0.79)].enumerated().map { level, step in
                Sculptor.ring(sides, clump.radius.x, y: clump.radius.y * step.1, at: clump.middle, turn: start + Float(level % 2) * 0.12).map { p in
                    clump.middle + (p - clump.middle) * SIMD3(step.0 * (1 + Float(dice.roll(-4...4)) / 100), 1, step.0 * (1 + Float(dice.roll(-4...4)) / 100))
                }
            }
            func add(_ corners: [SIMD3<Float>]) {
                let middle = corners.reduce(.zero, +) / Float(corners.count)
                if !isHidden(middle, own) { part.facet(corners, cover.inside[tone(middle, Sculptor.normal(corners), own)]) }
            }
            for (from, to) in zip(rings, rings.dropFirst()) { for side in 0..<sides { add([from[side], from[(side + 1) % sides], to[(side + 1) % sides], to[side]]) } }
            let top = clump.middle + SIMD3(0, clump.radius.y, 0), bottom = clump.middle - SIMD3(0, clump.radius.y * 0.97, 0)
            for side in 0..<sides {
                add([rings[3][side], rings[3][(side + 1) % sides], top])
                add([rings[0][(side + 1) % sides], rings[0][side], bottom])
            }
            // Around the sides of the clump. The groups reach outward and lie so flat that their upper side can be seen from everywhere.
            for index in 0..<groups {
                let lift = asin(-0.4 + 1.1 * (Float(index) + 0.5) / Float(groups)), angle = Float(index) * 2.4 + start * 6
                let level = SIMD3(cos(angle), 0, sin(angle)), out = level * cos(lift) + SIMD3(0, sin(lift), 0)
                let place = clump.middle + out * SIMD3(clump.radius.x, clump.radius.y, clump.radius.x) * 0.97
                guard !isHidden(place, own), place.y > 3 else { continue }
                let up = simd_normalize(SIMD3(0, 1, 0) + level * (0.5 - max(out.y, 0) * 0.4)), turn = simd_quatf(angle: Float(dice.roll(-70...70)) / 100, axis: up)
                let away = turn.act(simd_normalize(level - up * dot(level, up))), along = cross(away, up)
                let corner = place - along * 4 - away * 1.8, kind = dice.roll(0...3)
                part.face([corner, corner + along * 8, corner + along * 8 + away * 7, corner + away * 7],
                          Skin(cover.groups[tone(place, out, own)].column, 16, kind % 2 * 8, kind / 2 * 8), along: along)
            }
        }
        return part
    }

    /// The clumps of a crown. The largest one is not in the middle, and another one makes the round top.
    static func crown(_ radius: Float, at middle: SIMD3<Float>, salt: UInt64) -> [Clump] {
        let plan: [(x: Float, y: Float, z: Float, size: Float)] = [
            (-0.2, 0.06, 0.06, 0.62), (0.5, -0.1, 0.24, 0.46), (-0.54, -0.24, 0.4, 0.38), (0.18, 0.46, -0.06, 0.47), (-0.46, 0.14, -0.42, 0.42), (0.44, -0.18, -0.44, 0.42)
        ]
        let turn = simd_quatf(angle: Float(salt % 12) * 0.53, axis: SIMD3(0, 1, 0))
        return plan.map { Clump(middle: middle + turn.act(SIMD3($0.x, $0.y, $0.z)) * radius, radius: SIMD2($0.size, $0.size * 0.9) * radius) }
    }

    /// A trunk with roots that reaches a little into its crown.
    static func trunk(_ height: Float, radius: Float = 3.6, lean: SIMD2<Float> = .zero, salt: UInt64) -> Sculptor {
        var part = Sculptor(), dice = Dice(salt &+ 91)
        let sides = 6, turn = Float(dice.roll(0...99)) / 100
        let steps: [(share: Float, wide: Float)] = [(0, 1.2), (0.2, 1.1), (0.6, 0.95), (1, 0.8)]
        let rings = steps.map { step in
            let middle = SIMD3(lean.x * step.share * step.share, height * step.share, lean.y * step.share * step.share)
            return Sculptor.ring(sides, radius * step.wide, y: 0, at: middle, turn: turn).enumerated().map { side, point in
                // Every other corner of the foot is a root.
                step.share == 0 && side % 2 == 0 ? middle + (point - middle) * 1.75 : point
            }
        }
        for (low, high) in zip(rings, rings.dropFirst()) { part.grownBand(low, high, Tile.bark) }
        return part
    }

    static func tree(blossoms: Bool = false, trunk height: Float = 20, radius: Float = 24, fruits: Bool = false, salt: UInt64 = 0) -> Sculptor {
        let middle = height + radius * 0.72, clumps = crown(radius, at: SIMD3(0, middle, 0), salt: salt)
        var part = trunk(height + radius * 0.3, radius: radius * 0.16, salt: salt)
        part.add(foliage(clumps, cover: blossoms ? .blossoms : .leaves, salt: salt))
        guard fruits else { return part }
        for (index, turn) in [Float(0.5), 1.4, 2.7, 3.8, 4.9, 5.8].enumerated() {
            // From outside to the first clump, and then a little into it
            let way = SIMD3(cos(turn), 0, sin(turn)), height = middle + radius * [-0.12, 0.26, -0.2, 0.1, -0.05, 0.3][index]
            let far = stride(from: radius * 1.3, to: 0, by: -0.5).first { far in clumps.contains { $0.distance(way * far + SIMD3(0, height, 0)) < 1 } } ?? radius
            let place = (way * (far - 2) + SIMD3(0, height, 0)).rounded(.toNearestOrAwayFromZero)
            part.box(place - SIMD3(1, 1, 1), SIMD3(3, 3, 3)) { $0 == .top ? Skin(6, 18, 11, 2) : $0 == .bottom ? nil : Skin(6, 18, 12, 4) }
        }
        return part
    }

    static func bush(_ size: Float = 13, blossoms: Bool = false, salt: UInt64 = 9) -> Sculptor {
        let plan: [(x: Float, y: Float, z: Float, size: Float)] = [(-0.25, 0.3, 0, 0.9), (0.7, 0.12, 0.3, 0.66), (0.2, 0.05, -0.62, 0.6), (-0.85, 0, 0.42, 0.52)]
        let turn = simd_quatf(angle: Float(salt % 9) * 0.7, axis: SIMD3(0, 1, 0))
        return foliage(plan.map { Clump(middle: turn.act(SIMD3($0.x, $0.y, $0.z)) * size, radius: SIMD2($0.size, $0.size * 0.88) * size) },
                       cover: blossoms ? .blossoms : .leaves, groups: 7, salt: salt)
    }

    /// Leaves that have fallen, around the foot of a tree.
    static func petals(_ radius: Float, count: Int, salt: UInt64) -> Sculptor {
        var part = Sculptor(), dice = Dice(salt &+ 33)
        for index in 0..<count {
            let angle = Float(index) * 2.4 + Float(dice.roll(0...40)) / 100, far = radius * (0.35 + 0.65 * sqrt(Float(index) / Float(count)))
            let place = SIMD3(cos(angle) * far, 0.3, sin(angle) * far), size = SIMD2(Float(dice.roll(1...2)), Float(dice.roll(1...2)))
            part.face(Sculptor.flat(place, size), dice.roll(0...2) == 0 ? Tile.blossom : Tile.blossomTop)
        }
        return part
    }

    /// Skirts of branches that get lighter toward the top, each with a fringe of needles in its own tone.
    static func pine(_ skirts: [Float] = [20, 16, 12, 8], salt: UInt64 = 3) -> Sculptor {
        var part = trunk(16, radius: 3.4, salt: salt), dice = Dice(salt &* 57 &+ 3), y: Float = 10
        let sides = 9, tones = [Tile.leafShade, Tile.leaf, Tile.leafTop]
        for (index, reach) in skirts.enumerated() {
            let isLast = index == skirts.count - 1, tone = index * 2 / max(skirts.count - 1, 1), turn = Float(dice.roll(0...99)) / 100, rise: Float = isLast ? 14 : 13
            let low = Sculptor.ring(sides, reach, y: y, turn: turn).map { $0 + SIMD3(0, Float(dice.roll(-10...10)) / 10, 0) }
            if isLast {
                part.tip(low, SIMD3(0, y + rise, 0), tones[tone])
            } else {
                part.grownBand(low, Sculptor.ring(sides, reach * 0.36, y: y + rise, turn: turn), tones[tone])
            }
            part.tip(low, SIMD3(0, y + 2.5, 0), Tile.leafShade)
            for side in 0..<sides {
                let a = low[side], b = low[(side + 1) % sides], way = simd_normalize(simd_normalize((a + b) * SIMD3(1, 0, 1)) * 0.55 - SIMD3(0, 1, 0)) * 4.7
                part.face([a + way, b + way, b, a], Skin(6, 16, dice.roll(0...3), tone * 5))
            }
            y += rise * 0.72
        }
        return part
    }

    /// A boulder with flat facets, wide at the foot and uneven at the top. The size is in tiles.
    static func rock(_ width: Float = 1, _ depth: Float = 1, height: Float = 11, salt: UInt64 = 0) -> Sculptor {
        var part = Sculptor(), dice = Dice(salt &* 97 &+ 5)
        let reach = SIMD2(width, depth) * 8, sides = max(width, depth) > 1.4 ? 9 : max(width, depth) > 0.6 ? 7 : 5
        let turns = (0..<sides).map { Float($0) + Float(dice.roll(-20...20)) / 100 }, start = Float(dice.roll(0...99)) / 100
        func ring(_ share: Float, _ y: Float, uneven: Float) -> [SIMD3<Float>] {
            turns.map { turn in
                let angle = (turn + start) / Float(sides) * 2 * .pi, far = share * (1 + Float(dice.roll(-8...8)) / 100)
                return SIMD3(cos(angle) * reach.x * far, y + Float(dice.roll(-10...10)) / 10 * uneven, -sin(angle) * reach.y * far)
            }
        }
        let bump = min(height / 9, 1.4)
        let foot = ring(0.97, 0, uneven: 0), belly = ring(1, height * 0.42, uneven: bump), shoulder = ring(0.64, height * 0.86, uneven: bump)
        part.grownBand(foot, belly, Tile.boulderShade)
        part.grownBand(belly, shoulder, Tile.boulder)
        let middle = shoulder.reduce(.zero, +) / Float(sides)
        part.tip(shoulder, SIMD3(middle.x + reach.x * 0.1, height, middle.z - reach.y * 0.1), Tile.boulderTop)
        return part
    }

    /// A stone for the edge of a pond or a fire.
    static func pebble(_ size: Float, height: Float, salt: UInt64) -> Sculptor {
        var part = Sculptor(), dice = Dice(salt &* 31 &+ 11)
        let turn = Float(dice.roll(0...99)) / 100, wide = SIMD2(size / 2, size * Float(dice.roll(38...50)) / 100)
        let foot = Sculptor.ring(5, wide, y: 0, turn: turn), top = Sculptor.ring(5, wide * 0.7, y: height * 0.8, turn: turn)
        part.grownBand(foot, top, Tile.boulder)
        part.tip(top, SIMD3(size * 0.05, height, 0), Tile.boulderTop)
        return part
    }

    /// A trunk on the ground, along the x axis.
    static func log(_ length: Int = 2, radius: Float = 7) -> Sculptor {
        var part = Sculptor()
        let start = -Float(length) * 8, sides = 8
        func ring(_ x: Float) -> [SIMD3<Float>] {
            (0..<sides).map { side in
                let angle = (Float(side) + 0.5) / Float(sides) * 2 * .pi
                return SIMD3(x, radius * 0.93 + cos(angle) * radius, sin(angle) * radius)
            }
        }
        for tile in 0..<length {
            let a = ring(start + Float(tile) * 16), b = ring(start + Float(tile + 1) * 16)
            for side in 0..<sides {
                // The grain runs along the trunk, so the picture lies on its side.
                let next = (side + 1) % sides
                part.face([a[side], a[next], b[next], b[side]], Skin(5, 1, side * 5 % 11, 0), along: a[next] - a[side])
            }
        }
        // The rings of the wood have their middle in the middle of the tile.
        let inset = Int((8 - radius).rounded())
        for (x, order) in [(start, false), (-start, true)] { part.face(order ? ring(x).reversed() : ring(x), Skin(5, 0, inset, inset)) }
        return part
    }

    static func mushroom(_ size: Float = 11) -> Sculptor {
        var part = Sculptor()
        let stem = size * 0.17, high = (size * 0.42).rounded()
        part.band(Sculptor.ring(6, stem * 1.2, y: 0), Sculptor.ring(6, stem, y: high + 1)) { _ in Skin(3, 12, 5, 11) }
        let low = Sculptor.ring(8, size * 0.5, y: high), middle = Sculptor.ring(8, size * 0.4, y: high + size * 0.22), top = SIMD3<Float>(0, high + size * 0.38, 0)
        part.band(low, middle) { Skin(3, 12, 2 + $0 * 3 % 6, 5) }
        for side in 0..<8 {
            part.face([middle[side], middle[(side + 1) % 8], top], Skin(3, 12, 2 + side * 5 % 6, 3))
            part.face([low[(side + 1) % 8], low[side], SIMD3(0, high - 0.5, 0)], Skin(1, 7, side, 4))
        }
        return part
    }

    /// Flat below, like the clouds of a calm summer day.
    static func cloud() -> Sculptor {
        var part = Sculptor(), dice = Dice(41)
        for (radius, x, z) in [(SIMD2<Float>(26, 28), Float(2), Float(0)), (SIMD2(20, 18), -26, 4), (SIMD2(21, 19), 28, -2), (SIMD2(12, 10), 46, 2)] {
            let middle = SIMD3(x, 0, z), turn = Float(dice.roll(0...99)) / 100
            let rings = [(Float(0.88), Float(0)), (1, 0.34), (0.86, 0.68), (0.5, 0.93)].map { step in
                Sculptor.ring(max(Int(radius.x / 2.2), 6), radius.x * step.0, y: radius.y * step.1, at: middle, turn: turn)
            }
            for (low, high) in zip(rings, rings.dropFirst()) { part.grownBand(low, high, Tile.snowTop) }
            part.tip(rings[3], middle + SIMD3(0, radius.y, 0), Tile.snowTop)
            part.face(rings[0].reversed(), Tile.snowTop)
        }
        return part
    }
}
