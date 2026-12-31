import Foundation
import simd

/// The part of a project that ends up in a file, in a form that every format can write down directly.
///
/// All positions are already multiplied with the export scale.
nonisolated struct ExportScene: Sendable {
    /// A layer, or an object that holds layers. Its vertices are relative to `origin`.
    nonisolated struct Part: Sendable {
        var name: String
        /// The part that this one follows. Parents come first.
        var parent: Int?
        /// The place in the scene.
        var origin: SIMD3<Float>
        /// Nil for a layer that only moves others.
        var mesh: Mesh?
        /// The same mesh before anything moved by a tiny part of a pixel to look clean. Nil when nothing has.
        var original: Mesh?
        /// One per face, always of length 1.
        var normals: [SIMD3<Float>] = []
        /// One per vertex, for smooth faces. Empty without any.
        var smoothNormals: [SIMD3<Float>] = []
        /// What each face shows, as positions in `looks`.
        var looks: [Int] = []
        /// One per face.
        var materials: [Int] = []
        /// The position in `rigs` of the bones that move this layer. Nil when they do not touch it.
        var rig: Int?
        /// The joints that move each vertex.
        var influences: [[Influence]] = []
        /// Whether it holds a whole object of a scene. Only the import of this app looks at that.
        var isObject = false
        /// Its place in the order in which the canvas draws all layers.
        var level = 0

        /// Where a face looks at one of its corners. Only smooth ones look another way at each.
        func normal(of index: Int, at corner: Int) -> SIMD3<Float> {
            guard !smoothNormals.isEmpty, let face = mesh?.faces[index], face.isSmooth, case let normal = smoothNormals[face[corner]], normal != .zero else { return normals[index] }
            return normal
        }
    }

    /// The bones of one object.
    nonisolated struct Rig: Sendable {
        var name: String
        /// The part that stands for the object. Nil when the object is alone in the file.
        var part: Int?
        /// Positions in `joints`, parents first. The first joint is where the object stands. It stays still and holds
        /// everything that no bone moves.
        var joints: Range<Int>
    }

    nonisolated struct Influence: Sendable {
        var joint: Int
        var weight: Float
    }

    /// Joints are never rotated or scaled at rest, just like bones in the app.
    nonisolated struct Joint: Sendable {
        var name: String
        var parent: Int?
        /// The place in the scene.
        var head: SIMD3<Float>
    }

    /// What a sheet looks like on some of the tiles. Tiles that shine through have one of their own, because engines draw
    /// such materials in a slower and less reliable way.
    nonisolated struct Material: Sendable {
        var name: String
        /// The position of the sheet in `images`.
        var image: Int
        var alpha: Alpha
        /// The position in `images` of the light that it gives off. Nil when nothing of it shines.
        var glow: Int?
        /// Set when it is only for a tile that moves, because all tiles with one material move together.
        var moving: MovingTile?
        /// The same for light that gets darker and brighter.
        var light: LightMotion?
    }

    /// Light that gets darker and brighter by itself, and all materials that have it.
    nonisolated struct LightChange: Sendable {
        var name: String
        var motion: LightMotion
        var materials: [Int]
    }

    /// A tile that shows several pictures one after another, and all materials that have it.
    nonisolated struct Motion: Sendable {
        var name: String
        var tile: MovingTile
        var materials: [Int]
    }

    nonisolated struct Picture: Sendable {
        var name: String
        var image: PixelImage
        /// Tells the import of this app where everything was on the sheet.
        var note: SheetNote?

        var pngData: Data { PNG.encode(image, note: note?.text) }
    }

    nonisolated enum Alpha: Comparable, Sendable { case opaque, mask, blend }

    nonisolated enum Target: Hashable, Sendable { case part(Int), joint(Int) }

    nonisolated struct Animation: Sendable {
        var name: String
        var framesPerSecond: Double
        var frameCount: Int
        var loops: Bool
        /// Never empty.
        var channels: [(target: Target, path: ExportCurve.Path, curve: ExportCurve)]

        func seconds(at frame: Double) -> Double { frame / framesPerSecond }
        var duration: Double { seconds(at: Double(frameCount)) }
    }

    private(set) var parts: [Part] = []
    private(set) var joints: [Joint] = []
    private(set) var rigs: [Rig] = []
    private(set) var images: [Picture] = []
    private(set) var materials: [Material] = []
    private(set) var animations: [Animation] = []
    private(set) var motions: [Motion] = []
    private(set) var lightChanges: [LightChange] = []
    private(set) var colliders: [Collider] = []
    private var colliderNames = UniqueNames()

    /// Positions in `images`.
    private var imageIndices: [UUID: Int] = [:]
    private var looks: [Look] = []
    private var lookIndices: [Look: Int] = [:]
    /// The material of each look, and the pixels that it shows.
    private var lookMaterials: [Int] = []
    private var lookAreas: [PixelRect] = []
    /// Which pixels of an image are clear and can be seen, for images that have any of them.
    private var holes: [Int: [Bool]] = [:]
    private var clipNames = UniqueNames()

    // These belong to the object that is being added.
    private var jointNames = UniqueNames()
    private var partNames = UniqueNames()
    /// Everything that a track has to move.
    private var targets: [TrackTarget: [Target]] = [:]
    /// The part that stands for each layer, for those that follow it.
    private var layerParts: [UUID: Int] = [:]
    /// The joint that stands for each layer that moves on top of its bones.
    private var layerJoints: [UUID: Int] = [:]
    /// The part and the joint that stand for the object, and where it is.
    private var node: Int?
    /// How many layers all objects before this one have.
    private var levels = 0
    /// The part that stands for each folder that objects are in.
    private var folderParts: [UUID: Int] = [:]
    private var root = 0
    private var place = SIMD3<Float>.zero
    private let movesTiles: Bool
    /// Only for sheets where any light moves.
    private let lights: [UUID: SheetLight]

    init(_ original: Project, options: ExportOptions, rotation: ExportCurve.RotationStyle) throws {
        let project = original.finished()
        movesTiles = options.includesAnimations
        let movesLights = options.includesAnimations && !options.isUnlit
        lights = Dictionary(uniqueKeysWithValues: project.sheets.compactMap { sheet in movesLights && sheet.hasMovingLight ? SheetLight(sheet).map { (sheet.id, $0) } : nil })
        // Something that is only there to bump into is worth a place in the file as well.
        let shown = project.objects.filter { $0.hasVisibleTiles || options.collisions != nil && $0.hasVisibleCollisions }
        if shown.count == 1 {
            // On its own, an object stands in the middle, no matter where it is in the scene.
            addObject(of: project.isolating(shown[0].id), options: options, rotation: rotation)
        } else {
            var names = UniqueNames()
            // Every engine finds animations by their names, and most characters can walk.
            let sharesClips = options.includesAnimations && shown.count { !$0.clips.isEmpty } > 1
            for object in shown {
                let name = names.next(object.name, fallback: "Object")
                let folder = addFolder(object.folder, of: project, &names)
                addObject(of: project.focusing(on: object.id), node: name, in: folder, clipPrefix: sharesClips ? "\(name) " : "", options: options, rotation: rotation)
            }
        }
        guard parts.contains(where: { $0.mesh != nil }) || !colliders.isEmpty else { throw ExportError.nothingVisible }
        // Without light from outside everything shows its full color anyway.
        if !options.isUnlit { addGlow(of: project.sheets) }
        nameMaterials()
        if options.hasCleanEdges {
            for index in parts.indices { parts[index].original = parts[index].mesh }
            arrangeTextures(of: project.sheets)
            raiseUpperTiles(pixel: options.scale / Float(max(project.pixelsPerUnit, 1)))
        }
        addMotions()
    }

    /// Folders are parts without tiles that hold what is in them. Nil outside of all folders.
    private mutating func addFolder(_ id: UUID?, of project: Project, _ names: inout UniqueNames) -> Int? {
        guard let folder = project.folder(id) else { return nil }
        if let known = folderParts[folder.id] { return known < 0 ? nil : known }
        // A damaged file may have folders that are inside of each other.
        folderParts[folder.id] = -1
        let parent = addFolder(folder.parent, of: project, &names)
        parts.append(Part(name: names.next(folder.name, fallback: "Folder"), parent: parent, origin: .zero))
        folderParts[folder.id] = parts.count - 1
        return parts.count - 1
    }

    /// Adds the active object of a project. With a name, the object gets a part of its own that holds everything in it.
    private mutating func addObject(of source: Project, node name: String? = nil, in folder: Int? = nil, clipPrefix: String = "", options: ExportOptions, rotation: ExportCurve.RotationStyle) {
        var project = source
        if options.includesRig { project.addMissingWeights() }
        let known = Set(project.sheets.map(\.id))
        let skeleton = options.includesRig ? project.skeleton : Skeleton()
        let meshes = Dictionary(uniqueKeysWithValues: project.layers.filter(\.isShown).compactMap { layer -> (UUID, Mesh)? in
            var mesh = layer.mesh.showing(known)
            if options.trimsClearAreas { mesh.trim(Set(mesh.faces.indices), on: project.sheets) }
            return mesh.isEmpty ? nil : (layer.id, skeleton.isEmpty ? mesh : mesh.takenApart())
        })
        guard !meshes.isEmpty || options.collisions != nil && project.activeObject.hasVisibleCollisions else { return }

        let firstPart = parts.count
        (jointNames, partNames, targets) = (UniqueNames(), UniqueNames(), [:])
        place = project.activeObject.origin * options.scale
        node = name.map { name in
            parts.append(Part(name: name, parent: folder, origin: place, isObject: true))
            return parts.count - 1
        }
        let clips = options.includesAnimations ? project.clips : []
        let moving = Set(clips.flatMap(\.tracks).filter { !$0.keys.allSatisfy(\.pose.isRest) }.map(\.target))
        let first = joints.count, bones = addJoints(for: skeleton, scale: options.scale)
        project.activeObject.pictureLayers.forEach { partNames.reserve($0.name) }
        for layer in project.layersParentsFirst {
            let isParent = project.followers(ofLayer: layer.id).contains { meshes[$0] != nil }
            // A layer that is empty or hidden only takes part when it groups or moves others.
            guard meshes[layer.id] != nil || isParent && (layer.isVisible || moving.contains(.layer(layer.id))) else { continue }
            add(layer, mesh: meshes[layer.id], in: project, isParent: isParent, moving: moving, skeleton: skeleton, bones: bones, scale: options.scale)
        }
        if let naming = options.collisions { addColliders(of: project.activeObject, firstPart: firstPart, naming: naming, bones: bones, scale: options.scale) }
        if joints.count > first { rigs.append(Rig(name: name ?? joints[first].name, part: node, joints: first..<joints.count)) }
        levels += project.layers.count
        addAnimations(clips, prefix: clipPrefix, scale: options.scale, rotation: rotation)
    }

    /// Where a joint sits inside its parent. The first joint of a rig is right where its object is.
    func offset(ofJoint index: Int) -> SIMD3<Float> {
        joints[index].parent.map { joints[index].head - joints[$0].head } ?? .zero
    }

    /// Where a part sits inside its parent.
    func offset(ofPart index: Int) -> SIMD3<Float> {
        parts[index].origin - (parts[index].parent.map { parts[$0].origin } ?? .zero)
    }

    private func restTranslation(of target: Target) -> SIMD3<Float> {
        switch target {
        case .part(let index): offset(ofPart: index)
        case .joint(let index): offset(ofJoint: index)
        }
    }

    // MARK: Rig

    /// Adds the still root and all bones. Returns the joint of each bone id.
    private mutating func addJoints(for skeleton: Skeleton, scale: Float) -> [Int: Int] {
        guard !skeleton.isEmpty else { return [:] }
        // Bones pick their names first, so that a bone called Root keeps its name.
        let names = skeleton.bones.map { jointNames.next($0.name, fallback: "Bone") }
        root = joints.count
        joints.append(Joint(name: jointNames.next("Root", fallback: "Root"), parent: nil, head: place))
        var result: [Int: Int] = [:]
        for (bone, name) in zip(skeleton.bones, names) {
            result[bone.id] = joints.count
            targets[.bone(bone.id), default: []].append(.joint(joints.count))
            joints.append(Joint(name: name, parent: bone.parent.flatMap { result[$0] } ?? root, head: bone.head * scale))
        }
        return result
    }

    /// Repeats the bones that a layer uses below a joint for the layer itself.
    ///
    /// Files ignore the place of a skinned mesh in the scene, so a layer that moves on top of its bones needs this.
    private mutating func addJoints(for layers: [ModelLayer], used: Set<Int>, skeleton: Skeleton, scale: Float) -> (base: Int, bones: [Int: Int]) {
        var base = root
        // The layers that this one follows, outermost first, and then the layer itself.
        for layer in layers {
            if let known = layerJoints[layer.id] {
                base = known
                continue
            }
            targets[.layer(layer.id), default: []].append(.joint(joints.count))
            layerJoints[layer.id] = joints.count
            joints.append(Joint(name: jointNames.next("\(layer.name) Root", fallback: "Root"), parent: base, head: layer.pivotPoint * scale))
            base = joints.count - 1
        }
        var needed = used
        for bone in skeleton.bones.reversed() where needed.contains(bone.id) {
            if let parent = bone.parent { needed.insert(parent) }
        }
        var result: [Int: Int] = [:]
        for bone in skeleton.bones where needed.contains(bone.id) {
            result[bone.id] = joints.count
            targets[.bone(bone.id), default: []].append(.joint(joints.count))
            joints.append(Joint(
                name: jointNames.next("\(layers.last!.name) \(bone.name)", fallback: "Bone"),
                parent: bone.parent.flatMap { result[$0] } ?? base, head: bone.head * scale))
        }
        return (base, result)
    }

    /// The joints of a vertex with weights that add up to 1. Vertices without weights hold on to `base`.
    private static func influences(of vertex: Vertex, bones: [Int: Int], base: Int) -> [Influence] {
        var result: [Influence] = []
        for slot in 0..<4 where vertex.weights[slot] > 0 {
            guard let joint = bones[Int(vertex.bones[slot])] else { continue }
            if let same = result.firstIndex(where: { $0.joint == joint }) {
                result[same].weight += vertex.weights[slot]
            } else {
                result.append(Influence(joint: joint, weight: vertex.weights[slot]))
            }
        }
        guard !result.isEmpty else { return [Influence(joint: base, weight: 1)] }
        result.sort { $0.weight > $1.weight }
        let total = result.reduce(0) { $0 + $1.weight }
        for index in result.indices { result[index].weight /= total }
        // Validators are strict about the sum, so the largest weight takes up the rounding.
        result[0].weight = 1 - result.dropFirst().reduce(0) { $0 + $1.weight }
        return result
    }

    // MARK: Layers

    private mutating func add(_ layer: ModelLayer, mesh: Mesh?, in project: Project, isParent: Bool, moving: Set<TrackTarget>,
                              skeleton: Skeleton, bones: [Int: Int], scale: Float) {
        let ancestors = project.ancestors(ofLayer: layer.id)
        let used = Set((mesh?.vertices ?? []).flatMap { vertex in
            (0..<4).filter { vertex.weights[$0] > 0 }.map { Int(vertex.bones[$0]) }
        }).filter { bones[$0] != nil }
        let isSkinned = !used.isEmpty
        let movers = ([layer.id] + ancestors).reversed().filter { moving.contains(.layer($0)) }

        // A node of its own that the layer and its followers hang from. Skinned layers only need it for others.
        var pivot: Int?
        if !isSkinned || isParent && !movers.isEmpty {
            let parent = ancestors.lazy.compactMap { [layerParts] in layerParts[$0] }.first
            // Models without layers that belong together keep the origin of the app.
            let hasPivot = parent != nil || isParent || layer.pivot != nil || moving.contains(.layer(layer.id))
            let name = partNames.next(isSkinned ? "\(layer.name) Pivot" : layer.name, fallback: "Layer", isReserved: !isSkinned)
            pivot = parts.count
            layerParts[layer.id] = parts.count
            targets[.layer(layer.id), default: []].append(.part(parts.count))
            parts.append(Part(name: name, parent: parent ?? node, origin: hasPivot ? layer.pivotPoint * scale : place))
        }
        guard let mesh else { return }
        let level = levels + (project.layerIndex(layer.id) ?? 0)
        let normals = mesh.normals, smoothNormals = mesh.smoothNormals, looks = addLooks(of: mesh.faces, sheets: project.sheets), materials = looks.map { lookMaterials[$0] }
        var placed = mesh
        if isSkinned {
            let rig = movers.isEmpty
                ? (base: root, bones: bones)
                : addJoints(for: movers.compactMap { id in project.layerIndex(id).map { project.layers[$0] } }, used: used, skeleton: skeleton, scale: scale)
            placed.updateVertices(placed.vertices.indices) { [place] in $1.position = $1.position * scale - place }
            // Only bones move it, but in a folder that stands still it can keep its place.
            let folder = movers.isEmpty ? ancestors.first.flatMap { id in project.layerIndex(id).flatMap { project.layers[$0].isFolder ? layerParts[id] : nil } } : nil
            parts.append(Part(
                name: partNames.next(layer.name, fallback: "Layer", isReserved: true), parent: folder ?? node, origin: place, mesh: placed, normals: normals,
                smoothNormals: smoothNormals, looks: looks, materials: materials, rig: rigs.count, influences: mesh.vertices.map { Self.influences(of: $0, bones: rig.bones, base: rig.base) }, level: level))
        } else if let pivot {
            let origin = parts[pivot].origin
            placed.updateVertices(placed.vertices.indices) { $1.position = $1.position * scale - origin }
            (parts[pivot].mesh, parts[pivot].normals, parts[pivot].smoothNormals) = (placed, normals, smoothNormals)
            (parts[pivot].looks, parts[pivot].materials, parts[pivot].level) = (looks, materials, level)
        }
    }

    /// Moves tiles that lie directly on others a tiny bit to the front, so that they do not flicker.
    private mutating func raiseUpperTiles(pixel: Float) {
        let order = parts.indices.filter { parts[$0].mesh != nil }.sorted { parts[$0].level < parts[$1].level }
        var stack = TileStack(order.map { parts[$0].mesh! }, pixel: pixel)
        for index in order {
            let part = parts[index]
            guard let added = stack.add(&parts[index].mesh!, normals: part.normals, at: part.origin) else { continue }
            if !part.influences.isEmpty { parts[index].influences += added.map { part.influences[$0] } }
            if !part.smoothNormals.isEmpty { parts[index].smoothNormals += added.map { part.smoothNormals[$0] } }
        }
    }

    // MARK: Collisions

    private func origin(of target: Target?) -> SIMD3<Float> {
        switch target {
        case .part(let index): parts[index].origin
        case .joint(let index): joints[index].head
        case nil: place
        }
    }

    /// Adds the shapes that things bump into. They move with the layer or the bone that they follow, or else with their object.
    private mutating func addColliders(of object: SceneObject, firstPart: Int, naming: CollisionNaming, bones: [Int: Int], scale: Float) {
        // Characters get their bodies inside of that engine.
        if naming == .unreal, !bones.isEmpty { return }
        let own = node.map(Target.part)
        // Whoever goes by the name of a mesh gets the largest one of this object.
        func extent(_ index: Int) -> Float { parts[index].mesh?.bounds.map { simd_length($0.max - $0.min) } ?? -1 }
        let largest = parts.indices.dropFirst(firstPart).filter { parts[$0].mesh != nil }.max { extent($0) < extent($1) }
        for layer in object.layers where layer.isVisible && !layer.mesh.isEmpty {
            guard let hue = layer.collision?.hue else { continue }
            let followed = layer.parent.flatMap { layerParts[$0] }, carrier = followed.map(Target.part) ?? own
            // Tiles that follow a bone as a whole go with it. All others stay with the object, because no engine bends such a shape.
            let groups = Dictionary(grouping: layer.mesh.faces.indices) { face in layer.ignoresBones == true ? nil : bones[Int(layer.mesh.faces[face].bone)] }
            for (joint, faces) in groups.sorted(by: { ($0.key ?? -1) < ($1.key ?? -1) }) {
                let parent = joint.map(Target.joint) ?? carrier, back = origin(of: parent)
                var mesh = groups.count > 1 ? layer.mesh.extracting(faces) : layer.mesh
                mesh.removeWeights()
                mesh.updateVertices(mesh.vertices.indices) { $1.position = $1.position * scale - back }
                // Hundreds of loose tiles are no shapes that anybody has made one by one.
                let separated = mesh.separated, shapes = separated.count > 64 ? [mesh] : separated
                switch naming {
                case .plain:
                    let title = String(localized: "Collision"), isNamed = [title, "Collision"].contains(where: layer.name.localizedCaseInsensitiveContains)
                    let name = colliderNames.next(isNamed ? layer.name : "\(layer.name) Collision", fallback: "Collision")
                    colliders.append(Collider(name: name, parent: parent, mesh: mesh, isConvex: shapes.allSatisfy(\.isConvex), hue: hue, isShown: true))
                case .godot:
                    for shape in shapes {
                        let isConvex = shape.isConvex, name = colliderNames.next(layer.name, fallback: "Collision") + (isConvex ? "-convcolonly" : "-colonly")
                        colliders.append(Collider(name: name, parent: parent, mesh: shape, isConvex: isConvex, hue: hue, isShown: false))
                    }
                case .unreal:
                    // Everything has to be convex here, so other shapes are divided.
                    let target = (followed.flatMap { parts[$0].mesh == nil ? nil : $0 } ?? largest).map { parts[$0].name } ?? object.name
                    for shape in shapes.flatMap(\.convexParts) {
                        let number = colliders.count { $0.name.hasPrefix("UCX_\(target)_") } + 1
                        colliders.append(Collider(name: "UCX_\(target)_\(number < 10 ? "0" : "")\(number)", parent: parent, mesh: shape, isConvex: true, hue: hue, isShown: false))
                    }
                }
            }
        }
    }

    // MARK: Materials

    /// Returns what each face shows. Every look gets its material when it comes up for the first time.
    private mutating func addLooks(of faces: [Face], sheets: [Sheet]) -> [Int] {
        var sheet: Sheet?, image = 0
        return faces.map { face in
            if sheet?.id != face.sheet {
                sheet = sheets.first { $0.id == face.sheet }!
                image = imageIndices[face.sheet] ?? addImage(sheet!)
            }
            let look = Look(image: image, uv: face.uv, isQuad: face.count == 4)
            if let known = lookIndices[look] { return known }
            let area = face.pixelArea, moving = movesTiles ? sheet!.moving.first { $0.area.intersection(area) == area } : nil
            // What a tile lets through depends on all of its pictures.
            let shifts = [.zero] + (moving?.ways ?? []).map { SIMD2(Float($0.x), Float($0.y)) }
            let alpha = shifts.map { alpha(of: image, shownBy: face, movedBy: $0) }.max()!
            lookIndices[look] = looks.count
            looks.append(look)
            lookAreas.append(area)
            let light = lights[face.sheet].flatMap { $0.isClose(to: face) ? $0.part(area)?.motion : nil }
            lookMaterials.append(material(image: image, alpha: alpha, moving: moving, light: light))
            return looks.count - 1
        }
    }

    private mutating func addImage(_ sheet: Sheet) -> Int {
        images.append(Picture(name: sheet.name, image: sheet.composite))
        imageIndices[sheet.id] = images.count - 1
        return images.count - 1
    }

    /// Holes are cheap, so tiles with and without them share a material.
    private mutating func material(image: Int, alpha: Alpha, moving: MovingTile?, light: LightMotion?) -> Int {
        let isClear = alpha == .blend
        if let known = materials.firstIndex(where: { $0.image == image && ($0.alpha == .blend) == isClear && $0.moving?.id == moving?.id && $0.light == light }) {
            materials[known].alpha = max(materials[known].alpha, alpha)
            return known
        }
        materials.append(Material(name: "", image: image, alpha: alpha, moving: moving, light: light))
        return materials.count - 1
    }

    /// Only looks at pixels that the face shows, because the empty tiles of a sheet do not matter. Remembers those that are clear.
    private mutating func alpha(of index: Int, shownBy face: Face, movedBy shift: SIMD2<Float>) -> Alpha {
        let image = images[index].image, size = SIMD2(Float(image.width), Float(image.height))
        let corners = (0..<face.count).map { simd_clamp(face.uv(at: $0) + shift, .zero, size) }
        var result = Alpha.opaque
        for (a, b, c) in face.triangles {
            let area = PixelTriangle(a: corners[a], b: corners[b], c: corners[c])
            for y in area.rows(in: image) {
                for x in area.columns(in: image) where area.touches(x: x, y: y) {
                    switch image[x, y].a {
                    case 255: break
                    case 0:
                        result = max(result, .mask)
                        holes[index, default: Array(repeating: false, count: image.width * image.height)][y * image.width + x] = true
                    default: result = .blend
                    }
                }
            }
        }
        return result
    }

    /// A picture of the light goes along with every sheet that shines on some tile in the file.
    private mutating func addGlow(of sheets: [Sheet]) {
        for sheet in sheets {
            guard let light = SheetLight(sheet), let emission = sheet.emission else { continue }
            var shining: Set<Int> = []
            for part in parts {
                for (face, material) in zip(part.mesh?.faces ?? [], part.materials) where face.sheet == sheet.id && !shining.contains(material) {
                    if light.isClose(to: face), light.part(face.pixelArea) != nil { shining.insert(material) }
                }
            }
            guard !shining.isEmpty else { continue }
            images.append(Picture(name: "\(sheet.name) Glow", image: emission))
            for index in shining { materials[index].glow = images.count - 1 }
        }
    }

    /// Gives every sheet a layout in which no tile touches another one.
    private mutating func arrangeTextures(of sheets: [Sheet]) {
        for sheet in sheets { arrangeTexture(of: sheet) }
        for index in parts.indices {
            let own = parts[index].looks
            parts[index].mesh?.updateFaces { [looks] in $1.uv = looks[own[$0]].uv }
        }
    }

    private mutating func arrangeTexture(of sheet: Sheet) {
        guard let image = imageIndices[sheet.id] else { return }
        let shown = looks.indices.filter { looks[$0].image == image }, own = materials.indices.filter { materials[$0].image == image }
        let glow = own.lazy.compactMap { [materials] in materials[$0].glow }.first, moving = own.compactMap { materials[$0].moving }
        // All pictures of a tile that moves stay whole, so that each of them is as far away from the first one for every face.
        let pictures = moving.flatMap(\.areas), bitmaps = [images[image].image] + (glow.map { [images[$0].image] } ?? [])
        // The pieces of a texture have room for a border already, so it stays in one piece. Whatever is beside them takes on their colors.
        var areas = JoinedAreas(sheet.isUnwrapped ? shown.map { _ in sheet.bounds } : shown.map { lookAreas[$0] } + pictures)
        areas.settle()
        if !sheet.isUnwrapped { joinPieces(&areas, looks: shown, tileSize: sheet.tileSize) }
        let (sources, numbers) = areas.result, isMoving = Set(numbers.suffix(pictures.count))
        let layout = TextureLayout(sources, isPlain: sources.indices.map { index in !isMoving.contains(index) && bitmaps.allSatisfy { $0.isPlain(in: sources[index]) } }, on: sheet)

        let note = SheetNote(layout, of: sheet)
        (images[image].image, images[image].note) = (layout.paint(bitmaps[0], holes: holes[image] ?? []), note)
        if let glow { (images[glow].image, images[glow].note) = (layout.paint(light: bitmaps[1]), note) }
        for (number, look) in zip(numbers, shown) { looks[look].move { layout.place($0, in: number) } }
        for material in own {
            guard let frames = materials[material].moving?.frames else { continue }
            materials[material].moving!.frames = frames.map { frame in
                let place = layout.place(SIMD2(Float(frame.x), Float(frame.y)), in: numbers[shown.count + pictures.firstIndex { $0.x == frame.x && $0.y == frame.y }!])
                return PixelPoint(x: Int(place.x), y: Int(place.y))
            }
        }
    }

    /// Runs last, when it is known which sheets need two materials.
    private mutating func nameMaterials() {
        var names = UniqueNames()
        for index in materials.indices {
            let image = materials[index].image, moving = materials[index].moving, light = materials[index].light
            let isSecond = materials[index].alpha == .blend && materials.contains { $0.image == image && $0.alpha != .blend && $0.moving?.id == moving?.id && $0.light == light }
            let kind = (moving == nil ? "" : " Motion") + (light.map { " " + String(describing: $0.kind).capitalized } ?? "")
            materials[index].name = names.next(images[image].name + kind + (isSecond ? " Clear" : ""), fallback: "Sheet")
        }
    }

    /// Every tile moves on its own, so each of them gets an animation. They share the names of clips.
    private mutating func addMotions() {
        for index in materials.indices {
            guard let tile = materials[index].moving else { continue }
            if let known = motions.firstIndex(where: { $0.tile.id == tile.id && materials[$0.materials[0]].image == materials[index].image }) {
                motions[known].materials.append(index)
            } else {
                motions.append(Motion(name: clipNames.next(images[materials[index].image].name, fallback: "Sheet"), tile: tile, materials: [index]))
            }
        }
        for index in materials.indices {
            guard let motion = materials[index].light, materials[index].glow != nil else { continue }
            if let known = lightChanges.firstIndex(where: { $0.motion == motion }) {
                lightChanges[known].materials.append(index)
            } else {
                lightChanges.append(LightChange(name: clipNames.next(String(describing: motion.kind).capitalized, fallback: "Light"), motion: motion, materials: [index]))
            }
        }
    }

    // MARK: Animations

    private mutating func addAnimations(_ clips: [Clip], prefix: String, scale: Float, rotation: ExportCurve.RotationStyle) {
        for clip in clips {
            var animation = Animation(
                name: "", framesPerSecond: clip.rate,
                frameCount: max(1, clip.frameCount), loops: clip.loops, channels: [])
            for track in clip.tracks {
                for target in targets[track.target] ?? [] {
                    let curves = ExportCurve.curves(of: track, in: clip, rest: restTranslation(of: target), scale: scale, rotation: rotation)
                    animation.channels += curves.map { (target, $0.path, $0.curve) }
                }
            }
            guard !animation.channels.isEmpty else { continue }
            animation.name = clipNames.next(prefix + clip.name, fallback: "Clip")
            animations.append(animation)
        }
    }
}

