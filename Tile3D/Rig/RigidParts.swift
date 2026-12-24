import Foundation
import simd

/// Tiles that follow a bone as a whole.
///
/// The model that people edit stays closed. Only while it moves, it is taken apart where two bones meet, so that every
/// block keeps its shape, and the cut sides are covered so that nobody looks inside.
nonisolated extension Mesh {
    /// Whether taking the mesh apart changes anything.
    var hasRigidTiles: Bool { faces.contains { $0.bone >= 0 } }

    func takenApart() -> Mesh {
        guard hasRigidTiles else { return self }
        struct Copy: Hashable { let vertex: Int, bone: Int32 }
        var places: [Copy: Int] = [:]
        var parts: [Vertex] = []
        func follow(_ bone: Int32, _ vertex: inout Vertex) {
            (vertex.bones, vertex.weights) = bone == Face.still ? (SIMD4(repeating: -1), .zero) : (SIMD4(bone, -1, -1, -1), SIMD4(1, 0, 0, 0))
        }
        func place(_ vertex: Int, _ bone: Int32) -> Int {
            let copy = Copy(vertex: vertex, bone: bone)
            if let known = places[copy] { return known }
            var moved = vertices[vertex]
            if bone != -1 { follow(bone, &moved) }
            places[copy] = parts.count
            parts.append(moved)
            return parts.count - 1
        }
        var result = faces.map { face in
            var face = face
            for corner in 0..<face.count { face[corner] = place(face[corner], face.bone) }
            return face
        }
        for (bone, covers) in covers() {
            for cover in covers {
                result += tiles(for: cover, bone: bone, corner: { place($0, bone) }, middle: { position in
                    var middle = Vertex(position: position)
                    follow(bone, &middle)
                    parts.append(middle)
                    return parts.count - 1
                })
            }
        }
        return Mesh(vertices: parts, faces: result)
    }

    // MARK: Cuts

    /// A tile and the number of its corner where an edge begins.
    private struct TileEdge { var face: Int, corner: Int }

    /// One side of a cover. Sides that divide a cover lie inside the part and touch no tile.
    private struct Rim {
        var from: Int
        var to: Int
        /// The tile next to it, or one close by.
        var tile: TileEdge
        var touchesTile = true

        var edge: Edge { Edge(from, to) }
    }

    /// The tiles of one bone with everything that closes them.
    private struct Part {
        /// Edges that still need something on their other side, in the direction that it has to run.
        var open: [Edge: Rim] = [:]
        var covers: [[Rim]] = []

        mutating func touch(_ rim: Rim) { open[rim.edge] = open[rim.edge] == nil ? rim : nil }

        mutating func add(_ cover: [Rim]) {
            covers.append(cover)
            for side in cover { touch(Rim(from: side.to, to: side.from, tile: side.tile, touchesTile: false)) }
        }
    }

    /// The covers of each bone's part, as closed lines seen from outside.
    private func covers() -> [(bone: Int32, covers: [[Rim]])] {
        let borders = borders()
        guard !borders.isEmpty else { return [] }
        var parts: [Int32: Part] = [:]
        for tiles in borders.values {
            for tile in tiles where faces[tile.face].bone != -1 {
                let face = faces[tile.face]
                // A cover looks the other way than the tile, so it runs along the edge in the other direction.
                parts[face.bone, default: Part()].touch(Rim(from: face[(tile.corner + 1) % face.count], to: face[tile.corner], tile: tile))
            }
        }
        for bone in parts.keys { close(&parts[bone]!) }
        // The side of a body that an arm has always hidden was never built. It is the cover of the arm, seen from behind.
        for (bone, covers) in parts.mapValues(\.covers).sorted(by: { $0.key < $1.key }) {
            for cover in covers {
                guard let other = neighbor(of: cover, bone, borders), let back = back(of: cover, for: other, borders),
                      cover.count(where: { parts[other]!.open[$0.edge] != nil }) > 1 else { continue }
                parts[other]!.add(back)
            }
        }
        for bone in parts.keys { close(&parts[bone]!) }
        return parts.sorted { $0.key < $1.key }.map { ($0.key, $0.value.covers) }
    }

    /// Edges between tiles that follow different bones.
    private func borders() -> [Edge: [TileEdge]] {
        var first: [Edge: Int32] = [:], shared: Set<Edge> = []
        first.reserveCapacity(faces.count * 2)
        for face in faces {
            for corner in 0..<face.count {
                let edge = Edge(face[corner], face[(corner + 1) % face.count])
                if let known = first[edge] {
                    if known != face.bone { shared.insert(edge) }
                } else {
                    first[edge] = face.bone
                }
            }
        }
        guard !shared.isEmpty else { return [:] }
        var result: [Edge: [TileEdge]] = [:]
        for (index, face) in faces.enumerated() {
            for corner in 0..<face.count {
                let edge = Edge(face[corner], face[(corner + 1) % face.count])
                if shared.contains(edge) { result[edge, default: []].append(TileEdge(face: index, corner: corner)) }
            }
        }
        return result
    }

    private func close(_ part: inout Part) {
        for loop in loops(Array(part.open.values)) {
            for cover in flatParts(loop) where isInside(cover) { part.add(cover) }
        }
    }

    /// The bone that has most of the tiles on the other side of a cover.
    private func neighbor(of cover: [Rim], _ bone: Int32, _ borders: [Edge: [TileEdge]]) -> Int32? {
        var votes: [Int32: Float] = [:]
        for side in cover where side.touchesTile {
            for tile in borders[side.edge] ?? [] where faces[tile.face].bone != bone {
                votes[faces[tile.face].bone, default: 0] += simd_distance(position(side.from), position(side.to))
            }
        }
        return votes.max { ($0.value, $1.key) < ($1.value, $0.key) }.flatMap { $0.key != -1 ? $0.key : nil }
    }

    private func back(of cover: [Rim], for bone: Int32, _ borders: [Edge: [TileEdge]]) -> [Rim]? {
        let tiles = cover.map { side in borders[side.edge]?.first { faces[$0.face].bone == bone } }
        guard let any = tiles.lazy.compactMap(\.self).first else { return nil }
        return zip(cover, tiles).reversed().map { side, tile in
            Rim(from: side.to, to: side.from, tile: tile ?? any, touchesTile: tile != nil)
        }
    }

    /// Joins sides end to end. Lines that do not close, such as the border of a flat figure, need no cover.
    private func loops(_ sides: [Rim]) -> [[Rim]] {
        var next = Dictionary(grouping: sides.sorted { ($0.from, $0.to) < ($1.from, $1.to) }, by: \.from)
        var result: [[Rim]] = []
        for start in next.keys.sorted() {
            while next[start]?.isEmpty == false {
                var path: [Rim] = []
                var place = start
                while let side = next[place]?.popLast() {
                    path.append(side)
                    place = side.to
                    // Two loops that touch in one point are two covers.
                    if let begin = path.firstIndex(where: { $0.from == place }) {
                        if path.count - begin > 2 { result.append(Array(path[begin...])) }
                        path.removeSubrange(begin...)
                    }
                }
            }
        }
        return result
    }

    // MARK: Covers

    private struct Corner {
        var vertex: Int
        var uv: SIMD2<Float>
        var tint: RGBA
    }

    /// Twice the area inside a closed line, pointing away from it. Every other point is measured from the first one.
    private func across(_ points: [SIMD3<Float>]) -> SIMD3<Float> {
        points.indices.dropFirst().dropLast().reduce(.zero) { $0 + cross(points[$1] - points[0], points[$1 + 1] - points[0]) }
    }

    /// Divides a cut that turns a corner, such as the one between a leg, the body and the other leg.
    private func flatParts(_ sides: [Rim]) -> [[Rim]] {
        var rest = sides, result: [[Rim]] = []
        while rest.count > 4, let run = longestFlatRun(rest), run.length < rest.count {
            let turned = Array(rest[run.start...] + rest[..<run.start])
            let part = Array(turned[..<run.length])
            let first = part[0].from, last = part[run.length - 1].to
            rest = [Rim(from: first, to: last, tile: part[0].tile, touchesTile: false)] + turned[run.length...]
            // What is left may be nothing but the same line with more points on it.
            if simd_length(across(rest.map { position($0.from) })) < 1e-7 { return result + [turned] }
            result.append(part + [Rim(from: last, to: first, tile: part[0].tile, touchesTile: false)])
        }
        return result + [rest]
    }

    /// The most sides in a row that lie in one plane, as long as that is not the plane of the tiles around them.
    private func longestFlatRun(_ sides: [Rim]) -> (start: Int, length: Int)? {
        var best: (start: Int, length: Int)?
        let count = sides.count
        for start in 0..<count {
            let origin = position(sides[start].from)
            var normal = SIMD3<Float>.zero, isFree = true
            for length in 1...count {
                let side = sides[(start + length - 1) % count], place = position(side.to) - origin
                if normal == .zero {
                    let turn = cross(position(side.from) - origin, place)
                    if simd_length(turn) > 1e-7 { normal = normalize(turn) }
                } else if abs(dot(place, normal)) > 1e-4 {
                    break
                }
                guard normal != .zero else { continue }
                isFree = (0..<length).allSatisfy { index in
                    let side = sides[(start + index) % count]
                    return !side.touchesTile || abs(dot(self.normal(of: side.tile.face), normal)) < 0.9
                }
                guard isFree else { break }
                if length > 2, length > best?.length ?? 0 { best = (start, length) }
            }
            if best?.length == count { break }
        }
        return best
    }

    /// A hole in a flat sheet of tiles has no inside, so nothing covers it.
    private func isInside(_ cover: [Rim]) -> Bool {
        let normal = across(cover.map { position($0.from) }).normalizedOrZero
        return normal != .zero && cover.contains { abs(dot(self.normal(of: $0.tile.face), normal)) < 0.99 }
    }

    /// Fills a cover with the tiles around it, folded inward over the edge.
    /// `corner` gives the new number of a vertex, and `middle` adds a point.
    private func tiles(for sides: [Rim], bone: Int32, corner: (Int) -> Int, middle: (SIMD3<Float>) -> Int) -> [Face] {
        let points = sides.map { position($0.from) }, count = points.count
        let normal = across(points).normalizedOrZero, center = points.reduce(.zero, +) / Float(count)
        func face(_ side: Rim, _ corners: [Corner]) -> Face {
            var face = Face(corners: SIMD4(repeating: -1), uv: .zero, sheet: faces[side.tile.face].sheet)
            face.bone = bone
            for (slot, corner) in corners.enumerated() {
                face[slot] = corner.vertex
                face.setUV(corner.uv, at: slot)
                face.setTint(corner.tint, at: slot)
            }
            return face
        }
        /// Both ends of a side, and what the tile next to it shows in its middle.
        func texture(_ side: Rim) -> (from: Corner, to: Corner, middle: SIMD2<Float>) {
            let tile = faces[side.tile.face], start = (side.tile.corner + 1) % tile.count, end = side.tile.corner
            let middle = (0..<tile.count).reduce(SIMD2<Float>.zero) { $0 + tile.uv(at: $1) } / Float(tile.count)
            return (
                Corner(vertex: corner(side.from), uv: side.touchesTile ? tile.uv(at: start) : middle, tint: tile.tint(at: start)),
                Corner(vertex: corner(side.to), uv: side.touchesTile ? tile.uv(at: end) : middle, tint: tile.tint(at: end)), middle)
        }
        if points.indices.allSatisfy({ dot(cross(points[$0] - center, points[($0 + 1) % count] - center), normal) > 1e-9 }) {
            let point = middle(center)
            return sides.map { side in
                let edge = texture(side)
                return face(side, [edge.from, edge.to, Corner(vertex: point, uv: edge.middle, tint: edge.from.tint)])
            }
        }
        // Clips one ear after the other.
        var left = Array(sides.indices), result: [Face] = []
        while left.count > 2 {
            let ear = left.indices.first { index in
                let a = points[left[(index + left.count - 1) % left.count]], b = points[left[index]], c = points[left[(index + 1) % left.count]]
                guard dot(cross(b - a, c - b), normal) > 1e-9 else { return false }
                return !left.contains { other in
                    let p = points[other]
                    guard p != a, p != b, p != c else { return false }
                    return [(a, b), (b, c), (c, a)].allSatisfy { dot(cross($0.1 - $0.0, p - $0.0), normal) >= 0 }
                }
            } ?? 0
            let before = left[(ear + left.count - 1) % left.count], own = left[ear], after = left[(ear + 1) % left.count]
            let edge = texture(sides[own])
            result.append(face(sides[own], [
                Corner(vertex: corner(sides[before].from), uv: edge.middle, tint: edge.from.tint), edge.from,
                Corner(vertex: corner(sides[after].from), uv: edge.to.uv, tint: edge.to.tint)
            ]))
            left.remove(at: ear)
        }
        return result
    }
}

/// Keeps the taken apart meshes, which only change when someone edits the model or its weights.
@MainActor
enum RigidParts {
    private static var known: [UUID: (revision: Revision, mesh: Mesh)] = [:]

    static func mesh(of layer: ModelLayer) -> Mesh {
        if let cached = known[layer.id], cached.revision == layer.mesh.revision { return cached.mesh }
        if known.count > 200 { known = [:] }
        let mesh = layer.mesh.takenApart()
        known[layer.id] = (layer.mesh.revision, mesh)
        return mesh
    }
}
