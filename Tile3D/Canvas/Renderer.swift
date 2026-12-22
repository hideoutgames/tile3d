import CoreGraphics
import MetalKit
import simd

/// A cut out part of a larger view, in the coordinates that the graphics chip uses.
nonisolated struct SceneWindow {
    /// Width divided by height of the whole view.
    let viewAspect: Float
    let center: SIMD2<Float>
    let scale: SIMD2<Float>

    init(area: CGRect, in size: CGSize) {
        viewAspect = Float(size.width / max(size.height, 1))
        center = SIMD2(Float(area.midX / max(size.width, 1)) * 2 - 1, 1 - Float(area.midY / max(size.height, 1)) * 2)
        scale = SIMD2(Float(size.width / max(area.width, 1)), Float(size.height / max(area.height, 1)))
    }

    /// Moves and enlarges the cut out part until it fills the image.
    var matrix: simd_float4x4 {
        simd_float4x4(scale: SIMD3(scale, 1)) * simd_float4x4(translation: SIMD3(-center, 0))
    }
}

/// One image of the scene, described by values only.
struct SceneFrame {
    var project: Project
    var camera: OrbitCamera
    var plane: WorkPlane
    var overlay = SceneOverlay()
    var isLit = true
    /// Model space matrices per bone, in skeleton order. Nil at rest.
    var bones: [simd_float4x4]?
    var layerTransforms: [UUID: simd_float4x4] = [:]
    /// Layers other than these are dimmed when set.
    var focusedLayer: UUID?
    /// How strongly the edges of tiles are drawn, from 0 to 1.
    var edgeOpacity: Float = 0
    var tileLength: Float = 1
    var snapStep: Float = 0
    /// Draws only a part of the view.
    var window: SceneWindow?
    var colors: CanvasColors
}

extension SceneFrame {
    /// Shows the model in a pose instead of at rest.
    mutating func apply(_ pose: (TrackTarget) -> Pose) {
        if project.hasRig {
            bones = project.skeleton.skinMatrices { pose(.bone($0)) }
            for index in project.layers.indices { project.layers[index].mesh = RigidParts.mesh(of: project.layers[index]) }
        }
        layerTransforms = project.layerMatrices { pose(.layer($0)) }
    }
}

private nonisolated struct Uniforms {
    var viewProjection: simd_float4x4
    var cameraPosition: SIMD4<Float>
    var lightDirection: SIMD4<Float>
    var viewport: SIMD2<Float>
    var lineScale: Float
    var lighting: Float
    var depthUnit: Float
}

private nonisolated struct MeshVertex {
    var position: SIMD3<Float>
    var normal: SIMD3<Float>
    var uv: SIMD2<Float>
    var joints: SIMD4<UInt16>
    var weights: SIMD4<Float>
    var tint: SIMD4<UInt8>
}

private nonisolated struct MeshUniforms {
    var transform: simd_float4x4
    var opacity: Float = 1
    var weightJoint: Int32 = -1
    var backShade: Float = 0.25
    var depthBias: Float = 0
}

private nonisolated struct GridUniforms {
    var origin: SIMD4<Float>
    var right: SIMD4<Float>
    var up: SIMD4<Float>
    var center: SIMD4<Float>
    var lineColor: SIMD4<Float>
    var rightColor: SIMD4<Float>
    var upColor: SIMD4<Float>
    var extent: Float
    var tilesPerUnit: Float
    var stepsPerUnit: Float
}

@MainActor
final class Renderer {
    static let sampleCount = 4
    static let colorFormat = MTLPixelFormat.bgra8Unorm
    static let depthFormat = MTLPixelFormat.depth32Float

    let device: MTLDevice
    private let queue: MTLCommandQueue
    private let meshPipeline: MTLRenderPipelineState
    private let solidPipeline: MTLRenderPipelineState
    private let linePipeline: MTLRenderPipelineState
    private let pointPipeline: MTLRenderPipelineState
    private let gridPipeline: MTLRenderPipelineState
    private let depthWrite: MTLDepthStencilState
    private let depthRead: MTLDepthStencilState
    private let depthOff: MTLDepthStencilState

    private struct Batch {
        var sheet: UUID
        var buffer: MTLBuffer
        var count: Int
    }

    private struct CachedMesh {
        var key: [AnyHashable]
        var batches: [Batch]
        var edges: (buffer: MTLBuffer, count: Int)?
    }

    private struct CachedTexture {
        var key: [AnyHashable]
        var texture: MTLTexture
    }

    private var meshes: [UUID: CachedMesh] = [:]
    private var textures: [UUID: CachedTexture] = [:]

