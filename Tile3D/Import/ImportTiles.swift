import Foundation
import simd

/// Makes the tiles of one layer from the polygons of a file.
nonisolated struct ImportTiles {
    struct Tile {
        var face: Face
        var material: Int32
        /// The position of its sheet in the paint.
        var canvas: Int
        /// See `ImportScene.Polygon`.
        fileprivate var facing = SIMD3<Float>.zero
    }

    private let paint: ImportPaint
    private let pixelsPerUnit: Float
    private let isRigid: Bool
    private var vertices: [Vertex] = []
    private var points = PointIndex()
    /// Points at the same place as another one that follow other bones.
    private var twins: [Int: [Int]] = [:]
    private(set) var tiles: [Tile] = []

    init(paint: ImportPaint, pixelsPerUnit: Float, isRigid: Bool) {
        (self.paint, self.pixelsPerUnit, self.isRigid) = (paint, pixelsPerUnit, isRigid)
    }

    var mesh: Mesh {
        var mesh = Mesh(vertices: vertices, faces: tiles.map(\.face))
        mesh.removeUnusedVertices()
        return mesh
    }

    private func position(_ vertex: Int) -> SIMD3<Float> { vertices[vertex].position }

    /// Leaves out tiles that lie on top of another one with the same bone. The app shows both sides of a tile, so one is enough.
    mutating func finish() {
        var places = [SIMD4<Int32>: Int32](minimumCapacity: tiles.count)
        tiles.removeAll { tile in
            guard let bone = places[MeshBuilder.place(of: tile.face)] else {
                places[MeshBuilder.place(of: tile.face)] = tile.face.bone
                return false
            }
            return bone == tile.face.bone
        }
    }

    /// Leaves out what only closes a joint, so that nobody can look inside when it bends. The app does that by itself while a
    /// model moves, and without it the surface is one piece again.
    ///
    /// Such a cover is there twice, once for each bone, and has a point in its middle that nothing else uses.
    private func withoutCovers(_ triangles: [Tile]) -> [Tile] {
        var places = [SIMD4<Int32>: Int](minimumCapacity: triangles.count), pairs: [(Int, Int)] = [], isDouble = [Bool](repeating: false, count: triangles.count)
        for (index, tile) in triangles.enumerated() {
            let place = MeshBuilder.place(of: tile.face)
            guard let other = places[place], triangles[other].face.bone != tile.face.bone, dot(across(tile.face), across(triangles[other].face)) < 0 else {
                places[place] = index
                continue
            }
            pairs.append((other, index))
            (isDouble[other], isDouble[index]) = (true, true)
        }
        guard !pairs.isEmpty else { return triangles }
        var isHeld = [Bool](repeating: false, count: vertices.count)
        for (index, tile) in triangles.enumerated() where !isDouble[index] { for corner in 0..<3 { isHeld[tile.face[corner]] = true } }
        var isGone = [Bool](repeating: false, count: triangles.count)
        for (first, second) in pairs where triangles[first].face.indices.contains(where: { !isHeld[$0] }) { (isGone[first], isGone[second]) = (true, true) }
        return triangles.indices.filter { !isGone[$0] }.map { triangles[$0] }
    }

    // MARK: Points

    /// Points at the same place become one, so that the surface stays closed when somebody moves it.
    private mutating func add(_ vertex: Vertex) -> Int {
        func fits(_ index: Int) -> Bool {
            let other = vertices[index]
            // Whole tiles follow their bone, whatever their corners do.
            if isRigid || !vertex.isWeighted && !other.isWeighted { return true }
            return (0..<4).allSatisfy { slot in
                (vertex.weights[slot] == 0 || abs(other.weight(of: Int(vertex.bones[slot])) - vertex.weights[slot]) < 0.1)
                    && (other.weights[slot] == 0 || abs(vertex.weight(of: Int(other.bones[slot])) - other.weights[slot]) < 0.1)
            }
        }
        let first = points.find(vertex.position)
        if let first {
            if fits(first) { return first }
            if let twin = twins[first]?.first(where: fits) { return twin }
        }
        vertices.append(vertex)
        if let first { twins[first, default: []].append(vertices.count - 1) } else { points.insert(vertices.count - 1, at: vertex.position) }
        return vertices.count - 1
    }

    // MARK: Polygons

    mutating func add(_ part: ImportScene.Part, hold: ImportRig.Hold) {
        var known = [Int32](repeating: -1, count: part.points.count), triangles: [Tile] = [], whole: [Tile] = []
        var outline: [FaceCorner] = []
        for polygon in part.polygons {
            let look = paint.look(of: polygon, in: part), canvas = paint.canvases[look.canvas], size = canvas.size / look.stretch
            outline.removeAll(keepingCapacity: true)
            for corner in part.corners[Int(polygon.start)..<Int(polygon.start + polygon.count)] {
                let point = Int(corner.point)
                if known[point] < 0 { known[point] = Int32(add(hold.vertex(point, at: part.points[point]))) }
                let vertex = Int(known[point])
                guard outline.last?.vertex != vertex else { continue }
                outline.append(FaceCorner(vertex: vertex, uv: canvas.isPlain ? SIMD2(Float(look.tile), 0) : corner.uv * size, tint: look.tint.map { $0 * corner.color } ?? .white))
            }
            if outline.count > 1, outline.first?.vertex == outline.last?.vertex { outline.removeLast() }
            guard outline.count > 2 else { continue }
            let bone = isRigid ? hold.main(of: part.corners[Int(polygon.start)..<Int(polygon.start + polygon.count)].lazy.map { Int($0.point) }).bone : -1
            for var face in divided(outline, sheet: canvas.sheet.id) where hasArea(face) {
                face.bone = bone
                let tile = Tile(face: face, material: polygon.material, canvas: look.canvas, facing: polygon.facing)
                if face.count == 3 { triangles.append(tile) } else { whole.append(tile) }
            }
        }
        triangles = withoutRepeats(triangles)
        for tile in whole + merged(isRigid ? withoutCovers(triangles) : triangles) { tiles += cut(tile) }
    }

    /// Some files have every triangle twice. The second ones have to go first, or nobody could tell which two make up a quad.
    private func withoutRepeats(_ triangles: [Tile]) -> [Tile] {
        var seen = Set<SIMD4<Int32>>(minimumCapacity: triangles.count)
        return triangles.filter { tile in
            // The same corners in the same order, wherever it begins.
            let corners = (0..<3).map { Int32(tile.face[$0]) }, first = corners.firstIndex(of: corners.min()!)!
            return seen.insert(SIMD4(corners[first], corners[(first + 1) % 3], corners[(first + 2) % 3], tile.face.bone)).inserted
        }
    }

    /// Points away from the front of a face, and is as long as twice its area.
    private func across(_ face: Face) -> SIMD3<Float> {
        let a = position(face[0]), b = position(face[1]), c = position(face[2])
        return face.count == 4 ? cross(c - a, position(face[3]) - b) : cross(b - a, c - a)
    }

    /// Real files are full of triangles whose corners lie on one line, left over where some app has cut or joined something. Thin ones stay,
    /// because many of them side by side are a surface.
    private func hasArea(_ face: Face) -> Bool {
        let points = face.indices.map(position), longest = points.indices.map { simd_distance(points[$0], points[($0 + 1) % points.count]) }.max()!
        return simd_length(across(face)) > longest * 1e-6
    }

    private func divided(_ outline: [FaceCorner], sheet: UUID) -> [Face] {
        if outline.count == 3 || outline.count == 4 && isConvex(outline.map { position($0.vertex) }) { return [Face(outline, sheet: sheet)] }
        guard outline.count > 48 else { return Mesh.pieces(of: outline, sheet: sheet) { position($0) } }
        return Self.triangles(of: outline.map { position($0.vertex) }).map { corners in Face(corners.map { outline[$0] }, sheet: sheet) }
    }

    /// Whether all corners of a quad point outward, seen from its front.
    private func isConvex(_ p: [SIMD3<Float>]) -> Bool {
        let normal = cross(p[2] - p[0], p[3] - p[1])
        return (0..<4).allSatisfy { dot(cross(p[($0 + 1) % 4] - p[$0], p[($0 + 2) % 4] - p[($0 + 1) % 4]), normal) > 0 }
    }

    /// Cuts an outline with many corners into triangles, one corner after the other.
    private static func triangles(of points: [SIMD3<Float>]) -> [[Int]] {
        let normal = points.indices.reduce(SIMD3<Float>.zero) { $0 + cross(points[$1] - points[0], points[($1 + 1) % points.count] - points[0]) }
        let axes = Mesh.surfaceAxes(normal: normal.normalizedOrZero), flat = points.map { SIMD2(dot($0 - points[0], axes.right), dot($0 - points[0], axes.up)) }
        func turn(_ a: Int, _ b: Int, _ c: Int) -> Float { cross(flat[b] - flat[a], flat[c] - flat[b]).z }
        var left = Array(points.indices), result: [[Int]] = [], place = 0, misses = 0
        // Looking for a good corner has to end some time, even in a file that makes no sense.
        var budget = 4_000_000
        while left.count > 3 {
            let count = left.count
            place %= count
            let (a, b, c) = (left[(place + count - 1) % count], left[place], left[(place + 1) % count])
            var isFree = turn(a, b, c) > 0
            if isFree, budget > 0 {
                budget -= count
                isFree = !left.contains { $0 != a && $0 != b && $0 != c && turn(a, b, $0) >= 0 && turn(b, c, $0) >= 0 && turn(c, a, $0) >= 0 }
            }
            if isFree || misses > count {
                result.append([a, b, c])
                left.remove(at: place)
                misses = 0
            } else {
                misses += 1
            }
            place += 1
        }
        return result + [left]
    }

    // MARK: Quads

    /// Joins pairs of triangles that make up a quad, the way it was before some app cut it in two. It has to be flat, unless the
    /// file says that both halves look the same way.
    private func merged(_ triangles: [Tile]) -> [Tile] {
        struct Side {
            var key: UInt64
            var triangle: Int32
            var corner: Int32
        }
        struct Pair {
            var quality: Float
            var first: Int
            var second: Int
            var face: Face
        }
        var sides: [Side] = []
        sides.reserveCapacity(triangles.count * 3)
        for (index, tile) in triangles.enumerated() {
            for corner in 0..<3 {
                let a = UInt64(tile.face.corners[corner]), b = UInt64(tile.face.corners[(corner + 1) % 3])
                sides.append(Side(key: min(a, b) << 32 | max(a, b), triangle: Int32(index), corner: Int32(corner)))
            }
        }
        sides.sort { ($0.key, $0.triangle) < ($1.key, $1.triangle) }
        let normals = triangles.map { tile in
            let a = position(tile.face[0])
            return cross(position(tile.face[1]) - a, position(tile.face[2]) - a).normalizedOrZero
        }
        var pairs: [Pair] = [], start = 0
        while start < sides.count {
            var end = start + 1
            while end < sides.count, sides[end].key == sides[start].key { end += 1 }
            // Many triangles around one edge are no surface.
            if end - start < 6 {
                for i in start..<end {
                    for j in i + 1..<end {
                        let first = Int(sides[i].triangle), second = Int(sides[j].triangle), facing = triangles[first].facing
                        let isBent = dot(normals[first], normals[second]) < 0.9995, belong = facing != .zero && simd_distance_squared(facing, triangles[second].facing) < 1e-6
                        guard first != second, !isBent || belong, triangles[first].material == triangles[second].material,
                              let (face, quality) = quad(
                                triangles[first].face, Int(sides[i].corner), triangles[second].face, Int(sides[j].corner),
                                normal: isBent ? (normals[first] + normals[second]).normalizedOrZero : normals[first], least: belong ? 0.02 : 0.08) else { continue }
                        // Both halves of a quad usually follow each other in a file.
                        pairs.append(Pair(quality: quality + (second - first == 1 ? 0.5 : 0), first: first, second: second, face: face))
                    }
                }
            }
            start = end
        }
        pairs.sort { ($1.quality, $0.first, $0.second) < ($0.quality, $1.first, $1.second) }
        var partner = [Int](repeating: -1, count: triangles.count), result: [Tile] = []
        for (index, pair) in pairs.enumerated() where partner[pair.first] < 0 && partner[pair.second] < 0 {
            (partner[pair.first], partner[pair.second]) = (index, index)
        }
        result.reserveCapacity(triangles.count)
        for (index, tile) in triangles.enumerated() {
            if partner[index] < 0 {
                result.append(tile)
            } else if pairs[partner[index]].first == index {
                result.append(Tile(face: pairs[partner[index]].face, material: tile.material, canvas: tile.canvas))
            }
        }
        return result
    }

    /// The quad that two triangles form along a side, and how close it is to a rectangle. It is divided where the triangles meet.
    private func quad(_ first: Face, _ a: Int, _ second: Face, _ b: Int, normal: SIMD3<Float>, least: Float) -> (face: Face, quality: Float)? {
        let next = (a + 1) % 3, other = (b + 1) % 3
        guard first.sheet == second.sheet, first.bone == second.bone, first[a] == second[other], first[next] == second[b] else { return nil }
        func isSame(_ one: Int, _ two: Int) -> Bool {
            let (c, d) = (first.tint(at: one), second.tint(at: two))
            return simd_reduce_max(simd_abs(first.uv(at: one) - second.uv(at: two))) < 0.1 && abs(Int(c.r) - Int(d.r)) + abs(Int(c.g) - Int(d.g)) + abs(Int(c.b) - Int(d.b)) < 6
        }
        guard isSame(a, other), isSame(next, b) else { return nil }
        let corners = [first.corner(a), second.corner((b + 2) % 3), first.corner(next), first.corner((a + 2) % 3)], points = corners.map { position($0.vertex) }
        var worst: Float = 0
        for index in 0..<4 {
            let before = (points[index] - points[(index + 3) % 4]).normalizedOrZero, after = (points[(index + 1) % 4] - points[index]).normalizedOrZero
            guard dot(cross(before, after), normal) > least else { return nil }
            worst = max(worst, abs(dot(before, after)))
        }
        return (Face(corners, from: first), 1 - worst)
    }

    // MARK: Pictures

    /// Brings what a tile shows into its picture. Where the picture repeats, the tile is cut along its borders, because
    /// sheets never repeat.
    private mutating func cut(_ tile: Tile) -> [Tile] {
        let canvas = paint.canvases[tile.canvas], size = canvas.size
        if canvas.isPlain { return [Tile(face: laid(tile.face, on: canvas.area(ofTile: Int(tile.face.uv[0]))), material: tile.material, canvas: tile.canvas)] }
        let bounds = tile.face.uvBounds, low = bounds.min / size, high = bounds.max / size, wrap = paint.wrap(of: tile.material)
        // Less than a pixel beyond the border is not meant to be seen.
        let slack = simd_max(0.6 / size, (high - low) * 0.01)
        func lines(_ axis: Int, _ wrap: ImportScene.Material.Wrap) -> [Float] {
            let first = (low[axis] + slack[axis]).rounded(.down) + 1, last = (high[axis] - slack[axis]).rounded(.up) - 1
            guard first <= last else { return [] }
            return (wrap == .stays ? [0, 1].filter { $0 >= first && $0 <= last } : Array(stride(from: first, through: last, by: 1))).map { $0 * size[axis] }
        }
        let across = lines(0, wrap.across), down = lines(1, wrap.down)
        func finished(_ face: Face) -> Tile { Tile(face: settled(face, in: canvas, wrap: wrap), material: tile.material, canvas: tile.canvas) }
        guard !across.isEmpty || !down.isEmpty else { return [finished(tile.face)] }
        let corners = (0..<tile.face.count).map(tile.face.corner)
        var pieces = isEven(tile.face) ? [corners] : tile.face.triangles.map { [corners[$0.0], corners[$0.1], corners[$0.2]] }
        for (axis, lines) in [across, down].enumerated() { pieces = pieces.flatMap { split($0, axis: axis, at: lines) } }
        return pieces.flatMap { piece in
            divided(piece, sheet: tile.face.sheet).filter(hasArea).map { face in
                var face = face
                face.bone = tile.face.bone
                return finished(face)
            }
        }
    }

    /// Whether the picture lies on a tile without a bend, so that it can be cut in one piece.
    private func isEven(_ face: Face) -> Bool {
        guard face.count == 4 else { return true }
        let p = face.indices.map(position), a = p[1] - p[0], b = p[3] - p[0], c = p[2] - p[0]
        let gram = simd_float2x2(SIMD2(dot(a, a), dot(a, b)), SIMD2(dot(a, b), dot(b, b)))
        guard gram.determinant > 1e-14 else { return false }
        let share = gram.inverse * SIMD2(dot(c, a), dot(c, b)), uv = (0..<4).map { face.uv(at: $0) }
        return simd_distance(a * share.x + b * share.y, c) < 1e-3 * simd_length(c) && simd_distance(uv[0] + (uv[1] - uv[0]) * share.x + (uv[3] - uv[0]) * share.y, uv[2]) < 0.3
    }

    /// Cuts an outline into strips along lines in its picture.
    private mutating func split(_ outline: [FaceCorner], axis: Int, at lines: [Float]) -> [[FaceCorner]] {
        var rest = outline, result: [[FaceCorner]] = []
        for line in lines {
            var below: [FaceCorner] = [], above: [FaceCorner] = []
            for (index, corner) in rest.enumerated() {
                let next = rest[(index + 1) % rest.count], place = corner.uv[axis] - line, other = next.uv[axis] - line
                if place <= 0 { below.append(corner) }
                if place >= 0 { above.append(corner) }
                guard place * other < 0 else { continue }
                let share = place / (place - other)
                var middle = FaceCorner.mix(corner, next, share)
                middle.vertex = add(Vertex.mix(vertices[corner.vertex], vertices[next.vertex], share))
                middle.uv[axis] = line
                below.append(middle)
                above.append(middle)
            }
            result.append(Self.withoutRepeats(below))
            rest = Self.withoutRepeats(above)
        }
        return (result + [rest]).filter { $0.count > 2 }
    }

    private static func withoutRepeats(_ outline: [FaceCorner]) -> [FaceCorner] {
        var result: [FaceCorner] = []
        for corner in outline where result.last?.vertex != corner.vertex { result.append(corner) }
        while result.count > 1, result.first?.vertex == result.last?.vertex { result.removeLast() }
        return result
    }

    /// Moves what a face shows into the picture itself.
    private func settled(_ face: Face, in canvas: ImportPaint.Canvas, wrap: (across: ImportScene.Material.Wrap, down: ImportScene.Material.Wrap)) -> Face {
        let bounds = face.uvBounds, size = canvas.size, round = ((bounds.min + bounds.max) / 2 / size).rounded(.down)
        var face = face
        for corner in 0..<face.count {
            var uv = face.uv(at: corner) / size
            for (axis, wrap) in [wrap.across, wrap.down].enumerated() where wrap != .stays {
                uv[axis] -= round[axis]
                if wrap == .mirrors, round[axis].truncatingRemainder(dividingBy: 2) != 0 { uv[axis] = 1 - uv[axis] }
            }
            uv = simd_clamp(uv, .zero, .one) * size
            face.setUV(canvas.isSharp ? uv.onPixels : uv, at: corner)
        }
        return roomy(face, in: canvas)
    }

    /// A picture that is pressed into a point or a line gets the room of a pixel at least, because otherwise nobody could
    /// paint there.
    private func roomy(_ face: Face, in canvas: ImportPaint.Canvas) -> Face {
        let bounds = face.uvBounds, isThin = bounds.max - bounds.min .< 0.05
        guard any(isThin) else { return face }
        let middle = simd_min((bounds.min + bounds.max) / 2, canvas.size - 1).rounded(.down)
        if all(isThin) { return laid(face, on: canvas.plainArea(around: PixelPoint(x: Int(middle.x), y: Int(middle.y)))) }
        var face = face
        let axis = isThin[0] ? 0 : 1, flat = flat(face), low = flat.map { $0[axis] }.min()!, high = flat.map { $0[axis] }.max()!
        for corner in 0..<face.count {
            var uv = face.uv(at: corner)
            uv[axis] = middle[axis] + (flat[corner][axis] - low) / max(high - low, 1e-6)
            face.setUV(uv, at: corner)
        }
        return face
    }

    /// The corners of a face in its own plane, to the right and downward.
    private func flat(_ face: Face) -> [SIMD2<Float>] {
        let axes = Mesh.surfaceAxes(normal: across(face).normalizedOrZero)
        return face.indices.map(position).map { SIMD2(dot($0, axes.right), -dot($0, axes.up)) }
    }

    /// Spreads a plain part of a sheet over a face, with pixels as large as everywhere else as long as there is room. The
    /// smallest face still shows a whole one.
    private func laid(_ face: Face, on area: PixelRect) -> Face {
        var face = face
        let flat = flat(face).map { $0 * pixelsPerUnit }, low = flat.dropFirst().reduce(flat[0], simd_min), size = simd_max(flat.dropFirst().reduce(flat[0], simd_max) - low, SIMD2(repeating: 1e-6))
        let scale = simd_max(SIMD2(repeating: min(1, Float(area.width) / size.x, Float(area.height) / size.y)), 1 / size)
        for corner in 0..<face.count {
            let uv = SIMD2(Float(area.x), Float(area.y)) + (flat[corner] - low) * scale, near = uv.rounded(.toNearestOrAwayFromZero)
            face.setUV(uv.replacing(with: near, where: simd_abs(near - uv) .< 0.02), at: corner)
        }
        return face
    }
}
