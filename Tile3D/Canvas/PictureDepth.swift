import CoreGraphics
import Metal
import simd

/// What becomes of places that are nearer or farther than others. Only finished pictures and videos show it.
nonisolated struct PictureDepth: Equatable, Sendable {
    /// From 0 to 1.
    var blur: Float = 0
    var fog: Float = 0
    /// Nil lets far parts turn into whatever is behind them.
    var fogColor: RGBA?
    var focus: PictureFocus
    /// The middle of the model, and how far it reaches from there along every axis.
    var middle: SIMD3<Float>
    var size: SIMD3<Float>

    /// How wide a point at the end of the model gets with the strongest blur, as a share of the longer side of the picture, and the widest of all
    /// next to that.
    private static let width: Float = 0.02
    private static let most: Float = 1.2
    /// Where fog begins, as a share of the way from the middle to the front. Whatever is closer stays clear.
    private static let clear: Float = 0.45

    /// How far away the middle is, and how far the model reaches from there to the front and to the back. Both stay the same while it turns.
    func range(_ camera: OrbitCamera) -> (middle: Float, reach: Float) {
        let reach = simd_length(SIMD2(size.x, size.z)) * cos(camera.pitch) + size.y * abs(sin(camera.pitch))
        return (dot(camera.position - middle, camera.back), max(reach, 0.01))
    }

    /// The distance that is sharp. Something in the picture always is, even when the model has changed since somebody chose the place.
    func focusDistance(_ camera: OrbitCamera) -> Float {
        let (middle, reach) = range(camera)
        return min(max(dot(camera.position - focus.place, camera.back) - focus.front, middle - reach), middle + reach)
    }

    /// Nil when everything stays sharp.
    func blurUniforms(_ camera: OrbitCamera, longSide: Int, ground: Float, detail: Int, isFine: Bool) -> BlurUniforms? {
        guard blur > 0 else { return nil }
        // Little steps count for more while there is not much blur.
        let strength = pow(blur, 1.5) * Self.width * Float(longSide)
        return BlurUniforms(
            focus: focusDistance(camera), scale: 1 / range(camera).reach, strength: strength, widest: strength * Self.most, ground: ground,
            detail: Int32(detail), rings: isFine ? 12 : 6, spokes: isFine ? 28 : 14)
    }

    func sceneFog(_ camera: OrbitCamera, over background: PictureStyle.Background) -> SceneFog? {
        guard fog > 0 else { return nil }
        let (middle, reach) = range(camera), start = max(middle - reach * Self.clear, 0), colors: (SIMD4<Float>, SIMD4<Float>)?
        switch (fogColor, background) {
        case (_, .clear): colors = nil
        case (let color?, _): colors = (color.vector, color.vector)
        case (nil, .color(let color)): colors = (color.vector, color.vector)
        case (nil, .gradient(let top, let bottom)): colors = (top.vector, bottom.vector)
        // If far places vanished, everybody could see a photo through the model.
        case (nil, .picture(let layout)): colors = (layout.picture.color.vector, layout.picture.color.vector)
        }
        return SceneFog(start: start, length: max(middle + reach - start, 0.01), strength: fog * 2, colors: colors)
    }
}

/// The air between the viewer and far places.
nonisolated struct SceneFog: Equatable, Sendable {
    var start: Float
    var length: Float
    var strength: Float
    /// At the top and at the bottom of the picture. Nil lets far places vanish.
    var colors: (top: SIMD4<Float>, bottom: SIMD4<Float>)?

    static func == (a: SceneFog, b: SceneFog) -> Bool {
        a.start == b.start && a.length == b.length && a.strength == b.strength && a.colors?.top == b.colors?.top && a.colors?.bottom == b.colors?.bottom
    }
}

