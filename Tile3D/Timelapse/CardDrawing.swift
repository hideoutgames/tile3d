import Metal
import simd

/// Where the sheet is in the corner of a picture, in pixels.
nonisolated struct CardPlace: Equatable {
    var origin: SIMD2<Float>
    var size: SIMD2<Float>
    /// The sheet itself, inside of the card.
    var sheet: SIMD2<Float>

    /// `area` is where the picture begins, and how large it is.
    init(of sheet: SIMD2<Float>, in area: SIMD4<Float>) {
        let short = min(area.z, area.w), margin = (short * 0.045).rounded(), edge = (short * 0.014).rounded(.up)
        self.sheet = simd_max((sheet * short * 0.26 / max(sheet.x, sheet.y, 1)).rounded(.toNearestOrAwayFromZero), .one)
        size = self.sheet + 2 * edge
        origin = SIMD2(area.x + area.z, area.y + area.w) - margin - size
    }
}

private nonisolated struct CardUniforms {
    var color: SIMD4<Float>
    var origin: SIMD2<Float>
    var size: SIMD2<Float>
    var sheet: SIMD2<Float>
    var radius: Float
    var shadow: Float
    var opacity: Float
}

/// A sheet that is ready for the corner of a picture.
struct CardPicture {
    fileprivate let texture: any MTLTexture
    fileprivate let opacity: Float
    fileprivate let isDark: Bool
}

extension Renderer {
    /// Gets the sheet of a frame ready. Nil when nothing shows in the corner.
    func card(of frame: SceneFrame, commands: any MTLCommandBuffer) -> CardPicture? {
        guard let card = frame.card, card.opacity > 0, let sheet = frame.project.sheet(card.sheet) else { return nil }
        let image = sheet.composite
        if cardTexture?.image != image.revision {
            // The one from before may still be on its way to the screen, so a stroke never changes that.
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: RenderPipelines.sheetFormat, width: image.width, height: image.height, mipmapped: true)
            descriptor.usage = .shaderRead
            guard let texture = pipelines.device.makeTexture(descriptor: descriptor) else { return nil }
            image.pixels.withUnsafeBytes { texture.replace(region: MTLRegionMake2D(0, 0, image.width, image.height), mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: image.width * 4) }
            if texture.mipmapLevelCount > 1, let copies = commands.makeBlitCommandEncoder() {
                copies.generateMipmaps(for: texture)
                copies.endEncoding()
            }
            cardTexture = (image.revision, texture)
        }
        return cardTexture.map { CardPicture(texture: $0.texture, opacity: card.opacity, isDark: frame.night > 0.5) }
    }

    /// Draws a sheet in the corner of a picture that is finished otherwise.
    func draw(_ card: CardPicture, in area: SIMD4<Float>, hasShadow: Bool, _ pipeline: any MTLRenderPipelineState, on encoder: any MTLRenderCommandEncoder) {
        let place = CardPlace(of: SIMD2(Float(card.texture.width), Float(card.texture.height)), in: area), short = min(area.z, area.w)
        var uniforms = CardUniforms(
            color: card.isDark ? SIMD4(0.17, 0.18, 0.22, 1) : SIMD4(0.98, 0.98, 0.99, 1), origin: place.origin, size: place.size, sheet: place.sheet, radius: (short * 0.022).rounded(),
            shadow: hasShadow ? short * 0.02 : 0, opacity: card.opacity)
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<CardUniforms>.stride, index: 0)
        encoder.setFragmentTexture(card.texture, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
    }
}
