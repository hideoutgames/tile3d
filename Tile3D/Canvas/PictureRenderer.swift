import Metal
import simd
import UIKit

/// What a finished picture has around the model.
nonisolated struct PictureStyle: Equatable, Sendable {
    enum Background: Equatable, Sendable {
        case clear
        case color(RGBA)
        /// From top to bottom.
        case gradient(RGBA, RGBA)
    }

    struct Outline: Equatable, Sendable {
        var color: RGBA
        /// A share of the longer side of the picture. Pictures with hard pixels round it to whole ones.
        var width: Float
    }

    var background = Background.clear
    var outline: Outline?
    /// One flat color per pixel without soft edges.
    var isPixelated = false
    /// Lets shadows end softly before they reach the edge, for pictures that are placed on top of something else.
    var fadesShadows = false
}

/// A picture that takes the place of the scene in a part of the canvas.
struct FramedPicture {
    /// In points.
    var area: CGRect
    var style: PictureStyle
    /// The size of a picture with hard pixels. Others have as many pixels as the screen.
    var pixelSize: (width: Int, height: Int)?
}

extension Renderer {
    /// Draws pictures that are not shown on screen.
    static let pictures = Renderer()

    /// Shadows look the same in every picture, whatever the interface looks like.
    private static let shadow = SIMD4<Float>(0.05, 0.07, 0.16, 1)
    private static let largestPiece = 4096
    private static let largestMap: Float = 3072

    // MARK: Pictures

    /// Draws a picture right away. Places with nothing in them stay transparent unless a background is given.
    func picture(of frame: SceneFrame, width: Int, height: Int, background: RGBA? = nil) -> PixelImage? {
        picture(of: frame, style: PictureStyle(background: background.map { .color($0) } ?? .clear), width: width, height: height)
    }

    private func picture(of frame: SceneFrame, style: PictureStyle, width: Int, height: Int) -> PixelImage? {
        guard let result = compose(frame, style, width: width, height: height) else { return nil }
        result.commands.waitUntilCompleted()
        return result.commands.status == .completed ? Self.image(from: result.texture) : nil
    }

    /// Draws a picture without holding up the interface. `scale` turns every pixel into a larger square.
    func texture(of frame: SceneFrame, style: PictureStyle, width: Int, height: Int, scale: Int = 1) async throws -> any MTLTexture {
        guard let result = compose(frame, style, width: width, height: height, scale: scale) else { throw CocoaError(.fileWriteUnknown) }
        await result.commands.completed()
        if let error = result.commands.error { throw error }
        return result.texture
    }

