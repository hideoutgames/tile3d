import Metal
import simd

/// The layout that `Scene.h` reads.
nonisolated struct ViewUniforms {
    var camera: simd_float4x4
    var ray: SIMD4<Float>
    var spread: SIMD2<Float>
    var size: SIMD2<Float>
    var farthest: Float

    init(_ camera: OrbitCamera, window: SceneWindow, width: Int, height: Int) {
        let projection = camera.projectionMatrix(aspect: window.viewAspect)
        let lens = 1 / SIMD2(projection.columns.0.x, projection.columns.1.y)
        size = SIMD2(Float(width), Float(height))
        let corner = window.center + SIMD2(-1, 1) / window.scale - camera.offset - SIMD2(0, camera.coveredHeight)
        ray = SIMD4(lowHalf: corner * lens, highHalf: SIMD2(2, -2) / (size * window.scale) * lens)
        spread = camera.isOrthographic ? SIMD2(1, 0) : SIMD2(0, 1)
        farthest = size.y * window.scale.y * 0.35
        self.camera = simd_float4x4(SIMD4(camera.right, 0), SIMD4(camera.up, 0), SIMD4(camera.back, 0), SIMD4(camera.position, 1))
    }
}

/// The layout that `Scene.h` reads.
nonisolated struct LightUniforms: Equatable {
    var sun: SIMD4<Float>
    var fill: SIMD4<Float>
    var shadowRight = SIMD4<Float>(1, 0, 0, 0)
    var shadowDown = SIMD4<Float>(0, 1, 0, 0)
    var shadowOrigin = SIMD4<Float>(0, 0, 0, 1)
    var contact = SIMD4<Float>(0, 0, 0, 1)
    var shadowTexel: Float = 1
    var softness: Float
    var shadowStrength: Float
    /// A little more than one tile, for most projects.
    var occlusionRadius: Float = 1.25

    static let shadowSize = 2048
    static let contactSize = 256

    /// Fits the maps around the model. They grow in steps, so that shadows hold still while something moves.
    init(_ light: SceneLight, around bounds: Bounds, ground: Float, shadowSize: Int = shadowSize) {
        let sun = light.direction
        self.sun = SIMD4(sun, 0)
        fill = SIMD4(light.fill, 0)
        softness = light.softness
        shadowStrength = light.castsShadows ? 1 : 0
        guard !bounds.isEmpty else { return }

        let right = abs(sun.y) > 0.999 ? SIMD3<Float>(cos(light.yaw), 0, -sin(light.yaw)) : simd_normalize(cross(.up, sun))
        let down = cross(right, sun)
        var low = SIMD3<Float>(repeating: .infinity), high = -low
        for corner in bounds.corners {
            let place = SIMD3(dot(corner, right), dot(corner, down), dot(corner, sun))
            low = simd_min(low, place)
            high = simd_max(high, place)
        }
        func roundedUp(_ value: Float) -> Float { pow(2, (log2(max(value, 0.1)) * 4).rounded(.up) / 4) }
        let length = roundedUp(max(high.x - low.x, high.y - low.y) * 1.03)
        let range = roundedUp((high.z - low.z) * 1.05 + 0.1)
        shadowTexel = length / Float(shadowSize)
        func start(_ low: Float, _ high: Float) -> Float { (((low + high) / 2 - length / 2) / shadowTexel).rounded() * shadowTexel }
        let top = high.z + range * 0.02
        shadowRight = SIMD4(right / length, 0)
        shadowDown = SIMD4(down / length, 0)
        shadowOrigin = SIMD4(right * start(low.x, high.x) + down * start(low.y, high.y) + sun * top, range)

        let middle = (bounds.low + bounds.high) / 2, size = bounds.high - bounds.low
        let reach = simd_length(SIMD2(size.x, size.z)) / 2 + (bounds.high.y - ground) / max(tan(light.pitch), 0.25)
        contact = SIMD4(middle.x, ground, middle.z, roundedUp(reach * 1.35 + 0.5))
    }

    var shadowMatrix: simd_float4x4 {
        let origin = shadowOrigin.xyz, right = shadowRight.xyz * 2, down = shadowDown.xyz * -2, deep = -sun.xyz / shadowOrigin.w
        return simd_float4x4(rows: [
            SIMD4(right, -dot(right, origin) - 1), SIMD4(down, 1 - dot(down, origin)), SIMD4(deep, -dot(deep, origin)), SIMD4(0, 0, 0, 1)
        ])
    }

    /// Looks up from the ground, with the lowest parts in front.
    func contactMatrix(depth: Float) -> simd_float4x4 {
        simd_float4x4(rows: [
            SIMD4(1 / contact.w, 0, 0, -contact.x / contact.w), SIMD4(0, 0, -1 / contact.w, contact.z / contact.w),
            SIMD4(0, 1 / depth, 0, -contact.y / depth), SIMD4(0, 0, 0, 1)
        ])
    }
}

