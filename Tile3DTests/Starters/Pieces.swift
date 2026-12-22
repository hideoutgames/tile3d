import simd
@testable import Tile3D

/// Tiles of the set by name.
enum Tile {
    static let grassTop = Skin(0, 0), grassSide = Skin(0, 1), dirt = Skin(0, 2), stonyDirt = Skin(1, 2)
    static let snowTop = Skin(1, 0), sandTop = Skin(2, 0), sandSide = Skin(2, 1), sandstone = Skin(2, 2)
    static let water = Skin(3, 0), waterSide = Skin(3, 1), deepWater = Skin(3, 2)
    static let rockTop = Skin(4, 0), rock = Skin(4, 1), darkRock = Skin(4, 2)
    static let logEnd = Skin(5, 0), bark = Skin(5, 1), mossyBark = Skin(5, 2)
    static let crateTop = Skin(6, 0), crate = Skin(6, 1), crateBottom = Skin(6, 2)
    static func path(_ column: Int, _ row: Int) -> Skin { Skin(column, 3 + row) }
    static let stoneCap = Skin(3, 3), stoneBrick = Skin(3, 4), mossyBrick = Skin(3, 5)
    static let brick = Skin(4, 4), planks = Skin(5, 4)
    static let leafTop = Skin(6, 3), leaf = Skin(6, 4), leafShade = Skin(6, 5)
    static let blossomTop = Skin(7, 3), blossom = Skin(7, 4), blossomShade = Skin(7, 5)
    static func plaster(_ column: Int, _ row: Int) -> Skin { Skin(column, 6 + row) }
    static let window = Skin(3, 6), doorTop = Skin(3, 7), doorBottom = Skin(3, 8)
    static let litWindow = Skin(4, 6), greenDoorTop = Skin(4, 7), greenDoorBottom = Skin(4, 8)
    static func roof(_ column: Int, _ row: Int) -> Skin { Skin(5 + column, 6 + row) }
    static let pumpkinTop = Skin(1, 9), pumpkinFace = Skin(1, 10), pumpkin = Skin(1, 11)
    static let awning = Skin(2, 10), awningHem = Skin(2, 11)
    static let iron = Skin(3, 9), lamp = Skin(3, 11), gold = Skin(4, 9)
    static func slate(_ row: Int) -> Skin { Skin(5, 9 + row) }
    static let books = Skin(7, 9), floor = Skin(6, 9), checkers = Skin(6, 10), cobble = Skin(6, 11), straw = Skin(7, 10)
    static let grass = Skin(0, 12), tulip = Skin(1, 12), daisy = Skin(2, 12), mushroom = Skin(3, 12)
    static let fern = Skin(4, 12), vine = Skin(5, 12), ladder = Skin(6, 12), fence = Skin(7, 12)
    static let coins = Skin(0, 13), cloth = Skin(1, 13), rug = Skin(2, 13), ice = Skin(4, 13)
}

/// Things that several starter models share, and that the library offers on their own. They stand on the ground at the origin.
enum Piece {
    // MARK: Nature

    /// What a ball is made of, from the lit top to the underside.
    struct Cover {
        var top: Skin, side: Skin, bottom: Skin
        static let leaves = Cover(top: Tile.leafTop, side: Tile.leaf, bottom: Tile.leafShade)
        static let blossoms = Cover(top: Tile.blossomTop, side: Tile.blossom, bottom: Tile.blossomShade)
        static let snow = Cover(top: Tile.snowTop, side: Tile.snowTop, bottom: Tile.snowTop)
    }

