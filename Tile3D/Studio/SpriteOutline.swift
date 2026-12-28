import simd

/// The line around a thing in a picture, and the lines of the same color between its parts.
///
/// It can have any color, and more than one. What makes it a line is that it goes all around and is as wide everywhere, with something brighter right
/// behind it, or something darker everywhere. Shade is only on one side of a thing, and a pattern has no order.
nonisolated struct SpriteOutline: Sendable {
    /// Every pixel of the line.
    private(set) var isLine: [Bool]
    /// Those that have nothing behind them.
    private(set) var isRim: [Bool]
    /// How many pixels wide it is at most places.
    private(set) var width = 1
    /// Whether it surely is one.
    private(set) var isLikely = false

    /// A pixel at the edge of the thing, and what there is behind it.
    private struct Place {
        var index: Int
        /// How far it is to the next pixel of another color that is not at the edge. Nil when there is none nearby.
        var reach: Int?
        /// How much brighter that is.
        var change: Float = 0
        /// Whether there is anything behind it at all. A whisker has nothing.
        var isDecided: Bool
    }

    /// Colors with less between them look the same.
    private static let same: Float = 0.06

    init(_ solid: [Bool], width columns: Int, colors: [RGBA], tones: [SIMD3<Float>]) {
        let rows = solid.count / columns, count = solid.count, none = [Bool](repeating: false, count: count)
        (isLine, isRim) = (none, none)
        func isOutside(_ x: Int, _ y: Int) -> Bool { x < 0 || y < 0 || x >= columns || y >= rows || !solid[y * columns + x] }
        /// All pixels of the picture within some steps, also across corners.
        func near(_ index: Int, _ steps: Int) -> [Int] {
            let x = index % columns, y = index / columns
            return (max(y - steps, 0)...min(y + steps, rows - 1)).flatMap { row in (max(x - steps, 0)...min(x + steps, columns - 1)).map { row * columns + $0 } }
        }
        func steps(_ a: Int, _ b: Int) -> Int { max(abs(a % columns - b % columns), abs(a / columns - b / columns)) }

        let isEdge = solid.indices.map { index -> Bool in
            let (x, y) = (index % columns, index / columns)
            return solid[index] && (isOutside(x - 1, y) || isOutside(x + 1, y) || isOutside(x, y - 1) || isOutside(x, y + 1))
        }
        let most = max(min(columns, rows) / 10, 2)
        let edge = solid.indices.filter { isEdge[$0] }.map { index -> Place in
            let behind = near(index, most).filter { solid[$0] && !isEdge[$0] }
            var place = Place(index: index, isDecided: behind.contains { steps($0, index) == 1 })
            let others = behind.filter { simd_distance(tones[$0], tones[index]) > Self.same }
            if let reach = others.map({ steps($0, index) }).min() {
                let next = others.filter { steps($0, index) == reach }
                (place.reach, place.change) = (reach, next.reduce(0) { $0 + tones[$1].x - tones[index].x } / Float(next.count))
            }
            return place
        }
        let decided = edge.filter(\.isDecided)
        guard decided.count * 2 >= edge.count else { return }

        // As wide as it is most often. A bit more or less happens where it turns. It is darker than what is behind it. With the same color all around, it
        // can be brighter as well.
        let atEdge = Dictionary(grouping: edge) { colors[$0.index] }.mapValues { (count: $0.count, tone: tones[$0[0].index]) }
        let main = atEdge.values.map { one in atEdge.values.reduce(0) { simd_distance($1.tone, one.tone) < Self.same ? $0 + $1.count : $0 } }.max()!, isUniform = main * 100 >= edge.count * 85
        func isRight(_ place: Place) -> Bool { place.reach != nil && (isUniform || place.change > 0.03) }
        let right = decided.filter(isRight), usual = (1...most).max { a, b in (right.count { $0.reach == a }, -a) < (right.count { $0.reach == b }, -b) }!
        func isGood(_ place: Place) -> Bool { isRight(place) && abs(place.reach! - usual) <= 1 }
        let good = decided.filter(isGood), share = Float(good.count) / Float(decided.count)
        width = share >= 0.6 ? usual : 1

        // The colors that go around the thing. Others that are as dark may be hair or a boot.
        var counts: [RGBA: Int] = [:]
        for place in edge where isGood(place) || tones[place.index].x < 0.42 { counts[colors[place.index], default: 0] += 1 }
        let ink = Set(counts.filter { $0.value * 12 >= edge.count }.keys), isInk = solid.indices.map { solid[$0] && ink.contains(colors[$0]) }
        // Dark hair and the like are more than a line. One of those is never wider than two together, where it goes around two things that touch.
        var isThick = none
        let side = 2 * width + 1
        if columns >= side, rows >= side {
            for y in 0...rows - side {
                for x in 0...columns - side {
                    let block = (0..<side).flatMap { row in (0..<side).map { (y + row) * columns + x + $0 } }
                    if block.allSatisfy({ isInk[$0] }) { for index in block { isThick[index] = true } }
                }
            }
        }
        func isThin(_ place: Place) -> Bool { isInk[place.index] && !isThick[place.index] }
        let isDark = edge.count { isThin($0) && tones[$0.index].x < 0.42 } * 10 >= edge.count * 6
        guard isDark || share >= 0.75 || isUniform && edge.count(where: isThin) * 4 >= edge.count * 3 else { return }

        let isMixed = width > 1 && atEdge.values.allSatisfy { $0.count * 2 < edge.count }
        for place in edge where isGood(place) || isThin(place) {
            isLine[place.index] = true
            // Behind it, as long as it goes on. Something that only looks like it is a shoe or a sleeve, unless the line has many colors itself.
            for index in near(place.index, isGood(place) ? place.reach! - 1 : 0) where solid[index] && (colors[index] == colors[place.index] || isMixed && simd_distance(tones[index], tones[place.index]) <= Self.same) { isLine[index] = true }
        }
        // From there on between the parts. A color that shade has as well is only a line there with something brighter on both sides.
        var open = isLine.indices.filter { isLine[$0] }
        let own = Dictionary(grouping: open) { colors[$0] }.mapValues(\.count), drawn = ink.filter { color in own[color, default: 0] * 2 >= colors.indices.count { solid[$0] && colors[$0] == color } }
        func isBetween(_ index: Int) -> Bool {
            [(1, 0), (0, 1), (1, 1), (1, -1)].contains { across, down in
                var length = 1
                return [1, -1].allSatisfy { way in
                    var (x, y) = (index % columns + across * way, index / columns + down * way)
                    while !isOutside(x, y), isInk[y * columns + x], length <= 2 * width { (x, y, length) = (x + across * way, y + down * way, length + 1) }
                    return length <= 2 * width && !isOutside(x, y) && tones[y * columns + x].x > tones[index].x + 0.03
                }
            }
        }
        while let index = open.popLast() {
            for next in near(index, 1) where isInk[next] && !isThick[next] && !isLine[next] && (drawn.contains(colors[next]) || isBetween(next)) {
                isLine[next] = true
                open.append(next)
            }
        }
        // Whiskers and other things that are nothing but a line stay what they are. The outer half of a wide line has other pixels of it on all sides.
        let line = isLine
        func isBlock(_ index: Int) -> Bool {
            let x = index % columns, y = index / columns
            return [(-1, -1), (0, -1), (-1, 0), (0, 0)].contains { left, top in
                (0..<4).allSatisfy { corner in
                    let (x, y) = (x + left + corner % 2, y + top + corner / 2)
                    return x >= 0 && y >= 0 && x < columns && y < rows && line[y * columns + x]
                }
            }
        }
        for index in line.indices where line[index] {
            let gap = near(index, width + 1).filter { solid[$0] && !line[$0] }.map { steps($0, index) }.min()
            if gap != 1, gap == nil || !isBlock(index) { isLine[index] = false }
        }
        // Without anything inside, there would be nothing left.
        guard solid.indices.contains(where: { solid[$0] && !isLine[$0] }) else {
            isLine = none
            return
        }

        // What lies near the line stands out from it, and hardly any of it is as dark. Shade gets darker little by little, and some things are dark all over.
        var gaps: [Float] = [], beside = 0, level = 0
        for index in solid.indices where solid[index] && !isLine[index] {
            func way(_ other: Int) -> Int { let x = other % columns - index % columns, y = other / columns - index / columns; return x * x + y * y }
            let line = near(index, 3).filter { isLine[$0] && isEdge[$0] }
            guard let least = line.map(way).min() else { continue }
            let closest = line.filter { way($0) == least }, count = Float(closest.count)
            beside += 1
            let light = closest.reduce(0) { $0 + tones[$1].x } / count
            if tones[index].x <= light + 0.03 { level += 1 }
            if least <= 2 * width * width { gaps.append(closest.reduce(0) { $0 + simd_distance(tones[$1], tones[index]) } / count) }
        }
        gaps.sort()
        // A crate can have a frame, which goes around it as well.
        let xs = edge.map { $0.index % columns }, ys = edge.map { $0.index / columns }, isBox = solid.count { $0 } * 100 >= (xs.max()! - xs.min()! + 1) * (ys.max()! - ys.min()! + 1) * 96
        // Somebody draws a line with few colors, or with one that stands out a lot. Shade has many that do not.
        var rest = edge.count * 8 / 10, few = 0
        for count in atEdge.values.map(\.count).sorted(by: >) where rest > 0 { (rest, few) = (rest - count, few + 1) }
        let gap = gaps.isEmpty ? 0 : gaps[gaps.count / 2], isDrawn = isUniform || share >= 0.85 && level * 5 <= beside && (few <= 3 || gap >= 0.15)
        // With hardly any contrast, it at least has to be darker than the thing. A flame is not.
        let isDarker = level * 10 <= beside * 3
        isLikely = isDark ? isDarker : !isBox && gap >= (isDarker ? 0.08 : 0.095) && isDrawn
        isRim = rim(solid, columns: columns, edge: edge.filter { isLine[$0.index] }.map { ($0.index, $0.reach.map { min($0, width + 1) } ?? width) }, near: near)
    }

    /// Which pixels of the line have nothing behind them.
    private func rim(_ solid: [Bool], columns: Int, edge: [(index: Int, reach: Int)], near: (Int, Int) -> [Int]) -> [Bool] {
        let rows = solid.count / columns
        /// How far a line goes on from a pixel in both directions along a row or a column.
        func run(_ index: Int, _ step: Int, _ place: Int, _ limit: Int) -> (length: Int, isInside: Bool) {
            var (first, last) = (place, place)
            while first > 0, isLine[index - (place - first + 1) * step] { first -= 1 }
            while last < limit - 1, isLine[index + (last - place + 1) * step] { last += 1 }
            let before = first > 0 ? index - (place - first + 1) * step : -1, after = last < limit - 1 ? index + (last - place + 1) * step : -1
            return (last - first + 1, before >= 0 && after >= 0 && solid[before] && solid[after])
        }
        var isOuter = [Bool](repeating: false, count: solid.count)
        for (index, reach) in edge { for other in near(index, reach - 1) where isLine[other] { isOuter[other] = true } }
        return solid.indices.map { index -> Bool in
            guard isLine[index] else { return false }
            let across = run(index, 1, index % columns, columns), down = run(index, columns, index / columns, rows)
            // Between two things that touch, there would be a gap without it.
            if across.length <= width && across.isInside || down.length <= width && down.isInside { return false }
            // Also where it only turns around a corner.
            let around = near(index, 1)
            if isOuter[index] || around.count < 9 || around.contains(where: { !solid[$0] }) { return true }
            let pair = width + 1...2 * width
            return pair.contains(across.length) && across.isInside && down.length > 2 * width || pair.contains(down.length) && down.isInside && across.length > 2 * width
        }
    }
}
