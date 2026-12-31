import CoreGraphics
import MetalKit
import simd

/// The layout that `Scene.h` reads.
nonisolated struct SceneUniforms {
    var viewProjection: simd_float4x4
    var view: ViewUniforms
    var light: LightUniforms
    var occlusionArea = SIMD4<Float>(0, 0, 1, 1)
    var viewport: SIMD2<Float>
    var lineScale: Float
    var lighting: Float
    var depthUnit: Float
    var depthRate: Float
    var tones: Float = 0
    var night: Float = 0
    var hasLamps: Float = 0
    var fog = FogUniforms()
}

private nonisolated struct MeshUniforms {
    var transform: simd_float4x4 = .identity
    var edgeColor = SIMD4<Float>.zero
    var opacity: Float = 1
    var edgeWidth: Float = 0
    var weightJoint: Int32 = -1
    var hasJoints: Int32 = 0
    var backShade: Float = 0.12
    var depthBias: Float = 0
    var isGrounded: Float = 0
    var tileSize: Float = 1
    var hasGlass: Int32 = 0
    var hasGlow: Int32 = 0
    var hasLevels: Int32 = 0
    var steps: Float = 1
    var order: Float = 0
    var reach: Float = 0
    var showsSmoothEdges: Int32 = 0
    var shift = SIMD2<Float>.zero
}

private nonisolated struct GridUniforms {
    var origin: SIMD4<Float>
    var right: SIMD4<Float>
    var up: SIMD4<Float>
    var center: SIMD4<Float>
    var focus: SIMD4<Float>
    var lineColor: SIMD4<Float>
    var rightColor = SIMD4<Float>.zero
    var upColor = SIMD4<Float>.zero
    var paneColor = SIMD4<Float>.zero
    var extent: Float
    var reach: Float
    var axisLength: Float
    var tilesPerUnit: Float
    var stepsPerUnit: Float = 0
    var belowFloor: Float = 1
    var isFloor: Int32 = 0
}

private nonisolated struct PictureEdge {
    var origin = SIMD2<Float>.zero
    var size = SIMD2<Float>.one
    var fade: Float = 0
}

private nonisolated struct SettingUniforms {
    var sky: SIMD4<Float>
    var horizon: SIMD4<Float>
    var ground: SIMD4<Float>
    var pool: Float
    var hasShadow: Int32
    var hasGrid: Int32
    var shadow: SIMD4<Float>
    var grid: GridUniforms
}

private nonisolated struct DigitUniforms {
    var size: SIMD2<Float>
    var count: Float
    var isRim: Int32
}

/// Draws scenes. Keeps what does not change from one image to the next.
final class Renderer {
    static let sampleCount = RenderPipelines.sampleCount
    static let colorFormat = RenderPipelines.colorFormat
    static let depthFormat = RenderPipelines.depthFormat

    let pipelines: RenderPipelines
    var device: MTLDevice { pipelines.device }
    private let queue: MTLCommandQueue
    private let shadows: ShadowMaps
    /// The canvas and a picture inside it each have their own view. Images with fewer pixels have maps of their own as
    /// well, because making new ones whenever the camera starts or stops would take too long.
    private let canvasOcclusion: OcclusionMap
    private let movingOcclusion: OcclusionMap
    let pictureOcclusion: OcclusionMap
    /// Kept from one picture to the next, because a preview draws many of the same size.
    var layerTarget: ModelLayerTarget?
    var blurTarget: BlurTarget?
    private var framedPicture: MTLTexture?
    /// The sheet that was last in the corner of a picture.
    var cardTexture: (image: Revision, texture: any MTLTexture)?
    let memory: FrameMemory
    /// For images with all pixels, and for those with fewer while the camera moves.
    private var samples: [Bool: SampleTarget] = [:]
    private var smallImage: MTLTexture?
    private let glow: SceneGlow
    private let lightShadows: LightShadows
    private lazy var digits = CanvasDigits.shared.texture(on: device)

    private struct MeshKey: Equatable {
        var mesh: Revision
        var joints: Revision
        /// Painting only matters when it makes holes or fills them.
        var sheets: Revision
    }

    /// Everything that decides what a sheet looks like.
    private struct SheetKey: Equatable {
        struct Layer: Equatable {
            var image: Revision
            var opacity: Float
        }
        var tileSize: Int
        var layers: [Layer]
        var moving: [[PixelRect]]
        /// Where the faces of a texture are.
        var places: Revision?

        init(_ sheet: Sheet, places: Revision?) {
            (tileSize, self.places) = (sheet.tileSize, places)
            moving = sheet.moving.map(\.areas)
            layers = sheet.layers.map { Layer(image: $0.image.revision, opacity: $0.isVisible ? $0.opacity : 0) }
        }
    }

    private struct CachedTexture {
        var key: SheetKey
        var image: Revision
        var texture: SheetTexture
        /// Changes together with the kinds of tiles.
        var surfaces = Revision()
        /// Changes when anything that hides light may have changed.
        var holes = Revision()
    }

    /// Stands for a list, so that comparing it takes no time.
    private struct Listed<Element: Equatable> {
        var elements: [Element] = []
        var revision = Revision()

        mutating func update(_ elements: [Element]) {
            if elements != self.elements { (self.elements, revision) = (elements, Revision()) }
        }
    }

    private struct ListedSheet: Equatable {
        var id: UUID
        var revision: Revision
    }

    private var meshes: [UUID: (key: MeshKey, mesh: SceneMesh?)] = [:]
    private var textures: [UUID: CachedTexture] = [:]
    /// The pictures of unwrapped faces, with something beside them.
    private var shownTextures = ShownTextures()
    /// Which tiles lie on others, and that for every layer where the chip can read it.
    private var tileLevels = TileLevels()
    private var levels: [UUID: (revision: Revision, buffer: MTLBuffer)] = [:]
    private var bones: [UUID: Listed<Int>] = [:]
    private var surfaces = Listed<ListedSheet>()
    private var holes = Listed<ListedSheet>()
    /// The moving tiles that the latest image shows somewhere.
    private(set) var movingTiles: [MovingTile] = []
    /// How the lights get darker and brighter that the last image showed.
    private(set) var lightMotions: Set<LightMotion> = []

    init?() {
        guard let pipelines = RenderPipelines.shared, let queue = pipelines.device.makeCommandQueue(), let shadows = ShadowMaps(pipelines),
              let canvasOcclusion = OcclusionMap(pipelines), let movingOcclusion = OcclusionMap(pipelines),
              let pictureOcclusion = OcclusionMap(pipelines), let glow = SceneGlow(pipelines) else { return nil }
        (self.pipelines, self.queue, self.shadows, self.glow) = (pipelines, queue, shadows, glow)
        (self.canvasOcclusion, self.movingOcclusion, self.pictureOcclusion) = (canvasOcclusion, movingOcclusion, pictureOcclusion)
        memory = FrameMemory(pipelines.device)
        lightShadows = LightShadows(pipelines)
    }

