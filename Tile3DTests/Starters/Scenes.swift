import Foundation
import simd
@testable import Tile3D

/// One object of a scene. Its parts are built around the point that it stands on.
struct Thing {
    struct Part {
        var name: String
        var shape: Sculptor
        /// The point that the part turns around when it moves on its own.
        var hinge: SIMD3<Float>?

        init(_ name: String, _ shape: Sculptor, hinge: SIMD3<Float>? = nil) { (self.name, self.shape, self.hinge) = (name, shape, hinge) }
    }

    let name: String
    /// In pixels, like everything here.
    let place: SIMD3<Float>
    let parts: [Part]

    init(_ name: String, at place: SIMD3<Float> = .zero, quarters: Int = 0, _ parts: [Part]) {
        (self.name, self.place) = (name, place)
        self.parts = parts.map { part in
            var shape = Sculptor()
            shape.add(part.shape, at: place, quarters: quarters)
            return Part(part.name, shape, hinge: part.hinge.map { Sculptor.turned($0, by: quarters) + place })
        }
    }

    init(_ name: String, at place: SIMD3<Float> = .zero, quarters: Int = 0, _ shape: Sculptor) {
        self.init(name, at: place, quarters: quarters, [Part(name, shape)])
    }

    /// The lid is a part of its own, so that it can open.
    static func chest(at place: SIMD3<Float>, quarters: Int = 0) -> Thing {
        let chest = Piece.chest()
        return Thing("Chest", at: place, quarters: quarters, [Part("Chest", chest.body), Part("Lid", chest.lid, hinge: SIMD3(0, 9, -6))])
    }
}

/// The projects in the template picker.
enum Scene {
    /// The first thing is the one that people start with.
    static func project(_ scene: String, _ things: [Thing]) -> Project {
        var project = Project.tileSet()
        project.objects = things.map { thing in
            var object = SceneObject(name: thing.name, layers: thing.parts.map { part in
                var layer = ModelLayer(name: part.name)
                layer.id = UUID(named: "\(scene) \(thing.name) \(part.name)")
                layer.mesh = part.shape.mesh
                layer.pivot = part.hinge.map { $0 * Sculptor.pixel }
                return layer
            })
            object.id = UUID(named: "\(scene) \(thing.name)")
            object.origin = thing.place * Sculptor.pixel
            return object
        }
        project.activeObjectID = project.objects[0].id
        return project
    }

    // MARK: Cottage

    static func cottage() -> Project {
        let land = Ground([
            "  ggggggg  ",
            " ggggggggg ",
            "ggggggggggg",
            "ggggggggggg",
            "ggggggggggg",
            "ggggppggggg",
            "gwwgppggggg",
            "gwwgppgggg ",
            " gggppgggg ",
            "   gppgg   "
        ]).build()

        var plants = Sculptor()
        for (x, z, skin) in [(24, 8, Tile.tulip), (33, 9, Tile.daisy), (39, 5, Tile.tulip), (-60, 48, Tile.fern), (-48, 6, Tile.daisy), (68, 24, Tile.grass), (36, 58, Tile.daisy), (-74, -8, Tile.tulip), (-34, 56, Tile.grass)] {
            plants.plant(SIMD3(Float(x), 0, Float(z)), skin, turned: x % 2 == 0)
        }
        var house = Cottage.walls(), roof = Cottage.roof()
        house.add(Cottage.porch())
        roof.add(Cottage.chimney())
        return project("cottage", [
            Thing("Cottage", at: SIMD3(8, 0, -24), [.init("House", house), .init("Roof", roof)]),
            Thing("Blossom Tree", at: SIMD3(-62, 0, -28), Piece.tree(blossoms: true, salt: 5)),
            Thing("Tree", at: SIMD3(74, 0, -30), Piece.tree(trunk: 16, radius: 18, salt: 2)),
            Thing("Bush", at: SIMD3(-46, 0, -58), Piece.bush()),
            Thing("Bush 2", at: SIMD3(52, 0, -56), quarters: 1, Piece.bush(salt: 3)),
            Thing("Lamp", at: SIMD3(-34, 0, 26), Piece.lamp()),
            Thing("Sign", at: SIMD3(18, 0, 60), Piece.sign()),
            Thing("Fence", at: SIMD3(56, 0, 40), Piece.fence(3)),
            Thing("Barrel", at: SIMD3(52, 0, -8), Piece.barrel()),
            Thing("Crate", at: SIMD3(52, 0, 9), Piece.crate(12)),
            Thing("Rock", at: SIMD3(-44, 0, 60), Piece.rock(height: 9, salt: 4)),
            Thing("Land", [.init("Ground", land), .init("Plants", plants)])
        ])
    }

    // MARK: Island

