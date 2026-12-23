import simd
@testable import Tile3D

/// A floating piece of land with a soft outline: grass on top, earth below it, and stone at the bottom.
struct Land {
    let salt: UInt64
    let depth: Float
    /// Counterclockwise as seen from above, in pixels.
    let outline: [SIMD2<Float>]
    /// Tiles with a path, as column and row.
    var paths: Set<SIMD2<Int>> = []
    var pond: Pond?
    /// Where roots hang out of the earth, in degrees around the land.
    var roots: [Float] = [296, 118]
    /// How far the rocks below hang down.
    var reachOfRocks: Float = 1

    init(radius: SIMD2<Float>, depth: Float = 84, salt: UInt64) {
        (self.salt, self.depth) = (salt, depth)
        outline = Self.softOutline(radius, step: 14.6, uneven: 0.04, salt: salt)
    }

    /// A circle that is pulled in and out a little.
    static func softOutline(_ radius: SIMD2<Float>, at middle: SIMD2<Float> = .zero, step: Float, uneven: Float, salt: UInt64) -> [SIMD2<Float>] {
        var dice = Dice(salt &* 211 &+ 7)
        let sides = max(Int(((radius.x + radius.y) * .pi / step).rounded()), 8)
        let waves = [(3, Float(1)), (5, 0.7), (8, 0.4)].map { (count: Float($0), size: $1, start: Float(dice.roll(0...628)) / 100) }
        return (0..<sides).map { side in
            let angle = Float(side) / Float(sides) * 2 * .pi
            let far = 1 + waves.reduce(0) { $0 + sin($1.count * angle + $1.start) * $1.size } * uneven
            return middle + SIMD2(cos(angle), -sin(angle)) * radius * far
        }
    }

    mutating func addPath(columns: ClosedRange<Int>, rows: ClosedRange<Int>) {
        for row in rows { for column in columns { paths.insert(SIMD2(column, row)) } }
    }

    // MARK: Building

    var parts: [Thing.Part] { [.init("Grass", top()), .init("Earth", sides())] }

    private func top() -> Sculptor {
        var part = Sculptor()
        func skin(_ column: Int, _ row: Int) -> Skin {
            let cell = SIMD2(column, row)
            return paths.contains(cell) ? pathSkin(cell) : grassSkin(cell)
        }
        guard let pond else {
            part.ground(outline, y: 0, skin: skin)
            return part
        }
        // The land around the place that the pond takes.
        let (low, high) = pond.area
        func side(_ cuts: [(axis: Int, limit: Float, above: Bool)]) -> [SIMD2<Float>] {
            cuts.reduce(outline) { Sculptor.cut($0, axis: $1.axis, at: $1.limit, keepsAbove: $1.above) }
        }
        for cuts in [[(0, low.x, false)], [(0, high.x, true)], [(0, low.x, true), (0, high.x, false), (1, low.y, false)], [(0, low.x, true), (0, high.x, false), (1, high.y, true)]] {
            let piece = side(cuts)
            if piece.count > 2 { part.ground(piece, y: 0, skin: skin) }
        }
        pond.build(in: &part, grass: skin)
        return part
    }

    private func grassSkin(_ cell: SIMD2<Int>) -> Skin {
        let roll = Dice.at(SIMD3(Float(cell.x), 7, Float(cell.y)), 0...9, salt: salt)
        return roll < 5 ? Tile.calmGrass : roll < 9 ? Tile.grassTop : Tile.clover
    }

    /// Borders of grass wherever the path ends, and corners of grass where it bends.
    private func pathSkin(_ cell: SIMD2<Int>) -> Skin {
        func isPath(_ x: Int, _ y: Int) -> Bool { paths.contains(cell &+ SIMD2(x, y)) }
        let column = isPath(-1, 0) ? (isPath(1, 0) ? 1 : 2) : 0, row = isPath(0, -1) ? (isPath(0, 1) ? 1 : 2) : 0
        guard column == 1, row == 1 else { return Tile.path(column, row) }
        let corners = [(-1, -1), (1, -1), (-1, 1), (1, 1)]
        return corners.firstIndex { !isPath($0.0, $0.1) }.map { Tile.pathCorners[$0] } ?? Tile.path(1, 1)
    }

