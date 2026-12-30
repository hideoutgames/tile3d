import simd

/// Where new tiles can grow.
nonisolated extension Mesh {
    /// The ways that new tiles can go from some edges together: on with the surface of a tile there, or straight up from it. None of them runs along
    /// a tile that is there already. Empty when the edges have no way in common.
    func growths(from edges: Set<Edge>, _ table: EdgeTable) -> [SIMD3<Float>] {
        let ways = edges.sorted { ($0.a, $0.b) < ($1.a, $1.b) }.map { edge -> [SIMD3<Float>] in
            let uses = table.uses(of: edge), out = uses.map { outward(of: $0) }
            return (out + uses.map { normal(of: $0.face) }).filter { way in way != .zero && !out.contains { dot($0, way) < -0.97 } }
        }
        guard let first = ways.first else { return [] }
        var result: [SIMD3<Float>] = []
        for way in first {
            let closest = ways.compactMap { others in others.max { dot($0, way) < dot($1, way) } }
            guard closest.count == ways.count, closest.allSatisfy({ dot($0, way) > 0.5 }), case let common = closest.reduce(.zero, +).normalizedOrZero, common != .zero else { continue }
            if !result.contains(where: { dot($0, common) > 0.98 }) { result.append(common) }
        }
        if !result.isEmpty { return result }
        // In a corner that bends inward, tiles are everywhere but in between.
        let between = edges.map { edge in table.uses(of: edge).reduce(SIMD3<Float>.zero) { $0 + normal(of: $1.face) }.normalizedOrZero }, common = between.reduce(.zero, +).normalizedOrZero
        return common != .zero && between.allSatisfy { dot($0, common) > 0.3 } ? [common] : []
    }

    /// The direction that continues the surface of a tile past one of its sides.
    func outward(of use: EdgeTable.Use) -> SIMD3<Float> {
        let face = faces[use.face], along = position(face[(use.corner + 1) % face.count]) - position(face[use.corner])
        return cross(along, normal(of: use.face)).normalizedOrZero
    }

    /// Some tiles, sorted by where they look. Those that go over into each other softly stay together, and so does everything that looks the same way.
    /// The way is nil for tiles that go all around something.
    func sides(of selected: Set<Int>) -> [(faces: Set<Int>, way: SIMD3<Float>?)] {
        let table = EdgeTable(self), normals = Dictionary(uniqueKeysWithValues: selected.map { ($0, normal(of: $0)) })
        var left = selected, result: [(faces: Set<Int>, way: SIMD3<Float>?)] = []
        while let start = left.min() {
            var side: Set<Int> = [start], queue = [start]
            left.remove(start)
            while let face = queue.popLast() {
                for edge in faces[face].edges {
                    for use in table.uses(of: edge) where left.contains(use.face) && dot(normals[use.face]!, normals[face]!) > 0.45 {
                        left.remove(use.face)
                        side.insert(use.face)
                        queue.append(use.face)
                    }
                }
            }
            let middle = side.reduce(SIMD3<Float>.zero) { $0 + normals[$1]! }.normalizedOrZero, isOneWay = middle != .zero && side.allSatisfy { dot(normals[$0]!, middle) > 0.5 }
            if isOneWay, let same = result.firstIndex(where: { $0.way.map { dot($0, middle) > 0.999 } ?? false }) { result[same].faces.formUnion(side) } else { result.append((side, isOneWay ? middle : nil)) }
        }
        return result
    }

    /// Moves tiles outward that go around something round, so that it gets thicker. New tiles close the gap at their rim.
    func thickened(_ selected: Set<Int>, by distance: Float) -> (mesh: Mesh, faces: Set<Int>) {
        var ways: [Int: [SIMD3<Float>]] = [:], uses: [Edge: Int] = [:]
        for face in selected.sorted() {
            let way = normal(of: face)
            for point in faces[face].indices where !(ways[point] ?? []).contains(where: { dot($0, way) > 0.999 }) { ways[point, default: []].append(way) }
            for edge in faces[face].edges { uses[edge, default: 0] += 1 }
        }
        var points = vertices, copies: [Int: Int] = [:], result = faces, areas: [Int: (min: SIMD2<Float>, max: SIMD2<Float>)] = [:]
        for (point, around) in ways.sorted(by: { $0.key < $1.key }) {
            let way = around.reduce(.zero, +).normalizedOrZero
            copies[point] = points.count
            // Between two sides it has to go farther, so that both of them end up as far away as they should.
            var copy = vertices[point]
            copy.position = (copy.position + way * distance / max(around.map { dot($0, way) }.min()!, 0.35)).settled
            points.append(copy)
        }
        for face in selected.sorted() {
            let old = faces[face], count = old.count
            for corner in 0..<count {
                let from = old[corner], to = old[(corner + 1) % count]
                if uses[Edge(from, to)] == 1 {
                    var wall = Face(corners: SIMD4(Int32(from), Int32(to), Int32(copies[to]!), Int32(copies[from]!)), uv: .zero, sheet: old.sheet)
                    (wall.bone, wall.isSmooth) = (old.bone, false)
                    areas[result.count] = old.uvBounds
                    result.append(wall)
                }
                result[face][corner] = copies[from]!
            }
        }
        var mesh = Mesh(vertices: points, faces: result)
        for (wall, area) in areas { mesh.fitTexture(of: wall, to: area) }
        mesh.removeUnusedVertices()
        return (mesh, selected)
    }
}