    static func island() -> Project {
        // A block of sea with a rounded outline.
        var sea = Sculptor()
        let half = 5
        var cells: Set<SIMD3<Int>> = []
        for x in -half..<half {
            for z in -half..<half where simd_length(SIMD2(Float(x) + 0.5, Float(z) + 0.5)) < Float(half) + 0.2 {
                for y in 0..<2 { cells.insert(SIMD3(x, -1 - y, z)) }
            }
        }
        sea.blocks(cells) { cell, side in side == .top ? Tile.water : cell.y == -1 && side != .bottom ? Tile.waterSide : Tile.deepWater }
        sea.roundOutline(radius: 78)
        sea.shift { $0 - SIMD3(0, 6, 0) }

        // The beach slopes down until it disappears in the water.
        var land = Sculptor()
        let beach = [" ssss  ", "ssssss ", "sssssss", "sssssss", " ssssss", "  ssss "]
        var sand: Set<SIMD3<Int>> = []
        for (z, line) in beach.enumerated() { for (x, letter) in line.enumerated() where letter == "s" { sand.insert(SIMD3(x - 3, -1, z - 3)) } }
        land.blocks(sand) { _, side in side == .top ? Tile.sandTop : nil }
        land.slopeEdges(to: -9)
        var hill = Sculptor()
        let green: Set<SIMD3<Int>> = [SIMD3(-1, -1, -2), SIMD3(0, -1, -2), SIMD3(-2, -1, -1), SIMD3(-1, -1, -1), SIMD3(0, -1, -1), SIMD3(1, -1, -1), SIMD3(-1, -1, 0), SIMD3(0, -1, 0)]
        hill.blocks(green) { _, side in side == .top ? Tile.grassTop : side == .bottom ? nil : Tile.grassSide }
        hill.roundEdges()
        land.add(hill, at: SIMD3(-8, 10, -8))

        var plants = Sculptor()
        plants.plant(SIMD3(6, 10, -4), Tile.fern)
        plants.plant(SIMD3(-30, 9, -24), Tile.grass, turned: true)
        plants.plant(SIMD3(-16, 10, -2), Tile.tulip)
        return project("island", [
            Thing("Island", [.init("Beach", land), .init("Sea", sea), .init("Plants", plants)]),
            Thing("Palm", at: SIMD3(-6, 10, -18), palm(lean: SIMD2(14, 6), height: 52, salt: 1)),
            Thing("Palm 2", at: SIMD3(-24, 9, -12), palm(lean: SIMD2(-12, -4), height: 40, salt: 2)),
            Thing("Dock", at: SIMD3(56, 0, 8), quarters: 1, dock()),
            Thing("Boat", at: SIMD3(66, -5, 34), quarters: 3, boat()),
            .chest(at: SIMD3(8, 0, 24)),
            Thing("Crate", at: SIMD3(26, 0, 14), quarters: 1, Piece.crate(10)),
            Thing("Rock", at: SIMD3(-40, -4, 14), Piece.rock(height: 10, salt: 6)),
            Thing("Rock 2", at: SIMD3(-52, -10, -44), quarters: 1, Piece.rock(2, 1, height: 13, salt: 8))
        ])
    }

    private static func palm(lean: SIMD2<Float>, height: Float, salt: UInt64) -> Sculptor {
        var part = Sculptor()
        let segments = Int(height / 13)
        func place(_ index: Int) -> SIMD3<Float> {
            let t = Float(index) / Float(segments)
            return SIMD3(lean.x * t * t, height * t, lean.y * t * t).rounded(.toNearestOrAwayFromZero)
        }
        for index in 0..<segments {
            let from = place(index), to = place(index + 1), wide = Float(index == 0 ? 8 : 6)
            part.taper(from, bottom: SIMD2(repeating: wide), top: SIMD2(4, 4), height: to.y - from.y, lean: SIMD2(to.x - from.x, to.z - from.z), skin: Skin(5, 1, 4), cap: Skin(5, 0, 6, 6))
        }
        let top = place(segments)
        for index in 0..<7 {
            let angle = Float(index) / 7 * 2 * .pi + Float(salt)
            let out = SIMD3(cos(angle), 0, sin(angle)), side = SIMD3(-sin(angle), 0, cos(angle))
            let reach = Float(index % 2 == 0 ? 1 : 0.85)
            let spine = [SIMD3<Float>(0, -1, 0), out * 9 * reach + SIMD3(0, 5, 0), out * 19 * reach + SIMD3(0, 3, 0), out * 28 * reach + SIMD3(0, -6, 0)].map { top + $0 }
            let widths: [Float] = [1.5, 5, 5, 0]
            func edge(_ step: Int, _ sign: Float) -> SIMD3<Float> {
                // The halves of a leaf hang down on both sides of its rib.
                (spine[step] + side * widths[step] * sign - SIMD3(0, step == 0 || step == 3 ? 0 : 2, 0)).rounded(.toNearestOrAwayFromZero)
            }
            for sign in [Float(1), -1] {
                for step in 0..<3 {
                    let a = spine[step].rounded(.toNearestOrAwayFromZero), b = spine[step + 1].rounded(.toNearestOrAwayFromZero)
                    let rib = 96 + (sign > 0 ? 0 : 8), row = step == 0 ? 64 : 48
                    var corners = [a, edge(step, sign), edge(step + 1, sign), b]
                    if sign > 0 { corners = [corners[1], corners[0], corners[3], corners[2]] }
                    if step == 2 { corners = sign > 0 ? [corners[0], corners[1], b] : [a, edge(step, sign), b] }
                    part.map(corners) { p in
                        let along = simd_distance(p, a) < simd_distance(p, b) ? Float(0) : 10
                        let isRib = p == a || p == b
                        return SIMD2(Float(rib) + (isRib ? 0 : 5), Float(row) + 2 + along)
                    }
                }
            }
        }
        for angle in [Float(0.5), 2.6, 4.4] {
            let nut = (top + SIMD3(cos(angle) * 4, -5, sin(angle) * 4)).rounded(.toNearestOrAwayFromZero)
            part.box(nut - SIMD3(2, 0, 2), SIMD3(4, 4, 4)) { _ in Skin(7, 2, 5, 5) }
        }
        return part
    }

