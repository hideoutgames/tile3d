import simd
@testable import Tile3D

/// A cozy corner of a house, open to the front. The outside of its walls stands in a strip of garden.
enum Room {
    typealias Point = SIMD3<Float>

    /// The floor is six tiles wide and deep. The outside of the walls is `outer` away from the middle.
    private static let half: Float = 48, outer: Float = 53, edge: Float = 64
    /// The garden lies a little lower than the floor.
    private static let ground: Float = -4, bottom: Float = -12
    private static let doorPlace: Float = 15, windowPlace: Float = -30

    static func project() -> Project {
        let cat = Piece.cat(), hearth = Piece.fireplace(), curtains = Piece.curtains(), box = Piece.flowerBox(), lantern = Piece.lantern(), doorway = Piece.doorway(wall: 5)
        // Things on the left wall are built facing the front, and then turned to one side of it.
        let isOutside = 3, isInside = 1
        var project = Scene.project("room", [
            Thing("Cat", at: Point(12, 1, -6), [
                .init("Body", cat.body), .init("Back", cat.back, hinge: Point(0, 3, -1)), .init("Head", cat.head, hinge: Point(3, 1, 2)),
                .init("Ear", cat.ear, hinge: Point(7, 6, 3.5)), .init("Tail", cat.tail, hinge: Point(-7, 0, -3))
            ]),
            Thing("Fireplace", at: Point(20, 0, -39), [.init("Hearth", hearth.stones), .init("Mantel", hearth.mantel), .init("Chimney", hearth.chimney)]),
            Thing("Fire", at: Point(20, 2, -40), [
                .init("Logs", Piece.hearthLogs()), .init("Glow", Piece.glow()), .init("Flame 1", Piece.flame(Piece.flames[0]), at: Point(0, 1, -3)),
                .init("Flame 2", Piece.flame(Piece.flames[1]), at: Point(1, 2, 0)), .init("Flame 3", Piece.flame(Piece.flames[2]), at: Point(-2, 2, 2))
            ]),
            Thing("Firewood", at: Point(43.5, 0, -41), Piece.firewood()),
            Thing("Bed", at: Point(-36, 0, -30), Piece.bed()),
            Thing("Bookshelf", at: Point(-11, 0, -half), Piece.bookshelf()),
            .chest(at: Point(-37, 0, -5)),
            Thing("Rug", at: Point(14, 0, -5), Piece.rug()),
            Thing("Table", at: Point(-8, 0, 35), Piece.table()),
            Thing("Runner", at: Point(-13, 15, 35), Piece.runner()),
            Thing("Chair", at: Point(13, 0, 35), quarters: 3, Piece.chair()),
            candle("Candle", at: Point(-13, 16, 35)),
            Thing("Book", at: Point(-1, 15, 36), quarters: 1, Piece.openBook()),
            Thing("Mug", at: Point(-4, 15, 28.5), Piece.mug()),
            candle("Candle 2", at: Point(6, 24, -38)),
            Thing("Bouquet", at: Point(34, 24, -39), Piece.bouquet()),
            Thing("Painting", at: Point(20, 32, -41), Piece.painting()),
            Thing("Portrait", at: Point(-36, 25, -half), Piece.smallPainting()),
            Thing("Shelf", at: Point(-half, 27, -4), quarters: isInside, [.init("Shelf", Piece.shelf()), .init("Crockery", Piece.crockery().moved(Point(0, 2, 0)))]),
            Thing("Window", at: Point(-outer, 18, windowPlace), quarters: isOutside, [
                .init("Frame", Piece.windowFrame(wall: 5)), .init("Panes", panes()), .init("Shutters", Piece.shutters()),
                .init("Box", box.box.moved(Point(0, -8, 0))), .init("Flowers", box.flowers.moved(Point(0, -8, 0)))
            ]),
            Thing("Curtains", at: Point(-half, 40, windowPlace), quarters: isInside, [
                .init("Rod", curtains.rod), .init("Curtain 1", curtains.left, at: Point(-15, 0, 0)), .init("Curtain 2", curtains.right, at: Point(15, 0, 0))
            ]),
            Thing("Door", at: Point(-(half + outer) / 2, 0, doorPlace), quarters: isOutside, [.init("Frame", doorway.frame), .init("Door", doorway.door, hinge: Point(-7, 0, 0.5))]),
            Thing("Lantern", at: Point(-outer - 5, 31, 34), quarters: isOutside, [.init("Arm", lantern.arm), .init("Light", lantern.light, hinge: .zero)]),
            Thing("Hooks", at: Point(-half, 32, 35), quarters: isInside, Piece.hooks()),
            Thing("Plant", at: Point(-36, 0, 37), Piece.pot()),
            Thing("Wool", at: Point(31, 1, 8), Piece.wool()),
            Thing("Doormat", at: Point(-41, 0, doorPlace), quarters: isInside, doormat()),
            Thing("Garden", [.init("Ground", garden()), .init("Ivy", ivy()), .init("Flowers", flowers())]),
            Thing("Room", [.init("Floor", floor()), .init("Walls", walls()), .init("Beams", beams())])
        ])
        RoomMotion.add(to: &project)
        return project
    }

