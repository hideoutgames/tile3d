import CoreGraphics
import Foundation
import ImageIO

/// An 8 bit color with straight alpha.
nonisolated struct RGBA: Hashable, Sendable, Codable {
    var r: UInt8 = 0
    var g: UInt8 = 0
    var b: UInt8 = 0
    var a: UInt8 = 0

    static let clear = RGBA()
    static let black = RGBA(r: 0, g: 0, b: 0, a: 255)
    static let white = RGBA(r: 255, g: 255, b: 255, a: 255)

    var cgColor: CGColor {
        CGColor(srgbRed: CGFloat(r) / 255, green: CGFloat(g) / 255, blue: CGFloat(b) / 255, alpha: CGFloat(a) / 255)
    }

    init(r: UInt8 = 0, g: UInt8 = 0, b: UInt8 = 0, a: UInt8 = 0) {
        (self.r, self.g, self.b, self.a) = (r, g, b, a)
    }

    init(_ color: CGColor) {
        let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
        let parts = color.converted(to: srgb, intent: .defaultIntent, options: nil)?.components ?? [0, 0, 0, 1]
        func byte(_ index: Int) -> UInt8 {
            index < parts.count ? UInt8((min(max(parts[index], 0), 1) * 255).rounded()) : 255
        }
        self.init(r: byte(0), g: byte(1), b: byte(2), a: byte(3))
    }

    /// Source over compositing with straight alpha.
    func over(_ below: RGBA, opacity: Float = 1) -> RGBA {
        let sa = Float(a) / 255 * opacity
        if sa >= 1 { return self }
        if sa <= 0 { return below }
        let ba = Float(below.a) / 255
        let oa = sa + ba * (1 - sa)
        func mix(_ s: UInt8, _ d: UInt8) -> UInt8 {
            UInt8(((Float(s) * sa + Float(d) * ba * (1 - sa)) / oa).rounded())
        }
        return RGBA(r: mix(r, below.r), g: mix(g, below.g), b: mix(b, below.b), a: UInt8((oa * 255).rounded()))
    }
}

nonisolated struct PixelPoint: Hashable, Codable, Sendable {
    var x: Int
    var y: Int
}

nonisolated struct PixelRect: Hashable, Sendable, Codable {
    var x: Int
    var y: Int
    var width: Int
    var height: Int

    var maxX: Int { x + width }
    var maxY: Int { y + height }
    var isEmpty: Bool { width <= 0 || height <= 0 }

    func contains(_ px: Int, _ py: Int) -> Bool { px >= x && py >= y && px < maxX && py < maxY }

    func intersection(_ other: PixelRect) -> PixelRect {
        let left = max(x, other.x), top = max(y, other.y)
        return PixelRect(x: left, y: top, width: max(0, min(maxX, other.maxX) - left), height: max(0, min(maxY, other.maxY) - top))
    }

    /// The smallest rectangle around both. Empty ones do not count.
    func union(_ other: PixelRect) -> PixelRect {
        if isEmpty { return other }
        if other.isEmpty { return self }
        let left = min(x, other.x), top = min(y, other.y)
        return PixelRect(x: left, y: top, width: max(maxX, other.maxX) - left, height: max(maxY, other.maxY) - top)
    }

    func expanded(by distance: Int) -> PixelRect {
        PixelRect(x: x - distance, y: y - distance, width: width + distance * 2, height: height + distance * 2)
    }

    func moved(x dx: Int, y dy: Int) -> PixelRect { PixelRect(x: x + dx, y: y + dy, width: width, height: height) }

    init(x: Int, y: Int, width: Int, height: Int) {
        (self.x, self.y, self.width, self.height) = (x, y, width, height)
    }

    /// The smallest rectangle that holds all of these pixels.
    init?(around points: [PixelPoint]) {
        guard let first = points.first else { return nil }
        var low = first, high = first
        for point in points {
            low = PixelPoint(x: min(low.x, point.x), y: min(low.y, point.y))
            high = PixelPoint(x: max(high.x, point.x), y: max(high.y, point.y))
        }
        self.init(from: low, to: high)
    }

    /// The rectangle spanned by two pixels, both included.
    init(from a: PixelPoint, to b: PixelPoint) {
        self.init(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x) + 1, height: abs(a.y - b.y) + 1)
    }
}

