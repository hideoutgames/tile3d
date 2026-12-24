import Foundation
import simd

/// A model in layers of solid cells, turned so that it faces positive z, stands on y = 0 and has its middle at x = 0.
/// Tells where parts come off naturally.
nonisolated struct BodyScan {
    typealias Place = SIMD3<Float>
    typealias Box = ModelShape.Box

    let grid: SolidGrid
    /// How large the cells are along each axis, and where their middles lie.
    let sizes: [[Float]]
    let middles: [[Float]]
    /// The height that the body stands on, and where it ends.
    private(set) var ground: Float = 0
    private(set) var top: Float = 0
    /// The places that count. Things on one side only, such as a sword, and the floor below a body do not.
    private(set) var counts: [Bool]

    var height: Float { max(top - ground, 1e-3) }

    init(_ grid: SolidGrid) {
        self.grid = grid
        sizes = grid.lines.map { lines in zip(lines, lines.dropFirst()).map { $1 - $0 } }
        middles = grid.lines.map { lines in zip(lines, lines.dropFirst()).map { ($0 + $1) / 2 } }
        counts = (0..<grid.count.x * grid.count.y * grid.count.z).map(grid.isSolid)
        leaveOutSingles()
        leaveOutFloor()
    }

    private mutating func leaveOutSingles() {
        let reach = grid.lines.map { $0[$0.count - 1] - $0[0] }.max()! * 0.0125, width = grid.count.x
        // A tail that is one pixel wide cannot be right in the middle.
        let twins = [0, reach, -reach].map(grid.twins)
        let paired = counts.indices.map { place in counts[place] && twins.contains { $0[place % width].map { counts[place + $0 - place % width] } ?? false } }
        func volume(_ counts: [Bool]) -> Float { counts.indices.reduce(0) { counts[$1] ? $0 + self.volume($1) : $0 } }
        // A model without two sides is taken as it is.
        if volume(paired) > volume(counts) * 0.5 { counts = paired }
    }

    private mutating func leaveOutFloor() {
        let layers = layers(1).filter { $0.area > 0 }
        guard let first = layers.first, let last = layers.last else { return }
        (ground, top) = (first.start, last.end)
        guard let floor = grid.floorTop() else { return }
        ground = floor
        for place in counts.indices where center(place).y < floor { counts[place] = false }
    }

    // MARK: Places

    func index(_ place: Int) -> SIMD3<Int> { SIMD3(place % grid.count.x, place / grid.count.x % grid.count.y, place / (grid.count.x * grid.count.y)) }

    func center(_ place: Int) -> Place {
        let index = index(place)
        return Place(middles[0][index.x], middles[1][index.y], middles[2][index.z])
    }

    func size(_ place: Int) -> Place {
        let index = index(place)
        return Place(sizes[0][index.x], sizes[1][index.y], sizes[2][index.z])
    }

    func volume(_ place: Int) -> Float {
        let size = size(place)
        return size.x * size.y * size.z
    }

    func volume(_ places: [Int]) -> Float { places.reduce(0) { $0 + volume($1) } }

    /// The space around places.
    func box(_ places: some Sequence<Int>) -> Box? {
        var low = Place(repeating: .infinity), high = -low
        for place in places {
            let center = center(place), half = size(place) / 2
            (low, high) = (simd_min(low, center - half), simd_max(high, center + half))
        }
        return low.x <= high.x ? Box([low, high]) : nil
    }

    func center(_ places: [Int]) -> Place {
        let whole = volume(places)
        return whole > 0 ? places.reduce(.zero) { $0 + center($1) * volume($1) } / whole : .zero
    }

    /// Everything that counts and whose middle passes a test.
    func places(where isInside: (Place) -> Bool) -> [Int] { counts.indices.filter { counts[$0] && isInside(center($0)) } }

    /// The middle of everything between two heights, up to a distance from the plane between left and right.
    func center(from low: Float, to high: Float, within half: Float = .infinity) -> Place {
        center(places { $0.y > low && $0.y < high && abs($0.x) < half })
    }

    /// Divides places into parts that hang together, or almost do when small gaps between them do not count.
    func parts(of places: [Int], bridging reach: Float = 0) -> [[Int]] {
        var isOpen = [Bool](repeating: false, count: counts.count), result: [[Int]] = []
        for place in places { isOpen[place] = true }
        let isOwn = isOpen
        for start in places where isOpen[start] {
            var part = [start], number = 0
            isOpen[start] = false
            while number < part.count {
                let place = part[number]
                number += 1
                for axis in 0..<3 {
                    for step in [grid.strides[axis], -grid.strides[axis]] {
                        var next = place + step, gap: Float = 0
                        while isOpen.indices.contains(next), !isOwn[next], !grid.isSolid(next), gap < reach, abs(index(next)[axis] - index(place)[axis]) < 8 {
                            gap += size(next)[axis]
                            next += step
                        }
                        guard isOpen.indices.contains(next), isOpen[next] else { continue }
                        isOpen[next] = false
                        part.append(next)
                    }
                }
            }
            result.append(part)
        }
        return result
    }

    // MARK: Layers

    struct Layer {
        var start: Float
        var end: Float
        var area: Float = 0
        /// How much of it lies on the layer before, and how much is one with it.
        var contact: Float = 0
        var tied: Float = 0
        var box: Box?

        var size: Float { end - start }
    }

    /// Cuts everything, or a part of it, into layers along an axis.
    func layers(_ axis: Int, where isInside: (Int) -> Bool = { _ in true }) -> [Layer] {
        var result = sizes[axis].indices.map { Layer(start: grid.lines[axis][$0], end: grid.lines[axis][$0 + 1]) }
        let step = grid.strides[axis]
        var lows = [Place](repeating: Place(repeating: .infinity), count: result.count), highs = lows.map { -$0 }
        for place in counts.indices where counts[place] && isInside(place) {
            let number = index(place)[axis], center = center(place), size = size(place), area = size.x * size.y * size.z / size[axis]
            result[number].area += area
            if place >= step, counts[place - step], isInside(place - step) {
                result[number].contact += area
                if grid.isTied(place - step, axis) { result[number].tied += area }
            }
            (lows[number], highs[number]) = (simd_min(lows[number], center - size / 2), simd_max(highs[number], center + size / 2))
        }
        for index in result.indices where result[index].area > 0 { result[index].box = Box([lows[index], highs[index]]) }
        return result
    }

    /// How much narrower a model is between two layers than on both sides of it, from 0 to 1. Thin things such as the brim of a hat do not count.
    func waist(at number: Int, in layers: [Layer], window: Float) -> Float {
        /// What half of the layers within the window are larger than.
        func usual(_ range: some Sequence<Int>) -> Float {
            var found: [(area: Float, size: Float)] = [], left = window
            for index in range where left > 0 && layers[index].area > 0 {
                found.append((layers[index].area, min(layers[index].size, left)))
                left -= layers[index].size
            }
            var half = found.reduce(0) { $0 + $1.size } / 2
            return found.sorted { $0.area < $1.area }.first { layer in
                half -= layer.size
                return half <= 1e-6
            }?.area ?? 0
        }
        // Pieces of their own only half hold together.
        let held = (layers[number].tied + layers[number].contact) / 2
        // Something has to change right here.
        guard held < max(layers[number - 1].area, layers[number].area) * 0.95 else { return 0 }
        let below = usual((0..<number).reversed()), above = usual(number..<layers.count)
        return below > 0 && above > 0 ? max(1 - held / max(below, above), 0) : 0
    }

    /// The most natural place to cut between two heights. The usual place is a share of the way, and others count less the further away they are.
    func cut(_ layers: [Layer], from low: Float, to high: Float, usual: Float, spread: Float) -> (place: Float, score: Float)? {
        var best: (place: Float, score: Float)?
        for number in layers.indices.dropFirst() {
            let share = (layers[number].start - low) / (high - low), off = (share - usual) / spread
            guard share > 0.05, share < 0.96, case let score = waist(at: number, in: layers, window: height * 0.11) * exp(-off * off), score > best?.score ?? 0 else { continue }
            best = (layers[number].start, score)
        }
        return best
    }

    // MARK: Tiles

    /// Whether tiles end at a line, all the way through a part of the model.
    private func isSeam(_ axis: Int, _ line: Int, where isInside: (Place) -> Bool = { _ in true }) -> Bool {
        var spanned: Float = 0, all: Float = 0
        for cell in grid.cells where index(Int(cell.place))[axis] == line - 1 && isInside(cell.center) {
            all += cell.volume
            if cell.ties & 1 << axis != 0, let next = grid.cell(at: Int(cell.place) + grid.strides[axis], of: cell.piece), grid.cells[next].block == cell.block { spanned += cell.volume }
        }
        return all > 0 && spanned < all * 0.1
    }

    /// The closest place where tiles end, if one is within reach.
    func seam(_ axis: Int, near value: Float, within reach: Float) -> Float? {
        let lines = grid.lines[axis], near = lines.indices.filter { $0 > 0 && abs(lines[$0] - value) <= reach }
        return near.sorted { abs(lines[$0] - value) < abs(lines[$1] - value) }.first { isSeam(axis, $0) }.map { lines[$0] }
    }

    /// The place around a part that comes closest to where a joint should be, a share of the way between two others. Nil when nothing can bend there.
    func joint(_ axis: Int, from start: Float, to end: Float, at share: Float = 0.5, in area: Box) -> Float? {
        let lines = grid.lines[axis], room = abs(end - start) * 0.2, wanted = start + (end - start) * share, others = (0..<3).filter { $0 != axis }
        let near = lines.indices.filter { lines[$0] > min(start, end) + room && lines[$0] < max(start, end) - room }
        return near.sorted { abs(lines[$0] - wanted) < abs(lines[$1] - wanted) - 1e-4 }.first { line in
            isSeam(axis, line) { center in others.allSatisfy { center[$0] > area.min[$0] && center[$0] < area.max[$0] } }
        }.map { lines[$0] }
    }

    // MARK: Limbs

    /// Something that sticks out of a body.
    struct Limb {
        var joint: Place
        var tip: Place
        var axis: Int
        var box: Box

        var length: Float { simd_distance(joint, tip) }
    }

    /// Finds the joint and the tip of a part. It begins at the middle of the contact, which is the side where it touches the body. One that
    /// lies along the body begins at the end that is farther from its tip. Without any contact, it begins close to `start`.
    /// Whatever is thinner than `least` of the usual thickness is something that it holds.
    func limb(_ places: [Int], contact: Box?, start: Place, axes: [Int], least: Float = 0.45) -> Limb? {
        if let limb = slantedLimb(places, from: contact?.center ?? start) { return limb }
        // Along the axis where it is the longest.
        var best: (axis: Int, low: Float, high: Float)?
        for axis in axes {
            var areas = [Float](repeating: 0, count: sizes[axis].count)
            for place in places { areas[index(place)[axis]] += volume(place) / size(place)[axis] }
            var half = areas.indices.reduce(0) { areas[$1] > 0 ? $0 + sizes[axis][$1] : $0 } / 2, usual: Float = 0
            for index in areas.indices.filter({ areas[$0] > 0 }).sorted(by: { areas[$0] < areas[$1] }) where half > 0 {
                half -= sizes[axis][index]
                usual = areas[index]
            }
            guard usual > 0, let first = areas.firstIndex(where: { $0 > usual * least }), let last = areas.lastIndex(where: { $0 > usual * least }) else { continue }
            let low = grid.lines[axis][first], high = grid.lines[axis][last + 1]
            if best.map({ high - low > ($0.high - $0.low) * 1.1 }) ?? true { best = (axis, low, high) }
        }
        guard let (axis, low, high) = best, case let inside = places.filter({ center($0)[axis] > low && center($0)[axis] < high }), let whole = box(inside) else { return nil }

        let from = max(contact?.min[axis] ?? start[axis], low), to = max(min(contact?.max[axis] ?? start[axis], high), from)
        let share = ((from + to) / 2 - low) / (high - low), isUp = share < 0.3 || share <= 0.7 && abs(high - start[axis]) > abs(low - start[axis])
        let inset = min((0..<3).filter { $0 != axis }.map { whole.size[$0] }.min()!, to - from, high - low) / 2
        let base = isUp ? from + inset : to - inset, end = isUp ? high : low
        guard abs(end - base) > height * 0.04 else { return nil }
        let depth = max(inset, abs(end - base) * 0.15), near = isUp ? from...max(base + depth, from) : min(base - depth, to)...to
        var joint = center(inside.filter { near.contains(center($0)[axis]) })
        if joint == .zero { joint = whole.center }
        joint[axis] = base
        // The end that is the farthest away, also of one that bends.
        let farthest = inside.map { simd_distance(center($0), joint) }.max()!
        var tip = center(inside.filter { simd_distance(center($0), joint) > farthest * 0.85 })
        if abs(tip[axis] - joint[axis]) > simd_distance(tip, joint) * 0.94 { tip[axis] = end }
        return Limb(joint: joint, tip: tip, axis: axis, box: whole)
    }

    /// The same for something long and even that stands at an angle to all axes.
    private func slantedLimb(_ places: [Int], from start: Place) -> Limb? {
        let middle = center(places), whole = volume(places)
        guard let box = box(places), let farthest = places.max(by: { simd_distance(center($0), middle) < simd_distance(center($1), middle) }) else { return nil }
        // Points where it is the longest.
        var spread = simd_float3x3(0)
        for place in places {
            let way = center(place) - middle, share = volume(place) / whole
            spread += simd_float3x3(way * way.x * share, way * way.y * share, way * way.z * share)
        }
        var direction = (center(farthest) - middle).normalizedOrZero
        for _ in 0..<16 { direction = (spread * direction).normalizedOrZero }
        guard direction != .zero, simd_abs(direction).max() < 0.94 else { return nil }
        let along = dot(direction, spread * direction), across = max(spread[0][0] + spread[1][1] + spread[2][2] - along, 0), thickness = (across * 6).squareRoot()
        guard along > across * 2, places.allSatisfy({ simd_length((center($0) - middle).across(direction)) < thickness }) else { return nil }
        let ways = places.map { dot(center($0) - middle, direction) }, low = ways.min()!, high = ways.max()!, reach = (high - low) / 2
        // Away from the body.
        let way = dot(start - middle, direction) > 0 ? -direction : direction, center = middle + direction * (low + high) / 2
        return Limb(
            joint: center - way * max(reach - thickness / 2, 0), tip: center + way * reach,
            axis: (0..<3).max { abs(direction[$0]) < abs(direction[$1]) }!, box: box)
    }
}