    /// Runs along z, away from the land.
    private static func dock() -> Sculptor {
        var part = Sculptor()
        part.box(SIMD3(-8, 1, -20), SIMD3(16, 2, 44)) { $0 == .top || $0 == .bottom ? Skin(5, 4) : Skin(5, 4) }
        for z in [Float(-10), 6, 22] {
            for x in [Float(-10), 7] {
                part.box(SIMD3(x, -14, z - 2), SIMD3(3, 20, 3)) { $0 == .top ? Skin(5, 0, 6, 6) : $0 == .bottom ? nil : Skin(5, 1, 4) }
            }
        }
        return part
    }

    /// The bow points along positive z.
    private static func boat() -> Sculptor {
        var part = Sculptor()
        func hull(_ inset: Float, floor: Float) -> (top: [SIMD3<Float>], low: [SIMD3<Float>]) {
            ([SIMD3(-7 + inset, 5, -13 + inset), SIMD3(-7 + inset, 5, 5), SIMD3(0, 7, 18 - inset * 2), SIMD3(7 - inset, 5, 5), SIMD3(7 - inset, 5, -13 + inset)],
             [SIMD3(-4 + inset / 2, floor, -11 + inset), SIMD3(-4 + inset / 2, floor, 4), SIMD3(0, floor + 1, 13 - inset * 2), SIMD3(4 - inset / 2, floor, 4), SIMD3(4 - inset / 2, floor, -11 + inset)])
        }
        let outside = hull(0, floor: -3), inside = hull(1, floor: 0)
        for index in 0..<5 {
            let next = (index + 1) % 5
            let width = min(Int(simd_distance(outside.top[index], outside.top[next]).rounded()), 16)
            part.quad([outside.low[index], outside.low[next], outside.top[next], outside.top[index]], x: 80, y: 68, width: width, height: 8)
            part.quad([inside.low[next], inside.low[index], inside.top[index], inside.top[next]], x: 80, y: 72, width: width, height: 5)
            part.quad([outside.top[index], outside.top[next], inside.top[next], inside.top[index]], x: 80, y: 64, width: width, height: 1)
        }
        part.map([inside.low[0], inside.low[1], inside.low[3], inside.low[4]]) { SIMD2(104 + $0.x, 154 + $0.z) }
        part.map([inside.low[1], inside.low[2], inside.low[3]]) { SIMD2(104 + $0.x, 140 + $0.z) }
        for z in [Float(-7), 1] { part.box(SIMD3(-6, 3, z), SIMD3(12, 1, 4)) { _ in Skin(5, 4) } }
        return part
    }

    // MARK: Tower

