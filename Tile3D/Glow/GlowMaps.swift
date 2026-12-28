import Foundation
import Metal
import simd

/// Everything on the graphics chip that light of its own needs and that never changes.
nonisolated struct GlowPipelines: Sendable {
    /// The light that tiles give off.
    let tiles, cutouts, glass: MTLRenderPipelineState
    let lamps, down, up: MTLRenderPipelineState
    /// On the canvas, on a picture, and on a picture whose empty places have to stay empty.
    let halo, pictureHalo, innerHalo: MTLRenderPipelineState

    /// Light adds up, and close to a lamp there is more of it than a color can hold.
    static let format = MTLPixelFormat.rg11b10Float

    init(_ device: MTLDevice, _ library: MTLLibrary) throws {
        typealias Blend = (color: (MTLBlendFactor, MTLBlendFactor), alpha: (MTLBlendFactor, MTLBlendFactor))
        func pipeline(
            _ vertex: String, _ fragment: String, _ format: MTLPixelFormat = GlowPipelines.format, samples: Int = 1, hasDepth: Bool = false, blend: Blend? = nil
        ) throws -> MTLRenderPipelineState {
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = library.makeFunction(name: vertex)
            descriptor.fragmentFunction = library.makeFunction(name: fragment)
            descriptor.rasterSampleCount = samples
            if hasDepth { descriptor.depthAttachmentPixelFormat = RenderPipelines.depthFormat }
            let color = descriptor.colorAttachments[0]!
            color.pixelFormat = format
            if let blend {
                color.isBlendingEnabled = true
                (color.sourceRGBBlendFactor, color.destinationRGBBlendFactor) = blend.color
                (color.sourceAlphaBlendFactor, color.destinationAlphaBlendFactor) = blend.alpha
            }
            return try device.makeRenderPipelineState(descriptor: descriptor)
        }
        let adding: Blend = ((.one, .one), (.one, .one)), covering: Blend = ((.one, .oneMinusSourceColor), (.one, .oneMinusSourceAlpha))
        tiles = try pipeline("glowVertex", "glowFragment", samples: RenderPipelines.sampleCount, hasDepth: true)
        cutouts = try pipeline("glowVertex", "glowCutoutFragment", samples: RenderPipelines.sampleCount, hasDepth: true)
        glass = try pipeline("glowVertex", "glowGlassFragment", samples: RenderPipelines.sampleCount, hasDepth: true, blend: adding)
        lamps = try pipeline("lampVertex", "lampFragment", blend: adding)
        down = try pipeline("fullscreenVertex", "haloDownFragment")
        up = try pipeline("fullscreenVertex", "haloUpFragment")
        halo = try pipeline("fullscreenVertex", "haloFragment", RenderPipelines.colorFormat, samples: RenderPipelines.sampleCount, hasDepth: true, blend: covering)
        pictureHalo = try pipeline("fullscreenVertex", "haloFragment", RenderPipelines.colorFormat, blend: covering)
        innerHalo = try pipeline("fullscreenVertex", "haloFragment", RenderPipelines.colorFormat, blend: ((.destinationAlpha, .oneMinusSourceColor), (.zero, .one)))
    }
}

/// The layout that `Mesh.metal` reads. Single numbers come last: Swift would put them right behind the last one of `view`, where shaders have a gap.
nonisolated struct GlowView {
    var matrix: simd_float4x4
    var view: ViewUniforms
    var fog: FogUniforms
    var depthUnit: Float
    var depthRate: Float
}

/// The layouts that `Glow.metal` reads.
private nonisolated struct HaloStep {
    var size: SIMD2<Float>
    var own: Float
    var rest: Float
}

private nonisolated struct HaloUniforms {
    var size: SIMD2<Float>
    var strength: Float
    var tones: Float
}

/// The light that lamps cast on what is around them, and the halo in the air. Both belong to one view, like the map of how open places are.
///
/// The halo is drawn small and made smaller and smaller, which spreads the light. Added up again, the sizes are strong close to a lamp
/// and fade slowly, the way light does. It is as large as things in the scene are, so it looks the same however close the camera is.
final class GlowMaps {
    private struct Key: Equatable {
        var surfaces: Revision
        var sheets: [Revision]
        /// Which pictures moving tiles show.
        var pictures: [UUID: [Int]]
        /// How bright light is that moves.
        var levels: LightLevels
        var lamps: [LampUniforms]
        var lights: [RenderLightUniforms]
        /// Changes with the shadows of the lights.
        var shadows: Revision
        var isFine: Bool
        var opacities: [Float]
        var window: SceneWindow
        var size: SIMD2<Int>
        var fog: FogUniforms
    }

