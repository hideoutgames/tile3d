import MetalKit
import simd

/// What the flat canvas shows, in points.
struct SheetScene {
    var sheet: Sheet
    var offset: CGPoint
    var scale: CGFloat
    var focus: PixelRect?
    /// From 0 to 1.
    var dimming: CGFloat
    var repeating: CGFloat
    /// The height of the bar at the top, below which the sheet fades out.
    var barHeight: CGFloat
    var showsGrid = true
    /// Marks the tile in focus.
    var showsFrame = true
    /// How much smaller than it is the view looks on screen.
    var shownScale: CGFloat = 1
    var traits: UITraitCollection
}

private nonisolated struct SheetUniforms {
    var place: SIMD4<Float>
    var size: SIMD4<Float>
    var focus: SIMD4<Float>
    var look: SIMD4<Float>
    var squares: SIMD4<Float>
    var background: SIMD4<Float>
    var lightSquare: SIMD4<Float>
    var darkSquare: SIMD4<Float>
    var frame: SIMD4<Float>
}

/// Draws a sheet with its grid. A stroke only sends the pixels that it changed to the graphics chip.
@MainActor
final class SheetRenderer {
    static let colorFormat = MTLPixelFormat.bgra8Unorm

    let device: MTLDevice
    private let queue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState
    private var texture: MTLTexture?
    private var shown: Revision?

    init?() {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(), let library = device.makeDefaultLibrary() else { return nil }
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "sheetVertex")
        descriptor.fragmentFunction = library.makeFunction(name: "sheetFragment")
        descriptor.colorAttachments[0].pixelFormat = Self.colorFormat
        guard let pipeline = try? device.makeRenderPipelineState(descriptor: descriptor) else { return nil }
        (self.device, self.queue, self.pipeline) = (device, queue, pipeline)
    }

    func draw(_ scene: SheetScene, in view: MTKView) {
        update(scene.sheet.composite)
        guard let descriptor = view.currentRenderPassDescriptor, let drawable = view.currentDrawable,
              let commands = queue.makeCommandBuffer(), let encoder = commands.makeRenderCommandEncoder(descriptor: descriptor) else { return }
        encode(scene, pointScale: view.contentScaleFactor, into: encoder)
        encoder.endEncoding()
        commands.commit()
        // Selections are drawn by Core Animation. Presenting together keeps both in step while zooming.
        commands.waitUntilScheduled()
        drawable.present()
    }

    func encode(_ scene: SheetScene, pointScale: CGFloat, into encoder: MTLRenderCommandEncoder) {
        let isDark = scene.traits.userInterfaceStyle == .dark, unit = Float(pointScale)
        let focus = scene.focus.map { SIMD4(Float($0.x), Float($0.y), Float($0.width), Float($0.height)) } ?? .zero
        func gray(_ white: CGFloat) -> SIMD4<Float> { SIMD4(Float(white), Float(white), Float(white), 1) }
        let shades = Checkerboard.shades(isDark: isDark), pointsPerPixel = scene.scale * scene.shownScale
        let side = Checkerboard.side(forTile: scene.sheet.tileSize, pointsPerPixel: pointsPerPixel)
        // Shortly before the squares get too small, the next larger ones begin to show through.
        let share = min(max((CGFloat(side) * pointsPerPixel / Checkerboard.smallestSide - 1) / 0.6, 0), 1)
        var uniforms = SheetUniforms(
            place: SIMD4(Float(scene.offset.x) * unit, Float(scene.offset.y) * unit, Float(scene.scale) * unit, unit),
            size: SIMD4(Float(scene.sheet.width), Float(scene.sheet.height), Float(scene.sheet.tileSize), scene.showsFrame ? 1 : 0),
            focus: focus, look: SIMD4(Float(scene.dimming), Float(scene.repeating), Float(scene.barHeight) * unit, scene.showsGrid ? 1 : 0),
            squares: SIMD4(Float(side), Float(share), 0, 0),
            background: gray(isDark ? 0.11 : 0.93), lightSquare: gray(shades.light), darkSquare: gray(shades.dark),
            frame: gray(isDark ? 1 : 0))
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<SheetUniforms>.stride, index: 0)
        encoder.setFragmentTexture(texture, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
    }

    func update(_ image: PixelImage) {
        if texture?.width != image.width || texture?.height != image.height {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: image.width, height: image.height, mipmapped: false)
            descriptor.usage = .shaderRead
            texture = device.makeTexture(descriptor: descriptor)
            shown = nil
        }
        guard let texture else { return }
        image.upload(to: texture, since: shown)
        shown = image.revision
    }
}

nonisolated extension PixelImage {
    /// Sends everything that changed after a revision to a texture of the same size.
    func upload(to texture: MTLTexture, since earlier: Revision?) {
        let area = earlier.flatMap(area(changedSince:)) ?? bounds
        guard !area.isEmpty else { return }
        pixels.withUnsafeBytes {
            texture.replace(
                region: MTLRegionMake2D(area.x, area.y, area.width, area.height), mipmapLevel: 0,
                withBytes: $0.baseAddress! + (area.y * width + area.x) * MemoryLayout<RGBA>.stride, bytesPerRow: width * MemoryLayout<RGBA>.stride)
        }
    }
}

extension SheetTexture {
    /// Follows a change of a part of the sheet. Returns false when all of it has to be built again,
    /// which is so as soon as pixels that let light through are involved.
    func update(_ image: PixelImage, in area: PixelRect, commands: MTLCommandBuffer) -> Bool {
        guard glass == nil, solid.width == image.width, solid.height == image.height else { return false }
        if area.isEmpty { return true }
        var part: [RGBA] = []
        part.reserveCapacity(area.width * area.height)
        for y in area.y..<area.maxY {
            for pixel in image.pixels[y * image.width + area.x..<y * image.width + area.maxX] {
                guard pixel.a == 0 || pixel.a == 255 else { return false }
                part.append(pixel.a == 0 ? .clear : pixel)
            }
        }
        part.withUnsafeBytes {
            solid.replace(region: MTLRegionMake2D(area.x, area.y, area.width, area.height), mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: area.width * 4)
        }
        if solid.mipmapLevelCount > 1, let encoder = commands.makeBlitCommandEncoder() {
            encoder.generateMipmaps(for: solid)
            encoder.endEncoding()
        }
        return true
    }
}
