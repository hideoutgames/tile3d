import Foundation

/// The colors that all frames of an animation share, so that nothing flickers from one frame to the next.
nonisolated struct GIFPalette: Sendable {
    /// One place of the 256 stays free for clear pixels.
    static let limit = 255

    private(set) var colors: [RGBA]
    /// Pictures with few colors keep every one of them.
    let isExact: Bool

    init(samples: [PixelImage]) {
        var exact: Set<RGBA> = [], bins = [Bin](repeating: Bin(), count: 1 << 18), last = RGBA.clear
        for image in samples {
            for pixel in image.pixels where pixel.a > 0 {
                let color = RGBA(r: pixel.r, g: pixel.g, b: pixel.b, a: 255)
                if color != last, exact.count <= Self.limit { exact.insert(color) }
                last = color
                bins[Self.bin(color)].add(color)
            }
        }
        isExact = exact.count <= Self.limit
        colors = isExact ? exact.sorted { ($0.r, $0.g, $0.b) < ($1.r, $1.g, $1.b) } : Self.reduce(bins.filter { $0.count > 0 })
        if colors.isEmpty { colors = [.black] }
    }

    private struct Bin {
        var sum = SIMD3<Float>.zero
        var count: Float = 0
        var color: SIMD3<Float> { sum / count }

        mutating func add(_ color: RGBA) {
            sum += SIMD3(Float(color.r), Float(color.g), Float(color.b))
            count += 1
        }
    }

    /// Similar colors share a bin of four steps per channel.
    static func bin(_ color: RGBA) -> Int { Int(color.r >> 2) << 12 | Int(color.g >> 2) << 6 | Int(color.b >> 2) }

    /// Splits the colors into groups of similar ones until there are as many groups as places.
    private static func reduce(_ bins: [Bin]) -> [RGBA] {
        struct Group {
            var bins: ArraySlice<Bin>
            var axis = 0
            var spread: Float = 0

            init(_ bins: ArraySlice<Bin>) {
                self.bins = bins
                let count = bins.reduce(0) { $0 + $1.count }
                let mean = bins.reduce(SIMD3<Float>.zero) { $0 + $1.sum } / count
                // Large areas count less than their size, so that small details keep their color.
                let variance = bins.reduce(SIMD3<Float>.zero) { $0 + ($1.color - mean) * ($1.color - mean) * $1.count.squareRoot() }
                axis = variance.x >= variance.y && variance.x >= variance.z ? 0 : variance.y >= variance.z ? 1 : 2
                spread = bins.count > 1 ? variance[axis] : 0
            }

            var color: RGBA {
                let count = bins.reduce(0) { $0 + $1.count }
                let mean = (bins.reduce(SIMD3<Float>.zero) { $0 + $1.sum } / count).rounded(.toNearestOrAwayFromZero)
                return RGBA(r: UInt8(mean.x), g: UInt8(mean.y), b: UInt8(mean.z), a: 255)
            }

            func split() -> [Group] {
                let sorted = bins.sorted { $0.color[axis] < $1.color[axis] }
                let half = sorted.reduce(0) { $0 + $1.count.squareRoot() } / 2
                var sum: Float = 0, middle = 0
                while middle < sorted.count - 2, sum + sorted[middle].count.squareRoot() < half {
                    sum += sorted[middle].count.squareRoot()
                    middle += 1
                }
                return [Group(sorted[...middle]), Group(sorted[(middle + 1)...])]
            }
        }
        var groups = [Group(bins[...])]
        while groups.count < limit, let widest = groups.indices.max(by: { groups[$0].spread < groups[$1].spread }), groups[widest].spread > 0 {
            groups.replaceSubrange(widest...widest, with: groups[widest].split())
        }
        return groups.map(\.color)
    }
}