nonisolated extension SceneObject {
    /// Whether there is something of it to see, so that it belongs into a file.
    var hasVisibleTiles: Bool { isVisible && layers.contains { $0.isShown && !$0.mesh.isEmpty } }
}

private nonisolated extension Project {
    /// Every layer after the one that it follows, and otherwise from bottom to top.
    var layersParentsFirst: [ModelLayer] {
        let depths = Dictionary(uniqueKeysWithValues: layerTree.map { ($0.id, $0.depth) })
        return layers.enumerated().sorted { (depths[$0.element.id]!, $0.offset) < (depths[$1.element.id]!, $1.offset) }.map(\.element)
    }
}

/// A triangle on a sheet, used to find the pixels it shows.
private nonisolated struct PixelTriangle {
    let a, b, c: SIMD2<Float>

    /// Overlaps that are thinner than this are rounding, not intent.
    private static let slack: Float = 1e-3

    func columns(in image: PixelImage) -> ClosedRange<Int> { range(min(a.x, b.x, c.x), max(a.x, b.x, c.x), count: image.width) }
    func rows(in image: PixelImage) -> ClosedRange<Int> { range(min(a.y, b.y, c.y), max(a.y, b.y, c.y), count: image.height) }

    private func range(_ low: Float, _ high: Float, count: Int) -> ClosedRange<Int> {
        let first = min(Int(low + Self.slack), count - 1)
        return first...max(first, Int((high - Self.slack).rounded(.up)) - 1)
    }

    func touches(x: Int, y: Int) -> Bool {
        let area = cross(b - a, c - a).z
        guard abs(area) > Self.slack else { return true }
        let left = Float(x), top = Float(y)
        return [(a, b), (b, c), (c, a)].allSatisfy { start, end in
            // The pixel is outside when even its innermost corner is beyond one side.
            let side = area > 0 ? end - start : start - end
            let corner = SIMD2(side.y > 0 ? left : left + 1, side.x > 0 ? top + 1 : top)
            return cross(side, corner - start).z > Self.slack * simd_length(side)
        }
    }
}

/// Hands out names that are never empty and never repeat, not even with different capitals.
nonisolated struct UniqueNames: Sendable {
    private var used: Set<String> = []
    private var reserved: [String: Int] = [:]

    /// Keeps a name for later, so that nothing else takes it in the meantime.
    mutating func reserve(_ name: String) { reserved[Self.clean(name).lowercased(), default: 0] += 1 }

    mutating func next(_ wanted: String, fallback: String, isReserved: Bool = true) -> String {
        let clean = Self.clean(wanted), base = clean.isEmpty ? fallback : clean
        var name = base, number = 2
        while !isReserved && reserved[name.lowercased()] != nil || !used.insert(name.lowercased()).inserted {
            name = "\(base) \(number)"
            number += 1
        }
        return name
    }

    private static func clean(_ name: String) -> String {
        name.components(separatedBy: .controlCharacters).joined().trimmingCharacters(in: .whitespaces)
    }
}