    private func sides() -> Sculptor {
        var part = Sculptor(), dice = Dice(salt &* 77 &+ 29)
        let edge = outline.map { SIMD3($0.x, 0, $0.y) }, grass = outline.map { SIMD3($0.x * 0.986, -15.9, $0.y * 0.986) }
        for side in outline.indices {
            let next = (side + 1) % outline.count, middle = (outline[side] + outline[next]) / 32
            let isPath = paths.contains(SIMD2(Int(middle.x.rounded(.down)), Int(middle.y.rounded(.down))))
            part.face([grass[side], grass[next], edge[next], edge[side]], isPath ? Tile.dirt : Tile.grassSide.at(dice.roll(0...6), 0))
        }
        let steps: [Underside.Step] = [(0.94, 0.33, 0.5), (0.85, 0.46, 0.9), (0.73, 0.56, 1), (0.59, 0.64, 1), (0.45, 0.69, 0.9), (0.3, 0.73, 0.7), (0.14, 0.76, 0.4)]
        Underside(outline: outline, salt: salt, depth: depth, steps: steps, reachOfRocks: reachOfRocks, roots: roots).build(in: &part, below: grass) { level, side in
            level < 2 ? (side % 7 == 3 ? Tile.stonyDirt : Tile.dirt) : (side + level) % 4 == 0 ? Tile.gravel : Tile.dirt
        }
        return part
    }

    // MARK: On top

    /// Whether a place is at least so far away from the edge.
    func contains(_ place: SIMD2<Float>, margin: Float) -> Bool {
        outline.indices.allSatisfy { index in
            let way = simd_normalize(outline[(index + 1) % outline.count] - outline[index])
            return dot(place - outline[index], SIMD2(way.y, -way.x)) >= margin
        }
    }

    /// Grass along the edge, and other plants on the ground. One that would hang over the edge moves inward.
    func plants(_ list: [(x: Float, z: Float, skin: Skin)]) -> Sculptor {
        var part = edgeGrass()
        for (index, plant) in list.enumerated() {
            var place = SIMD2(plant.x, plant.z)
            while !contains(place, margin: 10) { place *= 0.98 }
            part.plant(SIMD3(place.x, 0, place.y), plant.skin, turned: index % 3 == 0)
        }
        return part
    }

    /// Tufts that grow over the edge.
    private func edgeGrass(every step: Int = 2) -> Sculptor {
        var part = Sculptor(), dice = Dice(salt &+ 400)
        for side in stride(from: 0, to: outline.count, by: step) {
            let p = outline[side], q = outline[(side + 1) % outline.count], middle = (p + q) / 2
            let cell = SIMD2(Int((middle.x / 16).rounded(.down)), Int((middle.y / 16).rounded(.down)))
            guard !paths.contains(cell), dice.roll(0...4) > 0 else { continue }
            let along = simd_normalize(SIMD3(q.x - p.x, 0, q.y - p.y)), out = cross(along, SIMD3(0, 1, 0)) * -1
            let foot = SIMD3(middle.x, 0, middle.y) * 0.985 - SIMD3(0, 3, 0) + out * 0.4, lean = SIMD3(0, 1, 0) + out * 0.12
            let up = simd_normalize(lean) * 16
            part.face([foot - along * 8, foot + along * 8, foot + along * 8 + up, foot - along * 8 + up], dice.roll(0...2) == 0 ? Tile.fern : Tile.grass, along: along)
        }
        return part
    }
}

/// What hangs below an outline. It gets narrower in steps, with blocks of stone below it.
struct Underside {
    /// How wide and how low a ring is, as a share of the outline and the depth, and how much it bulges.
    typealias Step = (wide: Float, low: Float, uneven: Float)

    let outline: [SIMD2<Float>]
    let salt: UInt64
    var top: Float = 0
    let depth: Float
    /// From one ring to the next it is about as far as a tile is long.
    let steps: [Step]
    var reachOfRocks: Float = 1
    var roots: [Float] = []

