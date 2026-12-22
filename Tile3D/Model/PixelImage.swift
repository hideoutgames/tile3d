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

nonisolated struct PixelPoint: Hashable, Sendable {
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

    init(x: Int, y: Int, width: Int, height: Int) {
        (self.x, self.y, self.width, self.height) = (x, y, width, height)
    }

    /// The rectangle spanned by two pixels, both included.
    init(from a: PixelPoint, to b: PixelPoint) {
        self.init(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x) + 1, height: abs(a.y - b.y) + 1)
    }
}

/// A bitmap with straight alpha, stored top row first.
nonisolated struct PixelImage: Sendable {
    let width: Int
    let height: Int
    private(set) var pixels: [RGBA]
    private(set) var revision = Revision()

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
            revision = Revision()
        }
    }

    /// Edits the raw pixels in one step.
    mutating func edit(_ body: (inout [RGBA]) -> Void) {
        body(&pixels)
        revision = Revision()
    }

    func cropped(to rect: PixelRect) -> PixelImage {
        let width = max(1, rect.width), height = max(1, rect.height)
        var out = [RGBA](repeating: .clear, count: width * height)
        for y in 0..<height {
            for x in 0..<width { out[y * width + x] = self[rect.x + x, rect.y + y] }
        }
        return PixelImage(width: width, height: height, pixels: out)
    }

    func resized(width newWidth: Int, height newHeight: Int) -> PixelImage {
        cropped(to: PixelRect(x: 0, y: 0, width: newWidth, height: newHeight))
    }

    /// Draws `image` with its top left corner at the given position.
    mutating func stamp(_ image: PixelImage, x originX: Int, y originY: Int) {
        let width = width, height = height
        edit { out in
            for y in 0..<image.height where originY + y >= 0 && originY + y < height {
                for x in 0..<image.width where originX + x >= 0 && originX + x < width {
                    let source = image.pixels[y * image.width + x]
                    guard source.a > 0 else { continue }
                    let index = (originY + y) * width + originX + x
                    out[index] = source.over(out[index])
                }
            }
        }
    }

    mutating func clear(_ rect: PixelRect) {
        let area = rect.intersection(bounds)
        guard !area.isEmpty else { return }
        let width = width
        edit { out in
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
