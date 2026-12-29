import Foundation
import ImageIO
import MetalKit
import UniformTypeIdentifiers

/// A decoded picture: ready to be shown, and to take colors from.
///
/// Reading one takes a while, so that never happens on the main thread.
nonisolated final class ReferencePicture: @unchecked Sendable {
    let image: CGImage
    var width: Int { image.width }
    var height: Int { image.height }
    /// Its pixels are few, and people want to see every one of them when they come close.
    let hasHardPixels: Bool
    /// Whether some of it is see-through.
    let hasHoles: Bool
    /// Blue, green, red and alpha, already multiplied with their alpha.
    private let pixels: Data
    private let rowLength: Int

    private static let mostHardPixels = 1024

    /// Large pictures get smaller, so that their longer side has as many pixels as `longest`.
    @concurrent static func open(_ data: Data, longest: Int = Reference.longest) async -> ReferencePicture? { PictureFile(data).flatMap { ReferencePicture($0, longest) } }

    fileprivate convenience init?(_ file: PictureFile, _ longest: Int) {
        guard let image = file.image(longest: longest) else { return nil }
        self.init(image, isExact: file.isExact)
    }

    /// Draws the image once, which decodes it and brings its colors to those of the app.
    fileprivate init?(_ source: CGImage, isExact: Bool) {
        let width = source.width, height = source.height, space = CGColorSpace(name: CGColorSpace.sRGB)!
        let layout = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue).union(.byteOrder32Little)
        rowLength = (width * 4 + 63) & ~63
        var pixels = Data(count: rowLength * height)
        let isDrawn = pixels.withUnsafeMutableBytes { [rowLength] buffer in
            guard let context = CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: rowLength, space: space, bitmapInfo: layout.rawValue) else { return false }
            context.interpolationQuality = .none
            context.draw(source, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard isDrawn, let provider = CGDataProvider(data: pixels as CFData), let image = CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: rowLength, space: space, bitmapInfo: layout,
            provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return nil }
        (self.image, self.pixels) = (image, pixels)
        // Large photos have nothing to look for.
        let isSmall = max(width, height) <= Self.mostHardPixels, isPlain = !isSmall && [.none, .noneSkipFirst, .noneSkipLast].contains(source.alphaInfo)
        let found = isPlain ? (flat: 0, hasHoles: false) : Self.look(at: pixels, width: width, height: height, rowLength: rowLength)
        (hasHoles, hasHardPixels) = (found.hasHoles, isSmall && (isExact || found.flat > 0.2))
    }

    /// `flat` is the share of pixels that look exactly like the one before. Drawings have many of them, and photos hardly any.
    private static func look(at pixels: Data, width: Int, height: Int, rowLength: Int) -> (flat: Double, hasHoles: Bool) {
        pixels.withUnsafeBytes { buffer in
            var same = 0, hasHoles = false
            for y in 0..<height {
                let row = UnsafeRawBufferPointer(rebasing: buffer[y * rowLength..<y * rowLength + width * 4]).bindMemory(to: UInt32.self)
                var before = row[0], smallest = before >> 24
                for x in 1..<width {
                    if row[x] == before { same += 1 }
                    before = row[x]
                    smallest = min(smallest, before >> 24)
                }
                if smallest < 255 { hasHoles = true }
            }
            return (Double(same) / Double(max(width * height, 1)), hasHoles)
        }
    }

    // MARK: Colors

    /// The colors around a place, row by row. Each is an average of `step` pixels in both directions, and clear beside the picture.
    func colors(around x: Double, _ y: Double, step: Double, count: Int) -> [RGBA] {
        let side = max(Int(step.rounded()), 1)
        func start(_ middle: Double, _ cell: Int) -> Int { Int((middle + Double(cell * side) - Double(side - 1) / 2).rounded(.down)) }
        return (0..<count * count).map { average(start(x, $0 % count - count / 2), start(y, $0 / count - count / 2), side) }
    }

    private func average(_ left: Int, _ top: Int, _ side: Int) -> RGBA {
        let columns = max(left, 0)..<max(min(left + side, width), max(left, 0)), rows = max(top, 0)..<max(min(top + side, height), max(top, 0))
        guard !columns.isEmpty, !rows.isEmpty else { return .clear }
        var sum = SIMD4<Int>.zero
        pixels.withUnsafeBytes { buffer in
            for y in rows {
                for x in columns {
                    let at = y * rowLength + x * 4
                    sum &+= SIMD4(Int(buffer[at + 2]), Int(buffer[at + 1]), Int(buffer[at]), Int(buffer[at + 3]))
                }
            }
        }
        guard sum.w > 0 else { return .clear }
        func straight(_ value: Int) -> UInt8 { UInt8(min((value * 255 + sum.w / 2) / sum.w, 255)) }
        return RGBA(r: straight(sum.x), g: straight(sum.y), b: straight(sum.z), a: UInt8(sum.w / (columns.count * rows.count)))
    }

    // MARK: Scene

    /// The picture on the graphics chip. Smaller copies keep it calm while it is far away.
    @concurrent func texture(on device: any MTLDevice) async -> sending (any MTLTexture)? {
        try? await MTKTextureLoader(device: device).newTexture(cgImage: image, options: [
            .SRGB: false, .generateMipmaps: true, .textureUsage: MTLTextureUsage.shaderRead.rawValue as NSNumber,
            .textureStorageMode: MTLStorageMode.private.rawValue as NSNumber
        ])
    }
}

