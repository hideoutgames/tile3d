import Metal
import simd
import UIKit

extension Renderer {
    /// Draws pictures that are not shown on screen.
    static let pictures = Renderer()

    func picture(of frame: SceneFrame, width: Int, height: Int, background: RGBA? = nil) -> PixelImage? {
        texture(of: frame, width: width, height: height, background: background).map(Self.image)
    }

    /// Draws a scene off screen. Places with nothing in them stay transparent unless a background is given.
    func texture(of frame: SceneFrame, width: Int, height: Int, background: RGBA? = nil) -> (any MTLTexture)? {
        let limit = 16384
        guard width > 0, height > 0, width <= limit, height <= limit, let commands = makeCommandBuffer() else { return nil }

        func texture(_ format: MTLPixelFormat, samples: Int, _ mode: MTLStorageMode) -> MTLTexture? {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: width, height: height, mipmapped: false)
            descriptor.usage = .renderTarget
            descriptor.storageMode = mode
            if samples > 1 {
                descriptor.textureType = .type2DMultisample
                descriptor.sampleCount = samples
            }
            return device.makeTexture(descriptor: descriptor)
        }
        // The multisampled textures only live on the graphics chip, so large pictures need little memory.
        guard let color = texture(Self.colorFormat, samples: Self.sampleCount, .memoryless),
              let depth = texture(Self.depthFormat, samples: Self.sampleCount, .memoryless),
              let resolved = texture(Self.colorFormat, samples: 1, .shared) else { return nil }

        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = color
        pass.colorAttachments[0].resolveTexture = resolved
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .multisampleResolve
        let fill = background ?? .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(
            red: Double(fill.r) / 255, green: Double(fill.g) / 255, blue: Double(fill.b) / 255, alpha: Double(fill.a) / 255)
        pass.depthAttachment.texture = depth
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.storeAction = .dontCare
        pass.depthAttachment.clearDepth = 1
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return nil }
        encode(frame, size: CGSize(width: width, height: height), scale: 2, into: encoder)
        encoder.endEncoding()
        commands.commit()
        commands.waitUntilCompleted()
        return commands.status == .completed ? resolved : nil
    }

    @concurrent nonisolated static func pngData(from texture: sending any MTLTexture) async -> Data { image(from: texture).pngData }

    private nonisolated static func image(from texture: any MTLTexture) -> PixelImage {
        let width = texture.width, height = texture.height
        var pixels = [RGBA](repeating: .clear, count: width * height)
        pixels.withUnsafeMutableBytes {
            texture.getBytes($0.baseAddress!, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        }
        // Metal gives blue first, and colors that are already multiplied with their alpha.
        for index in pixels.indices {
            let p = pixels[index]
            guard p.a > 0 else {
                pixels[index] = .clear
                continue
            }
            let alpha = Int(p.a)
            func straight(_ value: UInt8) -> UInt8 { alpha == 255 ? value : UInt8(min(255, (Int(value) * 255 + alpha / 2) / alpha)) }
            pixels[index] = RGBA(r: straight(p.b), g: straight(p.g), b: straight(p.r), a: p.a)
        }
        return PixelImage(width: width, height: height, pixels: pixels)
    }

    /// A small picture of a whole project, or of its first sheet when there is no model yet.
    static func thumbnail(of project: Project, size: Int = 512) -> PixelImage? {
        guard let bounds = project.bounds else { return project.sheets.first.map(\.composite) }
        var camera = OrbitCamera()
        camera.frame(bounds)
        camera.distance = max(simd_distance(bounds.min, bounds.max) / 2, 0.5) / sin(OrbitCamera.fieldOfView / 2) * 1.05
        let frame = SceneFrame(project: project, camera: camera, plane: WorkPlane(), colors: CanvasColors(.current))
        return pictures?.picture(of: frame, width: size, height: size)
    }
}