/// The layout that `Scene.h` reads.
nonisolated struct FogUniforms: Equatable {
    var range = SIMD4<Float>.zero
    var top = SIMD4<Float>.zero
    var bottom = SIMD4<Float>.zero

    init() {}

    /// For an image that covers a part of the picture, from 0 at the top to 1 at the bottom.
    init(_ fog: SceneFog, from first: Float, to last: Float) {
        range = SIMD4(fog.start, 1 / fog.length, fog.strength, fog.colors == nil ? 1 : 0)
        guard let (top, bottom) = fog.colors else { return }
        self.top = simd_mix(top, bottom, SIMD4(repeating: first))
        self.bottom = simd_mix(top, bottom, SIMD4(repeating: last))
    }
}

/// The layout that `Depth.metal` reads.
nonisolated struct BlurUniforms {
    var origin = SIMD2<Float>.zero
    var size = SIMD2<Float>.zero
    var focus: Float
    var scale: Float
    var strength: Float
    var widest: Float
    var ground: Float
    var shine: Float = 0
    var detail: Int32
    var levels: Int32 = Int32(BlurTarget.levels)
    var rings: Int32
    var spokes: Int32
    var hasOutline: Int32 = 0

    /// How far around a piece the picture has to be drawn, so that everything is there that may reach into it. All pieces begin at a whole pixel of
    /// the smallest copy, or their copies would differ a little where they meet.
    var margin: Int { Int((widest * 1.25 + 2) / Float(BlurTarget.step)) * BlurTarget.step + BlurTarget.step }

    /// Says which part of the picture an image shows.
    mutating func place(_ area: CGRect) {
        origin = SIMD2(Float(area.minX), Float(area.minY))
        size = SIMD2(Float(area.width), Float(area.height))
    }
}

extension OrbitCamera {
    /// Turns the depth of a pixel back into a distance, see `Lens` in `Scene.h`.
    func lens(_ window: SceneWindow) -> SIMD4<Float> {
        let matrix = projectionMatrix(aspect: window.viewAspect)
        return SIMD4(matrix.columns.3.z, -matrix.columns.3.w, matrix.columns.2.z, -matrix.columns.2.w)
    }
}

/// Everything on the graphics chip that depth needs and that never changes.
nonisolated struct DepthPipelines: Sendable {
    let fog, source, shrink, tiles, reach, blur, glass: MTLRenderPipelineState
    /// The shadow and the outline, in an image that is more precise than a screen. Rounded twice, a soft shadow would get rings.
    let ground, outline: MTLRenderPipelineState

    static let light = MTLPixelFormat.rgba16Float
    static let width = MTLPixelFormat.rg16Float
    static let reach = MTLPixelFormat.r16Float

    init(_ device: MTLDevice, _ library: MTLLibrary) throws {
        func pipeline(_ fragment: String, _ formats: MTLPixelFormat..., vertex: String = "fullscreenVertex", blends: Bool = false) throws -> MTLRenderPipelineState {
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = library.makeFunction(name: vertex)
            descriptor.fragmentFunction = library.makeFunction(name: fragment)
            for (index, format) in formats.enumerated() { descriptor.colorAttachments[index].pixelFormat = format }
            if blends {
                let color = descriptor.colorAttachments[0]!
                color.isBlendingEnabled = true
                (color.sourceRGBBlendFactor, color.destinationRGBBlendFactor) = (.one, .oneMinusSourceAlpha)
                (color.sourceAlphaBlendFactor, color.destinationAlphaBlendFactor) = (.one, .oneMinusSourceAlpha)
            }
            return try device.makeRenderPipelineState(descriptor: descriptor)
        }
        fog = try pipeline("fogFragment", RenderPipelines.colorFormat, blends: true)
        ground = try pipeline("groundFragment", Self.light, vertex: "groundVertex", blends: true)
        outline = try pipeline("outlineFragment", Self.light, blends: true)
        source = try pipeline("blurSourceFragment", Self.light, Self.light, Self.light, Self.width)
        shrink = try pipeline("blurShrinkFragment", Self.light, Self.light)
        tiles = try pipeline("blurTileFragment", Self.reach)
        reach = try pipeline("blurReachFragment", Self.reach)
        blur = try pipeline("outOfFocusFragment", RenderPipelines.colorFormat, blends: true)
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "cutoutVertex")
        descriptor.fragmentFunction = library.makeFunction(name: "glassDepthFragment")
        descriptor.depthAttachmentPixelFormat = RenderPipelines.depthFormat
        glass = try device.makeRenderPipelineState(descriptor: descriptor)
    }
}