    /// Puts a picture together from its layers. Large ones are drawn piece by piece.
    ///
    /// `detail` is the number of samples per pixel and direction, on top of the ones that smooth every edge.
    func compose(
        _ frame: SceneFrame, _ style: PictureStyle, width: Int, height: Int, scale: Int = 1, detail: Int = 2, into target: (any MTLTexture)? = nil
    ) -> (texture: any MTLTexture, commands: any MTLCommandBuffer)? {
        let limit = 16384
        guard width > 0, height > 0, width * scale <= limit, height * scale <= limit, var commands = makeCommandBuffer(),
              let target = target ?? pipelines.texture(Self.colorFormat, width: width, height: height, storage: scale > 1 ? .private : .shared) else { return nil }
        let detail = style.isPixelated ? min(8, max(2, Self.largestPiece / max(width, height))) : detail
        let window = frame.window ?? SceneWindow(aspect: Float(width) / Float(height)), size = CGSize(width: width, height: height)
        var frame = frame
        frame.window = window
        let mapScale = min(style.isPixelated ? 4 : 1, Self.largestMap / Float(max(width, height)))
        guard let scene = prepare(frame, width: width, height: height, mapScale: mapScale, mapMargin: 0.15, isPicture: true, commands: commands) else { return nil }
        let tones: Float = style.isPixelated ? 6 : 0

        var distances: MTLTexture?, outline: OutlineUniforms?
        if let wanted = style.outline {
            var uniforms = OutlineUniforms(color: wanted.color.vector, size: SIMD2(Float(width), Float(height)), width: 0)
            if style.isPixelated {
                uniforms.width = max((wanted.width * Float(max(width, height))).rounded(), 1)
            } else if let map = distanceMap(scene, share: wanted.width, width: width, height: height, commands: commands) {
                (distances, uniforms.width) = map
            }
            outline = uniforms
        }

        let side = Self.largestPiece / detail
        let columns = (width + side - 1) / side, rows = (height + side - 1) / side
        if layerTarget?.width != min(width, side) * detail || layerTarget?.height != min(height, side) * detail {
            layerTarget = ModelLayerTarget(pipelines, width: min(width, side) * detail, height: min(height, side) * detail)
        }
        guard let layer = layerTarget else { return nil }
        for index in 0..<columns * rows {
            if index > 0 {
                // Short jobs let the canvas draw in between.
                commands.commit()
                guard let next = makeCommandBuffer() else { return nil }
                commands = next
            }
            let left = index % columns * side, top = index / columns * side
            let piece = MTLScissorRect(x: left, y: top, width: min(side, width - left), height: min(side, height - top))
            let area = CGRect(x: left, y: top, width: layer.width / detail, height: layer.height / detail)
            guard let encoder = commands.makeRenderCommandEncoder(descriptor: layer.pass) else { return nil }
            encode(scene, window: window.part(area, in: size), width: layer.width, height: layer.height, lineScale: Float(detail), tones: tones, isPicture: true, into: encoder)
            encoder.endEncoding()

            var model = layer.resolved
            var pieceUniforms = PieceUniforms(origin: SIMD2(Float(left), Float(top)), detail: Int32(detail))
            if style.isPixelated {
                guard let pixels = pipelines.texture(Self.colorFormat, width: width, height: height),
                      let encoder = commands.makeRenderCommandEncoder(descriptor: pass(pixels)) else { return nil }
                encoder.setRenderPipelineState(pipelines.pixel)
                encoder.setFragmentBytes(&pieceUniforms, length: MemoryLayout<PieceUniforms>.stride, index: 0)
                drawFullscreen(model, on: encoder)
                encoder.endEncoding()
                model = pixels
            }

            guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass(target, clears: index == 0)) else { return nil }
            encoder.setScissorRect(piece)
            drawBackground(style, height: height, on: encoder)
            if scene.showsGround {
                encoder.setRenderPipelineState(pipelines.pictureGround)
                bindGround(scene, tone: Self.shadow, fade: style.fadesShadows ? 0.07 : 0, tones: tones, width: width, height: height, on: encoder)
                encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6)
            }
            if var outline {
                encoder.setRenderPipelineState(style.isPixelated ? pipelines.pixelOutline : pipelines.outline)
                encoder.setFragmentBytes(&outline, length: MemoryLayout<OutlineUniforms>.stride, index: 0)
                drawFullscreen(distances ?? model, on: encoder)
            }
            if style.isPixelated {
                copy(model, to: SIMD4(0, 0, Float(width), Float(height)), pipelines.copy, on: encoder)
            } else {
                encoder.setRenderPipelineState(pipelines.piece)
                encoder.setFragmentBytes(&pieceUniforms, length: MemoryLayout<PieceUniforms>.stride, index: 0)
                drawFullscreen(model, on: encoder)
            }
            encoder.endEncoding()
        }

        var result = target
        if scale > 1 {
            guard let large = pipelines.texture(Self.colorFormat, width: width * scale, height: height * scale, storage: .shared),
                  let encoder = commands.makeRenderCommandEncoder(descriptor: pass(large)) else { return nil }
            copy(target, to: SIMD4(0, 0, Float(width * scale), Float(height * scale)), pipelines.copy, on: encoder)
            encoder.endEncoding()
            result = large
        }
        commands.commit()
        if layer.width * layer.height > 4_000_000 { layerTarget = nil }
        pictureOcclusion.shrink()
        return (result, commands)
    }

    /// Measures how far every place is from the model, and says how wide an outline is on this map.
    private func distanceMap(_ scene: Scene, share: Float, width: Int, height: Int, commands: MTLCommandBuffer) -> (MTLTexture, Float)? {
        let shrink = min(1, 2048 / Float(max(width, height)))
        let mapWidth = max(Int(Float(width) * shrink), 1), mapHeight = max(Int(Float(height) * shrink), 1)
        let reach = share * Float(max(mapWidth, mapHeight))
        guard let layer = ModelLayerTarget(pipelines, width: mapWidth, height: mapHeight),
              let encoder = commands.makeRenderCommandEncoder(descriptor: layer.pass),
              let rows = pipelines.texture(RenderPipelines.distanceFormat, width: mapWidth, height: mapHeight),
              let distances = pipelines.texture(RenderPipelines.distanceFormat, width: mapWidth, height: mapHeight) else { return nil }
        encode(scene, width: mapWidth, height: mapHeight, lineScale: 1, isPicture: true, into: encoder)
        encoder.endEncoding()
        for (pipeline, source, target) in [(pipelines.rowDistance, layer.resolved, rows), (pipelines.columnDistance, rows, distances)] {
            guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass(target)) else { return nil }
            var steps = Int32(reach.rounded(.up)) + 2
            encoder.setRenderPipelineState(pipeline)
            encoder.setFragmentBytes(&steps, length: MemoryLayout<Int32>.stride, index: 0)
            drawFullscreen(source, on: encoder)
            encoder.endEncoding()
        }
        return (distances, reach)
    }

    private func drawBackground(_ style: PictureStyle, height: Int, on encoder: MTLRenderCommandEncoder) {
        var gradient: GradientUniforms
        switch style.background {
        case .clear: return
        case .color(let color): gradient = GradientUniforms(top: color.vector, bottom: color.vector, height: Float(height), tones: 0)
        case .gradient(let top, let bottom):
            gradient = GradientUniforms(top: top.vector, bottom: bottom.vector, height: Float(height), tones: style.isPixelated ? 9 : 0)
        }
        encoder.setRenderPipelineState(pipelines.pictureGradient)
        encoder.setFragmentBytes(&gradient, length: MemoryLayout<GradientUniforms>.stride, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
    }

    /// Enlarges a picture into an area without blurring it.
    private func copy(_ picture: MTLTexture, to area: SIMD4<Float>, _ pipeline: MTLRenderPipelineState, on encoder: MTLRenderCommandEncoder) {
        var area = area
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentBytes(&area, length: MemoryLayout<SIMD4<Float>>.stride, index: 0)
        drawFullscreen(picture, on: encoder)
    }

    private func drawFullscreen(_ texture: MTLTexture, on encoder: MTLRenderCommandEncoder) {
        encoder.setFragmentTexture(texture, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
    }

    private func pass(_ target: MTLTexture, clears: Bool = true) -> MTLRenderPassDescriptor {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = clears ? .clear : .load
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.colorAttachments[0].storeAction = .store
        return pass
    }

    // MARK: On the canvas

    /// Shows a finished picture on the canvas, with a pattern behind the places that stay empty.
    func drawPicture(_ picture: MTLTexture, _ framed: FramedPicture, scale: Float, colors: CanvasColors, on encoder: MTLRenderCommandEncoder) {
        var area = SIMD4<Float>(Float(framed.area.minX), Float(framed.area.minY), Float(framed.area.width), Float(framed.area.height)) * scale
        area = area.rounded(.toNearestOrAwayFromZero)
        encoder.setScissorRect(MTLScissorRect(x: Int(area.x), y: Int(area.y), width: Int(area.z), height: Int(area.w)))
        encoder.setDepthStencilState(pipelines.depthOff)
        var cells = [colors.background, simd_mix(colors.background, colors.sky, SIMD4(repeating: 0.6))]
        var pattern = SIMD4<Float>(area.x, area.y, 12 * scale, 0)
        encoder.setRenderPipelineState(pipelines.canvasChecker)
        encoder.setFragmentBytes(&cells, length: MemoryLayout<SIMD4<Float>>.stride * 2, index: 0)
        encoder.setFragmentBytes(&pattern, length: MemoryLayout<SIMD4<Float>>.stride, index: 1)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        copy(picture, to: area, pipelines.canvasCopy, on: encoder)
    }

    // MARK: Reading

    @concurrent nonisolated static func pngData(from texture: sending any MTLTexture) async -> Data { image(from: texture).pngData }

    nonisolated static func image(from texture: any MTLTexture) -> PixelImage {
        let width = texture.width, height = texture.height
        let pixels = [RGBA](unsafeUninitializedCapacity: width * height) { buffer, count in
            texture.getBytes(buffer.baseAddress!, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
            count = width * height
            // Metal gives blue first, and colors that are already multiplied with their alpha.
            for index in 0..<count {
                let p = buffer[index], alpha = Int(p.a)
                if alpha == 255 {
                    buffer[index] = RGBA(r: p.b, g: p.g, b: p.r, a: 255)
                } else if alpha == 0 {
                    buffer[index] = .clear
                } else {
                    func straight(_ value: UInt8) -> UInt8 { UInt8(min(255, (Int(value) * 255 + alpha / 2) / alpha)) }
                    buffer[index] = RGBA(r: straight(p.b), g: straight(p.g), b: straight(p.r), a: p.a)
                }
            }
        }
        return PixelImage(width: width, height: height, pixels: pixels)
    }

    // MARK: Thumbnails

    /// A small picture of a whole project, or of its first sheet when there is no model yet.
    static func thumbnail(of project: Project, size: Int = 512) -> PixelImage? {
        guard project.bounds != nil else { return project.sheets.first.map(\.composite) }
        var camera = OrbitCamera()
        let square = CGSize(width: size, height: size), margin = CGFloat(size) * 0.09
        camera.fit(project.outerPoints([{ _ in .rest }]), into: CGRect(origin: .zero, size: square).insetBy(dx: margin, dy: margin), of: square)
        let frame = SceneFrame(project: project, camera: camera, plane: WorkPlane(), colors: CanvasColors(.current))
        return pictures?.picture(of: frame, style: PictureStyle(fadesShadows: true), width: size, height: size)
    }
}

/// Textures that hold the model alone. The multisampled ones only live on the graphics chip, so large pictures need little memory.
struct ModelLayerTarget {
    let width: Int
    let height: Int
    let resolved: MTLTexture
    let pass = MTLRenderPassDescriptor()

    init?(_ pipelines: RenderPipelines, width: Int, height: Int) {
        guard let color = pipelines.texture(RenderPipelines.colorFormat, width: width, height: height, usage: .renderTarget, storage: .memoryless, samples: RenderPipelines.sampleCount),
              let depth = pipelines.texture(RenderPipelines.depthFormat, width: width, height: height, usage: .renderTarget, storage: .memoryless, samples: RenderPipelines.sampleCount),
              let resolved = pipelines.texture(RenderPipelines.colorFormat, width: width, height: height) else { return nil }
        (self.width, self.height, self.resolved) = (width, height, resolved)
        pass.colorAttachments[0].texture = color
        pass.colorAttachments[0].resolveTexture = resolved
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.colorAttachments[0].storeAction = .multisampleResolve
        pass.depthAttachment.texture = depth
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.clearDepth = 1
        pass.depthAttachment.storeAction = .dontCare
    }
}

private nonisolated struct PieceUniforms {
    var origin: SIMD2<Float>
    var detail: Int32
}

private nonisolated struct OutlineUniforms {
    var color: SIMD4<Float>
    var size: SIMD2<Float>
    var width: Float
}

private nonisolated struct GradientUniforms {
    var top: SIMD4<Float>
    var bottom: SIMD4<Float>
    var height: Float
    var tones: Float
}

nonisolated extension RGBA {
    var vector: SIMD4<Float> { SIMD4(Float(r), Float(g), Float(b), Float(a)) / 255 }
}
