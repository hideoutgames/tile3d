import simd
@testable import Tile3D

/// Trees, bushes, stones and whatever else grows or lies around. Everything stands on the ground at the origin.
extension Piece {
    /// What a crown is made of, from the shaded underside to the lit top. Every tone has a tile with loose leaves for its edge.
    struct Cover {
        var inside: [Skin]
        var edge: [Skin]

        static let leaves = Cover(inside: [Tile.leafShade, Tile.leaf, Tile.leafTop], edge: [Skin(2, 16), Skin(1, 16), Skin(0, 16)])
        static let blossoms = Cover(inside: [Tile.blossomShade, Tile.blossom, Tile.blossomTop], edge: [Skin(5, 16), Skin(4, 16), Skin(3, 16)])
        static let snow = Cover(inside: [Tile.snowTop, Tile.snowTop, Tile.snowTop], edge: [])
    }

    // MARK: Leaves

    /// Rings of facets that get lighter toward the top. Leaves stand out over every ring, so that the outline is never a straight line.
    /// `radius` is how far it reaches to the sides and up. A dome sits flat on the ground. An open crown sits on another one.
    static func crown(_ radius: SIMD2<Float>, at middle: SIMD3<Float> = .zero, isDome: Bool = false, isOpen: Bool = false, salt: UInt64, cover: Cover = .leaves) -> Sculptor {
        var part = Sculptor(), dice = Dice(salt &* 131 &+ 17)
        let sides = min(max(Int((radius.x * 2 * .pi / 14).rounded()), 6), 11), turn = Float(dice.roll(0...99)) / 100
        let profile: [(wide: Float, high: Float)] = isDome
            ? [(0.88, 0), (1, 0.34), (0.86, 0.68), (0.5, 0.93)]
            : [(0.5, -0.88), (0.88, -0.52), (1, -0.02), (0.87, 0.48), (0.53, 0.84)]
        let rings = profile.map { step in
            Sculptor.ring(sides, radius.x, y: radius.y * step.high, at: middle, turn: turn).map { point -> SIMD3<Float> in
                let out = (point - middle) * SIMD3(1, 0, 1), far = step.wide * (1 + Float(dice.roll(-5...5)) / 100)
                let lift = isDome && step.high == 0 ? 0 : Float(dice.roll(-7...7)) / 10
                return middle + out * far + SIMD3(0, point.y - middle.y + lift, 0)
            }
        }
        // The top of a band decides how light it is.
        let tones = isDome ? [0, 1, 2] : [0, 0, 1, 2]
        for band in tones.indices {
            part.grownBand(rings[band], rings[band + 1], cover.inside[tones[band]])
            guard band > (isOpen ? 1 : 0), !cover.edge.isEmpty else { continue }
            for side in 0..<sides {
                let a = rings[band][side], b = rings[band][(side + 1) % sides]
                let way = simd_normalize(((a + b) / 2 - middle) * SIMD3(1, 0, 1)) * 4.6 - SIMD3(0, 5, 0)
                part.face([a + way, b + way, b, a], Skin(cover.edge[tones[band]].column, 16, dice.roll(0...3), 0))
            }
        }
        part.tip(rings.last!, middle + SIMD3(0, radius.y, 0), cover.inside[2])
        if !isDome, !isOpen { part.tip(rings[0], middle - SIMD3(0, radius.y * 0.95, 0), cover.inside[0]) }
        return part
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
        let cover = blossoms ? Cover.blossoms : .leaves, wide = radius * 0.84, middle = height + wide * 0.9
        var part = trunk(height + 6, radius: radius * 0.16, salt: salt)
        part.add(crown(SIMD2(wide, wide * 0.86), at: SIMD3(0, middle, 0), salt: salt, cover: cover))
        // Smaller crowns on different heights turn the ball into a cloud.
        for (index, (x, y, z, size)) in [(Float(-0.66), Float(-0.2), Float(0.36), Float(0.58)), (0.68, 0.02, -0.3, 0.54), (0.1, 0.52, 0.12, 0.5)].enumerated() {
            part.add(crown(SIMD2(size, size * 0.84) * radius, at: SIMD3(x * radius, middle + y * radius, z * radius), isOpen: true, salt: salt + 11 + UInt64(index) * 12, cover: cover))
        }
        guard fruits else { return part }
        for (turn, high) in [(Float(0.4), Float(-0.1)), (1.6, 0.25), (2.8, -0.25), (4.1, 0.1), (5.3, -0.2)] {
            let place = SIMD3(cos(turn) * radius * 0.92, middle + high * radius * 0.8, sin(turn) * radius * 0.92).rounded(.toNearestOrAwayFromZero)
            part.box(place - SIMD3(2, 2, 2), SIMD3(4, 4, 4)) { side in side == .top ? Skin(6, 18, 12, 2) : Skin(6, 18, 11, 3) }
        }
        return part
    }

