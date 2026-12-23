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
        /// The part that it moves along with.
        var follows: String?

        init(_ name: String, _ shape: Sculptor, hinge: SIMD3<Float>? = nil, follows: String? = nil) {
            (self.name, self.shape, self.hinge, self.follows) = (name, shape, hinge, follows)
        }

        /// A part that was built around its hinge.
        init(_ name: String, _ shape: Sculptor, at place: SIMD3<Float>) { self.init(name, shape.moved(place), hinge: place) }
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
            return Part(part.name, shape, hinge: part.hinge.map { Sculptor.turned($0, by: quarters) + place }, follows: part.follows)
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
                layer.parent = part.follows.map { UUID(named: "\(scene) \(thing.name) \($0)") }
                return layer
            })
            object.id = UUID(named: "\(scene) \(thing.name)")
            object.origin = thing.place * Sculptor.pixel
            return object
        }
        project.activeObjectID = project.objects[0].id
        return project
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
