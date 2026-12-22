import simd
@testable import Tile3D

extension Piece {
    // MARK: Parts of a house

    /// An arched door in a frame that is a little deeper than the wall around it. The outside is at the front, and the hinges are on the left.
    static func doorway(wall: Float = 3) -> (frame: Sculptor, door: Sculptor) {
        var frame = Sculptor(), door = Sculptor()
        let deep = wall + 2, back = -deep / 2
        for x in [Float(-9), 7] { frame.beam(SIMD3(x, 0, back), SIMD3(2, 28, deep), .dark, without: [.bottom, .top]) }
        frame.beam(SIMD3(-11, 28, back), SIMD3(22, 3, deep), .dark)
        frame.beam(SIMD3(-7, -1, back), SIMD3(14, 1, deep), .dark, without: [.left, .right, .bottom])
        // Small blocks fill the corners above the arch.
        for step in 0..<4 {
            let wide = Float(4 - step), y = Float(27 - step)
            frame.beam(SIMD3(-7, y, back + 1), SIMD3(wide, 1, wall), .dark, without: [.top, .left])
            frame.beam(SIMD3(7 - wide, y, back + 1), SIMD3(wide, 1, wall), .dark, without: [.top, .right])
        }
        door.cutout(PixelRect(x: 1, y: 320, width: 14, height: 28), origin: SIMD3(-7, 0, 1), right: .right)
        return (frame, door)
    }

    /// A door that can stand in front of any wall.
    static func door() -> Sculptor {
        var part = Sculptor()
        let parts = doorway()
        part.add(parts.frame, at: SIMD3(0, 3, -0.5))
        part.add(parts.door, at: SIMD3(0, 3, -0.5))
        part.box(SIMD3(-9, 0, -3), SIMD3(18, 2, 8)) { $0 == .bottom ? nil : Tile.stoneCap }
        return part
    }

    /// The frame of a window that is 16 pixels wide and high. It starts at the wall, whose outside is at zero, and goes through it.
    static func windowFrame(wall: Float) -> Sculptor {
        var part = Sculptor()
        let deep = wall + 2
        for x in [Float(-10), 8] { part.beam(SIMD3(x, 0, -wall - 1), SIMD3(2, 16, deep), .dark, without: [.top, .bottom]) }
        part.beam(SIMD3(-11, 16, -wall - 1), SIMD3(22, 3, deep), .dark)
        part.beam(SIMD3(-11, -2, -wall - 1), SIMD3(22, 2, deep + 1), .dark)
        return part
    }

    /// Bars with four panes between them.
    static func sash() -> Sculptor {
        var part = Sculptor()
        part.cutout(PixelRect(x: 16, y: 464, width: 16, height: 16), origin: SIMD3(-8, 0, 0), right: .right)
        return part
    }

    /// Hinged on the outside of a wall. The heart is cut out.
    static func shutters() -> Sculptor {
        var part = Sculptor()
        for x in [Float(-19), 11] {
            part.cutout(PixelRect(x: 48, y: 464, width: 8, height: 16), origin: SIMD3(x, 0, 1), right: .right)
            part.beam(SIMD3(x, 2, 1), SIMD3(8, 1, 1), .dark, without: [.back])
            part.beam(SIMD3(x, 13, 1), SIMD3(8, 1, 1), .dark, without: [.back])
        }
        return part
    }

    /// A box with flowers that look over its edge. It hangs on the front of a wall.
    static func flowerBox() -> (box: Sculptor, flowers: Sculptor) {
        var box = Sculptor(), flowers = Sculptor()
        box.beam(SIMD3(-9, 0, 0), SIMD3(18, 5, 6), without: [.back, .top])
        for x in [Float(-9), 7] { box.picture(SIMD3(x, 4, 6), right: .right, up: -.forward, width: x < 0 ? 16 : 2, height: 6, Art(Tile.dirt)) }
        for x in [Float(-7), 5] { box.beam(SIMD3(x, -3, 0), SIMD3(2, 3, 4), .dark, without: [.back, .top]) }
        for (z, row, isMirrored) in [(Float(1.5), 0, false), (3.5, 8, false), (5.5, 0, true)] {
            flowers.picture(SIMD3(z == 3.5 ? -7 : -9, 3, z), right: .right, up: .up, width: 16, height: 8, .room(0, 5, 0, row).mirrored(isMirrored))
        }
        return (box, flowers)
    }