    /// One size of the halo.
    private struct Level {
        let light, sum, samples, depth: MTLTexture
        var size: SIMD2<Float> { SIMD2(Float(light.width), Float(light.height)) }

        init?(_ pipelines: RenderPipelines, width: Int, height: Int) {
            func texture(_ format: MTLPixelFormat) -> MTLTexture? {
                pipelines.texture(format, width: width, height: height, usage: .renderTarget, storage: .memoryless, samples: RenderPipelines.sampleCount)
            }
            guard let light = pipelines.texture(GlowPipelines.format, width: width, height: height), let sum = pipelines.texture(GlowPipelines.format, width: width, height: height),
                  let samples = texture(GlowPipelines.format), let depth = texture(RenderPipelines.depthFormat) else { return nil }
            (self.light, self.sum, self.samples, self.depth) = (light, sum, samples, depth)
        }
    }

    /// How far the halo reaches, in units of the scene, and in shares of the shorter side of the image when it is seen from close up.
    private static let reach: Float = 0.8
    private static let widest: Float = 0.07
    /// How much wider the light gets with every size, in its own pixels.
    private static let spread: Float = 1.3
    /// How many sizes add up.
    private static let depth: Float = 4

    private let pipelines: RenderPipelines
    private var levels: [Level] = []
    private var key: Key?
    private(set) var lamps: MTLTexture?
    var halo: MTLTexture? { levels.first?.sum }

    init(_ pipelines: RenderPipelines) { self.pipelines = pipelines }

    /// Gives back the memory that a very large picture needed.
    func shrink() { (levels, lamps, key) = ([], nil, nil) }

    /// Lights that somebody has put into the scene, with their shadows.
    struct Lights {
        var list: [RenderLightUniforms] = []
        var shadows: LightShadows
        /// Shadows are only worth many samples in an image that stays.
        var isFine = true
    }

    /// `drawModel` draws the light that everything gives off.
    func update(
        _ list: [LampUniforms], lights: Lights, sheets: [Revision], pictures: [UUID: [Int]], levels: LightLevels, opacities: [Float], camera: OrbitCamera, window: SceneWindow, size: SIMD2<Int>, view: GlowView,
        occlusion: OcclusionMap, lampPlace: FrameMemory.Place?, mapView: ViewUniforms, mapMatrix: simd_float4x4, commands: MTLCommandBuffer, drawModel: (MTLRenderCommandEncoder) -> Void
    ) {
        let key = Key(
            surfaces: occlusion.revision, sheets: sheets, pictures: pictures, levels: levels, lamps: list, lights: lights.list, shadows: lights.shadows.revision, isFine: lights.isFine,
            opacities: opacities, window: window, size: size, fog: view.fog)
        guard key != self.key else { return }
        self.key = key
        drawLamps(list.count, at: lampPlace, lights, occlusion: occlusion, view: mapView, matrix: mapMatrix, commands: commands)
        // Only tiles have a halo. A light has no picture that could shine.
        if !list.isEmpty { drawHalo(camera: camera, window: window, size: size, view: view, commands: commands, drawModel: drawModel) }
    }

