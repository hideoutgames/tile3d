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

    init(radius: SIMD2<Float>, depth: Float = 84, salt: UInt64) {
        (self.salt, self.depth) = (salt, depth)
        outline = Self.softOutline(radius, step: 13.6, uneven: 0.045, salt: salt)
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
        func ring(_ wide: Float, _ low: Float, corners: Int, uneven: Float) -> [SIMD3<Float>] {
            // Slow waves make ledges and bays, and leave the pieces between two rings almost flat.
            let starts = (0..<4).map { _ in Float(dice.roll(0...628)) / 100 }
            return (0..<corners).map { index in
                // Between two corners of the outline, so that every ring follows its shape.
                let at = Float(index) / Float(corners) * Float(outline.count), first = Int(at), share = at - Float(first)
                let p = simd_mix(outline[first % outline.count], outline[(first + 1) % outline.count], SIMD2(repeating: share))
                let angle = Float(index) / Float(corners) * 2 * .pi
                let far = wide * (1 + (sin(angle * 4 + starts[0]) + sin(angle * 7 + starts[1]) * 0.6) * uneven * 0.014)
                return SIMD3(p.x * far, -low + (sin(angle * 3 + starts[2]) + sin(angle * 6 + starts[3]) * 0.5) * uneven, p.y * far)
            }
        }
        let edge = outline.map { SIMD3($0.x, 0, $0.y) }, grass = ring(0.986, 15.9, corners: outline.count, uneven: 0)
        let reach = outline.map { simd_length($0) }.reduce(0, +) / Float(outline.count)
        for side in outline.indices {
            let next = (side + 1) % outline.count, middle = (outline[side] + outline[next]) / 32
            let isPath = paths.contains(SIMD2(Int(middle.x.rounded(.down)), Int(middle.y.rounded(.down))))
            part.face([grass[side], grass[next], edge[next], edge[side]], isPath ? Tile.dirt : Skin(0, 1, dice.roll(0...6), 0))
        }
        // Earth, and then stone that gets narrower quickly. The pieces are about as large as a tile.
        let steps: [(wide: Float, low: Float, uneven: Float)] = [
            (0.945, 0.335, 0.6), (0.87, 0.455, 1), (0.775, 0.56, 1.4), (0.665, 0.645, 1.8), (0.55, 0.725, 2), (0.43, 0.81, 2), (0.31, 0.905, 1.8), (0.2, 1.03, 1.5), (0.1, 1.17, 1)
        ]
        var last = grass
        for (level, step) in steps.enumerated() {
            let corners = min(max(Int((reach * step.wide * 2 * .pi / 11.5).rounded()), 5), last.count)
            let next = ring(step.wide, step.low * depth, corners: corners, uneven: step.uneven)
            part.narrowing(next, last) { index in level < 1 ? (index % 7 == 3 ? Tile.stonyDirt : Tile.dirt) : level < 4 ? Tile.boulder : Tile.boulderShade }
            last = next
        }
        part.tip(last, SIMD3(reach * 0.01, -depth * 1.3, 0), Tile.boulderShade)
        return part
    }

    // MARK: On top

    /// Tufts that grow over the edge.
    func edgeGrass(every step: Int = 2) -> Sculptor {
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
        outline = Land.softOutline(radius, at: middle, step: 10, uneven: 0.045, salt: salt)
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
        let shallow = inside(4), deep = inside(9)
        var run: Float = 0
        for index in outline.indices {
            let next = (index + 1) % outline.count, a = outline[index], b = outline[next], far = [border(a), border(b)]
            let between = corners.first { corner in
                let way = corner - middle, from = a - middle, to = b - middle
                return from.x * way.y - from.y * way.x < 0 && way.x * to.y - way.y * to.x < 0
            }
            part.ground([a, far[0]] + (between.map { [$0] } ?? []) + [far[1], b], y: 0, skin: grass)
            let foot = SIMD3(0, Self.level, 0), left = SIMD3(b.x, 0, b.y), right = SIMD3(a.x, 0, a.y)
            part.face([left + foot, right + foot, right, left], Skin(0, 1, Int(run) % 8, 0))
            part.ground([a, b, shallow[next], shallow[index]], y: Self.level) { _, _ in Tile.shallow }
            part.ground([shallow[index], shallow[next], deep[next], deep[index]], y: Self.level) { _, _ in Tile.water }
            run += simd_distance(a, b)
        }
        part.ground(deep, y: Self.level) { _, _ in Tile.deepWater }
    }

    /// Stones of different sizes along the water. They leave out the part between two angles, counted in degrees.
    func stones(salt: UInt64, open: ClosedRange<Float>) -> Sculptor {
        var part = Sculptor(), dice = Dice(salt), angle: Float = 0
        while angle < 352 {
            let size = Float(dice.roll(8...13)), turn = angle * .pi / 180
            let nearest = outline.min { a, b in
                func gap(_ p: SIMD2<Float>) -> Float { -dot(simd_normalize(p - middle), SIMD2(cos(turn), -sin(turn))) }
                return gap(a) < gap(b)
            }!
            let way = simd_normalize(nearest - middle), place = middle + SIMD2(cos(turn), -sin(turn)) * simd_length(nearest - middle) + way * Float(dice.roll(0...2))
            if !open.contains(angle) {
                part.add(Piece.pebble(size, height: size * 0.62, salt: UInt64(dice.roll(1...9999))), at: SIMD3(place.x, -1.5, place.y))
            }
            angle += size / simd_length(nearest - middle) * 180 / .pi * 1.05 + Float(dice.roll(0...7))
        }
        return part
    }
}
