import simd

/// A box in a picture that was drawn from above at an angle, like things in an isometric game. Three of its sides show, and each is a picture of its own.
///
/// Its upper and its lower edge go down or up by as much everywhere, usually by one pixel for every two to the side. Together with where they turn, that
/// tells how long all of its edges are.
nonisolated struct IsometricBox: Sendable {
    /// The lower left side, as somebody sees it who stands right in front of it.
    let front: PixelImage
    /// The lower right one, seen from there.
    let side: PixelImage
    /// The upper one, with the front at its lower edge.
    let top: PixelImage
    /// Which of them every pixel of the picture belongs to, in this order from 0 to 2, or -1.
    let owners: [Int]
    /// Whether it surely is a box. Something round can have the same outline, but its light does not end at the edges of a box.
    let isLikely: Bool

    /// Everything smaller than this looks like anything.
    private static let least = 8

    /// `solid` says which pixels count, such as those without the outline. A `line` between two sides shows what is beside it instead.
    init?(_ image: PixelImage, solid: [Bool], line: [Bool]) {
        let width = image.width, height = image.height
        // Where the thing begins and ends in every column.
        let ends = (0..<width).map { x -> Range<Int>? in
            guard let first = (0..<height).first(where: { solid[$0 * width + x] }), let last = (0..<height).last(where: { solid[$0 * width + x] }) else { return nil }
            return first..<last + 1
        }
        guard let left = ends.firstIndex(where: { $0 != nil }), let right = ends.lastIndex(where: { $0 != nil }), right - left + 1 >= Self.least, !ends[left...right].contains(nil) else { return nil }
        let columns = ends[left...right].map { $0! }, wide = columns.count
        // Something with holes is no box.
        guard solid.count(where: \.self) * 100 >= columns.reduce(0, { $0 + $1.count }) * 97 else { return nil }
        let shapes = Shape.all(columns)
        guard let best = shapes.first else { return nil }
        // With an odd number of columns, the outline alone does not tell whose the last one is. Then the colors do.
        let shape = shapes.count == 1 ? best : shapes.map { shape -> (shape: Shape, rest: Float) in
            let owners = Self.owners(shape, columns, left: left, width: width, count: solid.count)
            return (shape, (0..<3).reduce(0) { sum, side in sum + Self.spread(owners.indices.filter { owners[$0] == side }.map { image.pixels[$0].lab }) })
        }.min { $0.rest < $1.rest }!.shape
        let (long, deep, high) = (shape.front, wide - shape.front, shape.high)

        func start(_ x: Int) -> Int { shape.start(columns[x]) }
        var owners = Self.owners(shape, columns, left: left, width: width, count: solid.count)

        // Soft edges are half clear, and a box has none. Glass stays the way it is.
        var colors = image.pixels
        if colors.indices.count(where: { solid[$0] && colors[$0].a == 255 }) * 10 >= solid.count(where: \.self) * 8 { for index in colors.indices where solid[index] { colors[index].a = 255 } }
        // A line where two sides meet would be a dark stripe at the edge of one of them.
        for index in owners.indices where owners[index] >= 0 && line[index] {
            let around = StudioSprite.around(index, width: width, count: owners.count, steps: 2)
            guard around.contains(where: { owners[$0] >= 0 && owners[$0] != owners[index] }) else { continue }
            func way(_ other: Int) -> Int { let x = other % width - index % width, y = other / width - index / width; return x * x + y * y }
            if let near = around.filter({ owners[$0] == owners[index] && !line[$0] }).min(by: { (way($0), $0) < (way($1), $1) }) { colors[index] = colors[near] }
        }
        func color(_ x: Int, _ y: Int) -> RGBA { colors[min(max(y, columns[x].lowerBound), columns[x].upperBound - 1) * width + left + x] }

        /// Whether the first row of a side only is the edge of the upper one, because it has the color of that one or something between both.
        func isEdge(_ side: Range<Int>) -> Bool {
            guard high > 2 else { return false }
            return side.count { x in
                let above = color(x, start(x) - 1).lab, own = color(x, start(x)).lab, below = color(x, start(x) + 1).lab, way = above - below
                guard simd_length(way) > 0.08, case let share = simd_dot(own - below, way) / simd_length_squared(way), share > 0.35 else { return false }
                return simd_distance(own, below + way * min(share, 1)) < 0.03
            } * 10 >= side.count * 8
        }
        // Both lower sides only have to slide up or down column by column. Something flat still has an edge.
        let tall = max(high, 1)
        func picture(_ side: Range<Int>) -> PixelImage {
            let isEdge = isEdge(side)
            if isEdge { for x in side { owners[start(x) * width + left + x] = 2 } }
            return PixelImage(width: side.count, height: tall, pixels: (0..<side.count * tall).map { index in
                let x = side.lowerBound + index % side.count, y = index / side.count
                return color(x, start(x) + (y == 0 && isEdge ? 1 : y))
            })
        }
        front = picture(0..<long)
        side = picture(long..<wide)
        top = Self.top(shape, long, deep, columns, start) { color($0, $1) }
        self.owners = owners
        isLikely = shape.isExact && (high < 3 || Self.isLit([front, side, top]))
    }

    private static func owners(_ shape: Shape, _ columns: [Range<Int>], left: Int, width: Int, count: Int) -> [Int] {
        var owners = [Int](repeating: -1, count: count)
        for (x, column) in columns.enumerated() { for y in column { owners[y * width + left + x] = y < shape.start(column) ? 2 : x < shape.front ? 0 : 1 } }
        return owners
    }

    /// Turns the upper side by an eighth and makes it as deep as it is. Every pixel of it covers parts of a few in the picture, and gets the color that has
    /// the most of them, together with those that look like it. When there are two, the one that is less frequent counts, or dots and thin lines would be gone.
    private static func top(_ shape: Shape, _ long: Int, _ deep: Int, _ columns: [Range<Int>], _ start: (Int) -> Int, _ color: (Int, Int) -> RGBA) -> PixelImage {
        let same: Float = 0.06
        func place(_ tone: SIMD3<Float>) -> SIMD3<Int32> { SIMD3<Int32>((tone / same).rounded(.toNearestOrAwayFromZero)) }
        var tones: [RGBA: SIMD3<Float>] = [:], counts: [SIMD3<Int32>: Int] = [:]
        for x in columns.indices {
            for y in columns[x].lowerBound..<max(start(x), columns[x].lowerBound + 1) {
                let color = color(x, y), tone = tones[color] ?? color.lab
                tones[color] = tone
                counts[place(tone), default: 0] += 1
            }
        }
        // The middle is right between two pixels, or between four. With these, all of them get as many.
        let steps = (across: [-0.4, -0.1, 0.1, 0.4], down: [-0.3, -0.2, 0.2, 0.3])
        return PixelImage(width: long, height: deep, pixels: (0..<long * deep).map { index in
            let middle = SIMD2(Double(index % long), Double(deep - 1 - index / long)) + 0.5
            var shares: [(color: RGBA, tone: SIMD3<Float>, count: Int)] = []
            for across in steps.across {
                for down in steps.down {
                    let (i, j) = (middle.x + across, middle.y + down), x = min(max(Int(i + j), 0), columns.count - 1)
                    let color = color(x, min(Int((shape.left + (i - j) * shape.slope).rounded(.down)), max(start(x), columns[x].lowerBound + 1) - 1)), tone = tones[color] ?? color.lab
                    if let known = shares.firstIndex(where: { simd_distance($0.tone, tone) < same }) { shares[known].count += 1 } else { shares.append((color, tone, 1)) }
                }
            }
            let most = shares.map(\.count).max()!
            return shares.filter { $0.count * 10 >= most * 8 }.min { counts[place($0.tone), default: 0] < counts[place($1.tone), default: 0] }!.color
        })
    }

    /// Whether the upper side is lit in another way than both others, and each of them in the same way everywhere. On something round, the light changes
    /// little by little. Grass on a block and gaps between planks go on from left to right, so only the halves beside each other have to be alike.
    private static func isLit(_ sides: [PixelImage]) -> Bool {
        let means = sides.map { mean($0.pixels.map(\.lab)) }, least = min(simd_distance(means[2], means[0]), simd_distance(means[2], means[1]))
        func change(_ image: PixelImage, _ isFirst: (Int, Int) -> Bool) -> Float {
            let halves = [true, false].map { half in mean(image.pixels.indices.filter { isFirst($0 % image.width, $0 / image.width) == half }.map { image.pixels[$0].lab }) }
            return simd_distance(halves[0], halves[1])
        }
        let changes = sides.map { image in change(image) { x, _ in x * 2 < image.width } } + [change(sides[2]) { _, y in y * 2 < sides[2].height }]
        return least > 0.05 && least > 1.5 * changes.max()!
    }

    private static func mean(_ tones: [SIMD3<Float>]) -> SIMD3<Float> { tones.reduce(.zero, +) / Float(max(tones.count, 1)) }
    /// How far all of them are from their average, together.
    private static func spread(_ tones: [SIMD3<Float>]) -> Float { let mean = mean(tones); return tones.reduce(0) { $0 + simd_distance_squared($1, mean) } }

    /// The outline of a box.
    private struct Shape {
        /// How many columns the lower left side has.
        var front: Int
        /// Where the upper left edge begins at the left end, how far it goes up from column to column, and how high the sides are.
        var left: Double
        var slope: Double
        var height: Double
        /// How far off the edges are on average, squared.
        var rest: Double
        /// Drawing in pixels alone makes it up to 0.123, and a bit more with soft edges. For something round it is twice as much, and even more in a large
        /// picture.
        var isExact: Bool

        var high: Int { max(Int(height.rounded()), 0) }
        /// The first row of the sides in a column. They end where the thing does, so stairs in the drawing do not matter.
        func start(_ column: Range<Int>) -> Int { max(column.upperBound - high, column.lowerBound) }

        /// Tries every place where the lower edge can turn. The upper one turns as far from the other end. The best one comes first, with those that are
        /// about as good.
        static func all(_ columns: [Range<Int>]) -> [Shape] {
            let count = Double(columns.count), uppers = columns.map { Double($0.lowerBound) }, lowers = columns.map { Double($0.upperBound) }
            let upperMean = uppers.reduce(0, +) / count, lowerMean = lowers.reduce(0, +) / count
            let shapes = (2...columns.count - 2).compactMap { front -> Shape? in
                let turn = Double(front), back = count - turn
                // How far both edges are up or down in each column, for a slope of 1.
                let rises = columns.indices.map { x -> Double in let place = Double(x) + 0.5; return place < back ? -place : place - 2 * back }
                let falls = columns.indices.map { x -> Double in let place = Double(x) + 0.5; return place < turn ? place : 2 * turn - place }
                let rise = rises.reduce(0, +) / count, fall = falls.reduce(0, +) / count
                var above = 0.0, below = 0.0
                for x in columns.indices {
                    let (up, down) = (rises[x] - rise, falls[x] - fall)
                    above += up * (uppers[x] - upperMean) + down * (lowers[x] - lowerMean)
                    below += up * up + down * down
                }
                guard below > 0 else { return nil }
                // Two pixels to the side for each one up or down are usual, and on a short edge, the stairs of that look a little flatter.
                let measured = above / below, slope = abs(measured - 0.5) < 1 / count ? 0.5 : measured
                // From much farther above or below, it would be drawn in another way.
                guard slope > 0.4, slope < 0.65 else { return nil }
                let left = upperMean - slope * rise, foot = lowerMean - slope * fall
                let gaps = columns.indices.flatMap { x -> [Double] in [abs(left + slope * rises[x] - uppers[x]), abs(foot + slope * falls[x] - lowers[x])] }
                guard foot - left > -0.6, gaps.count(where: { $0 <= 1.1 }) * 100 >= gaps.count * 90 else { return nil }
                let rest = gaps.reduce(0) { $0 + $1 * $1 } / Double(gaps.count)
                return Shape(front: front, left: left, slope: slope, height: foot - left, rest: rest, isExact: rest < (count > 16 ? 0.195 : 0.13))
            }
            .sorted { ($0.rest, $0.front) < ($1.rest, $1.front) }
            guard let best = shapes.first else { return [] }
            return shapes.filter { $0.rest <= best.rest * 1.3 && abs($0.front - best.front) <= 1 }
        }
    }
}