    /// A lit window with shutters and flowers. Its back is flat, to hang on a wall.
    static func window() -> Sculptor {
        var part = Sculptor()
        let box = flowerBox()
        part.add(windowFrame(wall: -1), at: SIMD3(0, 8, 0))
        part.box(SIMD3(-8, 8, 0), SIMD3(16, 16, 1)) { $0 == .front ? .room(4, 6) : $0 == .back ? Art(Tile.planks) : nil }
        part.add(sash(), at: SIMD3(0, 8, 2))
        part.add(shutters(), at: SIMD3(0, 8, 0))
        part.add(box.box, at: SIMD3(0, 3, 0))
        part.add(box.flowers, at: SIMD3(0, 3, 0))
        return part
    }

    /// One tile of a wall, two tiles high.
    static func wall() -> Sculptor {
        var part = Sculptor()
        part.box(SIMD3(-8, 0, -3), SIMD3(16, 5, 6)) { $0 == .bottom ? nil : Tile.stoneCap }
        for (y, row) in [(Float(5), 2), (21, 0)] {
            part.box(SIMD3(-8, y, -2), SIMD3(16, 16, 4)) { side in
                switch side {
                case .front, .back: Tile.plaster(1, row)
                case .top: row == 0 ? Skin(0, 6, 0, 0) : nil
                case .bottom: nil
                case .left, .right: Skin(0, 6 + row, 0, 0)
                }
            }
        }
        return part
    }

    // MARK: Furniture

    static func table() -> Sculptor {
        var part = Sculptor()
        part.beam(SIMD3(-14, 13, -9), SIMD3(28, 2, 18))
        for x in [Float(-13), 10] { for z in [Float(-8), 5] { part.beam(SIMD3(x, 0, z), SIMD3(3, 13, 3), without: [.top, .bottom]) } }
        for z in [Float(-7), 6] { part.beam(SIMD3(-10, 10, z), SIMD3(20, 3, 1), .dark, without: [.top, .left, .right]) }
        for x in [Float(-12), 11] { part.beam(SIMD3(x, 10, -5), SIMD3(1, 3, 10), .dark, without: [.top, .front, .back]) }
        return part
    }

    static func stool() -> Sculptor {
        var part = Sculptor()
        part.beam(SIMD3(-5, 8, -5), SIMD3(10, 2, 10))
        for x in [Float(-4), 2] { for z in [Float(-4), 2] { part.beam(SIMD3(x, 0, z), SIMD3(2, 8, 2), without: [.top, .bottom]) } }
        for z in [Float(-3.5), 2.5] { part.beam(SIMD3(-2, 3, z), SIMD3(4, 1, 1), .dark, without: [.left, .right]) }
        return part
    }

    /// With a back and a cushion. It faces the front.
    static func chair() -> Sculptor {
        var part = Sculptor()
        part.beam(SIMD3(-5, 8, -5), SIMD3(10, 2, 10))
        for x in [Float(-5), 3] {
            part.beam(SIMD3(x, 0, 3), SIMD3(2, 8, 2), without: [.top, .bottom])
            part.beam(SIMD3(x, 0, -5), SIMD3(2, 8, 2), without: [.top, .bottom])
            part.beam(SIMD3(x, 10, -5), SIMD3(2, 14, 2), without: [.bottom])
        }
        part.beam(SIMD3(-3, 4, 3.5), SIMD3(6, 1, 1), .dark, without: [.left, .right])
        for x in [Float(-4.5), 3.5] { part.beam(SIMD3(x, 3, -3), SIMD3(1, 1, 6), .dark, without: [.front, .back]) }
        for (y, tall) in [(Float(12), Float(2)), (16, 2)] { part.beam(SIMD3(-3, y, -4.5), SIMD3(6, tall, 1), without: [.left, .right]) }
        part.beam(SIMD3(-3, 20, -5), SIMD3(6, 5, 2), without: [.left, .right])
        part.box(SIMD3(-4, 10, -3), SIMD3(8, 1, 7), around: .cushion.moved(0, 7), top: .cushion, without: [.bottom])
        return part
    }

