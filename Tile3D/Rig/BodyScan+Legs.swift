import Foundation
import simd

/// Everything that a body stands on.
nonisolated extension BodyScan {
    /// What grows up from the ground on the left side until it meets the body.
    struct Leg {
        /// Where the body begins. Nil when nothing tells.
        var top: Float?
        var layers: [Layer]

        /// The space around its thinnest part. Shoes, a cape and a wide coat are thicker than the leg inside of them.
        func box(below top: Float) -> Box? {
            let own = layers.filter { $0.box != nil && $0.end <= top + 1e-4 }.sorted { $0.area < $1.area }
            var left = own.reduce(0) { $0 + $1.size } * 0.2, part: [Layer] = []
            for layer in own where left > 1e-5 || layer.area < part[0].area * 1.05 {
                part.append(layer)
                left -= layer.size
            }
            return Box(part.flatMap { [$0.box!.min, $0.box!.max] })
        }
    }

    /// How a leg holds on to the one on the other side.
    private enum Hold: Int {
        case free
        /// Tiles end in the middle.
        case seam
        case firm
    }

    /// Everything on the left side that stands on the ground, from the middle outward. Legs are most often as long as the usual share of the
    /// height. Somebody who may wear a robe has none when it reaches the ground.
    func legs(usual: Float, mayWearRobe: Bool = false) -> [Leg] {
        guard let first = middles[1].firstIndex(where: { $0 > ground }) else { return [] }
        let legs = legs(from: first, usual, mayWearRobe), areas = layers(1).map(\.area)
        guard legs.isEmpty, areas[first] < areas.max()! * 0.12 else { return legs }
        // A tail may hang down lower than the feet, which stand apart from each other.
        let higher = (first..<grid.count.y).filter { middles[1][$0] < ground + height * 0.45 && isOpen(in: $0) }
        return higher.lazy.map { self.legs(from: $0, usual, mayWearRobe) }.first { !$0.isEmpty } ?? []
    }

    /// Whether there is something on the left side with nothing between it and the middle.
    private func isOpen(in layer: Int) -> Bool {
        guard let middle = grid.lines[0].firstIndex(where: { $0 > 1e-4 }).map({ $0 - 1 }) else { return false }
        return (0..<grid.count.z).contains { z in
            let row = (z * grid.count.y + layer) * grid.count.x
            return !counts[row + middle] && (middle..<grid.count.x).contains { counts[row + $0] }
        }
    }

    private func legs(from first: Int, _ usual: Float, _ mayWearRobe: Bool) -> [Leg] {
        let low = grid.lines[1][first], width = grid.count.x
        let feet = places { $0.y > low && $0.y < low + max(height * 0.05, sizes[1][first]) }.filter { grid.lines[0][$0 % width + 1] > 1e-4 }
        // Columns belong to one leg when they touch.
        return parts(of: Set(feet.map { $0 + (first - index($0).y) * width }).sorted()).compactMap { climb($0, first, usual, mayWearRobe) }
            .sorted { ($0.layers.first?.box?.min.x ?? 0) < ($1.layers.first?.box?.min.x ?? 0) }
    }

    /// Goes up from the ground, one layer after the other, with everything that is one with the layer before.
    private func climb(_ places: [Int], _ first: Int, _ usual: Float, _ mayWearRobe: Bool) -> Leg? {
        var marks = Marks(grid.cells.count), current = spread(places.flatMap(grid.cells), &marks), layers: [Layer] = [], holds: [Hold] = [], top: Float?
        /// Where it gets much wider. That may still be something that reaches out, such as an arm.
        var wide: (place: Float, area: Float)?
        for number in first..<grid.count.y where top == nil {
            if number > first {
                let above = next(current, in: number, &marks)
                // Feet may be apart from the legs.
                if above.isEmpty { continue }
                current = spread(above, &marks)
            }
            guard let layer = layer(of: current, number) else { return nil }
            let hold = hold(of: current), share = (layer.start - ground) / height
            func isLikely(_ evidence: Float, _ spread: Float) -> Bool { evidence * exp(-pow((share - usual) / spread, 2)) > 0.2 }
            if !layers.isEmpty {
                let before = layers.filter { $0.end - ground > (layer.start - ground) * 0.25 }.map(\.area).sorted()
                let growth = min(layer.area / (before.isEmpty ? layers[0].area : before[before.count / 2]), layer.area / layers.last!.area)
                let last = holds.sorted { $0.rawValue < $1.rawValue }[holds.count / 2]
                if hold.rawValue > last.rawValue {
                    // Both legs become one.
                    if last == .free && hold == .firm && share < 0.85 || isLikely(1, 0.25) { top = layer.start }
                } else if wide == nil, growth > (layer.box!.min.x < height * 0.02 ? 1.15 : 3), isLikely(min((growth - 1) * 2, 1), 0.2) {
                    wide = (layer.start, layer.area)
                }
            }
            if let start = wide {
                if layer.area < start.area * 0.8 { wide = nil } else if top == nil, layer.end - start.place > height * 0.2 {
                    top = start.place
                    layers.removeAll { $0.start >= start.place - 1e-5 }
                    holds.removeLast(holds.count - layers.count)
                }
            }
            if top == nil {
                layers.append(layer)
                holds.append(hold)
            }
        }
        // One pillar in the middle is not a pair of legs.
        guard holds.count(where: { $0 == .firm }) * 2 < holds.count else { return nil }
        let leg = Leg(top: top, layers: layers)
        return mayWearRobe && holds.count(where: { $0 == .seam }) * 2 > holds.count && isRobe(leg, below: top ?? ground + height * usual) ? nil : leg
    }

    /// Clothes that reach the ground are wider there than further up, and shoes are not that high.
    private func isRobe(_ leg: Leg, below top: Float) -> Bool {
        guard let stand = leg.box(below: top), let body = box(places { $0.y > top && $0.y < top + height * 0.1 }) else { return false }
        let hem = leg.layers.prefix { $0.end <= top + 1e-4 && $0.box!.max.x > min(stand.max.x, body.max.x) * 1.05 }
        return hem.reduce(0) { $0 + $1.size } > (top - ground) * 0.3
    }

    /// Remembers what has been found, without looking anything up in a set.
    private struct Marks {
        private var seen: [Int32]
        private var round: Int32 = 0

        init(_ count: Int) { seen = [Int32](repeating: 0, count: count) }

        mutating func begin() { round += 1 }

        /// Whether it is new in this round.
        mutating func add(_ index: Int) -> Bool {
            guard seen[index] != round else { return false }
            seen[index] = round
            return true
        }
    }

    /// Everything in the same layer that is one with these cells, on the left side and right beside the middle.
    private func spread(_ cells: [Int], _ marks: inout Marks) -> [Int] {
        marks.begin()
        var result = cells.filter { marks.add($0) }, number = 0
        while number < result.count {
            let cell = grid.cells[result[number]], place = Int(cell.place)
            number += 1
            for axis in [0, 2] {
                let step = grid.strides[axis]
                if cell.ties & 1 << axis != 0, let next = grid.cell(at: place + step, of: cell.piece), marks.add(next) { result.append(next) }
                guard grid.lines[0][(place - step) % grid.count.x + 1] > 1e-4, let before = grid.cell(at: place - step, of: cell.piece), grid.cells[before].ties & 1 << axis != 0 else { continue }
                if marks.add(before) { result.append(before) }
            }
        }
        return result
    }

    /// The cells right above others. A piece that goes on counts more than whatever else lies on it.
    private func next(_ cells: [Int], in layer: Int, _ marks: inout Marks) -> [Int] {
        var own: [Int] = [], all: [Int] = []
        marks.begin()
        for index in cells {
            let cell = grid.cells[index], place = Int(cell.place), above = place + (layer - self.index(place).y) * grid.count.x
            all += grid.cells(at: above).filter { marks.add($0) }
            if cell.ties & 2 != 0, above == place + grid.count.x, let next = grid.cell(at: above, of: cell.piece) { own.append(next) }
        }
        return area(own) > area(cells) * 0.2 ? own : all
    }

    private func area(_ cells: [Int]) -> Float { Set(cells.map { Int(grid.cells[$0].place) }).reduce(0) { $0 + size($1).x * size($1).z } }

    private func layer(of cells: [Int], _ number: Int) -> Layer? {
        box(cells.lazy.map { Int(grid.cells[$0].place) }).map { Layer(start: grid.lines[1][number], end: grid.lines[1][number + 1], area: area(cells), box: $0) }
    }

    private func hold(of cells: [Int]) -> Hold {
        var result = Hold.free
        for index in cells {
            let cell = grid.cells[index], place = Int(cell.place), side = grid.lines[0][place % grid.count.x]
            if side < -1e-4 { return .firm }
            guard side < 1e-4, let other = grid.cell(at: place - 1, of: cell.piece), grid.cells[other].ties & 1 != 0 else { continue }
            if grid.cells[other].block == cell.block { return .firm }
            result = .seam
        }
        return result
    }

    /// Whether the toes of a person point backward.
    var hasToesBehind: Bool {
        guard let leg = legs(usual: 0.38, mayWearRobe: true).first, let upper = leg.box(below: leg.top ?? ground + height * 0.4), let foot = leg.layers.first?.box else { return false }
        return upper.min.z - foot.min.z > foot.max.z - upper.max.z + height * 0.01
    }
}