    static func tower() -> Project {
        let land = Ground([
            "  gggg  ",
            " gggggg ",
            "gggggggg",
            "gggggggg",
            "gggppggg",
            " ggppgg ",
            "  gppg  "
        ], depth: 4).build()
        var walls = Sculptor(), roof = Sculptor(), plants = Sculptor()
        let w: Float = 40, base: Float = 8, top: Float = 72

        for side in [BlockSide.front, .right, .back, .left] {
            let (right, up) = Sculptor.axes(side), out = cross(right, up)
            walls.box(SIMD3(-w / 2 - 3, 0, -w / 2 - 3), SIMD3(w + 6, base, w + 6)) { $0 == side ? Tile.stoneCap : nil }
            // Whole stones run around the corners, because every row starts at one.
            walls.panel(out * (w / 2) - right * (w / 2) + up * base, right: right, up: up, width: Int(w), height: Int(top - base)) { _, row in
                row == 3 ? Tile.mossyBrick : Tile.stoneBrick
            }
            let window = out * (w / 2 + 1) - right * 5 + up * (side == .front ? 52 : 40)
            walls.framed(window, right: right, up: up, width: 10, height: 9, x: 67, y: 98)
            if side != .front, side != .back {
                walls.sheet(out * (w / 2 + 0.5) - right * 14 + up * 20, right: right, up: up, width: 16, height: 16, skin: Tile.vine)
            }
        }
        walls.rim(from: SIMD2(repeating: -w / 2 - 3), to: SIMD2(repeating: w / 2 + 3), y: base, inset: 3, x: 48, line: 49)

        // The door is cut out of its tile, so no plaster shows next to the stone.
        let door = SIMD3<Float>(-7, base, w / 2 + 1)
        walls.framed(door, right: .right, up: .up, width: 14, height: 16, x: 49, y: 128)
        walls.framed(door + SIMD3(0, 16, 0), right: .right, up: .up, width: 14, height: 13, x: 49, y: 115)
        for (depth, y) in [(Float(12), Float(0)), (6, 4)] {
            walls.box(SIMD3(-10, y, w / 2 + 3), SIMD3(20, 4, depth)) { $0 == .back || $0 == .bottom ? nil : Tile.stoneCap }
        }

        // A platform that is a little wider than the tower, with battlements.
        let wide = w / 2 + 5
        walls.taper(SIMD3(0, top, 0), bottom: SIMD2(w, w), top: SIMD2(wide * 2, wide * 2), height: 4, skin: Tile.stoneBrick)
        walls.crownWall(half: wide, y: top + 4)

        // The roof stands on four posts inside.
        let eave: Float = 96, reach: Float = 22
        for x in [Float(-15), 12] { for z in [Float(-15), 12] {
            walls.box(SIMD3(x, top + 8, z), SIMD3(3, eave - top - 8, 3)) { $0 == .top || $0 == .bottom ? nil : Skin(0, 7, 0, 0) }
        } }
        walls.box(SIMD3(-wide + 4, top + 7, -wide + 4), SIMD3(wide * 2 - 8, 0, wide * 2 - 8)) { $0 == .top ? Tile.floor : nil }
        roof.pyramid(reach: reach, y: eave, rows: 3, rise: 13)
        roof.box(SIMD3(-1, eave + 36, -1), SIMD3(2, 20, 2)) { $0 == .bottom ? nil : Skin(4, 9, 0, 1) }
        for step in 0..<3 {
            // A pennant that waves a little.
            let x = Float(1 + step * 6), bend = [Float(0), 2, 0, 1]
            let height = [Float(10), 8, 5, 2]
            roof.quad([SIMD3(x, eave + 50 - height[step] / 2, bend[step]), SIMD3(x + 6, eave + 50 - height[step + 1] / 2, bend[step + 1]),
                       SIMD3(x + 6, eave + 50 + height[step + 1] / 2, bend[step + 1]), SIMD3(x, eave + 50 + height[step] / 2, bend[step])],
                      x: 24 + 8 + step * 2, y: 164, width: 6, height: Int(height[step]))
        }

        for (x, z, skin) in [(-42, 8, Tile.fern), (22, 40, Tile.daisy), (46, 2, Tile.grass), (-8, 50, Tile.grass)] { plants.plant(SIMD3(Float(x), 0, Float(z)), skin) }
        return project("tower", [
            Thing("Tower", [.init("Walls", walls), .init("Roof", roof)]),
            Thing("Pine", at: SIMD3(-44, 0, -22), Piece.pine([(15, 7), (12, 4), (8, 0)])),
            Thing("Lamp", at: SIMD3(-18, 0, 44), Piece.lamp()),
            Thing("Barrel", at: SIMD3(-32, 0, 22), Piece.barrel()),
            Thing("Crate", at: SIMD3(32, 0, 14), Piece.crate(14)),
            Thing("Crate 2", at: SIMD3(31, 14, 14), quarters: 1, Piece.crate(10)),
            Thing("Rock", at: SIMD3(38, 0, -16), Piece.rock(height: 11, salt: 12)),
            Thing("Rock 2", at: SIMD3(30, 0, -32), Piece.rock(height: 6, salt: 13)),
            Thing("Land", [.init("Ground", land), .init("Plants", plants)])
        ])
    }

    // MARK: Forest