    /// Every tile of a block is pushed out onto a ball, so tiles stay almost square.
    static func ball(size: SIMD3<Int> = SIMD3(3, 3, 3), radius: SIMD3<Float>, center: SIMD3<Float>, salt: UInt64, cover: Cover = .leaves) -> Sculptor {
        var part = Sculptor()
        var cells: Set<SIMD3<Int>> = []
        for x in 0..<size.x { for y in 0..<size.y { for z in 0..<size.z { cells.insert(SIMD3(x, y, z)) } } }
        part.blocks(cells) { cell, face in face == .top ? cover.top : face == .bottom || cell.y == 0 && size.y > 1 ? cover.bottom : cover.side }
        let middle = SIMD3(Float(size.x), Float(size.y), Float(size.z)) * 8
        part.shift { p in
            let out = ((p - middle) / middle).normalizedOrZero
            return center + out * radius + SIMD3(Dice.at(p, -2...2, salt: salt), Dice.at(p, -1...1, salt: salt + 1), Dice.at(p, -2...2, salt: salt + 2))
        }
        return part
    }

    static func tree(blossoms: Bool = false, trunk: Float = 20, radius: Float = 24, salt: UInt64 = 0) -> Sculptor {
        var part = Sculptor()
        part.taper(.zero, bottom: SIMD2(13, 13), top: SIMD2(8, 8), height: 6, skin: Skin(5, 2, 1, 10))
        part.taper(SIMD3(0, 6, 0), bottom: SIMD2(8, 8), top: SIMD2(6, 6), height: trunk - 6, skin: Skin(5, 1, 4))
        let middle = trunk + radius * 0.6, cover = blossoms ? Cover.blossoms : .leaves
        part.add(ball(radius: SIMD3(radius, radius * 0.86, radius), center: SIMD3(0, middle, 0), salt: salt, cover: cover))
        // Smaller balls on both sides turn the crown into a cloud.
        let small = radius * 0.62
        part.add(ball(size: SIMD3(2, 2, 2), radius: SIMD3(small, small * 0.85, small), center: SIMD3(-radius * 0.72, middle - radius * 0.28, radius * 0.42).rounded(.toNearestOrAwayFromZero), salt: salt + 11, cover: cover))
        part.add(ball(size: SIMD3(2, 2, 2), radius: SIMD3(small, small * 0.85, small) * 0.9, center: SIMD3(radius * 0.7, middle - radius * 0.1, -radius * 0.45).rounded(.toNearestOrAwayFromZero), salt: salt + 23, cover: cover))
        return part
    }

    /// Skirts of branches, each a little smaller than the one below.
    static func pine(_ skirts: [(bottom: Float, top: Float)] = [(20, 9), (16, 6), (11, 0)]) -> Sculptor {
        var part = Sculptor()
        part.taper(.zero, bottom: SIMD2(9, 9), top: SIMD2(6, 6), height: 9, skin: Skin(5, 1, 4))
        var y: Float = 8
        for (index, skirt) in skirts.enumerated() {
            let isLast = index == skirts.count - 1
            func ring(_ radius: Float, _ y: Float, droop: Float) -> [SIMD3<Float>] {
                let half = (radius * 0.41).rounded()
                let flat = [SIMD2(-half, radius), SIMD2(half, radius), SIMD2(radius, half), SIMD2(radius, -half), SIMD2(half, -radius), SIMD2(-half, -radius), SIMD2(-radius, -half), SIMD2(-radius, half)]
                return flat.enumerated().map { SIMD3($1.x, y - ($0 % 2 == 0 ? droop : 0), $1.y) }
            }
            let row = min(5, 4 + skirts.count - 2 - index)
            let low = ring(skirt.bottom, y, droop: 3), high = ring(skirt.top, y + 15, droop: 0), tip = SIMD3<Float>(0, y + 18, 0)
            for side in 0..<8 {
                let next = (side + 1) % 8
                let width = min(max(Int(simd_distance(low[side], low[next]).rounded()), 1), 16), left = 6 * 16 + (side % 2) * (16 - width)
                if isLast {
                    let top = SIMD2(Float(left) + Float(width) / 2, 48)
                    part.map([low[side], low[next], tip]) { $0 == tip ? top : SIMD2($0 == low[side] ? Float(left) : Float(left + width), 64) }
                } else {
                    part.quad([low[side], low[next], high[next], high[side]], x: left, y: row * 16, width: width, height: 16)
                }
            }
            // The underside keeps the shape closed when somebody looks up.
            let middle = SIMD3<Float>(0, y + 1, 0)
            for side in 0..<8 { part.quad([low[(side + 1) % 8], low[side], middle], x: 6 * 16, y: 5 * 16, width: 12, height: 12) }
            y += 11
        }
        return part
    }

