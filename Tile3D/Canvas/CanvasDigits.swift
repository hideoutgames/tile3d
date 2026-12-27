import CoreText
import Metal
import UIKit

/// The pictures of digits, for small numbers on the canvas such as how high a tile of a level is.
///
/// They come from the font of the system. The pictures have more pixels than the screen, because a number can end up anywhere between those.
nonisolated struct CanvasDigits: Sendable {
    static let shared = CanvasDigits()

    /// In points, like everything here.
    private static let fontSize: CGFloat = 11
    /// Every picture has this much around its digit, for the rim.
    private static let margin: CGFloat = 3
    private static let pixelsPerPoint: CGFloat = 4

    /// What all pictures measure. They stand in one row.
    let size: SIMD2<Float>
    let count: Int
    /// How high a digit is.
    let height: Float
    private let known: [Character: (picture: Int32, width: Float)]
    /// Two bytes for each pixel: the digit, and the rim around it.
    private let pixels: [UInt8]
    private let pixelSize: (width: Int, height: Int)

    /// A number that is ready to be drawn. Places count from the upper left corner of its first digit.
    struct Line {
        var digits: [(picture: Int32, place: SIMD2<Float>)] = []
        var size = SIMD2<Float>.zero
    }

    private init() {
        // Regions write the point and the sign differently.
        let texts = ["0123456789.,-", Fraction.write(-0.5), Fraction.write(-1234567890)]
        let characters = texts.joined().reduce(into: [Character]()) { if !$0.contains($1) { $0.append($1) } }
        let font = UIFont.monospacedDigitSystemFont(ofSize: Self.fontSize, weight: .semibold) as CTFont
        let glyphs = characters.map { character -> CGGlyph in
            var glyph = CGGlyph(), letter = Array(String(character).utf16)[0]
            CTFontGetGlyphsForCharacters(font, &letter, &glyph, 1)
            return glyph
        }
        let widths = glyphs.map { glyph in withUnsafePointer(to: glyph) { CTFontGetAdvancesForGlyphs(font, .horizontal, $0, nil, 1) } }
        let height = CTFontGetCapHeight(font), size = CGSize(width: (widths.max() ?? 0).rounded(.up) + 2 * Self.margin, height: height.rounded(.up) + 2 * Self.margin)
        let across = Int(size.width * Self.pixelsPerPoint), down = Int(size.height * Self.pixelsPerPoint), width = across * characters.count

        /// Draws all of them. A rim is made of several outlines, so that it fades.
        func image(_ outlines: [(width: CGFloat, strength: CGFloat)]) -> [UInt8] {
            var bytes = [UInt8](repeating: 0, count: width * down)
            bytes.withUnsafeMutableBytes { bytes in
                guard let context = CGContext(data: bytes.baseAddress, width: width, height: down, bitsPerComponent: 8, bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return }
                context.scaleBy(x: Self.pixelsPerPoint, y: Self.pixelsPerPoint)
                context.setLineJoin(.round)
                for outline in outlines {
                    context.setTextDrawingMode(outline.width > 0 ? .fillStroke : .fill)
                    context.setLineWidth(outline.width)
                    context.setFillColor(gray: outline.strength, alpha: 1)
                    context.setStrokeColor(gray: outline.strength, alpha: 1)
                    for (index, glyph) in glyphs.enumerated() {
                        var glyph = glyph, place = CGPoint(x: CGFloat(index) * size.width + Self.margin, y: size.height - Self.margin - height)
                        CTFontDrawGlyphs(font, &glyph, &place, 1, context)
                    }
                }
            }
            return bytes
        }
        let digits = image([(0, 1)]), rims = image([(5, 0.15), (4, 0.35), (3, 0.65), (2, 1)])
        pixels = zip(digits, rims).flatMap { [$0, $1] }
        pixelSize = (width, down)
        self.size = SIMD2(Float(size.width), Float(size.height))
        self.height = Float(height)
        count = characters.count
        known = Dictionary(uniqueKeysWithValues: characters.indices.map { (characters[$0], (Int32($0), Float(widths[$0]))) })
    }

    func line(_ text: String) -> Line {
        var line = Line(size: SIMD2(0, height))
        for character in text {
            guard let digit = known[character] else { continue }
            line.digits.append((digit.picture, SIMD2(line.size.x, 0) - Float(Self.margin)))
            line.size.x += digit.width
        }
        return line
    }

    func texture(on device: MTLDevice) -> MTLTexture? {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rg8Unorm, width: pixelSize.width, height: pixelSize.height, mipmapped: false)
        descriptor.storageMode = .shared
        guard let texture = device.makeTexture(descriptor: descriptor) else { return nil }
        texture.replace(region: MTLRegionMake2D(0, 0, pixelSize.width, pixelSize.height), mipmapLevel: 0, withBytes: pixels, bytesPerRow: pixelSize.width * 2)
        return texture
    }
}
