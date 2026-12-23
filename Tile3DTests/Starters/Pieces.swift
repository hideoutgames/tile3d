import simd
@testable import Tile3D

/// Tiles of the set by name.
enum Tile {
    static let grassTop = Skin(0, 0), grassSide = Skin(0, 1), dirt = Skin(0, 2), stonyDirt = Skin(1, 2)
    static let snowTop = Skin(1, 0), sandTop = Skin(2, 0), sandSide = Skin(2, 1), sandstone = Skin(2, 2)
    static let water = Skin(3, 0), waterSide = Skin(3, 1), deepWater = Skin(3, 2)
    static let rockTop = Skin(4, 0), rock = Skin(4, 1), darkRock = Skin(4, 2)
    static let logEnd = Skin(5, 0), bark = Skin(5, 1), mossyBark = Skin(5, 2)
    static let crateTop = Skin(6, 0), crate = Skin(6, 1), crateBottom = Skin(6, 2), barrelTop = Skin(7, 0)
    static func path(_ column: Int, _ row: Int) -> Skin { Skin(column, 3 + row) }
    /// Wood with its grain upright, four pixels wide, and lying down, two pixels high.
    static let post = Skin(0, 7), board = Skin(5, 4, 0, 1)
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

    // Leaves with loose edges, water and beach
    static let ivy = Skin(7, 16)
    static let shallow = Skin(0, 17), shore = Skin(1, 17), seaTop = Skin(2, 17), seaMiddle = Skin(3, 17), seaBottom = Skin(4, 17), seaFloor = Skin(5, 17)
    static let weed = Skin(6, 17), fish = Skin(7, 17)
    static let wetSand = Skin(0, 18), shells = Skin(1, 18), frond = Skin(2, 18), frondTip = Skin(3, 18), palmBark = Skin(4, 18), foam = Skin(5, 18)
    static let rope = Skin(6, 18), leather = Skin(6, 18, 0, 8), glow = Skin(6, 18, 8, 8)
    // Garden
    static let soil = Skin(0, 19), cabbage = Skin(1, 19), carrots = Skin(2, 19), tomatoes = Skin(3, 19), mat = Skin(4, 19)
    static let firewood = Skin(5, 19), smoke = Skin(6, 19), reeds = Skin(7, 19), lily = Skin(7, 20)
    // Castle
    static let archTop = Skin(0, 20), archBottom = Skin(0, 21), bannerTop = Skin(1, 20), bannerBottom = Skin(1, 21)
    static let slit = Skin(2, 20), archWindow = Skin(2, 21), quoin = Skin(3, 20), cornice = Skin(4, 20)
    static let ashlar = [Skin(5, 20), Skin(6, 20), Skin(5, 21)]
    static let paving = Skin(4, 21), flag = Skin(6, 21), flame = Skin(7, 21)
    /// A corner of grass that reaches into a path: at the top left, top right, bottom left and bottom right.
    static let pathCorners = [Skin(0, 22), Skin(1, 22), Skin(2, 22), Skin(3, 22)]
    static let sunflower = Skin(4, 22), wheat = Skin(5, 22), blueFlowers = Skin(6, 22), clover = Skin(7, 22)
    // Second versions, so that large areas do not repeat
    static let oldRoof = Skin(0, 23), oldSlate = Skin(1, 23), calmGrass = Skin(2, 23), calmSand = Skin(3, 23), calmWater = Skin(4, 23)
    static let boulderTop = Skin(3, 21), boulder = Skin(7, 18), boulderShade = Skin(5, 23), gravel = Skin(6, 23), darkPlanks = Skin(7, 23)
}

/// Things that several starter models share, and that the library offers on their own. They stand on the ground at the origin.
enum Piece {
    // MARK: Things

    static func crate(_ size: Float = 16) -> Sculptor {
        var part = Sculptor()
        part.box(SIMD3(-size / 2, 0, -size / 2), SIMD3(repeating: size)) { $0 == .top ? Tile.crateTop : $0 == .bottom ? Tile.crateBottom : Tile.crate }
        return part
    }

    /// Eight sided, with a belly that is as wide as a tile.
    static func barrel() -> Sculptor {
        var part = Sculptor()
        let rings = [(Float(6.8), Float(0)), (7.9, 5), (7.9, 11), (6.8, 16)].map { Sculptor.ring(8, $0, y: $1, turn: 0.5) }
        for (level, top) in [11, 5, 0].enumerated() {
            part.band(rings[level], rings[level + 1]) { Skin(7, 1, $0 % 2 == 0 ? 5 : 1, top) }
        }
        part.face(rings[3], Skin(7, 0, 1, 1))
        part.face(rings[0].reversed(), Skin(7, 2, 1, 1))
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
        for (corners, x, y) in [([0, 1, 4, 3], 1, 6), ([1, 2, 5, 4], 8, 6), ([3, 4, 7, 6], 1, 1), ([4, 5, 8, 7], 8, 1)] {
            body.face(corners.map { heap[$0] }, Skin(0, 13, x, y))
        }
        // From the front edge over the top to the back edge, as z and y.
        let profile: [SIMD2<Float>] = [SIMD2(6, top), SIMD2(6, top + 3), SIMD2(3, top + 6), SIMD2(-3, top + 6), SIMD2(-6, top + 3), SIMD2(-6, top)]
        let strips: [(row: Int, y: Int, height: Int)] = [(10, 2, 3), (9, 11, 4), (9, 5, 6), (9, 1, 4), (11, 2, 3)]
        for (index, strip) in strips.enumerated() {
            let a = profile[index], b = profile[index + 1]
            lid.face([SIMD3(-8, a.y, a.x), SIMD3(8, a.y, a.x), SIMD3(8, b.y, b.x), SIMD3(-8, b.y, b.x)], Skin(0, strip.row, 0, strip.y))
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

    /// Stones around crossed logs. The flames are a part of their own, so that they can flicker.
    static func campfire() -> (base: Sculptor, flames: Sculptor) {
        var base = Sculptor(), flames = Sculptor()
        for index in 0..<7 {
            let angle = Float(index) / 7 * 2 * .pi
            base.add(pebble(6, height: 4, salt: UInt64(index) + 60), at: SIMD3(cos(angle) * 9, 0, sin(angle) * 9))
        }
        base.add(log(1, radius: 2.4), at: SIMD3(0, 0, -1))
        base.add(log(1, radius: 2.4), at: SIMD3(0, 1.5, 0), quarters: 1)
        // Four flames that lean against each other catch more light than upright ones.
        for side in [BlockSide.front, .right, .back, .left] {
            let (right, _) = Sculptor.axes(side), out = cross(right, SIMD3(0, 1, 0)), low = out * 5 + SIMD3(0, 2, 0), up = simd_normalize(SIMD3(0, 15, 0) - out * 5) * 16
            flames.face([low - right * 8, low + right * 8, low + right * 8 + up, low - right * 8 + up], Tile.flame)
        }
        return (base, flames)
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
        part.box(SIMD3(-7, 0, -7), SIMD3(14, 13, 14)) { $0 == .top ? Skin(1, 9, 1, 1) : $0 == .front ? Skin(1, 10, 1, 1) : Skin(1, 11, 1, 1) }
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