    /// The flame is a part of its own, so that it can flicker.
    private static func candle(_ name: String, at place: Point) -> Thing {
        Thing(name, at: place, [.init("Candle", Piece.candle()), .init("Flame", Piece.flame(Piece.candleFlame), at: Point(0, 7, 0))])
    }

    private static func doormat() -> Sculptor {
        var part = Sculptor()
        part.picture(Point(-7, 0.5, 5), right: .right, up: -.forward, width: 14, height: 10, Art(Tile.mat).moved(1, 3))
        return part
    }

    /// Bars and glass in the middle of the wall.
    private static func panes() -> Sculptor {
        var part = Sculptor()
        part.add(Piece.sash(), at: Point(0, 0, -2))
        part.picture(Point(-8, 0, -2.5), right: .right, up: .up, width: 16, height: 16, .room(2, 5))
        return part
    }

    // MARK: Floor and walls

    /// Long boards. Every pair of rows starts somewhere else, so no joint is above another one.
    private static func floor() -> Sculptor {
        var part = Sculptor()
        for row in 0..<6 {
            for column in 0..<6 {
                part.picture(Point(-half + Float(column) * 16, 0, half - Float(row) * 16), right: .right, up: -.forward, width: 16, height: 16,
                             .floor.moved((column + [0, 1, 1, 0, 1, 0][row]) % 2 * 16, row % 2 * 16))
            }
        }
        // Where the house was cut open
        for (origin, right) in [(Point(-outer, bottom, half), Point.right), (Point(half, bottom, half), -Point.forward)] {
            for piece in 0..<7 {
                let width = min(16, Int(half + outer) - piece * 16)
                part.picture(origin + right * Float(piece * 16), right: right, up: .up, width: width, height: 12, .edge.moved(piece % 2 * 16, 0))
            }
        }
        return part
    }