    init?() {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(),
              let library = device.makeDefaultLibrary() else { return nil }
        self.device = device
        self.queue = queue

        func pipeline(_ name: String) throws -> MTLRenderPipelineState {
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = library.makeFunction(name: name + "Vertex")
            descriptor.fragmentFunction = library.makeFunction(name: name + "Fragment")
            descriptor.rasterSampleCount = Self.sampleCount
            descriptor.depthAttachmentPixelFormat = Self.depthFormat
            let color = descriptor.colorAttachments[0]!
            color.pixelFormat = Self.colorFormat
            color.isBlendingEnabled = true
            color.sourceRGBBlendFactor = .sourceAlpha
            color.destinationRGBBlendFactor = .oneMinusSourceAlpha
            color.sourceAlphaBlendFactor = .one
            color.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            return try device.makeRenderPipelineState(descriptor: descriptor)
        }
        func depth(_ compare: MTLCompareFunction, write: Bool) -> MTLDepthStencilState {
            let descriptor = MTLDepthStencilDescriptor()
            descriptor.depthCompareFunction = compare
            descriptor.isDepthWriteEnabled = write
            return device.makeDepthStencilState(descriptor: descriptor)!
        }
        do {
            meshPipeline = try pipeline("mesh")
            solidPipeline = try pipeline("solid")
            linePipeline = try pipeline("line")
            pointPipeline = try pipeline("point")
            gridPipeline = try pipeline("grid")
        } catch {
            assertionFailure("Pipelines failed to build: \(error)")
            return nil
        }
        depthWrite = depth(.lessEqual, write: true)
        depthRead = depth(.lessEqual, write: false)
        depthOff = depth(.always, write: false)
    }

    // MARK: Drawing

