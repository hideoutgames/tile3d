import simd

/// How high a skin rises over some pixels that is held at their outline while air blows it up.
///
/// It gets higher where there is more room, and there is no edge anywhere on it. At the outline it goes straight up, which tiles cannot do. So it is a
/// little higher than nothing there, as if it went on a bit farther, and all corners lie on something that is round.
nonisolated struct SoftSkin {
    /// From 0 to 1 at the highest place, for every corner of the pixels. All of them are zero where nothing is wider than a pixel.
    private(set) var heights: [Float]

    /// How far it goes on behind the outline, in pixels.
    private static let rim: Float = 0.2

    init(_ solid: [Bool], width: Int, outline: SoftOutline) {
        let height = solid.count / width, wide = width + 1
        func isSolid(_ x: Int, _ y: Int) -> Bool { x >= 0 && y >= 0 && x < width && y < height && solid[y * width + x] }
        /// Corners between four pixels, and how much whatever is on the right, below, on the left and above counts there.
        var inside: [(place: Int, shares: SIMD4<Float>, sum: Float)] = []
        /// Those at the outline, with the two beside them on it and all that are not on it.
        var edge: [(place: Int, beside: [Int], within: [(place: Int, share: Float)])] = []
        for y in 0...height {
            for x in 0...width {
                let place = y * wide + x, around = [isSolid(x, y), isSolid(x - 1, y), isSolid(x - 1, y - 1), isSolid(x, y - 1)], count = around.count { $0 }
                if count == 4 {
                    // The outline may be closer than the next corner, or farther away.
                    let way = SIMD4(1 + outline.move(at: place + 1, toward: SIMD2(-1, 0)).x, 1 + outline.move(at: place + wide, toward: SIMD2(0, -1)).y,
                                    1 - outline.move(at: place - 1, toward: SIMD2(1, 0)).x, 1 - outline.move(at: place - wide, toward: SIMD2(0, 1)).y)
                    let across = way.x + way.z, down = way.y + way.w, shares = 2 / (way * SIMD4(across, down, across, down))
                    inside.append((place, shares, shares.sum()))
                } else if count > 0 {
                    // Between two pixels of which only one is solid there is a side of the outline: below, on the left, above and on the right.
                    let beside = [(0, 1, wide), (1, 2, -1), (2, 3, -wide), (3, 0, 1)].filter { around[$0.0] != around[$0.1] }.map { place + $0.2 }
                    let within = [-1, 0, 1].flatMap { row in
                        [-1, 0, 1].compactMap { column -> (place: Int, share: Float)? in
                            guard [(0, 0), (-1, 0), (-1, -1), (0, -1)].allSatisfy({ isSolid(x + column + $0.0, y + row + $0.1) }) else { return nil }
                            let way = SIMD2(Float(column), Float(row))
                            return (place + row * wide + column, Self.rim / (Self.rim + simd_distance(way, outline.move(at: place, toward: way))))
                        }
                    }
                    edge.append((place, beside, within))
                }
            }
        }

        heights = [Float](repeating: 0, count: wide * (height + 1))
        guard !inside.isEmpty else { return }
        // Every corner settles between those around it, and a little above them. Going farther than that every time gets there much sooner.
        let speed = 2 / (1 + sin(.pi / Float(max(min(width, height), 2) + 1)))
        for _ in 0..<400 {
            var change: Float = 0, most: Float = 0
            for (place, shares, sum) in inside {
                let around = SIMD4(heights[place + 1], heights[place + wide], heights[place - 1], heights[place - wide])
                let step = ((1 + (shares * around).sum()) / sum - heights[place]) * speed
                heights[place] += step
                (change, most) = (max(change, abs(step)), max(most, heights[place]))
            }
            let rims = edge.map { corner in corner.within.reduce(0) { max($0, heights[$1.place] * $1.share) } }
            for (corner, rim) in zip(edge, rims) {
                let beside = corner.beside.reduce(0) { $0 + heights[$1] } / Float(max(corner.beside.count, 1))
                heights[corner.place] = corner.within.isEmpty ? beside / 2 : (rim + beside) / 2
            }
            if change < most * 1e-3 { break }
        }
        let most = heights.max()!
        heights = heights.map { ($0 / most).squareRoot() }
    }
}