    /// Plaster on both sides of two walls, with openings for the door and the window.
    private static func walls() -> Sculptor {
        var part = Sculptor(), dice = Dice(41)
        func plaster() -> Art { Art.plasters[dice.roll(0...4)] }
        let top = 44
        let door = PixelRect(x: Int(half - doorPlace) - 7, y: 0, width: 14, height: 28), window = PixelRect(x: Int(half - windowPlace) - 8, y: 18, width: 16, height: 16)
        part.wall(Point(-half, 0, half), right: -.forward, width: 96, height: top, openings: [door, window]) { _, _ in plaster() }
        part.wall(Point(-half, 0, -half), right: .right, width: 96, height: top) { _, _ in plaster() }

        // Outside, it starts above the stones, and beams cross it. Some plaster has come off.
        let low: Float = 2
        let outside = [
            PixelRect(x: Int(outer + doorPlace) - 7, y: 0, width: 14, height: 28 - Int(low)), PixelRect(x: Int(outer + windowPlace) - 8, y: 18 - Int(low), width: 16, height: 16)
        ]
        part.wall(Point(-outer, low, -outer), right: .forward, width: 101, height: top - Int(low), openings: outside) { column, row in
            row > 0 ? plaster() : column == 0 ? .brace.mirrored() : column == 2 || column == 5 ? .brace : plaster()
        }
        part.wall(Point(half, low, -outer), right: -.right, width: 101, height: top - Int(low)) { column, row in
            row > 0 ? ((column, row) == (3, 1) ? .brokenPlaster : plaster()) : column == 0 || column == 4 ? .brace.mirrored() : column == 3 ? .brace : plaster()
        }
        return part
    }

    /// Dark timber on both sides, the stones that it stands on, and a board along the floor.
    private static func beams() -> Sculptor {
        var part = Sculptor()
        let tall: Float = 44, far = -outer - 1
        // What the roof would lie on
        part.beam(Point(far, tall, far), Point(6, 5, half - far), .dark, without: [.right])
        part.beam(Point(far + 6, tall, far), Point(half - far - 6, 5, 6), .dark, without: [.left, .front])
        part.beam(Point(-half, tall, -half), Point(1, 5, half * 2), .dark, without: [.left, .back])
        part.beam(Point(-half + 1, tall, -half), Point(half * 2 - 1, 5, 1), .dark, without: [.left, .back])
        // Posts outside, inside and at the ends
        for (z, wide) in [(far, Float(4)), (-8, 4), (44, 4)] { part.beam(Point(far, 2, z), Point(z == 44 ? 6 : 1, tall - 2, wide), .dark, without: z == 44 ? [.top, .right] : [.top, .bottom, .right]) }
        for (x, wide) in [(far + 1, Float(3)), (-20, 4), (44, 4)] { part.beam(Point(x, 2, far), Point(wide, tall - 2, x == 44 ? 6 : 1), .dark, without: x == 44 ? [.top, .front] : [.top, .bottom, .front]) }
        part.beam(Point(-half, 0, -half), Point(3, tall, 3), .dark, without: [.left, .back, .top, .bottom])
        part.beam(Point(-half, 0, 45), Point(1, tall, 3), .dark, without: [.left, .top, .bottom])
        part.beam(Point(45, 0, -half), Point(3, tall, 1), .dark, without: [.back, .top, .bottom])
        // Rails outside
        for (y, height) in [(Float(2), Float(3)), (18, 3)] {
            for (z, long) in [(Float(-50), Float(42)), (-4, 10), (24, 20)] where z > -50 || y < 18 { part.beam(Point(far, y, z), Point(1, height, long), .dark, without: [.right, .front, .back]) }
            for (x, long) in [(Float(-50), Float(30)), (-16, 26), (30, 14)] { part.beam(Point(x, y, far), Point(long, height, 1), .dark, without: [.front, .left, .right]) }
        }
        // Boards along the floor
        for (z, long) in [(Float(-45), Float(51)), (24, 21)] { part.beam(Point(-half, 0, z), Point(1, 3, long), .dark, without: [.left, .bottom, .front, .back]) }
        for (x, long) in [(Float(-45), Float(49)), (36, 9)] { part.beam(Point(x, 0, -half), Point(long, 3, 1), .dark, without: [.back, .bottom, .left, .right]) }
        // Stones below the walls, with room for the door
        for (origin, right, width) in [(Point(far, ground, far), Point.forward, 60), (Point(far, ground, 24), .forward, 24), (Point(half, ground, far), -.right, 102)] {
            let out = cross(right, .up)
            part.wall(origin, right: right, width: width, height: 6) { column, _ in Art(Tile.stoneBrick).moved(0, -8).mirrored(column % 2 == 1) }
            part.wall(origin + .up * 6, right: right, up: -out, width: width, height: 1) { _, _ in Art(Tile.boulderTop) }
        }
        return part
    }