    static func bush(salt: UInt64 = 9) -> Sculptor {
        var part = ball(size: SIMD3(2, 1, 1), radius: SIMD3(15, 12, 11), center: SIMD3(-3, 4, 0), salt: salt)
        part.add(ball(size: SIMD3(2, 1, 2), radius: SIMD3(11, 11, 11), center: SIMD3(10, 3, 3), salt: salt + 4))
        part.flattenFoot()
        return part
    }

    /// Flat below, like the clouds of a calm summer day.
    static func cloud() -> Sculptor {
        var part = ball(radius: SIMD3(26, 22, 20), center: SIMD3(2, 6, 0), salt: 41, cover: .snow)
        part.add(ball(radius: SIMD3(20, 14, 15), center: SIMD3(-26, 4, 4), salt: 43, cover: .snow))
        part.add(ball(radius: SIMD3(21, 15, 15), center: SIMD3(28, 4, -2), salt: 47, cover: .snow))
        part.add(ball(size: SIMD3(2, 2, 2), radius: SIMD3(12, 8, 10), center: SIMD3(46, 2, 2), salt: 53, cover: .snow))
        part.flattenFoot()
        return part
    }

    static func mushroom(_ size: Float = 11) -> Sculptor {
        var part = Sculptor()
        let stem = (size * 0.33).rounded(), cap = (size * 0.4).rounded()
        part.box(SIMD3(-(stem / 2).rounded(.down), 0, -(stem / 2).rounded(.down)), SIMD3(stem, stem + 1, stem)) { $0 == .top || $0 == .bottom ? nil : Skin(3, 12, 5, 11) }
        part.taper(SIMD3(0, stem + 1, 0), bottom: SIMD2(size, size), top: SIMD2(repeating: size * 0.55).rounded(.toNearestOrAwayFromZero), height: cap, skin: Skin(3, 12, 2, 5), cap: Skin(3, 12, 4, 4), base: Tile.plaster(1, 1))
        return part
    }

    /// A trunk on the ground, along the x axis.
    static func log(_ length: Int = 2, radius: Float = 6) -> Sculptor {
        var part = Sculptor()
        func ring(_ x: Float) -> [SIMD3<Float>] {
            let half = (radius * 0.42).rounded()
            return [SIMD2(half, radius), SIMD2(radius, half), SIMD2(radius, -half), SIMD2(half, -radius), SIMD2(-half, -radius), SIMD2(-radius, -half), SIMD2(-radius, half), SIMD2(-half, radius)]
                .map { SIMD3(x, $0.y + radius, $0.x) }
        }
        let start = -Float(length) * 8
        for tile in 0..<length {
            let a = ring(start + Float(tile) * 16), b = ring(start + Float(tile + 1) * 16)
            for side in 0..<8 {
                let next = (side + 1) % 8
                // The grain runs along the trunk, so the texture lies on its side.
                let left = Float(80 + (side % 3) * 5), wide: Float = 5
                part.map([a[side], a[next], b[next], b[side]]) { p in
                    SIMD2(p == a[side] || p == b[side] ? left : left + wide, 16 + (p.x - a[0].x))
                }
            }
        }
        for x in [start, -start] {
            let points = ring(x)
            for corners in [[7, 0, 1, 2], [6, 7, 2, 3], [6, 3, 4, 5]] {
                part.map((x < 0 ? corners : corners.reversed()).map { points[$0] }) { SIMD2(88 + $0.z * 7 / radius, 8 - ($0.y - radius) * 7 / radius) }
            }
        }
        return part
    }