/// Everything that decides where solid things are and how light falls on them.
struct SolidKey: Equatable {
    struct Part: Equatable {
        var mesh: Revision
        var matrix: simd_float4x4
    }
    var parts: [Part]
    var joints: [simd_float4x4]
    /// Changes when a sheet gets other holes. Colors make no difference.
    var sheets: Revision
    /// Where moving tiles with holes take their picture from.
    var shifts: [SIMD2<Float>]
    var light: SceneLight
    var bounds: Bounds
    var ground: Float
}

/// Draws the shape of the model, with one pipeline for tiles without holes and one for the others.
typealias DrawModel = (MTLRenderCommandEncoder, _ tiles: MTLRenderPipelineState, _ cutouts: MTLRenderPipelineState) -> Void

/// What the sun sees, and what is close to the ground. Drawn again only when something has moved or changed.
final class ShadowMaps {
    private struct Textures {
        let shadow, low, contact, contactSpare, contactDepth: MTLTexture

        init?(_ pipelines: RenderPipelines, size: Int, contactSize: Int) {
            guard let shadow = pipelines.texture(RenderPipelines.depthFormat, width: size, height: size),
                  let low = pipelines.texture(RenderPipelines.distanceFormat, width: max(size / 4, 1), height: max(size / 4, 1)),
                  let contact = pipelines.texture(RenderPipelines.contactFormat, width: contactSize, height: contactSize),
                  let contactSpare = pipelines.texture(RenderPipelines.contactFormat, width: contactSize, height: contactSize),
                  let contactDepth = pipelines.texture(
                    RenderPipelines.depthFormat, width: contactSize, height: contactSize, usage: .renderTarget, storage: .memoryless) else { return nil }
            (self.shadow, self.low, self.contact, self.contactSpare, self.contactDepth) = (shadow, low, contact, contactSpare, contactDepth)
        }
    }

    private let pipelines: RenderPipelines
    /// By their size. The smaller ones are for things that move.
    private var textures: [Int: Textures] = [:]
    private var key: SolidKey?
    private(set) var size = 1
    /// What the maps in use show.
    private(set) var light = LightUniforms(SceneLight(), around: Bounds(), ground: 0)

    var shadow: MTLTexture { textures[size]!.shadow }
    /// A small version of the shadow map that never misses anything high.
    var low: MTLTexture { textures[size]!.low }
    var contact: MTLTexture { textures[size]!.contact }

    init?(_ pipelines: RenderPipelines) {
        self.pipelines = pipelines
        guard let small = Textures(pipelines, size: 1, contactSize: 1) else { return nil }
        textures[1] = small
    }

