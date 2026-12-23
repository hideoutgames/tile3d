import simd
@testable import Tile3D

/// Fire and light, and what belongs to them.
extension Piece {
    // MARK: Fireplace

    /// Stands with its back against a wall that is 48 pixels high and 5 thick, and goes on behind and above it. Alone, it ends where the
    /// wall does and has a back of its own.
    static func fireplaceParts(isAlone: Bool = false) -> [Thing.Part] {
        var stones = Sculptor(), mantel = Sculptor(), chimney = Sculptor()
        // The hearth is one large slab.
        masonry(&stones, SIMD3(-18, 0, -9), SIMD3(36, 2, 18), without: [.back, .bottom, .front, .left, .right])
        for (origin, right, width) in [(SIMD3<Float>(-18, 0, 9), SIMD3<Float>(1, 0, 0), 36), (SIMD3(18, 0, 9), SIMD3(0, 0, -1), 18), (SIMD3(-18, 0, -9), SIMD3(0, 0, 1), 18), (SIMD3(18, 0, -9), SIMD3(-1, 0, 0), 36)] {
            for start in stride(from: 0, to: width, by: 16) {
                stones.picture(origin + right * Float(start), right: right, up: .up, width: min(16, width - start), height: 2, .slabEdge.moved(start % 32, 0))
            }
        }
        for x in [Float(-16), 8] { masonry(&stones, SIMD3(x, 2, -9), SIMD3(8, 19, 10), without: [.back, .bottom, .top, x < 0 ? .right : .left], shift: x < 0 ? 0 : 1) }
        // Inside, everything is black with soot and red from the fire.
        stones.picture(SIMD3(-8, 2, -8), right: .right, up: .up, width: 16, height: 16, .soot)
        stones.picture(SIMD3(-8, 2, 1), right: -.forward, up: .up, width: 9, height: 16, .soot.moved(7, 0))
        stones.picture(SIMD3(8, 2, -8), right: .forward, up: .up, width: 9, height: 16, .soot)
        // A lintel with a keystone
        stones.box(SIMD3(-8, 17, -8), SIMD3(16, 4, 9)) { $0 == .front ? .lintel : $0 == .bottom ? .soot : nil }
        stones.box(SIMD3(-2, 16, 1), SIMD3(4, 5, 1), around: .keystone, bottom: .keystone.moved(0, 4), without: [.back])

        mantel.beam(SIMD3(-19, 21, -9), SIMD3(38, 3, 14), .dark)
        for x in [Float(-14), 10] { mantel.beam(SIMD3(x, 17, 1), SIMD3(4, 4, 2), .dark, without: [.back, .top]) }

        masonry(&chimney, SIMD3(-14, 24, -9), SIMD3(28, 5, 8), shift: 1)
        masonry(&chimney, SIMD3(-11, 29, -9), SIMD3(22, 19, 7))
        guard !isAlone else {
            for (y, wide, tall) in [(Float(2), 32, 19), (24, 28, 5), (29, 22, 19)] {
                chimney.wall(SIMD3(Float(wide) / 2, y, -9), right: -.right, width: wide, height: tall) { column, row in Art(Tile.stoneBrick).mirrored((column + row) % 2 == 1) }
            }
            return [.init("Hearth", stones), .init("Mantel", mantel), .init("Chimney", chimney)]
        }
        // Outside, and above the wall
        masonry(&chimney, SIMD3(-10, -4, -21), SIMD3(20, 52, 7), without: [.front, .bottom], shift: 2)
        masonry(&chimney, SIMD3(-9, 48, -20), SIMD3(18, 7, 16), without: [.top, .bottom])
        masonry(&chimney, SIMD3(-11, 55, -22), SIMD3(22, 2, 20), without: [], isSmooth: true)
        for x in [Float(-7), 2] {
            chimney.box(SIMD3(x, 57, -15), SIMD3(5, 4, 5), around: .chimneyPot, top: .chimneyPotTop, without: [.bottom])
        }
        return [.init("Hearth", stones), .init("Mantel", mantel), .init("Chimney", chimney)]
    }

    /// Stone all around. Large faces are blocks with joints, and level ones are smooth.
    private static func masonry(_ part: inout Sculptor, _ corner: SIMD3<Float>, _ size: SIMD3<Float>, without open: Set<BlockSide> = [.back, .bottom], shift: Int = 0, isSmooth: Bool = false) {
        for side in BlockSide.allCases where !open.contains(side) {
            let (right, up) = Sculptor.axes(side)
            part.wall(corner + side.corners[0] * size, right: right, up: up, width: Int(dot(simd_abs(right), size)), height: Int(dot(simd_abs(up), size))) { column, row in
                let isTurned = (column + row + shift) % 2 == 1
                if isSmooth || side == .top || side == .bottom { return Art(Tile.boulderTop).mirrored(isTurned) }
                return Art((column + row * 2 + shift) % 3 == 1 ? Tile.quoin : Tile.stoneBrick).mirrored(isTurned)
            }
        }
    }

    // MARK: Fire

    /// Pictures of flames, the largest one first. They stand on their bottom edge.
    private static let flames = [PixelRect(x: 0, y: 384, width: 16, height: 16), PixelRect(x: 17, y: 387, width: 13, height: 13), PixelRect(x: 32, y: 391, width: 9, height: 9)]
    private static let candleFlame = PixelRect(x: 42, y: 394, width: 3, height: 6)