    static func forest() -> Project {
        let land = Ground([
            "  ggggg  ",
            " ggggggg ",
            "ggggggggg",
            "ggggggggg",
            "gggggwwgg",
            "ggggwwwgg",
            " ggggwgg ",
            "  gggg   "
        ]).build()
        var mushrooms = Sculptor(), plants = Sculptor()
        for (x, z, size) in [(Float(-2), Float(-1), Float(11)), (8, 1, 7)] { mushrooms.add(Piece.mushroom(size), at: SIMD3(x, 0, z)) }
        for (x, z, skin) in [(28, -8, Tile.fern), (-48, -14, Tile.fern), (18, 50, Tile.grass), (0, 44, Tile.daisy), (68, 8, Tile.grass), (-44, 38, Tile.tulip), (40, 52, Tile.grass)] {
            plants.plant(SIMD3(Float(x), 0, Float(z)), skin, turned: x % 4 == 0)
        }
        return project("forest", [
            Thing("Tree", at: SIMD3(-14, 0, -24), Piece.tree(trunk: 28, radius: 28, salt: 21)),
            Thing("Pine", at: SIMD3(38, 0, -40), Piece.pine([(18, 9), (15, 7), (12, 5), (8, 0)])),
            Thing("Pine 2", at: SIMD3(58, 0, -14), quarters: 1, Piece.pine([(15, 7), (12, 5), (8, 0)])),
            Thing("Bush", at: SIMD3(12, 0, -50), Piece.bush()),
            Thing("Log", at: SIMD3(2, 0, 10), Piece.log()),
            Thing("Mushrooms", at: SIMD3(-2, 0, 25), mushrooms),
            Thing("Mushroom", at: SIMD3(30, 0, 8), Piece.mushroom(9)),
            Thing("Mushroom 2", at: SIMD3(-52, 0, 2), Piece.mushroom(10)),
            Thing("Rock", at: SIMD3(-34, 0, 18), Piece.rock(2, 2, height: 17, salt: 30)),
            Thing("Rock 2", at: SIMD3(-16, 0, 34), Piece.rock(height: 9, salt: 31)),
            Thing("Rock 3", at: SIMD3(62, 0, 28), Piece.rock(height: 7, salt: 32)),
            Thing("Land", [.init("Ground", land), .init("Plants", plants)])
        ])
    }

    // MARK: Market

    static func market() -> Project {
        let land = Ground([
            "  ggggg  ",
            " ggggggg ",
            "ggggggggg",
            "ggpppppgg",
            " gpppppg ",
            "   ppp   "
        ]).build()
        var stall = Sculptor(), roof = Sculptor(), goods = Sculptor(), plants = Sculptor()
        let width: Float = 64, back: Float = -36, front: Float = -10

        for x in [-width / 2, width / 2 - 3] {
            stall.box(SIMD3(x, 0, back), SIMD3(3, 62, 3)) { $0 == .top || $0 == .bottom ? nil : Skin(0, 7, 0, 0) }
            stall.box(SIMD3(x, 0, front - 3), SIMD3(3, 50, 3)) { $0 == .top || $0 == .bottom ? nil : Skin(0, 7, 0, 0) }
        }
        // The counter
        stall.box(SIMD3(-width / 2 + 3, 0, front - 14), SIMD3(width - 6, 15, 12)) { $0 == .top || $0 == .bottom ? nil : Tile.planks }
        stall.box(SIMD3(-width / 2, 15, front - 16), SIMD3(width, 2, 17)) { _ in Skin(5, 4) }
        // Shelves at the back
        stall.box(SIMD3(-width / 2 + 3, 22, back + 1), SIMD3(width - 6, 2, 9)) { _ in Skin(5, 4) }
        stall.box(SIMD3(-width / 2 + 3, 0, back), SIMD3(width - 6, 44, 1)) { $0 == .front || $0 == .back ? Tile.planks : $0 == .top ? Skin(5, 4) : nil }

        // Striped cloth over a slanted frame, with a hem in front.
        let ridge = SIMD3<Float>(0, 66, back - 2), edge = SIMD3<Float>(0, 48, front + 10)
        let climb = ridge - edge, up = climb / simd_length(climb)
        let long = Int(simd_length(climb).rounded())
        let left = SIMD3(-width / 2 - 4, 0, 0)
        roof.panel(edge + left, right: .right, up: up, width: Int(width) + 8, height: long) { column, row in Skin(2, row == 0 ? 9 : 10, column == 0 ? 0 : 0, 0) }
        roof.panel(edge + left + SIMD3(width + 8, 0, 0) - SIMD3(0, 1, 0), right: -.right, up: up, width: Int(width) + 8, height: long) { _, _ in Tile.awning }
        roof.panel(edge + left - SIMD3(0, 14, 0), right: .right, up: .up, width: Int(width) + 8, height: 14) { _, _ in Tile.awningHem }
        for x in [left.x, -left.x] {
            let corners = [SIMD3(x, edge.y - 1, edge.z), SIMD3(x, ridge.y - 1, ridge.z), SIMD3(x, ridge.y, ridge.z), SIMD3(x, edge.y, edge.z)]
            roof.quad(x > 0 ? corners : [corners[1], corners[0], corners[3], corners[2]], x: 32, y: 164, width: 16, height: 1)
        }

        // Boxes of fruit and vegetables on the counter
        for (index, skin) in [Tile.coins, Tile.leafTop, Tile.pumpkinTop, Tile.blossom].enumerated() {
            let x = -23 + Float(index) * 15.0
            goods.add(tray(skin), at: SIMD3(x.rounded(), 17, front - 8))
        }
        for (x, size) in [(Float(-20), Float(10)), (-6, 8), (14, 10)] { goods.add(Piece.crate(size), at: SIMD3(x, 24, back + 5)) }
        for (x, z, skin) in [(-50, -36, Tile.fern), (56, -26, Tile.grass), (-58, 18, Tile.daisy), (64, 6, Tile.tulip), (20, -46, Tile.tulip), (-12, -46, Tile.daisy)] {
            plants.plant(SIMD3(Float(x) + 8, 0, Float(z)), skin, turned: x % 4 == 0)
        }
        return project("market", [
            Thing("Stall", at: SIMD3(8, 0, 0), [.init("Stall", stall), .init("Roof", roof), .init("Goods", goods)]),
            Thing("Barrel", at: SIMD3(-36, 0, front - 6), Piece.barrel()),
            Thing("Barrel 2", at: SIMD3(-50, 0, front + 2), Piece.barrel()),
            Thing("Crate", at: SIMD3(52, 0, front - 8), Piece.crate()),
            Thing("Pumpkin", at: SIMD3(52, 16, front - 8), Piece.pumpkin()),
            Thing("Pumpkin 2", at: SIMD3(54, 0, front + 14), Piece.pumpkin()),
            Thing("Sign", at: SIMD3(-14, 0, 26), Piece.sign()),
            Thing("Lamp", at: SIMD3(-36, 0, 22), Piece.lamp()),
            Thing("Land", [.init("Ground", land), .init("Plants", plants)])
        ])
    }