    /// Smaller maps are drawn faster, and maps that already have more detail stay.
    func update(for key: SolidKey, size: Int, commands: MTLCommandBuffer, drawModel: DrawModel) {
        guard key != self.key || size > self.size else { return }
        if textures[size] == nil { textures[size] = Textures(pipelines, size: size, contactSize: LightUniforms.contactSize) }
        guard let maps = textures[size] else { return }
        (self.key, self.size) = (key, size)
        light = LightUniforms(key.light, around: key.bounds, ground: key.ground, shadowSize: size)

        if let encoder = commands.encoder(depth: maps.shadow, storesDepth: true) {
            encoder.setDepthStencilState(pipelines.depthWrite)
            encoder.setDepthClipMode(.clamp)
            var matrix = light.shadowMatrix
            encoder.setVertexBytes(&matrix, length: MemoryLayout<simd_float4x4>.stride, index: 1)
            drawModel(encoder, pipelines.shadow, pipelines.shadowCutouts)
            encoder.endEncoding()
        }
        commands.fill(maps.low, pipelines.low, from: [maps.shadow])
        if let encoder = commands.encoder(maps.contact, depth: maps.contactDepth) {
            encoder.setDepthStencilState(pipelines.depthWrite)
            encoder.setDepthClipMode(.clamp)
            let height = key.bounds.high.y - key.ground
            var matrix = light.contactMatrix(depth: max(height, 0.1) * 1.01), ground = SIMD2(key.ground, min(max(height * 0.5, 0.35), 1.5))
            encoder.setVertexBytes(&matrix, length: MemoryLayout<simd_float4x4>.stride, index: 1)
            encoder.setFragmentBytes(&ground, length: MemoryLayout<SIMD2<Float>>.stride, index: 0)
            drawModel(encoder, pipelines.contact, pipelines.contactCutouts)
            encoder.endEncoding()
        }
        for (source, target, step) in [(maps.contact, maps.contactSpare, SIMD4<Float>(1, 0, 0, 0)), (maps.contactSpare, maps.contact, SIMD4<Float>(0, 1, 0, 0))] {
            commands.fill(target, pipelines.blur, from: [source]) { encoder in
                var step = step
                encoder.setFragmentBytes(&step, length: MemoryLayout<SIMD4<Float>>.stride, index: 0)
            }
        }
    }
}

/// How open every visible place is and how much sun it gets, for one view. The map can be smaller than the image it is for.
final class OcclusionMap {
    private struct Key: Equatable {
        var solid: SolidKey
        var shadowSize: Int
        var isFine: Bool
        var camera: OrbitCamera
        var window: SceneWindow
        var width: Int
        var height: Int
        var showsGround: Bool
    }

    private struct Textures {
        let openness, distances, copies, facings, rough, depth: MTLTexture

        init?(_ pipelines: RenderPipelines, width: Int, height: Int) {
            guard let openness = pipelines.texture(RenderPipelines.occlusionFormat, width: width, height: height),
                  let distances = pipelines.texture(RenderPipelines.distanceFormat, width: width, height: height),
                  let copies = pipelines.texture(RenderPipelines.distanceFormat, width: (width + 1) / 2 + (width + 3) / 4, height: (height + 3) / 4 + (height + 7) / 8 + height / 8),
                  let facings = pipelines.texture(RenderPipelines.facingFormat, width: width, height: height),
                  let rough = pipelines.texture(RenderPipelines.roughFormat, width: width, height: height),
                  let depth = pipelines.texture(RenderPipelines.depthFormat, width: width, height: height, usage: .renderTarget, storage: .memoryless) else { return nil }
            (self.openness, self.distances, self.copies, self.facings, self.rough, self.depth) = (openness, distances, copies, facings, rough, depth)
        }
    }

    private let pipelines: RenderPipelines
    private var textures: Textures
    private var key: Key?
    /// Changes whenever the map is drawn again.
    private(set) var revision = Revision()
    /// The light of everything that shines, as seen from the same place.
    let glow: GlowMaps

    var openness: MTLTexture { textures.openness }
    /// What `readOcclusion` needs.
    var maps: [MTLTexture] { [textures.openness, textures.distances, textures.facings] }