/// The images that a blurred piece of a picture is made of.
struct BlurTarget {
    /// Every level has half the size of the one before. Both sides are a multiple of the smallest pixel, which has to be as large as the gaps
    /// between samples in the widest blur of the largest picture.
    nonisolated static let levels = 6
    nonisolated static let step = 1 << (levels - 1)
    nonisolated static let tile = 16

    let width: Int
    let height: Int
    /// What is below the model.
    let under: MTLTexture
    /// What the model gives off by itself, in as many pixels as the model has. A small lamp would flicker with fewer.
    let shine: MTLTexture
    /// The depth of everything that lets light through, for places where nothing solid is behind it.
    let glass: MTLTexture
    /// See `BlurSource` in `Depth.metal`.
    let sharp, light, front, back: MTLTexture
    let tiles, reach: MTLTexture
    /// Single levels of `light` and `front`.
    let sizes: [(light: MTLTexture, front: MTLTexture)]
    private let samples, depth: MTLTexture

    init?(_ pipelines: RenderPipelines, width: Int, height: Int, detail: Int) {
        func texture(_ format: MTLPixelFormat, levels: Int = 1, shrink: Int = 1) -> MTLTexture? {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: width / shrink, height: height / shrink, mipmapped: false)
            (descriptor.mipmapLevelCount, descriptor.usage, descriptor.storageMode) = (levels, [.renderTarget, .shaderRead], .private)
            return pipelines.device.makeTexture(descriptor: descriptor)
        }
        func multisampled(_ format: MTLPixelFormat) -> MTLTexture? {
            pipelines.texture(format, width: width * detail, height: height * detail, usage: .renderTarget, storage: .memoryless, samples: RenderPipelines.sampleCount)
        }
        guard let under = texture(DepthPipelines.light), let glass = texture(RenderPipelines.depthFormat), let shine = pipelines.texture(GlowPipelines.format, width: width * detail, height: height * detail), let sharp = texture(DepthPipelines.light),
              let light = texture(DepthPipelines.light, levels: Self.levels), let front = texture(DepthPipelines.light, levels: Self.levels),
              let back = texture(DepthPipelines.width), let tiles = texture(DepthPipelines.reach, shrink: Self.tile), let reach = texture(DepthPipelines.reach, shrink: Self.tile),
              let samples = multisampled(GlowPipelines.format), let depth = multisampled(RenderPipelines.depthFormat) else { return nil }
        (self.width, self.height, self.under, self.shine, self.sharp, self.light, self.front, self.back) = (width, height, under, shine, sharp, light, front, back)
        (self.tiles, self.reach, self.glass, self.samples, self.depth) = (tiles, reach, glass, samples, depth)
        func view(_ texture: MTLTexture, _ level: Int) -> MTLTexture? {
            texture.makeTextureView(pixelFormat: texture.pixelFormat, textureType: .type2D, levels: level..<level + 1, slices: 0..<1)
        }
        sizes = (0..<Self.levels).compactMap { level in
            guard let light = view(light, level), let front = view(front, level) else { return nil }
            return (light, front)
        }
        guard sizes.count == Self.levels else { return nil }
    }

    /// Starts out dark.
    var shinePass: MTLRenderPassDescriptor {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = samples
        pass.colorAttachments[0].resolveTexture = shine
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .multisampleResolve
        pass.depthAttachment.texture = depth
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.clearDepth = 1
        pass.depthAttachment.storeAction = .dontCare
        return pass
    }
}