    func build(in part: inout Sculptor, below first: [SIMD3<Float>], skin: (_ level: Int, _ side: Int) -> Skin) {
        var dice = Dice(salt &* 77 &+ 29)
        let starts = (0..<5).map { _ in Float(dice.roll(0...628)) / 100 }
        func ring(_ step: Step, corners: Int) -> [SIMD3<Float>] {
            (0..<corners).map { index in
                // Between two corners of the outline, so that every ring follows its shape.
                let at = Float(index) / Float(corners) * Float(outline.count), first = Int(at), share = at - Float(first)
                let p = simd_mix(outline[first % outline.count], outline[(first + 1) % outline.count], SIMD2(repeating: share))
                // It bulges at the same places on every level, and hangs down farther there.
                let angle = Float(index) / Float(corners) * 2 * .pi, bulge = sin(angle * 5 + starts[0]) * 0.6 + sin(angle * 8 + starts[1]) * 0.4
                let wide = step.wide * (1 + bulge * step.uneven * 0.085), low = step.low * depth * (1 + (bulge * 0.5 + sin(angle * 3 + starts[2]) * 0.5) * step.uneven * 0.16)
                return SIMD3(p.x * wide, top - low, p.y * wide)
            }
        }
        // Rings with the same number of corners do not shift against each other, so most pieces fit into one tile. Near the middle,
        // half of the corners are enough.
        var rings = [first]
        for (level, step) in steps.enumerated() {
            rings.append(ring(step, corners: level < steps.count - 2 ? outline.count : outline.count / 2))
            part.narrowing(rings[level + 1], rings[level]) { skin(level, $0) }
        }
        part.tip(rings.last!, SIMD3(0, top - depth * (steps.last!.low + 0.01), 0), skin(steps.count, 0))

        // Blocks of stone hang down in groups. In each one they stand close together and end at different heights.
        let groups: [(angle: Float, far: Float, rocks: [(across: Float, out: Float, size: Float, long: Float)])] = [
            (0.3, 0.52, [(0, 0, 14, 47), (14, 5, 10, 21), (-13, -6, 11, 34)]),
            (1.9, 0.6, [(0, 0, 13, 21), (12, -7, 10, 35)]),
            (3.3, 0.48, [(0, 0, 14, 34), (9, -12, 11, 49)]),
            (4.8, 0.58, [(0, 0, 12, 28)])
        ]
        let reach = outline.map { simd_length($0) }.reduce(0, +) / Float(outline.count)
        for (index, group) in groups.enumerated() {
            let angle = group.angle + starts[3], out = SIMD3(cos(angle), 0, sin(angle)), across = SIMD3(-out.z, 0, out.x)
            for rock in group.rocks {
                let far = group.far * reach + rock.out, start = top - depth * (0.7 - group.far * group.far * 0.5)
                hangingRock(&part, at: out * far + across * rock.across + SIMD3(0, start, 0), radius: rock.size, long: rock.long * reachOfRocks, turn: starts[4] + rock.across + Float(index))
            }
        }
        for angle in roots {
            let corner = Int((angle / 360 * Float(outline.count)).rounded()) % outline.count, next = (corner + 1) % outline.count
            root(&part, from: simd_mix(rings[3][corner], rings[4][corner], SIMD3(repeating: 0.3)), long: 27)
            root(&part, from: simd_mix(rings[3][next], rings[4][next], SIMD3(repeating: 0.7)), long: 12)
        }
    }

    /// A block that gets narrower in steps and ends almost flat, as if it had broken off.
    private func hangingRock(_ part: inout Sculptor, at place: SIMD3<Float>, radius: Float, long: Float, turn: Float) {
        let sides = radius > 12 ? 6 : 5, levels = max(Int((long / 14).rounded(.up)), 1), lean = SIMD3(cos(turn * 3), 0, sin(turn * 3)) * radius * 0.2
        var last = Sculptor.ring(sides, radius * 0.96, y: 0, at: place, turn: turn)
        for level in 1...levels {
            let share = Float(level) / Float(levels), wide = radius * (1 - share * share * 0.5) * (level % 2 == 1 && levels > 1 ? 1.04 : 0.97)
            let next = Sculptor.ring(sides, wide, y: -long * share + (level == levels ? radius * 0.2 : 0), at: place + lean * share, turn: turn)
            part.grownBand(next, last, share > 0.66 && levels > 1 ? Tile.boulderShade : Tile.boulder)
            last = next
        }
        part.tip(last, place + lean * 1.7 - SIMD3(0, long + radius * 0.16, 0), Tile.boulderShade)
    }

    /// Starts wide inside the earth and gets thinner until it is one pixel wide.
    private func root(_ part: inout Sculptor, from place: SIMD3<Float>, long: Float) {
        let out = simd_normalize(place * SIMD3(1, 0, 1)), across = SIMD3(-out.z, 0, out.x), start = place - out * 3 + SIMD3(0, 4, 0)
        let way: [(share: Float, out: Float, across: Float, radius: Float)] = [(0, 0, 0, 3.4), (0.24, 2, 0.5, 1.9), (0.5, 2.6, 2, 1.3), (0.78, 1.4, 1.4, 0.9), (1, 2.4, 2, 0.55)]
        let rings = way.map { step in
            Sculptor.ring(3, step.radius, y: -(long + 6) * step.share, at: start + out * step.out + across * step.across, turn: 0.4)
        }
        for (high, low) in zip(rings, rings.dropFirst()) { part.band(low, high) { Tile.bark.at($0 * 4 % 11, 0) } }
    }
}

/// Water with a bank all around that gets deeper toward the middle.
struct Pond {
    static let level: Float = -4
    let middle: SIMD2<Float>
    /// Counterclockwise as seen from above.
    let outline: [SIMD2<Float>]
    /// The rectangle around it that the pond fills itself.
    let area: (low: SIMD2<Float>, high: SIMD2<Float>)

