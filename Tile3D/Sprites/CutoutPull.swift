import simd

/// Pulls pictures that were cut out. Flat ones get a body, and those that have one only become thicker or thinner.
nonisolated struct CutoutPull {
    private let mesh: Mesh
    private let faces: Set<Int>
    /// From the back to the front, along every wall. Nil for something flat.
    private let walls: [SIMD3<Float>]?
    /// How long a pixel is. Nothing gets thinner than that.
    private let pixel: Float

    /// Nil when the tiles belong to something else, or are no pictures of that kind.
    init?(_ mesh: Mesh, faces: Set<Int>, cutouts: Set<Int>, _ edges: EdgeTable) {
        guard let first = faces.min(), let plane = mesh.picturePlane(of: first) else { return nil }
        (self.mesh, self.faces, pixel) = (mesh, faces, simd_length(plane.right))
        if faces.isSubset(of: cutouts), faces.allSatisfy({ face in mesh.faces[face].edges.allSatisfy { edges.uses(of: $0).allSatisfy { faces.contains($0.face) } } }) {
            walls = nil
            return
        }
        // What the front shows at each of its points.
        var front: [Int: [SIMD2<Float>]] = [:], ways: [SIMD3<Float>] = []
        for index in faces { for corner in 0..<mesh.faces[index].count { front[mesh.faces[index][corner], default: []].append(mesh.faces[index].uv(at: corner)) } }
        for index in mesh.faces(using: Set(front.keys)) where !faces.contains(index) {
            let wall = mesh.faces[index]
            // Every wall has to go on with what the front shows, and stretches a single pixel of it to the back.
            guard wall.count == 4, let start = (0..<4).first(where: { front[wall[$0]] != nil && front[wall[($0 + 1) % 4]] != nil }) else { return nil }
            for (near, far) in [(start, (start + 3) % 4), ((start + 1) % 4, (start + 2) % 4)] {
                guard front[wall[far]] == nil, front[wall[near]]!.contains(where: { simd_distance($0, wall.uv(at: near)) < 0.02 }),
                      (0.05...1.02).contains(simd_distance(wall.uv(at: near), wall.uv(at: far))) else { return nil }
                ways.append(mesh.position(wall[near]) - mesh.position(wall[far]))
            }
        }
        guard !ways.isEmpty else { return nil }
        walls = ways
    }

    /// Also tells where the tiles are that moved.
    func moved(by offset: SIMD3<Float>) -> (mesh: Mesh, faces: Set<Int>) {
        var result = mesh
        guard let walls else {
            // Somebody who pulls a picture to the back leaves its front where it is, and moves the other side.
            var source = mesh
            source.flip(faces.filter { dot(mesh.normal(of: $0), offset) < 0 })
            result.removeFaces(faces)
            let first = result.faces.count
            result.append(source.thickened(faces.sorted()) { _ in offset })
            return (result, Set(first..<first + faces.count))
        }
        // The front never gets to the back, no matter how far somebody pushes.
        let share = walls.reduce(Float(1)) { share, wall in
            let length = simd_length(wall), change = dot(offset, wall) / length
            return length + change < min(pixel, length) ? min(share, max(length - pixel, 0) / -change) : share
        }
        result.updateVertices(mesh.vertices(of: faces)) { $1.position += offset * share }
        return (result, faces)
    }
}

nonisolated extension Mesh {
    /// The tiles that show one picture together with a piece of it. A picture that was cut out has many pieces, and nobody cares where they begin.
    /// Any other tile is alone.
    func picture(around start: Int, on sheets: [Sheet]) -> Set<Int> {
        guard !cutouts(among: [start], on: sheets).isEmpty, let plane = picturePlane(of: start) else { return [start] }
        let sheet = faces[start].sheet, normal = normal(of: start)
        let near = spread(from: [start]) { _, next in
            let face = faces[next]
            return face.sheet == sheet && dot(self.normal(of: next), normal) > 0.999
                && (0..<face.count).allSatisfy { simd_distance(plane(face.uv(at: $0)), position(face[$0])) < Self.weldDistance }
        }
        return cutouts(among: near, on: sheets)
    }

    /// Pieces that only show solid pixels, although the tiles on the sheet that they come from have clear ones.
    func cutouts(among tiles: some Sequence<Int>, on sheets: [Sheet]) -> Set<Int> {
        var known: [TileArea: Bool] = [:]
        return Set(tiles.filter { index in
            // On a texture there is nothing around any face.
            guard faces.indices.contains(index), let sheet = sheets.first(where: { $0.id == faces[index].sheet }), !sheet.isUnwrapped else { return false }
            let look = TileArea(faces[index])
            if let known = known[look] { return known }
            let tiles = sheet.tiles(touching: look.area), whole = sheet.area(ofTiles: tiles).intersection(sheet.bounds), solid = sheet.solidParts(of: whole, least: 1)
            let own = look.area.intersection(whole)
            let result = solid.contains(0) && (own.y..<own.maxY).allSatisfy { y in (own.x..<own.maxX).allSatisfy { solid[(y - whole.y) * whole.width + $0 - whole.x] > 0 } }
            known[look] = result
            return result
        })
    }
}
