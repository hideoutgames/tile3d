import Metal
import simd

/// The layout that `Lights.metal` reads.
nonisolated struct RenderLightUniforms: Equatable {
    var place: SIMD4<Float>
    var power: SIMD4<Float>
    var facing: SIMD4<Float>
    var depth: SIMD4<Float>

    /// Light that is weaker than this next to a bright one cannot be seen, so it ends there.
    private static let weakest: Float = 0.008
    static let near: Float = 0.03

    /// `number` is the one of its shadow map, or below zero without any. `farthest` is how far away the last thing is that it could shine on.
    init(_ light: RenderLight, level: Float = 1, number: Int, farthest: Float) {
        let color = SIMD3(Float(light.color.r), Float(light.color.g), Float(light.color.b)) / 255
        let linear = SIMD3(pow(color.x, 2.2), pow(color.y, 2.2), pow(color.z, 2.2)), squared = light.reach * light.reach
        place = SIMD4(light.place, light.radius)
        power = SIMD4(linear * squared * level, Self.weakest / squared)
        let edge = light.cone.map { cos($0 / 360 * .pi) } ?? -2, inside = light.cone.map { cos($0 / 360 * .pi * 0.75) } ?? -1
        facing = SIMD4(light.direction, edge)
        let far = max(min(farthest, light.reach / Self.weakest.squareRoot()), Self.near * 4), scale = far / (far - Self.near)
        depth = SIMD4(scale, -Self.near * scale, max(inside - edge, 0.001), Float(number))
    }

    /// Looks from the light along one of the six axes, in the order of a cube.
    func matrix(face: Int) -> simd_float4x4 {
        let (right, up, ahead) = Self.faces[face], from = place.xyz
        return simd_float4x4(rows: [
            SIMD4(right, -dot(right, from)), SIMD4(up, -dot(up, from)), SIMD4(ahead * depth.x, -dot(ahead, from) * depth.x + depth.y), SIMD4(ahead, -dot(ahead, from))
        ])
    }

    /// Whether the cone reaches into one of the six views, and into what lies next to it.
    func reaches(face: Int) -> Bool {
        guard facing.w > -1 else { return true }
        return acos(min(max(dot(facing.xyz, Self.faces[face].ahead), -1), 1)) < acos(facing.w) + 1.3
    }

    private static let faces: [(right: SIMD3<Float>, up: SIMD3<Float>, ahead: SIMD3<Float>)] = [
        (-.forward, .up, .right), (.forward, .up, -.right), (.right, -.forward, .up), (.right, .forward, -.up), (.right, .up, .forward), (-.right, .up, -.forward)
    ]
}

/// What every light in the scene sees around itself. Drawn again only when something has moved or changed.
final class LightShadows {
    /// More lights than these have no shadows. The strongest ones keep theirs.
    static let most = 8

    /// The map of one light, and what it was drawn for.
    private struct Cube {
        var light: RenderLightUniforms
        var map: MTLTexture
    }

    private let pipelines: RenderPipelines
    private var solid: SolidKey?
    private var cubes: [Cube] = []
    /// Changes whenever a map is drawn again.
    private(set) var revision = Revision()

    init(_ pipelines: RenderPipelines) { self.pipelines = pipelines }

    /// What a light sees. One without a shadow gets any of them.
    func map(of light: RenderLightUniforms) -> MTLTexture? { cubes.isEmpty ? nil : cubes[min(max(Int(light.depth.w), 0), cubes.count - 1)].map }

    /// Gives back the memory when no light is there anymore.
    func forget() { (solid, cubes) = (nil, []) }

    /// The lights of a frame, the strongest first.
    static func uniforms(_ lights: [RenderLight], at levels: LightLevels = .full, around bounds: Bounds) -> [RenderLightUniforms] {
        lights.sorted { $0.reach > $1.reach }.enumerated().map { number, light in
            RenderLightUniforms(light, level: levels[light.motion], number: number < most ? number : -1, farthest: bounds.corners.reduce(0) { max($0, simd_distance($1, light.place)) } + 1)
        }
    }