/// A picture in any format that the system knows.
private nonisolated struct PictureFile {
    let source: CGImageSource
    let index: Int
    /// The size after the picture has been turned the right way up.
    let width: Int
    let height: Int
    private let isUpright: Bool
    /// Whether a photo tells where it was taken. Whoever shares a project does not think of that.
    let tellsPlace: Bool
    /// Nobody has a camera like that, and unpacking it could take all the memory there is.
    private static let mostPixels = 200_000_000

    init?(_ data: Data) {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary), CGImageSourceGetCount(source) > 0 else { return nil }
        (self.source, index) = (source, CGImageSourceGetPrimaryImageIndex(source))
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int, let height = properties[kCGImagePropertyPixelHeight] as? Int, width > 0, height > 0,
              width <= Self.mostPixels / height else { return nil }
        let orientation = properties[kCGImagePropertyOrientation] as? UInt32 ?? 1
        (isUpright, tellsPlace) = (orientation == 1, properties[kCGImagePropertyGPSDictionary] != nil)
        (self.width, self.height) = orientation > 4 ? (height, width) : (width, height)
    }

    /// Whether the format keeps every color. Photos come in others.
    var isExact: Bool { (CGImageSourceGetType(source) as String?).flatMap { UTType($0) }.map { [.png, .gif, .bmp, .tiff].contains($0) } ?? false }

    func image(longest: Int) -> CGImage? {
        if isUpright, max(width, height) <= longest { return CGImageSourceCreateImageAtIndex(source, index, nil) }
        return CGImageSourceCreateThumbnailAtIndex(source, index, [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: min(longest, max(width, height)), kCGImageSourceShouldCacheImmediately: true
        ] as CFDictionary)
    }
}

nonisolated extension Reference {
    /// In pixels. Cameras make pictures that are many times larger, and nobody needs that while building.
    static let longest = 2048

    /// How large the picture in a file is, without unpacking it.
    static func size(of data: Data) -> PixelSize? { PictureFile(data).map { PixelSize(width: $0.width, height: $0.height) } }

    /// Reads a picture in any format. Small ones stay exactly as they are, unless they tell where they were taken. Large ones get smaller.
    @concurrent static func make(from data: Data, longest: Int = longest) async -> (reference: Reference, picture: ReferencePicture)? {
        guard let file = PictureFile(data), let picture = ReferencePicture(file, longest) else { return nil }
        if max(file.width, file.height) <= longest, !file.tellsPlace { return (Reference(width: picture.width, height: picture.height, picture: data), picture) }
        let type = file.isExact || picture.hasHoles ? UTType.png : .jpeg, small = NSMutableData()
        guard let target = CGImageDestinationCreateWithData(small, type.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(target, picture.image, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        guard CGImageDestinationFinalize(target) else { return nil }
        return (Reference(width: picture.width, height: picture.height, picture: small as Data), picture)
    }
}
