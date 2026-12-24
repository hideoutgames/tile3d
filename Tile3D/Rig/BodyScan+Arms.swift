import simd

/// The neck, and what sticks out at the sides of a body.
nonisolated extension BodyScan {
    /// Where arms or wings begin.
    struct Shoulder {
        /// How far away from the middle.
        var place: Float
        /// The layers in which the body itself is wider than that, such as those of a skirt.
        var wide: Set<Int> = []
    }

    /// Where the head begins, which is the narrowest place above the body, and where arms or wings begin.
    func neckAndShoulder(above low: Float, legs: Box?) -> (neck: Float?, shoulder: Shoulder?) {
        func neck(within half: Float, usual: Float, spread: Float) -> Float? {
            cut(layers(1) { abs(center($0).x) < half }, from: low, to: top, usual: usual, spread: spread).flatMap { $0.score > 0.06 ? $0.place : nil }
        }
        // Arms may reach anywhere. Once it is known where they begin, they do not count for the neck anymore, which is right above them.
        let first = neck(within: legs.map { $0.max.x * 1.1 } ?? .infinity, usual: 0.55, spread: 0.3), room = top - low, usual = low + room * 0.6
        guard let arms = shoulder(from: low, to: first ?? usual, legs: legs) else { return (first, nil) }
        let above = shoulderTop(arms, from: low, to: first ?? top)
        let second = above.map { neck(within: arms.place * 1.02, usual: ($0 - low) / room + 0.03, spread: height * 0.1 / room) ?? $0 } ?? neck(within: arms.place * 1.02, usual: 0.55, spread: 0.3)
        return (second, shoulder(from: low, to: second ?? usual, legs: legs) ?? arms)
    }

    // MARK: Shoulders

    /// What a plane between a body and its arms cuts through.
    private struct Border {
        /// How much there is outside in each layer, and in which of them that comes off by itself.
        var areas: [Int: Float] = [:]
        var natural: Set<Int> = []
        /// How far those reach, and how far all others do.
        var reach: Float = 0
        var body: Float = 0
        /// How much has a lower end. Behind it, the body goes on, or only a leg does.
        var ends: Float = 0
        var freeEnds: Float = 0
        var legEnds: Float = 0
    }

    /// How far it is from the middle to where arms or wings begin. Nil when nothing sticks out.
    ///
    /// Something that is more than an edge and turns in front and behind comes off by itself. Arms that are flush with the body give
    /// themselves away where they end: there is nothing below them while the body goes on, or the other way around.
    func shoulder(from low: Float, to high: Float, legs: Box?) -> Shoulder? {
        let layers = (0..<grid.count.y).filter { middles[1][$0] > low && middles[1][$0] < high }, core = legs?.center.z ?? center(from: low, to: high, within: height * 0.1).z
        let depths = layers.map { ($0, depth(of: $0, around: core)) }
        var flush: Float?, small: Float?, beside: Float?, mixed: Shoulder?
        for x in 1..<grid.count.x where grid.lines[0][x] > height * 0.02 {
            let place = grid.lines[0][x], border = border(at: x, depths, legs), isPure = border.natural.count == border.areas.count && !border.areas.isEmpty
            if let mixed, place > mixed.place + max(height * 0.1, mixed.place * 0.6) { return mixed }
            // A few layers that tell are enough when something reaches out of the body there. All others that look the same belong to them.
            if !border.natural.isEmpty, max(border.natural.reduce(0) { $0 + sizes[1][$1] }, border.reach - max(border.body, place)) > height * 0.1 {
                if isPure { return Shoulder(place: place) }
                let usual = border.natural.map { border.areas[$0]! }.sorted()[border.natural.count / 2]
                // The side of a body with a head and a tail looks the same, but then the real border is close.
                mixed = mixed ?? Shoulder(place: place, wide: Set(border.areas.filter { !border.natural.contains($0.key) && $0.value > usual * 1.5 }.keys))
            }
            if small == nil, isPure { small = place }
            if flush == nil, border.ends > 0, border.freeEnds > border.ends * 0.6 { flush = place }
            if beside == nil, border.ends > 0, border.freeEnds + border.legEnds > border.ends * 0.6 { beside = place }
        }
        if let mixed { return mixed }
        return (flush ?? small ?? beside).map { Shoulder(place: $0) }
    }

    /// From where to where the body goes in one layer. Capes and long hair are behind it, and not a part of it.
    private func depth(of layer: Int, around z: Float) -> ClosedRange<Int>? {
        guard let x = middles[0].firstIndex(where: { $0 > 0 }) else { return nil }
        func place(_ z: Int) -> Int { (z * grid.count.y + layer) * grid.count.x + x }
        guard var first = (0..<grid.count.z).filter({ counts[place($0)] }).min(by: { abs(middles[2][$0] - z) < abs(middles[2][$1] - z) }) else { return nil }
        var last = first
        while first > 0, grid.isTied(place(first - 1), 2) { first -= 1 }
        while last < grid.count.z - 1, grid.isTied(place(last), 2) { last += 1 }
        return first...last
    }

    private func border(at x: Int, _ depths: [(layer: Int, range: ClosedRange<Int>?)], _ legs: Box?) -> Border {
        let width = grid.count.x, place = grid.lines[0][x]
        func isThere(_ place: Int) -> Bool { counts.indices.contains(place) && counts[place] }
        var result = Border()
        for (layer, range) in depths {
            guard let range else { continue }
            var area: Float = 0, held: Float = 0, reach = place, isFlat = false, turns = 0
            for z in max(range.lowerBound - 1, 0)...min(range.upperBound + 1, grid.count.z - 1) {
                let outer = (z * grid.count.y + layer) * width + x, inner = outer - 1, size = sizes[2][z]
                guard isThere(outer) else { continue }
                let isTied = grid.isTied(inner, 0)
                area += size
                if isTied { held += size }
                for way in [grid.strides[2], -grid.strides[2]] where !isThere(outer + way) {
                    if isTied, !isThere(inner + way) { isFlat = true } else { turns += 1 }
                }
                var end = outer
                while end % width < width - 1, counts[end] { end += 1 }
                reach = max(reach, grid.lines[0][end % width])
                // The lower end.
                let goesDown = isThere(outer - width), bodyGoesDown = isThere(inner - width), isLowest = layer == depths[0].layer
                guard isTied, !goesDown || isLowest else { continue }
                result.ends += size
                if !goesDown, bodyGoesDown {
                    if isLowest { result.legEnds += size } else { result.freeEnds += size }
                } else if goesDown, !bodyGoesDown, place > (legs?.max.x ?? 0) - 1e-4 {
                    // Arms go down beside the legs. Between them there is a gap as well.
                    result.freeEnds += size
                }
            }
            guard area > 0 else { continue }
            result.areas[layer] = area
            if held < area * 0.5 || !isFlat && turns > 1 {
                result.natural.insert(layer)
                result.reach = max(result.reach, reach)
            } else {
                result.body = max(result.body, reach)
            }
        }
        return result
    }

    /// The highest place where arms or wings touch the body.
    private func shoulderTop(_ shoulder: Shoulder, from low: Float, to high: Float) -> Float? {
        guard let x = grid.lines[0].firstIndex(where: { abs($0 - shoulder.place) < 1e-4 }), x > 0 else { return nil }
        let touching = (0..<grid.count.y).filter { y in
            guard middles[1][y] > low, middles[1][y] < high, !shoulder.wide.contains(y) else { return false }
            return (0..<grid.count.z).contains { z in
                let outer = (z * grid.count.y + y) * grid.count.x + x
                return counts[outer] && counts[outer - 1]
            }
        }
        // Whatever lies higher after a gap has nothing to do with the arms.
        return touching.enumerated().last { $1 == touching[0] + $0 }.map { grid.lines[1][$1 + 1] }
    }

    // MARK: Sides

    /// Everything beside the body that an arm or a wing can be made of. What is only there on one side counts when `isAlone` is set.
    func side(beyond shoulder: Shoulder, from low: Float, to high: Float, isLeft: Bool, isAlone: Bool, legs: Float) -> [Int] {
        let sign: Float = isLeft ? 1 : -1
        // Clothes and hair go around the body, while arms do not reach its middle.
        var reachesMiddle = [Bool](repeating: false, count: grid.pieceCount)
        for cell in grid.cells where abs(cell.center.x) < shoulder.place * 0.4 { reachesMiddle[Int(cell.piece)] = true }
        let all = counts.indices.filter { place in
            guard isAlone ? grid.isSolid(place) : counts[place] else { return false }
            let center = center(place)
            return center.x * sign > shoulder.place && (center.y > low || center.x * sign > legs)
        }
        let own = all.filter { place in grid.cells(at: place).contains { !reachesMiddle[Int(grid.cells[$0].piece)] } }
        let covered = coveredByBody(shoulder, above: high, sign)
        let open = (volume(own) > volume(all.filter { center($0).y > low && center($0).y < high }) * 0.15 ? own : all).filter { !covered.contains($0) }
        return parts(of: open, bridging: height * 0.025).max { a, b in
            func size(_ part: [Int]) -> Float { volume(part.filter { center($0).y > low && center($0).y < high + height * 0.02 }) }
            return size(a) < size(b)
        } ?? []
    }

    /// The head, and the body where it is wider, as far as they reach over the arms.
    private func coveredByBody(_ shoulder: Shoulder, above high: Float, _ sign: Float) -> Set<Int> {
        let width = grid.count.x
        var rows: [(layer: Int, places: [Int])] = []
        for layer in 0..<grid.count.y where middles[1][layer] > high || shoulder.wide.contains(layer) {
            for z in 0..<grid.count.z {
                let row = (0..<width).map { (z * grid.count.y + layer) * width + (sign > 0 ? $0 : width - 1 - $0) }
                guard let start = row.firstIndex(where: { center($0).x * sign > 0 && counts[$0] }), center(row[start]).x * sign < shoulder.place else { continue }
                var pieces = Set(grid.cells(at: row[start]).map { grid.cells[$0].piece }), end = start
                // Goes on for as long as it is the same piece.
                while end < width - 1 {
                    pieces.formIntersection(grid.cells(at: sign > 0 ? row[end] : row[end] - 1).filter { grid.cells[$0].ties & 1 != 0 }.map { grid.cells[$0].piece })
                    if pieces.isEmpty { break }
                    end += 1
                }
                rows.append((layer, Array(row[start...end])))
            }
        }
        // Raised arms may be one with the head, but not all the way up.
        let heads = Dictionary(grouping: rows.filter { middles[1][$0.layer] > high }, by: \.layer).values.map { rows in rows.map { abs(center($0.places.last!).x) + size($0.places.last!).x / 2 }.max()! }.sorted()
        let head = heads.isEmpty ? .infinity : heads[heads.count / 2]
        return Set(rows.flatMap { row in row.places.filter { shoulder.wide.contains(row.layer) || abs(center($0).x) < head } })
    }
}
