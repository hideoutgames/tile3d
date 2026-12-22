import simd
@testable import Tile3D

extension Piece {
    // MARK: Parts of a house

    /// A door in its frame that can stand in front of any wall.
    static func door(green: Bool = false) -> Sculptor {
        var part = Sculptor()
        let column = green ? 4 : 3
        // The lower half ends right above the painted step, and the upper half starts below the rounded corners.
        for side in [BlockSide.front, .back] {
            let (right, up) = Sculptor.axes(side), out = cross(right, up)
            let start = SIMD3(0, 2, 0) + out * (out.z > 0 ? 2 : 1) - right * 7
            part.panel(start, right: right, up: up, width: 14, height: 14) { _, _ in Skin(column, 8, 1, 0) }
            part.panel(start + up * 14, right: right, up: up, width: 14, height: 13) { _, _ in Skin(column, 7, 1, 3) }
        }
        part.box(SIMD3(-7, 2, -1), SIMD3(14, 27, 3)) { $0 == .left || $0 == .right ? Skin(0, 7, 0, 0) : $0 == .top ? Skin(0, 6, 1, 1) : nil }
        part.box(SIMD3(-9, 0, -3), SIMD3(18, 2, 8)) { $0 == .bottom ? nil : Tile.stoneCap }
        part.box(SIMD3(4, 11, 2), SIMD3(2, 2, 1)) { $0 == .back ? nil : Skin(4, 9, 3, 3) }
        return part
    }

    /// A lit window with shutters and flowers. Its back is flat, to hang on a wall.
    static func window() -> Sculptor {
        var part = Sculptor()
        part.box(SIMD3(-5, 4, 0), SIMD3(10, 11, 1)) { side in
            switch side {
            case .front: Skin(4, 6, 3, 2)
            case .back: Tile.planks
            default: Skin(0, 7, 0, 0)
            }
        }
        for (x, flipped) in [(Float(-8), false), (5, true)] {
            part.box(SIMD3(x, 3, 0), SIMD3(3, 13, 2)) { side in
                switch side {
                case .front: Skin(4, 6, flipped ? 13 : 0, 1)
                case .back: Tile.planks
                default: Skin(4, 6, 0, 1)
                }
            }
        }
        part.box(SIMD3(-6, 0, 0), SIMD3(12, 4, 4)) { $0 == .top ? Skin(0, 2, 2, 2) : Tile.planks }
        // Blossoms look over the edge of the box.
        for (x, z, width, height, skin) in [(Float(-6), Float(2), 5, 6, Skin(1, 12, 5, 1)), (1, 2, 5, 6, Skin(1, 12, 5, 1)), (-2, 3, 4, 4, Skin(2, 12, 11, 5))] {
            part.quad([SIMD3(x, 4, z), SIMD3(x + Float(width), 4, z), SIMD3(x + Float(width), 4 + Float(height), z), SIMD3(x, 4 + Float(height), z)],
                      x: skin.column * 16 + skin.dx, y: skin.row * 16 + skin.dy, width: width, height: height)
        }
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
        part.box(SIMD3(-14, 12, -9), SIMD3(28, 3, 18)) { _ in Tile.planks }
        for x in [Float(-12), 9] { for z in [Float(-7), 4] {
            part.box(SIMD3(x, 0, z), SIMD3(3, 12, 3)) { $0 == .top || $0 == .bottom ? nil : Skin(0, 7, 0, 0) }
        } }
        return part
    }

    static func stool() -> Sculptor {
        var part = Sculptor()
        part.box(SIMD3(-5, 7, -5), SIMD3(10, 2, 10)) { _ in Tile.planks }
        for x in [Float(-4), 2] { for z in [Float(-4), 2] {
            part.box(SIMD3(x, 0, z), SIMD3(2, 7, 2)) { $0 == .top || $0 == .bottom ? nil : Skin(0, 7, 0, 0) }
        } }
        return part
    }

    /// Stands with its back against a wall.
    static func bookshelf() -> Sculptor {
        var part = Sculptor()
        for y in [Float(0), 16] {
            part.box(SIMD3(-8, y, 0), SIMD3(16, 16, 8)) { side in
                switch side {
                case .front: Tile.books
                case .top: y > 0 ? Tile.planks : nil
                case .bottom: nil
                default: Tile.planks
                }
            }
        }
        return part
    }

    /// The head end is at the back.
    static func bed() -> Sculptor {
        var part = Sculptor()
        part.box(SIMD3(-11, 0, -17), SIMD3(22, 14, 2)) { $0 == .bottom ? nil : Tile.planks }
        part.box(SIMD3(-11, 0, 15), SIMD3(22, 9, 2)) { $0 == .bottom ? nil : Tile.planks }
        part.box(SIMD3(-10, 2, -15), SIMD3(20, 4, 30)) { $0 == .left || $0 == .right ? Tile.planks : nil }
        part.box(SIMD3(-10, 6, -15), SIMD3(20, 3, 30)) { $0 == .bottom || $0 == .front || $0 == .back ? nil : Tile.snowTop }
        part.box(SIMD3(-8, 9, -14), SIMD3(16, 3, 7)) { $0 == .bottom ? nil : Skin(1, 0, 0, 4) }
        part.box(SIMD3(-11, 5, -4), SIMD3(22, 5, 19)) { $0 == .top ? Skin(5, 14, 0, 3) : $0 == .bottom || $0 == .front ? nil : Skin(1, 13, 0, 3) }
        return part
    }

    static func pot() -> Sculptor {
        var part = Sculptor()
        part.taper(.zero, bottom: SIMD2(7, 7), top: SIMD2(10, 10), height: 8, skin: Skin(4, 4, 3, 0), cap: Tile.dirt)
        part.plant(SIMD3(0, 8, 0), Tile.fern)
        return part
    }

    static func campfire() -> Sculptor {
        var part = Sculptor()
        for (angle, salt) in [(Float(0), UInt64(1)), (1.05, 2), (2.1, 3), (3.14, 4), (4.2, 5), (5.25, 6)] {
            part.taper(SIMD3(cos(angle) * 9, 0, sin(angle) * 9).rounded(.toNearestOrAwayFromZero), bottom: SIMD2(6, 6), top: SIMD2(3, 3) + Float(salt % 2), height: 3 + Float(salt % 2), skin: Skin(4, 1, 2, 2), cap: Skin(4, 0, 4, 4))
        }
        part.add(log(1, radius: 2), at: SIMD3(0, 0, 2))
        part.add(log(1, radius: 2), at: SIMD3(1, 1, 0), quarters: 1)
        for (x, z, height, skin) in [(Float(-2), Float(-1), Float(12), Skin(4, 9, 3, 3)), (3, 0, 9, Skin(4, 9, 3, 3)), (0, 2, 6, Skin(3, 11, 6, 6))] {
            part.taper(SIMD3(x, 4, z), bottom: SIMD2(5, 4), top: SIMD2(1, 1), height: height, lean: SIMD2(x < 0 ? 1 : -1, 0), skin: skin)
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
        case .pine: return pine([(17, 8), (14, 6), (11, 4), (8, 0)])
        case .bush: return bush()
        case .rock: return rock(2, 2, height: 16, salt: 30)
        case .mushroom: return mushroom()
        case .log: return log()
        case .cloud: return cloud()
        case .campfire: return campfire()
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