    func makeCommandBuffer() -> MTLCommandBuffer? { queue.makeCommandBuffer() }

    // MARK: Preparing

    /// One layer the way it is drawn in this image.
    fileprivate struct Part {
        var mesh: SceneMesh
        var revision = Revision()
        var uniforms: MeshUniforms
        /// Where the joints of its object begin.
        var firstJoint = 0
        /// How many others each tile lies on. Nil when none of them does.
        var levels: MTLBuffer?
    }

    /// A scene that is ready to be drawn, whole or in pieces.
    struct Scene {
        fileprivate var frame: SceneFrame
        fileprivate var parts: [Part]
        fileprivate var joints: [simd_float4x4]
        fileprivate var jointPlace: FrameMemory.Place
        fileprivate var light: LightUniforms
        fileprivate var window: SceneWindow
        /// The view that the occlusion map shows. It can reach beyond the window.
        fileprivate var mapWindow: SceneWindow
        fileprivate var mapView: ViewUniforms
        fileprivate var occlusion: OcclusionMap
        fileprivate var hasMaps: Bool
        fileprivate(set) var showsGround: Bool
        /// The lowest place of anything solid.
        fileprivate var lowest: Float
        /// The height of the floor.
        fileprivate(set) var ground: Float
        /// Everything that shines, the brightest first.
        fileprivate var lamps: [LampUniforms] = []
        /// Lights that somebody has put into the scene.
        fileprivate var lights: [RenderLightUniforms] = []
        /// Whether far parts fade into nothing.
        var vanishes: Bool { frame.fog.map { $0.colors == nil } ?? false }
        var hasGlass: Bool { parts.contains { !$0.mesh.glass.isEmpty } }
        /// How bright light in the air is, compared to the darkest night. By day hardly anything is left of it.
        var brightness: Float { lamps.isEmpty ? 0 : GlowMaps.brightness(night: frame.night) }
    }

    /// Uploads what has changed and draws the maps that light needs. The margin is for windows that cut through the model.
    func prepare(
        _ frame: SceneFrame, width: Int, height: Int, mapScale: Float, mapMargin: Float = 0, detail: ImageDetail = .full,
        isPicture: Bool = false, isFine: Bool = true, commands: MTLCommandBuffer
    ) -> Scene? {
        let project = frame.project
        shownTextures.update(project)
        for sheet in project.sheets {
            update(sheet, commands: commands)
            if let texture = textures[sheet.id]?.texture { glow.update(sheet, beside: texture, at: frame.levels, commands: commands) }
        }
        glow.finishUpdate(of: project)
        prune(project)
        surfaces.update(project.sheets.compactMap { sheet in textures[sheet.id].map { ListedSheet(id: sheet.id, revision: $0.surfaces) } })
        holes.update(project.sheets.compactMap { sheet in textures[sheet.id].map { ListedSheet(id: sheet.id, revision: $0.holes) } })

        let bodies = frame.bodies, count = bodies.reduce(0) { $0 + $1.layers.count }
        var parts: [Part] = [], joints: [simd_float4x4] = [], bounds = Bounds(), rest = Bounds(), numbers: [Int] = [], lamps: [Lamp] = [], shapes: [(layer: ModelLayer, matrix: simd_float4x4)] = []
        var layers: [(id: UUID, mesh: Mesh)] = [], news: [(since: Revision, faces: [Int])?] = []
        parts.reserveCapacity(count)
        for body in bodies {
            let weightJoint = frame.overlay.weightBone.flatMap { body.object == project.activeObjectID ? body.bones.firstIndex(of: $0) : nil }
            for layer in body.layers {
                let found = mesh(for: layer, of: body, in: project)
                layers.append((layer.id, layer.mesh))
                news.append(found?.news)
                guard let mesh = found else { continue }
                var uniforms = MeshUniforms(transform: body.moves[layer.id] ?? .identity, weightJoint: Int32(weightJoint ?? -1))
                uniforms.hasJoints = mesh.hasJoints ? 1 : 0
                // Tiles that are closer than this are in the same plane, see `TileLevels`.
                (uniforms.order, uniforms.reach) = (Float(layers.count) / Float(count), 1 / Float(max(project.pixelsPerUnit, 1) * 25))
                numbers.append(layers.count - 1)
                if let focused = frame.focusedLayer, focused != layer.id { uniforms.opacity = 0.35 }
                if frame.edgeOpacity > 0 { (uniforms.edgeColor, uniforms.showsSmoothEdges) = (frame.colors.label.opacity(frame.edgeOpacity), frame.showsSmoothEdges ? 1 : 0) }
                bounds.add(mesh.bounds(moved: uniforms.transform, joints: body.joints))
                rest.add(mesh.rest)
                parts.append(Part(mesh: mesh, revision: layer.mesh.revision, uniforms: uniforms, firstJoint: joints.count))
                if !glow.isDark { shapes.append((layer, uniforms.transform)) }
                for lamp in glow.lamps(of: layer) {
                    let joint = lamp.bone.flatMap { body.bones.firstIndex(of: Int($0)) }.map { body.joints[$0] } ?? .identity
                    lamps.append(lamp.moved(by: uniforms.transform * joint))
                }
            }
            joints += body.joints
        }
        guard let jointPlace = memory.store(joints.isEmpty ? [.identity] : joints) else { return nil }
        // Where two tiles have the same place, the upper one shows.
        tileLevels.update(layers, pixel: 1 / Float(max(project.pixelsPerUnit, 1)), isHurried: !isPicture && !detail.isFine) { news[$0] }
        for (index, number) in numbers.enumerated() {
            parts[index].levels = levels(of: layers[number], number: number)
            (parts[index].uniforms.hasLevels, parts[index].uniforms.steps) = (parts[index].levels == nil ? 0 : 1, Float(tileLevels.highest + 1))
        }
        movingTiles = parts.flatMap { self.movingTiles(of: $0.mesh, in: project) }
        lightMotions = frame.isLit ? Set(lamps.compactMap(\.motion) + frame.lights.compactMap(\.motion)) : []

        let window = frame.window ?? SceneWindow(aspect: Float(width) / Float(max(height, 1)))
        let mapWindow = window.expanded(by: mapMargin), mapSize = SIMD2(Float(width), Float(height)) * mapScale * (1 + 2 * mapMargin)
        let mapWidth = max(Int(mapSize.x), 1), mapHeight = max(Int(mapSize.y), 1)
        // The floor of the grid, or the lowest point of a model that reaches below it.
        let ground = min(rest.low.y, 0)
        var scene = Scene(
            frame: frame, parts: parts, joints: joints, jointPlace: jointPlace, light: shadows.light, window: window, mapWindow: mapWindow,
            mapView: ViewUniforms(frame.camera, window: mapWindow, width: mapWidth, height: mapHeight),
            occlusion: isPicture ? pictureOcclusion : detail.pixels < 1 ? movingOcclusion : canvasOcclusion,
            hasMaps: frame.isLit && !bounds.isEmpty, showsGround: false, lowest: bounds.low.y, ground: ground)
        guard scene.hasMaps else { return scene }

        // Only where a moving tile has holes does another picture let light through at other places.
        let shifts = parts.flatMap { part in
            part.mesh.batches.filter { $0.moving != nil && !$0.cutouts.isEmpty }.map { shift($0.moving, of: $0.sheet, in: frame) }
        }
        scene.showsGround = frame.light.castsShadows && frame.light.shadesGround
            && (frame.camera.isOrthographic ? frame.camera.back.y > 0.02 : frame.camera.position.y > ground)
        for index in scene.parts.indices { scene.parts[index].uniforms.isGrounded = 1 }
        let key = SolidKey(
            parts: scene.parts.map { .init(mesh: $0.revision, matrix: $0.uniforms.transform) },
            joints: scene.parts.contains { $0.mesh.hasJoints } ? joints : [],
            sheets: holes.revision, shifts: shifts, light: frame.light, bounds: bounds, ground: ground)
        shadows.update(for: key, size: detail.shadowSize, commands: commands) { drawShape(of: scene, on: $0, tiles: $1, cutouts: $2) }
        scene.light = shadows.light
        var uniforms = uniforms(for: scene, window: mapWindow, width: mapWidth, height: mapHeight, lineScale: 1)
        scene.occlusion.update(
            for: key, camera: frame.camera, window: mapWindow, uniforms: &uniforms, shadows: shadows,
            showsGround: scene.showsGround, isFine: detail.isFine, commands: commands) { drawShape(of: scene, on: $0, tiles: $1, cutouts: $2) }
        if !lamps.isEmpty {
            lamps = Array(lamps.sorted { $0.brightness > $1.brightness }.prefix(Self.mostLamps))
            let views = scene.showsGround ? glow.views(of: lamps, over: ground, past: shapes, isFine: detail.isFine) : lamps.map { _ in 1 }
            scene.lamps = zip(lamps, views).map { LampUniforms($0, night: frame.night, floor: $1, level: frame.levels[$0.motion]) }
        }
        if frame.lights.isEmpty {
            lightShadows.forget()
        } else {
            scene.lights = LightShadows.uniforms(frame.lights, at: frame.levels, around: bounds)
            lightShadows.update(scene.lights, for: key, isPicture: isPicture, commands: commands) { drawShape(of: scene, on: $0, tiles: $1, cutouts: $2) }
        }
        if !scene.lamps.isEmpty || !scene.lights.isEmpty {
            light(&scene, uniforms: uniforms, width: width, height: height, isPicture: isPicture, isFine: isFine && detail.isFine, commands: commands)
        }
        return scene
    }

