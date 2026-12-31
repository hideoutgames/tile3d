import CoreGraphics
import Foundation

/// A set of pixels, used for selections and fills.
nonisolated struct PixelMask: Sendable, Equatable {
    private(set) var bounds: PixelRect
    /// One value for every pixel of the bounds. Empty when all of them belong to the mask.
    private var bits: [Bool]

    init(_ rect: PixelRect) {
        bounds = rect
        bits = []
    }

    /// Shrinks the bounds to the pixels that are set. Returns nil when there are none.
    init?(_ rect: PixelRect, bits: [Bool]) {
        guard !rect.isEmpty, bits.count == rect.width * rect.height else { return nil }
        var low = PixelPoint(x: rect.width, y: rect.height), high = PixelPoint(x: -1, y: -1), count = 0
        for y in 0..<rect.height {
            for x in 0..<rect.width where bits[y * rect.width + x] {
                low = PixelPoint(x: min(low.x, x), y: min(low.y, y))
                high = PixelPoint(x: max(high.x, x), y: max(high.y, y))
                count += 1
            }
        }
        guard count > 0 else { return nil }
        let tight = PixelRect(from: low, to: high)
        bounds = tight.moved(x: rect.x, y: rect.y)
        if count == tight.width * tight.height {
            self.bits = []
        } else if tight.width == rect.width, tight.height == rect.height {
            self.bits = bits
        } else {
            self.bits = (tight.y..<tight.maxY).flatMap { y in bits[y * rect.width + tight.x..<y * rect.width + tight.maxX] }
        }
    }

    var isRectangle: Bool { bits.isEmpty }

    func contains(_ x: Int, _ y: Int) -> Bool {
        bounds.contains(x, y) && (bits.isEmpty || bits[(y - bounds.y) * bounds.width + x - bounds.x])
    }

    var points: [PixelPoint] {
        (bounds.y..<bounds.maxY).flatMap { y in (bounds.x..<bounds.maxX).compactMap { contains($0, y) ? PixelPoint(x: $0, y: y) : nil } }
    }

    // MARK: Changing

    func moved(x: Int, y: Int) -> PixelMask {
        var result = self
        result.bounds = bounds.moved(x: x, y: y)
        return result
    }

    func intersection(_ rect: PixelRect) -> PixelMask? {
        let area = bounds.intersection(rect)
        guard !area.isEmpty else { return nil }
        if bits.isEmpty { return PixelMask(area) }
        return PixelMask(area, bits: (area.y..<area.maxY).flatMap { y in (area.x..<area.maxX).map { contains($0, y) } })
    }

    func intersection(_ other: PixelMask) -> PixelMask? {
        let area = bounds.intersection(other.bounds)
        guard !area.isEmpty else { return nil }
        return PixelMask(area, bits: (area.y..<area.maxY).flatMap { y in (area.x..<area.maxX).map { contains($0, y) && other.contains($0, y) } })
    }

    private func rearranged(width: Int, height: Int, source: (Int, Int) -> PixelPoint) -> PixelMask {
        var result = self
        result.bounds = PixelRect(x: bounds.x, y: bounds.y, width: width, height: height)
        if !bits.isEmpty {
            result.bits = bits.rearranged(PixelSize(width: bounds.width, height: bounds.height), to: PixelSize(width: width, height: height), source: source)
        }
        return result
    }

    func flipped(horizontally: Bool) -> PixelMask {
        let width = bounds.width, height = bounds.height
        return rearranged(width: width, height: height) { PixelPoint(x: horizontally ? width - 1 - $0 : $0, y: horizontally ? $1 : height - 1 - $1) }
    }

    var turned: PixelMask {
        let height = bounds.height
        return rearranged(width: bounds.height, height: bounds.width) { PixelPoint(x: $1, y: height - 1 - $0) }
    }

    func scaled(width: Int, height: Int) -> PixelMask {
        let old = bounds
        return rearranged(width: width, height: height) {
            PixelPoint(x: ($0 * 2 + 1) * old.width / (width * 2), y: ($1 * 2 + 1) * old.height / (height * 2))
        }
    }

    // MARK: Finding pixels

    /// Everything inside of a freehand loop, together with the loop itself.
    init?(lasso path: [PixelPoint], in area: PixelRect) {
        guard let first = path.first else { return nil }
        let loop = zip(path, path.dropFirst() + [first]).flatMap { PixelImage.line(from: $0, to: $1) }
        var bits = [Bool](repeating: false, count: max(area.width * area.height, 0))
        for y in 0..<max(area.height, 0) {
            // Counts how often a line from the left crosses the loop before it reaches a pixel.
            let level = Double(area.y + y)
            var crossings: [Double] = []
            for (a, b) in zip(path, path.dropFirst() + [first]) where a.y != b.y {
                let low = Double(min(a.y, b.y)), high = Double(max(a.y, b.y))
                guard level >= low, level < high else { continue }
                crossings.append(Double(a.x) + (level - Double(a.y)) / Double(b.y - a.y) * Double(b.x - a.x))
            }
            crossings.sort()
            for pair in stride(from: 0, to: crossings.count - 1, by: 2) {
                let left = max(Int(crossings[pair].rounded(.up)), area.x), right = min(Int(crossings[pair + 1].rounded(.down)), area.maxX - 1)
                guard left <= right else { continue }
                for x in left...right { bits[y * area.width + x - area.x] = true }
            }
        }
        for point in loop where area.contains(point.x, point.y) { bits[(point.y - area.y) * area.width + point.x - area.x] = true }
        self.init(area, bits: bits)
    }

    /// The connected pixels that look the same as the one at the start.
    init?(connectedTo start: PixelPoint, of image: PixelImage, in region: PixelRegion) {
        let area = region.area.intersection(image.bounds)
        guard let start = region.place(start.x, start.y), area.contains(start.x, start.y) else { return nil }
        let color = image[start.x, start.y], width = image.width
        var bits = [Bool](repeating: false, count: area.width * area.height)
        bits.withUnsafeMutableBufferPointer { bits in
            image.pixels.withUnsafeBufferPointer { pixels in
                var queue: [Int32] = [Int32((start.y - area.y) * area.width + start.x - area.x)]
                bits[Int(queue[0])] = true
                func visit(_ x: Int, _ y: Int) {
                    var x = x, y = y
                    if x < 0 || y < 0 || x >= area.width || y >= area.height {
                        guard region.wraps else { return }
                        (x, y) = (x.wrapped(area.width), y.wrapped(area.height))
                    }
                    let index = y * area.width + x
                    guard !bits[index], pixels[(y + area.y) * width + x + area.x] == color,
                          region.mask?.contains(x + area.x, y + area.y) ?? true else { return }
                    bits[index] = true
                    queue.append(Int32(index))
                }
                while let next = queue.popLast() {
                    let x = Int(next) % area.width, y = Int(next) / area.width
                    visit(x + 1, y)
                    visit(x - 1, y)
                    visit(x, y + 1)
                    visit(x, y - 1)
                }
            }
        }
        self.init(area, bits: bits)
    }

    /// Every pixel of one color.
    init?(_ color: RGBA, of image: PixelImage, in region: PixelRegion) {
        let area = region.area.intersection(image.bounds)
        var bits = [Bool](repeating: false, count: max(area.width * area.height, 0))
        for y in 0..<max(area.height, 0) {
            for x in 0..<area.width where image.pixels[(y + area.y) * image.width + x + area.x] == color {
                bits[y * area.width + x] = region.mask?.contains(x + area.x, y + area.y) ?? true
            }
        }
        self.init(area, bits: bits)
    }

    /// The empty pixels right next to something that is not empty.
    init?(aroundShapesOf image: PixelImage, in region: PixelRegion) {
        let area = region.area.intersection(image.bounds)
        func isFilled(_ x: Int, _ y: Int) -> Bool { region.place(x, y).map { image[$0.x, $0.y].a > 0 } ?? false }
        var bits = [Bool](repeating: false, count: max(area.width * area.height, 0))
        for y in area.y..<max(area.maxY, area.y) {
            for x in area.x..<max(area.maxX, area.x) where region.place(x, y) != nil && image[x, y].a == 0 {
                bits[(y - area.y) * area.width + x - area.x] = isFilled(x - 1, y) || isFilled(x + 1, y) || isFilled(x, y - 1) || isFilled(x, y + 1)
            }
        }
        self.init(area, bits: bits)
    }

    // MARK: Outline

    /// The border around the pixels, as closed loops in pixel coordinates.
    var outline: CGPath {
        guard !bits.isEmpty else { return CGPath(rect: bounds.cgRect, transform: nil) }
        // Every side between a pixel and its surroundings, walked with the pixel on the right hand side.
        var next: [PixelPoint: [PixelPoint]] = [:]
        for y in bounds.y..<bounds.maxY {
            for x in bounds.x..<bounds.maxX where contains(x, y) {
                if !contains(x, y - 1) { next[PixelPoint(x: x, y: y), default: []].append(PixelPoint(x: x + 1, y: y)) }
                if !contains(x + 1, y) { next[PixelPoint(x: x + 1, y: y), default: []].append(PixelPoint(x: x + 1, y: y + 1)) }
                if !contains(x, y + 1) { next[PixelPoint(x: x + 1, y: y + 1), default: []].append(PixelPoint(x: x, y: y + 1)) }
                if !contains(x - 1, y) { next[PixelPoint(x: x, y: y + 1), default: []].append(PixelPoint(x: x, y: y)) }
            }
        }
        let path = CGMutablePath()
        while let start = next.keys.first {
            var loop = [start], place = start
            while let step = next[place]?.popLast() {
                if next[place]?.isEmpty == true { next[place] = nil }
                place = step
                if place == start { break }
                loop.append(place)
            }
            path.addLines(between: loop.map { CGPoint(x: $0.x, y: $0.y) })
            path.closeSubpath()
        }
        return path
    }
}

