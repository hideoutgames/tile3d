import Metal
import simd

/// The layout that `Scene.h` reads.
nonisolated struct ViewUniforms {
    var origin: (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>)
    var direction: (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>)
    var depthTerms: SIMD2<Float>
    var size: SIMD2<Float>
    var isPerspective: Float
    var farthest: Float

    init(_ camera: OrbitCamera, window: SceneWindow, width: Int, height: Int) {
        let projection = camera.projectionMatrix(aspect: window.viewAspect)
        let across = SIMD4(camera.right / projection.columns.0.x, 0), up = SIMD4(camera.up / projection.columns.1.y, 0)
        let middle = across * (window.center.x - camera.offset.x) + up * (window.center.y - camera.coveredHeight - camera.offset.y)
        let x = across / window.scale.x, y = up / window.scale.y
        if camera.isOrthographic {
            origin = (SIMD4(camera.position, 0) + middle, x, y)
            direction = (SIMD4(-camera.back, 0), .zero, .zero)
        } else {
            origin = (SIMD4(camera.position, 0), .zero, .zero)
            direction = (SIMD4(-camera.back, 0) + middle, x, y)
        }
        depthTerms = SIMD2(projection.columns.3.z, projection.columns.2.z)
        size = SIMD2(Float(width), Float(height))
        isPerspective = camera.isOrthographic ? 0 : 1
        farthest = Float(height) * window.scale.y * 0.35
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
    init(_ light: SceneLight, around bounds: Bounds, ground: Float) {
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
        shadowTexel = length / Float(Self.shadowSize)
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
    /// Which pixels can be seen. Their colors make no difference.
    var sheets: [Revision?]
    var light: LightUniforms
}

/// Draws the shape of the model, with one pipeline for tiles without holes and one for the others.
typealias DrawModel = (MTLRenderCommandEncoder, _ tiles: MTLRenderPipelineState, _ cutouts: MTLRenderPipelineState) -> Void

/// What the sun sees, and what is close to the ground. Drawn again only when something has moved or changed.
final class ShadowMaps {
    private let pipelines: RenderPipelines
    private(set) var shadow: MTLTexture
    private(set) var contact: MTLTexture
    private var contactDepth: MTLTexture?
    private var contactSpare: MTLTexture?
    private var key: SolidKey?

    init?(_ pipelines: RenderPipelines) {
        self.pipelines = pipelines
        guard let shadow = pipelines.texture(RenderPipelines.depthFormat, width: 1, height: 1),
              let contact = pipelines.texture(RenderPipelines.contactFormat, width: 1, height: 1) else { return nil }
        (self.shadow, self.contact) = (shadow, contact)
    }

    func update(for key: SolidKey, height: Float, commands: MTLCommandBuffer, drawModel: DrawModel) {
        guard key != self.key else { return }
        let size = LightUniforms.shadowSize, contactSize = LightUniforms.contactSize
        if shadow.width != size {
            guard let shadow = pipelines.texture(RenderPipelines.depthFormat, width: size, height: size),
                  let contact = pipelines.texture(RenderPipelines.contactFormat, width: contactSize, height: contactSize) else { return }
            (self.shadow, self.contact) = (shadow, contact)
            contactSpare = pipelines.texture(RenderPipelines.contactFormat, width: contactSize, height: contactSize)
            contactDepth = pipelines.texture(RenderPipelines.depthFormat, width: contactSize, height: contactSize, usage: .renderTarget)
        }
        guard let contactSpare, let contactDepth else { return }
        self.key = key

        if let encoder = commands.encoder(depth: shadow, storesDepth: true) {
            encoder.setDepthStencilState(pipelines.depthWrite)
            encoder.setDepthClipMode(.clamp)
            var matrix = key.light.shadowMatrix
            encoder.setVertexBytes(&matrix, length: MemoryLayout<simd_float4x4>.stride, index: 1)
            drawModel(encoder, pipelines.shadow, pipelines.shadowCutouts)
            encoder.endEncoding()
        }
        if let encoder = commands.encoder(contact, depth: contactDepth) {
            encoder.setDepthStencilState(pipelines.depthWrite)
            encoder.setDepthClipMode(.clamp)
            var matrix = key.light.contactMatrix(depth: max(height, 0.1) * 1.01)
            var ground = SIMD2(key.light.contact.y, min(max(height * 0.5, 0.35), 1.5))
            encoder.setVertexBytes(&matrix, length: MemoryLayout<simd_float4x4>.stride, index: 1)
            encoder.setFragmentBytes(&ground, length: MemoryLayout<SIMD2<Float>>.stride, index: 0)
            drawModel(encoder, pipelines.contact, pipelines.contact)
            encoder.endEncoding()
        }
        for (source, target, step) in [(contact, contactSpare, SIMD4<Float>(1, 0, 0, 0)), (contactSpare, contact, SIMD4<Float>(0, 1, 0, 0))] {
            guard let encoder = commands.encoder(target) else { continue }
            var step = step
            encoder.setRenderPipelineState(pipelines.blur)
            encoder.setFragmentBytes(&step, length: MemoryLayout<SIMD4<Float>>.stride, index: 0)
            encoder.setFragmentTexture(source, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            encoder.endEncoding()
        }
    }
}

/// How open every visible place is and how much sun it gets, for one view. The map can be smaller than the image it is for.
final class OcclusionMap {
    private struct Key: Equatable {
        var solid: SolidKey
        var camera: OrbitCamera
        var window: SceneWindow
        var width: Int
        var height: Int
        var showsGround: Bool
    }

    private let pipelines: RenderPipelines
    private(set) var openness: MTLTexture
    private(set) var depth: MTLTexture
    private(set) var normals: MTLTexture
    private var rough: MTLTexture
    private var key: Key?

    init?(_ pipelines: RenderPipelines) {
        self.pipelines = pipelines
        guard let textures = Self.textures(pipelines, width: 1, height: 1) else { return nil }
        (openness, rough, depth, normals) = textures
    }

    private static func textures(_ pipelines: RenderPipelines, width: Int, height: Int) -> (MTLTexture, MTLTexture, MTLTexture, MTLTexture)? {
        guard let openness = pipelines.texture(RenderPipelines.occlusionFormat, width: width, height: height),
              let rough = pipelines.texture(RenderPipelines.occlusionFormat, width: width, height: height),
              let depth = pipelines.texture(RenderPipelines.depthFormat, width: width, height: height),
              let normals = pipelines.texture(RenderPipelines.normalFormat, width: width, height: height) else { return nil }
        return (openness, rough, depth, normals)
    }

    /// Gives back the memory that a very large picture needed.
    func shrink() {
        guard openness.width * openness.height > 4_000_000, let textures = Self.textures(pipelines, width: 1, height: 1) else { return }
        (openness, rough, depth, normals) = textures
        key = nil
    }

    func update(
        for solid: SolidKey, camera: OrbitCamera, window: SceneWindow, uniforms: inout SceneUniforms, shadow: MTLTexture, showsGround: Bool,
        commands: MTLCommandBuffer, drawModel: DrawModel
    ) {
        let width = Int(uniforms.viewport.x), height = Int(uniforms.viewport.y)
        let key = Key(solid: solid, camera: camera, window: window, width: width, height: height, showsGround: showsGround)
        guard key != self.key else { return }
        if openness.width != width || openness.height != height {
            guard let textures = Self.textures(pipelines, width: width, height: height) else { return }
            (openness, rough, depth, normals) = textures
        }
        self.key = key

        var view = uniforms.view, light = uniforms.light
        if let encoder = commands.encoder(normals, depth: depth, storesDepth: true) {
            encoder.setDepthStencilState(pipelines.depthWrite)
            encoder.setFrontFacing(.counterClockwise)
            encoder.setVertexBytes(&uniforms.viewProjection, length: MemoryLayout<simd_float4x4>.stride, index: 1)
            drawModel(encoder, pipelines.surface, pipelines.surfaceCutouts)
            if showsGround {
                encoder.setRenderPipelineState(pipelines.groundSurface)
                encoder.setVertexBytes(&uniforms, length: MemoryLayout<SceneUniforms>.stride, index: 1)
                encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6)
            }
            encoder.endEncoding()
        }
        if let encoder = commands.encoder(rough) {
            encoder.setRenderPipelineState(pipelines.occlusion)
            encoder.setFragmentBytes(&view, length: MemoryLayout<ViewUniforms>.stride, index: 0)
            encoder.setFragmentBytes(&light, length: MemoryLayout<LightUniforms>.stride, index: 1)
            encoder.setFragmentTextures([depth, normals, shadow], range: 0..<3)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            encoder.endEncoding()
        }
        if let encoder = commands.encoder(openness) {
            encoder.setRenderPipelineState(pipelines.smooth)
            encoder.setFragmentBytes(&view, length: MemoryLayout<ViewUniforms>.stride, index: 0)
            encoder.setFragmentTextures([rough, depth, normals], range: 0..<3)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            encoder.endEncoding()
        }
    }
}

private extension MTLCommandBuffer {
    /// Begins a pass that starts out empty.
    func encoder(_ color: MTLTexture? = nil, depth: MTLTexture? = nil, storesDepth: Bool = false) -> MTLRenderCommandEncoder? {
        let pass = MTLRenderPassDescriptor()
        if let color {
            pass.colorAttachments[0].texture = color
            pass.colorAttachments[0].loadAction = .clear
            pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
            pass.colorAttachments[0].storeAction = .store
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
