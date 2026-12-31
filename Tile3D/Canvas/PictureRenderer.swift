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
        case picture(BackdropLayout)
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
    /// Every pixel is either there or not, so light in the air only shows where something is behind it.
    var hasHardEdges = false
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
    /// Blurring needs several more images of the same size.
    static let largestBlurredPiece = 3072
    private static let largestMap: Float = 3072

    // MARK: Pictures

    /// Draws a picture right away. Places with nothing in them stay transparent unless a background is given.
    func picture(of frame: SceneFrame, width: Int, height: Int, background: RGBA? = nil) -> PixelImage? {
        let style = PictureStyle(background: background.map { .color($0) } ?? .clear)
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
    /// `detail` is the number of samples per pixel and direction, on top of the ones that smooth every edge. A preview that moves blurs with
    /// fewer samples when it is not fine.
    func compose(
        _ frame: SceneFrame, _ style: PictureStyle, width: Int, height: Int, scale: Int = 1, detail: Int = 2, isFine: Bool = true, into target: (any MTLTexture)? = nil,
        largestBlurredPiece: Int = largestBlurredPiece
    ) -> (texture: any MTLTexture, commands: any MTLCommandBuffer)? {
        let limit = 16384, longSide = max(width, height)
        guard min(width, height) > 0, longSide * scale <= limit, var commands = makeCommandBuffer(),
              let target = target ?? pipelines.texture(Self.colorFormat, width: width, height: height, storage: scale > 1 ? .private : .shared) else { return nil }
        let detail = style.isPixelated ? min(8, max(2, Self.largestPiece / longSide)) : detail
        var frame = frame
        frame.window = frame.window ?? SceneWindow(aspect: Float(width) / Float(height))
        frame.fog = frame.depth?.sceneFog(frame.camera, over: style.background)
        let mapScale = min(style.isPixelated ? 4 : 1, Self.largestMap / Float(longSide))
        guard let scene = prepare(frame, width: width, height: height, mapScale: mapScale, mapMargin: 0.15, isPicture: true, isFine: isFine, commands: commands) else { return nil }
        var picture = Picture(scene: scene, style: style, target: target, detail: detail, lens: frame.camera.lens(frame.window!), largestBlurredPiece: largestBlurredPiece, hasOwnFog: frame.fog?.colors != nil && frame.depth?.fogColor != nil)
        // Hard pixels are never out of focus.
        if !style.isPixelated { picture.blur = frame.depth?.blurUniforms(frame.camera, longSide: longSide, ground: scene.ground, detail: detail, isFine: isFine) }
        picture.blur?.shine = scene.brightness * 5
        if let outline = style.outline { addOutline(outline, to: &picture, commands: commands) }

        let side = picture.side
        let columns = (width + side - 1) / side, rows = (height + side - 1) / side
        for index in 0..<columns * rows {
            if index > 0 {
                // Short jobs let the canvas draw in between.
                commands.commit()
                guard let next = makeCommandBuffer() else { return nil }
                commands = next
            }
            let left = index % columns * side, top = index / columns * side
            let piece = MTLScissorRect(x: left, y: top, width: min(side, width - left), height: min(side, height - top))
            guard draw(piece, of: picture, isFirst: index == 0, commands: commands) else { return nil }
        }

        var result = target
        if scale > 1 {
            guard let large = pipelines.texture(Self.colorFormat, width: width * scale, height: height * scale, storage: .shared),
                  let encoder = commands.makeRenderCommandEncoder(descriptor: pass(large)) else { return nil }
            copy(target, to: SIMD4(0, 0, Float(large.width), Float(large.height)), pipelines.copy, on: encoder)
            encoder.endEncoding()
            result = large
        }
        if let card = card(of: frame, commands: commands), let encoder = commands.makeRenderCommandEncoder(descriptor: pass(result, clears: false)) {
            draw(card, in: SIMD4(0, 0, Float(result.width), Float(result.height)), hasShadow: style.background != .clear, pipelines.card, on: encoder)
            encoder.endEncoding()
        }
        memory.finish(with: commands)
        commands.commit()
        if let layerTarget, layerTarget.width * layerTarget.height > 4_000_000 { self.layerTarget = nil }
        pictureOcclusion.shrink()
        return (result, commands)
    }

    /// Gives back what only blurred pictures need. A video keeps it from one image to the next.
    func forgetBlur() { blurTarget = nil }

    /// What all pieces of a picture have in common.
    private struct Picture {
        let scene: Scene
        let style: PictureStyle
        let target: MTLTexture
        let detail: Int
        let lens: SIMD4<Float>
        let largestBlurredPiece: Int
        /// Whether somebody chose a color for the fog, so that it shows in front of the background as well.
        let hasOwnFog: Bool
        var outline: OutlineUniforms?
        /// How far every place is from the model, for soft outlines.
        var distances: MTLTexture?
        /// Nil when everything is sharp.
        var blur: BlurUniforms?

        var size: CGSize { CGSize(width: target.width, height: target.height) }
        /// Pixel art gets by with a few tones of light.
        var tones: Float { style.isPixelated ? 6 : 0 }
        /// The longest side of a piece, without the margin that blur needs.
        var side: Int { blur.map { largestBlurredPiece / detail / BlurTarget.step * BlurTarget.step - $0.margin * 2 } ?? Renderer.largestPiece / detail }

        /// The part of the picture that is drawn for a piece. All of them are equally large, so that they can share a target.
        func area(of piece: MTLScissorRect) -> CGRect {
            let step = blur == nil ? 1 : BlurTarget.step, margin = blur?.margin ?? 0
            func length(_ whole: Int) -> Int { (min(whole, side) + margin * 2 + step - 1) / step * step }
            return CGRect(x: piece.x - margin, y: piece.y - margin, width: length(target.width), height: length(target.height))
        }
    }

    /// Draws the model for one piece, and everything that belongs behind it.
    private func draw(_ piece: MTLScissorRect, of picture: Picture, isFirst: Bool, commands: MTLCommandBuffer) -> Bool {
        let scene = picture.scene, style = picture.style, target = picture.target, detail = picture.detail
        let width = target.width, height = target.height, area = picture.area(of: piece)
        let layerWidth = Int(area.width) * detail, layerHeight = Int(area.height) * detail
        if layerTarget?.width != layerWidth || layerTarget?.height != layerHeight {
            layerTarget = ModelLayerTarget(pipelines, width: layerWidth, height: layerHeight)
        }
        guard let layer = layerTarget, let encoder = commands.makeRenderCommandEncoder(descriptor: layer.pass) else { return false }
        encode(scene, part: area, of: picture.size, width: layerWidth, height: layerHeight, tones: picture.tones, into: encoder)
        encoder.endEncoding()
        if style.isPixelated, picture.outline != nil { addGlass(of: scene, area: area, size: picture.size, to: layer.depth, commands: commands) }

        var model = layer.resolved
        var uniforms = PieceUniforms(origin: SIMD2(Float(piece.x), Float(piece.y)), detail: Int32(detail), vanishes: scene.vanishes ? 1 : 0)
        if style.isPixelated {
            guard let pixels = pipelines.texture(Self.colorFormat, width: width, height: height),
                  let encoder = commands.makeRenderCommandEncoder(descriptor: pass(pixels)) else { return false }
            encoder.setRenderPipelineState(pipelines.pixel)
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout<PieceUniforms>.stride, index: 0)
            drawFullscreen(model, on: encoder)
            encoder.endEncoding()
            model = pixels
        }
        if picture.blur != nil, !prepareBlur(of: picture, area: area, layer: layer, commands: commands) { return false }

        guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass(target, clears: isFirst)) else { return false }
        encoder.setScissorRect(piece)
        drawBackground(style, width: width, height: height, on: encoder)
        if picture.hasOwnFog {
            var ground = scene.ground
            encoder.setRenderPipelineState(pipelines.depth.fog)
            bindView(scene, area: CGRect(origin: .zero, size: picture.size), of: picture.size, tones: picture.tones, on: encoder)
            encoder.setFragmentBytes(&ground, length: MemoryLayout<Float>.stride, index: 2)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        }
        if picture.blur == nil { drawBelow(picture, area: CGRect(origin: .zero, size: picture.size), model: model, depth: layer.depth, on: encoder) }
        if var blur = picture.blur, let images = blurTarget {
            blur.place(area)
            encoder.setRenderPipelineState(pipelines.depth.blur)
            encoder.setFragmentBytes(&blur, length: MemoryLayout<BlurUniforms>.stride, index: 0)
            encoder.setFragmentTextures([images.sharp, images.light, images.front, images.back, images.reach], range: 0..<5)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        } else if style.isPixelated {
            copy(model, to: SIMD4(0, 0, Float(width), Float(height)), pipelines.copy, on: encoder)
        } else {
            encoder.setRenderPipelineState(pipelines.piece)
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout<PieceUniforms>.stride, index: 0)
            drawFullscreen(model, on: encoder)
        }
        drawHalo(scene, keepsEmpty: style.hasHardEdges, tones: style.isPixelated ? 10 : 0, width: width, height: height, on: encoder)
        encoder.endEncoding()
        return true
    }

    /// Draws what is behind the model: its shadow and its outline. The image shows an area of the picture, which may reach beyond it.
    private func drawBelow(_ picture: Picture, area: CGRect, model: MTLTexture, depth: MTLTexture, on encoder: MTLRenderCommandEncoder) {
        let isSoft = picture.blur != nil
        bindView(picture.scene, area: area, of: picture.size, tones: picture.tones, on: encoder)
        if picture.scene.showsGround {
            encoder.setRenderPipelineState(isSoft ? pipelines.depth.ground : pipelines.pictureGround)
            bindGround(picture.scene, tone: Self.shadow, fade: picture.style.fadesShadows ? 0.07 : 0, area: area, of: picture.size, on: encoder)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6)
        }
        if var outline = picture.outline {
            var lens = picture.lens
            outline.origin = SIMD2(Float(area.minX), Float(area.minY))
            encoder.setRenderPipelineState(isSoft ? pipelines.depth.outline : picture.style.isPixelated ? pipelines.pixelOutline : pipelines.outline)
            encoder.setFragmentBytes(&outline, length: MemoryLayout<OutlineUniforms>.stride, index: 0)
            encoder.setFragmentBytes(&lens, length: MemoryLayout<SIMD4<Float>>.stride, index: 2)
            encoder.setFragmentTexture(depth, index: 1)
            drawFullscreen(picture.distances ?? model, on: encoder)
        }
    }

    /// Lets glass count in the depth of an image, so that the outline around it knows how far away it is.
    private func addGlass(of scene: Scene, area: CGRect, size: CGSize, to depth: MTLTexture, commands: MTLCommandBuffer) {
        guard scene.hasGlass else { return }
        let pass = MTLRenderPassDescriptor()
        pass.depthAttachment.texture = depth
        (pass.depthAttachment.loadAction, pass.depthAttachment.storeAction) = (.load, .store)
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return }
        encodeGlass(scene, part: area, of: size, into: encoder)
        encoder.endEncoding()
    }

    /// Finds out how far everything in an area is out of focus, and makes smaller and smaller copies of it for wide blurs.
    private func prepareBlur(of picture: Picture, area: CGRect, layer: ModelLayerTarget, commands: MTLCommandBuffer) -> Bool {
        guard var blur = picture.blur else { return true }
        let width = Int(area.width), height = Int(area.height)
        if blurTarget?.width != width || blurTarget?.height != height || blurTarget?.shine.width != layer.width {
            blurTarget = BlurTarget(pipelines, width: width, height: height, detail: picture.detail)
        }
        guard let images = blurTarget, let below = commands.encoder(images.under) else { return false }
        drawBelow(picture, area: area, model: layer.resolved, depth: layer.depth, on: below)
        below.endEncoding()
        guard let shine = commands.makeRenderCommandEncoder(descriptor: images.shinePass) else { return false }
        encodeLight(picture.scene, part: area, of: picture.size, into: shine)
        shine.endEncoding()
        guard let glass = commands.encoder(depth: images.glass, storesDepth: true) else { return false }
        encodeGlass(picture.scene, part: area, of: picture.size, into: glass)
        glass.endEncoding()

        guard let source = commands.encoder(images.sharp, images.sizes[0].light, images.sizes[0].front, images.back) else { return false }
        var lens = picture.lens, outline = picture.outline ?? OutlineUniforms(color: .zero, size: .one, width: 0)
        outline.origin = SIMD2(Float(area.minX), Float(area.minY))
        blur.place(area)
        blur.hasOutline = picture.outline == nil ? 0 : 1
        source.setRenderPipelineState(pipelines.depth.source)
        bindView(picture.scene, area: area, of: picture.size, on: source)
        source.setFragmentBytes(&blur, length: MemoryLayout<BlurUniforms>.stride, index: 0)
        source.setFragmentBytes(&lens, length: MemoryLayout<SIMD4<Float>>.stride, index: 2)
        source.setFragmentBytes(&outline, length: MemoryLayout<OutlineUniforms>.stride, index: 3)
        source.setFragmentTextures([layer.resolved, layer.depth, images.under, picture.distances ?? images.under, images.shine, images.glass], range: 0..<6)
        source.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        source.endEncoding()

        for (larger, smaller) in zip(images.sizes, images.sizes.dropFirst()) {
            guard let shrink = commands.encoder(smaller.light, smaller.front) else { return false }
            shrink.setRenderPipelineState(pipelines.depth.shrink)
            shrink.setFragmentTextures([larger.light, larger.front], range: 0..<2)
            shrink.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            shrink.endEncoding()
        }
        commands.fill(images.tiles, pipelines.depth.tiles, from: [images.sizes[0].front]) { _ in }
        commands.fill(images.reach, pipelines.depth.reach, from: [images.tiles]) { $0.setFragmentBytes(&blur, length: MemoryLayout<BlurUniforms>.stride, index: 0) }
        return true
    }

    /// Hard pixels find their outline by themselves. Others measure how far every place is from the model.
    private func addOutline(_ outline: PictureStyle.Outline, to picture: inout Picture, commands: MTLCommandBuffer) {
        let width = picture.target.width, height = picture.target.height, longSide = Float(max(width, height))
        var uniforms = OutlineUniforms(color: outline.color.vector, size: SIMD2(Float(width), Float(height)), width: max((outline.width * longSide).rounded(), 1))
        if !picture.style.isPixelated {
            let shrink = min(1, 2048 / longSide)
            let mapWidth = max(Int(Float(width) * shrink), 1), mapHeight = max(Int(Float(height) * shrink), 1)
            uniforms.width = outline.width * Float(max(mapWidth, mapHeight))
            guard let layer = ModelLayerTarget(pipelines, width: mapWidth, height: mapHeight),
                  let rows = pipelines.texture(RenderPipelines.outlineFormat, width: mapWidth, height: mapHeight),
                  let distances = pipelines.texture(RenderPipelines.outlineFormat, width: mapWidth, height: mapHeight),
                  let encoder = commands.makeRenderCommandEncoder(descriptor: layer.pass) else { return }
            encode(picture.scene, width: mapWidth, height: mapHeight, into: encoder)
            encoder.endEncoding()
            let whole = CGRect(origin: .zero, size: picture.size)
            addGlass(of: picture.scene, area: whole, size: whole.size, to: layer.depth, commands: commands)
            for (pipeline, source, target) in [(pipelines.rowDistance, layer.resolved, rows), (pipelines.columnDistance, rows, distances)] {
                guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass(target)) else { return }
                var steps = Int32(uniforms.width.rounded(.up)) + 2, lens = picture.lens
                encoder.setRenderPipelineState(pipeline)
                encoder.setFragmentBytes(&steps, length: MemoryLayout<Int32>.stride, index: 0)
                encoder.setFragmentBytes(&lens, length: MemoryLayout<SIMD4<Float>>.stride, index: 1)
                encoder.setFragmentTexture(layer.depth, index: 1)
                drawFullscreen(source, on: encoder)
                encoder.endEncoding()
            }
            picture.distances = distances
        }
        picture.outline = uniforms
    }

    private func drawBackground(_ style: PictureStyle, width: Int, height: Int, on encoder: MTLRenderCommandEncoder) {
        var gradient: GradientUniforms
        switch style.background {
        case .clear: return
        case .picture(let backdrop):
            let place = backdrop.place(width: Float(width), height: Float(height), isPixelated: style.isPixelated)
            var uniforms = BackdropUniforms(color: backdrop.color.vector, origin: place.origin, size: place.size, hasHardPixels: backdrop.picture.hasHardPixels ? 1 : 0, isTiled: backdrop.isTiled ? 1 : 0)
            encoder.setRenderPipelineState(pipelines.pictureBackdrop)
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout<BackdropUniforms>.stride, index: 0)
            return drawFullscreen(backdrop.picture.texture, on: encoder)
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

    func pass(_ target: MTLTexture, clears: Bool = true) -> MTLRenderPassDescriptor {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = clears ? .clear : .load
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.colorAttachments[0].storeAction = .store
        return pass
    }

    // MARK: On the canvas

    /// Shows a finished picture on the canvas, with a pattern behind the places that stay empty. It comes before anything
    /// else, so that nothing behind it costs any time.
    func drawPicture(
        _ picture: MTLTexture, _ framed: FramedPicture, _ card: CardPicture? = nil, scale: Float, colors: CanvasColors, width: Int, height: Int, on encoder: MTLRenderCommandEncoder
    ) {
        var area = SIMD4<Float>(Float(framed.area.minX), Float(framed.area.minY), Float(framed.area.width), Float(framed.area.height)) * scale
        area = area.rounded(.toNearestOrAwayFromZero)
        encoder.setScissorRect(MTLScissorRect(x: Int(area.x), y: Int(area.y), width: Int(area.z), height: Int(area.w)))
        encoder.setDepthStencilState(pipelines.depthWrite)
        var cells = [colors.empty.0, colors.empty.1]
        var pattern = SIMD4<Float>(area.x, area.y, 12 * scale, 0)
        encoder.setRenderPipelineState(pipelines.canvasChecker)
        encoder.setFragmentBytes(&cells, length: MemoryLayout<SIMD4<Float>>.stride * 2, index: 0)
        encoder.setFragmentBytes(&pattern, length: MemoryLayout<SIMD4<Float>>.stride, index: 1)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        copy(picture, to: area, pipelines.canvasCopy, on: encoder)
        if let card { draw(card, in: area, hasShadow: framed.style.background != .clear, pipelines.canvasCard, on: encoder) }
        encoder.setScissorRect(MTLScissorRect(x: 0, y: 0, width: width, height: height))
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

    /// A small picture of a whole project, or of its first sheet when there is no model yet. Objects that move are shown
    /// the way their first animation starts.
    static func thumbnail(of project: Project, size: Int = 512) -> PixelImage? {
        guard let camera = camera(for: project, size: size) else { return project.sheets.first.map(\.composite) }
        return pictures?.picture(of: thumbnailFrame(of: project, camera), width: size, height: size)
    }

    /// The same picture, drawn without holding up the interface.
    static func picture(of project: Project, size: Int = 512) async -> PixelImage? {
        guard let camera = await findCamera(for: project, size: size) else { return project.sheets.first.map(\.composite) }
        guard let texture = try? await pictures?.texture(of: thumbnailFrame(of: project, camera), style: PictureStyle(), width: size, height: size) else { return nil }
        return await pixels(of: texture)
    }

    @concurrent private nonisolated static func pixels(of texture: sending any MTLTexture) async -> PixelImage { image(from: texture) }
    @concurrent private nonisolated static func findCamera(for project: Project, size: Int) async -> OrbitCamera? { camera(for: project, size: size) }

    private nonisolated static func start(of object: SceneObject) -> (TrackTarget) -> Pose {
        guard let clip = object.clips.first else { return { _ in .rest } }
        return { clip.pose(of: $0, at: 0) }
    }

    /// Nil when there is no model yet.
    private nonisolated static func camera(for project: Project, size: Int) -> OrbitCamera? {
        let solid = project.withoutHaze
        guard let bounds = solid.sceneBounds else { return nil }
        var camera = OrbitCamera()
        let square = CGSize(width: size, height: size), margin = CGFloat(size) * 0.09
        camera.fit(
            solid.outerPoints(at: [start]), around: (bounds.min + bounds.max) / 2, into: CGRect(origin: .zero, size: square).insetBy(dx: margin, dy: margin), of: square)
        return camera
    }

    private static func thumbnailFrame(of project: Project, _ camera: OrbitCamera) -> SceneFrame {
        var frame = SceneFrame(project: project.finished(), camera: camera, plane: WorkPlane(), colors: CanvasColors(.current))
        for object in project.objects where !object.clips.isEmpty {
            if object.id == project.activeObjectID { frame.apply(start(of: object)) } else { frame.objectPoses[object.id] = start(of: object) }
        }
        // The edge of a small picture would cut the shadow off.
        frame.light.shadesGround = false
        return frame
    }
}

/// Textures that hold the model alone. The multisampled ones only live on the graphics chip, so large pictures need little memory.
struct ModelLayerTarget {
    let width: Int
    let height: Int
    let resolved: MTLTexture
    /// Of the closest thing in every pixel.
    let depth: MTLTexture
    let pass: MTLRenderPassDescriptor

    init?(_ pipelines: RenderPipelines, width: Int, height: Int) {
        guard let resolved = pipelines.texture(RenderPipelines.colorFormat, width: width, height: height),
              let depth = pipelines.texture(RenderPipelines.depthFormat, width: width, height: height),
              let samples = SampleTarget(pipelines, width: width, height: height) else { return nil }
        (self.width, self.height, self.resolved, self.depth, pass) = (width, height, resolved, depth, samples.pass(into: resolved, clears: true))
        pass.depthAttachment.resolveTexture = depth
        pass.depthAttachment.depthResolveFilter = .min
        pass.depthAttachment.storeAction = .multisampleResolve
    }
}

/// Several samples for every pixel, which give edges their smoothness. They never leave the graphics chip and need no memory.
struct SampleTarget {
    private let color: MTLTexture
    private let depth: MTLTexture
    var width: Int { color.width }
    var height: Int { color.height }

    init?(_ pipelines: RenderPipelines, width: Int, height: Int) {
        func samples(_ format: MTLPixelFormat) -> MTLTexture? {
            pipelines.texture(format, width: width, height: height, usage: .renderTarget, storage: .memoryless, samples: RenderPipelines.sampleCount)
        }
        guard let color = samples(RenderPipelines.colorFormat), let depth = samples(RenderPipelines.depthFormat) else { return nil }
        (self.color, self.depth) = (color, depth)
    }

    /// Starts out empty, or with anything at all when the whole image gets covered.
    func pass(into target: MTLTexture, clears: Bool) -> MTLRenderPassDescriptor {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = color
        pass.colorAttachments[0].resolveTexture = target
        pass.colorAttachments[0].loadAction = clears ? .clear : .dontCare
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.colorAttachments[0].storeAction = .multisampleResolve
        pass.depthAttachment.texture = depth
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.clearDepth = 1
        pass.depthAttachment.storeAction = .dontCare
        return pass
    }
}

private nonisolated struct PieceUniforms {
    var origin: SIMD2<Float>
    var detail: Int32
    var vanishes: Int32
}

private nonisolated struct OutlineUniforms {
    var color: SIMD4<Float>
    var size: SIMD2<Float>
    var origin = SIMD2<Float>.zero
    var width: Float
}

private nonisolated struct GradientUniforms {
    var top: SIMD4<Float>
    var bottom: SIMD4<Float>
    var height: Float
    var tones: Float
}

private nonisolated struct BackdropUniforms {
    var color: SIMD4<Float>
    var origin: SIMD2<Float>
    var size: SIMD2<Float>
    var hasHardPixels: Int32
    var isTiled: Int32
}

nonisolated extension RGBA {
    var vector: SIMD4<Float> { SIMD4(Float(r), Float(g), Float(b), Float(a)) / 255 }
}