    /// Every book is a block of its own. It stands with its back against a wall.
    static func bookshelf() -> Sculptor {
        var part = Sculptor()
        for x in [Float(-9), 7] { part.beam(SIMD3(x, 0, 0), SIMD3(2, 34, 9), without: [.top, .bottom]) }
        part.beam(SIMD3(-10, 34, 0), SIMD3(20, 2, 10))
        part.beam(SIMD3(-7, 0, 1), SIMD3(14, 34, 1), .dark, without: [.left, .right, .top, .bottom, .back])
        for (x, y, width, height) in [(Float(-7), Float(0), 2, 16), (9, 16, 16, 16), (-7, 16, 2, 16), (9, 32, 16, 2), (-7, 32, 2, 2)] {
            part.picture(SIMD3(x, y, 0), right: -.right, up: .up, width: width, height: height, Wood.warm.boards.turned())
        }
        for y in [Float(0), 11, 23] { part.beam(SIMD3(-7, y, 2), SIMD3(14, 2, 6), without: [.left, .right, .back]) }
        // Books from the left to the right: how wide and high they are, and how far they stand back.
        let rows: [(y: Float, books: [(wide: Int, high: Int, inset: Float, color: Int)])] = [
            (25, [(2, 7, 0, 0), (2, 6, 1, 1), (3, 7, 0, 2), (1, 5, 1, 3), (2, 6, 0, 4)]),
            (13, [(3, 8, 0, 1), (2, 7, 1, 3), (2, 7, 0, 0), (1, 6, 0, 2), (2, 8, 1, 4), (3, 6, 0, 0)]),
            (2, [(2, 6, 1, 2), (3, 8, 0, 4), (2, 7, 0, 1), (2, 8, 0, 3)])
        ]
        var spine = 0
        for row in rows {
            var x: Float = -7
            for book in row.books {
                let size = SIMD3(Float(book.wide), Float(book.high), 5 - book.inset), cover = Art.covers.moved(book.color * 5, 0)
                part.box(SIMD3(x, row.y, 2), size) { side in
                    switch side {
                    case .front: .spines.moved(spine, 8 - book.high)
                    case .top: .pages
                    case .left, .right: cover
                    default: nil
                    }
                }
                x += Float(book.wide)
                spine += book.wide
            }
        }
        // Two lie on their side, and a box keeps what is left.
        part.box(SIMD3(3.5, 25, 2.5), SIMD3(3, 2, 4), around: .covers.moved(5, 2), top: .covers.moved(5, 0), without: [.bottom])
        part.beam(SIMD3(3.5, 2, 2.5), SIMD3(3, 5, 5), .dark, without: [.bottom])
        return part
    }

    /// The head end is at the back.
    static func bed() -> Sculptor {
        var part = Sculptor()
        for x in [Float(-11), 9] {
            part.beam(SIMD3(x, 0, -17), SIMD3(2, 18, 2), without: [.bottom])
            part.beam(SIMD3(x, 0, 15), SIMD3(2, 11, 2), without: [.bottom])
            part.beam(SIMD3(x < 0 ? -10.5 : 9.5, 2, -15), SIMD3(1, 3, 30), .dark, without: [.front, .back])
        }
        // An arched board at the head, with a heart in the middle
        part.beam(SIMD3(-9, 3, -16.5), SIMD3(18, 13, 1), without: [.left, .right])
        part.beam(SIMD3(-7, 16, -16.5), SIMD3(14, 2, 1), without: [.bottom])
        part.beam(SIMD3(-4, 18, -16.5), SIMD3(8, 1, 1), without: [.bottom])
        part.cutout(PixelRect(x: 57, y: 432, width: 5, height: 5), hasBack: false, origin: SIMD3(-2.5, 12, -14.5), right: .right)
        part.beam(SIMD3(-9, 3, 15.5), SIMD3(18, 5, 1), without: [.left, .right])
        part.beam(SIMD3(-9, 8, 15), SIMD3(18, 2, 2), without: [.left, .right])
        // Mattress and pillow
        part.linen(SIMD3(-10, 4, -15), SIMD3(20, 5, 8), without: [.front, .back, .bottom])
        part.box(SIMD3(-8, 9, -14), SIMD3(16, 3, 6), around: .pillowSide, top: .pillow, without: [.bottom])
        // The quilt hangs down on both sides, and the sheet is turned over it.
        part.picture(SIMD3(-11, 10, 15), right: .right, up: -.forward, width: 22, height: 18, .quilt)
        part.picture(SIMD3(11, 5, 15), right: -.forward, up: .up, width: 18, height: 5, .quilt.moved(0, 18))
        part.picture(SIMD3(-11, 5, -3), right: .forward, up: .up, width: 18, height: 5, .quilt.moved(4, 18))
        part.linen(SIMD3(-11, 5, -7), SIMD3(22, 6, 4), without: [.bottom])
        return part
    }

