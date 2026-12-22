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
        /// The numbers of the faces that use the sheet. Those without holes come first.
        var order: MTLBuffer
        var solidCount: Int
        var count: Int
    }

    /// A face with pixels that let light through.
    struct GlassFace {
        var index: UInt32
        var sheet: UUID
        var center: SIMD3<Float>
        /// The joint that it follows most.
        var joint: Int?
    }

    var points: MTLBuffer
    var faces: MTLBuffer
    var batches: [Batch]
    var glass: [GlassFace]
    var hasJoints: Bool
    var rest: Bounds
    /// The space around everything that follows one joint. The last one is for points without weights.
    private var jointBounds: [Bounds]

    /// Runs after every edit, so it writes straight into the buffers and allocates nothing for most faces.
    init?(_ mesh: Mesh, joints: [Int32: UInt16], sheets: [(id: UUID, texture: SheetTexture)], device: MTLDevice) {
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
        var solid = [[UInt32]](repeating: [], count: sheets.count), cutouts = solid, glass: [GlassFace] = [], last = 0
        let faceOut = faces.contents().assumingMemoryBound(to: FaceData.self)
        all.withUnsafeBufferPointer { all in
            for index in all.indices {
                let face = all[index]
                faceOut[index] = FaceData(corners: face.corners, firstUVs: face.uv.lowHalf, lastUVs: face.uv.highHalf, tints: face.tints)
                if last >= sheets.count || sheets[last].id != face.sheet {
                    guard let found = sheets.firstIndex(where: { $0.id == face.sheet }) else { continue }
                    last = found
                }
                let area = face.uvBounds, surface = sheets[last].texture.surface(from: area.min, to: area.max)
                if surface == .solid { solid[last].append(UInt32(index)) } else { cutouts[last].append(UInt32(index)) }
                if surface == .glass {
                    let first = vertices[face[0]], slot = (0..<4).max { first.weights[$0] < first.weights[$1] }!
                    glass.append(GlassFace(
                        index: UInt32(index), sheet: face.sheet, center: mesh.center(of: index), joint: first.isWeighted ? joints[first.bones[slot]].map(Int.init) : nil))
                }
            }
        }
        self.glass = glass
        batches = sheets.indices.compactMap { index in
            let order = solid[index] + cutouts[index]
            guard !order.isEmpty, let buffer = order.withUnsafeBytes({ device.makeBuffer(bytes: $0.baseAddress!, length: $0.count) }) else { return nil }
            return Batch(sheet: sheets[index].id, order: buffer, solidCount: solid[index].count, count: order.count)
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
    /// What the pixels of a tile are like.
    enum Surface: UInt8 { case solid, holes, glass }

    let solid: MTLTexture
    let glass: MTLTexture?
    /// The smallest copy whose pixels never cross from one tile to the next.
    let lastLevel: Float
    /// One for every tile, row by row.
    private(set) var surfaces: [Surface]
    /// Changes when pixels may have appeared or vanished. Shadows do not depend on anything else.
    private(set) var shape = Revision()
    private let tileSize: Int
    private let columns: Int

    init?(_ sheet: Sheet, on pipelines: RenderPipelines, commands: MTLCommandBuffer) {
        let image = sheet.composite, tileSize = max(sheet.tileSize, 1)
        func texture() -> MTLTexture? {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: image.width, height: image.height, mipmapped: true)
            descriptor.usage = .shaderRead
            return pipelines.device.makeTexture(descriptor: descriptor)
        }
        guard let solid = texture() else { return nil }
        self.solid = solid
        (self.tileSize, columns) = (tileSize, (image.width + tileSize - 1) / tileSize)
        surfaces = Self.surfaces(of: image, tileSize: tileSize, in: image.bounds)
        glass = surfaces.contains(.glass) ? texture() : nil
        lastLevel = Float(min(tileSize.trailingZeroBitCount, solid.mipmapLevelCount - 1))
        upload(image, in: image.bounds, commands: commands)
    }

    /// Follows a change of a part of the sheet. Returns false when all of it has to be built again.
    mutating func update(_ image: PixelImage, in area: PixelRect, commands: MTLCommandBuffer) -> Bool {
        guard solid.width == image.width, solid.height == image.height else { return false }
        if area.isEmpty { return true }
        let first = PixelPoint(x: area.x / tileSize, y: area.y / tileSize), last = PixelPoint(x: (area.maxX - 1) / tileSize, y: (area.maxY - 1) / tileSize)
        let tiles = PixelRect(from: first, to: last)
        let changed = Self.surfaces(
            of: image, tileSize: tileSize,
            in: PixelRect(x: tiles.x * tileSize, y: tiles.y * tileSize, width: tiles.width * tileSize, height: tiles.height * tileSize).intersection(image.bounds))
        if glass == nil, changed.contains(.glass) { return false }
        var isStillSolid = true
        for (index, surface) in changed.enumerated() {
            let tile = (tiles.y + index / tiles.width) * columns + tiles.x + index % tiles.width
            if surface != .solid || surfaces[tile] != .solid { isStillSolid = false }
            surfaces[tile] = surface
        }
        if !isStillSolid { shape = Revision() }
        upload(image, in: area, commands: commands)
        return true
    }

    /// What the tiles in an area are like, row by row. The area begins with a whole tile.
    private static func surfaces(of image: PixelImage, tileSize: Int, in area: PixelRect) -> [Surface] {
        let columns = (area.width + tileSize - 1) / tileSize, rows = (area.height + tileSize - 1) / tileSize
        var result = [Surface](repeating: .solid, count: columns * rows)
        image.pixels.withUnsafeBufferPointer { pixels in
            for y in 0..<area.height {
                let row = (area.y + y) * image.width + area.x, tiles = y / tileSize * columns
                for x in 0..<area.width where pixels[row + x].a < 255 {
                    let tile = tiles + x / tileSize
                    if pixels[row + x].a > 0 { result[tile] = .glass } else if result[tile] == .solid { result[tile] = .holes }
                }
            }
        }
        return result
    }

    private func upload(_ image: PixelImage, in area: PixelRect, commands: MTLCommandBuffer) {
        var solidPixels: [RGBA] = [], glassPixels: [RGBA] = []
        solidPixels.reserveCapacity(area.width * area.height)
        if glass != nil { glassPixels.reserveCapacity(area.width * area.height) }
        func multiplied(_ value: UInt8, _ alpha: UInt8) -> UInt8 { UInt8((UInt16(value) * UInt16(alpha) + 127) / 255) }
        image.pixels.withUnsafeBufferPointer { pixels in
            for y in area.y..<area.maxY {
                for pixel in pixels[y * image.width + area.x..<y * image.width + area.maxX] {
                    solidPixels.append(pixel.a == 255 ? pixel : .clear)
                    guard glass != nil else { continue }
                    glassPixels.append(pixel.a == 0 || pixel.a == 255 ? .clear : RGBA(
                        r: multiplied(pixel.r, pixel.a), g: multiplied(pixel.g, pixel.a), b: multiplied(pixel.b, pixel.a), a: pixel.a))
                }
            }
        }
        for (texture, pixels) in [(solid, solidPixels), (glass, glassPixels)] {
            guard let texture else { continue }
            pixels.withUnsafeBytes {
                texture.replace(
                    region: MTLRegionMake2D(area.x, area.y, area.width, area.height), mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: area.width * 4)
            }
            if texture.mipmapLevelCount > 1, let encoder = commands.makeBlitCommandEncoder() {
                encoder.generateMipmaps(for: texture)
                encoder.endEncoding()
            }
        }
    }

    /// The most demanding surface that an area of the sheet touches.
    func surface(from low: SIMD2<Float>, to high: SIMD2<Float>) -> Surface {
        let size = Float(tileSize), rows = surfaces.count / columns
        func tile(_ place: Float, _ count: Int) -> Int { min(max(Int((place / size).rounded(.down)), 0), count - 1) }
        let left = tile(low.x + 0.01, columns), right = max(tile(high.x - 0.01, columns), left)
        let top = tile(low.y + 0.01, rows), bottom = max(tile(high.y - 0.01, rows), top)
        var result = Surface.solid
        for row in top...bottom {
            for column in left...right where surfaces[row * columns + column].rawValue > result.rawValue { result = surfaces[row * columns + column] }
        }
        return result
    }
}
