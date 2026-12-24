import simd

/// The line through the middle of something long, such as a snake or a rope, from one end to the other and around every bend.
nonisolated struct Centerline {
    typealias Place = SIMD3<Float>

    struct Stop {
        var place: Place
        /// How far along the line.
        var way: Float
        /// How large the cut through the model is here.
        var area: Float
    }

    private(set) var stops: [Stop] = []
    var length: Float { stops.last?.way ?? 0 }

    private let grid: SolidGrid
    private let solid: [Int]
    private let numbers: [Int32]

    /// Nil when the model falls apart into so many pieces that no line leads through it.
    init?(_ grid: SolidGrid) {
        self.grid = grid
        let count = grid.count.x * grid.count.y * grid.count.z
        solid = (0..<count).filter(grid.isSolid)
        var numbers = [Int32](repeating: -1, count: count)
        for (index, place) in solid.enumerated() { numbers[place] = Int32(index) }
        self.numbers = numbers
        guard let first = solid.first else { return nil }
        // Whatever is the farthest from anywhere is an end, and what is the farthest from there is the other one.
        guard let start = distances(from: first).farthest, case let (ways, end) = distances(from: start), let end else { return nil }
        let size = (0..<3).map { grid.lines[$0][grid.count[$0] - 2] - grid.lines[$0][2] }, axis = size[1] >= size.max()! ? 1 : size[2] >= size[0] ? 2 : 0
        // The way through something straight is as short as the one through the space around it.
        if ways[Int(numbers[end])] < simd_length(Place(size[0], size[1], size[2])) * 1.15 { goStraight(axis) }
        if stops.isEmpty || length > size[axis] * 1.25 { follow(ways, to: end) }
        guard stops.count > 1 else { return nil }
    }

    private func center(_ place: Int) -> Place { grid.cells[grid.cells(at: place)[0]].center }
    private func index(_ place: Int) -> SIMD3<Int> { SIMD3(place % grid.count.x, place / grid.count.x % grid.count.y, place / (grid.count.x * grid.count.y)) }

    // MARK: Distances

    /// How far away everything is from a place, on the way through the model.
    private func distances(from start: Int) -> (ways: [Float], farthest: Int?) {
        var ways = [Float](repeating: .infinity, count: solid.count), heap = Heap()
        ways[Int(numbers[start])] = 0
        heap.push(0, numbers[start])
        var reached = 0, last: Int?
        while let (way, number) = heap.pop() {
            guard way <= ways[Int(number)] else { continue }
            reached += 1
            last = solid[Int(number)]
            let here = center(solid[Int(number)])
            for next in neighbors(of: solid[Int(number)]) {
                let number = numbers[next], own = way + simd_distance(here, center(next))
                if own < ways[Int(number)] {
                    ways[Int(number)] = own
                    heap.push(own, number)
                }
            }
        }
        return (ways, reached * 10 >= solid.count * 9 ? last : nil)
    }

    /// Everything around a place, and what comes next after a small gap.
    private func neighbors(of place: Int) -> [Int] {
        let index = index(place)
        var result: [Int] = []
        for z in max(index.z - 1, 0)...min(index.z + 1, grid.count.z - 1) {
            for y in max(index.y - 1, 0)...min(index.y + 1, grid.count.y - 1) {
                for x in max(index.x - 1, 0)...min(index.x + 1, grid.count.x - 1) {
                    let next = (z * grid.count.y + y) * grid.count.x + x
                    if next != place, numbers[next] >= 0 { result.append(next) }
                }
            }
        }
        for axis in 0..<3 {
            for way in [1, -1] {
                for steps in 1...5 where (0..<grid.count[axis]).contains(index[axis] + way * steps) {
                    guard case let next = place + grid.strides[axis] * way * steps, numbers[next] >= 0 else { continue }
                    if steps > 1 { result.append(next) }
                    break
                }
            }
        }
        return result
    }

    private struct Heap {
        private var items: [(way: Float, number: Int32)] = []

        mutating func push(_ way: Float, _ number: Int32) {
            items.append((way, number))
            var index = items.count - 1
            while index > 0, items[index].way < items[(index - 1) / 2].way {
                items.swapAt(index, (index - 1) / 2)
                index = (index - 1) / 2
            }
        }

        mutating func pop() -> (Float, Int32)? {
            guard let first = items.first else { return nil }
            let last = items.removeLast()
            guard !items.isEmpty else { return first }
            items[0] = last
            var index = 0
            while true {
                var least = index
                for child in [index * 2 + 1, index * 2 + 2] where child < items.count && items[child].way < items[least].way { least = child }
                if least == index { return first }
                items.swapAt(index, least)
                index = least
            }
        }
    }

    // MARK: The line

    /// Goes through the middle of one layer after the other.
    private mutating func goStraight(_ axis: Int) {
        var sums = [(place: Place, volume: Float)](repeating: (.zero, 0), count: grid.count[axis])
        for place in solid {
            let cell = grid.cells[grid.cells(at: place)[0]], number = index(place)[axis]
            sums[number] = (sums[number].place + cell.center * cell.volume, sums[number].volume + cell.volume)
        }
        let cuts = sums.enumerated().filter { $1.volume > 0 }.map { number, sum -> (place: Place, area: Float) in
            (sum.place / sum.volume, sum.volume / (grid.lines[axis][number + 1] - grid.lines[axis][number]))
        }
        guard var first = cuts.first, var last = cuts.last else { return }
        first.place[axis] = grid.lines[axis][2]
        last.place[axis] = grid.lines[axis][grid.count[axis] - 2]
        connect([first] + cuts + [last])
    }

    private mutating func connect(_ cuts: [(place: Place, area: Float)]) {
        stops = []
        var way: Float = 0
        for (index, cut) in cuts.enumerated() {
            if index > 0 { way += simd_distance(cut.place, cuts[index - 1].place) }
            stops.append(Stop(place: cut.place, way: way, area: cut.area))
        }
    }

    /// Everything that is as far away from the start is a cut across the model. The line goes through the middle of all cuts.
    private mutating func follow(_ ways: [Float], to end: Int) {
        let whole = ways[Int(numbers[end])], steps = 40, step = whole / Float(steps)
        guard whole > 0, whole.isFinite else { return }
        // The way back leads through one part of each cut, and only that one counts.
        var path = [end], here = end
        while ways[Int(numbers[here])] > 0 {
            guard let next = neighbors(of: here).min(by: { ways[Int(numbers[$0])] + simd_distance(center($0), center(here)) < ways[Int(numbers[$1])] + simd_distance(center($1), center(here)) }),
                  ways[Int(numbers[next])] < ways[Int(numbers[here])] else { break }
            path.append(next)
            here = next
        }
        var cuts: [(place: Place, area: Float)] = []
        for number in 0..<steps {
            let low = Float(number) * step, high = low + step
            func isInside(_ place: Int) -> Bool { let way = ways[Int(numbers[place])]; return way >= low - step * 0.5 && way < high + step * 0.5 }
            guard let start = path.first(where: { let way = ways[Int(numbers[$0])]; return way >= low && way < high }) else { continue }
            var part: Set<Int> = [start], queue = [start]
            while let place = queue.popLast() {
                for stride in grid.strides { for next in [place + stride, place - stride] where numbers.indices.contains(next) && numbers[next] >= 0 && isInside(next) && part.insert(next).inserted { queue.append(next) } }
            }
            let volume = part.reduce(Float(0)) { $0 + grid.cells[grid.cells(at: $1)[0]].volume }
            cuts.append((part.reduce(.zero) { $0 + center($1) * grid.cells[grid.cells(at: $1)[0]].volume } / volume, volume / (step * 2)))
        }
        // Cuts at both ends begin in a corner, and only hold a part of the model.
        for _ in 0..<2 {
            let areas = cuts.prefix(cuts.count / 3).map(\.area), reach = areas.indices.last { Float($0) * step < areas[$0].squareRoot() * 0.9 } ?? 0
            cuts.removeFirst(min(reach, max(cuts.count - 2, 0)))
            cuts.reverse()
        }
        guard cuts.count > 1 else { return }
        let near = min(3, cuts.count - 1)
        cuts.insert((outside(cuts[0].place, cuts[0].place - cuts[near].place), cuts[0].area), at: 0)
        cuts.append((outside(cuts.last!.place, cuts.last!.place - cuts[cuts.count - 1 - near].place), cuts.last!.area))
        connect(cuts)
    }

    /// Where a line leaves the model.
    private func outside(_ place: Place, _ way: Place) -> Place {
        let direction = way.normalizedOrZero, step = grid.lines.map { $0[$0.count - 1] - $0[0] }.max()! / 200
        guard direction != .zero else { return place }
        // Straight lines stay straight, however the last cut lies.
        var direct = direction
        for axis in 0..<3 where abs(direction[axis]) > 0.75 {
            direct = .zero
            direct[axis] = direction[axis] > 0 ? 1 : -1
        }
        var last = place, next = place, gap = 0
        while let number = grid.place(at: next), gap < 12 {
            // Links of a chain have small gaps between them.
            if numbers[number] >= 0 { (last, gap) = (next, 0) } else { gap += 1 }
            next += direct * step
        }
        return last
    }

    // MARK: Joints

    /// How thick the model is on average.
    var thickness: Float { stops.map(\.area).sorted()[stops.count / 2].squareRoot() }

    /// How wide the model is where the line begins or ends.
    func width(atStart isStart: Bool) -> Float {
        let end = isStart ? stops[0].place : stops.last!.place, next = place(at: isStart ? length * 0.1 : length * 0.9), along = simd_abs(end - next)
        let axis = along.x >= along.max() ? 0 : along.y >= along.max() ? 1 : 2, u = (axis + 1) % 3, v = (axis + 2) % 3
        var lows: [Int: Place] = [:], highs: [Int: Place] = [:]
        for place in solid {
            let center = center(place), way = simd_abs(center - end)
            guard way[axis] < length * 0.2, max(way[u], way[v]) < length * 0.3 else { continue }
            let layer = Int((way[axis] / length * 100).rounded(.down)), cell = grid.cells[grid.cells(at: place)[0]], size = grid.size(of: cell) / 2
            lows[layer] = simd_min(lows[layer] ?? center - size, center - size)
            highs[layer] = simd_max(highs[layer] ?? center + size, center + size)
        }
        return lows.map { layer, low in highs[layer]![u] - low[u] + highs[layer]![v] - low[v] }.max() ?? 0
    }

    /// The place that is this far along the line.
    func place(at way: Float) -> Place {
        guard let next = stops.firstIndex(where: { $0.way >= way }), next > 0 else { return way <= 0 ? stops[0].place : stops.last!.place }
        let a = stops[next - 1], b = stops[next]
        return simd_mix(a.place, b.place, Place(repeating: (way - a.way) / max(b.way - a.way, 1e-6)))
    }

    /// Where the line turns around a corner.
    private func corners(_ first: Int, _ last: Int, _ tolerance: Float) -> [Int] {
        guard last > first + 1 else { return [] }
        let from = stops[first].place, along = (stops[last].place - from).normalizedOrZero
        let farthest = (first + 1..<last).map { (index: $0, away: simd_length((stops[$0].place - from).across(along))) }.max { $0.away < $1.away }!
        guard farthest.away > tolerance else { return [] }
        return corners(first, farthest.index, tolerance) + [farthest.index] + corners(farthest.index, last, tolerance)
    }

    /// The closest place where all tiles around the line end.
    private func seam(near way: Float, within reach: Float) -> (way: Float, place: Place)? {
        var best: (way: Float, place: Place)?
        for (a, b) in zip(stops, stops.dropFirst()) where b.way > way - reach && a.way < way + reach {
            let along = simd_abs(b.place - a.place), axis = along.x >= along.max() ? 0 : along.y >= along.max() ? 1 : 2
            let low = min(a.place[axis], b.place[axis]), high = max(a.place[axis], b.place[axis])
            guard high - low > 1e-5 else { continue }
            for line in 1..<grid.lines[axis].count - 1 where grid.lines[axis][line] > low - 1e-4 && grid.lines[axis][line] <= high + 1e-4 {
                let share = (grid.lines[axis][line] - a.place[axis]) / (b.place[axis] - a.place[axis]), own = a.way + (b.way - a.way) * min(max(share, 0), 1)
                guard abs(own - way) < min(reach, abs((best?.way ?? .infinity) - way)), isFree(axis, line, around: simd_mix(a.place, b.place, Place(repeating: share)), b.area.squareRoot()) else { continue }
                var place = simd_mix(a.place, b.place, Place(repeating: share))
                place[axis] = grid.lines[axis][line]
                best = (own, place)
            }
        }
        return best
    }

    private func block(at way: Float) -> Int32? { grid.place(at: place(at: way)).flatMap { grid.cells(at: $0).first }.map { grid.cells[$0].block } }

    /// Whether no tile near the line goes on from one side of a plane to the other.
    private func isFree(_ axis: Int, _ line: Int, around place: Place, _ reach: Float) -> Bool {
        var spanned: Float = 0, all: Float = 0
        for cell in grid.cells {
            let own = Int(cell.place)
            guard index(own)[axis] == line - 1, (0..<3).allSatisfy({ $0 == axis || abs(cell.center[$0] - place[$0]) < reach }) else { continue }
            all += cell.volume
            if cell.ties & 1 << axis != 0, let next = grid.cell(at: own + grid.strides[axis], of: cell.piece), grid.cells[next].block == cell.block { spanned += cell.volume }
        }
        return all > 0 && spanned < all * 0.1
    }

    /// Joints at both ends, at every corner, and evenly in between, wherever tiles end.
    func joints(atMost most: Int) -> [Place] {
        let count = min(max(Int((length / thickness * 1.25).rounded()), 2), most)
        let turns = [0] + corners(0, stops.count - 1, max(thickness * 0.6, length * 0.04)) + [stops.count - 1]
        var result = [stops[0].place]
        for (from, to) in zip(turns, turns.dropFirst()) {
            let start = stops[from].way, end = stops[to].way, parts = max(Int(((end - start) / length * Float(count)).rounded()), 1), step = (end - start) / Float(parts)
            var last = start
            for number in 1..<max(parts, 1) {
                let way = start + step * Float(number), seam = seam(near: way, within: step * 0.5)
                // Nothing bends inside of a single block.
                if seam == nil, let before = block(at: way - step * 0.4), before == block(at: way + step * 0.4) { continue }
                guard (seam?.way ?? way) > last + step * 0.4, (seam?.way ?? way) < end - step * 0.4 else { continue }
                last = seam?.way ?? way
                result.append(seam?.place ?? place(at: way))
            }
            result.append(stops[to].place)
        }
        return result
    }
}
