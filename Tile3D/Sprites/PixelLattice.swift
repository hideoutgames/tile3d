import Foundation
import simd

/// Where the pixels are that somebody has drawn a picture with, before it was enlarged.
///
/// Every program mixes neighbors in its own way when it enlarges a picture, and photos add noise. So a size is only tried out: whatever lies between the
/// middles of the cells has to follow from them, always in the same way. That works for the right size, and not at all with one cell more or less on the
/// whole width.
nonisolated struct PixelLattice: Sendable {
    /// How many pixels of the picture one real pixel takes, in both directions.
    private(set) var size: Double
    /// Where the first line is, from the upper left corner of the picture.
    private(set) var start: SIMD2<Double>

    /// A guess, how much of the picture it leaves open, and how much those beside it do.
    private struct Guess {
        var lattice: PixelLattice
        var error: Double
        var near: Double
        /// In something smooth, every size fits a little, and some fit a little better.
        var isGood: Bool { error < 0.04 && near > 0.005 && near > error * 1.5 }

        /// Whether a smaller size leaves a lot less open than another one, stands out more, and is not only a part of it. Tiny ones always do.
        func isBetter(than other: Guess) -> Bool {
            let share = other.lattice.size / lattice.size
            return share > 1.05 && share < 3.1 && abs(share - share.rounded()) > 0.04 * share && other.error + 0.004 > 2.5 * (error + 0.004) && near * other.error > other.near * error
        }
    }

    /// Fewer cells than this can look like anything.
    private static let fewest = 7.5
    /// The part of a picture that is looked at. The size is the same everywhere.
    private static let window = 224

    /// Nil for a picture that is as large as it was drawn, and for one that has no pixels, such as a photo.
    init?(of picture: PixelImage) {
        var guesses: [Guess] = [], image = picture, scale = 1.0
        // In a smaller picture, large cells are as easy to find as small ones, and there is less noise.
        while max(image.width, image.height) >= 16 {
            if max(image.width, image.height) <= 2048 {
                guesses += Self.guesses(for: image, from: scale == 1 ? 1.8 : 6.4, to: 12.8).map { guess in
                    Guess(lattice: PixelLattice(size: guess.lattice.size * scale, start: guess.lattice.start * scale), error: guess.error, near: guess.near)
                }
            }
            (image, scale) = (image.halved, scale * 2)
        }
        // The third part of a cell fits as well as all of it, so the largest one is right.
        guesses.sort { $0.lattice.size > $1.lattice.size }
        if picture.hasHardPixels {
            // Such edges are either on the lines or not. Nobody has to look for a size again that has two or three of the cells that fit.
            let edges = picture.edges
            guard let found = guesses.lazy.compactMap({ $0.lattice.onEdges(edges) }).first else { return nil }
            self = (2...3).reversed().lazy.compactMap { found.joined($0, on: edges) }.first ?? found
        } else {
            // A pattern that repeats fits as well, but its cells do not have only one color in their middle, or another size fits a lot better.
            let good = guesses.filter(\.isGood), clear = good.filter { guess in !good.contains { $0.isBetter(than: guess) } }.map { ($0.lattice, $0.lattice.untidyShare(of: picture)) }
            guard let found = [0.005, 0.05].lazy.compactMap({ most in clear.first { $0.1 <= most } }).first else { return nil }
            self = found.0.adjusted(to: picture)
        }
    }

    private init(size: Double, start: SIMD2<Double>) { (self.size, self.start) = (size, start) }

    // MARK: Sizes

    /// How well a size fits a part of a picture.
    private struct Trial {
        let area: PixelRect
        private let across: LineProducts
        private let down: LineProducts
        /// How much each direction has to tell.
        private let shares: SIMD2<Double>

        init(_ picture: PixelImage, window: Int, largest: Double) {
            area = picture.busiest(window)
            let part = picture.cropped(to: area)
            across = LineProducts(of: part, isAcross: true, reach: Int(largest * 4))
            down = LineProducts(of: part, isAcross: false, reach: Int(largest * 4))
            shares = SIMD2(across.all, down.all) / max(across.all + down.all, 1e-9)
        }

        func error(_ size: Double, _ start: SIMD2<Double>) -> Double { across.rest(size, start.x) * shares.x + down.rest(size, start.y) * shares.y }

        /// The best place of the first line, out of a few.
        func start(of size: Double) -> (error: Double, start: SIMD2<Double>) {
            func best(_ lines: LineProducts) -> (start: Double, rest: Double) {
                var best = (0..<8).map { Double($0) / 8 * size }.map { ($0, lines.rest(size, $0)) }.min { $0.1 < $1.1 }!
                for step in [size / 16, size / 32] {
                    for start in [best.0 - step, best.0 + step] { if case let rest = lines.rest(size, start), rest < best.1 { best = (start, rest) } }
                }
                return best
            }
            let first = best(across), second = best(down)
            return (first.rest * shares.x + second.rest * shares.y, SIMD2(first.start, second.start))
        }

        /// From a guess to where it fits best, with smaller and smaller steps.
        func settled(_ size: Double, _ start: SIMD2<Double>, rounds: Int) -> (size: Double, start: SIMD2<Double>, error: Double) {
            var now = (size: size, start: start, error: error(size, start)), step = SIMD2(size * size / Double(max(area.width, area.height)) * 0.15, size / 12)
            // The middle stays in its place while the size changes.
            let middle = SIMD2(Double(area.width), Double(area.height)) / 2
            func attempt(_ size: Double, _ start: SIMD2<Double>) -> Bool {
                let error = error(size, start)
                guard error < now.error else { return false }
                now = (size, start, error)
                return true
            }
            for _ in 0..<rounds {
                var isBetter = true, tries = 0
                while isBetter, tries < 3 {
                    (isBetter, tries) = (false, tries + 1)
                    for way in [-1.0, 1] {
                        let next = now.size + way * step.x
                        if attempt(next, middle - (middle - now.start) / now.size * next) { isBetter = true }
                    }
                    for way in [SIMD2(-1.0, 0), SIMD2(1, 0), SIMD2(0, -1), SIMD2(0, 1)] where attempt(now.size, now.start + way * step.y) { isBetter = true }
                }
                step /= 2
            }
            return now
        }

        /// A size and a start in the whole picture.
        func lattice(_ size: Double, _ start: SIMD2<Double>) -> PixelLattice {
            let start = start + SIMD2(Double(area.x), Double(area.y))
            return PixelLattice(size: size, start: start - (start / size).rounded(.down) * size)
        }
    }

    private static func guesses(for image: PixelImage, from low: Double, to high: Double) -> [Guess] {
        let trial = Trial(image, window: window, largest: high), length = Double(max(trial.area.width, trial.area.height))
        // From many cells on the whole length to few.
        var tries: [(cells: Double, error: Double, start: SIMD2<Double>)] = [], cells = length / low + 2
        while cells >= max(length / high - 2, fewest - 2) {
            let best = trial.start(of: length / cells)
            tries.append((cells, best.error, best.start))
            cells -= 0.3
        }
        return tries.indices.compactMap { index -> Guess? in
            let guess = tries[index], size = length / guess.cells
            guard size >= low, size < high, guess.cells >= fewest, index > 0, tries[index - 1].error >= guess.error, index + 1 < tries.count, tries[index + 1].error > guess.error else { return nil }
            func beside(_ range: ClosedRange<Double>) -> Double { tries.lazy.filter { range.contains($0.cells - guess.cells) }.map(\.error).min() ?? 0 }
            let near = min(beside(0.7...1.6), beside(-1.6 ... -0.7))
            guard near > guess.error * 1.2 else { return nil }
            let place = trial.settled(size, guess.start, rounds: 4)
            return Guess(lattice: trial.lattice(place.size, place.start), error: place.error, near: near)
        }
    }

    /// The same once more with a larger part of the picture, because a small mistake in the size adds up from cell to cell.
    private func adjusted(to picture: PixelImage) -> PixelLattice {
        var image = picture, scale = 1.0
        while size / scale >= 12.8 { (image, scale) = (image.halved, scale * 2) }
        let trial = Trial(image, window: 2 * Self.window, largest: size / scale), corner = SIMD2(Double(trial.area.x), Double(trial.area.y))
        let place = trial.settled(size / scale, start / scale - corner, rounds: 7), result = trial.lattice(place.size, place.start)
        return PixelLattice(size: result.size * scale, start: result.start * scale)
    }

    // MARK: Checks

    /// Several cells as one, when all edges are on fewer lines as well.
    private func joined(_ count: Int, on edges: [[Int]]) -> PixelLattice? {
        (0..<count * count).lazy.compactMap { PixelLattice(size: size * Double(count), start: start + SIMD2(Double($0 % count), Double($0 / count)) * size).onEdges(edges) }.first
    }

    /// Moved to where hard edges are, the columns and the rows of them. Nil when some of them are not on its lines.
    private func onEdges(_ edges: [[Int]]) -> PixelLattice? {
        var (size, start) = (size, start)
        for _ in 0..<3 {
            // One straight line through all of them, for both directions.
            var above = 0.0, below = 0.0, middles: [(cell: Double, edge: Double)] = []
            for (axis, edges) in edges.enumerated() {
                let cells = edges.map { ((Double($0) - start[axis]) / size).rounded() }, count = Double(max(edges.count, 1))
                let middle = (cell: cells.reduce(0, +) / count, edge: Double(edges.reduce(0, +)) / count)
                for (cell, edge) in zip(cells, edges) {
                    above += (cell - middle.cell) * (Double(edge) - middle.edge)
                    below += (cell - middle.cell) * (cell - middle.cell)
                }
                middles.append(middle)
            }
            guard below > 0, above / below > 1.5 else { return nil }
            size = above / below
            for axis in 0..<2 where !edges[axis].isEmpty { start[axis] = middles[axis].edge - middles[axis].cell * size }
        }
        for (axis, edges) in edges.enumerated() {
            var last = -Double.infinity
            for edge in edges {
                let cell = ((Double(edge) - start[axis]) / size).rounded(), gap = abs(start[axis] + cell * size - Double(edge))
                // A line can go through the middle of a pixel. That is a mix of both cells then.
                guard gap < 0.7 && cell > last || gap < 1.2 && size >= 4 else { return nil }
                last = cell
            }
        }
        return PixelLattice(size: size, start: start)
    }

    /// The cells whose middle is on a picture, across and down.
    private func cells(of picture: PixelImage) -> (across: ClosedRange<Int>, down: ClosedRange<Int>) {
        func range(_ start: Double, _ length: Int) -> ClosedRange<Int> {
            let first = Int((-start / size - 0.5).rounded(.up))
            return first...max(Int(((Double(length) - start) / size - 0.5).rounded(.down)), first)
        }
        return (range(start.x, picture.width), range(start.y, picture.height))
    }

    private func middle(_ column: Int, _ row: Int) -> SIMD2<Double> { start + (SIMD2(Double(column), Double(row)) + 0.5) * size }

    /// How many cells, from 0 to 1, have something around their middle that is neither their color nor on the way to a neighbor.
    private func untidyShare(of picture: PixelImage) -> Double {
        let (across, down) = cells(of: picture), width = across.count, height = down.count
        let own = down.flatMap { row in across.map { picture.color(at: middle($0, row)) } }
        var count = 0
        for y in 0..<height {
            for x in 0..<width {
                let color = own[y * width + x], place = middle(across.lowerBound + x, down.lowerBound + y)
                let most = [SIMD2(-1.0, -1), SIMD2(1, -1), SIMD2(-1, 1), SIMD2(1, 1)].map { simd_distance(picture.color(at: place + $0 * size * 0.17), color) }.max()!
                guard most > 0.08 else { continue }
                var contrast: Float = 0
                for row in max(y - 1, 0)...min(y + 1, height - 1) { for column in max(x - 1, 0)...min(x + 1, width - 1) { contrast = max(contrast, simd_distance(own[row * width + column], color)) } }
                if most > contrast * 0.4 + 0.08 { count += 1 }
            }
        }
        return Double(count) / Double(width * height)
    }

    /// The small picture, with one pixel for every cell.
    fileprivate func picture(from picture: PixelImage) -> PixelImage {
        let (across, down) = cells(of: picture), isHard = picture.hasHardPixels
        let small = PixelImage(width: across.count, height: down.count, pixels: down.flatMap { row in
            across.map { column -> RGBA in
                let place = middle(column, row)
                guard !isHard else { return picture[min(max(Int(place.x), 0), picture.width - 1), min(max(Int(place.y), 0), picture.height - 1)] }
                let sum = [-0.05, 0, 0.05].reduce(SIMD4<Float>.zero) { sum, y in [-0.05, 0, 0.05].reduce(sum) { $0 + picture.color(at: place + SIMD2($1, y) * size) } }
                return RGBA(multiplied: sum / 9)
            }
        })
        // Where the middle of a small cell lies between two pixels, there is a little of what is beside it in them.
        return isHard ? small : small.joiningColors(closerThan: 0.07, mixed: Float(0.05 + 0.5 / size))
    }
}