nonisolated extension PixelRect {
    var cgRect: CGRect { CGRect(x: x, y: y, width: width, height: height) }
}

nonisolated extension PixelImage {
    /// Gives every pixel of a mask a new color, based on its place and its old color.
    mutating func recolor(_ mask: PixelMask, over base: PixelImage? = nil, _ color: (Int, Int, RGBA) -> RGBA) {
        let area = mask.bounds.intersection(bounds), width = width
        let source = base ?? self
        edit(in: area) { out in
            source.pixels.withUnsafeBufferPointer { source in
                for y in area.y..<area.maxY {
                    for x in area.x..<area.maxX where mask.contains(x, y) {
                        out[y * width + x] = color(x, y, source[y * width + x])
                    }
                }
            }
        }
    }

    /// The masked pixels on their own, with everything around them empty.
    func cut(_ mask: PixelMask) -> PixelImage {
        var result = cropped(to: mask.bounds)
        guard !mask.isRectangle else { return result }
        let width = result.width
        result.edit { out in
            for index in out.indices where !mask.contains(mask.bounds.x + index % width, mask.bounds.y + index / width) { out[index] = .clear }
        }
        return result
    }

    mutating func clear(_ mask: PixelMask) {
        if mask.isRectangle { clear(mask.bounds) } else { recolor(mask) { _, _, _ in .clear } }
    }

    /// The most used colors, most frequent first.
    func dominantColors(limit: Int) -> [RGBA] {
        var counts: [RGBA: Int] = [:]
        for pixel in pixels where pixel.a > 0 { counts[pixel, default: 0] += 1 }
        func number(_ color: RGBA) -> UInt32 { UInt32(color.r) << 24 | UInt32(color.g) << 16 | UInt32(color.b) << 8 | UInt32(color.a) }
        // Colors that are used equally often need an order too, or the result would change every time.
        return counts.sorted { $0.value != $1.value ? $0.value > $1.value : number($0.key) < number($1.key) }.prefix(limit).map(\.key)
    }
}
