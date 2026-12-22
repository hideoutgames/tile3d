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
}

nonisolated extension Mesh {
    /// Quads and triangles that together fill a convex outline. Prefers pieces without sharp corners.
    static func pieces(of outline: [FaceCorner], sheet: UUID, position: (Int) -> SIMD3<Float>) -> [Face] {
        guard outline.count > 4 else { return outline.count > 2 ? [Face(outline, sheet: sheet)] : [] }
        var best: (faces: [Face], score: Float) = ([], -1)
        for start in outline.indices {
            let ring = Array(outline[start...] + outline[..<start])
            var faces: [Face] = [], low = 0, high = ring.count - 1
            while high - low >= 2 {
                faces.append(high - low == 2
                    ? Face([ring[low], ring[low + 1], ring[high]], sheet: sheet)
                    : Face([ring[low], ring[low + 1], ring[high - 1], ring[high]], sheet: sheet))
                low += 1
                high -= 1
            }
            let score = faces.flatMap { face in
                face.triangles.map { corners -> Float in
                    let a = position(face[corners.0]), b = position(face[corners.1]), c = position(face[corners.2])
                    let longest = max(simd_distance_squared(a, b), simd_distance_squared(b, c), simd_distance_squared(c, a))
                    return longest > 0 ? simd_length(cross(b - a, c - a)) / longest : 0
                }
            }.min() ?? 0
            // Fewer pieces win when the shapes are about as good.
            if score > best.score * 1.05 + 1e-4 { best = (faces, score) }
        }
        return best.faces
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
    mutating func apply(_ cut: Cut) -> Set<Edge> {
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
                    result.append(Face([outline[a], outline[a + 1], outline[a + 2], outline[b]], sheet: face.sheet))
                    result.append(Face([outline[b], outline[(b + 1) % count], outline[(b + 2) % count], outline[a]], sheet: face.sheet))
                    line.insert(Edge(outline[a].vertex, outline[b].vertex))
                } else {
                    result += Self.pieces(of: outline, sheet: face.sheet) { known[$0].position }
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