    init?(_ pipelines: RenderPipelines) {
        guard let textures = Textures(pipelines, width: 1, height: 1) else { return nil }
        (self.pipelines, self.textures, glow) = (pipelines, textures, GlowMaps(pipelines))
    }

    /// Gives back the memory that a very large picture needed.
    func shrink() {
        guard openness.width * openness.height > 4_000_000, let textures = Textures(pipelines, width: 1, height: 1) else { return }
        (self.textures, key) = (textures, nil)
        glow.shrink()
    }

    func update(
        for solid: SolidKey, camera: OrbitCamera, window: SceneWindow, uniforms: inout SceneUniforms, shadows: ShadowMaps, showsGround: Bool, isFine: Bool,
        commands: MTLCommandBuffer, drawModel: DrawModel
    ) {
        let width = Int(uniforms.viewport.x), height = Int(uniforms.viewport.y)
        let key = Key(solid: solid, shadowSize: shadows.size, isFine: isFine, camera: camera, window: window, width: width, height: height, showsGround: showsGround)
        guard key != self.key else { return }
        if openness.width != width || openness.height != height {
            guard let textures = Textures(pipelines, width: width, height: height) else { return }
            self.textures = textures
        }
        (self.key, revision) = (key, Revision())

        var view = uniforms.view, light = uniforms.light
        if let encoder = commands.encoder(textures.distances, textures.facings, depth: textures.depth) {
            encoder.setDepthStencilState(pipelines.depthWrite)
            encoder.setVertexBytes(&uniforms.viewProjection, length: MemoryLayout<simd_float4x4>.stride, index: 1)
            encoder.setFragmentBytes(&view, length: MemoryLayout<ViewUniforms>.stride, index: 0)
            drawModel(encoder, pipelines.surface, pipelines.surfaceCutouts)
            if showsGround {
                encoder.setRenderPipelineState(pipelines.groundSurface)
                encoder.setVertexBytes(&uniforms, length: MemoryLayout<SceneUniforms>.stride, index: 1)
                encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6)
            }
            encoder.endEncoding()
        }
        func bind(_ encoder: MTLRenderCommandEncoder) {
            encoder.setFragmentBytes(&view, length: MemoryLayout<ViewUniforms>.stride, index: 0)
            encoder.setFragmentBytes(&light, length: MemoryLayout<LightUniforms>.stride, index: 1)
        }
        commands.fill(textures.copies, pipelines.copies, from: [textures.distances])
        commands.fill(textures.rough, isFine ? pipelines.fineOcclusion : pipelines.occlusion, from: [textures.distances, textures.facings, textures.copies, shadows.shadow, shadows.low], bind)
        commands.fill(openness, pipelines.smooth, from: [textures.rough, textures.facings], bind)
    }
}

extension MTLCommandBuffer {
    /// Works out every pixel of an image from others.
    func fill(_ target: MTLTexture, _ pipeline: MTLRenderPipelineState, from sources: [MTLTexture], _ bind: (MTLRenderCommandEncoder) -> Void = { _ in }) {
        guard let encoder = encoder(target) else { return }
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentTextures(sources, range: 0..<sources.count)
        bind(encoder)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
    }

    /// Begins a pass that starts out empty.
    func encoder(_ colors: MTLTexture..., depth: MTLTexture? = nil, storesDepth: Bool = false) -> MTLRenderCommandEncoder? {
        let pass = MTLRenderPassDescriptor()
        for (index, color) in colors.enumerated() {
            let attachment = pass.colorAttachments[index]!
            attachment.texture = color
            attachment.loadAction = .clear
            attachment.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
            attachment.storeAction = .store
        }
        if let depth {
            pass.depthAttachment.texture = depth
            pass.depthAttachment.loadAction = .clear
            pass.depthAttachment.clearDepth = 1
            pass.depthAttachment.storeAction = storesDepth ? .store : .dontCare
        }
        return makeRenderCommandEncoder(descriptor: pass)
    }
}
