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
    var tones: Float = 0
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
    var lastLevel: Float = 0
}

private nonisolated struct GridUniforms {
    var origin: SIMD4<Float>
    var right: SIMD4<Float>
    var up: SIMD4<Float>
    var center: SIMD4<Float>
    var viewer: SIMD4<Float>
    var lineColor: SIMD4<Float>
    var rightColor = SIMD4<Float>.zero
    var upColor = SIMD4<Float>.zero
    var extent: Float
    var fog: Float
    var axisLength: Float
    var tilesPerUnit: Float
    var stepsPerUnit: Float = 0
    var isWall: Float = 0
}

private nonisolated struct BackdropUniforms {
    var sky: SIMD4<Float>
    var horizon: SIMD4<Float>
    var ground: SIMD4<Float>
    var pool: SIMD4<Float>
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
    /// The canvas and a picture inside it each have their own view.
    private let canvasOcclusion: OcclusionMap
    let pictureOcclusion: OcclusionMap
    /// Kept from one picture to the next, because a preview draws many of the same size.
    var layerTarget: ModelLayerTarget?
    private var framedPicture: MTLTexture?

    private struct CachedMesh {
        var revision: Revision
        var joints: [Int]
        var sheets: [UUID]
        var mesh: SceneMesh?
    }

    private struct CachedTexture {
        var key: [AnyHashable]
        var tileSize: Int
        var revision: Revision
        var texture: SheetTexture
    }

    /// The faces of a layer with pixels that let light through.
    private struct CachedGlass {
        var revision: Revision
        var sheets: [AnyHashable]
        var faces: [GlassFace]
    }

    private struct GlassFace {
        var index: UInt32
        var sheet: UUID
        var center: SIMD3<Float>
        var bone: Int32
    }

    private var meshes: [UUID: CachedMesh] = [:]
    private var textures: [UUID: CachedTexture] = [:]
    private var glass: [UUID: CachedGlass] = [:]

    init?() {
        guard let pipelines = RenderPipelines.shared, let queue = pipelines.device.makeCommandQueue(), let shadows = ShadowMaps(pipelines),
              let canvasOcclusion = OcclusionMap(pipelines), let pictureOcclusion = OcclusionMap(pipelines) else { return nil }
        (self.pipelines, self.queue, self.shadows, self.canvasOcclusion, self.pictureOcclusion) = (pipelines, queue, shadows, canvasOcclusion, pictureOcclusion)
    }

    func makeCommandBuffer() -> MTLCommandBuffer? { queue.makeCommandBuffer() }

    // MARK: Preparing

    /// One layer the way it is drawn in this image.
    fileprivate struct Part {
        var layer: Int
        var mesh: SceneMesh
        var uniforms: MeshUniforms
    }

    /// A scene that is ready to be drawn, whole or in pieces.
    struct Scene {
        fileprivate var frame: SceneFrame
        fileprivate var parts: [Part]
        fileprivate var joints: [simd_float4x4]
        fileprivate var jointBuffer: MTLBuffer
        fileprivate var light: LightUniforms
        fileprivate var window: SceneWindow
        /// The view that the occlusion map shows. It can reach beyond the window.
        fileprivate var mapWindow: SceneWindow
        fileprivate var mapView: ViewUniforms
        fileprivate var occlusion: OcclusionMap
        fileprivate var hasMaps: Bool
        fileprivate(set) var showsGround: Bool
    }

    /// Uploads what has changed and draws the maps that light needs. The margin is for windows that cut through the model.
    func prepare(_ frame: SceneFrame, width: Int, height: Int, mapScale: Float, mapMargin: Float = 0, isPicture: Bool = false, commands: MTLCommandBuffer) -> Scene? {
        var frame = frame
        frame.addOtherObjects()
        let project = frame.project
        for sheet in project.sheets { update(sheet, commands: commands) }
        prune(project)

        let joints = frame.bones ?? project.skeleton.bones.map { _ in .identity }
        guard let jointBuffer = pipelines.buffer(joints.isEmpty ? [.identity] : joints) else { return nil }
        let weightJoint = project.skeleton.index(of: frame.overlay.weightBone).map { Int32($0) } ?? -1
        var parts: [Part] = [], bounds = Bounds(), rest = Bounds()
        for (index, layer) in project.layers.enumerated() where layer.isVisible {
            guard let mesh = mesh(for: layer, in: project) else { continue }
            var uniforms = MeshUniforms(transform: frame.layerTransforms[layer.id] ?? .identity, weightJoint: weightJoint)
            uniforms.hasJoints = mesh.hasJoints ? 1 : 0
            // Where two layers have the same surface, the upper one shows.
            uniforms.depthBias = Float(index) / Float(project.layers.count) * 0.0015
            if let focused = frame.focusedLayer, focused != layer.id { uniforms.opacity = 0.35 }
            if frame.edgeOpacity > 0 { uniforms.edgeColor = frame.colors.label.opacity(frame.edgeOpacity) }
            bounds.add(mesh.bounds(moved: uniforms.transform, joints: joints))
            rest.add(mesh.rest)
            parts.append(Part(layer: index, mesh: mesh, uniforms: uniforms))
        }

        let window = frame.window ?? SceneWindow(aspect: Float(width) / Float(max(height, 1)))
        let mapWindow = window.expanded(by: mapMargin), mapSize = SIMD2(Float(width), Float(height)) * mapScale * (1 + 2 * mapMargin)
        let mapWidth = max(Int(mapSize.x), 1), mapHeight = max(Int(mapSize.y), 1)
        // The floor of the grid, or the lowest point of a model that reaches below it.
        let ground = min(rest.low.y, project.sceneToCanvas.translation.y)
        let light = LightUniforms(frame.light, around: bounds, ground: ground)
        var scene = Scene(
            frame: frame, parts: parts, joints: joints, jointBuffer: jointBuffer, light: light, window: window, mapWindow: mapWindow,
            mapView: ViewUniforms(frame.camera, window: mapWindow, width: mapWidth, height: mapHeight),
            occlusion: isPicture ? pictureOcclusion : canvasOcclusion,
            hasMaps: frame.isLit && !bounds.isEmpty, showsGround: false)
        guard scene.hasMaps else { return scene }

        scene.showsGround = frame.showsGround && frame.light.castsShadows
            && (frame.camera.isOrthographic ? frame.camera.back.y > 0.02 : frame.camera.position.y > ground)
        for index in scene.parts.indices { scene.parts[index].uniforms.isGrounded = 1 }
        let key = SolidKey(
            parts: scene.parts.map { .init(mesh: project.layers[$0.layer].mesh.revision, matrix: $0.uniforms.transform) },
            joints: scene.parts.contains { $0.mesh.hasJoints } ? joints : [],
            sheets: project.sheets.map(\.contentKey), light: light)
        shadows.update(for: key, height: bounds.high.y - ground, commands: commands) { draw(scene, into: $0, glassForShadows: true) }
        var uniforms = uniforms(for: scene, window: mapWindow, width: mapWidth, height: mapHeight, lineScale: 1)
        scene.occlusion.update(
            for: key, camera: frame.camera, window: mapWindow, uniforms: &uniforms, shadow: shadows.shadow,
            showsGround: scene.showsGround, commands: commands) { draw(scene, into: $0, glassForShadows: false) }
        return scene
    }

    private func uniforms(for scene: Scene, window: SceneWindow, width: Int, height: Int, lineScale: Float) -> SceneUniforms {
        let camera = scene.frame.camera
        var uniforms = SceneUniforms(
            viewProjection: window.matrix * camera.projectionMatrix(aspect: window.viewAspect) * camera.viewMatrix,
            view: ViewUniforms(camera, window: window, width: width, height: height), light: scene.light,
            viewport: SIMD2(Float(width), Float(height)), lineScale: lineScale, lighting: scene.frame.isLit ? 1 : 0, depthUnit: camera.depthUnit)
        // This image may be a piece of the area that the maps show.
        let whole = scene.mapWindow, size = scene.mapView.size
        let low = (window.center - SIMD2(1, -1) / window.scale - whole.center) * whole.scale
        let share = whole.scale / window.scale
        uniforms.occlusionArea = SIMD4((low.x + 1) / 2 * size.x, (1 - low.y) / 2 * size.y, share.x * size.x / Float(width), share.y * size.y / Float(height))
        return uniforms
    }

    // MARK: Drawing

    func draw(_ frame: SceneFrame, in view: MTKView) {
        guard let commands = queue.makeCommandBuffer() else { return }
        draw(frame, size: view.drawableSize, scale: Float(view.contentScaleFactor), commands: commands) { view.currentRenderPassDescriptor }
        if let drawable = view.currentDrawable { commands.present(drawable) }
        commands.commit()
    }

    /// Draws everything that the canvas shows. The pass is only asked for once all maps are on their way, because a screen can make it wait.
    func draw(_ frame: SceneFrame, size: CGSize, scale: Float, commands: MTLCommandBuffer, into pass: () -> MTLRenderPassDescriptor?) {
        let width = Int(size.width), height = Int(size.height)
        guard width > 0, height > 0 else { return }
        let picture = frame.picture.flatMap { self.picture($0, of: frame, in: size, scale: scale) }
        guard let scene = prepare(frame, width: width, height: height, mapScale: scale > 1 ? 0.5 : 1, commands: commands),
              let pass = pass(), let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return }
        encode(scene, width: width, height: height, lineScale: scale, into: encoder)
        if let framed = frame.picture, let picture { drawPicture(picture, framed, scale: scale, colors: frame.colors, on: encoder) }
        encoder.endEncoding()
    }

    /// Finishes the picture that covers a part of the canvas.
    private func picture(_ framed: FramedPicture, of frame: SceneFrame, in size: CGSize, scale: Float) -> MTLTexture? {
        var frame = frame
        frame.window = SceneWindow(area: framed.area, in: CGSize(width: size.width / CGFloat(scale), height: size.height / CGFloat(scale)))
        frame.overlay = SceneOverlay()
        let pixels = framed.pixelSize ?? (Int((Float(framed.area.width) * scale).rounded()), Int((Float(framed.area.height) * scale).rounded()))
        if framedPicture?.width != pixels.width || framedPicture?.height != pixels.height {
            framedPicture = pipelines.texture(Self.colorFormat, width: pixels.width, height: pixels.height)
        }
        return compose(frame, framed.style, width: pixels.width, height: pixels.height, detail: framed.pixelSize == nil ? 1 : 2, into: framedPicture)?.texture
    }

    /// Draws a prepared scene, or the part of it that a window shows. Pictures get the model alone.
    func encode(_ scene: Scene, window: SceneWindow? = nil, width: Int, height: Int, lineScale: Float, tones: Float = 0, isPicture: Bool = false, into encoder: MTLRenderCommandEncoder) {
        let frame = scene.frame
        var uniforms = uniforms(for: scene, window: window ?? scene.window, width: width, height: height, lineScale: lineScale)
        uniforms.tones = tones
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<SceneUniforms>.stride, index: 1)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<SceneUniforms>.stride, index: 1)
        encoder.setFrontFacing(.counterClockwise)
        var mapView = scene.mapView
        encoder.setFragmentBytes(&mapView, length: MemoryLayout<ViewUniforms>.stride, index: 3)
        let occlusion = scene.occlusion
        encoder.setFragmentTextures([shadows.shadow, occlusion.openness, occlusion.depth, occlusion.normals, shadows.contact], range: 1..<6)

        if !isPicture {
            encoder.setDepthStencilState(pipelines.depthOff)
            drawBackdrop(scene, on: encoder)
        }
        for part in scene.parts { drawSolid(part, scene, lineScale: lineScale, on: encoder) }
        encoder.setDepthStencilState(pipelines.depthRead)
        if scene.showsGround, !isPicture { drawGround(frame.colors, on: encoder) }
        if frame.overlay.showsGrid { drawGrids(frame, on: encoder) }
        drawGlass(scene, lineScale: lineScale, on: encoder)
        drawPreview(scene, lineScale: lineScale, on: encoder)

        encoder.setDepthStencilState(pipelines.depthRead)
        draw(frame.overlay.solids, frame.overlay.lines, frame.overlay.points, on: encoder)
        encoder.setDepthStencilState(pipelines.depthOff)
        draw(frame.overlay.topSolids, frame.overlay.topLines, frame.overlay.topPoints, on: encoder)
    }

    private func drawSolid(_ part: Part, _ scene: Scene, lineScale: Float, on encoder: MTLRenderCommandEncoder) {
        bind(part.mesh, joints: scene.jointBuffer, on: encoder)
        var uniforms = part.uniforms
        uniforms.edgeWidth = lineScale * 0.5
        if uniforms.opacity < 1 {
            encoder.setRenderPipelineState(pipelines.ghost)
            encoder.setDepthStencilState(pipelines.depthWrite)
            draw(part.mesh, &uniforms, on: encoder)
        }
        encoder.setRenderPipelineState(pipelines.solid)
        encoder.setDepthStencilState(uniforms.opacity < 1 ? pipelines.depthRead : pipelines.depthWrite)
        draw(part.mesh, &uniforms, on: encoder)
    }

    /// Faces that are about to be placed. They hide each other, but nothing else.
    private func drawPreview(_ scene: Scene, lineScale: Float, on encoder: MTLRenderCommandEncoder) {
        let overlay = scene.frame.overlay, project = scene.frame.project
        guard let preview = overlay.preview, let mesh = SceneMesh(preview, joints: [:], sheets: project.sheets, device: device) else { return }
        let uniforms = MeshUniforms(opacity: overlay.previewOpacity, depthBias: 0.003)
        drawSolid(Part(layer: 0, mesh: mesh, uniforms: uniforms), scene, lineScale: lineScale, on: encoder)
        let faces = glassFaces(preview, in: project)
        draw(faces.map { (0, $0) }, [Part(layer: 0, mesh: mesh, uniforms: uniforms)], joints: scene.jointBuffer, lineScale: lineScale, on: encoder)
    }

    private func bind(_ mesh: SceneMesh, joints: MTLBuffer, on encoder: MTLRenderCommandEncoder) {
        encoder.setVertexBuffer(mesh.faces, offset: 0, index: 0)
        encoder.setVertexBuffer(joints, offset: 0, index: 3)
        encoder.setVertexBuffer(mesh.points, offset: 0, index: 4)
    }

    private func draw(_ mesh: SceneMesh, _ uniforms: inout MeshUniforms, on encoder: MTLRenderCommandEncoder) {
        for batch in mesh.batches {
            guard let sheet = textures[batch.sheet]?.texture else { continue }
            uniforms.lastLevel = sheet.lastLevel
            encoder.setVertexBytes(&uniforms, length: MemoryLayout<MeshUniforms>.stride, index: 2)
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout<MeshUniforms>.stride, index: 2)
            encoder.setFragmentTexture(sheet.solid, index: 0)
            encoder.setVertexBuffer(batch.order, offset: 0, index: 5)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: batch.count * 6)
        }
    }

    /// Only the shape of the model, for the maps that light needs.
    private func draw(_ scene: Scene, into encoder: MTLRenderCommandEncoder, glassForShadows: Bool) {
        for part in scene.parts {
            bind(part.mesh, joints: scene.jointBuffer, on: encoder)
            var uniforms = part.uniforms
            encoder.setVertexBytes(&uniforms, length: MemoryLayout<MeshUniforms>.stride, index: 2)
            for batch in part.mesh.batches {
                guard let sheet = textures[batch.sheet]?.texture else { continue }
                encoder.setFragmentTexture(sheet.solid, index: 0)
                if glassForShadows {
                    var hasGlass: Int32 = sheet.glass == nil ? 0 : 1
                    encoder.setFragmentBytes(&hasGlass, length: 4, index: 0)
                    encoder.setFragmentTexture(sheet.glass ?? sheet.solid, index: 1)
                }
                encoder.setVertexBuffer(batch.order, offset: 0, index: 5)
                encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: batch.count * 6)
            }
        }
    }

    // MARK: Glass

    private func drawGlass(_ scene: Scene, lineScale: Float, on encoder: MTLRenderCommandEncoder) {
        let project = scene.frame.project, camera = scene.frame.camera
        guard textures.values.contains(where: { $0.texture.glass != nil }) else { return }
        var faces: [(part: Int, face: GlassFace, depth: Float)] = []
        for (index, part) in scene.parts.enumerated() {
            for face in glassFaces(of: project.layers[part.layer], in: project) {
                let joint = project.skeleton.index(of: face.bone < 0 ? nil : Int(face.bone)).map { scene.joints[$0] } ?? .identity
                let center = part.uniforms.transform.transform(point: joint.transform(point: face.center))
                faces.append((index, face, camera.isOrthographic ? dot(center, camera.back) : -simd_distance(center, camera.position)))
            }
        }
        faces.sort { $0.depth < $1.depth }
        draw(faces.map { ($0.part, $0.face) }, scene.parts, joints: scene.jointBuffer, lineScale: lineScale, on: encoder)
    }

    /// Draws sorted faces, with as many as possible at once.
    private func draw(_ faces: [(part: Int, face: GlassFace)], _ parts: [Part], joints: MTLBuffer, lineScale: Float, on encoder: MTLRenderCommandEncoder) {
        guard let order = pipelines.buffer(faces.map(\.face.index)) else { return }
        encoder.setRenderPipelineState(pipelines.glass)
        encoder.setDepthStencilState(pipelines.depthRead)
        var start = 0
        while start < faces.count {
            let first = faces[start]
            let end = faces[start...].firstIndex { $0.part != first.part || $0.face.sheet != first.face.sheet } ?? faces.count
            defer { start = end }
            guard let sheet = textures[first.face.sheet]?.texture, let glass = sheet.glass else { continue }
            var uniforms = parts[first.part].uniforms
            uniforms.edgeWidth = lineScale * 0.5
            uniforms.lastLevel = sheet.lastLevel
            bind(parts[first.part].mesh, joints: joints, on: encoder)
            encoder.setVertexBytes(&uniforms, length: MemoryLayout<MeshUniforms>.stride, index: 2)
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout<MeshUniforms>.stride, index: 2)
            encoder.setFragmentTexture(glass, index: 0)
            encoder.setVertexBuffer(order, offset: start * MemoryLayout<UInt32>.stride, index: 5)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: (end - start) * 6)
        }
    }

    private func glassFaces(of layer: ModelLayer, in project: Project) -> [GlassFace] {
        let key: [AnyHashable] = project.sheets.flatMap { [AnyHashable($0.id)] + $0.contentKey }
        if let cached = glass[layer.id], cached.revision == layer.mesh.revision, cached.sheets == key { return cached.faces }
        let faces = glassFaces(layer.mesh, in: project)
        glass[layer.id] = CachedGlass(revision: layer.mesh.revision, sheets: key, faces: faces)
        return faces
    }

    private func glassFaces(_ mesh: Mesh, in project: Project) -> [GlassFace] {
        let sheets = Dictionary(uniqueKeysWithValues: project.sheets.compactMap { sheet in
            textures[sheet.id].flatMap { $0.texture.glass == nil ? nil : (sheet.id, $0.texture) }
        })
        guard !sheets.isEmpty else { return [] }
        return mesh.faces.enumerated().compactMap { index, face in
            guard let sheet = sheets[face.sheet] else { return nil }
            let area = face.uvBounds
            guard sheet.hasGlass(from: area.min, to: area.max) else { return nil }
            let first = mesh.vertices[face[0]]
            let strongest = (0..<4).max { first.weights[$0] < first.weights[$1] } ?? 0
            return GlassFace(index: UInt32(index), sheet: face.sheet, center: mesh.center(of: index), bone: first.isWeighted ? first.bones[strongest] : -1)
        }
    }

    // MARK: Helpers

    private func draw(_ triangles: [SolidVertex], _ lines: [LineInstance], _ points: [PointInstance], on encoder: MTLRenderCommandEncoder) {
        if let buffer = pipelines.buffer(triangles) {
            encoder.setRenderPipelineState(pipelines.triangles)
            encoder.setVertexBuffer(buffer, offset: 0, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: triangles.count)
        }
        if let buffer = pipelines.buffer(lines) {
            encoder.setRenderPipelineState(pipelines.lines)
            encoder.setVertexBuffer(buffer, offset: 0, index: 0)
            // The rims come first, so that they never cover a line.
            for var isRim in [1, 0] as [Int32] {
                encoder.setVertexBytes(&isRim, length: 4, index: 2)
                encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: lines.count)
            }
        }
        if let buffer = pipelines.buffer(points) {
            encoder.setRenderPipelineState(pipelines.points)
            encoder.setVertexBuffer(buffer, offset: 0, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: points.count)
        }
    }

    private func drawBackdrop(_ scene: Scene, on encoder: MTLRenderCommandEncoder) {
        let frame = scene.frame, colors = frame.colors
        var backdrop = BackdropUniforms(
            sky: colors.sky, horizon: colors.background, ground: colors.ground,
            pool: SIMD4(0, 0, 0, frame.camera.visibleLength))
        encoder.setRenderPipelineState(pipelines.backdrop)
        encoder.setFragmentBytes(&backdrop, length: MemoryLayout<BackdropUniforms>.stride, index: 2)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
    }

    private func drawGround(_ colors: CanvasColors, on encoder: MTLRenderCommandEncoder) {
        var tone = colors.shadow, fade: Float = 0
        encoder.setRenderPipelineState(pipelines.ground)
        encoder.setFragmentBytes(&tone, length: MemoryLayout<SIMD4<Float>>.stride, index: 2)
        encoder.setFragmentBytes(&fade, length: MemoryLayout<Float>.stride, index: 4)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6)
    }

    /// Everything that the ground needs in a pass of its own.
    func bindGround(_ scene: Scene, tone: SIMD4<Float>, fade: Float, tones: Float, width: Int, height: Int, on encoder: MTLRenderCommandEncoder) {
        var uniforms = uniforms(for: scene, window: scene.window, width: width, height: height, lineScale: 1), tone = tone, fade = fade
        uniforms.tones = tones
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<SceneUniforms>.stride, index: 1)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<SceneUniforms>.stride, index: 1)
        encoder.setFragmentBytes(&tone, length: MemoryLayout<SIMD4<Float>>.stride, index: 2)
        encoder.setFragmentBytes(&fade, length: MemoryLayout<Float>.stride, index: 4)
        encoder.setFragmentTextures([scene.occlusion.openness, scene.occlusion.depth, scene.occlusion.normals, shadows.contact], range: 2..<6)
    }

    /// The floor is always there and never moves. Walls and the plane that tiles are drawn on come on top.
    private func drawGrids(_ frame: SceneFrame, on encoder: MTLRenderCommandEncoder) {
        let camera = frame.camera, colors = frame.colors, plane = frame.plane
        let isOnFloor = plane.isFloor, steps = frame.snapStep > 0 ? 1 / frame.snapStep : 0
        encoder.setRenderPipelineState(pipelines.grid)

        func draw(origin: SIMD3<Float>, right: SIMD3<Float>, up: SIMD3<Float>, color: SIMD4<Float>, _ change: (inout GridUniforms) -> Void = { _ in }) {
            let normal = cross(right, up), viewer = camera.isOrthographic ? camera.target : camera.position
            let center = viewer - normal * dot(viewer - origin, normal)
            // Without perspective nothing is far away, so only the edge of a very wide area fades.
            let fog = camera.isOrthographic ? camera.visibleLength * 4 : camera.distance * 2
            var grid = GridUniforms(
                origin: SIMD4(origin, 1), right: SIMD4(right, 0), up: SIMD4(up, 0), center: SIMD4(center, 1),
                viewer: SIMD4(camera.isOrthographic ? center : viewer, 1), lineColor: color,
                extent: fog * 2.4, fog: fog, axisLength: camera.visibleLength, tilesPerUnit: 1 / max(frame.tileLength, 0.01))
            change(&grid)
            encoder.setVertexBytes(&grid, length: MemoryLayout<GridUniforms>.stride, index: 0)
            encoder.setFragmentBytes(&grid, length: MemoryLayout<GridUniforms>.stride, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6)
        }

        // The floor belongs to the scene, not to the object that is being edited.
        let scene = frame.project.sceneToCanvas
        draw(origin: scene.translation, right: scene.transform(direction: .right), up: scene.transform(direction: -.forward), color: colors.grid) {
            $0.rightColor = colors.axis(0).opacity(0.5)
            $0.upColor = colors.axis(2).opacity(0.5)
            if isOnFloor { $0.stepsPerUnit = steps }
        }
        if frame.showsVerticalGrid {
            for right in [SIMD3<Float>.right, .forward] {
                draw(origin: .zero, right: right, up: .up, color: colors.grid.opacity(0.5)) { $0.isWall = 1 }
            }
        }
        if !isOnFloor {
            let axes = plane.axes(facing: camera), normal = plane.normal
            // Lines of planes that follow the axes meet those of the floor.
            let origin = plane.orientation == .surface ? plane.origin : normal * dot(plane.origin, normal)
            draw(origin: origin, right: axes.right, up: axes.up, color: colors.accent.opacity(0.45)) { $0.stepsPerUnit = steps }
        }
    }

    // MARK: Resources

    private func mesh(for layer: ModelLayer, in project: Project) -> SceneMesh? {
        let bones = project.skeleton.bones.map(\.id), sheets = project.sheets.map(\.id)
        if let cached = meshes[layer.id], cached.revision == layer.mesh.revision, cached.joints == bones, cached.sheets == sheets { return cached.mesh }
        let joints = Dictionary(uniqueKeysWithValues: bones.enumerated().map { (Int32($1), UInt16($0)) })
        let mesh = SceneMesh(layer.mesh, joints: joints, sheets: project.sheets, device: device)
        meshes[layer.id] = CachedMesh(revision: layer.mesh.revision, joints: bones, sheets: sheets, mesh: mesh)
        return mesh
    }

    private func update(_ sheet: Sheet, commands: MTLCommandBuffer) {
        let key = sheet.contentKey
        let image = sheet.composite
        if let cached = textures[sheet.id], cached.tileSize == sheet.tileSize {
            if cached.key == key { return }
            // A stroke only changes a few pixels at a time.
            if let area = image.area(changedSince: cached.revision), cached.texture.update(image, in: area, commands: commands) {
                textures[sheet.id] = CachedTexture(key: key, tileSize: sheet.tileSize, revision: image.revision, texture: cached.texture)
                return
            }
        }
        guard let texture = SheetTexture(sheet, on: pipelines, commands: commands) else { return }
        textures[sheet.id] = CachedTexture(key: key, tileSize: sheet.tileSize, revision: image.revision, texture: texture)
    }

    private func prune(_ project: Project) {
        if meshes.count > project.layers.count || glass.count > project.layers.count {
            let live = Set(project.layers.map(\.id))
            meshes = meshes.filter { live.contains($0.key) }
            glass = glass.filter { live.contains($0.key) }
        }
        if textures.count > project.sheets.count {
            let live = Set(project.sheets.map(\.id))
            textures = textures.filter { live.contains($0.key) }
        }
    }
}