/// Writes animated GIF files.
nonisolated struct GIFWriter {
    private var data = Data("GIF89a".utf8)
    private let size: PixelSize
    private let scale: Int
    private let palette: GIFPalette
    private let clear: UInt8
    private let bits: Int
    /// Found colors by similarity, so that every color is only looked up once.
    private var found = [Int16](repeating: -1, count: 1 << 18)
    private var last: [UInt8]?
    private let hasClearPixels: Bool

    /// `scale` turns every pixel into a larger square.
    init(size: PixelSize, scale: Int = 1, palette: GIFPalette, hasClearPixels: Bool = false) {
        (self.size, self.scale, self.palette, self.hasClearPixels) = (size, scale, palette, hasClearPixels)
        clear = UInt8(palette.colors.count)
        bits = max(Int.bitWidth - palette.colors.count.leadingZeroBitCount, 2)
        append(size.width * scale)
        append(size.height * scale)
        data.append(contentsOf: [0x80 | UInt8(bits - 1) << 4 | UInt8(bits - 1), 0, 0])
        for index in 0..<1 << bits {
            let color = index < palette.colors.count ? palette.colors[index] : .black
            data.append(contentsOf: [color.r, color.g, color.b])
        }
        // Repeats forever.
        data.append(contentsOf: [0x21, 0xFF, 11] + Array("NETSCAPE2.0".utf8) + [3, 1, 0, 0, 0])
    }

    private mutating func append(_ value: Int) { data.append(littleEndian: UInt16(value)) }

    /// Adds a frame that stays for some hundredths of a second.
    mutating func add(_ image: PixelImage, hundredths: Int) {
        var indices = indices(of: image)
        let full = indices
        var area = PixelRect(x: 0, y: 0, width: size.width, height: size.height)
        if hasClearPixels {
            // The canvas is emptied between frames, so every frame only has to cover what it shows.
            area = Self.bounds(size) { indices[$0] != clear }
        } else if let last {
            area = Self.bounds(size) { indices[$0] != last[$0] }
            for index in indices.indices where indices[index] == last[index] { indices[index] = clear }
        }
        last = full
        data.append(contentsOf: [0x21, 0xF9, 4, (hasClearPixels ? 2 : 1) << 2 | 1])
        append(hundredths)
        data.append(contentsOf: [clear, 0, 0x2C])
        append(area.x * scale)
        append(area.y * scale)
        append(area.width * scale)
        append(area.height * scale)
        data.append(0)
        var pixels: [UInt8] = []
        pixels.reserveCapacity(area.width * area.height * scale * scale)
        for y in area.y..<area.maxY {
            let start = pixels.count
            for x in area.x..<area.maxX { for _ in 0..<scale { pixels.append(indices[y * size.width + x]) } }
            let row = pixels[start...]
            for _ in 1..<scale { pixels.append(contentsOf: row) }
        }
        Self.compress(pixels, bits: bits, into: &data)
    }

    mutating func finish() -> Data {
        data.append(0x3B)
        return data
    }

    /// The smallest area around all pixels that pass a test, and at least one pixel.
    private static func bounds(_ size: PixelSize, _ includes: (Int) -> Bool) -> PixelRect {
        var low = PixelPoint(x: size.width, y: size.height), high = PixelPoint(x: -1, y: -1)
        for y in 0..<size.height {
            for x in 0..<size.width where includes(y * size.width + x) {
                low = PixelPoint(x: min(low.x, x), y: min(low.y, y))
                high = PixelPoint(x: max(high.x, x), y: y)
            }
        }
        return high.x < 0 ? PixelRect(x: 0, y: 0, width: 1, height: 1) : PixelRect(from: low, to: high)
    }

    // MARK: Colors

    private static let pattern: [Float] = {
        let cells: [Float] = [
            0, 32, 8, 40, 2, 34, 10, 42, 48, 16, 56, 24, 50, 18, 58, 26, 12, 44, 4, 36, 14, 46, 6, 38, 60, 28, 52, 20, 62, 30, 54, 22,
            3, 35, 11, 43, 1, 33, 9, 41, 51, 19, 59, 27, 49, 17, 57, 25, 15, 47, 7, 39, 13, 45, 5, 37, 63, 31, 55, 23, 61, 29, 53, 21
        ]
        return cells.map { ($0 + 0.5) / 64 }
    }()

    private mutating func indices(of image: PixelImage) -> [UInt8] {
        var result = [UInt8](repeating: clear, count: image.pixels.count)
        var lastColor = RGBA.clear, lastIndex = clear, lastIsClose = true
        for index in image.pixels.indices {
            var pixel = image.pixels[index]
            let threshold = Self.pattern[(index / image.width & 7) * 8 + (index % image.width & 7)]
            // Pixels are either there or not, so faint shadows turn into a fine pattern.
            if pixel.a < 255 {
                guard pixel.a >= 128 || Float(pixel.a) / 255 > threshold else { continue }
                pixel.a = 255
            }
            if pixel != lastColor {
                lastColor = pixel
                lastIndex = nearest(pixel)
                let color = palette.colors[Int(lastIndex)]
                lastIsClose = palette.isExact || max(abs(Int(color.r) - Int(pixel.r)), abs(Int(color.g) - Int(pixel.g)), abs(Int(color.b) - Int(pixel.b))) < 3
            }
            if lastIsClose {
                result[index] = lastIndex
            } else {
                // A little noise hides the steps in soft gradients.
                let noise = Int((threshold - 0.5) * 12)
                func shifted(_ value: UInt8) -> UInt8 { UInt8(clamping: Int(value) + noise) }
                result[index] = nearest(RGBA(r: shifted(pixel.r), g: shifted(pixel.g), b: shifted(pixel.b), a: 255))
            }
        }
        return result
    }

    private mutating func nearest(_ color: RGBA) -> UInt8 {
        let bin = GIFPalette.bin(color)
        if !palette.isExact, found[bin] >= 0 { return UInt8(found[bin]) }
        var best = 0, closest = Int.max
        for (index, other) in palette.colors.enumerated() {
            let r = Int(color.r) - Int(other.r), g = Int(color.g) - Int(other.g), b = Int(color.b) - Int(other.b)
            let distance = r * r * 3 + g * g * 6 + b * b * 2
            if distance < closest { (best, closest) = (index, distance) }
        }
        found[bin] = Int16(best)
        return UInt8(best)
    }

    // MARK: Compression

    /// Replaces runs of pixels that came up before with short codes.
    static func compress(_ pixels: [UInt8], bits: Int, into data: inout Data) {
        let reset = 1 << bits, end = reset + 1, slots = 1 << 13
        var keys = [Int32](repeating: -1, count: slots), codes = [UInt16](repeating: 0, count: slots)
        var next = end + 1, width = bits + 1, buffer: UInt32 = 0, filled = 0
        var block: [UInt8] = []
        block.reserveCapacity(255)
        var out = [UInt8(bits)]

        func flush() {
            guard !block.isEmpty else { return }
            out.append(UInt8(block.count))
            out.append(contentsOf: block)
            block.removeAll(keepingCapacity: true)
        }
        func write(_ code: Int) {
            buffer |= UInt32(code) << UInt32(filled)
            filled += width
            while filled >= 8 {
                block.append(UInt8(truncatingIfNeeded: buffer))
                buffer >>= 8
                filled -= 8
                if block.count == 255 { flush() }
            }
        }

        write(reset)
        var current = Int(pixels[0])
        for pixel in pixels.dropFirst() {
            let key = Int32(current << 8 | Int(pixel))
            var slot = (Int(key) &* 40503) >> 4 & (slots - 1)
            while keys[slot] >= 0, keys[slot] != key { slot = (slot + 1) & (slots - 1) }
            if keys[slot] == key {
                current = Int(codes[slot])
                continue
            }
            write(current)
            if next < 4096 {
                keys[slot] = key
                codes[slot] = UInt16(next)
                if next == 1 << width { width += 1 }
                next += 1
            } else {
                write(reset)
                keys = [Int32](repeating: -1, count: slots)
                next = end + 1
                width = bits + 1
            }
            current = Int(pixel)
        }
        write(current)
        write(end)
        if filled > 0 { block.append(UInt8(truncatingIfNeeded: buffer)) }
        flush()
        out.append(0)
        data.append(contentsOf: out)
    }
}
