import simd

/// The pixels of a sheet that nobody can look through, with one bit for each.
nonisolated struct OpaquePixels: Equatable, Sendable {
    private let bounds: PixelRect
    /// How many words a row has.
    private let length: Int
    private var words: [UInt64]

    init(_ image: PixelImage) {
        (bounds, length) = (image.bounds, (image.width + 63) / 64)
        words = [UInt64](repeating: 0, count: length * image.height)
        _ = update(image, in: bounds)
    }

    /// Follows a change of a part of the sheet, and tells whether some of these pixels are gone.
    mutating func update(_ image: PixelImage, in area: PixelRect) -> Bool {
        var isLess = false
        image.pixels.withUnsafeBufferPointer { pixels in
            for y in area.y..<area.maxY {
                for x in area.x..<area.maxX {
                    let word = y * length + x / 64, bit: UInt64 = 1 << UInt64(x % 64)
                    if pixels[y * bounds.width + x].a == 255 {
                        words[word] |= bit
                    } else if words[word] & bit != 0 {
                        words[word] &= ~bit
                        isLess = true
                    }
                }
            }
        }
        return isLess
    }

    /// Whether an area has nothing else.
    func isFull(from low: SIMD2<Float>, to high: SIMD2<Float>) -> Bool {
        let left = Int((low.x + 0.01).rounded(.down)), top = Int((low.y + 0.01).rounded(.down))
        let right = Int((high.x - 0.01).rounded(.up)), bottom = Int((high.y - 0.01).rounded(.up))
        guard left >= 0, top >= 0, right <= bounds.width, bottom <= bounds.height, left < right, top < bottom else { return false }
        for y in top..<bottom {
            var x = left
            while x < right {
                let count = min(64 - x % 64, right - x), mask = (UInt64.max >> UInt64(64 - count)) << UInt64(x % 64)
                guard words[y * length + x / 64] & mask == mask else { return false }
                x += count
            }
        }
        return true
    }
}
