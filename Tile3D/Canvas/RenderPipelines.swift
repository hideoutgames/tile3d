import Metal

/// Everything on the graphics chip that never changes. All canvases share it.
nonisolated final class RenderPipelines: Sendable {
    static let shared = RenderPipelines()

    /// Making them takes a while, above all after an update of the app. In the background, nobody has to wait for that.
    @concurrent static func prepare() async { _ = (shared, CanvasDigits.shared) }

    static let sampleCount = 4
    static let colorFormat = MTLPixelFormat.bgra8Unorm
    static let depthFormat = MTLPixelFormat.depth32Float
    static let sheetFormat = MTLPixelFormat.rgba8Unorm
    /// The two parts of `Surface` in `Scene.h`.
    static let distanceFormat = MTLPixelFormat.r32Float
    static let facingFormat = MTLPixelFormat.rg32Uint
    static let roughFormat = MTLPixelFormat.rg32Uint
    static let occlusionFormat = MTLPixelFormat.rgba8Unorm
    static let contactFormat = MTLPixelFormat.r8Unorm
    static let outlineFormat = MTLPixelFormat.rgba16Float

    let device: MTLDevice

    // Tiles without holes hide what is behind them before it costs anything, as long as they do not blend.
    let tiles, cutouts, fadedTiles, fadedCutouts, glass, ghost: MTLRenderPipelineState
    let setting, ground, grid, reference: MTLRenderPipelineState
    let triangles, lines, points, digits: MTLRenderPipelineState
    let surface, surfaceCutouts, groundSurface, shadow, shadowCutouts, contact, contactCutouts: MTLRenderPipelineState
    let low, copies, occlusion, fineOcclusion, smooth, blur: MTLRenderPipelineState
    let shrink: MTLRenderPipelineState

    // Pictures are put together from finished layers, so these need no depth.
    let pictureGradient, pictureBackdrop, pictureGround, piece, pixel, rowDistance, columnDistance, outline, pixelOutline, copy: MTLRenderPipelineState
    let canvasCopy, canvasChecker, enlarge: MTLRenderPipelineState
    /// The sheet in the corner of a timelapse, in files and on the canvas.
    let card, canvasCard: MTLRenderPipelineState
    let glow: GlowPipelines
    let lights: LightPipelines
    let depth: DepthPipelines

    let depthWrite, depthRead, depthOff: MTLDepthStencilState

    private init?() {
        guard let device = MTLCreateSystemDefaultDevice(), let library = device.makeDefaultLibrary() else { return nil }
        self.device = device

        func pipeline(
            _ vertex: String, _ fragment: String?, color format: MTLPixelFormat? = RenderPipelines.colorFormat, second: MTLPixelFormat? = nil,
            samples: Int = RenderPipelines.sampleCount, hasDepth: Bool = true, blends: Bool = true, writesColor: Bool = true, isFine: Bool? = nil
        ) throws -> MTLRenderPipelineState {
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = library.makeFunction(name: vertex)
            if let fragment, var isFine {
                let constants = MTLFunctionConstantValues()
                constants.setConstantValue(&isFine, type: .bool, index: 0)
                descriptor.fragmentFunction = try library.makeFunction(name: fragment, constantValues: constants)
            } else {
                descriptor.fragmentFunction = fragment.flatMap(library.makeFunction)
            }
            descriptor.rasterSampleCount = samples
            if hasDepth { descriptor.depthAttachmentPixelFormat = RenderPipelines.depthFormat }
            if let second { descriptor.colorAttachments[1].pixelFormat = second }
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
            tiles = try pipeline("meshVertex", "tileFragment", blends: false)
            cutouts = try pipeline("meshVertex", "cutoutFragment", blends: false)
            fadedTiles = try pipeline("meshVertex", "tileFragment")
            fadedCutouts = try pipeline("meshVertex", "cutoutFragment")
            glass = try pipeline("meshVertex", "glassFragment")
            ghost = try pipeline("meshVertex", "depthFragment", writesColor: false)
            setting = try pipeline("fullscreenVertex", "settingFragment", blends: false)
            ground = try pipeline("groundVertex", "groundFragment")
            grid = try pipeline("gridVertex", "gridFragment")
            reference = try pipeline("referenceVertex", "referenceFragment")
            triangles = try pipeline("solidVertex", "solidFragment")
            lines = try pipeline("lineVertex", "lineFragment")
            points = try pipeline("pointVertex", "pointFragment")
            digits = try pipeline("digitVertex", "digitFragment")
            surface = try pipeline("surfaceVertex", "surfaceFragment", color: Self.distanceFormat, second: Self.facingFormat, samples: 1, blends: false)
            surfaceCutouts = try pipeline("cutoutVertex", "surfaceCutoutFragment", color: Self.distanceFormat, second: Self.facingFormat, samples: 1, blends: false)
            groundSurface = try pipeline("groundVertex", "groundSurfaceFragment", color: Self.distanceFormat, second: Self.facingFormat, samples: 1, blends: false)
            shadow = try pipeline("shadowVertex", nil, color: nil, samples: 1)
            shadowCutouts = try pipeline("cutoutVertex", "shadowCutoutFragment", color: nil, samples: 1)
            contact = try pipeline("surfaceVertex", "contactFragment", color: Self.contactFormat, samples: 1, blends: false)
            contactCutouts = try pipeline("cutoutVertex", "contactCutoutFragment", color: Self.contactFormat, samples: 1, blends: false)
            low = try pipeline("fullscreenVertex", "lowFragment", color: Self.distanceFormat, samples: 1, hasDepth: false, blends: false)
            copies = try pipeline("fullscreenVertex", "copiesFragment", color: Self.distanceFormat, samples: 1, hasDepth: false, blends: false)
            func occlusion(isFine: Bool) throws -> MTLRenderPipelineState {
                try pipeline("fullscreenVertex", "occlusionFragment", color: Self.roughFormat, samples: 1, hasDepth: false, blends: false, isFine: isFine)
            }
            (self.occlusion, fineOcclusion) = (try occlusion(isFine: false), try occlusion(isFine: true))
            smooth = try pipeline("fullscreenVertex", "smoothFragment", color: Self.occlusionFormat, samples: 1, hasDepth: false, blends: false)
            shrink = try pipeline("fullscreenVertex", "shrinkFragment", color: Self.sheetFormat, samples: 1, hasDepth: false, blends: false)
            blur = try pipeline("fullscreenVertex", "blurFragment", color: Self.contactFormat, samples: 1, hasDepth: false, blends: false)

            func layer(_ fragment: String, vertex: String = "fullscreenVertex", _ format: MTLPixelFormat = RenderPipelines.colorFormat) throws -> MTLRenderPipelineState {
                try pipeline(vertex, fragment, color: format, samples: 1, hasDepth: false, blends: format == RenderPipelines.colorFormat)
            }
            pictureGradient = try layer("gradientFragment")
            pictureBackdrop = try layer("backdropFragment")
            pictureGround = try layer("groundFragment", vertex: "groundVertex")
            piece = try layer("pieceFragment")
            pixel = try layer("pixelFragment")
            rowDistance = try layer("rowDistanceFragment", Self.outlineFormat)
            columnDistance = try layer("columnDistanceFragment", Self.outlineFormat)
            outline = try layer("outlineFragment")
            pixelOutline = try layer("pixelOutlineFragment")
            copy = try layer("copyFragment")
            canvasCopy = try pipeline("coverVertex", "copyFragment")
            canvasChecker = try pipeline("coverVertex", "checkerFragment")
            card = try layer("cardFragment")
            canvasCard = try pipeline("coverVertex", "cardFragment")
            enlarge = try pipeline("fullscreenVertex", "enlargeFragment", samples: 1, hasDepth: false, blends: false)
            glow = try GlowPipelines(device, library)
            self.lights = try LightPipelines(device, library)
            self.depth = try DepthPipelines(device, library)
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
}

/// Memory that the graphics chip reads. It is used again as soon as nothing that is still being drawn needs it.
final class FrameMemory {
    struct Place {
        var buffer: MTLBuffer
        var offset: Int
    }

    private struct Block {
        var buffer: MTLBuffer
        var used = 0
        /// What reads it, or nil while it is being filled.
        var reader: MTLCommandBuffer?

        var isFree: Bool { reader.map { $0.status == .completed || $0.status == .error } ?? false }
    }

    private static let smallest = 1 << 18
    private static let most = 16
    private let device: MTLDevice
    private var blocks: [Block] = []

    init(_ device: MTLDevice) { self.device = device }

    /// Keeps something that is only needed for one image.
    func store<Element>(_ elements: [Element]) -> Place? {
        guard !elements.isEmpty else { return nil }
        return elements.withUnsafeBytes { source in
            let place = place(length: source.count)
            place?.buffer.contents().advanced(by: place!.offset).copyMemory(from: source.baseAddress!, byteCount: source.count)
            return place
        }
    }

    private func place(length: Int) -> Place? {
        func start(_ block: Block) -> Int { (block.used + 255) & ~255 }
        var index = blocks.firstIndex { $0.reader == nil && start($0) + length <= $0.buffer.length }
        if index == nil {
            guard let buffer = buffer(length: max(length, Self.smallest)) else { return nil }
            blocks.append(Block(buffer: buffer))
            index = blocks.count - 1
        }
        let offset = start(blocks[index!])
        blocks[index!].used = offset + length
        return Place(buffer: blocks[index!].buffer, offset: offset)
    }

    /// A whole buffer for something that stays longer than one image. It may be a little larger. `retire` gives it back.
    func buffer(length: Int) -> MTLBuffer? {
        let free = blocks.indices.filter { blocks[$0].isFree && blocks[$0].buffer.length >= length && blocks[$0].buffer.length <= length * 2 }
        if let index = free.min(by: { blocks[$0].buffer.length < blocks[$1].buffer.length }) { return blocks.remove(at: index).buffer }
        if blocks.count >= Self.most { blocks.removeAll(where: \.isFree) }
        return device.makeBuffer(length: length + length / 8)
    }

    /// Takes a buffer back that is not needed anymore, except by what is already on its way.
    func retire(_ buffer: MTLBuffer) { blocks.append(Block(buffer: buffer, used: buffer.length)) }

    /// Keeps everything unchanged that these commands or earlier ones may read.
    func finish(with commands: MTLCommandBuffer) {
        for index in blocks.indices where blocks[index].reader == nil { blocks[index].reader = commands }
    }
}
