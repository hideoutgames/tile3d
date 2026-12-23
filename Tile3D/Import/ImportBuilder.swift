import Foundation
import simd

/// Makes a project from what a file says.
///
/// Parts find their place and size first. Then materials become sheets, polygons become tiles, and bones and motion come last.
nonisolated struct ImportBuilder {
    let scene: ImportScene
    let name: String
    /// The parts of the file with all points where they belong in the scene.
    var parts: [ImportScene.Part]
    /// Those that things bump into, and that no picture shows.
    var colliders: [ImportScene.Part] = []
    /// Where every node is while nothing moves.
    private(set) var places: [simd_float4x4] = []
    /// Where everything without a parent hangs from.
    private(set) var space: simd_float4x4

    static func project(from scene: ImportScene, named name: String) throws -> Project {
        var scene = scene
        scene.shortenNames()
        var builder = ImportBuilder(scene, name: name)
        return try builder.build()
    }

    private init(_ scene: ImportScene, name: String) { (self.scene, self.name, parts, space) = (scene, name, scene.parts, scene.space) }

    private mutating func build() throws -> Project {
        removeDistantVersions()
        placeEverything()
        parts.removeAll(where: \.polygons.isEmpty)
        findColliders()
        guard !parts.isEmpty || !colliders.isEmpty else { throw ImportError.empty }
        var paint = ImportPaint(scene, parts: parts, name: name)
        let pixelsPerUnit = settle(density: paint.density(of: parts))
        let (low, high) = bounds, size = max((high - low).max(), 0.01)

        var rig = ImportRig(scene, parts: parts, colliders: colliders, places: places, size: size), object = SceneObject(name: name, layers: [])
        object.skeleton = rig.skeleton
        var tiles: [ImportTiles.Tile] = []
        var groups = parts.isEmpty ? [] : groups(rig)
        for group in groups {
            var maker = ImportTiles(paint: paint, pixelsPerUnit: Float(pixelsPerUnit), isRigid: rig.isRigid)
            for part in group.parts { maker.add(parts[part], hold: rig.holds[part]) }
            maker.finish()
            tiles += maker.tiles
            var layer = ModelLayer(name: group.name, mesh: maker.mesh)
            // Takes away the tiny errors that all the turning has left behind.
            layer.mesh.transform(by: .identity)
            if !rig.skeleton.isEmpty, !layer.mesh.hasWeights { layer.ignoresBones = true }
            object.layers.append(layer)
        }
        paint.finish(tiles)
        let sheets = tiles.isEmpty ? [.starter(palette: Palette.standard)] : paint.sheets
        let collisions = collisionGroups(rig, besides: groups)
        for group in collisions { object.layers.append(collisionLayer(group, on: sheets[0], rig)) }
        guard object.layers.contains(where: { !$0.mesh.isEmpty && ($0.isCollision == parts.isEmpty) }) else { throw ImportError.empty }
        groups += collisions
        connect(&object.layers, of: groups, &rig)
        object.layers.removeAll { layer in layer.mesh.isEmpty && !rig.movers.contains { $0.target == .layer(layer.id) } }
        // They are below everything that can be seen.
        object.layers = object.layers.filter(\.isCollision) + object.pictureLayers
        object.clips = ImportClips.clips(of: scene, movers: rig.movers, places: places, space: space, size: size)

        var project = Project(layers: [], sheets: sheets, palette: tiles.isEmpty ? Palette.standard : paint.palette)
        project.pixelsPerUnit = pixelsPerUnit
        (project.objects, project.activeObjectID) = ([object], object.id)
        return project
    }

    // MARK: Places

    /// What every node gets from its own name, or else from the one above it.
    func inherited<Value>(_ value: (String) -> Value?) -> [Value?] {
        var result: [Value?] = []
        for node in scene.nodes { result.append(value(node.name) ?? node.parent.flatMap { result[$0] }) }
        return result
    }

    /// Leaves out simpler versions of the same model that games show far away.
    private mutating func removeDistantVersions() {
        func version(_ name: String) -> Int? {
            guard name.range(of: "lod", options: .caseInsensitive) != nil else { return nil }
            return name.firstMatch(of: /(?i)(?:^|[_\-. ])LOD[_ ]?(\d)/).flatMap { Int($0.1) }
        }
        let above = inherited(version), versions = parts.map { version($0.name) ?? $0.node.flatMap { above[$0] } }
        guard let finest = versions.compactMap(\.self).min() else { return }
        parts = zip(parts, versions).filter { ($1 ?? finest) <= finest }.map(\.0)
        // Among themselves, those that are left need no number any more.
        for index in parts.indices {
            let name = parts[index].name.replacing(/(?i)(?:^|[_\-. ])LOD[_ ]?\d+/, with: "")
            if !name.isEmpty { parts[index].name = name }
        }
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

    /// The space that everything takes up that can be seen. Without anything to see, that of the rest.
    private var bounds: (low: SIMD3<Float>, high: SIMD3<Float>) {
        var low = SIMD3<Float>(repeating: .infinity), high = -low
        for part in parts.isEmpty ? colliders : parts {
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
        for index in colliders.indices {
            var part = colliders[index]
            part.points = part.points.map(move.transform(point:))
            // They do not count for the size, so nothing else keeps them within reach.
            part.polygons.removeAll { polygon in
                part.corners[Int(polygon.start)..<Int(polygon.start + polygon.count)].contains { !(simd_reduce_max(simd_abs(part.points[Int($0.point)])) < 1e5) }
            }
            colliders[index] = part
        }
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
