import simd

nonisolated extension Mesh {
    struct Crossing: Sendable {
        var face: Int
        var distance: Float
        /// Whether the ray goes in through the front of the face.
        var isEntry: Bool
    }

    /// Every place where a ray passes through the given faces, closest first. An edge between two faces counts once.
    func crossings(_ ray: Ray, faces: [Int]) -> [Crossing] {
        var all: [Crossing] = []
        for index in faces {
            let face = self.faces[index]
            let a = position(face[0]), b = position(face[1]), c = position(face[2])
            var distance = ray.distance(toTriangle: a, b, c)
            if distance == nil, face.count == 4 { distance = ray.distance(toTriangle: a, c, position(face[3])) }
            guard let distance else { continue }
            all.append(Crossing(face: index, distance: distance, isEntry: dot(normal(of: index), ray.direction) < 0))
        }
        all.sort { $0.distance < $1.distance }
        var result: [Crossing] = []
        for crossing in all {
            if let last = result.last, last.isEntry == crossing.isEntry, crossing.distance - last.distance < 1e-4 { continue }
            result.append(crossing)
        }
        return result
    }

    /// Groups of faces that share points. Each group is one solid part, such as an arm.
    var pieces: [[Int]] {
        var parent = Array(vertices.indices)
        func root(_ index: Int) -> Int {
            var index = index
            while parent[index] != index {
                parent[index] = parent[parent[index]]
                index = parent[index]
            }
            return index
        }
        for face in faces {
            let first = root(face[0])
            for corner in 1..<face.count { parent[root(face[corner])] = first }
        }
        var order: [Int: Int] = [:]
        var result: [[Int]] = []
        for (index, face) in faces.enumerated() {
            let key = root(face[0])
            if let known = order[key] {
                result[known].append(index)
            } else {
                order[key] = result.count
                result.append([index])
            }
        }
        return result
    }

    /// For each vertex, the ones it shares an edge with.
    var neighbors: [[Int]] {
        var result = [Set<Int>](repeating: [], count: vertices.count)
        for edge in Set(faces.flatMap(\.edges)) {
            result[edge.a].insert(edge.b)
            result[edge.b].insert(edge.a)
        }
        return result.map { $0.sorted() }
    }
}

/// The solid part of the model under a finger.
nonisolated struct VolumeHit: Sendable {
    var layer: Int
    var face: Int
    var normal: SIMD3<Float>
    var near: SIMD3<Float>
    /// Where the ray leaves the part again. Nil for thin tiles.
    var far: SIMD3<Float>?
    /// All faces of the part.
    var piece: [Int]

    var middle: SIMD3<Float> { far.map { (near + $0) / 2 } ?? near }

    init?(_ ray: Ray, layers: [ModelLayer], pieces: (ModelLayer) -> [[Int]] = { $0.mesh.pieces }) {
        var best: (layer: Int, face: Int, distance: Float)?
        for (index, layer) in layers.enumerated() where layer.isVisible {
            if let hit = layer.mesh.hit(ray), hit.distance < best?.distance ?? .infinity { best = (index, hit.face, hit.distance) }
        }
        guard let best else { return nil }
        layer = best.layer
        face = best.face
        near = ray.point(at: best.distance)
        let mesh = layers[best.layer].mesh
        normal = mesh.normal(of: best.face)
        if dot(normal, ray.direction) > 0 { normal = -normal }
        piece = pieces(layers[best.layer]).first { $0.contains(best.face) } ?? [best.face]
        far = Self.exit(mesh.crossings(ray, faces: piece)).map(ray.point)
    }

    /// The crossing that closes the first solid stretch. A part with a turned tile still closes at its next side.
    private static func exit(_ crossings: [Mesh.Crossing]) -> Float? {
        guard let first = crossings.first else { return nil }
        var depth = 0
        for crossing in crossings {
            depth += crossing.isEntry ? 1 : -1
            if depth == 0, crossing.distance > first.distance + 1e-4 { return crossing.distance }
        }
        return crossings.dropFirst().first { $0.distance > first.distance + 1e-4 }?.distance
    }

    /// Where a joint goes: inside the part, pulled to its middle along each axis when that is close by.
    /// `reach` is how far a joint may move for that, as seen on screen, and `step` is the snapping distance.
    func joint(in mesh: Mesh, camera: OrbitCamera, reach: Float, step: Float) -> SIMD3<Float> {
        let start = middle
        guard far != nil else { return start.snapped(to: step) }
        var result = start.snapped(to: step)
        for axis in 0..<3 {
            var direction = SIMD3<Float>.zero
            direction[axis] = 1
            guard let ahead = mesh.crossings(Ray(origin: start, direction: direction), faces: piece).first?.distance,
                  let behind = mesh.crossings(Ray(origin: start, direction: -direction), faces: piece).first?.distance else { continue }
            let shift = (ahead - behind) / 2
            let seen = abs(shift) * length(SIMD2(dot(direction, camera.right), dot(direction, camera.up)))
            if seen <= reach { result[axis] = start[axis] + shift }
        }
        return result
    }
}