    func draw(_ frame: SceneFrame, in view: MTKView) {
        guard let descriptor = view.currentRenderPassDescriptor, let drawable = view.currentDrawable,
              let commands = queue.makeCommandBuffer() else { return }
        let background = frame.colors.background
        descriptor.colorAttachments[0].clearColor = MTLClearColor(
            red: Double(background.x), green: Double(background.y), blue: Double(background.z), alpha: 1)
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: descriptor) else { return }
        encode(frame, size: view.drawableSize, scale: Float(view.contentScaleFactor), into: encoder)
        encoder.endEncoding()
        commands.present(drawable)
        commands.commit()
    }

    func makeCommandBuffer() -> MTLCommandBuffer? { queue.makeCommandBuffer() }

    func encode(_ frame: SceneFrame, size: CGSize, scale: Float, into encoder: MTLRenderCommandEncoder) {
        let aspect = frame.window?.viewAspect ?? Float(size.width / max(size.height, 1))
        let camera = frame.camera
        var uniforms = Uniforms(
            viewProjection: (frame.window?.matrix ?? .identity) * camera.projectionMatrix(aspect: aspect) * camera.viewMatrix,
            cameraPosition: SIMD4(camera.position, 1),
            // The light follows the viewer a little, so no side is ever fully dark.
            lightDirection: SIMD4(simd_normalize(SIMD3<Float>(0.35, 0.8, 0.45) + camera.back * 0.5), 0),
            viewport: SIMD2(Float(size.width), Float(size.height)),
            lineScale: scale,
            lighting: frame.isLit ? 1 : 0,
            depthUnit: camera.depthUnit)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)

        encoder.setFrontFacing(.counterClockwise)
        encoder.setRenderPipelineState(meshPipeline)
        encoder.setDepthStencilState(depthWrite)
        setBones(frame.bones ?? frame.project.skeleton.bones.map { _ in .identity }, on: encoder)

        let weightJoint = frame.project.skeleton.index(of: frame.overlay.weightBone).map { Int32($0) } ?? -1
        for layer in frame.project.layers where layer.isVisible {
            var mesh = MeshUniforms(transform: frame.layerTransforms[layer.id] ?? .identity, weightJoint: weightJoint)
            if let focused = frame.focusedLayer, focused != layer.id { mesh.opacity = 0.35 }
            draw(batches(for: layer, in: frame.project), mesh, project: frame.project, on: encoder)
        }
        prune(frame.project)

        if frame.edgeOpacity > 0, frame.bones == nil {
            encoder.setRenderPipelineState(linePipeline)
            encoder.setDepthStencilState(depthRead)
            for layer in frame.project.layers where layer.isVisible && frame.layerTransforms[layer.id] == nil {
                guard let edges = edges(of: layer, color: frame.colors.label.opacity(frame.edgeOpacity)) else { continue }
                encoder.setVertexBuffer(edges.buffer, offset: 0, index: 0)
                encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: edges.count)
            }
        }

        if frame.overlay.showsGrid { drawGrid(frame, on: encoder) }

        encoder.setDepthStencilState(depthRead)
        if let preview = frame.overlay.preview, !preview.isEmpty {
            encoder.setRenderPipelineState(meshPipeline)
            let mesh = MeshUniforms(transform: .identity, opacity: frame.overlay.previewOpacity, depthBias: 0.003)
            draw(makeBatches(preview, joints: [:], project: frame.project), mesh, project: frame.project, on: encoder)
        }
        draw(frame.overlay.solids, frame.overlay.lines, frame.overlay.points, on: encoder)
        encoder.setDepthStencilState(depthOff)
        draw(frame.overlay.topSolids, frame.overlay.topLines, frame.overlay.topPoints, on: encoder)
    }

    private func draw(_ batches: [Batch], _ uniforms: MeshUniforms, project: Project, on encoder: MTLRenderCommandEncoder) {
        var uniforms = uniforms
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<MeshUniforms>.stride, index: 2)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<MeshUniforms>.stride, index: 2)
        for batch in batches {
            guard let sheet = project.sheet(batch.sheet), let texture = texture(for: sheet) else { continue }
            encoder.setFragmentTexture(texture, index: 0)
            encoder.setVertexBuffer(batch.buffer, offset: 0, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: batch.count)
        }
    }

    private func draw(_ solids: [SolidVertex], _ lines: [LineInstance], _ points: [PointInstance], on encoder: MTLRenderCommandEncoder) {
        if let buffer = buffer(solids) {
            encoder.setRenderPipelineState(solidPipeline)
            encoder.setVertexBuffer(buffer, offset: 0, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: solids.count)
        }
        if let buffer = buffer(lines) {
            encoder.setRenderPipelineState(linePipeline)
            encoder.setVertexBuffer(buffer, offset: 0, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: lines.count)
        }
        if let buffer = buffer(points) {
            encoder.setRenderPipelineState(pointPipeline)
            encoder.setVertexBuffer(buffer, offset: 0, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: points.count)
        }
    }

    private func drawGrid(_ frame: SceneFrame, on encoder: MTLRenderCommandEncoder) {
        let plane = frame.plane
        let axes = plane.axes(facing: frame.camera)
        let normal = plane.normal
        let center = frame.camera.target - normal * dot(frame.camera.target - plane.origin, normal)
        func color(_ direction: SIMD3<Float>) -> SIMD4<Float> {
            let size = simd_abs(direction)
            guard size.max() > 0.99 else { return frame.colors.accent.opacity(0.8) }
            return frame.colors.axis(size.x > 0.9 ? 0 : size.y > 0.9 ? 1 : 2).opacity(0.75)
        }
        // Axis lines run through the world origin, moved onto the plane.
        let anchor = plane.orientation == .surface ? plane.origin : normal * dot(plane.origin, normal)
        var grid = GridUniforms(
            origin: SIMD4(anchor, 1), right: SIMD4(axes.right, 0), up: SIMD4(axes.up, 0), center: SIMD4(center, 1),
            lineColor: frame.colors.grid, rightColor: color(axes.right), upColor: color(axes.up),
            extent: max(frame.camera.distance * 2.2, 8),
            tilesPerUnit: 1 / max(frame.tileLength, 0.01), stepsPerUnit: frame.snapStep > 0 ? 1 / frame.snapStep : 0)
        encoder.setRenderPipelineState(gridPipeline)
        encoder.setDepthStencilState(depthRead)
        encoder.setVertexBytes(&grid, length: MemoryLayout<GridUniforms>.stride, index: 0)
        encoder.setFragmentBytes(&grid, length: MemoryLayout<GridUniforms>.stride, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6)
    }

    // MARK: Resources

    private func buffer<Element>(_ elements: [Element]) -> MTLBuffer? {
        guard !elements.isEmpty else { return nil }
        return elements.withUnsafeBytes { device.makeBuffer(bytes: $0.baseAddress!, length: $0.count) }
    }

    private func setBones(_ matrices: [simd_float4x4], on encoder: MTLRenderCommandEncoder) {
        encoder.setVertexBuffer(buffer(matrices.isEmpty ? [.identity] : matrices), offset: 0, index: 3)
    }

    private func batches(for layer: ModelLayer, in project: Project) -> [Batch] {
        let key: [AnyHashable] = [layer.mesh.revision]
            + project.skeleton.bones.map { AnyHashable($0.id) }
            + project.sheets.map { AnyHashable([$0.width, $0.height]) }
        if let cached = meshes[layer.id], cached.key == key { return cached.batches }
        let joints = Dictionary(uniqueKeysWithValues: project.skeleton.bones.enumerated().map { (Int32($1.id), UInt16($0)) })
        let batches = makeBatches(layer.mesh, joints: joints, project: project)
        meshes[layer.id] = CachedMesh(key: key, batches: batches)
        return batches
    }

    private var edgeColor = SIMD4<Float>.zero

    private func edges(of layer: ModelLayer, color: SIMD4<Float>) -> (buffer: MTLBuffer, count: Int)? {
        if color != edgeColor {
            edgeColor = color
            for id in meshes.keys { meshes[id]?.edges = nil }
        }
        if let cached = meshes[layer.id]?.edges { return cached }
        let mesh = layer.mesh
        let lines = mesh.uniqueEdges.map {
            LineInstance(start: mesh.position($0.a), end: mesh.position($0.b), color: color, width: 1)
        }
        guard let buffer = buffer(lines) else { return nil }
        meshes[layer.id]?.edges = (buffer, lines.count)
        return (buffer, lines.count)
    }

    /// Runs after every edit, so it writes straight into the buffers and allocates nothing per face.
    private func makeBatches(_ mesh: Mesh, joints: [Int32: UInt16], project: Project) -> [Batch] {
        let sheets = project.sheets
        var counts = [Int](repeating: 0, count: sheets.count)
        var owners = [Int](repeating: -1, count: mesh.faces.count)
        // Neighbors usually share a sheet, so the last answer is tried first.
        var last = 0
        for (index, face) in mesh.faces.enumerated() {
            if last >= sheets.count || sheets[last].id != face.sheet {
                guard let found = sheets.firstIndex(where: { $0.id == face.sheet }) else { continue }
                last = found
            }
            owners[index] = last
            counts[last] += face.count == 4 ? 6 : 3
        }
        let buffers = counts.map { $0 > 0 ? device.makeBuffer(length: $0 * MemoryLayout<MeshVertex>.stride) : nil }
        var cursors = buffers.map { $0?.contents().assumingMemoryBound(to: MeshVertex.self) }

        mesh.vertices.withUnsafeBufferPointer { vertices in
            for (index, face) in mesh.faces.enumerated() where owners[index] >= 0 {
                let owner = owners[index], isQuad = face.corners.w >= 0
                guard let cursor = cursors[owner] else { continue }
                let size = SIMD2(Float(sheets[owner].width), Float(sheets[owner].height))
                let a = vertices[Int(face.corners.x)].position, b = vertices[Int(face.corners.y)].position
                let c = vertices[Int(face.corners.z)].position
                let across = isQuad ? cross(c - a, vertices[Int(face.corners.w)].position - b) : cross(b - a, c - a)
                let normal = across.normalizedOrZero

                func write(_ corner: Int, at slot: Int) {
                    let vertex = vertices[Int(face.corners[corner])]
                    var out = MeshVertex(position: vertex.position, normal: normal, uv: face.uv(at: corner) / size, joints: .zero, weights: .zero, tint: .init(repeating: 255))
                    out.tint = SIMD4(face.tints[corner * 4], face.tints[corner * 4 + 1], face.tints[corner * 4 + 2], 255)
                    if !joints.isEmpty, vertex.isWeighted {
                        for influence in 0..<4 {
                            guard vertex.weights[influence] > 0, let joint = joints[vertex.bones[influence]] else { continue }
                            out.joints[influence] = joint
                            out.weights[influence] = vertex.weights[influence]
                        }
                    }
                    cursor[slot] = out
                }
                write(0, at: 0)
                write(1, at: 1)
                write(2, at: 2)
                if isQuad {
                    write(0, at: 3)
                    write(2, at: 4)
                    write(3, at: 5)
                }
                cursors[owner] = cursor + (isQuad ? 6 : 3)
            }
        }
        return sheets.indices.compactMap { index in
            buffers[index].map { Batch(sheet: sheets[index].id, buffer: $0, count: counts[index]) }
        }
    }

    private func texture(for sheet: Sheet) -> MTLTexture? {
        let key = sheet.contentKey
        let cached = textures[sheet.id]
        if let cached, cached.key == key { return cached.texture }
        var texture = cached?.texture
        if texture == nil || texture!.width != sheet.width || texture!.height != sheet.height {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: .rgba8Unorm, width: sheet.width, height: sheet.height, mipmapped: false)
            descriptor.usage = .shaderRead
            texture = device.makeTexture(descriptor: descriptor)
        }
        guard let texture else { return nil }
        sheet.composite.pixels.withUnsafeBytes {
            texture.replace(
                region: MTLRegionMake2D(0, 0, sheet.width, sheet.height), mipmapLevel: 0,
                withBytes: $0.baseAddress!, bytesPerRow: sheet.width * 4)
        }
        textures[sheet.id] = CachedTexture(key: key, texture: texture)
        return texture
    }

    private func prune(_ project: Project) {
        if meshes.count > project.layers.count {
            let live = Set(project.layers.map(\.id))
            meshes = meshes.filter { live.contains($0.key) }
        }
        if textures.count > project.sheets.count {
            let live = Set(project.sheets.map(\.id))
            textures = textures.filter { live.contains($0.key) }
        }
    }
}