/// A bitmap with straight alpha, stored top row first.
///
/// It remembers where the latest edits were, so that whoever shows it only has to update that part.
nonisolated struct PixelImage: Sendable {
    let width: Int
    let height: Int
    private(set) var pixels: [RGBA]
    private(set) var revision = Revision()
    private var edits: [Edit] = []

    private struct Edit {
        var before: Revision
        var area: PixelRect
    }

    private static let rememberedEdits = 32

    var bounds: PixelRect { PixelRect(x: 0, y: 0, width: width, height: height) }

    init(width: Int, height: Int, fill: RGBA = .clear) {
        self.width = max(1, width)
        self.height = max(1, height)
        pixels = Array(repeating: fill, count: self.width * self.height)
    }

    init(width: Int, height: Int, pixels: [RGBA]) {
        precondition(pixels.count == width * height)
        (self.width, self.height, self.pixels) = (width, height, pixels)
    }

    func contains(_ x: Int, _ y: Int) -> Bool { x >= 0 && y >= 0 && x < width && y < height }

    /// Reads outside the bitmap return clear. Writes outside are ignored.
    subscript(x: Int, y: Int) -> RGBA {
        get { contains(x, y) ? pixels[y * width + x] : .clear }
        set {
            guard contains(x, y) else { return }
            pixels[y * width + x] = newValue
            note(PixelRect(x: x, y: y, width: 1, height: 1))
        }
    }

    /// Edits the raw pixels in one step.
    mutating func edit(_ body: (inout [RGBA]) -> Void) {
        body(&pixels)
        note(bounds)
    }

    /// Edits pixels inside of an area only. The buffer still covers the whole bitmap.
    mutating func edit(in area: PixelRect, _ body: (UnsafeMutableBufferPointer<RGBA>) -> Void) {
        let area = area.intersection(bounds)
        guard !area.isEmpty else { return }
        pixels.withUnsafeMutableBufferPointer { body($0) }
        note(area)
    }

    private mutating func note(_ area: PixelRect) {
        if edits.count == Self.rememberedEdits { edits.removeFirst() }
        edits.append(Edit(before: revision, area: area))
        revision = Revision()
    }

    /// The part that differs from an earlier revision, or nil when that is too long ago to know.
    func area(changedSince earlier: Revision) -> PixelRect? {
        if earlier == revision { return PixelRect(x: 0, y: 0, width: 0, height: 0) }
        guard let first = edits.lastIndex(where: { $0.before == earlier }) else { return nil }
        return edits[first...].dropFirst().reduce(edits[first].area) { $0.union($1.area) }
    }

    /// The smallest part that holds every pixel in which two bitmaps of the same size differ.
    func difference(from other: PixelImage) -> PixelRect {
        guard other.width == width, other.height == height else { return bounds }
        return pixels.withUnsafeBufferPointer { a in
            other.pixels.withUnsafeBufferPointer { b in
                func isRowEqual(_ y: Int) -> Bool {
                    memcmp(a.baseAddress! + y * width, b.baseAddress! + y * width, width * MemoryLayout<RGBA>.stride) == 0
                }
                guard let top = (0..<height).first(where: { !isRowEqual($0) }),
                      let bottom = (top..<height).last(where: { !isRowEqual($0) }) else { return PixelRect(x: 0, y: 0, width: 0, height: 0) }
                var left = width, right = -1
                for y in top...bottom {
                    let row = y * width
                    var x = 0
                    while x < left, a[row + x] == b[row + x] { x += 1 }
                    left = min(left, x)
                    x = width - 1
                    while x > right, a[row + x] == b[row + x] { x -= 1 }
                    right = max(right, x)
                }
                return PixelRect(x: left, y: top, width: right - left + 1, height: bottom - top + 1)
            }
        }
    }

    /// Copies a part of another bitmap of the same size.
    mutating func restore(_ area: PixelRect, from other: PixelImage) {
        let area = area.intersection(bounds), width = width
        guard !area.isEmpty, other.width == width, other.height == height else { return }
        edit(in: area) { out in
            other.pixels.withUnsafeBufferPointer { source in
                for y in area.y..<area.maxY {
                    (out.baseAddress! + y * width + area.x).update(from: source.baseAddress! + y * width + area.x, count: area.width)
                }
            }
        }
    }

    /// Puts a part back the way it was at an earlier revision, and takes on that revision again.
    mutating func rewind(_ part: PixelImage, x: Int, y: Int, to earlier: Revision) {
        let area = PixelRect(x: x, y: y, width: part.width, height: part.height), width = width
        guard area.intersection(bounds) == area else { return }
        edit(in: area) { out in
            for row in 0..<area.height {
                for column in 0..<area.width { out[(y + row) * width + x + column] = part.pixels[row * area.width + column] }
            }
        }
        revision = earlier
    }

    func cropped(to rect: PixelRect) -> PixelImage {
        let newWidth = max(1, rect.width), newHeight = max(1, rect.height)
        var out = [RGBA](repeating: .clear, count: newWidth * newHeight)
        let inside = PixelRect(x: rect.x, y: rect.y, width: newWidth, height: newHeight).intersection(bounds)
        guard !inside.isEmpty else { return PixelImage(width: newWidth, height: newHeight, pixels: out) }
        out.withUnsafeMutableBufferPointer { out in
            pixels.withUnsafeBufferPointer { source in
                for y in inside.y..<inside.maxY {
                    (out.baseAddress! + (y - rect.y) * newWidth + inside.x - rect.x)
                        .update(from: source.baseAddress! + y * width + inside.x, count: inside.width)
                }
            }
        }
        return PixelImage(width: newWidth, height: newHeight, pixels: out)
    }

    func resized(width newWidth: Int, height newHeight: Int) -> PixelImage {
        cropped(to: PixelRect(x: 0, y: 0, width: newWidth, height: newHeight))
    }

    /// Draws `image` with its top left corner at the given position.
    mutating func stamp(_ image: PixelImage, x originX: Int, y originY: Int) {
        let width = width
        let area = PixelRect(x: originX, y: originY, width: image.width, height: image.height).intersection(bounds)
        edit(in: area) { out in
            image.pixels.withUnsafeBufferPointer { source in
                for y in area.y..<area.maxY {
                    for x in area.x..<area.maxX {
                        let color = source[(y - originY) * image.width + x - originX]
                        if color.a > 0 { out[y * width + x] = color.over(out[y * width + x]) }
                    }
                }
            }
        }
    }

    mutating func clear(_ rect: PixelRect) {
        let area = rect.intersection(bounds), width = width
        edit(in: area) { out in
            for y in area.y..<area.maxY {
                for x in area.x..<area.maxX { out[y * width + x] = .clear }
            }
        }
    }

    // MARK: Images

    var cgImage: CGImage {
        let data = pixels.bytes as CFData
        return CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
            provider: CGDataProvider(data: data)!, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
    }

    init(_ image: CGImage) {
        let width = image.width, height = image.height
        var pixels = [RGBA](repeating: .clear, count: width * height)
        pixels.withUnsafeMutableBytes { buffer in
            let context = CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            context?.interpolationQuality = .none
            context?.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        for index in pixels.indices where pixels[index].a > 0 && pixels[index].a < 255 {
            let alpha = Float(pixels[index].a) / 255
            func straight(_ value: UInt8) -> UInt8 { UInt8(min(255, (Float(value) / alpha).rounded())) }
            let p = pixels[index]
            pixels[index] = RGBA(r: straight(p.r), g: straight(p.g), b: straight(p.b), a: p.a)
        }
        self.init(width: width, height: height, pixels: pixels)
    }

    init?(data: Data) {
        if let exact = PNG.decode(data) {
            self = exact
            return
        }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        self.init(image)
    }

    var pngData: Data { PNG.encode(self) }
}