    private func drawLamps(
        _ count: Int, at place: FrameMemory.Place?, _ lights: Lights, occlusion: OcclusionMap, view: ViewUniforms, matrix: simd_float4x4, commands: MTLCommandBuffer
    ) {
        let width = occlusion.openness.width, height = occlusion.openness.height
        if lamps?.width != width || lamps?.height != height { lamps = pipelines.texture(GlowPipelines.format, width: width, height: height) }
        guard let lamps, let encoder = commands.encoder(lamps) else { return }
        var view = view, matrix = matrix
        encoder.setVertexBytes(&matrix, length: MemoryLayout<simd_float4x4>.stride, index: 1)
        encoder.setFragmentBytes(&view, length: MemoryLayout<ViewUniforms>.stride, index: 0)
        encoder.setFragmentTextures(Array(occlusion.maps.dropFirst()), range: 0..<2)
        if count > 0, let place {
            encoder.setRenderPipelineState(pipelines.glow.lamps)
            encoder.setVertexBuffer(place.buffer, offset: place.offset, index: 0)
            encoder.setFragmentBuffer(place.buffer, offset: place.offset, index: 1)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: count)
        }
        encoder.setRenderPipelineState(lights.isFine ? pipelines.lights.fineLights : pipelines.lights.lights)
        for var light in lights.list {
            guard let map = lights.shadows.map(of: light) else { break }
            encoder.setVertexBytes(&light, length: MemoryLayout<RenderLightUniforms>.stride, index: 0)
            encoder.setFragmentBytes(&light, length: MemoryLayout<RenderLightUniforms>.stride, index: 1)
            encoder.setFragmentTexture(map, index: 2)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6)
        }
        encoder.endEncoding()
    }

    private func drawHalo(camera: OrbitCamera, window: SceneWindow, size: SIMD2<Int>, view glow: GlowView, commands: MTLCommandBuffer, drawModel: (MTLRenderCommandEncoder) -> Void) {
        if levels.first?.light.width != size.x || levels.first?.light.height != size.y {
            levels = (0..<8).compactMap { step in
                let width = (size.x + (1 << step) - 1) >> step, height = (size.y + (1 << step) - 1) >> step
                return step > 0 && min(width, height) < 4 ? nil : Level(pipelines, width: width, height: height)
            }
        }
        guard !levels.isEmpty else { return }
        let view = ViewUniforms(camera, window: window, width: size.x, height: size.y), unit = view.ray.z * (camera.isOrthographic ? 1 : camera.distance)
        // The size that the widest light needs lies between two of them, and both get their share, so nothing jumps while the camera moves.
        let wanted = min(Self.reach / unit, Self.widest * Float(min(size.x, size.y)))
        let place = min(max(log2(max(wanted, 0.01) / Self.spread), 0), Float(levels.count - 1)), end = place - Self.depth
        let last = Int(place.rounded(.up)), first = max(Int(end.rounded(.down)), 0)
        let shares = levels.indices.map { min(max(min(place - Float($0), Float($0) - end) + 1, 0), 1) }, total = max(shares.reduce(0, +), 0.01)

        let start = levels[first], pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = start.samples
        pass.colorAttachments[0].resolveTexture = start.light
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .multisampleResolve
        pass.depthAttachment.texture = start.depth
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.clearDepth = 1
        pass.depthAttachment.storeAction = .dontCare
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return }
        var glow = glow
        glow.view = ViewUniforms(camera, window: window, width: start.light.width, height: start.light.height)
        encoder.setVertexBytes(&glow, length: MemoryLayout<GlowView>.stride, index: 1)
        drawModel(encoder)
        encoder.endEncoding()

        for level in first..<max(last, first) {
            commands.fill(levels[level + 1].light, pipelines.glow.down, from: [levels[level].light]) { encoder in
                var size = levels[level + 1].size
                encoder.setFragmentBytes(&size, length: MemoryLayout<SIMD2<Float>>.stride, index: 0)
            }
        }
        // Even the smallest halo is a little softer than the light itself.
        for level in stride(from: max(last - 1, 0), through: 0, by: -1) {
            let isWidest = level == max(last - 1, 0), isAlone = last == 0
            commands.fill(levels[level].sum, pipelines.glow.up, from: [isWidest ? levels[last].light : levels[level + 1].sum, levels[level].light]) { encoder in
                var step = HaloStep(size: levels[level].size, own: isAlone ? 0 : shares[level] / total, rest: isWidest ? (isAlone ? 1 : shares[last] / total) : 1)
                encoder.setFragmentBytes(&step, length: MemoryLayout<HaloStep>.stride, index: 0)
            }
        }
    }

    static func brightness(night: Float) -> Float { 0.12 + 0.88 * night }

    /// Lays the halo over an image. By day hardly anything is left of it.
    func encodeHalo(_ pipeline: MTLRenderPipelineState, width: Int, height: Int, night: Float, tones: Float = 0, on encoder: MTLRenderCommandEncoder) {
        guard let halo else { return }
        var uniforms = HaloUniforms(size: SIMD2(Float(width), Float(height)), strength: Self.brightness(night: night), tones: tones)
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<HaloUniforms>.stride, index: 0)
        encoder.setFragmentTexture(halo, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
    }
}