    init(at middle: SIMD2<Float>, radius: SIMD2<Float>, salt: UInt64) {
        self.middle = middle
        outline = Land.softOutline(radius, at: middle, step: 11, uneven: 0.045, salt: salt)
        area = (outline.reduce(outline[0], simd_min) - 1, outline.reduce(outline[0], simd_max) + 1)
    }

    /// The outline, moved toward the middle.
    func inside(_ distance: Float) -> [SIMD2<Float>] {
        outline.map { p in
            let way = middle - p
            return p + simd_normalize(way) * min(distance, simd_length(way) - 1)
        }
    }

    func build(in part: inout Sculptor, grass: (_ column: Int, _ row: Int) -> Skin) {
        let (least, most) = area
        /// Where the way from the middle through a point leaves the tiles around the water.
        func border(_ p: SIMD2<Float>) -> SIMD2<Float> {
            let way = p - middle
            let x = way.x > 0 ? (most.x - middle.x) / way.x : way.x < 0 ? (least.x - middle.x) / way.x : .infinity
            let y = way.y > 0 ? (most.y - middle.y) / way.y : way.y < 0 ? (least.y - middle.y) / way.y : .infinity
            return middle + way * min(x, y)
        }
        let corners = [least, SIMD2(most.x, least.y), most, SIMD2(least.x, most.y)]
        let wet = inside(1), shallow = inside(4.5), deep = inside(9.5)
        var run: Float = 0
        for index in outline.indices {
            let next = (index + 1) % outline.count, a = outline[index], b = outline[next], far = [border(a), border(b)]
            let between = corners.first { corner in
                let way = corner - middle, from = a - middle, to = b - middle
                return from.x * way.y - from.y * way.x < 0 && way.x * to.y - way.y * to.x < 0
            }
            part.ground([a, far[0]] + (between.map { [$0] } ?? []) + [far[1], b], y: 0, skin: grass)
            let foot = SIMD3(0, Self.level, 0), left = SIMD3(b.x, 0, b.y), right = SIMD3(a.x, 0, a.y)
            part.face([left + foot, right + foot, right, left], Tile.grassSide.at(Int(run) % 8, 0))
            // The water starts with a light line.
            part.face([wet[next], wet[index], a, b].map { SIMD3($0.x, Self.level, $0.y) }, Tile.shore.at(2, 3), along: SIMD3(a.x - b.x, 0, a.y - b.y))
            part.ground([wet[index], wet[next], shallow[next], shallow[index]], y: Self.level) { _, _ in Tile.shallow }
            part.ground([shallow[index], shallow[next], deep[next], deep[index]], y: Self.level) { _, _ in Tile.water }
            run += simd_distance(a, b)
        }
        part.ground(deep, y: Self.level) { _, _ in Tile.deepWater }
    }

    /// Groups of stones at the water, each with a large one and smaller ones next to it. Angles are in degrees.
    func stones(_ groups: [(angle: Float, size: Float)], salt: UInt64) -> Sculptor {
        var part = Sculptor(), dice = Dice(salt)
        for group in groups {
            for (index, share) in [Float(1), 0.62, 0.45].enumerated() {
                // To both sides by turns
                let side: Float = index == 0 ? 0 : index % 2 == 1 ? 1 : -1, size = group.size * share
                let turn = (group.angle + side * (group.size * (index > 2 ? 1.5 : 0.95)) * 180 / .pi / 20) * .pi / 180, way = SIMD2(cos(turn), -sin(turn))
                let nearest = outline.max { dot(simd_normalize($0 - middle), way) < dot(simd_normalize($1 - middle), way) }!
                let place = middle + way * (simd_length(nearest - middle) + Float(dice.roll(-1...3)) + size * 0.16)
                part.add(Piece.pebble(size, height: size * Float(dice.roll(50...72)) / 100, salt: UInt64(dice.roll(1...9999))), at: SIMD3(place.x, -1, place.y))
            }
        }
        return part
    }
}

extension [SIMD2<Float>] {
    /// The same outline farther out, or farther in with a negative distance. All sides stay parallel.
    func moved(out distance: Float) -> [SIMD2<Float>] {
        indices.map { index in
            let from = simd_normalize(self[index] - self[(index + count - 1) % count]), to = simd_normalize(self[(index + 1) % count] - self[index])
            let out = SIMD2(-from.y, from.x), way = simd_normalize(out + SIMD2(-to.y, to.x))
            return self[index] + way * distance / dot(way, out)
        }
    }

    /// At one height in space.
    func at(_ y: Float) -> [SIMD3<Float>] { map { SIMD3($0.x, y, $0.y) } }
}
