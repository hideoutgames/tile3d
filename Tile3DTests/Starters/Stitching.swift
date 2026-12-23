import simd
@testable import Tile3D

extension [Mesh] {
    /// The parts of one thing without the tiniest gaps between their tiles.
    ///
    /// Tiles are cut where the picture ends, so their corners often lie in the middle of an edge of their neighbor. Merging corners
    /// that almost meet moves some of them away from there, by less than a pixel of the sheet but enough to let light through.
    /// Here they return to the edge.
    var stitched: [Mesh] {
        let reach = Mesh.weldDistance * 1.2
        var result = self
        // A corner that moves takes its own edges along, so this takes a few rounds.
        for _ in 0..<4 {
            var edges: [(a: SIMD3<Float>, b: SIMD3<Float>)] = []
            for mesh in result {
                for face in mesh.faces {
                    for corner in 0..<face.count { edges.append((mesh.position(face[corner]), mesh.position(face[(corner + 1) % face.count]))) }
                }
            }
            // Everything that is close to a corner is in one of the cells around it.
            var cells: [SIMD3<Int32>: [Int]] = [:]
            func cell(_ place: SIMD3<Float>) -> SIMD3<Int32> { SIMD3<Int32>((place * 2).rounded(.down)) }
            for (index, edge) in edges.enumerated() {
                let low = cell(simd_min(edge.a, edge.b) - reach), high = cell(simd_max(edge.a, edge.b) + reach)
                for x in low.x...high.x { for y in low.y...high.y { for z in low.z...high.z { cells[SIMD3(x, y, z), default: []].append(index) } } }
            }
            var hasMoved = false
            for index in result.indices {
                let places: [SIMD3<Float>] = result[index].vertices.map { vertex in
                    var best = (distance: reach, place: vertex.position)
                    for number in cells[cell(vertex.position)] ?? [] {
                        let (a, b) = edges[number], along = b - a, length = simd_length_squared(along)
                        guard length > 0, simd_distance(a, vertex.position) > reach, simd_distance(b, vertex.position) > reach else { continue }
                        let share = dot(vertex.position - a, along) / length
                        guard share > 0, share < 1 else { continue }
                        let place = a + along * share, distance = simd_distance(place, vertex.position)
                        if distance > 2e-6, distance < best.distance { best = (distance, place) }
                    }
                    return best.place
                }
                guard places != result[index].vertices.map(\.position) else { continue }
                hasMoved = true
                result[index].updateVertices(places.indices) { $1.position = places[$0] }
            }
            if !hasMoved { break }
        }
        return result
    }

    /// Edges that no neighbor continues, although something ends less than a tenth of a pixel of the sheet away from them.
    /// Other open edges belong to things that are open on purpose, or that stand inside of others.
    var cracks: [(a: SIMD3<Float>, b: SIMD3<Float>)] {
        let edges = flatMap { mesh in
            mesh.faces.flatMap { face in (0..<face.count).map { (a: mesh.position(face[$0]), b: mesh.position(face[($0 + 1) % face.count])) } }
        }
        let places = Array<SIMD3<Float>>(Set(edges.map(\.a)))
        func distance(_ place: SIMD3<Float>, _ edge: (a: SIMD3<Float>, b: SIMD3<Float>)) -> (share: Float, length: Float) {
            let along = edge.b - edge.a, share = dot(place - edge.a, along) / simd_length_squared(along)
            return (share, simd_distance(place, edge.a + along * simd_clamp(share, 0, 1)))
        }
        // Every edge ends at each corner that lies on it.
        var pieces: [(a: SIMD3<Float>, b: SIMD3<Float>)] = []
        for edge in edges {
            let between = places.compactMap { place -> (share: Float, place: SIMD3<Float>)? in
                let (share, length) = distance(place, edge)
                return share > 0 && share < 1 && length < 2e-5 && place != edge.a && place != edge.b ? (share, place) : nil
            }
            let corners = [edge.a] + between.sorted { $0.share < $1.share }.map(\.place) + [edge.b]
            pieces += zip(corners, corners.dropFirst()).map { ($0, $1) }
        }
        func number(_ place: SIMD3<Float>) -> SIMD3<Int32> { SIMD3<Int32>((place * 20_000).rounded(.toNearestOrAwayFromZero)) }
        let known = Set(pieces.map { [number($0.a), number($0.b)] })
        return pieces.filter { !known.contains([number($0.b), number($0.a)]) }.filter { edge in
            places.contains { $0 != edge.a && $0 != edge.b && distance($0, edge).length < 0.1 * Sculptor.pixel }
        }
    }
}
