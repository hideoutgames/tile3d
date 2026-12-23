import Foundation

/// What a motion has to know about a tile, and the pictures that every motion makes of it.
///
/// The first picture is the tile itself. So everything that moves is measured from where it is in there, and light that a motion adds
/// appears after it and is gone before it comes back.
nonisolated struct TileShape: Sendable {
    /// The size of the tile, and the part of it that everything below is about. That is less than the whole tile when only a rectangle of it
    /// is painted, such as a wide strip.
    private let size: PixelSize
    private let part: PixelRect
    private var width: Int { part.width }
    private var height: Int { part.height }
    /// The lightness of every pixel, or nil where there is none.
    private let light: [Float?]
    /// Whether it is painted from edge to edge, apart from round corners and small holes.
    let isWhole: Bool
    /// Whether the same tile next to it goes on with what this one shows, across and down.
    private let joinsAcross: Bool
    private let joinsDown: Bool
    /// The rows with something in them.
    private let rows: ClosedRange<Int>
    /// Held at the top instead of the bottom.
    private let hangs: Bool
    /// How large something is that measures one pixel on a tile of 16.
    private let scale: Double
    /// The same for movements, which are never smaller than a pixel.
    private var pixel: Double { max(scale, 1) }
    private let isPlain: Bool
    /// Too light for anything lighter. What would be light on other tiles is dark on these.
    private let isPale: Bool
    /// The light parts, such as the glass of a lamp but not its frame.
    private let lit: [Bool]
    /// Whether the light parts are one thing in the middle of the tile.
    private let isLamp: Bool

    init(_ whole: PixelImage) {
        size = PixelSize(width: whole.width, height: whole.height)
        let painted = whole.pixels.indices.filter { whole.pixels[$0].a > 0 }.map { PixelPoint(x: $0 % whole.width, y: $0 / whole.width) }
        let box = PixelRect(around: painted) ?? whole.bounds
        part = painted.count == box.width * box.height ? box : whole.bounds
        let tile = whole.cropped(to: part), width = tile.width, height = tile.height, light = tile.pixels.map { $0.a > 0 ? $0.lab.x : nil }
        self.light = light
        isWhole = light.count { $0 == nil } * 12 < light.count
        scale = Double(min(width, height)) / 16
        func filled(row: Int) -> Int { (0..<width).count { light[row * width + $0] != nil } }
        let used = (0..<height).filter { filled(row: $0) > 0 }
        rows = (used.first ?? 0)...(used.last ?? height - 1)
        hangs = filled(row: rows.lowerBound) > filled(row: rows.upperBound)

        /// Whether two opposite sides are filled at about the same places.
        func joins(_ count: Int, _ first: (Int) -> Int, _ last: (Int) -> Int) -> Bool {
            let a = (0..<count).filter { light[first($0)] != nil }, b = (0..<count).filter { light[last($0)] != nil }
            func matches(_ a: [Int], _ b: [Int]) -> Bool { !a.isEmpty && a.count { place in b.contains { abs($0 - place) < 2 } } * 2 >= a.count }
            return matches(a, b) && matches(b, a)
        }
        joinsAcross = isWhole || joins(height, { $0 * width }, { $0 * width + width - 1 })
        joinsDown = isWhole || joins(width, { $0 }, { (height - 1) * width + $0 })

        let known = light.compactMap(\.self), low = known.min() ?? 0, high = known.max() ?? 1
        isPlain = tile.pixels.allSatisfy { $0 == tile.pixels[0] }
        isPale = known.reduce(0, +) / Float(max(known.count, 1)) > 0.9
        let least = high - low > 0.12 ? (low + high) / 2 : 0, bright = light.map { $0.map { $0 >= least } ?? false }
        // A lamp is the largest light piece, if it is large enough and hardly touches the border.
        let piece = Self.largestPiece(of: bright, width: width), count = piece.count { $0 }
        let touching = piece.indices.count { piece[$0] && ($0 % width == 0 || $0 % width == width - 1 || $0 < width || $0 >= width * (height - 1)) }
        isLamp = count * 6 > width * height && touching * 10 < width + height
        lit = isLamp ? piece : bright
    }

    private static func largestPiece(of filled: [Bool], width: Int) -> [Bool] {
        var open = filled, best: [Int] = []
        for start in filled.indices where open[start] {
            open[start] = false
            var piece = [start], next = 0
            while next < piece.count {
                let index = piece[next], x = index % width
                next += 1
                let neighbors = [(index - 1, x > 0), (index + 1, x < width - 1), (index - width, index >= width), (index + width, index + width < filled.count)]
                for (other, isInside) in neighbors where isInside && open[other] {
                    open[other] = false
                    piece.append(other)
                }
            }
            if piece.count > best.count { best = piece }
        }
        var result = [Bool](repeating: false, count: filled.count)
        for index in best { result[index] = true }
        return result
    }

    // MARK: Helpers

    /// Says for every pixel where it comes from and how many steps lighter it gets.
    private func change(_ body: (_ x: Int, _ y: Int) -> (x: Int, y: Int, step: Int)) -> PictureChange {
        var result = PictureChange(sources: Array(0..<size.width * size.height), steps: [Int](repeating: 0, count: size.width * size.height))
        for y in 0..<height {
            for x in 0..<width {
                let from = body(x, y), index = (part.y + y) * size.width + part.x + x
                // What leaves on one side comes back on the other, as long as the tile goes on there.
                let column = joinsAcross ? from.x.wrapped(width) : from.x, row = joinsDown ? from.y.wrapped(height) : from.y
                let isInside = column >= 0 && row >= 0 && column < width && row < height
                result.sources[index] = isInside ? (part.y + row) * size.width + part.x + column : -1
                result.steps[index] = isPale ? -min(from.step, 1) : from.step
            }
        }
        return result
    }

    /// `time` goes from 0 to 1.
    private func pictures(_ count: Int = 8, _ body: (_ picture: Int, _ time: Double) -> PictureChange) -> [PictureChange] {
        (1..<count).map { body($0, Double($0) / Double(count)) }
    }

    private func wave(_ turns: Double) -> Double { sin(turns * 2 * .pi) }
    private func isLit(_ x: Int, _ y: Int) -> Bool { lit[y.wrapped(height) * width + x.wrapped(width)] }
    private func place(_ x: Double, _ y: Double) -> (x: Int, y: Int) { (Int(Double(width) * x), Int(Double(height) * y)) }

    /// Across the border, the next tile goes on with the same picture.
    private func distance(_ x: Int, _ y: Int, to place: (x: Int, y: Int)) -> Double {
        var dx = abs(x - place.x), dy = abs(y - place.y)
        if isWhole { (dx, dy) = (min(dx, width - dx), min(dy, height - dy)) }
        return Double(dx * dx + dy * dy).squareRoot()
    }

    // MARK: Flow

    func flow(_ way: TileWay) -> [PictureChange] {
        let length = way.x != 0 ? width : height, count = (4...8).last { length % $0 == 0 } ?? 8
        func source(_ x: Int, _ y: Int, _ picture: Int) -> (x: Int, y: Int) {
            let distance = picture * length / count
            return ((x - way.x * distance).wrapped(width), (y - way.y * distance).wrapped(height))
        }
        // Nobody would see a plain color flow.
        let looksStill = light.indices.allSatisfy { index in
            let from = source(index % width, index / width, 1)
            return light[index] == light[from.y * width + from.x]
        }
        if looksStill { return waves(way, count: count) }
        return pictures(count) { picture, _ in
            change { x, y in
                let from = source(x, y, picture)
                return (from.x, from.y, 0)
            }
        }
    }

    /// Small waves that drift along.
    private func waves(_ way: TileWay, count: Int) -> [PictureChange] {
        let isAcross = way.x != 0, along = isAcross ? width : height, across = isAcross ? height : width, thickness = max(Int(scale), 1)
        // Where each one begins, its line, and when it is there.
        let waves = [(0.2, 0.12, 0.1), (0.75, 0.37, 0.22), (0.35, 0.62, 0.34), (0.9, 0.87, 0.1)], life = 0.64, longest = (isAcross ? 5.0 : 7) * scale
        return pictures(count) { picture, time in
            change { x, y in
                let u = isAcross ? (way.x > 0 ? x : width - 1 - x) : (way.y > 0 ? y : height - 1 - y), v = isAcross ? y : x
                var step = 0
                for (start, line, birth) in waves {
                    let age = (time - birth) / life
                    guard age >= 0, age < 1 else { continue }
                    let length = max(Int((longest * (0.4 + 0.6 * wave(age / 2))).rounded()), 1)
                    let behind = (Int((start + time) * Double(along)) + length / 2 - u).wrapped(along)
                    guard behind < length else { continue }
                    // The ends of a wave hang down a little.
                    let edge = max(length / 5, 1), isEnd = isAcross && length > 3 && (behind < edge || behind >= length - edge)
                    let place = Int(Double(across) * line) + (isEnd ? thickness : 0)
                    if v >= place, v < place + thickness { step = max(step, isEnd ? 1 : 2) }
                }
                return (x, y, step)
            }
        }
    }

    // MARK: Ripple

    /// Two drops fall one after the other, and their rings spread. Everything around them wobbles a little.
    func ripple() -> [PictureChange] {
        let size = (isWhole ? 0.72 : 1) * pixel, rings = [0, 1.2, 3, 4.6, 5.8]
        let drops = [(calmest(around: place(0.3, 0.3)), 1), (calmest(around: place(0.8, 0.8)), 4)]
        func lean(_ y: Int, _ time: Double) -> Double { size * wave(time + Double(y) / Double(height)) }
        return pictures { picture, time in
            change { x, y in
                var step = 0
                for (drop, first) in drops where isWhole {
                    let age = picture - first
                    guard rings.indices.contains(age), abs(distance(x, y, to: drop) - rings[age] * scale) < 0.5 * pixel.rounded() else { continue }
                    // Rings break up before they are gone.
                    if age < 4 || (x / Int(pixel) + y / Int(pixel)) % 2 == 0 { step = max(step, age < 2 ? 2 : 1) }
                }
                return (x + Int((lean(y, time) - lean(y, 0)).rounded()), y, step)
            }
        }
    }

    // MARK: Flicker

    /// Tongues of fire that rise and lean, the more the higher up they are.
    func burn() -> [PictureChange] {
        let tall = Double(rows.count)
        func high(_ y: Int) -> Double { max(Double(rows.upperBound - y) / tall, 0) }
        func lean(_ y: Int, _ time: Double) -> Double { 1.5 * pixel * pow(high(y), 1.1) * wave(time + Double(y) / (0.8 * tall)) }
        func rise(_ x: Int, _ y: Int, _ time: Double) -> Double { 2 * pixel * high(y) * wave(time + Double(x) / Double(width)) }
        return pictures { _, time in
            change { x, y in (x + Int((lean(y, time) - lean(y, 0)).rounded()), y + Int((rise(x, y, time) - rise(x, y, 0)).rounded()), 0) }
        }
    }

    /// Light that never stays the same. A lamp flickers as a whole, and embers glow here and there.
    func glimmer() -> [PictureChange] {
        if isLamp {
            let strengths = [0, 1, -1, 0, 1, 0, -1, 1]
            return pictures { picture, _ in change { x, y in (x, y, isLit(x, y) ? strengths[picture] : 0) } }
        }
        let spots = [(place(0.2, 0.25), 1), (place(0.7, 0.15), 3), (place(0.45, 0.55), 5), (place(0.9, 0.6), 2), (place(0.15, 0.85), 4), (place(0.65, 0.9), 6)]
        let sizes = [2.2, 3.4, 2.4]
        return pictures { picture, _ in
            change { x, y in
                // Nothing that glows is quite round.
                let uneven = 1 + 0.28 * wave(Double(x) / (5 * scale) + 0.3 * wave(Double(y) / (4 * scale)))
                let isOn = isLit(x, y) && spots.contains { spot, first in
                    let age = picture - first
                    return sizes.indices.contains(age) && distance(x, y, to: spot) < sizes[age] * scale * uneven
                }
                return (x, y, isOn ? 1 : 0)
            }
        }
    }

    // MARK: Sway

    /// Plants and flags, held at one end. Whatever goes on above and below is held at both.
    func bend() -> [PictureChange] {
        let tall = Double(max(rows.count - 1, 1))
        func lean(_ y: Int, _ time: Double) -> Int {
            let away = min(max(Double(hangs ? y - rows.lowerBound : rows.upperBound - y) / tall, 0), 1)
            return Int(((joinsDown ? 1.4 * wave(away / 2) : 2.2 * pow(away, 1.4)) * pixel * wave(time)).rounded())
        }
        return pictures { _, time in change { x, y in (x - lean(y, time), y, 0) } }
    }

    /// Wind that runs over leaves or a meadow and shows their light side.
    func gust() -> [PictureChange] {
        pictures { _, time in
            let force = 0.72 * wave(time / 2)
            return change { x, y in
                let across = Double(x) / Double(width), down = Double(y) / Double(height), from = x - Int(pixel)
                guard wave(across + down + 0.15 * wave(down) - time) > 1 - force else { return (x, y, 0) }
                return (from, y, isLit(from, y) ? 1 : 0)
            }
        }
    }

    // MARK: Light

    /// Light that grows from the middle and fades again. Plain colors and lamps have room for a second, brighter ring inside of it.
    func breathe() -> [PictureChange] {
        let places = lit.indices.filter { lit[$0] }.map { PixelPoint(x: $0 % width, y: $0 / width) }
        let area = PixelRect(around: places) ?? PixelRect(x: 0, y: 0, width: width, height: height)
        return pictures { _, time in
            let reach = 0.75 * (1 - wave(time + 0.25))
            return change { x, y in
                guard isLit(x, y) else { return (x, y, 0) }
                let dx = (Double(x - area.x) + 0.5) / Double(area.width) * 2 - 1, dy = (Double(y - area.y) + 0.5) / Double(area.height) * 2 - 1
                let away = (dx * dx + dy * dy).squareRoot()
                return (x, y, away > reach ? 0 : away < reach - 0.6 && (isLamp || isPlain) ? 2 : 1)
            }
        }
    }

    /// Small stars that light up one after the other, on the lightest pixels around.
    func sparkle() -> [PictureChange] {
        // Where each one is about, when it begins, and how far its rays reach in every picture.
        let plan = [(place(0.3, 0.28), 1, [0, 1, 2, 0]), (place(0.72, 0.5), 3, [0, 1, 0]), (place(0.35, 0.8), 4, [0, 1, 2, 0]), (place(0.8, 0.14), 6, [0, 0])]
        let stars = plan.compactMap { place, first, rays in lightest(around: place).map { (x: $0.x, y: $0.y, first: first, rays: rays) } }
        return pictures { picture, _ in
            change { x, y in
                guard light[y * width + x] != nil else { return (x, y, 0) }
                var step = 0
                for star in stars where x == star.x || y == star.y {
                    let age = picture - star.first
                    guard star.rays.indices.contains(age) else { continue }
                    let away = Double(abs(x - star.x) + abs(y - star.y)) / pixel, reach = star.rays[age]
                    if away == 0 || away <= 1 && reach == 2 { step = PictureChange.glint } else if away <= Double(reach) { step = max(step, 2) }
                }
                return (x, y, step)
            }
        }
    }

    /// Stays away from the border, where the rays of a star would be cut off.
    private func lightest(around place: (x: Int, y: Int)) -> (x: Int, y: Int)? {
        let margin = min(Int(2 * pixel), min(width, height) / 3)
        return best(around: place, within: 3) { x, y in
            guard x >= margin, y >= margin, x < width - margin, y < height - margin else { return nil }
            return light[y * width + x].map(Double.init)
        }
    }

    /// Where a small ring can be told from what is on the tile already.
    private func calmest(around place: (x: Int, y: Int)) -> (x: Int, y: Int) {
        let near = Int(2 * pixel)
        return best(around: place, within: 3) { x, y in
            guard let middle = light[y * width + x] else { return nil }
            var unrest = 0.0
            for dy in -near...near {
                for dx in -near...near { unrest += abs(Double((light[(y + dy).wrapped(height) * width + (x + dx).wrapped(width)] ?? middle) - middle)) }
            }
            return -unrest
        } ?? place
    }

    /// The best place nearby, and the closest one of those that are equally good.
    private func best(around place: (x: Int, y: Int), within reach: Double, value: (Int, Int) -> Double?) -> (x: Int, y: Int)? {
        let near = Int(reach * pixel)
        var best: (place: (x: Int, y: Int), value: Double)?
        for y in max(place.y - near, 0)...min(place.y + near, height - 1) {
            for x in max(place.x - near, 0)...min(place.x + near, width - 1) {
                guard let value = value(x, y).map({ $0 - 0.02 * distance(x, y, to: place) / pixel }) else { continue }
                if value > best?.value ?? -.infinity { best = ((x, y), value) }
            }
        }
        return best?.place
    }
}
