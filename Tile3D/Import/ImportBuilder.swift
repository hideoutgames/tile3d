import Foundation
import simd

/// Makes a project from what a file says.
///
/// Parts find their place and size first. Then materials become sheets, polygons become tiles, and bones and motion come last.
nonisolated struct ImportBuilder {
    let scene: ImportScene
    let name: String
    /// The parts of the file with all points where they belong in the scene.
    private(set) var parts: [ImportScene.Part]
    /// Where every node is while nothing moves.
    private(set) var places: [simd_float4x4] = []
    /// Where everything without a parent hangs from.
    private(set) var space: simd_float4x4

    static func project(from scene: ImportScene, named name: String) throws -> Project {
        var builder = ImportBuilder(scene, name: name)
        return try builder.build()
    }

    private init(_ scene: ImportScene, name: String) { (self.scene, self.name, parts, space) = (scene, name, scene.parts, scene.space) }

    private mutating func build() throws -> Project {
        removeExtras()
        placeEverything()
        parts.removeAll(where: \.polygons.isEmpty)
        guard !parts.isEmpty else { throw ImportError.empty }
        var paint = ImportPaint(scene, parts: parts, name: name)
        let pixelsPerUnit = settle(density: paint.density(of: parts))
        let (low, high) = bounds, size = max((high - low).max(), 0.01)

        var rig = ImportRig(scene, parts: parts, places: places, size: size), object = SceneObject(name: name, layers: [])
        object.skeleton = rig.skeleton
        var tiles: [ImportTiles.Tile] = []
        let groups = groups(rig)
        for group in groups {
            var maker = ImportTiles(paint: paint, pixelsPerUnit: Float(pixelsPerUnit), isRigid: rig.isRigid)
            for part in group.parts { maker.add(parts[part], hold: rig.holds[part]) }
            maker.finish()
            tiles += maker.tiles
            var mesh = maker.mesh
            // Takes away the tiny errors that all the turning has left behind.
            mesh.transform(by: .identity)
            object.layers.append(ModelLayer(name: group.name, mesh: mesh))
            if !rig.skeleton.isEmpty, !object.layers[object.layers.count - 1].mesh.hasWeights { object.layers[object.layers.count - 1].ignoresBones = true }
        }
        guard !tiles.isEmpty else { throw ImportError.empty }
        connect(&object.layers, of: groups, &rig)
        object.layers.removeAll { layer in layer.mesh.isEmpty && !rig.movers.contains { $0.target == .layer(layer.id) } }
        object.clips = ImportClips.clips(of: scene, movers: rig.movers, places: places, space: space, size: size)

        paint.finish(tiles)
        var project = Project(layers: [], sheets: paint.sheets, palette: paint.palette)
        project.pixelsPerUnit = pixelsPerUnit
        (project.objects, project.activeObjectID) = ([object], object.id)
        return project
    }

    // MARK: Places

    /// Leaves out simpler versions of the same model for a distance, and shapes that only a game engine needs.
    private mutating func removeExtras() {
        func names(_ part: ImportScene.Part) -> [String] {
            var result = [part.name], node = part.node
            while let index = node {
                result.append(scene.nodes[index].name)
                node = scene.nodes[index].parent
            }
            return result
        }
        let details = parts.map { part in
            names(part).lazy.compactMap { $0.firstMatch(of: /(?i)(?:^|[_\-. ])LOD[_ ]?(\d)/).flatMap { Int($0.1) } }.first
        }
        let finest = details.compactMap(\.self).min()
        let kept = parts.indices.filter { index in
            if let detail = details[index], let finest, detail > finest { return false }
            return !names(parts[index]).contains { $0.contains(/^U(CX|BX|CP|SP)_|-(conv)?colonly$/) }
        }
        if !kept.isEmpty, kept.count < parts.count { parts = kept.map { parts[$0] } }
    }

    /// Finds out where everything is while nothing moves, and moves the points of all parts there.
    ///
    /// Joints may already stand in the first pose of an animation. The model at rest is the one that they took hold of, if
    /// they still agree on where that was.
    private mutating func placeEverything() {
        for index in scene.nodes.indices { places.append(place(of: index)) }
        let grips = parts.map { part in part.skin.map { skin in zip(skin.joints, skin.inverses).map { places[$0] * $1 } } }
        let shared = grips.map { $0.flatMap(Self.shared) }, isBound = zip(grips, shared).allSatisfy { ($0 == nil) == ($1 == nil) }
        if isBound {
            var known: [Int: simd_float4x4] = [:]
            for (part, place) in zip(parts, shared) {
                guard let skin = part.skin, let place else { continue }
                for (joint, inverse) in zip(skin.joints, skin.inverses) where known[joint] == nil && inverse.isUsable { known[joint] = place * inverse.inverse }
            }
            for index in scene.nodes.indices where !known.isEmpty { places[index] = known[index] ?? place(of: index) }
        }
        for index in parts.indices {
            if let grip = grips[index], !isBound {
                place(index, mirrors: grip.first?.isMirroring ?? false) { part, point in
                    let influence = part.skin!.influences[point], old = part.points[point]
                    return (0..<4).reduce(influence.weights.sum() > 0 ? .zero : old) { $0 + (influence.weights[$1] > 0 ? grip[Int(influence.joints[$1])].transform(point: old) * influence.weights[$1] : .zero) }
                }
            } else {
                let matrix = shared[index] ?? parts[index].node.map { places[$0] } ?? space
                place(index, mirrors: matrix.isMirroring) { matrix.transform(point: $0.points[$1]) }
            }
        }
    }

    /// Where a node is, going by its parent. One that is nowhere stays with its parent.
    private func place(of node: Int) -> simd_float4x4 {
        let parent = scene.nodes[node].parent.map { places[$0] } ?? space, place = parent * scene.nodes[node].place
        return place.isFinite ? place : parent
    }

    /// Moves the points of a part, and leaves out polygons without a usable place.
    private mutating func place(_ index: Int, mirrors: Bool, _ move: (ImportScene.Part, Int) -> SIMD3<Float>) {
        var part = parts[index]
        part.points = part.points.indices.map { move(parts[index], $0) }
        let isUsable = part.points.map { $0.isFinite && simd_reduce_max(simd_abs($0)) < 1e12 }
        for corner in part.corners.indices where !(simd_reduce_max(simd_abs(part.corners[corner].uv)) < 1e6) { part.corners[corner].uv = .zero }
        part.polygons.removeAll { polygon in
            !part.corners[Int(polygon.start)..<Int(polygon.start + polygon.count)].allSatisfy { isUsable.indices.contains(Int($0.point)) && isUsable[Int($0.point)] }
        }
        // Something that is mirrored shows its other side. The first corner stays, because quads are divided there.
        if mirrors { for polygon in part.polygons { part.corners[Int(polygon.start) + 1..<Int(polygon.start + polygon.count)].reverse() } }
        parts[index] = part
    }

    /// The place that at least half of all joints agree on.
    private static func shared(_ places: [simd_float4x4]) -> simd_float4x4? {
        let usable = places.filter(\.isUsable)
        func isClose(_ a: simd_float4x4, _ b: simd_float4x4) -> Bool {
            let size = simd_length(a.columns.0.xyz) + simd_length(a.translation) * 0.1
            return (0..<4).allSatisfy { simd_distance(a[$0], b[$0]) < size * 0.02 }
        }
        return usable.prefix(64).first { candidate in usable.count { isClose(candidate, $0) } * 2 >= places.count }
    }

    // MARK: Size

    /// The space that all parts take up.
    private var bounds: (low: SIMD3<Float>, high: SIMD3<Float>) {
        var low = SIMD3<Float>(repeating: .infinity), high = -low
        for part in parts {
            for polygon in part.polygons {
                for corner in part.corners[Int(polygon.start)..<Int(polygon.start + polygon.count)] {
                    low = simd_min(low, part.points[Int(corner.point)])
                    high = simd_max(high, part.points[Int(corner.point)])
                }
            }
        }
        return (low, high)
    }

    /// Gives the model a sensible size and stands it on the floor. Returns how many pixels one unit has.
    ///
    /// `density` is what the model has in its own size, if it is made of pixel art.
    private mutating func settle(density: Float?) -> Int {
        let (low, high) = bounds, longest = max((high - low).max(), 1e-9)
        var scale: Float = 1, pixels = 16
        // Meters, centimeters and millimeters are a power of ten apart.
        if !scene.sizes.contains(longest) { scale = pow(10, -log10(longest).rounded(.down)) }
        if let density = density.map({ $0 / scale }) {
            if density > 7.5, density < 64.5 {
                pixels = Int(density.rounded())
                scale *= density / Float(pixels)
            } else if density > 0.9 && density <= 7.5 || density >= 64.5 && longest * scale * density <= 256 {
                // The size of the pixels says more than the unit of the file.
                scale *= density / 16
            }
        }
        if abs(scale - 1) < 2e-3 { scale = 1 }
        let move = simd_float4x4(translation: offset(low * scale, high * scale)) * simd_float4x4(scale: SIMD3(repeating: scale))
        for index in parts.indices { parts[index].points = parts[index].points.map(move.transform(point:)) }
        places = places.map { move * $0 }
        space = move * space
        return pixels
    }

    /// How far the model has to move to stand on the floor in the middle of the scene.
    private func offset(_ low: SIMD3<Float>, _ high: SIMD3<Float>) -> SIMD3<Float> {
        let size = high - low, middle = (low + high) / 2
        var offset = SIMD3<Float>(0, -low.y, 0)
        // What was made here stands where it belongs already.
        if scene.isFromHere, low.x <= 0, low.z <= 0, high.x >= 0, high.z >= 0 { return offset }
        let isBlock = [size.x, size.z].allSatisfy { $0 > 0.5 && abs($0 - $0.rounded()) < 0.01 } && parts.allSatisfy { $0.skin == nil }
        for axis in [0, 2] {
            if isBlock {
                // Whatever covers whole tiles fits into the grid.
                offset[axis] = -(size[axis] / 2 + 0.01).rounded(.down) - low[axis]
            } else if abs(middle[axis]) > size[axis] / 4 {
                // Otherwise the artist has put it where it belongs, such as a person who holds a sword to one side.
                offset[axis] = -middle[axis]
            }
        }
        return offset
    }
}