    /// More lamps than these would take too long. The brightest ones stay.
    private static let mostLamps = 48

    /// Draws the maps for everything that shines by itself.
    private func light(_ scene: inout Scene, uniforms: SceneUniforms, width: Int, height: Int, isPicture: Bool, isFine: Bool, commands: MTLCommandBuffer) {
        let place = memory.store(scene.lamps)
        if place == nil { scene.lamps = [] }
        // A quarter of the image is enough for something that is this soft. Small pictures need more, or it would flicker.
        let share = isPicture ? min(max(256, Float(max(width, height)) / 4), 1024) / Float(max(width, height)) : 0.25
        let size = SIMD2(max(Int(Float(width) * share), 1), max(Int(Float(height) * share), 1))
        scene.occlusion.glow.update(
            scene.lamps, lights: GlowMaps.Lights(list: scene.lights, shadows: lightShadows, isFine: isFine), sheets: glow.revisions, pictures: scene.frame.pictures.filter { glow[$0.key] != nil },
            levels: glow.isMoving ? scene.frame.levels : .full, opacities: scene.parts.map(\.uniforms.opacity),
            camera: scene.frame.camera, window: scene.window, size: size,
            view: glowView(scene, window: scene.window, width: size.x, height: size.y), occlusion: scene.occlusion, lampPlace: place, mapView: scene.mapView, mapMatrix: uniforms.viewProjection, commands: commands
        ) { [scene] in drawGlow(of: scene, on: $0) }
    }

    private func uniforms(for scene: Scene, window: SceneWindow, width: Int, height: Int, lineScale: Float) -> SceneUniforms {
        let camera = scene.frame.camera
        var uniforms = SceneUniforms(
            viewProjection: window.matrix * camera.projectionMatrix(aspect: window.viewAspect) * camera.viewMatrix,
            view: ViewUniforms(camera, window: window, width: width, height: height), light: scene.light,
            viewport: SIMD2(Float(width), Float(height)), lineScale: lineScale, lighting: scene.frame.isLit ? 1 : 0, depthUnit: camera.depthUnit, depthRate: camera.depthRate)
        // This image may be a piece of the area that the maps show.
        let whole = scene.mapWindow, size = scene.mapView.size
        let low = (window.center - SIMD2(1, -1) / window.scale - whole.center) * whole.scale
        let share = whole.scale / window.scale
        uniforms.occlusionArea = SIMD4((low.x + 1) / 2 * size.x, (1 - low.y) / 2 * size.y, share.x * size.x / Float(width), share.y * size.y / Float(height))
        (uniforms.night, uniforms.hasLamps) = (scene.frame.night, scene.lamps.isEmpty && scene.lights.isEmpty ? 0 : 1)
        uniforms.fog = fog(of: scene, window: window)
        return uniforms
    }

    /// The fog of a finished picture, or of a part of it.
    private func fog(of scene: Scene, window: SceneWindow) -> FogUniforms {
        guard let fog = scene.frame.fog else { return FogUniforms() }
        let whole = scene.window, middle = (whole.center.y - window.center.y) * whole.scale.y, half = whole.scale.y / window.scale.y
        return FogUniforms(fog, from: (1 + middle - half) / 2, to: (1 + middle + half) / 2)
    }

