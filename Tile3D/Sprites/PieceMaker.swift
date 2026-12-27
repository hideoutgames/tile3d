import simd

/// Divides an area made of cells into few large pieces with three or four corners.
///
/// Pieces only have corners at the points on the outline of the area, so no corner lies in the middle of somebody else's side. The rectangle
/// around every piece is a part of the area as well, so a picture on it never shows anything from beside the area.
///
/// It goes from row to row. Where two rows are different, a line runs across the area, and between two such lines everything is a rectangle.
/// Points on the line above it are joined with those on the line below it. What is left at both ends lies between a straight wall and the
/// points closest to it, from line to line.
nonisolated struct PieceMaker {
    /// A point on the outline: the two lines of the grid that cross there, and the number that everybody else knows it by.
    private struct Point {
        var x: Int
        var y: Int
        var number: Int32
    }

    private let columns: Int
    private let rows: Int
    private let isInside: [Bool]
    private let numbers: [Int32]
    /// Where the lines of the grid are.
    private let places: (x: [Double], y: [Double])

    private var points: [Point] = []
    private var known: [Int32: Int32] = [:]
    private var triangles: [SIMD3<Int32>] = []
    /// How many cells are inside above and to the left of every crossing.
    private var sums: [Int32] = []

    /// The numbers of the corners of every piece, counterclockwise on a picture whose rows count down.
    ///
    /// `isInside` goes row by row. `points` has the number of the point at every crossing of two lines, or -1 where there is none. `x` and `y` are
    /// the places of the lines.
    static func pieces(of isInside: [Bool], points: [Int32], x: [Float], y: [Float]) -> [[Int32]] {
        func turned<Value>(_ values: [Value], columns: Int) -> [Value] {
            let rows = values.count / columns
            var result: [Value] = []
            result.reserveCapacity(values.count)
            for column in 0..<columns { for row in 0..<rows { result.append(values[row * columns + column]) } }
            return result
        }
        // With rows and columns swapped it often turns out better.
        var level = PieceMaker(isInside: isInside, numbers: points, x: x, y: y)
        var upright = PieceMaker(isInside: turned(isInside, columns: x.count - 1), numbers: turned(points, columns: x.count), x: y, y: x)
        let first = level.make(), second = upright.make()
        return (first.pieces.count, first.slant) <= (second.pieces.count, second.slant) ? first.pieces : second.pieces.map { $0.reversed() }
    }

    private init(isInside: [Bool], numbers: [Int32], x: [Float], y: [Float]) {
        (columns, rows, self.isInside, self.numbers, places) = (x.count - 1, y.count - 1, isInside, numbers, (x.map(Double.init), y.map(Double.init)))
    }

    /// Also tells how long all sides are together that go neither across nor down.
    private mutating func make() -> (pieces: [[Int32]], slant: Double) {
        sums = [Int32](repeating: 0, count: (columns + 1) * (rows + 1))
        for y in 0..<rows {
            var row: Int32 = 0
            for x in 0..<columns {
                if isInside[y * columns + x] { row += 1 }
                sums[(y + 1) * (columns + 1) + x + 1] = sums[y * (columns + 1) + x + 1] + row
            }
        }
        findTriangles()
        return joined()
    }

    // MARK: Triangles

    /// A rectangle that goes on for as long as the rows do not change.
    private struct Slab {
        var left: Int
        var right: Int
        /// The points on the line above it.
        var upper: [Point]
    }

    private mutating func findTriangles() {
        var open: [Slab] = [], leftWalls: [Int: [Point]] = [:], rightWalls: [Int: [Point]] = [:]
        for y in 0...rows {
            let line = y * (columns + 1), runs = runs(inRow: y)
            var next: [Slab] = [], isOld = Set<Int>()
            for slab in open {
                if runs.contains(where: { $0.left == slab.left && $0.right == slab.right }), numbers[line + slab.left] < 0, numbers[line + slab.right] < 0 {
                    next.append(slab)
                    isOld.insert(slab.left)
                    continue
                }
                let lower = points(onLine: y, slab.left...slab.right), first = lower.first!, last = lower.last!
                addStrip(slab.upper, lower)
                leftWalls[slab.left]!.append(first)
                rightWalls[slab.right]!.append(last)
                if first.x == slab.left { fill(leftWalls.removeValue(forKey: slab.left)!, isLeft: true) }
                if last.x == slab.right { fill(rightWalls.removeValue(forKey: slab.right)!, isLeft: false) }
            }
            for run in runs where !isOld.contains(run.left) {
                let upper = points(onLine: y, run.left...run.right)
                if upper.first!.x == run.left { leftWalls[run.left] = [upper.first!] }
                if upper.last!.x == run.right { rightWalls[run.right] = [upper.last!] }
                next.append(Slab(left: run.left, right: run.right, upper: upper))
            }
            open = next
        }
    }

    /// Cells of a row that are inside without a gap between them.
    private func runs(inRow y: Int) -> [(left: Int, right: Int)] {
        guard y < rows else { return [] }
        var result: [(left: Int, right: Int)] = [], x = 0
        while x < columns {
            guard isInside[y * columns + x] else { x += 1; continue }
            let left = x
            while x < columns, isInside[y * columns + x] { x += 1 }
            result.append((left, x))
        }
        return result
    }

    private func points(onLine y: Int, _ range: ClosedRange<Int>) -> [Point] {
        range.compactMap { x in
            let number = numbers[y * (columns + 1) + x]
            return number < 0 ? nil : Point(x: x, y: y, number: number)
        }
    }

    private mutating func add(_ a: Point, _ b: Point, _ c: Point) {
        func index(_ point: Point) -> Int32 {
            if let index = known[point.number] { return index }
            known[point.number] = Int32(points.count)
            points.append(point)
            return Int32(points.count - 1)
        }
        triangles.append(SIMD3(index(a), index(b), index(c)))
    }

    /// Joins the points on two lines, with sides that are as upright as possible.
    private mutating func addStrip(_ upper: [Point], _ lower: [Point]) {
        let wide = lower.count
        // How much is missing for all sides together from every pair of points to the end.
        var costs = [Double](repeating: 0, count: upper.count * wide)
        for a in upper.indices.reversed() {
            for b in lower.indices.reversed() {
                let down = a + 1 < upper.count ? costs[(a + 1) * wide + b] : .infinity, across = b + 1 < wide ? costs[a * wide + b + 1] : .infinity
                costs[a * wide + b] = abs(places.x[upper[a].x] - places.x[lower[b].x]) + (min(down, across).isFinite ? min(down, across) : 0)
            }
        }
        var a = 0, b = 0
        while a + 1 < upper.count || b + 1 < wide {
            if b + 1 == wide || a + 1 < upper.count && costs[(a + 1) * wide + b] <= costs[a * wide + b + 1] {
                add(upper[a], lower[b], upper[a + 1])
                a += 1
            } else {
                add(upper[a], lower[b], lower[b + 1])
                b += 1
            }
        }
    }

    /// Fills the space between a wall and the points closest to it. The first and the last one are the ends of the wall.
    private mutating func fill(_ chain: [Point], isLeft: Bool) {
        var pending = [(first: 0, last: chain.count - 1)]
        while let (first, last) = pending.popLast() {
            guard last - first > 1 else { continue }
            // Nothing is between the wall and the closest point. Of several in one line, the next one comes first, or it would lie on a side.
            func rank(_ index: Int) -> (Int, Int) {
                let x = chain[index].x, order = x == chain[last].x ? last - index : x == chain[first].x ? index - first : abs(2 * index - first - last)
                return (isLeft ? x : -x, order)
            }
            let closest = (first + 1..<last).min { rank($0) < rank($1) }!
            if isLeft { add(chain[first], chain[last], chain[closest]) } else { add(chain[first], chain[closest], chain[last]) }
            pending += [(first, closest), (closest, last)]
        }
    }

    // MARK: Joining

    /// How good a piece is, from 0 for one that is folded or shows something else to 1 for a rectangle.
    private func quality(_ piece: [Int32]) -> Double {
        let corners = piece.map { points[Int($0)] }, places = corners.map { SIMD2(places.x[$0.x], -places.y[$0.y]) }, count = piece.count, wide = columns + 1
        let left = corners.map(\.x).min()!, right = corners.map(\.x).max()!, top = corners.map(\.y).min()!, bottom = corners.map(\.y).max()!
        guard Int(sums[bottom * wide + right] - sums[top * wide + right] - sums[bottom * wide + left] + sums[top * wide + left]) == (right - left) * (bottom - top) else { return 0 }
        let angles = (0..<count).map { corner -> Double in
            let before = places[(corner + 1) % count] - places[corner], after = places[(corner + 2) % count] - places[(corner + 1) % count]
            return cross(before, after).z / (simd_length(before) * simd_length(after))
        }
        return angles.min()! > 1e-3 ? angles.min()! : 0
    }

    /// Goes around two pieces that share the side from the first corner of `one` to its second.
    private static func around(_ one: [Int32], _ other: [Int32]) -> [Int32] {
        let start = other.firstIndex(of: one[0])!
        return Array(one[1...]) + (0..<other.count - 1).map { other[(start + $0) % other.count] }
    }

    /// Joins as many triangles as possible in pairs.
    private func joined() -> (pieces: [[Int32]], slant: Double) {
        var pieces = pairs()
        joinLoners(&pieces)
        var slant = 0.0
        for piece in pieces {
            for corner in piece.indices {
                let a = points[Int(piece[corner])], b = points[Int(piece[(corner + 1) % piece.count])]
                if a.x != b.x, a.y != b.y { slant += simd_length(SIMD2(places.x[a.x] - places.x[b.x], places.y[a.y] - places.y[b.y])) }
            }
        }
        return (pieces.map { $0.map { points[Int($0)].number } }, slant)
    }

    private func pairs() -> [[Int32]] {
        var sides: [SIMD2<Int32>: Int] = [:], pairs: [(triangles: (Int, Int), quad: [Int32], quality: Double)] = [], own = [[Int]](repeating: [], count: triangles.count)
        for (index, triangle) in triangles.enumerated() {
            for corner in 0..<3 {
                let side = SIMD2(triangle[corner], triangle[(corner + 1) % 3])
                sides[side] = index
                guard let other = sides[SIMD2(side.y, side.x)] else { continue }
                let quad = Self.around([side.x, side.y, triangle[(corner + 2) % 3]], (0..<3).map { triangles[other][$0] }), quality = quality(quad)
                guard quality > 0 else { continue }
                own[index].append(pairs.count)
                own[other].append(pairs.count)
                pairs.append(((index, other), quad, quality))
            }
        }
        var isTaken = [Bool](repeating: false, count: triangles.count), choices = own.map(\.count), lonely = choices.indices.filter { choices[$0] == 1 }, pieces: [[Int32]] = []
        func isFree(_ pair: Int) -> Bool { !isTaken[pairs[pair].triangles.0] && !isTaken[pairs[pair].triangles.1] }
        func take(_ index: Int) {
            let both = [pairs[index].triangles.0, pairs[index].triangles.1]
            for triangle in both { isTaken[triangle] = true }
            pieces.append(pairs[index].quad)
            for other in both.flatMap({ own[$0] }) {
                for next in [pairs[other].triangles.0, pairs[other].triangles.1] where !isTaken[next] {
                    choices[next] -= 1
                    if choices[next] == 1 { lonely.append(next) }
                }
            }
        }
        // Whoever has a single mate left goes first, or would stay alone.
        func takeLonely() { while let triangle = lonely.popLast() { if !isTaken[triangle], let only = own[triangle].first(where: isFree) { take(only) } } }
        takeLonely()
        for index in pairs.indices.sorted(by: { (pairs[$1].quality, $0) < (pairs[$0].quality, $1) }) where isFree(index) {
            take(index)
            takeLonely()
        }
        return pieces + triangles.indices.filter { !isTaken[$0] }.map { index in (0..<3).map { triangles[index][$0] } }
    }

    /// Lets triangles that are still alone wander through the quads around them, until two of them meet and become one more quad.
    ///
    /// A triangle and a quad beside it have five corners together. They can be divided in other ways, and then the triangle is somewhere else.
    private func joinLoners(_ pieces: inout [[Int32]]) {
        struct Step { var triangle: [Int32], before: Int, passed: Int, quad: [Int32] }
        var owners: [SIMD2<Int32>: Int] = [:]
        func note(_ owner: Int?, _ piece: [Int32]) { for corner in piece.indices { owners[SIMD2(piece[corner], piece[(corner + 1) % piece.count])] = owner } }
        for (index, piece) in pieces.enumerated() { note(index, piece) }
        for start in pieces.indices where pieces[start].count == 3 {
            var steps = [Step(triangle: pieces[start], before: -1, passed: start, quad: [])], seen: Set<Set<Int32>> = [Set(pieces[start])], next = 0
            search: while next < steps.count, next < 400 {
                let triangle = steps[next].triangle
                for corner in 0..<3 {
                    let sides = [triangle[corner], triangle[(corner + 1) % 3], triangle[(corner + 2) % 3]]
                    guard let other = owners[SIMD2(sides[1], sides[0])] else { continue }
                    var way = next
                    while way >= 0, steps[way].passed != other { way = steps[way].before }
                    guard way < 0 else { continue }
                    let ring = Self.around(sides, pieces[other])
                    if ring.count == 4 {
                        guard quality(ring) > 0 else { continue }
                        var changes = [(start, []), (other, ring)]
                        way = next
                        while steps[way].before >= 0 {
                            changes.append((steps[way].passed, steps[way].quad))
                            way = steps[way].before
                        }
                        for (index, _) in changes { note(nil, pieces[index]) }
                        for (index, piece) in changes {
                            pieces[index] = piece
                            note(index, piece)
                        }
                        break search
                    }
                    for ear in 0..<5 {
                        let triangle = [ring[ear], ring[(ear + 1) % 5], ring[(ear + 2) % 5]], quad = [ring[(ear + 2) % 5], ring[(ear + 3) % 5], ring[(ear + 4) % 5], ring[ear]]
                        guard !seen.contains(Set(triangle)), quality(triangle) > 0, quality(quad) > 0 else { continue }
                        seen.insert(Set(triangle))
                        steps.append(Step(triangle: triangle, before: next, passed: other, quad: quad))
                    }
                }
                next += 1
            }
        }
        pieces.removeAll(where: \.isEmpty)
    }
}
