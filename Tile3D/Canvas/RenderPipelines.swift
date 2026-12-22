import Metal

/// Everything on the graphics chip that never changes. All canvases share it.
final class RenderPipelines {
    static let shared = RenderPipelines()

    static let sampleCount = 4
    static let colorFormat = MTLPixelFormat.bgra8Unorm
    static let depthFormat = MTLPixelFormat.depth32Float
    static let normalFormat = MTLPixelFormat.rgb10a2Unorm
    static let occlusionFormat = MTLPixelFormat.rg8Unorm
    static let contactFormat = MTLPixelFormat.r8Unorm
    static let distanceFormat = MTLPixelFormat.rgba16Float

    let device: MTLDevice

    // Tiles with holes take longer to draw, so those without any have their own.
    let tiles, cutouts, glass, ghost: MTLRenderPipelineState
    let backdrop, ground, grid: MTLRenderPipelineState
    let triangles, lines, points: MTLRenderPipelineState
    let surface, surfaceCutouts, groundSurface, shadow, shadowCutouts, contact: MTLRenderPipelineState
    let occlusion, smooth, blur: MTLRenderPipelineState

    // Pictures are put together from finished layers, so these need no depth.
    let pictureGradient, pictureGround, piece, pixel, rowDistance, columnDistance, outline, pixelOutline, copy: MTLRenderPipelineState
    let canvasCopy, canvasChecker: MTLRenderPipelineState

    let depthWrite, depthRead, depthOff: MTLDepthStencilState

    private init?() {
        guard let device = MTLCreateSystemDefaultDevice(), let library = device.makeDefaultLibrary() else { return nil }
        self.device = device

        func pipeline(
            _ vertex: String, _ fragment: String?, color format: MTLPixelFormat? = RenderPipelines.colorFormat,
            samples: Int = RenderPipelines.sampleCount, hasDepth: Bool = true, blends: Bool = true, writesColor: Bool = true
        ) throws -> MTLRenderPipelineState {
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = library.makeFunction(name: vertex)
            descriptor.fragmentFunction = fragment.flatMap(library.makeFunction)
            descriptor.rasterSampleCount = samples
            if hasDepth { descriptor.depthAttachmentPixelFormat = RenderPipelines.depthFormat }
            if let format {
                let color = descriptor.colorAttachments[0]!
                color.pixelFormat = format
                // Every color is already multiplied with its alpha.
                color.isBlendingEnabled = blends
                color.sourceRGBBlendFactor = .one
                color.destinationRGBBlendFactor = .oneMinusSourceAlpha
                color.sourceAlphaBlendFactor = .one
                color.destinationAlphaBlendFactor = .oneMinusSourceAlpha
                if !writesColor { color.writeMask = [] }
            }
            return try device.makeRenderPipelineState(descriptor: descriptor)
        }
        func depth(_ compare: MTLCompareFunction, write: Bool) -> MTLDepthStencilState {
            let descriptor = MTLDepthStencilDescriptor()
            descriptor.depthCompareFunction = compare
            descriptor.isDepthWriteEnabled = write
            return device.makeDepthStencilState(descriptor: descriptor)!
        }
        do {
            tiles = try pipeline("meshVertex", "tileFragment")
            cutouts = try pipeline("meshVertex", "cutoutFragment")
            glass = try pipeline("meshVertex", "glassFragment")
            ghost = try pipeline("meshVertex", "depthFragment", writesColor: false)
            backdrop = try pipeline("fullscreenVertex", "backdropFragment")
            ground = try pipeline("groundVertex", "groundFragment")
            grid = try pipeline("gridVertex", "gridFragment")
            triangles = try pipeline("solidVertex", "solidFragment")
            lines = try pipeline("lineVertex", "lineFragment")
            points = try pipeline("pointVertex", "pointFragment")
            surface = try pipeline("mapVertex", "surfaceFragment", color: Self.normalFormat, samples: 1, blends: false)
            surfaceCutouts = try pipeline("mapVertex", "surfaceCutoutFragment", color: Self.normalFormat, samples: 1, blends: false)
            groundSurface = try pipeline("groundVertex", "groundSurfaceFragment", color: Self.normalFormat, samples: 1, blends: false)
            shadow = try pipeline("mapVertex", nil, color: nil, samples: 1)
            shadowCutouts = try pipeline("mapVertex", "shadowCutoutFragment", color: nil, samples: 1)
            contact = try pipeline("mapVertex", "contactFragment", color: Self.contactFormat, samples: 1, blends: false)
            occlusion = try pipeline("fullscreenVertex", "occlusionFragment", color: Self.occlusionFormat, samples: 1, hasDepth: false, blends: false)
            smooth = try pipeline("fullscreenVertex", "smoothFragment", color: Self.occlusionFormat, samples: 1, hasDepth: false, blends: false)
            blur = try pipeline("fullscreenVertex", "blurFragment", color: Self.contactFormat, samples: 1, hasDepth: false, blends: false)

            func layer(_ fragment: String, vertex: String = "fullscreenVertex", _ format: MTLPixelFormat = RenderPipelines.colorFormat) throws -> MTLRenderPipelineState {
                try pipeline(vertex, fragment, color: format, samples: 1, hasDepth: false, blends: format == RenderPipelines.colorFormat)
            }
            pictureGradient = try layer("gradientFragment")
            pictureGround = try layer("groundFragment", vertex: "groundVertex")
            piece = try layer("pieceFragment")
            pixel = try layer("pixelFragment")
            rowDistance = try layer("rowDistanceFragment", Self.distanceFormat)
            columnDistance = try layer("columnDistanceFragment", Self.distanceFormat)
            outline = try layer("outlineFragment")
            pixelOutline = try layer("pixelOutlineFragment")
            copy = try layer("copyFragment")
            canvasCopy = try pipeline("fullscreenVertex", "copyFragment")
            canvasChecker = try pipeline("fullscreenVertex", "checkerFragment")
        } catch {
            assertionFailure("Pipelines failed to build: \(error)")
            return nil
        }
        depthWrite = depth(.lessEqual, write: true)
        depthRead = depth(.lessEqual, write: false)
        depthOff = depth(.always, write: false)
    }

    func texture(_ format: MTLPixelFormat, width: Int, height: Int, usage: MTLTextureUsage = [.renderTarget, .shaderRead],
                 storage: MTLStorageMode = .private, samples: Int = 1) -> MTLTexture? {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: width, height: height, mipmapped: false)
        descriptor.usage = usage
        descriptor.storageMode = storage
        if samples > 1 {
            descriptor.textureType = .type2DMultisample
            descriptor.sampleCount = samples
        }
        return device.makeTexture(descriptor: descriptor)
    }

    func buffer<Element>(_ elements: [Element]) -> MTLBuffer? {
        guard !elements.isEmpty else { return nil }
        return elements.withUnsafeBytes { device.makeBuffer(bytes: $0.baseAddress!, length: $0.count) }
    }
}