    /// The view that light of its own is drawn in.
    private func glowView(_ scene: Scene, window: SceneWindow, width: Int, height: Int) -> GlowView {
        let camera = scene.frame.camera
        return GlowView(
            matrix: window.matrix * camera.projectionMatrix(aspect: window.viewAspect) * camera.viewMatrix, view: ViewUniforms(camera, window: window, width: max(width, 1), height: max(height, 1)),
            fog: fog(of: scene, window: window), depthUnit: camera.depthUnit, depthRate: camera.depthRate)
    }

    // MARK: Drawing

    /// Draws the canvas and brings it to the screen. `shown` hears when it has arrived there, and how long the graphics chip took.
    func draw(_ frame: SceneFrame, detail: ImageDetail = .full, in view: MTKView, shown: (@Sendable (_ time: CFTimeInterval, _ duration: Double) -> Void)? = nil) {
        guard let commands = queue.makeCommandBuffer() else { return }
        draw(frame, size: view.drawableSize, scale: Float(view.contentScaleFactor), detail: detail, commands: commands) { view.currentDrawable?.texture }
        if let drawable = view.currentDrawable {
            #if !targetEnvironment(simulator)
            if let shown { drawable.addPresentedHandler { shown($0.presentedTime, commands.gpuEndTime - commands.gpuStartTime) } }
            #endif
            commands.present(drawable)
        }
        commands.commit()
    }

    /// Draws everything that the canvas shows. The target is only asked for once everything else is on its way, because a
    /// screen can make it wait. `scale` is the number of pixels per point.
    func draw(_ frame: SceneFrame, size: CGSize, scale: Float, detail: ImageDetail = .full, commands: MTLCommandBuffer, into target: () -> MTLTexture?) {
        // Whatever these commands read stays unchanged until they are done.
        defer { memory.finish(with: commands) }
        if frame.picture == nil { forgetBlur() }
        let isSmall = detail.pixels < 1, width = Int(Float(size.width) * detail.pixels), height = Int(Float(size.height) * detail.pixels)
        let lineScale = scale * detail.pixels
        guard width > 0, height > 0 else { return }
        if samples[isSmall]?.width != width || samples[isSmall]?.height != height { samples[isSmall] = SampleTarget(pipelines, width: width, height: height) }
        if isSmall, smallImage?.width != width || smallImage?.height != height {
            smallImage = pipelines.texture(Self.colorFormat, width: width, height: height)
        }
        let picture = frame.picture.flatMap { self.picture($0, of: frame, in: CGSize(width: width, height: height), scale: lineScale, isFine: detail.isFine) }, card = card(of: frame, commands: commands)
        // Little of the canvas is left to see around a picture, and that is dimmed.
        let mapScale: Float = (scale > 1 ? 0.5 : 1) * (picture == nil ? 1 : 0.5)
        guard let scene = prepare(frame, width: width, height: height, mapScale: mapScale, detail: detail, commands: commands),
              let samples = samples[isSmall], let image = isSmall ? smallImage : target(),
              let encoder = commands.makeRenderCommandEncoder(descriptor: samples.pass(into: image, clears: false)) else { return }
        if let framed = frame.picture, let picture { drawPicture(picture, framed, card, scale: lineScale, colors: frame.colors, width: width, height: height, on: encoder) }
        encode(scene, window: scene.window, width: width, height: height, lineScale: lineScale, into: encoder)
        encoder.endEncoding()

        guard isSmall, let target = target(), let encoder = commands.makeRenderCommandEncoder(descriptor: pass(target)) else { return }
        var whole = SIMD2(Float(target.width), Float(target.height))
        encoder.setRenderPipelineState(pipelines.enlarge)
        encoder.setFragmentBytes(&whole, length: MemoryLayout<SIMD2<Float>>.stride, index: 0)
        encoder.setFragmentTexture(image, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
    }

    /// Finishes the picture that covers a part of the canvas.
    private func picture(_ framed: FramedPicture, of frame: SceneFrame, in size: CGSize, scale: Float, isFine: Bool) -> MTLTexture? {
        var frame = frame
        frame.window = SceneWindow(area: framed.area, in: CGSize(width: size.width / CGFloat(scale), height: size.height / CGFloat(scale)))
        // The corner comes when the picture has its final size.
        (frame.overlay, frame.card) = (SceneOverlay(), nil)
        let pixels = framed.pixelSize ?? (Int((Float(framed.area.width) * scale).rounded()), Int((Float(framed.area.height) * scale).rounded()))
        if framedPicture?.width != pixels.width || framedPicture?.height != pixels.height {
            framedPicture = pipelines.texture(Self.colorFormat, width: pixels.width, height: pixels.height)
        }
        return compose(frame, framed.style, width: pixels.width, height: pixels.height, detail: framed.pixelSize == nil ? 1 : 2, isFine: isFine, into: framedPicture)?.texture
    }

    /// Draws the model alone, or a part of it, for a picture that is put together from layers.
    func encode(_ scene: Scene, part: CGRect? = nil, of size: CGSize = .zero, width: Int, height: Int, tones: Float = 0, into encoder: MTLRenderCommandEncoder) {
        let window = part.map { scene.window.part($0, in: size) } ?? scene.window
        encode(scene, window: window, width: width, height: height, lineScale: 1, tones: tones, isPicture: true, into: encoder)
    }

    /// Draws only the depth of tiles that let light through.
    func encodeGlass(_ scene: Scene, part: CGRect, of size: CGSize, into encoder: MTLRenderCommandEncoder) {
        var view = glowView(scene, window: scene.window.part(part, in: size), width: Int(part.width), height: Int(part.height))
        encoder.setVertexBytes(&view.matrix, length: MemoryLayout<simd_float4x4>.stride, index: 1)
        encoder.setDepthStencilState(pipelines.depthWrite)
        for part in scene.parts where !part.mesh.glass.isEmpty {
            bind(part, joints: scene.jointPlace, on: encoder)
            var uniforms = part.uniforms
            draw(part.mesh, \.cutouts, &uniforms, pipelines.depth.glass, in: scene, on: encoder)
        }
    }

    /// Draws only the light that a part of the model gives off by itself.
    func encodeLight(_ scene: Scene, part: CGRect, of size: CGSize, into encoder: MTLRenderCommandEncoder) {
        guard !scene.lamps.isEmpty else { return }
        var view = glowView(scene, window: scene.window.part(part, in: size), width: Int(part.width), height: Int(part.height))
        encoder.setVertexBytes(&view, length: MemoryLayout<GlowView>.stride, index: 1)
        drawGlow(of: scene, on: encoder)
    }

    private func encode(_ scene: Scene, window: SceneWindow, width: Int, height: Int, lineScale: Float, tones: Float = 0, isPicture: Bool = false, into encoder: MTLRenderCommandEncoder) {
        let frame = scene.frame
        var uniforms = uniforms(for: scene, window: window, width: width, height: height, lineScale: lineScale)
        uniforms.tones = tones
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<SceneUniforms>.stride, index: 1)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<SceneUniforms>.stride, index: 1)
        encoder.setFrontFacing(.counterClockwise)
        var mapView = scene.mapView
        encoder.setFragmentBytes(&mapView, length: MemoryLayout<ViewUniforms>.stride, index: 3)
        encoder.setFragmentTextures(scene.occlusion.maps + [shadows.contact], range: 2..<6)
        encoder.setFragmentTexture(scene.occlusion.glow.lamps ?? glow.dark, index: 7)
        encoder.setFragmentTextures([shadows.shadow, shadows.low], range: 8..<10)