    /// A boulder that sits flat on the ground.
    static func rock(_ width: Int = 1, _ depth: Int = 1, height: Float = 11, salt: UInt64 = 0) -> Sculptor {
        var part = Sculptor()
        var cells: Set<SIMD3<Int>> = []
        for x in 0..<width { for z in 0..<depth { cells.insert(SIMD3(x, 0, z)) } }
        part.blocks(cells) { _, side in side == .bottom ? nil : side == .top ? Tile.rockTop : Tile.rock }
        let middle = SIMD3(Float(width) * 8, 0, Float(depth) * 8)
        part.shift { p in
            let isTop = p.y > 1
            var q = p - middle
            let isInside = abs(q.x) < middle.x - 1 || abs(q.z) < middle.z - 1
            if isTop { q = SIMD3(q.x * 0.62, height + (isInside ? 2 : 0), q.z * 0.62) }
            return q + SIMD3(Dice.at(p, -2...2, salt: salt), isTop ? Dice.at(p, -3...1, salt: salt + 1) : 0, Dice.at(p, -2...2, salt: salt + 2))
        }
        return part
    }

    // MARK: Things

    static func crate(_ size: Float = 16) -> Sculptor {
        var part = Sculptor()
        part.box(SIMD3(-size / 2, 0, -size / 2), SIMD3(repeating: size)) { $0 == .top ? Tile.crateTop : $0 == .bottom ? Tile.crateBottom : Tile.crate }
        return part
    }

    /// Eight sided, with a belly.
    static func barrel() -> Sculptor {
        var part = Sculptor()
        func ring(_ radius: Float, _ y: Float) -> [SIMD3<Float>] {
            let cut = (radius * 0.42).rounded()
            return [SIMD2(-cut, radius), SIMD2(cut, radius), SIMD2(radius, cut), SIMD2(radius, -cut), SIMD2(cut, -radius), SIMD2(-cut, -radius), SIMD2(-radius, -cut), SIMD2(-radius, cut)]
                .map { SIMD3($0.x, y, $0.y) }
        }
        let rings = [ring(6, 0), ring(7, 5), ring(7, 11), ring(6, 16)]
        for (level, (low, high)) in zip(rings, rings.dropFirst()).enumerated() {
            let top = [11, 5, 0][level], height = [5, 6, 5][level]
            for index in 0..<8 {
                let next = (index + 1) % 8
                part.quad([low[index], low[next], high[next], high[index]], x: 7 * 16 + (index % 2 == 0 ? 5 : 1), y: 16 + top, width: 6, height: height)
            }
        }
        // The lid and the bottom show the round picture, cut to eight corners.
        for (points, row, isTop) in [(rings[3], 0, true), (rings[0], 2, false)] {
            let order = isTop ? [[0, 1, 2, 7], [7, 2, 3, 6], [6, 3, 4, 5]] : [[7, 2, 1, 0], [6, 3, 2, 7], [5, 4, 3, 6]]
            for corners in order { part.level(corners.map { points[$0] }, tile: Skin(7, row), scale: 7.0 / 6) }
        }
        return part
    }