    /// A flame that turns around the middle of its foot.
    private static func flame(_ name: String, _ picture: PixelRect, at place: SIMD3<Float>, quarters: Int = 0) -> Thing.Part {
        var part = Sculptor(), turned = Sculptor()
        part.cutout(picture, origin: SIMD3(-Float(picture.width) / 2, 0, 0.5), right: .right)
        turned.add(part, quarters: quarters)
        return .init(name, turned, at: place)
    }

    /// Burning logs for a hearth, with light that falls on the stone in front of them.
    static func fire() -> [Thing.Part] {
        var glow = Sculptor()
        glow.picture(SIMD3(-12, 0.1, 10), right: .right, up: -.forward, width: 24, height: 6, .glow)
        return [
            .init("Logs", hearthLogs()), .init("Glow", glow), flame("Flame 1", flames[0], at: SIMD3(0, 1, -3)), flame("Flame 2", flames[1], at: SIMD3(1, 2, 0)),
            flame("Flame 3", flames[2], at: SIMD3(-2, 2, 2))
        ]
    }

    /// Flames that stand across each other, so that the fire is as full from every side.
    static func campfireParts() -> [Thing.Part] {
        [
            .init("Logs", campfire()), flame("Flame 1", flames[0], at: SIMD3(0, 3, 0)), flame("Flame 2", flames[1], at: SIMD3(0, 3, 0), quarters: 1),
            flame("Flame 3", flames[2], at: SIMD3(-2, 2, 4)), flame("Flame 4", flames[2], at: SIMD3(4, 2, -2), quarters: 1)
        ]
    }

    /// Logs on a bed of embers.
    private static func hearthLogs() -> Sculptor {
        var part = Sculptor()
        part.box(SIMD3(-8, 0, -5), SIMD3(16, 1, 9), around: .ash, top: .embers, without: [.bottom])
        log(&part, SIMD3(-7, 1, -4), length: 14)
        log(&part, SIMD3(-7, 1, 0), length: 13)
        log(&part, SIMD3(-2, 4, -5), length: 9, isTurned: true)
        return part
    }

    /// A split piece of wood along x, or along z.
    private static func log(_ part: inout Sculptor, _ corner: SIMD3<Float>, length: Float, isTurned: Bool = false) {
        let kind = Int(abs(corner.x * 3 + corner.y * 5 + corner.z)) % 3, bark = Art.bark.moved(0, kind * 3)
        part.box(corner, isTurned ? SIMD3(3, 3, length) : SIMD3(length, 3, 3)) { side in
            switch side {
            case .left, .right: isTurned ? bark : .logEnd.moved(kind * 3, 0)
            case .front, .back: isTurned ? .logEnd.moved(kind * 3, 0) : bark
            case .top, .bottom: isTurned ? bark.turned() : bark
            }
        }
    }

    /// Firewood in a pile, with the ends to the front.
    static func firewood() -> Sculptor {
        var part = Sculptor()
        for (row, count) in [3, 3, 2, 1].enumerated() {
            for index in 0..<count {
                log(&part, SIMD3(Float(index) * 3 - 4.5 + Float(3 - count) * 1.5, Float(row) * 3, -5), length: Float(9 + (index * 2 + row) % 3), isTurned: true)
            }
        }
        return part
    }

    // MARK: Lights

    /// Wax in a small brass dish with a handle.
    static func candle() -> [Thing.Part] {
        var part = Sculptor()
        part.box(SIMD3(-2.5, 0, -2.5), SIMD3(5, 1, 5), around: .brass, top: .dish, without: [.bottom])
        part.box(SIMD3(-1, 1, -1), SIMD3(2, 6, 2), around: .wax, top: .waxTop, without: [.bottom])
        part.box(SIMD3(2.5, 0, -0.5), SIMD3(2, 1, 1), around: .brass, top: .brass, without: [.left, .bottom])
        return [.init("Candle", part), flame("Flame", candleFlame, at: SIMD3(0, 7, 0))]
    }

    /// A lantern that hangs from an arm. The hook is at the origin, and the wall 5 pixels behind it.
    static func lantern() -> (arm: Sculptor, light: Sculptor) {
        var arm = Sculptor(), light = Sculptor()
        arm.box(SIMD3(-0.5, 1, -4), SIMD3(1, 1, 6), around: .iron, top: .iron, bottom: .iron, without: [.back])
        arm.box(SIMD3(-1.5, -4, -5), SIMD3(3, 7, 1), around: .iron, top: .iron, bottom: .iron)
        arm.box(SIMD3(-0.5, -1, -4), SIMD3(1, 2, 1), around: .iron, bottom: .iron, without: [.back, .top])
        light.box(SIMD3(-0.5, -2, -0.5), SIMD3(1, 3, 1), around: .iron, without: [.bottom, .top])
        light.box(SIMD3(-1.5, -3, -1.5), SIMD3(3, 1, 3), around: .iron, top: .iron, without: [.bottom])
        light.box(SIMD3(-2.5, -4, -2.5), SIMD3(5, 1, 5), around: .iron, top: .lanternPlate, bottom: .iron)
        light.box(SIMD3(-2, -9, -2), SIMD3(4, 5, 4), around: .lantern, without: [.top, .bottom])
        light.box(SIMD3(-2.5, -10, -2.5), SIMD3(5, 1, 5), around: .iron, top: .lanternPlate, bottom: .lanternPlate)
        return (arm, light)
    }
}
