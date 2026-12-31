import Foundation
import simd

/// Makes a project from what a file says.
///
/// Parts find their place and size first. Then materials become sheets, polygons become tiles, and bones and motion come last.
nonisolated struct ImportBuilder {
    let scene: ImportScene
    /// That of the file, or of one of the objects in it.
    private(set) var name: String
    /// The parts of the file with all points where they belong in the scene.
    var parts: [ImportScene.Part]
    /// Those that things bump into, and that no picture shows.
    var colliders: [ImportScene.Part] = []
    /// Where every node is while nothing moves.
    private(set) var places: [simd_float4x4] = []
    /// Where everything without a parent hangs from.
    private(set) var space: simd_float4x4
    /// The node of the object that these parts belong to. Nil for a file without any.
    private(set) var home: Int?

    /// Parts of a kit share a scale, so that they fit together.
    static func project(from scene: ImportScene, named name: String, kit: ImportScale? = nil) throws -> Project {
        var scene = scene
        scene.shortenNames()
        var builder = ImportBuilder(scene, name: name)
        return try builder.build(kit)
    }

    /// Nil for anything that has no size to compare, and for files from here, which always come back the way they were.
    static func measure(_ scene: ImportScene) -> ImportScale.Measure? {
        var builder = ImportBuilder(scene, name: "")
        builder.arrange()
        guard !builder.parts.isEmpty, !builder.isFromHere else { return nil }
        return builder.measure(ImportPaint(scene, parts: builder.parts, name: ""))
    }

    private init(_ scene: ImportScene, name: String) { (self.scene, self.name, parts, space) = (scene, name, scene.parts, scene.space) }

    private var isFromHere: Bool { scene.isFromHere || scene.nodes.contains(where: \.isObject) }

    private mutating func arrange() {
        removeDistantVersions()
        placeEverything()
        parts.removeAll(where: \.polygons.isEmpty)
        findColliders()
    }

    private func measure(_ paint: ImportPaint) -> ImportScale.Measure {
        let (low, high) = bounds
        return ImportScale.Measure(longest: max((high - low).max(), 1e-9), density: paint.density(of: parts), sizes: scene.sizes)
    }

    private mutating func build(_ kit: ImportScale?) throws -> Project {
        arrange()
        nameParts()
        guard !parts.isEmpty || !colliders.isEmpty else { throw ImportError.empty }
        var paint = ImportPaint(scene, parts: parts, name: name)
        let measure = measure(paint), scale = kit.flatMap { !isFromHere && $0.fits(measure) ? $0 : nil } ?? ImportScale(measure), pixelsPerUnit = scale.pixels
        settle(scale.factor)
        paint.settleTiles(pixelsPerUnit)

        // Sheets are only finished when every tile of every object has its place.
        let animated = ImportRig.animated(in: scene)
        var tiles: [ImportTiles.Tile] = []
        let drafts = separated().map { builder in (builder, builder.draft(paint, pixelsPerUnit: Float(pixelsPerUnit), animated: animated, &tiles)) }
        paint.finish(tiles)
        let sheets = tiles.isEmpty ? [.starter(palette: Palette.standard)] : paint.sheets
        var objects: [SceneObject] = [], folders: [Int: SceneFolder] = [:]
        for (builder, draft) in drafts {
            var object = builder.object(from: draft, on: sheets[0])
            guard !object.layers.isEmpty else { continue }
            object.folder = builder.home.flatMap { folder(above: $0, &folders) }
            objects.append(object)
        }
        guard !objects.isEmpty, parts.isEmpty || !tiles.isEmpty else { throw ImportError.empty }

        var project = Project(layers: [], sheets: sheets, palette: tiles.isEmpty ? Palette.standard : paint.palette)
        project.pixelsPerUnit = pixelsPerUnit
        (project.objects, project.activeObjectID, project.folders) = (objects, objects[0].id, folders.sorted { $0.key < $1.key }.map(\.value))
        project.settleFolders()
        project.noteTextures()
        return project
    }

    // MARK: Objects

    /// An object without what depends on finished sheets.
    private struct Draft {
        var rig: ImportRig
        var groups: [Group] = []
        var layers: [ModelLayer] = []
        /// How long its longest side is.
        var size: Float
    }

    /// Files of this app say which of their nodes are objects. Everything else becomes a single one.
    private func separated() -> [ImportBuilder] {
        var homes: [Int?] = []
        for (index, node) in scene.nodes.enumerated() { homes.append(node.isObject ? index : node.parent.flatMap { homes[$0] }) }
        func home(_ part: ImportScene.Part) -> Int { part.node.flatMap { homes[$0] } ?? -1 }
        let shown = Dictionary(grouping: parts, by: home), others = Dictionary(grouping: colliders, by: home), all = Set(shown.keys).union(others.keys).sorted()
        // Nobody has built a scene of so many.
        guard all != [-1], all.count < 2000 else { return [self] }
        return all.map { home in
            var builder = self
            (builder.parts, builder.colliders) = (shown[home] ?? [], others[home] ?? [])
            if home >= 0 { (builder.home, builder.name) = (home, scene.nodes[home].name.isEmpty ? name : scene.nodes[home].name) }
            return builder
        }
    }

    private func draft(_ paint: ImportPaint, pixelsPerUnit: Float, animated: Set<Int>, _ tiles: inout [ImportTiles.Tile]) -> Draft {
        let (low, high) = bounds, size = max((high - low).max(), 0.01)
        var draft = Draft(rig: ImportRig(scene, parts: parts, colliders: colliders, animated: animated, places: places, size: size), size: size)
        if !parts.isEmpty { draft.groups = groups(draft.rig) }
        for group in draft.groups {
            var maker = ImportTiles(paint: paint, pixelsPerUnit: pixelsPerUnit, isRigid: draft.rig.isRigid)
            for part in group.parts { maker.add(parts[part], hold: draft.rig.holds[part]) }
            maker.finish()
            tiles += maker.tiles
            var layer = ModelLayer(name: group.name, mesh: maker.mesh)
            // Takes away the tiny errors that all the turning has left behind.
            layer.mesh.transform(by: .identity)
            if !draft.rig.skeleton.isEmpty, !layer.mesh.hasWeights { layer.ignoresBones = true }
            draft.layers.append(layer)
        }
        return draft
    }

    private func object(from draft: Draft, on sheet: Sheet) -> SceneObject {
        var rig = draft.rig, object = SceneObject(name: name, layers: draft.layers)
        let collisions = collisionGroups(rig, besides: draft.groups)
        for group in collisions { object.layers.append(collisionLayer(group, on: sheet, rig)) }
        connect(&object.layers, of: draft.groups + collisions, &rig)
        object.layers.removeAll { layer in layer.mesh.isEmpty && !layer.isFolder && !rig.movers.contains { $0.target == .layer(layer.id) } }
        // They are below everything that can be seen.
        object.layers = object.layers.filter(\.isCollision) + object.pictureLayers
        object.skeleton = rig.skeleton
        object.clips = ImportClips.clips(of: scene, named: name, movers: rig.movers, places: places, space: space, size: draft.size)
        if let home {
            object.origin = Self.isNear(places[home].translation) ? places[home].translation : object.foot ?? .zero
            // In a scene, motions have the name of their object in front.
            for index in object.clips.indices where object.clips[index].name.hasPrefix("\(name) ") { object.clips[index].name.removeFirst(name.count + 1) }
        } else if scene.isFromHere {
            object.origin = space.translation
        }
        return object
    }

    /// The folder for the node that an object or another folder is in.
    private func folder(above node: Int, _ folders: inout [Int: SceneFolder]) -> UUID? {
        guard let parent = scene.nodes[node].parent else { return nil }
        if let known = folders[parent] { return known.id }
        let name = scene.nodes[parent].name, folder = SceneFolder(name: name.isEmpty ? String(localized: "Folder") : name, parent: folder(above: parent, &folders))
        folders[parent] = folder
        return folder.id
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

    /// Gives the model its size and stands it on the floor.
    private mutating func settle(_ scale: Float) {
        let (low, high) = bounds
        let move = simd_float4x4(translation: offset(low * scale, high * scale)) * simd_float4x4(scale: SIMD3(repeating: scale))
        for index in parts.indices { parts[index].points = parts[index].points.map(move.transform(point:)) }
        for index in colliders.indices {
            var part = colliders[index]
            part.points = part.points.map(move.transform(point:))
            // They do not count for the size, so nothing else keeps them within reach.
            part.polygons.removeAll { polygon in
                part.corners[Int(polygon.start)..<Int(polygon.start + polygon.count)].contains { !Self.isNear(part.points[Int($0.point)]) }
            }
            colliders[index] = part
        }
        places = places.map { move * $0 }
        space = move * space
    }

    /// Whether anybody could ever get there. Farther away, numbers are no longer exact enough for a tile.
    static func isNear(_ place: SIMD3<Float>) -> Bool { simd_reduce_max(simd_abs(place)) < 1e5 }

    /// How far the model has to move to stand on the floor in the middle of the scene.
    private func offset(_ low: SIMD3<Float>, _ high: SIMD3<Float>) -> SIMD3<Float> {
        let size = high - low, middle = (low + high) / 2
        var offset = SIMD3<Float>(0, -low.y, 0)
        // What was made here stands where it belongs already, and a whole scene may well reach below the floor.
        if scene.nodes.contains(where: \.isObject), Self.isNear(low), Self.isNear(high) { return .zero }
        if scene.isFromHere, low.x <= 0, low.z <= 0, high.x >= 0, high.z >= 0 {
            // Tiles that lie on others stand out a tiny bit in these files, also below. Nothing else has to leave its place for that.
            return abs(low.y) < 5e-3 ? .zero : offset
        }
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