    /// The box and the lid on their own, so that the lid can move. An open chest shows its treasure.
    static func chest(isOpen: Bool = false) -> (body: Sculptor, lid: Sculptor) {
        var body = Sculptor(), lid = Sculptor()
        let top: Float = 9
        body.box(SIMD3(-8, 0, -6), SIMD3(16, top, 12)) {
            switch $0 {
            case .front: Skin(0, 10, 0, 7)
            case .back: Skin(0, 11, 0, 7)
            case .left, .right: Skin(0, 11, 2, 7)
            case .bottom: Tile.crateBottom
            case .top: nil
            }
        }
        body.rim(from: SIMD2(-8, -6), to: SIMD2(8, 6), y: top, inset: 1, x: 0, line: 160)
        // Coins pile up toward the middle.
        let heap = [SIMD3<Float>(-7, 7, 5), SIMD3(1, 8, 5), SIMD3(7, 7, 5), SIMD3(-7, 8, 0), SIMD3(1, 12, 0), SIMD3(7, 8, 0), SIMD3(-7, 7, -5), SIMD3(1, 8, -5), SIMD3(7, 7, -5)]
        for (corners, x, y) in [([0, 1, 4, 3], 1, 6), ([1, 2, 5, 4], 9, 6), ([3, 4, 7, 6], 1, 1), ([4, 5, 8, 7], 9, 1)] {
            body.quad(corners.map { heap[$0] }, x: x, y: 13 * 16 + y, width: x == 1 ? 8 : 6, height: 5)
        }
        // From the front edge over the top to the back edge, as z and y.
        let profile: [SIMD2<Float>] = [SIMD2(6, top), SIMD2(6, top + 3), SIMD2(3, top + 6), SIMD2(-3, top + 6), SIMD2(-6, top + 3), SIMD2(-6, top)]
        let strips: [(row: Int, y: Int, height: Int)] = [(10, 2, 3), (9, 11, 4), (9, 5, 6), (9, 1, 4), (11, 2, 3)]
        for (index, strip) in strips.enumerated() {
            let a = profile[index], b = profile[index + 1]
            lid.quad([SIMD3(-8, a.y, a.x), SIMD3(8, a.y, a.x), SIMD3(8, b.y, b.x), SIMD3(-8, b.y, b.x)], x: 0, y: strip.row * 16 + strip.y, width: 16, height: strip.height)
        }
        for side in [Float(1), -1] {
            func end(_ corners: [Int], y: Int) {
                let points = (side > 0 ? corners : corners.reversed()).map { SIMD3(side * 8, profile[$0].y, profile[$0].x) }
                let low = points.map(\.y).min()!, height = points.map(\.y).max()! - low
                lid.map(points) { SIMD2(8 - $0.z * side, Float(y) + height - ($0.y - low)) }
            }
            end([0, 5, 4, 1], y: 11 * 16 + 2)
            end([1, 4, 3, 2], y: 11 * 16 + 8)
        }
        lid.box(SIMD3(-8, top, -6), SIMD3(16, 0, 12)) { $0 == .bottom ? Tile.crateBottom : nil }
        lid.box(SIMD3(-3, top - 3, 6), SIMD3(6, 6, 1)) {
            switch $0 {
            case .front: Skin(0, 10, 5, 4)
            case .back: nil
            default: Skin(4, 9, 5, 5)
            }
        }
        return (body, lid)
    }

    /// Two posts with rails for every tile. Lengths line up end to end.
    static func fence(_ length: Int = 1) -> Sculptor {
        var part = Sculptor()
        for index in 0..<length {
            let left = Float(index - length / 2) * 16 - (length % 2 == 1 ? 8 : 0)
            for offset in [Float(4), 12] {
                part.box(SIMD3(left + offset - 1, 0, -1), SIMD3(3, 12, 3)) { $0 == .top || $0 == .bottom ? nil : Skin(7, 12, 5, 4) }
                part.taper(SIMD3(left + offset + 0.5, 12, 0.5), bottom: SIMD2(3, 3), top: SIMD2(1, 1), height: 2, skin: Skin(7, 12, 5, 3), cap: Skin(7, 12, 5, 2))
            }
            for y in [Float(4), 9] {
                part.box(SIMD3(left, y, 2), SIMD3(16, 3, 1)) { side in
                    switch side {
                    case .left: index == 0 ? Skin(5, 4, 1, 0) : nil
                    case .right: index == length - 1 ? Skin(5, 4, 1, 0) : nil
                    case .bottom: Skin(5, 4, 0, 3)
                    default: Tile.planks
                    }
                }
            }
        }
        return part
    }

