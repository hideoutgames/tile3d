import Metal
import simd

/// The layouts that `Mesh.metal` reads.
private nonisolated struct FaceData {
    var corners: SIMD4<Int32>
    var firstUVs: SIMD4<Float>
    var lastUVs: SIMD4<Float>
    var tints: SIMD16<UInt8>
}

private nonisolated struct PointData {
    var position: SIMD4<Float>
    var weights: SIMD4<Float>
    var joints: SIMD4<UInt16>
}

nonisolated struct Bounds: Equatable {
    var low: SIMD3<Float>
    var high: SIMD3<Float>

    init(low: SIMD3<Float>, high: SIMD3<Float>) { (self.low, self.high) = (low, high) }

    /// Holds nothing until something is added.
    init() { self.init(low: SIMD3(repeating: .infinity), high: SIMD3(repeating: -.infinity)) }

    var isEmpty: Bool { low.x > high.x }
    var corners: [SIMD3<Float>] {
        (0..<8).map { SIMD3($0 & 1 == 0 ? low.x : high.x, $0 & 2 == 0 ? low.y : high.y, $0 & 4 == 0 ? low.z : high.z) }
    }

    mutating func add(_ point: SIMD3<Float>) {
        low = simd_min(low, point)
        high = simd_max(high, point)
    }

    mutating func add(_ other: Bounds, moved matrix: simd_float4x4 = .identity) {
        guard !other.isEmpty else { return }
        if matrix == .identity {
            add(other.low)
            add(other.high)
        } else {
            for corner in other.corners { add(matrix.transform(point: corner)) }
        }
    }
}

/// A mesh on the graphics chip.
struct SceneMesh {
    struct Batch {
        var sheet: UUID
        /// The numbers of the faces that use the sheet.
        var order: MTLBuffer
        var count: Int
    }

    var points: MTLBuffer
    var faces: MTLBuffer
    var batches: [Batch]
    var hasJoints: Bool
    var rest: Bounds
    /// The space around everything that follows one joint. The last one is for points without weights.
    private var jointBounds: [Bounds]

    /// Runs after every edit, so it writes straight into the buffers and allocates nothing per face.
    init?(_ mesh: Mesh, joints: [Int32: UInt16], sheets: [Sheet], device: MTLDevice) {
        let vertices = mesh.vertices, all = mesh.faces
        guard !all.isEmpty, !vertices.isEmpty,
              let points = device.makeBuffer(length: vertices.count * MemoryLayout<PointData>.stride),
              let faces = device.makeBuffer(length: all.count * MemoryLayout<FaceData>.stride) else { return nil }
        (self.points, self.faces) = (points, faces)

        var bounds = [Bounds](repeating: Bounds(), count: joints.count + 1), rest = Bounds(), hasJoints = false
        let out = points.contents().assumingMemoryBound(to: PointData.self)
        vertices.withUnsafeBufferPointer { vertices in
            for index in vertices.indices {
                let vertex = vertices[index]
                var point = PointData(position: SIMD4(vertex.position, 1), weights: .zero, joints: .zero)
                rest.add(vertex.position)
                if !joints.isEmpty, vertex.isWeighted {
                    for slot in 0..<4 where vertex.weights[slot] > 0 {
                        guard let joint = joints[vertex.bones[slot]] else { continue }
                        point.joints[slot] = joint
                        point.weights[slot] = vertex.weights[slot]
                        bounds[Int(joint)].add(vertex.position)
                        hasJoints = true
                    }
                }
                if point.weights == .zero { bounds[joints.count].add(vertex.position) }
                out[index] = point
            }
        }
        (self.rest, self.hasJoints, jointBounds) = (rest, hasJoints, bounds)

        // Neighbors usually share a sheet, so the last answer is tried first.
        var orders = [[UInt32]](repeating: [], count: sheets.count), last = 0
        let faceOut = faces.contents().assumingMemoryBound(to: FaceData.self)
        all.withUnsafeBufferPointer { all in
            for index in all.indices {
                let face = all[index]
                faceOut[index] = FaceData(corners: face.corners, firstUVs: face.uv.lowHalf, lastUVs: face.uv.highHalf, tints: face.tints)
                if last >= sheets.count || sheets[last].id != face.sheet {
                    guard let found = sheets.firstIndex(where: { $0.id == face.sheet }) else { continue }
                    last = found
                }
                orders[last].append(UInt32(index))
            }
        }
        batches = sheets.indices.compactMap { index in
            let order = orders[index]
            guard !order.isEmpty, let buffer = order.withUnsafeBytes({ device.makeBuffer(bytes: $0.baseAddress!, length: $0.count) }) else { return nil }
            return Batch(sheet: sheets[index].id, order: buffer, count: order.count)
        }
    }

    /// The space that the mesh takes up in a pose.
    func bounds(moved matrix: simd_float4x4, joints: [simd_float4x4]) -> Bounds {
        var result = Bounds()
        guard hasJoints else {
            result.add(rest, moved: matrix)
            return result
        }
        for (index, bounds) in jointBounds.enumerated() {
            result.add(bounds, moved: index < joints.count ? matrix * joints[index] : matrix)
        }
        return result
    }
}

