import simd

/// The outline of some pixels without its stairs.
///
/// Where it goes on step by step, the corners of the steps move until they are in one line. None moves by more than half a pixel in a direction, so
/// every pixel keeps its place and its whole picture. Long sides stay straight, and something with sharp corners keeps them.
nonisolated struct SoftOutline: Sendable {
    /// How often the corners of something round give way.
    private static let rounds = 6
    /// How far something round is from the straight lines at most, in each direction.
    private static let near: Float = 0.25
    /// How far something reaches into what it touches.
    private static let hold: Float = 0.3

    /// How far the corner at every crossing of the grid moves, to the right and down.
    private(set) var moves: [SIMD2<Float>]
    /// Two pixels that only touch at a corner hang together there. That takes two corners, one for each side of the line that they are. `moves` has the
    /// one that the outline comes to on its way to the right or down.
    private(set) var others: [Int: SIMD2<Float>] = [:]

    /// A place where the outline turns, and the side that begins there.
    private struct Corner {
        var crossing: Int
        /// Whether the outline goes around a pixel here, and not into a corner between several.
        var isOuter: Bool
        /// The way that it comes from, and the one that it goes on.
        var before: Int
        var way: Int
        /// How far it is to the next corner.
        var length = 1
    }

    /// With `isOther`, it has no corners anywhere, like something that was made of clay. That tells which places belong to something else. Wherever
    /// they touch, both reach a little into each other instead of making way.
    init(_ pixels: [Bool], width: Int, isOther: ((_ x: Int, _ y: Int) -> Bool)? = nil) {
        let height = pixels.count / width, wide = width + 1
        func isSolid(_ x: Int, _ y: Int) -> Bool { x >= 0 && y >= 0 && x < width && y < height && pixels[y * width + x] }
        // Around a pixel, the outline goes to the right above it, then down, to the left and up.
        let steps = [1, wide, -1, -wide], directions: [SIMD2<Float>] = [SIMD2(1, 0), SIMD2(0, 1), SIMD2(-1, 0), SIMD2(0, -1)]
        var isOutline = [Bool](repeating: false, count: wide * (height + 1) * 4)
        for y in 0..<height {
            for x in 0..<width where isSolid(x, y) {
                let corner = y * wide + x
                if !isSolid(x, y - 1) { isOutline[corner * 4] = true }
                if !isSolid(x + 1, y) { isOutline[(corner + 1) * 4 + 1] = true }
                if !isSolid(x, y + 1) { isOutline[(corner + wide + 1) * 4 + 2] = true }
                if !isSolid(x - 1, y) { isOutline[(corner + wide) * 4 + 3] = true }
            }
        }

        moves = [SIMD2<Float>](repeating: .zero, count: wide * (height + 1))
        var isLeft = isOutline
        for start in isOutline.indices where isLeft[start] {
            var sides: [Int] = [], side = start
            repeat {
                isLeft[side] = false
                sides.append(side)
                // Where two pixels touch at a corner, it goes on along the other one.
                let way = side % 4, crossing = side / 4 + steps[way]
                let next = [(way + 3) % 4, way, (way + 1) % 4].first { isOutline[crossing * 4 + $0] }!
                side = crossing * 4 + next
            } while side != start
            let count = sides.count, first = sides.indices.first { sides[$0] % 4 != sides[($0 + count - 1) % count] % 4 }!
            var corners: [Corner] = []
            for index in first..<first + count {
                let side = sides[index % count], before = sides[(index + count - 1) % count] % 4, way = side % 4
                if way == before { corners[corners.count - 1].length += 1 } else { corners.append(Corner(crossing: side / 4, isOuter: way == (before + 1) % 4, before: before, way: way)) }
            }

            func corner(_ index: Int) -> Corner { corners[(index + 2 * corners.count) % corners.count] }
            /// Whether a side belongs to a stair: it goes around a pixel at one end and into a corner at the other.
            func isStep(_ side: Int) -> Bool { corner(side).isOuter != corner(side + 1).isOuter }
            /// How far a corner moves along one of its sides. That tilts the other one, which ends at a third side.
            func move(along side: Int, tilting other: Int, to third: Int) -> Float {
                let length = corner(side).length, height = corner(other).length
                guard isStep(other), height == 1 || isStep(side) && (length == 1 || length == 2 && height == 2) else { return 0 }
                return min(Float(min(length, corner(third).length + 1)) / 4, 0.5)
            }
            let ends = corners.indices.map { index -> SIMD2<Float> in
                let onward = move(along: index, tilting: index - 1, to: index - 2), back = move(along: index - 1, tilting: index, to: index + 1)
                return directions[corners[index].way] * onward - directions[corners[index].before] * back
            }
            /// Every crossing that the outline comes to, and whether it is the second time.
            var line: [(crossing: Int, isOther: Bool)] = []
            for (index, corner) in corners.enumerated() {
                let end = ends[index], next = ends[(index + 1) % ends.count], x = corner.crossing % wide, y = corner.crossing / wide
                let touches = !corner.isOuter && isSolid(x - 1, y - 1) == isSolid(x, y) && isSolid(x - 1, y) == isSolid(x, y - 1)
                if touches, corner.before > 1 { others[corner.crossing] = end } else { moves[corner.crossing] = end }
                line.append((corner.crossing, touches && corner.before > 1))
                // What lies between two corners gets onto the line between them, but does not move along it.
                let way = directions[corner.way], across = directions[(corner.way + 1) % 4], low = simd_dot(end, way), high = Float(corner.length) + simd_dot(next, way)
                for step in 1..<corner.length {
                    let share = (Float(step) - low) / (high - low)
                    moves[corner.crossing + steps[corner.way] * step] = across * (simd_dot(end, across) * (1 - share) + simd_dot(next, across) * share)
                    line.append((corner.crossing + steps[corner.way] * step, false))
                }
            }
            // Something that has only one or two pixels would be gone.
            guard let isOther, count > 6 else { continue }
            let places = line.map { SIMD2(Float($0.crossing % wide), Float($0.crossing / wide)) }
            /// How far each corner may go.
            let limits = line.map { corner -> (low: SIMD2<Float>, high: SIMD2<Float>) in
                let x = corner.crossing % wide, y = corner.crossing / wide
                /// Whether something else is on one side of the corner, right beside a pixel on the other side.
                func meets(_ side: SIMD2<Int>) -> Bool {
                    [0, 1].contains { step in
                        let out = side.x != 0 ? (x: x + min(side.x, 0), y: y - step) : (x: x - step, y: y + min(side.y, 0)), own = (x: out.x - side.x, y: out.y - side.y)
                        return isOther(out.x, out.y) && isSolid(own.x, own.y)
                    }
                }
                var low = SIMD2<Float>(repeating: -0.5), high = SIMD2<Float>(repeating: 0.5)
                if meets(SIMD2(-1, 0)) { high.x = -Self.hold }
                if meets(SIMD2(0, -1)) { high.y = -Self.hold }
                if meets(SIMD2(1, 0)) { low.x = Self.hold }
                if meets(SIMD2(0, 1)) { low.y = Self.hold }
                return (simd_min(low, simd_max(high, .zero)), simd_max(high, simd_min(low, .zero)))
            }
            var round = zip(line, places).map { $1 + ($0.isOther ? others[$0.crossing]! : moves[$0.crossing]) }
            let straight = round
            // Corners give way, and going a little back each time makes the sides swell instead of everything getting smaller.
            for step in 0..<Self.rounds * 2 {
                round = round.indices.map { index in
                    let middle = (round[(index + count - 1) % count] + round[(index + 1) % count]) / 2
                    let place = simd_clamp(round[index] + (middle - round[index]) * (step % 2 == 0 ? 0.5 : -0.53), straight[index] - Self.near, straight[index] + Self.near)
                    return simd_clamp(place, places[index] + limits[index].low, places[index] + limits[index].high)
                }
            }
            for (index, corner) in line.enumerated() {
                if corner.isOther { others[corner.crossing] = round[index] - places[index] } else { moves[corner.crossing] = round[index] - places[index] }
            }
        }
        // Without enough room between both corners, it stays a single one.
        for (crossing, other) in others where simd_distance(other, moves[crossing]) < 0.3 {
            others[crossing] = nil
            moves[crossing] = .zero
        }
    }

    /// Whether anything about a corner is different.
    func isMoved(_ crossing: Int) -> Bool { moves[crossing] != .zero || others[crossing] != nil }

    /// The pixels that have two corners in one place.
    func doublePixels(of view: ThingView) -> [Int] {
        guard !others.isEmpty else { return [] }
        return view.parts.indices.filter { view.parts[$0] > 0 && Self.corners(of: $0, width: view.area.width).contains { others[$0] != nil } }
    }

    /// The crossings around a pixel: the upper left one, and on from there down, to the right and up.
    static func corners(of pixel: Int, width: Int) -> [Int] {
        let first = pixel / width * (width + 1) + pixel % width
        return [first, first + width + 1, first + width + 2, first + 1]
    }

    // MARK: Tiles

    /// How far both corners of a line of pixels are apart until all of them get to their places.
    private static let gap: Float = 0.1

    /// How large the smallest half of some tiles is, when all of them are divided in the best way.
    private static func least(_ tiles: [[Int]], _ corners: [SIMD2<Float>]) -> Float {
        func size(_ a: Int, _ b: Int, _ c: Int) -> Float { cross(corners[c] - corners[a], corners[b] - corners[a]).z }
        return tiles.map { tile in
            tile.count == 3 ? size(tile[0], tile[1], tile[2]) : max(min(size(tile[0], tile[1], tile[2]), size(tile[2], tile[3], tile[0])), min(size(tile[1], tile[2], tile[3]), size(tile[3], tile[0], tile[1])))
        }.min()!
    }

    /// How far a corner moves. Where there are two, it is the one that lies in some direction.
    func move(at crossing: Int, toward way: SIMD2<Float>) -> SIMD2<Float> {
        guard let other = others[crossing] else { return moves[crossing] }
        return simd_dot(way, other - moves[crossing]) > 0 ? other : moves[crossing]
    }

    /// Adds a tile for each of some pixels to others that lie flat, one unit for a pixel. Their corners are still on the grid.
    func add(_ pixels: [Int], of view: ThingView, to mesh: inout Mesh) {
        let area = view.area, wide = area.width + 1
        mesh.edit { vertices, faces in
            var numbers: [Int: Int] = [:]
            for (index, vertex) in vertices.enumerated() { numbers[(area.height - Int(vertex.position.y.rounded())) * wide + Int(vertex.position.x.rounded())] = index }
            /// The corner of a pixel at a crossing. Where there are two, `isOther` tells which one.
            func number(_ crossing: Int, isOther: Bool) -> Int {
                let key = isOther ? -1 - crossing : crossing
                if let known = numbers[key] { return known }
                var place = SIMD2(Float(crossing % wide), Float(crossing / wide))
                if let other = others[crossing] { place += simd_normalize(isOther ? other - moves[crossing] : moves[crossing] - other) * Self.gap }
                numbers[key] = vertices.count
                vertices.append(Vertex(position: SIMD3(place.x, Float(area.height) - place.y, 0)))
                return vertices.count - 1
            }
            for pixel in pixels {
                let origin = SIMD2(Float(area.x + pixel % area.width), Float(area.y + pixel / area.width))
                // Both corners show something on the sides of the pixel that they belong to. It has the same color everywhere.
                let places: [[SIMD2<Float>]] = [[SIMD2(0.25, 0), SIMD2(0, 0.25)], [SIMD2(0, 0.75), SIMD2(0.25, 1)], [SIMD2(0.75, 1), SIMD2(1, 0.75)], [SIMD2(1, 0.25), SIMD2(0.75, 0)]]
                let ring = zip(Self.corners(of: pixel, width: area.width), places).enumerated().flatMap { index, corner -> [FaceCorner] in
                    let (crossing, places) = corner, isTwice = others[crossing] != nil
                    return (0..<(isTwice ? 2 : 1)).map { FaceCorner(vertex: number(crossing, isOther: isTwice && ($0 == 0) == (index > 1)), uv: origin + (isTwice ? places[$0] : places[0].rounded(.toNearestOrAwayFromZero)), tint: .white) }
                }
                // With so many corners, some of them may be in one line. Nothing begins at a corner that would leave a tile without any area.
                let corners = ring.map { corner -> SIMD2<Float> in
                    let place = SIMD2(vertices[corner.vertex].position.x, Float(area.height) - vertices[corner.vertex].position.y), crossing = place.rounded(.toNearestOrAwayFromZero)
                    return crossing + move(at: Int(crossing.y) * wide + Int(crossing.x), toward: place - crossing)
                }
                let choices = ring.indices.map { first in stride(from: 1, to: ring.count - 1, by: 2).map { start in ([0] + (start...min(start + 2, ring.count - 1))).map { (first + $0) % ring.count } } }
                let best = choices.max { Self.least($0, corners) < Self.least($1, corners) }!
                for tile in best { faces.append(Face(tile.map { ring[$0] }, sheet: view.sheet)) }
            }
        }
    }
}
