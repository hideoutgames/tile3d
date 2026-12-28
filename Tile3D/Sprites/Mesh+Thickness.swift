import simd

nonisolated extension Mesh {
    /// Flat tiles with some thickness, as a mesh of their own. The tiles come first, moved to the front. Then follow the same tiles seen from
    /// behind, which stay where they were, and walls along the outline that show the pixels next to them. `way` tells how far the front moves
    /// for the direction that a tile looks in.
    ///
    /// Only tiles in one plane become one body. Where several planes meet, each has its own.
    func thickened(_ selected: [Int], by way: (SIMD3<Float>) -> SIMD3<Float>) -> Mesh {
        // Corners of tiles that hang together around a point, one after the other, have the same number in the end.
        var fans = Array(0..<selected.count * 4), sides: [SIMD2<Int32>: [Int]] = [:]
        func root(_ index: Int) -> Int {
            var index = index
            while fans[index] != index {
                fans[index] = fans[fans[index]]
                index = fans[index]
            }
            return index
        }
        let normals = selected.map { normal(of: $0) }
        func side(_ index: Int, _ corner: Int) -> SIMD2<Int32> {
            let face = faces[selected[index]]
            return SIMD2(face.corners[corner], face.corners[(corner + 1) % face.count])
        }
        for (index, face) in selected.enumerated() { for corner in 0..<faces[face].count { sides[side(index, corner), default: []].append(index * 4 + corner) } }
        /// The tile that goes on behind an edge in the same plane.
        func neighbor(_ index: Int, _ corner: Int) -> Int? {
            let side = side(index, corner)
            return sides[SIMD2(side.y, side.x)]?.first { dot(normals[$0 / 4], normals[index]) > 0.999 }
        }
        for (index, face) in selected.enumerated() {
            let count = faces[face].count
            for corner in 0..<count {
                guard let other = neighbor(index, corner) else { continue }
                fans[root(index * 4 + corner)] = root(other / 4 * 4 + (other % 4 + 1) % faces[selected[other / 4]].count)
                fans[root(index * 4 + (corner + 1) % count)] = root(other)
            }
        }

        // Tiles that only touch at a point share it in front, so they stay one part. Behind it, each has a point of its own, or four walls would
        // meet at one edge.
        struct Front: Hashable { var vertex: Int, normal: SIMD3<Float> }
        var points: [Vertex] = [], ends: [Int: (front: Int, back: Int)] = [:], fronts: [Front: Int] = [:]
        func end(_ index: Int, _ corner: Int) -> (front: Int, back: Int) {
            let fan = root(index * 4 + corner)
            if let known = ends[fan] { return known }
            let vertex = faces[selected[index]][corner], key = Front(vertex: vertex, normal: (normals[index] * 64).rounded(.toNearestOrAwayFromZero))
            points.append(vertices[vertex])
            let back = points.count - 1
            if fronts[key] == nil {
                fronts[key] = points.count
                points.append(vertices[vertex])
                points[points.count - 1].position += way(normals[index])
            }
            ends[fan] = (fronts[key]!, back)
            return ends[fan]!
        }
        var front: [Face] = [], back: [Face] = [], walls: [Face] = []
        for (index, number) in selected.enumerated() {
            let face = faces[number], count = face.count
            var upper = face, lower = face
            for corner in 0..<count { (upper[corner], lower[corner]) = end(index, corner) }
            lower.reverse()
            front.append(upper)
            back.append(lower)
            for corner in 0..<count where neighbor(index, corner) == nil {
                let next = (corner + 1) % count, from = end(index, corner), to = end(index, next), inward = face.pixel(besideSideAt: corner)
                walls.append(Face([
                    FaceCorner(vertex: from.back, uv: face.uv(at: corner) + inward, tint: face.tint(at: corner)), FaceCorner(vertex: to.back, uv: face.uv(at: next) + inward, tint: face.tint(at: next)),
                    FaceCorner(vertex: to.front, uv: face.uv(at: next), tint: face.tint(at: next)), FaceCorner(vertex: from.front, uv: face.uv(at: corner), tint: face.tint(at: corner))
                ], from: face))
            }
        }
        return Mesh(vertices: points, faces: front + back + walls)
    }
}

nonisolated extension Mesh {
    /// Lets every tile that is not flat bend between the two opposite corners that are closer to the same height. So something round falls the same
    /// way on all sides. Heights are along the last axis.
    mutating func bendAlongContours() {
        edit { vertices, faces in
            for index in faces.indices where faces[index].count == 4 {
                let face = faces[index], heights = (0..<4).map { vertices[face[$0]].position.z }, first = abs(heights[0] - heights[2]), second = abs(heights[1] - heights[3])
                guard abs(heights[0] + heights[2] - heights[1] - heights[3]) > 1e-4, second < first || second == first && abs(heights[1] + heights[3]) > abs(heights[0] + heights[2]) else { continue }
                faces[index].divideTheOtherWay()
            }
        }
    }

    /// Tiles with three corners in one line are divided from the one in the middle, or nothing would be left of one half.
    mutating func divideFromTheMiddle() {
        edit { vertices, faces in
            for index in faces.indices where faces[index].count == 4 {
                let places = (0..<4).map { vertices[faces[index][$0]].position }
                func size(_ corner: Int) -> Float { simd_length(cross(places[(corner + 1) % 4] - places[corner], places[(corner + 2) % 4] - places[corner])) }
                if min(size(0), size(2)) < min(size(1), size(3)) / 4 { faces[index].divideTheOtherWay() }
            }
        }
    }
}

nonisolated extension Face {
    /// The first corner and the third one are where a tile is divided, so all of them go on by one.
    fileprivate mutating func divideTheOtherWay() {
        let old = self
        self = Face((0..<4).map { FaceCorner(vertex: old[($0 + 1) % 4], uv: old.uv(at: ($0 + 1) % 4), tint: old.tint(at: ($0 + 1) % 4)) }, from: old)
    }

    /// The way on the sheet from a side of the tile across the pixels that lie along it.
    func pixel(besideSideAt corner: Int) -> SIMD2<Float> {
        let start = uv(at: corner), way = uv(at: (corner + 1) % count) - start, middle = (0..<count).reduce(SIMD2<Float>.zero) { $0 + uv(at: $1) } / Float(count) - start
        guard simd_length(way) > 1e-4 else { return .zero }
        var across = simd_normalize(SIMD2(-way.y, way.x))
        if dot(middle, across) < 0 { across = -across }
        guard let axis = (0..<2).first(where: { abs(across[$0]) > 0.999 }) else { return across }
        // A side in the middle of a pixel only has the rest of it.
        let place = start[axis], line = across[axis] > 0 ? (place + 0.01).rounded(.down) + 1 : (place - 0.01).rounded(.up) - 1
        var result = SIMD2<Float>.zero
        result[axis] = line - place
        return result
    }
}
