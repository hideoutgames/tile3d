import Foundation
import simd

nonisolated extension Mesh {
    // MARK: Closing gaps

    /// Fills the space between two lines of edges with rows of tiles. Returns the new faces.
    @discardableResult
    mutating func bridge(_ edges: Set<Edge>, tile: Float) -> Set<Int> {
        let lines = lines(of: edges)
        guard lines.count == 2, var first = lines.first, var second = lines.last else { return [] }
        let table = EdgeTable(self)
        let areClosed = first.first == first.last && second.first == second.last
        func gap(_ a: [Int], _ b: [Int]) -> Float {
            (0..<min(a.count, b.count)).reduce(0) { $0 + simd_distance(position(a[$1]), position(b[$1 * (b.count - 1) / max(a.count - 1, 1)])) }
        }
        if first.count > second.count { swap(&first, &second) }
        var candidates = [second, Array(second.reversed())]
        if areClosed {
            candidates = candidates.flatMap { line in
                (0..<line.count - 1).map { start in
                    let turned = Array(line[start..<line.count - 1] + line[..<start])
                    return turned + [turned[0]]
                }
            }
        }
        second = candidates.min { gap(first, $0) < gap(first, $1) }!

        guard let use = table.uses(of: Edge(first[0], first[1])).first else { return [] }
        let owner = faces[use.face]
        // The new surface runs against the edges of the old one, so both look the same way.
        let turns = owner[use.corner] == first[0]
        let start = faces.count
        func quad(_ a: Int, _ b: Int, _ c: Int, _ d: Int) -> SIMD4<Int32> {
            turns ? SIMD4(Int32(b), Int32(a), Int32(d), Int32(c)) : SIMD4(Int32(a), Int32(b), Int32(c), Int32(d))
        }
        var plans: [SIMD4<Int32>] = [], points = vertices
        if first.count == second.count {
            let length = gap(first, second) / Float(first.count)
            let rows = max(Int((length / max(tile, 1e-3)).rounded()), 1)
            var last = first
            for row in 1...rows {
                var next = second
                if row < rows {
                    next = zip(first, second).map { a, b in
                        points.append(.mix(vertices[a], vertices[b], Float(row) / Float(rows)))
                        return points.count - 1
                    }
                    if areClosed { next[next.count - 1] = next[0] }
                }
                for index in 1..<first.count { plans.append(quad(last[index - 1], last[index], next[index], next[index - 1])) }
                last = next
            }
        } else {
            // Take the shorter diagonal each time.
            var a = 0, b = 0
            while a < first.count - 1 || b < second.count - 1 {
                let isLongWay = a == first.count - 1 || b < second.count - 1
                    && simd_distance(position(first[a]), position(second[b + 1])) < simd_distance(position(first[a + 1]), position(second[b]))
                var corners = isLongWay ? [first[a], second[b + 1], second[b]] : [first[a], first[a + 1], second[b]]
                if turns { corners.reverse() }
                plans.append(SIMD4(Int32(corners[0]), Int32(corners[1]), Int32(corners[2]), -1))
                if isLongWay { b += 1 } else { a += 1 }
            }
        }
        edit { vertices, faces in
            vertices = points
            faces += plans.map { Face(corners: $0, uv: .zero, sheet: owner.sheet) }
        }
        for face in start..<faces.count { fitTexture(of: face, to: owner.uvBounds) }
        weld()
        return Set(start..<faces.count)
    }

    /// Edges sorted into lines of points that hang together. A closed line ends where it starts.
    private func lines(of edges: Set<Edge>) -> [[Int]] {
        var neighbors: [Int: [Int]] = [:]
        for edge in edges.sorted(by: { ($0.a, $0.b) < ($1.a, $1.b) }) {
            neighbors[edge.a, default: []].append(edge.b)
            neighbors[edge.b, default: []].append(edge.a)
        }
        var open = edges
        var result: [[Int]] = []
        let ends = neighbors.keys.sorted { (neighbors[$0]!.count == 2 ? 1 : 0, $0) < (neighbors[$1]!.count == 2 ? 1 : 0, $1) }
        for end in ends {
            var line = [end]
            while let next = neighbors[line.last!]!.first(where: { open.contains(Edge(line.last!, $0)) }) {
                open.remove(Edge(line.last!, next))
                line.append(next)
            }
            if line.count > 1 { result.append(line) }
        }
        return result
    }

    /// The points around the hole that an outer edge belongs to, in the order of a face that would close it.
    func hole(at edge: Edge) -> [Int]? {
        let table = EdgeTable(self)
        guard table.uses(of: edge).count == 1, let use = table.uses(of: edge).first else { return nil }
        var before: [Int: [Int]] = [:]
        for border in table.borders {
            let use = table.uses(of: border)[0], face = faces[use.face]
            before[face[(use.corner + 1) % face.count], default: []].append(face[use.corner])
        }
        let face = faces[use.face]
        var result = [face[(use.corner + 1) % face.count]]
        while let next = before[result.last!]?.popLast() {
            if next == result[0] { return result.count > 2 ? result : nil }
            result.append(next)
        }
        return nil
    }

    /// Closes a hole. Holes made of whole tiles are filled with whole tiles. Returns the new faces.
    @discardableResult
    mutating func fill(_ hole: [Int], tile: Float) -> Set<Int> {
        guard hole.count > 2, let use = EdgeTable(self).uses(of: Edge(hole[0], hole[1])).first else { return [] }
        let owner = faces[use.face], start = faces.count
        let points = hole.map { position($0) }
        let normal = points.indices.reduce(SIMD3<Float>.zero) { $0 + cross(points[$1], points[($1 + 1) % points.count]) }.normalizedOrZero
        guard normal != .zero else { return [] }
        let axes = Self.surfaceAxes(normal: normal)
        let flat = points.map { SIMD2(dot($0 - points[0], axes.right), dot($0 - points[0], axes.up)) }
        let isFlat = points.allSatisfy { abs(dot($0 - points[0], normal)) < 0.01 * tile }
        let isTiled = isFlat && points.indices.allSatisfy { index in
            let cell = flat[index] / tile
            return simd_distance(cell, cell.rounded(.toNearestOrAwayFromZero)) < 0.02
                && abs(simd_distance(points[index], points[(index + 1) % points.count]) - tile) < 0.02 * tile
        }
        if isTiled {
            let low = (flat.dropFirst().reduce(flat[0], simd_min) / tile).rounded(.toNearestOrAwayFromZero)
            let high = (flat.dropFirst().reduce(flat[0], simd_max) / tile).rounded(.toNearestOrAwayFromZero)
            for y in Int(low.y)..<Int(high.y) {
                for x in Int(low.x)..<Int(high.x) where Self.contains(SIMD2(Float(x) + 0.5, Float(y) + 0.5) * tile, in: flat) {
                    let corners = [SIMD2(x, y), SIMD2(x + 1, y), SIMD2(x + 1, y + 1), SIMD2(x, y + 1)].map {
                        points[0] + (axes.right * Float($0.x) + axes.up * Float($0.y)) * tile
                    }
                    if let face = setFace(corners, uv: [.zero, .zero, .zero, .zero], sheet: owner.sheet) { fitTexture(of: face, to: owner.uvBounds) }
                }
            }
        } else if hole.count <= 4 {
            var face = Face(corners: SIMD4(repeating: -1), uv: .zero, sheet: owner.sheet)
            for (slot, vertex) in hole.enumerated() { face[slot] = vertex }
            edit { $1.append(face) }
            fitTexture(of: start, to: owner.uvBounds)
        } else {
            // One tile is laid over the whole hole.
            let low = flat.dropFirst().reduce(flat[0], simd_min), high = flat.dropFirst().reduce(flat[0], simd_max)
            let size = simd_max(high - low, SIMD2(repeating: 1e-5)), area = owner.uvBounds
            let corners = hole.indices.map { index in
                let place = (flat[index] - low) / size
                return FaceCorner(vertex: hole[index], uv: SIMD2(simd_mix(area.min.x, area.max.x, place.x), simd_mix(area.max.y, area.min.y, place.y)), tint: .white)
            }
            let triangles = Self.triangles(of: flat).map { Face($0.map { corners[$0] }, sheet: owner.sheet) }
            edit { $1 += triangles }
        }
        return Set(start..<faces.count)
    }

    private static func contains(_ point: SIMD2<Float>, in outline: [SIMD2<Float>]) -> Bool {
        var isInside = false
        for index in outline.indices {
            let a = outline[index], b = outline[(index + 1) % outline.count]
            if (a.y > point.y) != (b.y > point.y), point.x < (b.x - a.x) * (point.y - a.y) / (b.y - a.y) + a.x { isInside.toggle() }
        }
        return isInside
    }

    /// Cuts a counterclockwise outline into triangles, one ear after the other.
    private static func triangles(of outline: [SIMD2<Float>]) -> [[Int]] {
        var left = Array(outline.indices), result: [[Int]] = []
        while left.count > 3 {
            let ear = left.indices.first { index in
                let ring = [left[(index + left.count - 1) % left.count], left[index], left[(index + 1) % left.count]]
                let (a, b, c) = (outline[ring[0]], outline[ring[1]], outline[ring[2]])
                guard cross(b - a, c - b).z > 1e-7 else { return false }
                return !left.contains { !ring.contains($0) && contains(outline[$0], in: [a, b, c]) }
            } ?? 0
            result.append([left[(ear + left.count - 1) % left.count], left[ear], left[(ear + 1) % left.count]])
            left.remove(at: ear)
        }
        return result + [left]
    }

    // MARK: Beveling

    /// Replaces edges with slanted strips. Returns the new faces.
    @discardableResult
    mutating func bevel(_ selected: Set<Edge>, by amount: Float) -> Set<Int> {
        let table = EdgeTable(self)
        let sharp = selected.filter { table.uses(of: $0).count == 2 }
        guard !sharp.isEmpty, amount > 0 else { return [] }
        let ends = Set(sharp.flatMap { [$0.a, $0.b] })
        let mesh = self
        var points: [SIMD2<Int>: Int] = [:]
        var strips: [Edge: [(start: FaceCorner, end: FaceCorner, outer: (FaceCorner, FaceCorner), sheet: UUID, from: Int)]] = [:]
        /// Sides of the small openings that are left where strips meet, by the vertex that was there.
        var openings: [Int: [(from: Int, to: Int)]] = [:]
        var sources: [Int: (face: Face, corner: Int)] = [:]
        var result: [Face] = [], firstNew = 0

        edit { vertices, faces in
            func share(_ from: Int, _ to: Int) -> Float {
                min(amount / max(simd_distance(mesh.position(from), mesh.position(to)), 1e-5), 0.45)
            }
            /// A corner that moved along a side of its face.
            func along(_ face: Face, _ corner: Int, toward other: Int) -> FaceCorner {
                let from = face[corner], to = face[other], share = share(from, to)
                var moved = FaceCorner.mix(face.corner(corner), face.corner(other), share)
                let key = SIMD2(from, to)
                if points[key] == nil {
                    points[key] = vertices.count
                    vertices.append(.mix(mesh.vertices[from], mesh.vertices[to], share))
                }
                moved.vertex = points[key]!
                return moved
            }
            for face in mesh.faces {
                let count = face.count
                guard face.indices.contains(where: ends.contains) else {
                    result.append(face)
                    continue
                }
                var emitted: [[FaceCorner]] = []
                for corner in 0..<count {
                    let vertex = face[corner], before = (corner + count - 1) % count, after = (corner + 1) % count
                    guard ends.contains(vertex) else {
                        emitted.append([face.corner(corner)])
                        continue
                    }
                    sources[vertex] = sources[vertex] ?? (face, corner)
                    switch (sharp.contains(Edge(face[before], vertex)), sharp.contains(Edge(vertex, face[after]))) {
                    case (false, false):
                        let a = along(face, corner, toward: before), b = along(face, corner, toward: after)
                        emitted.append([a, b])
                        openings[vertex, default: []].append((b.vertex, a.vertex))
                    case (true, false): emitted.append([along(face, corner, toward: after)])
                    case (false, true): emitted.append([along(face, corner, toward: before)])
                    case (true, true):
                        // Both sides move in, so the corner moves along both.
                        let a = share(vertex, face[before]), b = share(vertex, face[after])
                        let here = face.corner(corner), first = face.corner(before), second = face.corner(after)
                        var moved = here
                        moved.uv += (first.uv - here.uv) * a + (second.uv - here.uv) * b
                        var copy = mesh.vertices[vertex]
                        copy.position += (mesh.position(first.vertex) - copy.position) * a + (mesh.position(second.vertex) - copy.position) * b
                        moved.vertex = vertices.count
                        vertices.append(copy)
                        emitted.append([moved])
                    }
                }
                for corner in 0..<count {
                    let after = (corner + 1) % count, edge = Edge(face[corner], face[after])
                    guard sharp.contains(edge) else { continue }
                    strips[edge, default: []].append((emitted[corner].last!, emitted[after].first!, (face.corner(corner), face.corner(after)), face.sheet, face[corner]))
                }
                result += Self.pieces(of: emitted.flatMap(\.self), sheet: face.sheet) { vertices[$0].position }
            }

            firstNew = result.count
            for (edge, sides) in strips.sorted(by: { ($0.key.a, $0.key.b) < ($1.key.a, $1.key.b) }) where sides.count == 2 {
                let (near, far) = (sides[0], sides[1])
                // The strip shows the band that was cut off the first face.
                var outer = near.outer
                (outer.0.vertex, outer.1.vertex) = (far.end.vertex, far.start.vertex)
                result.append(Face([near.end, near.start, outer.0, outer.1], sheet: near.sheet))
                let other = near.from == edge.a ? edge.b : edge.a
                openings[near.from, default: []].append((far.end.vertex, near.start.vertex))
                openings[other, default: []].append((near.end.vertex, far.start.vertex))
            }
            for (vertex, sides) in openings.sorted(by: { $0.key < $1.key }) {
                var next = Dictionary(sides.map { ($0.from, $0.to) }) { first, _ in first }
                guard let source = sources[vertex], let first = sides.first?.from else { continue }
                var ring = [first]
                while let following = next.removeValue(forKey: ring.last!), following != first { ring.append(following) }
                guard ring.count > 2 else { continue }
                let tip = source.face.corner(source.corner)
                let middle = (source.face.uvBounds.min + source.face.uvBounds.max) / 2
                let reach = share(vertex, source.face[(source.corner + 1) % source.face.count])
                let corners = ring.enumerated().map { index, vertex in
                    let turn = Float(index) / Float(ring.count) * 2 * .pi
                    var corner = tip
                    corner.uv = tip.uv + (middle - tip.uv) * reach * (1 + 0.8 * SIMD2(cos(turn), sin(turn)))
                    corner.vertex = vertex
                    return corner
                }
                result += Self.pieces(of: corners, sheet: source.face.sheet) { vertices[$0].position }
            }
            faces = result
        }
        removeUnusedVertices()
        return Set(firstNew..<faces.count)
    }

    // MARK: Moving points

    /// Moves points onto a plane.
    mutating func flatten(_ points: some Sequence<Int>, at place: SIMD3<Float>, normal: SIMD3<Float>) {
        updateVertices(points) { _, vertex in vertex.position -= normal * dot(vertex.position - place, normal) }
    }
}
