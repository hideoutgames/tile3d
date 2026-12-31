import Metal
import simd

/// The layouts that `Mesh.metal` reads.
private nonisolated struct PointData {
    var position: (Float, Float, Float)
    var normal: UInt32
}

private nonisolated struct CornerData {
    var uv: (Float, Float)
    var area: (Float, Float, Float, Float)
    var tint: SIMD4<UInt8>
}

private nonisolated struct InfluenceData {
    var weights: (Float, Float, Float, Float) = (0, 0, 0, 0)
    var joints = SIMD4<UInt16>.zero

    init(_ vertex: Vertex, joints numbers: [Int32: UInt16]) {
        guard vertex.isWeighted else { return }
        var known = SIMD4<Float>.zero
        for slot in 0..<4 where vertex.weights[slot] > 0 {
            guard let joint = numbers[vertex.bones[slot]] else { continue }
            joints[slot] = joint
            known[slot] = vertex.weights[slot]
        }
        weights = (known.x, known.y, known.z, known.w)
    }

    /// Makes room for a point around every joint that it follows.
    func add(_ place: SIMD3<Float>, to bounds: inout [Bounds]) {
        if weights == (0, 0, 0, 0) { bounds[bounds.count - 1].add(place) }
        if weights.0 > 0 { bounds[Int(joints.x)].add(place) }
        if weights.1 > 0 { bounds[Int(joints.y)].add(place) }
        if weights.2 > 0 { bounds[Int(joints.z)].add(place) }
        if weights.3 > 0 { bounds[Int(joints.w)].add(place) }
    }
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

/// What is different between two versions of a mesh.
nonisolated struct MeshChanges {
    /// Faces that look different or have moved, in order.
    var faces: [Int] = []
    var vertices: [Int] = []
    var changesFaces = false
    var changesWeights = false

    /// Nil when so much has changed that starting over takes no longer.
    init?(from old: Mesh, to new: Mesh) {
        let changed = Self.differences(old.faces, new.faces)
        vertices = Self.differences(old.vertices, new.vertices)
        changesFaces = !changed.isEmpty || old.faces.count != new.faces.count
        changesWeights = vertices.contains { $0 >= old.vertices.count || old.vertices[$0].weights != new.vertices[$0].weights || old.vertices[$0].bones != new.vertices[$0].bones }
        guard changed.count * 3 < new.faces.count, vertices.count * 3 < new.vertices.count else { return nil }
        if vertices.isEmpty {
            faces = changed
            return
        }
        var moved = [Bool](repeating: false, count: new.vertices.count), next = 0
        for index in vertices { moved[index] = true }
        moved.withUnsafeBufferPointer { moved in
            new.faces.withUnsafeBufferPointer { all in
                for index in all.indices {
                    let corners = all[index].corners
                    if next < changed.count, changed[next] == index {
                        next += 1
                        faces.append(index)
                    } else if moved[Int(corners.x)] || moved[Int(corners.y)] || moved[Int(corners.z)] || corners.w >= 0 && moved[Int(corners.w)] {
                        faces.append(index)
                    }
                }
            }
        }
        if faces.count * 3 > new.faces.count { return nil }
    }

    /// Adds smooth faces that catch the light in another way, because others around them have changed.
    mutating func addSmooth(_ mesh: Mesh, normals: [SIMD3<Float>], before: [SIMD3<Float>]) {
        guard !normals.isEmpty else { return }
        let turned = normals.indices.map { $0 >= before.count || normals[$0] != before[$0] }
        faces = Set(faces).union(mesh.faces.indices.filter { index in mesh.faces[index].isSmooth && mesh.faces[index].indices.contains { turned[$0] } }).sorted()
    }

    /// The numbers of everything that is new or not the same as before.
    private static func differences<Element: Equatable>(_ old: [Element], _ new: [Element]) -> [Int] {
        old.withUnsafeBufferPointer { old in
            new.withUnsafeBufferPointer { new in
                // Edits leave most arrays alone, and those that share their memory cannot differ.
                if old.baseAddress == new.baseAddress, old.count == new.count { return [] }
                let shared = min(old.count, new.count), size = 64
                var result: [Int] = []
                for start in stride(from: 0, to: shared, by: size) {
                    let end = min(start + size, shared)
                    guard memcmp(old.baseAddress! + start, new.baseAddress! + start, (end - start) * MemoryLayout<Element>.stride) != 0 else { continue }
                    for index in start..<end where old[index] != new[index] { result.append(index) }
                }
                return result + (shared..<new.count)
            }
        }
    }
}

/// Writes single faces into the buffers of a mesh.
private struct MeshWriter {
    /// Marks groups of triangles, because these have fewer corners to draw.
    static let triangle: UInt16 = 1 << 14

    let vertices: UnsafeBufferPointer<Vertex>
    let faces: UnsafeBufferPointer<Face>
    /// Where the smooth faces around every vertex look.
    let normals: [SIMD3<Float>]
    let points: UnsafeMutablePointer<PointData>
    /// Nil where nothing has changed.
    let corners: UnsafeMutablePointer<CornerData>?
    let influences: UnsafeMutablePointer<InfluenceData>?
    let joints: [Int32: UInt16]
    let sheets: [(id: UUID, texture: SheetTexture)]
    /// Every sheet has two groups, one for faces without holes and one for those with them, and two more for each of its moving tiles.
    /// Faces without a sheet have none.
    var groups: [UInt16]
    var glass: [SceneMesh.GlassFace]
    /// Whether some faces show a part of a tile with holes, but none of the holes. They are drawn like those of a solid tile.
    var hasPieces: Bool
    /// Where the groups of each sheet begin, counted in pairs.
    private let starts: [Int]
    private var sheet = -1
    private var tiles = SheetTexture.Tiles()
    private var opaque: OpaquePixels?

    init(
        vertices: UnsafeBufferPointer<Vertex>, faces: UnsafeBufferPointer<Face>, normals: [SIMD3<Float>], points: UnsafeMutablePointer<PointData>,
        corners: UnsafeMutablePointer<CornerData>?, influences: UnsafeMutablePointer<InfluenceData>?, joints: [Int32: UInt16],
        sheets: [(id: UUID, texture: SheetTexture)], groups: [UInt16], glass: [SceneMesh.GlassFace], hasPieces: Bool
    ) {
        (self.vertices, self.faces, self.normals, self.points, self.corners, self.influences) = (vertices, faces, normals, points, corners, influences)
        (self.joints, self.sheets, self.groups, self.glass, self.hasPieces) = (joints, sheets, groups, glass, hasPieces)
        starts = sheets.reduce(into: [0]) { $0.append($0.last! + 1 + $1.texture.tiles.moving.count) }
    }

    /// Prepares the lists for as many faces as there are now. Those that look different are taken out of the glass until it is known what they show. Those
    /// that have only moved stay in it.
    mutating func makeRoom(for changed: [Int]) {
        if groups.count > faces.count { groups.removeLast(groups.count - faces.count) }
        groups += repeatElement(.max, count: faces.count - groups.count)
        guard !glass.isEmpty else { return }
        let changed = Set(changed.map(UInt32.init))
        if corners == nil {
            for index in glass.indices where changed.contains(glass[index].index) { settle(&glass[index]) }
        } else {
            glass.removeAll { $0.index >= faces.count || changed.contains($0.index) }
        }
    }

    /// Finds out where a face with glass is.
    private func settle(_ glass: inout SceneMesh.GlassFace) {
        let face = faces[Int(glass.index)], vertex = vertices[face[0]], slot = (0..<4).max { vertex.weights[$0] < vertex.weights[$1] }!
        glass.center = (0..<face.count).reduce(.zero) { $0 + vertices[face[$1]].position } / Float(face.count)
        glass.joint = vertex.isWeighted ? joints[vertex.bones[slot]].map(Int.init) : nil
    }

    mutating func write(_ index: Int) {
        let face = faces[index], isTriangle = face.corners.w < 0, first = index * 4
        var numbers = face.corners, x = face.uv.evenHalf, y = face.uv.oddHalf
        // The last corner of a triangle is there twice.
        if isTriangle { (numbers.w, x.w, y.w) = (numbers.z, x.z, y.z) }
        let a = vertices[Int(numbers.x)].position, b = vertices[Int(numbers.y)].position
        let c = vertices[Int(numbers.z)].position, d = vertices[Int(numbers.w)].position
        let across = cross(c - a, d - b), length = simd_length(across)
        let own = length > 0 ? across / length : .up, packed = Self.packed(own)
        func normal(_ corner: Int) -> UInt32 {
            guard face.isSmooth, case let normal = normals[Int(numbers[corner])], normal != .zero else { return packed }
            return Self.packed(normal) | Self.smooth
        }
        points[first] = PointData(position: (a.x, a.y, a.z), normal: normal(0))
        points[first + 1] = PointData(position: (b.x, b.y, b.z), normal: normal(1))
        points[first + 2] = PointData(position: (c.x, c.y, c.z), normal: normal(2))
        points[first + 3] = PointData(position: (d.x, d.y, d.z), normal: normal(3))
        if let influences {
            for corner in 0..<4 { influences[first + corner] = InfluenceData(vertices[Int(numbers[corner])], joints: joints) }
        }
        guard let corners else { return }

        let low = SIMD2(simd_reduce_min(x), simd_reduce_min(y)), high = SIMD2(simd_reduce_max(x), simd_reduce_max(y))
        // In whole pixels. A piece that is thinner than one would show some of the color beside its tile.
        let start = (low + 0.01).rounded(.down), end = simd_max((high - 0.01).rounded(.up), start + 1)
        // The shader looks at the side that ends at each corner first, and the third side of a triangle runs back to where it began.
        let hidden = face.innerSides == 0 ? 0 : (face.innerSides << 1 | face.innerSides >> (isTriangle ? 2 : 3) & 1) & (isTriangle ? 0b0111 : 0b1111)
        for corner in 0..<4 {
            let source = isTriangle && corner == 3 ? 8 : corner * 4
            corners[first + corner] = CornerData(
                uv: (x[corner], y[corner]), area: (start.x, start.y, end.x, end.y),
                tint: SIMD4(face.tints[source], face.tints[source + 1], face.tints[source + 2], UInt8(isTriangle ? corner + 4 : corner) | hidden << 3))
        }
        // Neighbors usually share a sheet, so the last answer is tried first.
        if sheet < 0 || sheets[sheet].id != face.sheet {
            sheet = sheets.firstIndex { $0.id == face.sheet } ?? -1
            if sheet >= 0 { (tiles, opaque) = (sheets[sheet].texture.tiles, sheets[sheet].texture.opaque) }
        }
        guard sheet >= 0 else { return groups[index] = .max }
        let moving = tiles.moving.isEmpty ? nil : tiles.movingTile(from: low, to: high)
        var surface = moving.map { tiles.surface(ofMoving: $0, from: low, to: high) } ?? tiles.surface(from: low, to: high)
        if surface != .solid, isPiece(from: low, to: high, moving: moving) { (surface, hasPieces) = (.solid, true) }
        groups[index] = UInt16((starts[sheet] + (moving ?? -1) + 1) * 2 + (surface == .solid ? 0 : 1)) | (isTriangle ? Self.triangle : 0)
        guard surface == .glass else { return }
        glass.append(SceneMesh.GlassFace(index: UInt32(index), isTriangle: isTriangle, sheet: face.sheet, moving: moving, center: .zero))
        settle(&glass[glass.count - 1])
    }

    /// Marks directions that change between the corners of a face.
    private static let smooth: UInt32 = 1 << 30

    private static func packed(_ normal: SIMD3<Float>) -> UInt32 {
        let steps = simd_clamp(normal * 511.5 + 512, .zero, SIMD3(repeating: 1023))
        return UInt32(steps.x) | UInt32(steps.y) << 10 | UInt32(steps.z) << 20
    }

    private func isPiece(from low: SIMD2<Float>, to high: SIMD2<Float>, moving: Int?) -> Bool {
        // The holes of a tile are somewhere in it, so there is no need to look at all of its pixels.
        guard let opaque, any(high - low .< tiles.size - 0.01), opaque.isFull(from: low, to: high) else { return false }
        return moving == nil || tiles.moving[moving!].ways.allSatisfy { opaque.isFull(from: low + $0, to: high + $0) }
    }
}

/// A mesh on the graphics chip. Every face has four corners of its own, in the order of the faces.
struct SceneMesh {
    /// Numbers of corners, three for every triangle. Faces with the same sheet and the same moving tile follow each other.
    struct Batch {
        var sheet: UUID
        /// Its place among the moving tiles of the sheet, or nil for all tiles that stand still.
        var moving: Int?
        var solid: Range<Int>
        /// Faces with holes take longer to draw.
        var cutouts: Range<Int>
    }

    /// A face with pixels that let light through.
    struct GlassFace {
        var index: UInt32
        var isTriangle: Bool
        var sheet: UUID
        var moving: Int?
        var center: SIMD3<Float>
        /// The joint that it follows most.
        var joint: Int?
    }

    let points: MTLBuffer
    let corners: MTLBuffer
    let influences: MTLBuffer?
    let order: MTLBuffer
    let batches: [Batch]
    let glass: [GlassFace]
    /// Whether pixels that are gone from a tile with holes may leave a hole in one of its pieces, see `MeshWriter`.
    let hasPieces: Bool
    let rest: Bounds
    /// Tiles that are different since an earlier version. Nil when everything was written.
    let news: (since: Revision, faces: [Int])?
    /// The space around everything that follows one joint. The last one is for points without weights.
    private let jointBounds: [Bounds]
    /// What the buffers show, to find out what an edit has changed.
    private let source: Mesh
    /// Where the smooth faces around every vertex look.
    private let normals: [SIMD3<Float>]
    /// Which faces are drawn together, see `MeshWriter`.
    private let groups: [UInt16]

    var hasJoints: Bool { influences != nil }
    var buffers: [MTLBuffer] { [points, corners, order] + (influences.map { [$0] } ?? []) }

    /// This runs after every edit, so it only writes what is different from an older version with the same joints and sheets.
    init?(_ mesh: Mesh, joints: [Int32: UInt16], sheets: [(id: UUID, texture: SheetTexture)], memory: FrameMemory, after old: SceneMesh? = nil) {
        let count = mesh.faces.count, hasJoints = !joints.isEmpty && mesh.vertices.contains(where: \.isWeighted)
        guard count > 0, !mesh.vertices.isEmpty else { return nil }
        let normals = mesh.smoothNormals
        var changes: MeshChanges?, before: SceneMesh?
        if let old, old.hasJoints == hasJoints, let found = MeshChanges(from: old.source, to: mesh) { (changes, before) = (found, old) }
        if let before { changes?.addSmooth(mesh, normals: normals, before: before.normals) }

        /// A buffer with room for all faces, and whatever the old one has.
        func buffer(_ old: MTLBuffer?, _ stride: Int) -> MTLBuffer? {
            guard let new = memory.buffer(length: count * 4 * stride) else { return nil }
            if let old { new.contents().copyMemory(from: old.contents(), byteCount: min(count, before!.groups.count) * 4 * stride) }
            return new
        }
        let keepsCorners = changes?.changesFaces == false, keepsInfluences = keepsCorners && !(hasJoints && changes!.changesWeights)
        guard let points = buffer(before?.points, MemoryLayout<PointData>.stride),
              let corners = keepsCorners ? before!.corners : buffer(before?.corners, MemoryLayout<CornerData>.stride) else { return nil }
        let influences = keepsInfluences ? before!.influences : hasJoints ? buffer(before?.influences, MemoryLayout<InfluenceData>.stride) : nil
        (self.points, self.corners, self.influences, self.normals, source) = (points, corners, influences, normals, mesh)
        news = changes.map { (before!.source.revision, $0.faces) }

        // Bounds of joints may stay a little too large after small changes. That only costs shadows some detail.
        var rest = Bounds(), bounds = before?.jointBounds ?? [Bounds](repeating: Bounds(), count: joints.count + 1)
        (groups, glass, hasPieces) = mesh.vertices.withUnsafeBufferPointer { vertices in
            for vertex in vertices { rest.add(vertex.position) }
            if hasJoints {
                for index in changes?.vertices ?? Array(vertices.indices) { InfluenceData(vertices[index], joints: joints).add(vertices[index].position, to: &bounds) }
            }
            return mesh.faces.withUnsafeBufferPointer { faces in
                var writer = MeshWriter(
                    vertices: vertices, faces: faces, normals: normals, points: points.contents().assumingMemoryBound(to: PointData.self),
                    corners: keepsCorners ? nil : corners.contents().assumingMemoryBound(to: CornerData.self),
                    influences: keepsInfluences ? nil : influences?.contents().assumingMemoryBound(to: InfluenceData.self),
                    joints: joints, sheets: sheets, groups: before?.groups ?? [], glass: before?.glass ?? [], hasPieces: before?.hasPieces ?? false)
                if let changes {
                    writer.makeRoom(for: changes.faces)
                    for index in changes.faces { writer.write(index) }
                } else {
                    writer.makeRoom(for: [])
                    for index in faces.indices { writer.write(index) }
                }
                return (writer.groups, writer.glass, writer.hasPieces)
            }
        }
        (self.rest, jointBounds) = (rest, bounds)

        if let before, groups == before.groups {
            (order, batches) = (before.order, before.batches)
        } else {
            guard let order = memory.buffer(length: count * 6 * MemoryLayout<UInt32>.stride) else { return nil }
            let places = sheets.flatMap { sheet in [(sheet.id, nil)] + sheet.texture.tiles.moving.indices.map { (sheet.id, $0) } }
            (self.order, batches) = (order, Self.write(groups, of: mesh, places: places, to: order))
        }
    }

    /// Sorts all faces by their group, and tells where each one lies.
    private static func write(_ groups: [UInt16], of mesh: Mesh, places: [(sheet: UUID, moving: Int?)], to order: MTLBuffer) -> [Batch] {
        var sizes = [Int](repeating: 0, count: places.count * 2)
        let out = order.contents().assumingMemoryBound(to: UInt32.self)
        return mesh.faces.withUnsafeBufferPointer { faces in
            for (index, group) in groups.enumerated() where group != .max { sizes[Int(group & ~MeshWriter.triangle)] += faces[index].corners.w < 0 ? 3 : 6 }
            var starts = [0]
            for size in sizes { starts.append(starts.last! + size) }
            var next = starts
            for (index, group) in groups.enumerated() where group != .max {
                let number = Int(group & ~MeshWriter.triangle)
                var place = next[number]
                add(UInt32(index), isTriangle: group & MeshWriter.triangle != 0) { corner in
                    out[place] = corner
                    place += 1
                }
                next[number] = place
            }
            return places.indices.compactMap { index in
                let start = starts[index * 2], middle = starts[index * 2 + 1], end = starts[index * 2 + 2]
                return start == end ? nil : Batch(sheet: places[index].sheet, moving: places[index].moving, solid: start..<middle, cutouts: middle..<end)
            }
        }
    }

    /// Gives the numbers of the corners that make up a face, three for every triangle.
    static func add(_ face: UInt32, isTriangle: Bool, to order: (UInt32) -> Void) {
        let first = face * 4
        order(first)
        order(first + 1)
        order(first + 2)
        if isTriangle { return }
        order(first)
        order(first + 2)
        order(first + 3)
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
///
/// Distant tiles use smaller copies of the sheet. Every tile has whole pixels of its own in all of them, whatever its size
/// is: a tile of 18 pixels becomes 9, 4, 2 and 1. So the copies fill only a part of the levels that the texture has.
struct SheetTexture {
    /// What the pixels of a tile are like.
    enum Surface: UInt8 { case solid, holes, glass }

    /// What all tiles are like, row by row.
    struct Tiles: Equatable {
        var surfaces: [Surface] = []
        var size: Float = 1
        var columns = 0
        var moving: [Moving] = []

        /// Where a moving tile is at rest, and how far away its other pictures are.
        struct Moving: Equatable {
            let low, high: SIMD2<Float>
            let ways: [SIMD2<Float>]

            init(_ tile: MovingTile) {
                low = SIMD2(Float(tile.area.x), Float(tile.area.y))
                high = SIMD2(Float(tile.area.maxX), Float(tile.area.maxY))
                ways = tile.frames.indices.dropFirst().map(tile.offset)
            }
        }

        /// The moving tile that an area of the sheet lies in.
        func movingTile(from low: SIMD2<Float>, to high: SIMD2<Float>) -> Int? {
            moving.firstIndex { all(low .>= $0.low - 0.01) && all(high .<= $0.high + 0.01) }
        }

        /// The most demanding surface that an area shows in any of the pictures.
        func surface(ofMoving index: Int, from low: SIMD2<Float>, to high: SIMD2<Float>) -> Surface {
            moving[index].ways.reduce(surface(from: low, to: high)) { most, way in
                let other = surface(from: low + way, to: high + way)
                return other.rawValue > most.rawValue ? other : most
            }
        }

        /// The most demanding surface that an area of the sheet touches.
        func surface(from low: SIMD2<Float>, to high: SIMD2<Float>) -> Surface {
            let rows = surfaces.count / columns
            func tile(_ place: Float, _ count: Int) -> Int { min(max(Int((place / size).rounded(.down)), 0), count - 1) }
            let left = tile(low.x + 0.01, columns), right = max(tile(high.x - 0.01, columns), left)
            let top = tile(low.y + 0.01, rows), bottom = max(tile(high.y - 0.01, rows), top)
            if left == right, top == bottom { return surfaces[top * columns + left] }
            var result = Surface.solid
            for row in top...bottom {
                for column in left...right where surfaces[row * columns + column].rawValue > result.rawValue { result = surfaces[row * columns + column] }
            }
            return result
        }
    }

    let solid: MTLTexture
    let glass: MTLTexture?
    let tileSize: Int
    private(set) var tiles: Tiles
    private(set) var opaque: OpaquePixels

    init?(_ sheet: Sheet, showing image: PixelImage, on pipelines: RenderPipelines, commands: MTLCommandBuffer) {
        let tileSize = max(sheet.tileSize, 1)
        func texture() -> MTLTexture? {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: RenderPipelines.sheetFormat, width: image.width, height: image.height, mipmapped: true)
            descriptor.mipmapLevelCount = min(descriptor.mipmapLevelCount, Int(log2(Double(tileSize))) + 1)
            descriptor.usage = [.shaderRead, .renderTarget]
            return pipelines.device.makeTexture(descriptor: descriptor)
        }
        guard let solid = texture() else { return nil }
        self.solid = solid
        self.tileSize = tileSize
        opaque = OpaquePixels(image)
        tiles = Tiles(surfaces: Self.surfaces(of: image, tileSize: tileSize, in: image.bounds), size: Float(tileSize), columns: (image.width + tileSize - 1) / tileSize)
        tiles.moving = sheet.moving.map { Tiles.Moving($0) }
        glass = tiles.surfaces.contains(.glass) ? texture() : nil
        upload(image, in: image.bounds, on: pipelines, commands: commands)
    }

    mutating func move(_ moving: [MovingTile]) { tiles.moving = moving.map { Tiles.Moving($0) } }

    /// Follows a change of a part of the sheet, and tells whether all tiles there were and are without holes, and whether they have lost
    /// something. Returns nil when the whole sheet has to be built again.
    mutating func update(_ image: PixelImage, in area: PixelRect, on pipelines: RenderPipelines, commands: MTLCommandBuffer) -> (isSolid: Bool, isLess: Bool)? {
        guard solid.width == image.width, solid.height == image.height else { return nil }
        if area.isEmpty { return (true, false) }
        let touched = touchedTiles(area)
        let changed = Self.surfaces(
            of: image, tileSize: tileSize,
            in: PixelRect(x: touched.x * tileSize, y: touched.y * tileSize, width: touched.width * tileSize, height: touched.height * tileSize).intersection(image.bounds))
        if glass == nil, changed.contains(.glass) { return nil }
        var isSolid = true
        for (index, surface) in changed.enumerated() {
            let tile = (touched.y + index / touched.width) * tiles.columns + touched.x + index % touched.width
            if tiles.surfaces[tile] != .solid || surface != .solid { isSolid = false }
            tiles.surfaces[tile] = surface
        }
        upload(image, in: area, on: pipelines, commands: commands)
        return (isSolid, opaque.update(image, in: area))
    }

    private func touchedTiles(_ area: PixelRect) -> PixelRect {
        PixelRect(from: PixelPoint(x: area.x / tileSize, y: area.y / tileSize), to: PixelPoint(x: (area.maxX - 1) / tileSize, y: (area.maxY - 1) / tileSize))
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

    private func upload(_ image: PixelImage, in area: PixelRect, on pipelines: RenderPipelines, commands: MTLCommandBuffer) {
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
            shrink(texture, around: area, on: pipelines, commands: commands)
        }
    }

    /// Brings the smaller copies up to date, each from the one before.
    func shrink(_ texture: MTLTexture, around area: PixelRect, on pipelines: RenderPipelines, commands: MTLCommandBuffer) {
        let tiles = touchedTiles(area)
        for level in 1..<max(texture.mipmapLevelCount, 1) {
            let size = tileSize >> level, larger = tileSize >> (level - 1), pass = MTLRenderPassDescriptor()
            let width = max(texture.width >> level, 1), height = max(texture.height >> level, 1)
            let part = PixelRect(x: tiles.x * size, y: tiles.y * size, width: tiles.width * size, height: tiles.height * size)
                .intersection(PixelRect(x: 0, y: 0, width: width, height: height))
            pass.colorAttachments[0].texture = texture
            pass.colorAttachments[0].level = level
            pass.colorAttachments[0].loadAction = .load
            pass.colorAttachments[0].storeAction = .store
            guard !part.isEmpty,
                  let source = texture.makeTextureView(pixelFormat: texture.pixelFormat, textureType: .type2D, levels: level - 1..<level, slices: 0..<1),
                  let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return }
            var ratio = SIMD2(repeating: Float(larger) / Float(size))
            encoder.setScissorRect(MTLScissorRect(x: part.x, y: part.y, width: part.width, height: part.height))
            encoder.setRenderPipelineState(pipelines.shrink)
            encoder.setFragmentBytes(&ratio, length: MemoryLayout<SIMD2<Float>>.stride, index: 0)
            encoder.setFragmentTexture(source, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            encoder.endEncoding()
        }
    }
}