        for part in scene.parts where part.uniforms.opacity >= 1 { drawSolid(part, scene, lineScale: lineScale, on: encoder) }
        encoder.setDepthStencilState(pipelines.depthRead)
        if !isPicture {
            drawSetting(scene, on: encoder)
            drawReferences(frame.references, on: encoder)
        }
        for part in scene.parts where part.uniforms.opacity < 1 { drawSolid(part, scene, lineScale: lineScale, on: encoder) }
        encoder.setDepthStencilState(pipelines.depthRead)
        if frame.overlay.showsGrid { drawPlanes(frame, on: encoder) }
        drawGlass(scene, lineScale: lineScale, on: encoder)
        drawPreview(scene, lineScale: lineScale, on: encoder)
        if !isPicture, !scene.lamps.isEmpty {
            encoder.setDepthStencilState(pipelines.depthOff)
            scene.occlusion.glow.encodeHalo(pipelines.glow.halo, width: width, height: height, night: frame.night, on: encoder)
        }

        var overlays: [[SceneOverlay]] = []
        for overlay in frame.overlay.still + [frame.overlay] {
            if overlay.isPart, !overlays.isEmpty { overlays[overlays.count - 1].append(overlay) } else { overlays.append([overlay]) }
        }
        encoder.setDepthStencilState(pipelines.depthRead)
        for parts in overlays { draw(parts, onTop: false, on: encoder) }
        encoder.setDepthStencilState(pipelines.depthOff)
        for parts in overlays { draw(parts, onTop: true, on: encoder) }
    }

    private func drawSolid(_ part: Part, _ scene: Scene, lineScale: Float, on encoder: MTLRenderCommandEncoder) {
        bind(part, joints: scene.jointPlace, on: encoder)
        var uniforms = part.uniforms
        uniforms.edgeWidth = lineScale * 0.5
        encoder.setDepthStencilState(pipelines.depthWrite)
        if uniforms.opacity >= 1 {
            draw(part.mesh, \.solid, &uniforms, pipelines.tiles, in: scene, on: encoder)
            // Nobody can tell in advance what tiles with holes hide. Those that face the viewer come first, so that the
            // far sides of blocks are already covered when it is their turn.
            for side in [MTLCullMode.back, .front] {
                encoder.setCullMode(side)
                draw(part.mesh, \.cutouts, &uniforms, pipelines.cutouts, in: scene, on: encoder)
            }
            encoder.setCullMode(.none)
        } else {
            draw(part.mesh, \.solid, &uniforms, pipelines.ghost, in: scene, on: encoder)
            draw(part.mesh, \.cutouts, &uniforms, pipelines.ghost, in: scene, on: encoder)
            encoder.setDepthStencilState(pipelines.depthRead)
            draw(part.mesh, \.solid, &uniforms, pipelines.fadedTiles, in: scene, on: encoder)
            draw(part.mesh, \.cutouts, &uniforms, pipelines.fadedCutouts, in: scene, on: encoder)
        }
    }

    /// Only the shape of the model, for the maps that light needs.
    private func drawShape(of scene: Scene, on encoder: MTLRenderCommandEncoder, tiles: MTLRenderPipelineState, cutouts: MTLRenderPipelineState) {
        for part in scene.parts {
            bind(part, joints: scene.jointPlace, on: encoder)
            var uniforms = part.uniforms
            draw(part.mesh, \.solid, &uniforms, tiles, in: scene, on: encoder)
            draw(part.mesh, \.cutouts, &uniforms, cutouts, in: scene, on: encoder)
        }
    }

    /// Only the light that the model gives off by itself. Glass comes after everything that can hide it.
    private func drawGlow(of scene: Scene, on encoder: MTLRenderCommandEncoder) {
        encoder.setDepthStencilState(pipelines.depthWrite)
        drawShape(of: scene, on: encoder, tiles: pipelines.glow.tiles, cutouts: pipelines.glow.cutouts)
        encoder.setDepthStencilState(pipelines.depthRead)
        for part in scene.parts {
            bind(part, joints: scene.jointPlace, on: encoder)
            var uniforms = part.uniforms
            draw(part.mesh, \.cutouts, &uniforms, pipelines.glow.glass, in: scene, on: encoder)
        }
    }

    private func bind(_ part: Part, joints: FrameMemory.Place, on encoder: MTLRenderCommandEncoder) {
        let mesh = part.mesh
        encoder.setVertexBuffer(mesh.points, offset: 0, index: 0)
        encoder.setVertexBuffer(joints.buffer, offset: joints.offset + (mesh.hasJoints ? part.firstJoint : 0) * MemoryLayout<simd_float4x4>.stride, index: 3)
        // Nothing reads these without joints, or without tiles that lie on others, but something has to be there.
        encoder.setVertexBuffer(mesh.influences ?? mesh.corners, offset: 0, index: 4)
        encoder.setVertexBuffer(mesh.corners, offset: 0, index: 5)
        encoder.setVertexBuffer(part.levels ?? mesh.corners, offset: 0, index: 6)
    }

    private func draw(
        _ mesh: SceneMesh, _ faces: KeyPath<SceneMesh.Batch, Range<Int>>, _ uniforms: inout MeshUniforms, _ pipeline: MTLRenderPipelineState,
        in scene: Scene, on encoder: MTLRenderCommandEncoder
    ) {
        for batch in mesh.batches {
            let range = batch[keyPath: faces]
            guard !range.isEmpty, let sheet = textures[batch.sheet]?.texture else { continue }
            uniforms.tileSize = Float(sheet.tileSize)
            uniforms.hasGlass = sheet.glass == nil ? 0 : 1
            uniforms.shift = shift(batch.moving, of: batch.sheet, in: scene.frame)
            shine(batch.sheet, &uniforms, on: encoder)
            encoder.setRenderPipelineState(pipeline)
            encoder.setVertexBytes(&uniforms, length: MemoryLayout<MeshUniforms>.stride, index: 2)
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout<MeshUniforms>.stride, index: 2)
            encoder.setFragmentTexture(sheet.solid, index: 0)
            encoder.setFragmentTexture(sheet.glass ?? sheet.solid, index: 1)
            encoder.drawIndexedPrimitives(
                type: .triangle, indexCount: range.count, indexType: .uint32, indexBuffer: mesh.order, indexBufferOffset: range.lowerBound * MemoryLayout<UInt32>.stride)
        }
    }

    /// Lets the tiles of a sheet shine where it does. The colors of weights would be hard to read with light on top.
    private func shine(_ sheet: UUID, _ uniforms: inout MeshUniforms, on encoder: MTLRenderCommandEncoder) {
        let light = glow[sheet]
        uniforms.hasGlow = light == nil || uniforms.weightJoint >= 0 ? 0 : 1
        encoder.setFragmentTexture(light ?? glow.dark, index: 6)
    }

    /// Faces that are about to be placed. They hide each other, but nothing else.
    private func drawPreview(_ scene: Scene, lineScale: Float, on encoder: MTLRenderCommandEncoder) {
        let overlay = scene.frame.overlay
        guard let preview = overlay.preview,
              let mesh = SceneMesh(preview, joints: [:], sheets: sheetTextures(of: scene.frame.project), memory: memory) else { return }
        let part = Part(mesh: mesh, uniforms: MeshUniforms(opacity: overlay.previewOpacity, depthBias: 0.003))
        drawSolid(part, scene, lineScale: lineScale, on: encoder)
        draw(mesh.glass.map { (0, $0) }, [part], of: scene, lineScale: lineScale, on: encoder)
        movingTiles += movingTiles(of: mesh, in: scene.frame.project)
        mesh.buffers.forEach(memory.retire)
    }

    // MARK: Moving tiles

    /// How far away the picture is that a moving tile shows.
    private func shift(_ moving: Int?, of sheet: UUID, in frame: SceneFrame) -> SIMD2<Float> {
        guard let moving, let pictures = frame.pictures[sheet], pictures.indices.contains(moving), pictures[moving] > 0,
              let ways = textures[sheet]?.texture.tiles.moving[moving].ways, pictures[moving] <= ways.count else { return .zero }
        return ways[pictures[moving] - 1]
    }

    private func movingTiles(of mesh: SceneMesh, in project: Project) -> [MovingTile] {
        mesh.batches.compactMap { batch in batch.moving.flatMap { project.sheet(batch.sheet)?.moving[$0] } }
    }

    // MARK: Glass

    /// Everything that lets light through, from back to front.
    private func drawGlass(_ scene: Scene, lineScale: Float, on encoder: MTLRenderCommandEncoder) {
        let camera = scene.frame.camera
        var faces: [(part: Int, face: SceneMesh.GlassFace, depth: Float)] = []
        for (index, part) in scene.parts.enumerated() {
            for face in part.mesh.glass {
                let center = part.uniforms.transform.transform(point: face.joint.map { scene.joints[part.firstJoint + $0].transform(point: face.center) } ?? face.center)
                faces.append((index, face, camera.isOrthographic ? dot(center, camera.back) : -simd_distance(center, camera.position)))
            }
        }
        faces.sort { $0.depth < $1.depth }
        draw(faces.map { ($0.part, $0.face) }, scene.parts, of: scene, lineScale: lineScale, on: encoder)
    }

    /// Draws sorted faces, with as many as possible at once.
    private func draw(
        _ faces: [(part: Int, face: SceneMesh.GlassFace)], _ parts: [Part], of scene: Scene, lineScale: Float, on encoder: MTLRenderCommandEncoder
    ) {
        guard !faces.isEmpty else { return }
        var corners: [UInt32] = [], runs: [(first: Int, corners: Range<Int>)] = []
        corners.reserveCapacity(faces.count * 6)
        for (index, item) in faces.enumerated() {
            let start = corners.count
            SceneMesh.add(item.face.index, isTriangle: item.face.isTriangle) { corners.append($0) }
            if let run = runs.last, faces[run.first].part == item.part, faces[run.first].face.sheet == item.face.sheet, faces[run.first].face.moving == item.face.moving {
                runs[runs.count - 1].corners = run.corners.lowerBound..<corners.count
            } else {
                runs.append((index, start..<corners.count))
            }
        }
        guard let order = memory.store(corners) else { return }
        encoder.setRenderPipelineState(pipelines.glass)
        encoder.setDepthStencilState(pipelines.depthRead)
        encoder.setFragmentTexture(shadows.shadow, index: 1)
        for run in runs {
            let part = parts[faces[run.first].part]
            guard let sheet = textures[faces[run.first].face.sheet]?.texture, let glass = sheet.glass else { continue }
            var uniforms = part.uniforms
            uniforms.edgeWidth = lineScale * 0.5
            uniforms.tileSize = Float(sheet.tileSize)
            uniforms.shift = shift(faces[run.first].face.moving, of: faces[run.first].face.sheet, in: scene.frame)
            shine(faces[run.first].face.sheet, &uniforms, on: encoder)
            bind(part, joints: scene.jointPlace, on: encoder)
            encoder.setVertexBytes(&uniforms, length: MemoryLayout<MeshUniforms>.stride, index: 2)
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout<MeshUniforms>.stride, index: 2)
            encoder.setFragmentTexture(glass, index: 0)
            encoder.drawIndexedPrimitives(
                type: .triangle, indexCount: run.corners.count, indexType: .uint32, indexBuffer: order.buffer,
                indexBufferOffset: order.offset + run.corners.lowerBound * MemoryLayout<UInt32>.stride)
        }
    }

    // MARK: Helpers

    /// Draws the parts of an overlay as one: everything of a kind, before the next kind begins.
    private func draw(_ parts: [SceneOverlay], onTop: Bool, on encoder: MTLRenderCommandEncoder) {
        typealias Stored = (place: FrameMemory.Place, count: Int)
        func store<Element>(_ kind: (SceneOverlay) -> [Element]) -> [Stored] {
            parts.compactMap { part in
                let elements = kind(part)
                return memory.store(elements).map { ($0, elements.count) }
            }
        }
        func draw(_ stored: [Stored], _ pipeline: MTLRenderPipelineState, areCorners: Bool = false) {
            guard !stored.isEmpty else { return }
            encoder.setRenderPipelineState(pipeline)
            for (place, count) in stored {
                encoder.setVertexBuffer(place.buffer, offset: place.offset, index: 0)
                encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: areCorners ? count : 6, instanceCount: areCorners ? 1 : count)
            }
        }
        draw(store { onTop ? $0.topSolids : $0.solids }, pipelines.triangles, areCorners: true)
        // The rims come first, so that they never cover a line.
        let lines = store { onTop ? $0.topLines : $0.lines }
        for var isRim in [1, 0] as [Int32] {
            encoder.setVertexBytes(&isRim, length: 4, index: 2)
            draw(lines, pipelines.lines)
        }
        draw(store { onTop ? $0.topPoints : $0.points }, pipelines.points)
        guard !onTop, case let numbers = store(\.digits), !numbers.isEmpty, let digits else { return }
        encoder.setFragmentTexture(digits, index: 0)
        for isRim in [1, 0] as [Int32] {
            var uniforms = DigitUniforms(size: CanvasDigits.shared.size, count: Float(CanvasDigits.shared.count), isRim: isRim)
            encoder.setVertexBytes(&uniforms, length: MemoryLayout<DigitUniforms>.stride, index: 2)
            draw(numbers, pipelines.digits)
        }
    }

    /// Everything behind the model, and only where nothing solid covers it.
    ///
    /// The shadow and the grid are part of it, unless the model reaches below the floor or is seen from below. Then they
    /// have to be drawn on top of it.
    private func drawSetting(_ scene: Scene, on encoder: MTLRenderCommandEncoder) {
        let frame = scene.frame, colors = frame.colors, camera = frame.camera
        let isAbove = camera.isOrthographic ? camera.back.y > 0.02 : camera.position.y > 0.01
        let hasShadow = scene.showsGround && scene.light.contact.y == 0, hasGrid = frame.overlay.showsGrid && isAbove && scene.lowest > -0.001
        var floor = floor(frame)
        var setting = SettingUniforms(
            sky: colors.sky, horizon: colors.background, ground: colors.ground, pool: camera.visibleLength, hasShadow: hasShadow ? 1 : 0,
            hasGrid: hasGrid ? 1 : 0, shadow: colors.shadow, grid: floor)
        encoder.setRenderPipelineState(pipelines.setting)
        encoder.setFragmentBytes(&setting, length: MemoryLayout<SettingUniforms>.stride, index: 2)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)

        if scene.showsGround, !hasShadow {
            var tone = colors.shadow, edge = PictureEdge()
            encoder.setRenderPipelineState(pipelines.ground)
            encoder.setFragmentBytes(&tone, length: MemoryLayout<SIMD4<Float>>.stride, index: 2)
            encoder.setFragmentBytes(&edge, length: MemoryLayout<PictureEdge>.stride, index: 4)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6)
        }
        if frame.overlay.showsGrid, !hasGrid { draw(&floor, on: encoder) }
    }

    /// Everything that the ground needs in a pass of its own, next to `bindView`. The image shows an area of the picture.
    func bindGround(_ scene: Scene, tone: SIMD4<Float>, fade: Float, area: CGRect, of size: CGSize, on encoder: MTLRenderCommandEncoder) {
        var tone = tone, edge = PictureEdge(origin: -SIMD2(Float(area.minX), Float(area.minY)), size: SIMD2(Float(size.width), Float(size.height)), fade: fade)
        encoder.setFragmentBytes(&tone, length: MemoryLayout<SIMD4<Float>>.stride, index: 2)
        encoder.setFragmentBytes(&edge, length: MemoryLayout<PictureEdge>.stride, index: 4)
        var view = scene.mapView
        encoder.setFragmentBytes(&view, length: MemoryLayout<ViewUniforms>.stride, index: 3)
        encoder.setFragmentTextures(scene.occlusion.maps + [shadows.contact], range: 2..<6)
        encoder.setFragmentTexture(scene.occlusion.glow.lamps ?? glow.dark, index: 7)
        encoder.setFragmentTextures([shadows.shadow, shadows.low], range: 8..<10)
    }

    /// Tells shaders what a part of a picture shows, in as many pixels as it covers.
    func bindView(_ scene: Scene, area: CGRect, of size: CGSize, tones: Float = 0, on encoder: MTLRenderCommandEncoder) {
        var uniforms = uniforms(for: scene, window: scene.window.part(area, in: size), width: Int(area.width), height: Int(area.height), lineScale: 1)
        uniforms.tones = tones
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<SceneUniforms>.stride, index: 1)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<SceneUniforms>.stride, index: 1)
    }

    /// Lays the light in the air over a finished picture.
    func drawHalo(_ scene: Scene, keepsEmpty: Bool, tones: Float, width: Int, height: Int, on encoder: MTLRenderCommandEncoder) {
        guard !scene.lamps.isEmpty else { return }
        let pipeline = keepsEmpty ? pipelines.glow.innerHalo : pipelines.glow.pictureHalo
        scene.occlusion.glow.encodeHalo(pipeline, width: width, height: height, night: scene.frame.night, tones: tones, on: encoder)
    }

    // MARK: Grids

    /// Shows the part of a grid around a place, and less of it the farther away it is.
    private func grid(
        _ frame: SceneFrame, origin: SIMD3<Float>, right: SIMD3<Float>, up: SIMD3<Float>, color: SIMD4<Float>, around focus: SIMD3<Float>, reach: Float
    ) -> GridUniforms {
        let normal = cross(right, up)
        return GridUniforms(
            origin: SIMD4(origin, 1), right: SIMD4(right, 0), up: SIMD4(up, 0), center: SIMD4(focus - normal * dot(focus - origin, normal), 1),
            focus: SIMD4(focus, 1), lineColor: color, extent: reach * 2.4, reach: reach, axisLength: frame.camera.visibleLength,
            tilesPerUnit: 1 / max(frame.gridLength, 0.001))
    }

    private func draw(_ grid: inout GridUniforms, on encoder: MTLRenderCommandEncoder) {
        encoder.setRenderPipelineState(pipelines.grid)
        encoder.setVertexBytes(&grid, length: MemoryLayout<GridUniforms>.stride, index: 0)
        encoder.setFragmentBytes(&grid, length: MemoryLayout<GridUniforms>.stride, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6)
    }

    /// Like in fog, less is left to see the farther away it is from the viewer. Without perspective nothing is far away,
    /// so only the edge of a very wide area fades.
    private func sight(_ camera: OrbitCamera) -> (viewer: SIMD3<Float>, reach: Float) {
        camera.isOrthographic ? (camera.target, camera.visibleLength * 4) : (camera.position, camera.distance * 2)
    }

    /// The floor is always there and never moves.
    private func floor(_ frame: SceneFrame) -> GridUniforms {
        let (viewer, reach) = sight(frame.camera), colors = frame.colors
        var floor = grid(
            frame, origin: .zero, right: .right, up: -.forward, color: colors.grid,
            around: frame.camera.isOrthographic ? viewer * SIMD3(1, 0, 1) : viewer, reach: reach)
        floor.rightColor = colors.axis(0).opacity(0.5)
        floor.upColor = colors.axis(2).opacity(0.5)
        floor.isFloor = 1
        if frame.plane.isFloor, frame.snapStep > 0 { floor.stepsPerUnit = 1 / frame.snapStep }
        return floor
    }

    /// Walls, and the plane that tiles are drawn on when it is not the floor.
    private func drawPlanes(_ frame: SceneFrame, on encoder: MTLRenderCommandEncoder) {
        let camera = frame.camera, colors = frame.colors
        if frame.showsVerticalGrid {
            let (viewer, reach) = sight(camera)
            for right in [SIMD3<Float>.right, .forward] {
                var wall = grid(frame, origin: .zero, right: right, up: .up, color: colors.grid.opacity(0.5), around: viewer, reach: reach)
                wall.belowFloor = 0
                draw(&wall, on: encoder)
            }
        }
        for (plane, opacity) in [(frame.fadingPlane, frame.fadingPlaneOpacity), (frame.plane, frame.planeOpacity)] {
            guard let plane, !plane.isFloor, opacity > 0.01 else { continue }
            // It is there wherever people look, however far that is from the middle of the world. Farther away, more of it fits into the view.
            let axes = plane.axes(facing: camera), normal = plane.normal, middle = plane.middle(of: camera)
            let depth = camera.isOrthographic ? 1 : max(simd_distance(middle, camera.position) / camera.distance, 1)
            // Lines of planes that follow the axes meet those of the floor.
            let origin = plane.orientation == .surface ? plane.origin : normal * plane.height
            var pane = grid(
                frame, origin: origin, right: axes.right, up: axes.up, color: colors.accent.opacity(0.55 * opacity), around: middle,
                reach: camera.visibleLength * 0.65 * depth)
            pane.paneColor = colors.accent.opacity(0.05 * opacity)
            pane.belowFloor = 0.4
            if frame.snapStep > 0 { pane.stepsPerUnit = 1 / frame.snapStep }
            draw(&pane, on: encoder)
        }
    }

    // MARK: Resources

    private func sheetTextures(of project: Project) -> [(id: UUID, texture: SheetTexture)] {
        project.sheets.compactMap { sheet in textures[sheet.id].map { (sheet.id, $0.texture) } }
    }

    private func mesh(for layer: ModelLayer, of body: SceneBody, in project: Project) -> SceneMesh? {
        bones[body.object, default: Listed()].update(body.bones)
        let key = MeshKey(mesh: layer.mesh.revision, joints: bones[body.object]!.revision, sheets: surfaces.revision), cached = meshes[layer.id]
        if let cached, cached.key == key { return cached.mesh }
        let numbers = Dictionary(uniqueKeysWithValues: body.bones.enumerated().map { (Int32($1), UInt16($0)) })
        let old = cached.flatMap { $0.key.joints == key.joints && $0.key.sheets == key.sheets ? $0.mesh : nil }
        let mesh = SceneMesh(layer.mesh, joints: numbers, sheets: sheetTextures(of: project), memory: memory, after: old)
        meshes[layer.id] = (key, mesh)
        for buffer in cached?.mesh?.buffers ?? [] where !(mesh?.buffers.contains { $0 === buffer } ?? false) { memory.retire(buffer) }
        return mesh
    }

    /// How many tiles are below each one of a layer, for the graphics chip.
    private func levels(of layer: (id: UUID, mesh: Mesh), number: Int) -> MTLBuffer? {
        let known = levels[layer.id], next = tileLevels.levels(ofLayer: number), count = layer.mesh.faces.count
        if let known, known.revision == next?.revision, known.buffer.length >= count { return known.buffer }
        if let known { memory.retire(known.buffer) }
        levels[layer.id] = nil
        guard let next, let buffer = memory.buffer(length: max(count, next.values.count)) else { return nil }
        // Tiles that nobody has looked at yet lie on nothing.
        buffer.contents().initializeMemory(as: UInt8.self, repeating: 0, count: buffer.length)
        next.values.withUnsafeBytes { buffer.contents().copyMemory(from: $0.baseAddress!, byteCount: $0.count) }
        levels[layer.id] = (next.revision, buffer)
        return buffer
    }

    private func update(_ sheet: Sheet, commands: MTLCommandBuffer) {
        let key = SheetKey(sheet, places: shownTextures.revision(of: sheet.id)), cached = textures[sheet.id]
        if let cached, cached.key == key { return }
        let image = shownTextures.picture(of: sheet), hasPieces = meshes.values.contains { $0.mesh?.hasPieces == true }
        // A stroke only changes a few pixels at a time.
        if var cached, cached.key.tileSize == key.tileSize, let area = image.area(changedSince: cached.image) {
            let before = cached.texture.tiles
            if let change = cached.texture.update(image, in: area, on: pipelines, commands: commands) {
                (cached.key, cached.image) = (key, image.revision)
                cached.texture.move(sheet.moving)
                if !change.isSolid { cached.holes = Revision() }
                if cached.texture.tiles != before || hasPieces && change.isLess { cached.surfaces = Revision() }
                textures[sheet.id] = cached
                return
            }
        }
        guard let texture = SheetTexture(sheet, showing: image, on: pipelines, commands: commands) else { return }
        var result = CachedTexture(key: key, image: image.revision, texture: texture)
        if let cached, cached.key.tileSize == key.tileSize, cached.texture.tiles == texture.tiles, !hasPieces || cached.texture.opaque == texture.opaque {
            result.surfaces = cached.surfaces
        }
        textures[sheet.id] = result
    }

    private func prune(_ project: Project) {
        if meshes.count > project.objects.reduce(0, { $0 + $1.layers.count }) {
            let live = Set(project.objects.flatMap { $0.layers.map(\.id) })
            meshes = meshes.filter { live.contains($0.key) }
            levels = levels.filter { live.contains($0.key) }
        }
        if bones.count > project.objects.count {
            let live = Set(project.objects.map(\.id))
            bones = bones.filter { live.contains($0.key) }
        }
        if textures.count > project.sheets.count {
            let live = Set(project.sheets.map(\.id))
            textures = textures.filter { live.contains($0.key) }
        }
    }
}