    /// An open box, full to the brim.
    private static func tray(_ skin: Skin) -> Sculptor {
        var part = Sculptor()
        part.box(SIMD3(-6, 0, -5), SIMD3(12, 5, 10)) { $0 == .top || $0 == .bottom ? nil : Skin(6, 1, 2, 0) }
        part.rim(from: SIMD2(-6, -5), to: SIMD2(6, 5), y: 5, inset: 1, x: 98, line: 16)
        let ring = [SIMD3<Float>(-5, 5, 4), SIMD3(5, 5, 4), SIMD3(5, 5, -4), SIMD3(-5, 5, -4)], top = SIMD3<Float>(0, 8, 0)
        for index in 0..<4 { part.map([ring[index], ring[(index + 1) % 4], top]) { SIMD2(Float(skin.column * 16) + 8 + $0.x, Float(skin.row * 16) + 8 + $0.z) } }
        return part
    }

    // MARK: Room

    /// A corner of a cozy room, open to the front.
    static func room() -> Project {
        var shell = Sculptor(), fireplace = Sculptor(), rug = Sculptor(), book = Sculptor()
        let size: Float = 80, tall: Float = 48, thick: Float = 5
        let near = size / 2, far = -size / 2
        // Floor with a stone edge
        shell.box(SIMD3(far, -6, far), SIMD3(size, 6, size)) { $0 == .top ? Tile.floor : $0 == .bottom ? Tile.cobble : $0 == .front || $0 == .right ? Tile.stoneCap : nil }

        // Two walls: the back one along x and the left one along z.
        shell.panel(SIMD3(far, 0, far), right: .right, up: .up, width: Int(size), height: Int(tall)) { column, row in
            Tile.plaster(column == 0 ? 0 : column == 4 ? 2 : 1, row)
        }
        shell.panel(SIMD3(far, 0, near), right: -.forward, up: .up, width: Int(size), height: Int(tall)) { column, row in
            switch (column, row) {
            case (1, 1): Tile.greenDoorTop
            case (1, 2): Tile.greenDoorBottom
            case (3, 1): Tile.litWindow
            default: Tile.plaster(column == 0 ? 0 : column == 4 ? 2 : 1, row)
            }
        }
        // The outside is stone, and the cut shows how thick the walls are.
        shell.panel(SIMD3(near, -6, far - thick), right: -.right, up: .up, width: Int(size + thick), height: Int(tall) + 6) { _, _ in Tile.stoneBrick }
        shell.panel(SIMD3(far - thick, -6, far - thick), right: .forward, up: .up, width: Int(size + thick), height: Int(tall) + 6) { _, _ in Tile.stoneBrick }
        shell.panel(SIMD3(near, -6, far), right: -.forward, up: .up, width: Int(thick), height: Int(tall) + 6) { _, _ in Skin(3, 4, 8, 0) }
        shell.panel(SIMD3(far - thick, -6, near), right: .right, up: .up, width: Int(thick), height: Int(tall) + 6) { _, _ in Skin(3, 4, 8, 0) }
        shell.panel(SIMD3(far - thick, tall, far), right: .right, up: -.forward, width: Int(size + thick), height: Int(thick)) { _, _ in Skin(0, 6, 0, 0) }
        shell.panel(SIMD3(far - thick, tall, near), right: .right, up: -.forward, width: Int(thick), height: Int(size)) { _, _ in Skin(0, 7, 0, 0) }

        // Fireplace in the back wall
        fireplace.box(SIMD3(-16, 0, -5), SIMD3(8, 22, 10)) { $0 == .back || $0 == .bottom || $0 == .top ? nil : Tile.stoneBrick }
        fireplace.box(SIMD3(8, 0, -5), SIMD3(8, 22, 10)) { $0 == .back || $0 == .bottom || $0 == .top ? nil : Skin(3, 4, 8, 0) }
        fireplace.box(SIMD3(-18, 22, -5), SIMD3(36, 4, 12)) { $0 == .back ? nil : Tile.stoneCap }
        fireplace.box(SIMD3(-12, 26, -5), SIMD3(24, 22, 8)) { $0 == .back || $0 == .bottom ? nil : $0 == .top ? Tile.stoneCap : Tile.stoneBrick }
        fireplace.quad([SIMD3(-8, 0, -4), SIMD3(8, 0, -4), SIMD3(8, 22, -4), SIMD3(-8, 22, -4)], x: 50, y: 162, width: 2, height: 2)
        for z in [Float(-1), 3] { fireplace.add(Piece.log(1, radius: 2), at: SIMD3(0, 0, z)) }
        // Tall flames behind, bright ones in front.
        for (x, z, height, skin) in [(Float(-3), Float(-1), Float(13), Skin(4, 9, 3, 3)), (3, 0, 10, Skin(4, 9, 3, 3)), (0, 2, 7, Skin(3, 11, 6, 6)), (-5, 2, 5, Skin(4, 9, 4, 4)), (6, 2, 4, Skin(4, 9, 4, 4))] {
            fireplace.taper(SIMD3(x, 3, z), bottom: SIMD2(5, 3), top: SIMD2(1, 1), height: height, lean: SIMD2(x < 0 ? 1 : -1, 0), skin: skin)
        }

        // A lantern and a book on the table
        book.box(SIMD3(6, 15, -5), SIMD3(6, 2, 6)) { $0 == .bottom ? nil : Tile.iron }
        book.taper(SIMD3(9, 17, -2), bottom: SIMD2(4, 4), top: SIMD2(4, 4), height: 6, skin: Skin(3, 11, 6, 5), cap: Skin(3, 11, 6, 6))
        book.box(SIMD3(-9, 15, 0), SIMD3(8, 2, 6)) { $0 == .bottom ? nil : $0 == .top ? Skin(2, 14, 3, 5) : Skin(7, 9, 11, 9) }
        book.box(SIMD3(-8, 17, 1), SIMD3(7, 2, 5)) { $0 == .bottom ? nil : $0 == .top ? Skin(4, 14, 2, 3) : Skin(4, 14, 2, 3) }
        rug.box(SIMD3(-8, 1, -8), SIMD3(16, 0, 16)) { $0 == .top ? Tile.rug : nil }
        return project("room", [
            Thing("Room", shell),
            Thing("Fireplace", at: SIMD3(24, 0, far + 5), fireplace),
            Thing("Bed", at: SIMD3(far + 12, 0, far + 17), Piece.bed()),
            Thing("Bookshelf", at: SIMD3(-5, 0, far), Piece.bookshelf()),
            Thing("Table", at: SIMD3(18, 0, 14), [.init("Table", Piece.table()), .init("Things", book)]),
            Thing("Stool", at: SIMD3(18, 0, 31), Piece.stool()),
            .chest(at: SIMD3(-28, 0, 6), quarters: 1),
            Thing("Rug", at: SIMD3(-6, 0, 10), rug),
            Thing("Plant", at: SIMD3(far + 8, 0, near - 9), Piece.pot())
        ])
    }
}