    /// Maps that already have more detail stay, because a picture and the canvas around it share them.
    func update(_ lights: [RenderLightUniforms], for key: SolidKey, isPicture: Bool, commands: MTLCommandBuffer, drawModel: DrawModel) {
        let shading = lights.filter { $0.depth.w >= 0 }, size = isPicture && shading.count <= 4 ? 1024 : 512
        // The sun may follow the camera, which makes no difference here.
        var solid = key
        solid.light = SceneLight()
        let isSame = solid == self.solid
        self.solid = solid
        if cubes.count > shading.count { cubes.removeLast(cubes.count - shading.count) }
        for (number, light) in shading.enumerated() {
            let old = number < cubes.count ? cubes[number] : nil
            if isSame, let old, old.light.place == light.place, old.light.facing == light.facing, old.light.depth == light.depth, old.map.width >= size { continue }
            guard let map = old.map(\.map).flatMap({ $0.width >= size ? $0 : nil }) ?? cube(size) else { return }
            draw(light, into: map, commands: commands, drawModel: drawModel)
            if number < cubes.count { cubes[number] = Cube(light: light, map: map) } else { cubes.append(Cube(light: light, map: map)) }
            revision = Revision()
        }
    }

    private func cube(_ size: Int) -> MTLTexture? {
        let descriptor = MTLTextureDescriptor.textureCubeDescriptor(pixelFormat: RenderPipelines.depthFormat, size: size, mipmapped: false)
        (descriptor.usage, descriptor.storageMode) = ([.renderTarget, .shaderRead], .private)
        return pipelines.device.makeTexture(descriptor: descriptor)
    }

    private func draw(_ light: RenderLightUniforms, into map: MTLTexture, commands: MTLCommandBuffer, drawModel: DrawModel) {
        for face in 0..<6 {
            let pass = MTLRenderPassDescriptor()
            (pass.depthAttachment.texture, pass.depthAttachment.slice) = (map, face)
            (pass.depthAttachment.loadAction, pass.depthAttachment.storeAction, pass.depthAttachment.clearDepth) = (.clear, .store, 1)
            guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return }
            if light.reaches(face: face) {
                var matrix = light.matrix(face: face)
                encoder.setDepthStencilState(pipelines.depthWrite)
                encoder.setVertexBytes(&matrix, length: MemoryLayout<simd_float4x4>.stride, index: 1)
                drawModel(encoder, pipelines.shadow, pipelines.shadowCutouts)
            }
            encoder.endEncoding()
        }
    }
}

/// Everything on the graphics chip that lights need and that never changes.
nonisolated struct LightPipelines: Sendable {
    /// For an image that moves, and for one that stays.
    let lights, fineLights: MTLRenderPipelineState

    init(_ device: MTLDevice, _ library: MTLLibrary) throws {
        func pipeline(isFine: Bool) throws -> MTLRenderPipelineState {
            var isFine = isFine
            let constants = MTLFunctionConstantValues(), descriptor = MTLRenderPipelineDescriptor()
            constants.setConstantValue(&isFine, type: .bool, index: 0)
            descriptor.vertexFunction = library.makeFunction(name: "lightVertex")
            descriptor.fragmentFunction = try library.makeFunction(name: "lightFragment", constantValues: constants)
            let color = descriptor.colorAttachments[0]!
            (color.pixelFormat, color.isBlendingEnabled) = (GlowPipelines.format, true)
            (color.destinationRGBBlendFactor, color.destinationAlphaBlendFactor) = (.one, .one)
            return try device.makeRenderPipelineState(descriptor: descriptor)
        }
        (lights, fineLights) = (try pipeline(isFine: false), try pipeline(isFine: true))
    }
}
