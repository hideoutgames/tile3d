import Foundation
import simd

/// Everything a face knows about one of its corners.
nonisolated struct FaceCorner: Sendable, Equatable {
    var vertex: Int
    var uv: SIMD2<Float>
    var tint: RGBA

    static func mix(_ a: FaceCorner, _ b: FaceCorner, _ t: Float) -> FaceCorner {
        FaceCorner(vertex: a.vertex, uv: simd_mix(a.uv, b.uv, SIMD2(repeating: t)), tint: a.tint.mixed(with: b.tint, t))
    }
}

nonisolated extension RGBA {
    func mixed(with other: RGBA, _ t: Float) -> RGBA {
        func mix(_ a: UInt8, _ b: UInt8) -> UInt8 { UInt8((Float(a) + (Float(b) - Float(a)) * min(max(t, 0), 1)).rounded()) }
        return RGBA(r: mix(r, other.r), g: mix(g, other.g), b: mix(b, other.b), a: mix(a, other.a))
    }
}

nonisolated extension Vertex {
    /// A vertex on the way from one to another, with bone weights in between.
    static func mix(_ a: Vertex, _ b: Vertex, _ t: Float) -> Vertex {
        var result = Vertex(position: simd_mix(a.position, b.position, SIMD3(repeating: t)))
        var influences: [Int32: Float] = [:]
        for (vertex, share) in [(a, 1 - t), (b, t)] {
            for slot in 0..<4 where vertex.weights[slot] > 0 { influences[vertex.bones[slot], default: 0] += vertex.weights[slot] * share }
        }
        for (slot, influence) in influences.sorted(by: { ($1.value, $0.key) < ($0.value, $1.key) }).prefix(4).enumerated() {
            result.bones[slot] = influence.key
            result.weights[slot] = influence.value
        }
        result.normalizeWeights()
        return result
    }
}

nonisolated extension Face {
    func corner(_ index: Int) -> FaceCorner { FaceCorner(vertex: self[index], uv: uv(at: index), tint: tint(at: index)) }

    mutating func set(_ corner: FaceCorner, at index: Int) {
        self[index] = corner.vertex
        setUV(corner.uv, at: index)
        setTint(corner.tint, at: index)
    }

    init(_ corners: some Sequence<FaceCorner>, sheet: UUID) {
        self.init(corners: SIMD4(repeating: -1), uv: .zero, sheet: sheet)
        for (slot, corner) in corners.enumerated() { set(corner, at: slot) }
    }

    /// A part of another face, or something that grows out of it.
    init(_ corners: some Sequence<FaceCorner>, from face: Face) {
        self.init(corners, sheet: face.sheet)
        (bone, isSmooth) = (face.bone, face.isSmooth)
    }
}