    /// Large leaves that bend down at their tips, in a clay pot.
    static func pot() -> Sculptor {
        var part = Sculptor()
        func ring(_ y: Float) { part.rim(from: SIMD2(-5, -5), to: SIMD2(5, 5), y: y, inset: 1, x: Art.potRim.x, line: Art.potRim.y) }
        part.box(SIMD3(-5, 0, -5), SIMD3(10, 1, 10), around: .potRim, without: [.bottom, .top])
        ring(1)
        part.box(SIMD3(-4, 1, -4), SIMD3(8, 6, 8), around: .pot, without: [.bottom, .top])
        part.box(SIMD3(-5, 7, -5), SIMD3(10, 2, 10), around: .potRim, bottom: .pot, without: [.top])
        ring(9)
        part.picture(SIMD3(-4, 8, 4), right: .right, up: -.forward, width: 8, height: 8, Art(Tile.dirt))
        // Three rounds of leaves. The upper ones are steeper.
        let rounds: [(count: Int, start: Float, steep: Float, bend: Float, y: Float)] = [(5, 0.2, 52, -30, 8), (5, 0.8, 68, -2, 9), (3, 0.4, 80, 36, 11)]
        for round in rounds {
            for index in 0..<round.count {
                let angle = (Float(index) / Float(round.count) + round.start / Float(round.count)) * 2 * .pi, out = SIMD3(sin(angle), 0, cos(angle)), right = SIMD3(cos(angle), 0, -sin(angle))
                func way(_ degrees: Float) -> SIMD3<Float> { out * cos(degrees * .pi / 180) + .up * sin(degrees * .pi / 180) }
                let foot = SIMD3(0, round.y, 0), middle = foot + way(round.steep) * 7, isMirrored = index % 2 == 1
                part.picture(foot - right * 6, right: right, up: way(round.steep), width: 12, height: 7, .room(3, 4, 2, 7).mirrored(isMirrored))
                part.picture(middle - right * 6, right: right, up: way(round.bend), width: 12, height: 7, .room(3, 4, 2, 0).mirrored(isMirrored))
            }
        }
        return part
    }

    /// Everything the library offers.
    static func object(_ object: StarterObject) -> Sculptor {
        switch object {
        case .door: return door()
        case .window: return window()
        case .wall: return wall()
        case .stairs: return stairs()
        case .fence: return fence()
        case .lamp: return lamp()
        case .sign: return sign()
        case .tree: return tree(radius: 22, salt: 21)
        case .blossomTree: return tree(blossoms: true, radius: 22, salt: 5)
        case .pine: return pine([17, 14, 11, 8])
        case .bush: return bush()
        case .rock: return rock(2, 2, height: 16, salt: 30)
        case .mushroom: return mushroom()
        case .log: return log()
        case .cloud: return cloud()
        case .campfire:
            var part = campfire().base
            part.add(campfire().flames)
            return part
        case .crate: return crate()
        case .barrel: return barrel()
        case .chest:
            var part = chest().body
            part.add(chest().lid)
            return part
        case .pumpkin: return pumpkin()
        case .table: return table()
        case .stool: return stool()
        case .bookshelf: return bookshelf()
        case .bed: return bed()
        case .pot: return pot()
        }
    }
}