extension Sculptor {
    /// Pulls the outer corners of a flat slab onto a circle.
    mutating func roundOutline(radius: Float) {
        shift { p in
            let flat = SIMD2(p.x, p.z), length = simd_length(flat)
            guard length > radius - 14 else { return p }
            let round = flat / length * radius
            return SIMD3(round.x, p.y, round.y)
        }
        dropCollapsedTiles()
    }

    /// Lowers the outer corners of a flat surface and softens its outline.
    mutating func slopeEdges(to y: Float) {
        var uses: [Edge: Int] = [:]
        for edge in mesh.faces.flatMap(\.edges) { uses[edge, default: 0] += 1 }
        let border = Set(uses.filter { $0.value == 1 }.keys.flatMap { [$0.a, $0.b] })
        let middle = mesh.vertices.map(\.position).reduce(.zero, +) / Float(mesh.vertices.count)
        mesh.updateVertices(border) { _, vertex in
            var p = vertex.position / Self.pixel
            let out = (p - middle / Self.pixel).normalizedOrZero
            p = SIMD3(p.x + out.x * 4 + Dice.at(p, -2...2), y, p.z + out.z * 4 + Dice.at(p, -2...2, salt: 2))
            vertex.position = p.rounded(.toNearestOrAwayFromZero) * Self.pixel
        }
        shift { p in p.y < y + 1 ? p : p + SIMD3(0, Dice.at(p, -1...1, salt: 3), 0) }
    }