nonisolated extension Mesh {
    /// Quads and triangles that together fill an outline, without any new corners. Prefers pieces without sharp corners.
    /// Outlines that mirror each other are divided the same way, and so are both halves of one that is on both sides of the mirror.
    static func pieces(of outline: [FaceCorner], sheet: UUID, mirror: Mirror? = nil, position: (Int) -> SIMD3<Float>) -> [Face] {
        guard outline.count > 3 else { return outline.count == 3 ? [Face(outline, sheet: sheet)] : [] }
        let points = outline.map { position($0.vertex) }
        let normal = points.indices.reduce(SIMD3<Float>.zero) { $0 + cross(points[$1] - points[0], points[($1 + 1) % points.count] - points[0]) }
        let axes = surfaceAxes(normal: normal.normalizedOrZero)
        let flat = points.map { SIMD2(dot($0 - points[0], axes.right), dot($0 - points[0], axes.up)) }
        return pieces(of: points, flat, mirror: mirror).map { Face($0.map { outline[$0] }, sheet: sheet) }
    }

    /// The same by the numbers of the corners. `flat` are the corners in the plane of the outline.
    private static func pieces(of points: [SIMD3<Float>], _ flat: [SIMD2<Float>], mirror: Mirror?) -> [[Int]] {
        guard points.count > 3 else { return points.count == 3 ? [[0, 1, 2]] : [] }
        let isConvex = flat.indices.allSatisfy { turn(flat[$0], flat[($0 + 1) % flat.count], flat[($0 + 2) % flat.count]) > -1e-5 }
        guard isConvex else { return quads(from: triangles(of: flat), of: flat) }
        // A corner in the middle of a side has to be where the two triangles meet.
        if points.count == 4 { return [quality(of: [0, 1, 2, 3], flat) < 1e-3 ? [1, 2, 3, 0] : [0, 1, 2, 3]] }

        /// Seen in a mirror, quads begin at another corner, so neither of their diagonals may count for more there.
        func evenQuality(_ piece: [Int]) -> Float {
            piece.count < 4 ? quality(of: piece, flat) : min(quality(of: piece, flat), quality(of: Array(piece[1...] + piece[..<1]), flat))
        }
        if let mirror, let both = symmetricPieces(of: points, across: mirror, quality: evenQuality, rest: { half in
            pieces(of: half.map { points[$0] }, half.map { flat[$0] }, mirror: mirror).map { $0.map { half[$0] } }
        }) { return both }

        // Strips across the outline, starting at the corner where they turn out best.
        var best: (pieces: [[Int]], score: Float) = ([], -1), starts = Array(points.indices)
        if let mirror {
            // Strips begin at the side between a corner and the one before it.
            let ranks = starts.map { mirror.rank((points[$0] + points[($0 + points.count - 1) % points.count]) / 2) }
            starts.sort { ranks[$0] == ranks[$1] ? $0 < $1 : Mirror.precedes(ranks[$0], ranks[$1]) }
        }
        for start in starts {
            let ring = points.indices.map { (start + $0) % points.count }
            var pieces: [[Int]] = [], low = 0, high = ring.count - 1
            while high - low >= 2 {
                pieces.append(high - low == 2 ? [ring[low], ring[low + 1], ring[high]] : [ring[low], ring[low + 1], ring[high - 1], ring[high]])
                low += 1
                high -= 1
            }
            let score = pieces.map { mirror == nil ? quality(of: $0, flat) : evenQuality($0) }.min() ?? 0
            if score > best.score * 1.05 + 1e-4 { best = (pieces, score) }
        }
        // With many corners along one side, some strip always lies on that side and shows nothing.
        return best.score > 1e-3 ? best.pieces : quads(from: triangles(of: flat), of: flat)
    }

    /// Positive when a path turns left at its second point.
    private static func turn(_ a: SIMD2<Float>, _ b: SIMD2<Float>, _ c: SIMD2<Float>) -> Float { cross(b - a, c - b).z }

    /// Zero for triangles without area, and larger the closer all sides are in length. Quads count as two triangles.
    private static func quality(of piece: [Int], _ points: [SIMD2<Float>]) -> Float {
        (1..<piece.count - 1).map { corner -> Float in
            let a = points[piece[0]], b = points[piece[corner]], c = points[piece[corner + 1]]
            let longest = max(simd_distance_squared(a, b), simd_distance_squared(b, c), simd_distance_squared(c, a))
            return longest > 0 ? cross(b - a, c - a).z / longest : 0
        }.min() ?? 0
    }

    static func contains(_ point: SIMD2<Float>, in outline: [SIMD2<Float>]) -> Bool {
        var isInside = false
        for index in outline.indices {
            let a = outline[index], b = outline[(index + 1) % outline.count]
            if (a.y > point.y) != (b.y > point.y), point.x < (b.x - a.x) * (point.y - a.y) / (b.y - a.y) + a.x { isInside.toggle() }
        }
        return isInside
    }

    /// Cuts a counterclockwise outline into triangles, always the best shaped corner first.
    private static func triangles(of outline: [SIMD2<Float>]) -> [[Int]] {
        var left = Array(outline.indices), result: [[Int]] = []
        while left.count > 3 {
            var best: (index: Int, quality: Float)?
            for index in left.indices {
                let corner = [left[(index + left.count - 1) % left.count], left[index], left[(index + 1) % left.count]]
                let quality = quality(of: corner, outline)
                guard quality > 1e-4, quality > best?.quality ?? 0 else { continue }
                let (a, b, c) = (outline[corner[0]], outline[corner[1]], outline[corner[2]])
                let isFree = !left.contains { other in
                    guard !corner.contains(other) else { return false }
                    // Points on the new side count too, or the rest would have no area there.
                    let p = outline[other]
                    return turn(a, b, p) >= -1e-6 && turn(b, c, p) >= -1e-6 && turn(c, a, p) >= -1e-6
                }
                if isFree { best = (index, quality) }
            }
            let index = best?.index ?? 0
            result.append([left[(index + left.count - 1) % left.count], left[index], left[(index + 1) % left.count]])
            left.remove(at: index)
        }
        return result + [left]
    }

    /// Joins pairs of triangles where that makes a good quad.
    private static func quads(from triangles: [[Int]], of points: [SIMD2<Float>]) -> [[Int]] {
        var candidates: [(first: Int, second: Int, quad: [Int], quality: Float)] = []
        for first in triangles.indices {
            for second in triangles.indices where second > first {
                for corner in 0..<3 {
                    let a = triangles[first][corner], b = triangles[first][(corner + 1) % 3]
                    guard let other = triangles[second].firstIndex(of: b), triangles[second][(other + 1) % 3] == a else { continue }
                    let quad = [a, triangles[second][(other + 2) % 3], b, triangles[first][(corner + 2) % 3]]
                    // It has to be convex whichever way it is cut.
                    let quality = min(quality(of: quad, points), quality(of: Array(quad[1...] + quad[..<1]), points))
                    if quality > 0.05 { candidates.append((first, second, quad, quality)) }
                }
            }
        }
        var used: Set<Int> = [], result: [[Int]] = []
        for candidate in candidates.sorted(by: { $0.quality > $1.quality }) where used.isDisjoint(with: [candidate.first, candidate.second]) {
            used.formUnion([candidate.first, candidate.second])
            result.append(candidate.quad)
        }
        return result + triangles.indices.filter { !used.contains($0) }.map { triangles[$0] }
    }

    /// The same for a face that is taken apart.
    static func pieces(of outline: [FaceCorner], from face: Face, mirror: Mirror? = nil, position: (Int) -> SIMD3<Float>) -> [Face] {
        var pieces = pieces(of: outline, sheet: face.sheet, mirror: mirror, position: position)
        for index in pieces.indices { (pieces[index].bone, pieces[index].isSmooth) = (face.bone, face.isSmooth) }
        return pieces
    }

    // MARK: Cutting

    /// The edges that a cut goes through, with the place of the cut on each one, measured from the smaller vertex.
    struct Cut: Sendable, Equatable {
        var places: [Edge: Float] = [:]
        /// Pairs of edges on opposite sides of a tile, in the order of the cut.
        var path: [(Edge, Edge)] = []

        static func == (a: Cut, b: Cut) -> Bool { a.places == b.places }

        func position(on edge: Edge, in mesh: Mesh) -> SIMD3<Float> {
            simd_mix(mesh.position(edge.a), mesh.position(edge.b), SIMD3(repeating: places[edge] ?? 0))
        }
    }

    /// Plans a cut that enters a face through the side that starts at `corner`, at a share of its length, and leaves on
    /// the opposite side. A loop goes on through all following quads until it ends or meets itself.
    func cut(face start: Int, corner: Int, at share: Float, isLoop: Bool, edges: EdgeTable) -> Cut {
        var cut = Cut()
        func note(_ from: Int, _ to: Int, _ share: Float) { cut.places[Edge(from, to)] = from < to ? share : 1 - share }

        var visited: Set<Int> = []
        /// Follows the cut out of a face through a side. `share` counts from the start of that side as the face sees it.
        func walk(face: Int, corner: Int, share: Float) {
            var face = face, corner = corner, share = share
            while visited.insert(face).inserted {
                let current = faces[face]
                note(current[corner], current[(corner + 1) % current.count], share)
                guard current.count == 4 else { return }
                let across = (corner + 2) % 4
                note(current[across], current[(across + 1) % 4], 1 - share)
                cut.path.append((Edge(current[corner], current[(corner + 1) % 4]), Edge(current[across], current[(across + 1) % 4])))
                guard isLoop else { return }
                let edge = Edge(current[across], current[(across + 1) % 4])
                let next = edges.uses(of: edge).filter { $0.face != face }
                guard next.count == 1, let next = next.first else { return }
                let isReversed = faces[next.face][next.corner] == current[(across + 1) % 4]
                share = isReversed ? share : 1 - share
                (face, corner) = (next.face, next.corner)
            }
        }
        walk(face: start, corner: corner, share: share)
        // The other way, starting on the far side of the first edge.
        if isLoop {
            let first = faces[start], edge = Edge(first[corner], first[(corner + 1) % first.count])
            let before = edges.uses(of: edge).filter { $0.face != start }
            if before.count == 1, let before = before.first {
                walk(face: before.face, corner: before.corner, share: faces[before.face][before.corner] == first[corner] ? share : 1 - share)
            }
        }
        return cut
    }

    /// Splits every face that a cut goes through. Faces that only touch its ends get the new corner too, so that the
    /// surface stays closed. Returns the edges along the cut.
    @discardableResult
    mutating func apply(_ cut: Cut, mirror: Mirror? = nil) -> Set<Edge> {
        guard !cut.places.isEmpty else { return [] }
        var middle: [Edge: Int] = [:]
        var line: Set<Edge> = []
        let mesh = self
        edit { vertices, faces in
            for (edge, share) in cut.places.sorted(by: { ($0.key.a, $0.key.b) < ($1.key.a, $1.key.b) }) {
                middle[edge] = vertices.count
                vertices.append(.mix(mesh.vertices[edge.a], mesh.vertices[edge.b], share))
            }
            let known = vertices
            var result: [Face] = []
            result.reserveCapacity(faces.count + cut.places.count * 2)
            for face in faces {
                var outline: [FaceCorner] = []
                var isNew: [Bool] = []
                for corner in 0..<face.count {
                    let next = (corner + 1) % face.count
                    outline.append(face.corner(corner))
                    isNew.append(false)
                    let edge = Edge(face[corner], face[next])
                    guard let vertex = middle[edge], let place = cut.places[edge] else { continue }
                    var between = FaceCorner.mix(face.corner(corner), face.corner(next), face[corner] == edge.a ? place : 1 - place)
                    between.vertex = vertex
                    outline.append(between)
                    isNew.append(true)
                }
                let count = outline.count
                guard count > face.count else {
                    result.append(face)
                    continue
                }
                let cuts = isNew.indices.filter { isNew[$0] }
                if face.count == 4, cuts.count == 2, cuts[1] - cuts[0] == 3 {
                    // Straight through from one side to the other.
                    let (a, b) = (cuts[0], cuts[1])
                    result.append(Face([outline[a], outline[a + 1], outline[a + 2], outline[b]], from: face))
                    result.append(Face([outline[b], outline[(b + 1) % count], outline[(b + 2) % count], outline[a]], from: face))
                    line.insert(Edge(outline[a].vertex, outline[b].vertex))
                } else {
                    result += Self.pieces(of: outline, from: face, mirror: mirror) { known[$0].position }
                }
            }
            faces = result
        }
        return line
    }

    /// Moves a cut to where the texture has a border between two pixels.
    func pixelPlace(face: Int, corner: Int, share: Float, pixels: Int) -> (share: Float, before: Float, after: Float) {
        let current = faces[face]
        let length = simd_distance(current.uv(at: corner), current.uv(at: (corner + 1) % current.count))
        let step = Float(pixels)
        guard pixels > 0, length > step * 1.5 else { return (share, length * share, length * (1 - share)) }
        let last = (length / step - 1e-3).rounded(.down)
        let place = min(max((length * share / step).rounded(), 1), max(last, 1)) * step
        return (place / length, place, length - place)
    }
}