/// A tile sheet on the graphics chip. Solid pixels and pixels that let light through are apart, because they are drawn at different times.
struct SheetTexture {
    let solid: MTLTexture
    let glass: MTLTexture?
    /// The smallest copy whose pixels never cross from one tile to the next.
    let lastLevel: Float
    /// Changes when pixels appear, vanish or get more or less opaque. Shadows depend on nothing else.
    private(set) var shape = Revision()
    private var alpha: [UInt8]
    /// How many pixels let light through in every block of 8 by 8 pixels.
    private var glassCount: [Int]
    private let width: Int
    private let height: Int

    init?(_ sheet: Sheet, on pipelines: RenderPipelines, commands: MTLCommandBuffer) {
        let image = sheet.composite
        (width, height) = (image.width, image.height)
        func makeTexture() -> MTLTexture? {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: image.width, height: image.height, mipmapped: true)
            descriptor.usage = .shaderRead
            return pipelines.device.makeTexture(descriptor: descriptor)
        }
        guard let solid = makeTexture() else { return nil }
        self.solid = solid
        glass = image.pixels.contains { $0.a.isGlass } ? makeTexture() : nil
        lastLevel = Float(min(max(sheet.tileSize, 1).trailingZeroBitCount, solid.mipmapLevelCount - 1))
        alpha = [UInt8](repeating: 0, count: width * height)
        glassCount = [Int](repeating: 0, count: (image.width + 7) / 8 * ((image.height + 7) / 8))
        _ = update(image, in: image.bounds, commands: commands)
    }

    /// Follows a change of the sheet, such as a stroke. Returns false if the first pixels arrive that let light through, which need a texture of their own.
    mutating func update(_ image: PixelImage, in area: PixelRect, commands: MTLCommandBuffer) -> Bool {
        guard image.width == width, image.height == height else { return false }
        guard !area.isEmpty else { return true }
        var solidPixels = [RGBA](repeating: .clear, count: area.width * area.height), glassPixels = glass == nil ? [] : solidPixels
        var hasNewShape = false
        let width = width, blocks = blocks
        image.pixels.withUnsafeBufferPointer { pixels in
            alpha.withUnsafeMutableBufferPointer { alpha in
                for y in 0..<area.height {
                    for x in 0..<area.width {
                        let index = (area.y + y) * width + area.x + x, pixel = pixels[index], place = y * area.width + x
                        if alpha[index] != pixel.a {
                            hasNewShape = true
                            let wasGlass = alpha[index].isGlass
                            if pixel.a.isGlass != wasGlass { glassCount[(area.y + y) / 8 * blocks + (area.x + x) / 8] += wasGlass ? -1 : 1 }
                            alpha[index] = pixel.a
                        }
                        if pixel.a == 255 { solidPixels[place] = pixel } else if pixel.a.isGlass, glass != nil { glassPixels[place] = pixel.multiplied }
                    }
                }
            }
        }
        if hasNewShape {
            if glass == nil, glassCount.contains(where: { $0 > 0 }) { return false }
            shape = Revision()
        }

        func upload(_ pixels: [RGBA], to texture: MTLTexture) {
            pixels.withUnsafeBytes {
                texture.replace(
                    region: MTLRegionMake2D(area.x, area.y, area.width, area.height), mipmapLevel: 0,
                    withBytes: $0.baseAddress!, bytesPerRow: area.width * MemoryLayout<RGBA>.stride)
            }
            if texture.mipmapLevelCount > 1, let encoder = commands.makeBlitCommandEncoder() {
                encoder.generateMipmaps(for: texture)
                encoder.endEncoding()
            }
        }
        upload(solidPixels, to: solid)
        if let glass { upload(glassPixels, to: glass) }
        return true
    }

    /// How many blocks a row has.
    private var blocks: Int { (width + 7) / 8 }

    func hasGlass(from low: SIMD2<Float>, to high: SIMD2<Float>) -> Bool {
        guard glass != nil else { return false }
        let left = min(max(Int((low.x + 0.01).rounded(.down)), 0), width), right = min(max(Int((high.x - 0.01).rounded(.up)), left), width)
        let top = min(max(Int((low.y + 0.01).rounded(.down)), 0), height), bottom = min(max(Int((high.y - 0.01).rounded(.up)), top), height)
        for y in stride(from: top / 8 * 8, to: bottom, by: 8) {
            for x in stride(from: left / 8 * 8, to: right, by: 8) where glassCount[y / 8 * blocks + x / 8] > 0 {
                // A block can reach beyond the area.
                for row in max(y, top)..<min(y + 8, bottom) {
                    if alpha[row * width + max(x, left)..<row * width + min(x + 8, right)].contains(where: \.isGlass) { return true }
                }
            }
        }
        return false
    }
}

private nonisolated extension UInt8 {
    /// As an alpha, lets some light through but not all of it.
    var isGlass: Bool { self > 0 && self < 255 }
}

private nonisolated extension RGBA {
    /// With the alpha already worked into the color.
    var multiplied: RGBA {
        let alpha = UInt16(a)
        func multiplied(_ value: UInt8) -> UInt8 { UInt8((UInt16(value) * alpha + 127) / 255) }
        return RGBA(r: multiplied(r), g: multiplied(g), b: multiplied(b), a: a)
    }
}