    static func bush(_ size: Float = 13, blossoms: Bool = false, salt: UInt64 = 9) -> Sculptor {
        let cover = blossoms ? Cover.blossoms : .leaves
        var part = crown(SIMD2(size, size * 0.95), at: SIMD3(-size * 0.3, 0, 0), isDome: true, salt: salt, cover: cover)
        part.add(crown(SIMD2(size * 0.72, size * 0.68), at: SIMD3(size * 0.72, 0, size * 0.25), isDome: true, salt: salt + 4, cover: cover))
        return part
    }

    /// Skirts of branches with needles along their edges, each smaller and lighter than the one below.
    static func pine(_ skirts: [Float] = [20, 16, 12, 8], salt: UInt64 = 3) -> Sculptor {
        var part = trunk(16, radius: 3.4, salt: salt), dice = Dice(salt &* 57 &+ 3), y: Float = 9
        let sides = 9
        for (index, reach) in skirts.enumerated() {
            let isLast = index == skirts.count - 1, turn = Float(dice.roll(0...99)) / 100, rise: Float = isLast ? 15 : 13
            let low = Sculptor.ring(sides, reach, y: y, turn: turn).map { $0 + SIMD3(0, Float(dice.roll(-10...10)) / 10, 0) }
            let tile = isLast ? Tile.leafTop : index * 2 >= skirts.count ? Tile.leaf : Tile.leafShade
            if isLast {
                part.tip(low, SIMD3(0, y + rise, 0), tile)
            } else {
                part.grownBand(low, Sculptor.ring(sides, reach * 0.36, y: y + rise, turn: turn), tile)
            }
            part.tip(low, SIMD3(0, y + 2.5, 0), Tile.leafShade)
            for side in 0..<sides {
                let a = low[side], b = low[(side + 1) % sides], way = simd_normalize((a + b) * SIMD3(1, 0, 1)) * 3 - SIMD3(0, 5.5, 0)
                part.face([a + way, b + way, b, a], Skin(6, 16, dice.roll(0...4), 0))
            }
            y += rise * 0.72
        }
        return part
    }

    // MARK: Stone and wood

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
        for (x, order) in [(start, false), (-start, true)] { part.face(order ? ring(x).reversed() : ring(x), Skin(5, 0, 1, 1)) }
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
        var part = Sculptor()
        for (radius, x, z, salt) in [(SIMD2<Float>(26, 28), Float(2), Float(0), UInt64(41)), (SIMD2(20, 18), -26, 4, 43), (SIMD2(21, 19), 28, -2, 47), (SIMD2(12, 10), 46, 2, 53)] {
            part.add(crown(radius, at: SIMD3(x, 0, z), isDome: true, salt: salt, cover: .snow))
            part.face(Sculptor.ring(8, radius.x * 0.86, y: 0, at: SIMD3(x, 0, z)).reversed(), Tile.snowTop)
        }
        return part
    }
}