    /// A picture that stands out one pixel from the wall behind it. `origin` is its bottom left corner.
    mutating func framed(_ origin: Point, right: Point, up: Point, width: Int, height: Int, x: Int, y: Int) {
        let out = cross(right, up), w = right * Float(width), h = up * Float(height)
        quad([origin, origin + w, origin + w + h, origin + h], x: x, y: y, width: width, height: height)
        for (a, b, length) in [(.zero, w, width), (w, w + h, height), (w + h, h, width), (h, .zero, height)] as [(Point, Point, Int)] {
            quad([origin + a - out, origin + b - out, origin + b, origin + a], x: 80, y: 65, width: length, height: 1)
        }
    }

    /// A single cut out tile on a wall.
    mutating func sheet(_ origin: Point, right: Point, up: Point, width: Int, height: Int, skin: Skin) {
        panel(origin, right: right, up: up, width: width, height: height) { _, _ in skin }
    }

    /// A low wall around a square platform, with teeth on top.
    mutating func crownWall(half: Float, y: Float) {
        for side in [BlockSide.front, .right, .back, .left] {
            let (right, up) = Self.axes(side), out = cross(right, up)
            let start = out * half - right * half + up * y
            let length = Int(half * 2)
            panel(start, right: right, up: up, width: length, height: 6) { _, _ in Tile.stoneBrick }
            // The inner side is shorter by the thickness of the wall.
            panel(out * (half - 4) + right * (half - 4) + up * (y + 3), right: -right, up: up, width: length - 8, height: 3) { _, _ in Tile.stoneBrick }
        }
        rim(from: SIMD2(repeating: -half), to: SIMD2(repeating: half), y: y + 6, inset: 4, x: 48, line: 49)
        let tooth: Float = 10
        let places: [Float] = [-half, -tooth / 2, half - tooth]
        for x in places {
            for z in places where abs(x + tooth / 2) > 1 || abs(z + tooth / 2) > 1 {
                let isCornerX = abs(x + tooth / 2) > 1, isCornerZ = abs(z + tooth / 2) > 1
                let size = SIMD3(isCornerX ? 4 : tooth, 7, isCornerZ ? 4 : tooth)
                let corner = SIMD3(x > 0 && isCornerX ? half - 4 : x, y + 6, z > 0 && isCornerZ ? half - 4 : z)
                if isCornerX, isCornerZ {
                    // Corners are thicker, so that the teeth look even from every side.
                    box(SIMD3(x > 0 ? half - 8 : -half, y + 6, z > 0 ? half - 8 : -half), SIMD3(8, 7, 8)) { $0 == .bottom ? nil : Tile.stoneCap }
                } else {
                    box(corner, size) { $0 == .bottom ? nil : Tile.stoneCap }
                }
            }
        }
    }

    /// A pointed roof with four sides. `reach` is half its width at the eaves.
    mutating func pyramid(reach: Float, y: Float, rows: Int, rise: Float) {
        for side in [BlockSide.front, .right, .back, .left] {
            let (right, _) = Self.axes(side), out = cross(right, .up)
            let steps = (0...rows).map { reach * Float(rows - $0) / Float(rows) }
            for row in 0..<rows {
                let low = steps[row], high = steps[row + 1]
                let foot = out * low + Point(0, y + Float(row) * rise, 0)
                let climb = out * (high - low) + Point(0, rise, 0)
                let up = climb / simd_length(climb)
                let skin = Tile.slate(row == 0 ? 2 : row == rows - 1 && rows > 3 ? 0 : 1)
                shape([SIMD2(-low + 32, 0), SIMD2(low + 32, 0), SIMD2(high + 32, simd_length(climb)), SIMD2(-high + 32, simd_length(climb))].reduce(into: []) { if $0.last != $1 { $0.append($1) } },
                      origin: foot - right * 32, right: right, up: up, skin: skin)
            }
            let low = out * reach + Point(0, y, 0)
            quad([low + right * reach, low - right * reach, Point(0, y, 0)], x: 80, y: 64, width: 16, height: 16)
        }
    }
}