/// What the rows of a picture have in common, or its columns. With that, any size can be tried without looking at the picture again.
private nonisolated struct LineProducts: Sendable {
    private let count: Int
    private let reach: Int
    /// For every line how much of it there is in itself, and in each of those after it.
    private let products: [Float]
    /// How much changes from line to line.
    let all: Double

    /// `isAcross` takes columns, from left to right.
    init(of picture: PixelImage, isAcross: Bool, reach: Int) {
        let count = isAcross ? picture.width : picture.height, length = isAcross ? picture.height : picture.width, width = picture.width
        var lines = [SIMD4<Float>](repeating: .zero, count: count * length)
        for place in 0..<length {
            var mean = SIMD4<Float>.zero
            for line in 0..<count {
                let color = picture.pixels[isAcross ? place * width + line : line * width + place].multiplied
                lines[line * length + place] = color
                mean += color
            }
            // What stays the same everywhere tells nothing.
            mean /= Float(count)
            for line in 0..<count { lines[line * length + place] -= mean }
        }
        var products = [Float](repeating: 0, count: count * (reach + 1)), all = 0.0
        lines.withUnsafeBufferPointer { lines in
            for line in 0..<count {
                for step in 0...min(reach, count - 1 - line) {
                    var sum = SIMD4<Float>.zero
                    for place in 0..<length { sum += lines[line * length + place] * lines[(line + step) * length + place] }
                    products[line * (reach + 1) + step] = sum.sum()
                }
                all += Double(products[line * (reach + 1)])
            }
        }
        (self.count, self.reach, self.products, self.all) = (count, reach, products, all)
    }

    /// A place between two lines.
    private struct Place { var line: Int, share: Float }

    private func product(_ a: Int, _ b: Int) -> Float { abs(a - b) > reach ? 0 : products[min(a, b) * (reach + 1) + abs(a - b)] }
    private func product(_ a: Place, _ line: Int) -> Float { product(a.line, line) * (1 - a.share) + product(a.line + 1, line) * a.share }
    private func product(_ a: Place, _ b: Place) -> Float { product(a, b.line) * (1 - b.share) + product(a, b.line + 1) * b.share }

    /// What is left of all lines when only the middles of the cells are known, from 0 to 1. How the four closest ones are mixed at a place between two of
    /// them comes out on the way. It is the same to both sides, so there is only one right place for the middles.
    func rest(_ size: Double, _ start: Double) -> Double {
        let bins = min(max(Int((size / 2).rounded(.up)), 2), 4), low = Int(((0.5 - start) / size - 0.5).rounded(.down)), high = Int(((Double(count) - 0.5 - start) / size - 0.5).rounded(.down))
        var grams = [simd_double4x4](repeating: simd_double4x4(), count: bins), sides = [SIMD4<Double>](repeating: .zero, count: bins), all = 0.0
        for cell in low...high {
            // Without the cells beyond the edge, nobody knows what there is beside it.
            guard start + (Double(cell) - 0.5) * size > 0, start + (Double(cell) + 2.5) * size < Double(count) else { continue }
            let middles = (-1...2).map { step -> Place in
                let place = min(max(start + (Double(cell + step) + 0.5) * size - 0.5, 0), Double(count - 1)), line = min(Int(place), max(count - 2, 0))
                return Place(line: line, share: Float(place - Double(line)))
            }
            var gram = simd_double4x4()
            for a in 0..<4 {
                for b in 0...a {
                    let value = Double(product(middles[a], middles[b]))
                    (gram[a][b], gram[b][a]) = (value, value)
                }
            }
            let from = start + (Double(cell) + 0.5) * size, mirrored = simd_double4x4(columns: (gram[3].wzyx, gram[2].wzyx, gram[1].wzyx, gram[0].wzyx))
            for line in max(Int((from - 0.5).rounded(.up)), 0)..<min(Int((from + size - 0.5).rounded(.up)), count) {
                let place = (Double(line) + 0.5 - from) / size, bin = min(max(Int(min(place, 1 - place) * 2 * Double(bins)), 0), bins - 1)
                let side = SIMD4(Double(product(middles[0], line)), Double(product(middles[1], line)), Double(product(middles[2], line)), Double(product(middles[3], line)))
                grams[bin] += place > 0.5 ? mirrored : gram
                sides[bin] += place > 0.5 ? side.wzyx : side
                all += Double(product(line, line))
            }
        }
        var rest = all
        for bin in 0..<bins {
            let gram = grams[bin], weight = gram[0][0] + gram[1][1] + gram[2][2] + gram[3][3]
            guard weight > 0 else { continue }
            let shares = (gram + simd_double4x4(diagonal: SIMD4(repeating: weight * 1e-5))).inverse * sides[bin]
            rest -= 2 * simd_dot(shares, sides[bin]) - simd_dot(shares, gram * shares)
        }
        return all > 0 ? max(rest, 0) / all : 1
    }
}