    // MARK: Garden

    /// Grass along the back and the left, with a slab in front of the door.
    private static func garden() -> Sculptor {
        var part = Sculptor(), dice = Dice(7)
        func grass() -> Art { Art([Tile.calmGrass, Tile.grassTop, Tile.clover, Tile.calmGrass][dice.roll(0...3)]).mirrored(dice.roll(0...1) == 1) }
        let deep = Int(edge - outer), long = Int(edge + half)
        part.wall(Point(-edge, ground, half), right: .right, up: -.forward, width: deep, height: long) { _, _ in grass() }
        part.wall(Point(-outer, ground, -outer), right: .right, up: -.forward, width: long - deep, height: deep) { _, _ in grass() }
        func side(_ origin: Point, _ right: Point, _ width: Int) {
            for start in stride(from: 0, to: width, by: 16) {
                part.picture(origin + right * Float(start), right: right, up: .up, width: min(16, width - start), height: 8, Art(Tile.grassSide).mirrored(start % 32 == 16))
            }
        }
        side(Point(-edge, bottom, -edge), .forward, long)
        side(Point(half, bottom, -edge), -.right, long)
        side(Point(-edge, bottom, half), .right, deep)
        side(Point(half, bottom, -outer), -.forward, deep)
        let step = Point(-62, ground, doorPlace - 10)
        func stone(_ origin: Point, _ right: Point, _ up: Point, _ width: Int, _ height: Int) {
            part.wall(origin, right: right, up: up, width: width, height: height) { column, row in Art(Tile.boulderTop).mirrored((column + row) % 2 == 1) }
        }
        stone(step + Point(0, 2, 20), .right, -.forward, 8, 20)
        stone(step, .forward, .up, 20, 2)
        stone(step + Point(0, 0, 20), .right, .up, 8, 2)
        stone(step + Point(8, 0, 0), -.right, .up, 8, 2)
        return part
    }

    /// Two loose layers that climb up the corner and around it.
    private static func ivy() -> Sculptor {
        var part = Sculptor()
        let leaves = Art(Tile.ivy)
        for (x, y, width, height, out, dx, dy) in [
            (Float(-37), ground, 16, 16, Float(1.6), 0, 0), (-21, ground, 16, 11, 1.6, 0, 5), (-37, 12, 16, 16, 1.6, 0, 0), (-37, 28, 16, 10, 1.6, 0, 6), (-25, 7, 12, 9, 1.6, 4, 7),
            (-41, ground, 15, 14, 3, 1, 2), (-43, 10, 11, 12, 3, 5, 4), (-39, 24, 13, 7, 3, 0, 9)
        ] {
            part.picture(Point(x, y, -outer - out), right: -.right, up: .up, width: width, height: height, leaves.moved(dx, dy).mirrored(out > 2))
        }
        for (y, width, height, dx, dy) in [(ground, 9, 16, 0, 0), (12, 7, 16, 4, 0), (28, 5, 6, 8, 10)] {
            part.picture(Point(-outer - 1.6, y, -outer - 1.6), right: .forward, up: .up, width: width, height: height, leaves.moved(dx, dy))
        }
        return part
    }

    private static func flowers() -> Sculptor {
        var part = Sculptor()
        for (x, z, skin) in [
            (-59, -44, Tile.blueFlowers), (-59, -30, Tile.grass), (-59, -16, Tile.daisy), (-59, -3, Tile.tulip), (-59, 33, Tile.fern),
            (-12, -59, Tile.daisy), (3, -59, Tile.sunflower), (-28, -59, Tile.tulip), (38, -59, Tile.blueFlowers), (-46, -60, Tile.grass)
        ] {
            part.plant(Point(Float(x), ground, Float(z)), skin, turned: x % 2 == 0)
        }
        return part
    }
}
