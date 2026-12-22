import simd

nonisolated extension Mesh {
    struct Crossing: Sendable {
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
            all.append(Crossing(distance: distance, isEntry: dot(normal(of: index), ray.direction) < 0))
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

    /// Where a joint goes: at the depth where the part is centered, still under the finger, and then pulled to the
    /// middle of the part along the other directions when that is close by. `reach` is how far that may move the
    /// joint as seen on screen, and `step` is the snapping distance.
    func joint(in mesh: Mesh, camera: OrbitCamera, reach: Float, step: Float) -> SIMD3<Float> {
        guard let far, near != far else { return middle.snapped(to: step) }
        let start = middle, direction = normalize(far - near)
        // Where the part begins and ends along each axis.
        let walls = (0..<3).map { axis -> ClosedRange<Float>? in
            var side = SIMD3<Float>.zero
            side[axis] = 1
            guard let ahead = mesh.crossings(Ray(origin: start, direction: side), faces: piece).first?.distance,
                  let behind = mesh.crossings(Ray(origin: start, direction: -side), faces: piece).first?.distance else { return nil }
            return start[axis] - behind...start[axis] + ahead
        }
        func center(_ wall: ClosedRange<Float>) -> Float { (wall.lowerBound + wall.upperBound) / 2 }
        func travel(_ axis: Int) -> Float { (walls[axis]!.upperBound - walls[axis]!.lowerBound) / abs(direction[axis]) }
        // The axis that the ray crosses in the shortest way decides the depth.
        let depth = (0..<3).filter { walls[$0] != nil && abs(direction[$0]) > 0.05 }.min { travel($0) < travel($1) }
        var place = start
        if let depth { place += direction * ((center(walls[depth]!) - start[depth]) / direction[depth]) }
        var result = place.snapped(to: step)
        for axis in 0..<3 {
            guard let wall = walls[axis] else { continue }
            var side = SIMD3<Float>.zero
            side[axis] = 1
            let seen = abs(center(wall) - place[axis]) * length(SIMD2(dot(side, camera.right), dot(side, camera.up)))
            // A spine belongs on the line that the model is mirrored across, so parts there pull twice as far.
            let isOnMirrorLine = axis == 0 && abs(center(wall)) < Skeleton.touchDistance
            if axis == depth || seen <= reach * (isOnMirrorLine ? 2 : 1) {
                result[axis] = center(wall)
            } else {
                result[axis] = min(max(result[axis], wall.lowerBound), wall.upperBound)
            }
        }
        return result
    }
}