    static func lamp() -> Sculptor {
        var part = Sculptor()
        part.box(SIMD3(-4, 0, -4), SIMD3(8, 3, 8)) { $0 == .bottom ? nil : Tile.stoneCap }
        part.box(SIMD3(-1, 3, -1), SIMD3(2, 20, 2)) { $0 == .top || $0 == .bottom ? nil : Skin(3, 9, 0, 1) }
        part.taper(SIMD3(0, 23, 0), bottom: SIMD2(4, 4), top: SIMD2(8, 8), height: 3, skin: Skin(3, 9, 4, 12), base: Skin(3, 9, 6, 6))
        part.box(SIMD3(-4, 26, -4), SIMD3(8, 8, 8)) { $0 == .top || $0 == .bottom ? nil : Skin(3, 11, 4, 4) }
        part.taper(SIMD3(0, 34, 0), bottom: SIMD2(10, 10), top: SIMD2(4, 4), height: 4, skin: Skin(3, 9, 3, 0), cap: Skin(3, 9, 6, 6), base: Skin(3, 9, 3, 3))
        return part
    }

    static func sign() -> Sculptor {
        var part = Sculptor()
        part.box(SIMD3(-2, 0, -2), SIMD3(3, 11, 3)) { $0 == .bottom || $0 == .top ? nil : Skin(7, 12, 5, 4) }
        part.box(SIMD3(-8, 6, 1), SIMD3(15, 8, 2)) { side in
            switch side {
            case .front: Skin(7, 13, 0, 2)
            case .bottom: Skin(5, 4, 0, 2)
            default: Tile.planks
            }
        }
        return part
    }

    static func pumpkin() -> Sculptor {
        var part = Sculptor()
        part.box(SIMD3(-8, 0, -8), SIMD3(repeating: 16)) { $0 == .top ? Tile.pumpkinTop : $0 == .front ? Tile.pumpkinFace : Tile.pumpkin }
        part.shift { SIMD3($0.x * 0.9, $0.y > 15 ? 13 : 0, $0.z * 0.9) }
        part.taper(SIMD3(0, 13, 0), bottom: SIMD2(4, 4), top: SIMD2(3, 3), height: 3, lean: SIMD2(1, 0), skin: Skin(1, 9, 6, 6), cap: Skin(1, 9, 6, 6))
        return part
    }

    /// Steps that lead up to the back, one tile high.
    static func stairs() -> Sculptor {
        var part = Sculptor()
        for step in 0..<4 {
            let height = Float(step + 1) * 4, z = Float(8 - step * 4)
            part.quad([SIMD3(-8, height - 4, z), SIMD3(8, height - 4, z), SIMD3(8, height, z), SIMD3(-8, height, z)], x: 48, y: 51, width: 16, height: 4)
            part.quad([SIMD3(-8, height, z), SIMD3(8, height, z), SIMD3(8, height, z - 4), SIMD3(-8, height, z - 4)], x: 48, y: 48, width: 16, height: 4)
            let near = SIMD3<Float>(8, 0, z), far = SIMD3<Float>(8, 0, z - 4), rise = SIMD3<Float>(0, height, 0), across = SIMD3<Float>(-16, 0, 0)
            part.quad([near, far, far + rise, near + rise], x: 48 + step * 4, y: 80 - Int(height), width: 4, height: Int(height))
            part.quad([far + across, near + across, near + across + rise, far + across + rise], x: 60 - step * 4, y: 80 - Int(height), width: 4, height: Int(height))
        }
        part.box(SIMD3(-8, 0, -8), SIMD3(repeating: 16)) { $0 == .back ? Tile.stoneBrick : $0 == .bottom ? Tile.cobble : nil }
        return part
    }
}
