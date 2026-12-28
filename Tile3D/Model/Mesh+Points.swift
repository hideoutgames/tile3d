import Foundation
import simd

/// Adding single points, on a side of a tile or somewhere inside of one. The tiles there are divided, and nothing else changes.
nonisolated extension Mesh {
    /// Where somebody wants a point, and on which tile. Tiles can lie on each other, so the place alone does not say that.
    struct NewPoint: Sendable, Equatable {
        var place: SIMD3<Float>
        /// The middle of the tile and the way it faces.
        var center: SIMD3<Float>
        var normal: SIMD3<Float>

        func reflected(_ reflection: Reflection) -> NewPoint {
            NewPoint(place: reflection(place), center: reflection(center), normal: reflection.direction(normal))
        }
    }

    private enum Spot {
        case side(Edge, Float)
        /// Between three corners of a tile, by how close the point is to each of them.
        case inside(Int, corners: [Int], shares: SIMD3<Float>)
    }

    // MARK: Finding a place

    /// The point that a finger means. Whatever is closer to a side than `reach` goes onto it, and everything else inside of the tile, both
    /// where the texture has a border between two pixels. `before` and `after` are how many pixels of the side are to either end of it.
    func newPoint(on index: Int, at place: SIMD3<Float>, reach: Float, pixels: Int) -> (point: NewPoint, side: (before: Float, after: Float)?)? {
        let face = faces[index], points = positions(of: index), center = center(of: index)
        var best = (corner: 0, share: Float(0), gap: Float.infinity), room = Float.infinity
        for corner in points.indices {
            let a = points[corner], way = points[(corner + 1) % points.count] - a
            func along(_ point: SIMD3<Float>) -> Float { min(max(dot(point - a, way) / max(dot(way, way), 1e-9), 0), 1) }
            let share = along(place), gap = simd_distance(a + way * share, place)
            if gap < best.gap { best = (corner, share, gap) }
            room = min(room, simd_distance(a + way * along(center), center))
        }
        func point(_ place: SIMD3<Float>) -> NewPoint { NewPoint(place: place, center: center, normal: normal(of: index)) }
        // Even a tiny tile has some room for a point in its middle.
        guard best.gap > min(reach, room / 2) else {
            let side = pixelPlace(face: index, corner: best.corner, share: best.share, pixels: pixels)
            guard side.share > 0.001, side.share < 0.999 else { return nil }
            return (point(simd_mix(points[best.corner], points[(best.corner + 1) % points.count], SIMD3(repeating: side.share))), (side.before, side.after))
        }
        return (point(pixelPlace(in: face, at: place, pixels: Float(pixels)) ?? place), nil)
    }

    /// The closest place inside of a tile where the corners of four pixels meet. Nil when there is none, or when the tile shows no picture.
    private func pixelPlace(in face: Face, at place: SIMD3<Float>, pixels: Float) -> SIMD3<Float>? {
        guard pixels > 0 else { return nil }
        let uvs = (0..<face.count).map(face.uv(at:)), low = uvs.reduce(uvs[0], simd_min), high = uvs.reduce(uvs[0], simd_max)
        let last = ((high - low) / pixels - 1e-3).rounded(.down)
        guard last.min() >= 1 else { return nil }
        for corners in Self.halves(of: face) {
            guard let shares = shares(of: place, between: corners.map { position(face[$0]) }) else { continue }
            let uv = Self.mix(corners.map { SIMD3(uvs[$0], 0) }, shares)
            let steps = simd_clamp(((SIMD2(uv.x, uv.y) - low) / pixels).rounded(.toNearestOrAwayFromZero), SIMD2(repeating: 1), last)
            let goal = low + steps * pixels
            // The picture leads back to the place, in whichever half that is.
            for corners in Self.halves(of: face) {
                let flat = corners.map { SIMD3(uvs[$0], 0) }
                guard let back = Self.shares(of: SIMD3(goal, 0), between: flat), back.min() > -1e-4 else { continue }
                return Self.mix(corners.map { position(face[$0]) }, back)
            }
            return nil
        }
        return nil
    }

    /// The triangles that a tile is drawn with.
    private static func halves(of face: Face) -> [[Int]] { face.count == 4 ? [[0, 1, 2], [0, 2, 3]] : [[0, 1, 2]] }

    /// How much each corner of a triangle counts at a place. Nil outside of it and beside its plane.
    private func shares(of place: SIMD3<Float>, between corners: [SIMD3<Float>]) -> SIMD3<Float>? {
        guard let shares = Self.shares(of: place, between: corners), shares.min() > -1e-4 else { return nil }
        return simd_distance(Self.mix(corners, shares), place) < Mirror.reach ? shares : nil
    }

    private static func mix(_ corners: [SIMD3<Float>], _ shares: SIMD3<Float>) -> SIMD3<Float> {
        let first = corners[0] * shares.x, second = corners[1] * shares.y, third = corners[2] * shares.z
        return first + second + third
    }

    /// The same for the closest place in its plane. Nil when the triangle has no area.
    private static func shares(of place: SIMD3<Float>, between corners: [SIMD3<Float>]) -> SIMD3<Float>? {
        let a = corners[1] - corners[0], b = corners[2] - corners[0], way = place - corners[0]
        let aa = dot(a, a), ab = dot(a, b), bb = dot(b, b), area = aa * bb - ab * ab
        guard area > 1e-12 else { return nil }
        let y = (bb * dot(way, a) - ab * dot(way, b)) / area, z = (aa * dot(way, b) - ab * dot(way, a)) / area
        return SIMD3(1 - y - z, y, z)
    }

    /// What is at a place of the tile that is meant. Nil when there is no such tile, or a point already.
    private func spot(of point: NewPoint) -> Spot? {
        var best: (spot: Spot?, gap: Float)?
        for (index, face) in faces.enumerated() where dot(normal(of: index), point.normal) > 0.99 {
            let gap = simd_distance(center(of: index), point.center)
            guard gap < best?.gap ?? .infinity else { continue }
            let points = positions(of: index)
            if points.contains(where: { simd_distance($0, point.place) < Mirror.reach }) {
                best = (nil, gap)
                continue
            }
            let side = points.indices.first { corner in
                let a = points[corner], way = points[(corner + 1) % points.count] - a, share = dot(point.place - a, way) / max(dot(way, way), 1e-9)
                return 0...1 ~= share && simd_distance(a + way * share, point.place) < Mirror.reach
            }
            if let side {
                let edge = Edge(face[side], face[(side + 1) % face.count]), a = position(edge.a), way = position(edge.b) - a
                best = (.side(edge, dot(point.place - a, way) / dot(way, way)), gap)
            } else {
                for corners in Self.halves(of: face) {
                    guard let shares = shares(of: point.place, between: corners.map { points[$0] }) else { continue }
                    best = (.inside(index, corners: corners, shares: shares), gap)
                    break
                }
            }
        }
        return best?.spot ?? nil
    }

    // MARK: Adding

    /// Adds a point, and the same one on the other sides of a mirror. All of them come at once, so that a tile which is on both sides of the
    /// mirror is divided the same way on each. Returns the new points.
    @discardableResult
    mutating func addPoint(_ point: NewPoint, across mirror: Mirror? = nil) -> Set<Int> {
        let mesh = self
        var added: [Vertex] = [], places: [SIMD3<Float>] = [], sides: [Edge: [(share: Float, vertex: Int)]] = [:], inside: [Int: [FaceCorner]] = [:]
        for point in [point] + (mirror?.reflections ?? []).map(point.reflected) where !places.contains(where: { simd_distance($0, point.place) < Mirror.reach }) {
            places.append(point.place)
            guard let spot = spot(of: point) else { continue }
            let number = vertices.count + added.count
            var vertex: Vertex
            switch spot {
            case .side(let edge, let share):
                vertex = .mix(vertices[edge.a], vertices[edge.b], share)
                sides[edge, default: []].append((share, number))
            case .inside(let face, let corners, let shares):
                // First between two of them, and from there to the third one.
                let half = shares.y + shares.z > 0 ? shares.z / (shares.y + shares.z) : 0, all = corners.map(faces[face].corner)
                vertex = .mix(vertices[all[0].vertex], .mix(vertices[all[1].vertex], vertices[all[2].vertex], half), 1 - shares.x)
                var corner = FaceCorner.mix(all[0], .mix(all[1], all[2], half), 1 - shares.x)
                corner.vertex = number
                inside[face, default: []].append(corner)
            }
            vertex.position = point.place
            added.append(vertex)
        }
        guard !added.isEmpty else { return [] }

        let split = Array(sides.keys), first = vertices.count
        edit { vertices, faces in
            vertices += added
            let known = vertices
            var result: [Face] = []
            result.reserveCapacity(faces.count + added.count * 6)
            for (index, face) in faces.enumerated() {
                let middle = inside[index] ?? []
                guard !middle.isEmpty || face.edges.contains(where: split.contains) else {
                    result.append(face)
                    continue
                }
                var rim: [FaceCorner] = []
                for corner in 0..<face.count {
                    let next = (corner + 1) % face.count, edge = Edge(face[corner], face[next]), isForward = face[corner] == edge.a
                    rim.append(face.corner(corner))
                    for new in (sides[edge] ?? []).sorted(by: { isForward == ($0.share < $1.share) }) {
                        var between = FaceCorner.mix(face.corner(corner), face.corner(next), isForward ? new.share : 1 - new.share)
                        between.vertex = new.vertex
                        rim.append(between)
                    }
                }
                func position(_ vertex: Int) -> SIMD3<Float> { known[vertex].position }
                if middle.isEmpty {
                    result += Self.pieces(of: rim, from: face, mirror: mirror, position: position)
                } else if middle.count == 1, rim.count == 4, !mesh.isFlat(index), let half = Self.halves(of: face).first(where: { mesh.holds(middle[0], known[middle[0].vertex].position, $0, of: face) }) {
                    // A bent tile keeps its shape when only the half with the point is divided.
                    let rest = Self.halves(of: face).first { $0 != half }!
                    result.append(Face(rest.map { rim[$0] }, from: face))
                    result += Self.pieces(of: half.map { rim[$0] }, around: middle, normal: mesh.normal(of: index), position: position).map { Face($0, from: face) }
                } else {
                    result += Self.pieces(of: rim, around: middle, normal: mesh.normal(of: index), position: position).map { Face($0, from: face) }
                }
            }
            faces = result
        }
        return Set(first..<first + added.count)
    }

    private func isFlat(_ face: Int) -> Bool {
        let points = positions(of: face)
        return points.count < 4 || abs(dot(cross(points[1] - points[0], points[2] - points[0]).normalizedOrZero, points[3] - points[0])) < Self.weldDistance
    }

    private func holds(_ corner: FaceCorner, _ place: SIMD3<Float>, _ half: [Int], of face: Face) -> Bool {
        shares(of: place, between: half.map { position(face[$0]) }) != nil
    }

    /// The tiles between the rim of a tile and some points inside of it. Every corner goes to the point that is closest, which is the same on
    /// all sides of a mirror.
    private static func pieces(of rim: [FaceCorner], around middle: [FaceCorner], normal: SIMD3<Float>, position: (Int) -> SIMD3<Float>) -> [[FaceCorner]] {
        let places = middle.map { position($0.vertex) }
        // A corner on the mirror is as close to one side as to the other.
        let closest = rim.map { corner -> [Int] in
            let gaps = places.map { simd_distance($0, position(corner.vertex)) }, least = gaps.min()!
            return gaps.indices.filter { gaps[$0] < least + Mirror.reach }
        }
        var result: [[FaceCorner]] = [], ends: [(from: Int, to: Int)] = []
        for index in rim.indices {
            let next = (index + 1) % rim.count, here = closest[index], there = closest[next]
            let shared = here.first(where: there.contains), from = shared ?? here[0], to = shared ?? there[0]
            ends.append((from, to))
            result.append(from == to ? [rim[index], rim[next], middle[from]] : [rim[index], rim[next], middle[to], middle[from]])
        }
        for index in rim.indices {
            let before = ends[(index + rim.count - 1) % rim.count].to, after = ends[index].from
            if before != after { result.append([rim[index], middle[after], middle[before]]) }
        }
        guard middle.count > 2 else { return result }
        // Four points of two mirrors have room between them.
        let axes = surfaceAxes(normal: normal), center = places.reduce(.zero, +) / Float(places.count)
        func angle(_ place: SIMD3<Float>) -> Float { atan2(dot(place - center, axes.up), dot(place - center, axes.right)) }
        return result + [middle.indices.sorted { angle(places[$0]) < angle(places[$1]) }.map { middle[$0] }]
    }

    // MARK: Tiles on both sides of a mirror

    /// Divides an outline that is its own mirror image, so that both halves get the same pieces. Nil for all others. `rest` divides what is left
    /// of a half.
    static func symmetricPieces(of points: [SIMD3<Float>], across mirror: Mirror, quality: ([Int]) -> Float, rest: ([Int]) -> [[Int]]) -> [[Int]]? {
        let count = points.count
        for axis in mirror.axes {
            let sides = points.map { point -> Int in
                let side = point[axis] - mirror.place[axis]
                return abs(side) < Mirror.reach ? 0 : side > 0 ? 1 : -1
            }
            guard sides.contains(1), sides.contains(-1), let first = sides.indices.first(where: { sides[$0] == 1 && sides[($0 + count - 1) % count] != 1 }) else { continue }
            let reflection = Reflection(across: [axis], at: mirror.place)
            let twins = points.map { point in points.firstIndex { simd_distance($0, reflection(point)) < Mirror.reach } }
            guard !twins.contains(nil) else { continue }
            // From the mirror along one side of it to the mirror again. What lies on it belongs to both sides.
            var chain = [first]
            while sides[(chain.last! + 1) % count] == 1 { chain.append((chain.last! + 1) % count) }
            let top = sides[(first + count - 1) % count] == 0 ? (first + count - 1) % count : nil, end = (chain.last! + 1) % count, bottom = sides[end] == 0 ? end : nil
            let others = chain.map { twins[$0]! }

            // Either rungs from one side to the other, like a ladder.
            var ladder = zip(chain, others).enumerated().dropLast().map { [$0.element.1, $0.element.0, chain[$0.offset + 1], others[$0.offset + 1]] }
            if let top { ladder.append([top, chain[0], others[0]]) }
            if let bottom { ladder.append([chain.last!, bottom, others.last!]) }
            // Or one piece in the middle, from end to end, with what is left on either side of it.
            var column: [[Int]] = []
            switch (top, bottom) {
            case (nil, nil): column.append([others[0], chain[0], chain.last!, others.last!])
            case (let top?, nil): column.append([top, chain.last!, others.last!])
            case (nil, let bottom?): column.append([others[0], chain[0], bottom])
            case (_?, _?): break
            }
            for half in [[top].compactMap(\.self) + chain + [bottom].compactMap(\.self), [bottom].compactMap(\.self) + others.reversed() + [top].compactMap(\.self)] where half.count > 2 {
                column += rest(half)
            }
            func worst(_ pieces: [[Int]]) -> Float { pieces.map(quality).min() ?? 0 }
            let best = worst(ladder) > worst(column) ? ladder : column
            if worst(best) > 1e-3 { return best }
        }
        return nil
    }
}