nonisolated extension PixelImage {
    /// The picture as large as it was drawn. Enlarged pixel art gets its real pixels back, whatever has enlarged it, and all other pictures stay the same.
    var withRealPixels: PixelImage {
        let exact = withoutEnlargement
        guard exact.width == width, exact.height == height, let lattice = PixelLattice(of: self) else { return exact }
        return lattice.picture(from: self)
    }

    /// A picture with that many pixels on its longer side at most. Each one gets the color that most of its place has, so nothing gets mixed that lies
    /// beside each other.
    func pixelated(to count: Int) -> PixelImage {
        let side = max(width, height)
        guard side > count else { return self }
        let columns = max((width * count + side / 2) / side, 1), rows = max((height * count + side / 2) / side, 1)
        /// Some of the pixels in a cell, from everywhere in it.
        func places(_ cells: Int, _ length: Int) -> [[Int]] {
            (0..<cells).map { cell in
                let first = cell * length / cells, last = max((cell + 1) * length / cells, first + 1), step = max((last - first) / 8, 1)
                return Array(stride(from: first + (last - first - 1) % step / 2, to: last, by: step))
            }
        }
        let across = places(columns, width), down = places(rows, height)
        var colors: [SIMD4<Float>] = [], result: [RGBA] = []
        result.reserveCapacity(columns * rows)
        for ys in down {
            for xs in across {
                colors.removeAll(keepingCapacity: true)
                for y in ys { for x in xs { colors.append(pixels[y * width + x].multiplied) } }
                // Two groups of colors, which begin as far from each other as possible. The larger one counts.
                func farthest(from place: SIMD4<Float>) -> SIMD4<Float> {
                    var best = (color: place, gap: Float(-1))
                    for color in colors { if case let gap = simd_distance_squared(color, place), gap > best.gap { best = (color, gap) } }
                    return best.color
                }
                var first = farthest(from: colors.reduce(.zero, +) / Float(colors.count)), second = farthest(from: first), larger = first
                for _ in 0..<3 {
                    var sums = (SIMD4<Float>.zero, SIMD4<Float>.zero), counts = (Float.zero, Float.zero)
                    for color in colors {
                        if simd_distance_squared(color, first) <= simd_distance_squared(color, second) { (sums.0, counts.0) = (sums.0 + color, counts.0 + 1) } else { (sums.1, counts.1) = (sums.1 + color, counts.1 + 1) }
                    }
                    if counts.0 > 0 { first = sums.0 / counts.0 }
                    if counts.1 > 0 { second = sums.1 / counts.1 }
                    larger = counts.0 >= counts.1 ? first : second
                }
                result.append(RGBA(multiplied: larger))
            }
        }
        return PixelImage(width: columns, height: rows, pixels: result)
    }

    /// As often half as large as it takes to get below a limit. That is a lot faster for a photo.
    func halved(below limit: Int) -> PixelImage {
        var image = self
        while max(image.width, image.height) > limit { image = image.halved }
        return image
    }

    /// Whether every pixel is what somebody has drawn. Pictures with soft edges have a lot of mixed colors, and photos have many that are nearly the same.
    var hasHardPixels: Bool {
        let limit = min(max(width * height / 32, 32), 256)
        var seen: Set<RGBA> = [], last = RGBA.clear
        for pixel in pixels where pixel != last {
            last = pixel
            if seen.insert(pixel).inserted, seen.count > limit { return false }
        }
        // Something small with so few colors is nothing else, however similar they are.
        guard seen.count > 64 || max(width, height) > 64 else { return true }
        func isClose(_ a: RGBA, _ b: RGBA) -> Bool { a != b && abs(Int(a.r) - Int(b.r)) < 5 && abs(Int(a.g) - Int(b.g)) < 5 && abs(Int(a.b) - Int(b.b)) < 5 && abs(Int(a.a) - Int(b.a)) < 5 }
        return seen.count { color in seen.contains { isClose($0, color) } } * 3 <= seen.count + 6
    }

    /// The columns and the rows that are different from the one before them.
    fileprivate var edges: [[Int]] {
        var columns = [Bool](repeating: false, count: width), rows = [Bool](repeating: false, count: height)
        for y in 0..<height {
            for x in 0..<width {
                let color = pixels[y * width + x]
                if x > 0, color != pixels[y * width + x - 1] { columns[x] = true }
                if y > 0, color != pixels[(y - 1) * width + x] { rows[y] = true }
            }
        }
        return [columns, rows].map { lines in lines.indices.filter { lines[$0] } }
    }

    /// The color at a place between the middles of the pixels, multiplied with its alpha.
    fileprivate func color(at place: SIMD2<Double>) -> SIMD4<Float> {
        let x = min(max(place.x - 0.5, 0), Double(width - 1)), y = min(max(place.y - 0.5, 0), Double(height - 1)), left = Int(x), top = Int(y)
        let right = min(left + 1, width - 1), bottom = min(top + 1, height - 1) * width, across = Float(x - Double(left)), down = Float(y - Double(top))
        let upper = pixels[top * width + left].multiplied * (1 - across) + pixels[top * width + right].multiplied * across
        return upper * (1 - down) + (pixels[bottom + left].multiplied * (1 - across) + pixels[bottom + right].multiplied * across) * down
    }

    /// Half as large, with four pixels mixed into each. A single row or column stays one.
    fileprivate var halved: PixelImage {
        let (columns, rows) = (max(width / 2, 1), max(height / 2, 1)), right = width > 1 ? 1 : 0, below = height > 1 ? width : 0, width = width
        return pixels.withUnsafeBufferPointer { pixels in
            PixelImage(width: columns, height: rows, pixels: (0..<columns * rows).map { index in
                let first = index / columns * 2 * width + index % columns * 2
                return RGBA(multiplied: (pixels[first].multiplied + pixels[first + right].multiplied + pixels[first + below].multiplied + pixels[first + below + right].multiplied) / 4)
            })
        }
    }

    /// The part in which the most happens, not longer than that on either side.
    fileprivate func busiest(_ side: Int) -> PixelRect {
        let (wide, high) = (min(width, side), min(height, side)), step = 8
        guard wide < width || high < height else { return bounds }
        // How much changes in each block, added up from the upper left corner on.
        let columns = (width + step - 1) / step + 1, rows = (height + step - 1) / step + 1
        var sums = [Int](repeating: 0, count: columns * rows)
        for y in stride(from: 0, to: height - 1, by: 2) {
            for x in stride(from: 0, to: width - 1, by: 2) {
                let color = pixels[y * width + x], change = color.gap(to: pixels[y * width + x + 1]) + color.gap(to: pixels[(y + 1) * width + x])
                sums[(y / step + 1) * columns + x / step + 1] += min(change, 200)
            }
        }
        for row in 1..<rows { for column in 1..<columns { sums[row * columns + column] += sums[(row - 1) * columns + column] + sums[row * columns + column - 1] - sums[(row - 1) * columns + column - 1] } }
        var best = (sum: -1, x: 0, y: 0)
        for y in stride(from: 0, through: height - high, by: step) {
            for x in stride(from: 0, through: width - wide, by: step) {
                let left = x / step, top = y / step * columns, right = min((x + wide) / step, columns - 1), bottom = min((y + high) / step, rows - 1) * columns
                let sum = sums[bottom + right] - sums[top + right] - sums[bottom + left] + sums[top + left]
                if sum > best.sum { best = (sum, x, y) }
            }
        }
        return PixelRect(x: best.x, y: best.y, width: wide, height: high)
    }

    /// Colors that are nearly the same become one, the way it was before a photo or an enlargement made them different. So do those that only have a little
    /// of a neighbor mixed into them, up to a share.
    fileprivate func joiningColors(closerThan gap: Float, mixed most: Float) -> PixelImage {
        var counts: [RGBA: Float] = [:]
        for pixel in pixels { counts[pixel, default: 0] += 1 }
        // A color that many others are close to is a real one.
        let colors = counts.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key.number < $1.key.number }.map { (color: $0.key, place: $0.key.vector, count: $0.value) }, common = colors.prefix(2000)
        let crowds = common.map { one in common.reduce(Float(0)) { simd_distance($1.place, one.place) < gap * 0.6 ? $0 + $1.count : $0 } }
        var groups: [SIMD4<Float>] = []
        for index in crowds.indices.sorted(by: { (crowds[$1], $0) < (crowds[$0], $1) }) where groups.allSatisfy({ simd_distance($0, common[index].place) >= gap }) { groups.append(common[index].place) }
        func nearest(_ place: SIMD4<Float>) -> Int { groups.indices.min { simd_distance_squared(groups[$0], place) < simd_distance_squared(groups[$1], place) }! }
        var sizes: [Float] = []
        for _ in 0..<2 {
            var sums = [SIMD4<Float>](repeating: .zero, count: groups.count)
            sizes = [Float](repeating: 0, count: groups.count)
            for color in colors {
                let group = nearest(color.place)
                sums[group] += color.place * color.count
                sizes[group] += color.count
            }
            for group in groups.indices where sizes[group] > 0 { groups[group] = sums[group] / sizes[group] }
        }
        let known = Dictionary(uniqueKeysWithValues: colors.map { ($0.color, nearest($0.place)) }), cells = pixels.map { known[$0]! }
        /// The more frequent color that a cell has a little of a neighbor mixed into, if there is one.
        func real(_ cell: Int) -> Int {
            let own = cells[cell], x = cell % width, y = cell / width
            var best = (group: own, gap: Float.infinity)
            let neighbors = Set((max(y - 1, 0)...min(y + 1, height - 1)).flatMap { row in (max(x - 1, 0)...min(x + 1, width - 1)).map { cells[row * width + $0] } }).subtracting([own])
            for group in groups.indices where sizes[group] > sizes[own] {
                let change = groups[own] - groups[group], length = simd_length(change)
                guard length < best.gap, length < 0.3 else { continue }
                for neighbor in neighbors where neighbor != group {
                    let way = groups[neighbor] - groups[group], share = simd_dot(change, way) / simd_length_squared(way)
                    if share > 0, share < most, simd_distance(change, way * share) < 0.04 { best = (group, length) }
                }
            }
            return best.group
        }
        let shown = groups.map(RGBA.init(shown:))
        return PixelImage(width: width, height: height, pixels: cells.indices.map { shown[real($0)] })
    }
}

private nonisolated extension SIMD4<Double> {
    var wzyx: SIMD4<Double> { SIMD4(w, z, y, x) }
}

private nonisolated extension RGBA {
    /// Red, green and blue multiplied with alpha, from 0 to 1.
    var multiplied: SIMD4<Float> {
        let alpha = Float(a) / 255
        return SIMD4(Float(r) / 255 * alpha, Float(g) / 255 * alpha, Float(b) / 255 * alpha, alpha)
    }

    init(multiplied color: SIMD4<Float>) { self = color.w < 0.02 ? .clear : RGBA(shown: SIMD4(color.xyz / color.w, color.w)) }

    /// Always the same order, whatever a set or a dictionary makes of it.
    var number: UInt32 { UInt32(r) << 24 | UInt32(g) << 16 | UInt32(b) << 8 | UInt32(a) }

    func gap(to other: RGBA) -> Int { abs(Int(r) - Int(other.r)) + abs(Int(g) - Int(other.g)) + abs(Int(b) - Int(other.b)) + abs(Int(a) - Int(other.a)) }
}
