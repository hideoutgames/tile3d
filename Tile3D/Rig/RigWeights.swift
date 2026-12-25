import SwiftUI
import simd

/// What a stroke gives to a bone when tiles keep their shape.
enum TileScope: String, Codable { case tiles, part }

/// What a stroke over the model has to know from its beginning on.
struct WeightStroke {
    var hasChanged = false
    /// For each vertex the ones next to it, only for smoothing.
    var neighbors: [UUID: [[Int]]] = [:]
    /// The middle of every tile, and which tile is where.
    var tiles: [UUID: TileMap] = [:]
}

/// Finds tiles by their place, for painting both sides of a body at once.
nonisolated struct TileMap: Sendable {
    let centers: [SIMD3<Float>]
    /// The middle of the block that each tile belongs to.
    let blocks: [SIMD3<Float>]
    private let faces: [SIMD3<Int32>: Int]

    init(_ mesh: Mesh) {
        centers = mesh.faces.indices.map(mesh.center)
        blocks = AutoWeights.blocks(of: mesh)
        faces = Dictionary(centers.enumerated().map { (Self.key($1), $0) }, uniquingKeysWith: { first, _ in first })
    }

    func face(at place: SIMD3<Float>) -> Int? { faces[Self.key(place)] }

    private static func key(_ place: SIMD3<Float>) -> SIMD3<Int32> { SIMD3<Int32>((place * 200).rounded(.toNearestOrAwayFromZero)) }
}

struct BrushRing {
    var center: SIMD3<Float>
    var normal: SIMD3<Float>
    var radius: Float
    var reached: [SIMD3<Float>] = []
}

/// The bones that weights were worked out for.
struct SolvedWeights {
    private let skeleton: Skeleton

    init(_ project: Project) { skeleton = project.skeleton }

    /// Whether the weights still fit. Moving, turning or resizing a whole object does not change them.
    func fit(_ other: Skeleton) -> Bool {
        guard skeleton.weightStyle == other.weightStyle, skeleton.bones.map(\.id) == other.bones.map(\.id),
              skeleton.bones.map(\.parent) == other.bones.map(\.parent) else { return false }
        let old = skeleton.bones.flatMap { [$0.head, $0.tail] }, new = other.bones.flatMap { [$0.head, $0.tail] }
        let size = skeleton.size, scale = size > 0 ? other.size / size : 1
        return old.indices.allSatisfy { index in
            [0, max(index - 1, 0), old.count - 1].allSatisfy { mark in
                abs(simd_distance(old[index], old[mark]) * scale - simd_distance(new[index], new[mark])) < other.size * 2e-3
            }
        }
    }
}

/// How the model follows its bones.
extension RigController {
    var isRigid: Bool { editor.project.weightStyle == .rigid }

    /// Works out weights again after bones have changed, unless someone painted them. Does not count as a step to undo,
    /// because it belongs to the change before it.
    func updateWeights(onlyMissing: Bool = false) {
        let project = editor.project
        weightRun += 1
        guard project.hasRig, onlyMissing ? project.isMissingWeights : !project.keepsWeights else { return isWeighting = false }
        let run = weightRun, keepsWeights = project.keepsWeights
        isWeighting = true
        Task { [weak editor] in
            let results = await Self.solve(project)
            // Nobody needs them when the project has been closed in the meantime.
            guard let editor, run == weightRun else { return }
            isWeighting = false
            // The result only fits the object and the bones it was made for.
            guard editor.project.activeObjectID == project.activeObjectID, skeleton.bones.map(\.id) == project.skeleton.bones.map(\.id) else { return }
            editor.amend { $0.apply(results, for: project.layers, onlyMissing: keepsWeights) }
            solvedFor[project.activeObjectID] = SolvedWeights(editor.project)
        }
    }

    @concurrent private nonisolated static func solve(_ project: Project) async -> [AutoWeights.Result] { project.solvedWeights() }

    /// Lets the whole model follow its bones in one way. Painted weights make room for it.
    func setWeightStyle(_ style: WeightStyle) {
        editor.change(.weights) { project in
            project.skeleton.weightStyle = style
            project.skeleton.isPainted = false
            // Taking the old weights away here puts them into the history, where painted ones have to be.
            for index in project.layers.indices { project.layers[index].mesh.removeWeights() }
        }
        updateWeights()
    }

    /// Works out what every bone moves once more. Weights that somebody painted make room for that, and undo brings them back.
    func paintAutomatically() {
        if editor.project.keepsWeights { setWeightStyle(editor.project.weightStyle) } else { updateWeights() }
        // The result may look just like before, so this says that something has happened.
        editor.notice = Editor.Notice(text: "Weights updated", symbol: AutoWeightsButton.symbol)
    }

    /// Bones that do not move anything.
    var idleBones: Set<Int> {
        var idle = Set(skeleton.bones.map(\.id))
        for layer in editor.project.layers {
            for face in layer.mesh.faces where face.bone >= 0 { idle.remove(Int(face.bone)) }
            guard !idle.isEmpty, !isRigid else { continue }
            for vertex in layer.mesh.vertices {
                for slot in 0..<4 where vertex.weights[slot] > 0 { idle.remove(Int(vertex.bones[slot])) }
            }
        }
        return idle
    }

    /// Copies what the bones on one side move to the other side.
    func mirrorWeights(from side: BoneSide) {
        editor.change(.weights) { $0.mirrorWeights(from: side) }
    }

    /// The bones that move the tile under a finger, strongest first.
    func bones(under touch: CanvasTouch) -> [Bone] {
        guard let hit = volume(touch) else { return [] }
        let mesh = editor.project.layers[hit.layer].mesh, face = mesh.faces[hit.face]
        if face.bone >= 0 { return [skeleton.bone(Int(face.bone))].compactMap(\.self) }
        var total: [Int: Float] = [:]
        for corner in face.indices {
            let vertex = mesh.vertices[corner], closeness = 1 / (simd_distance(vertex.position, hit.near) + 0.01)
            for slot in 0..<4 where vertex.weights[slot] > 0 { total[Int(vertex.bones[slot]), default: 0] += vertex.weights[slot] * closeness }
        }
        return total.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.compactMap { skeleton.bone($0.key) }
    }

    // MARK: Painting

    func beginPainting() {
        guard selection != nil else { return }
        editor.beginChange(.weights)
        stroke = .paint(StrokePath(spacing: brushSize / 4), WeightStroke())
    }

    /// A tap on a model of blocks means the one under the finger, no matter how wide the brush is.
    func paintOnce(_ touch: CanvasTouch) {
        var weights = WeightStroke()
        editor.beginChange(.weights)
        paint([touch], amount: 1, width: isRigid ? 0 : 1, &weights)
        if weights.hasChanged { editor.endChange() } else { editor.cancelChange() }
        ring = nil
    }

    func continuePainting(_ path: StrokePath, _ weights: WeightStroke, _ touch: CanvasTouch) {
        var path = path, weights = weights
        let samples = path.add(touch.location, pressure: touch.pressure).map { sample in
            var touch = touch
            (touch.location, touch.pressure) = (sample.point, sample.pressure)
            return touch
        }
        // About four dabs cross each point, so one pass has the full effect of the strength setting.
        if !samples.isEmpty { paint(samples, amount: 1 / 4.25, &weights) }
        stroke = .paint(path, weights)
    }

    private func brush(at place: SIMD3<Float>, _ touch: CanvasTouch) -> WeightBrush? {
        guard let bone = selection?.bone else { return nil }
        return WeightBrush(
            mode: brushMode, bone: bone, radius: Float(brushSize) * touch.camera.unitsPerPoint(at: place, in: touch.size),
            strength: Float(brushStrength))
    }

    /// The bone for the other side of a stroke. Nil when only one side is painted.
    private var otherBone: Int? {
        guard editsBothSides, let bone = selection?.bone else { return nil }
        return skeleton.counterpart(of: bone) ?? bone
    }

    /// Paints a number of dabs in one go and moves the ring to the last one. `width` is a share of the size of the brush.
    private func paint(_ samples: [CanvasTouch], amount: Float, width: Float = 1, _ weights: inout WeightStroke) {
        for touch in samples {
            guard let hit = volume(touch), var brush = brush(at: hit.near, touch) else {
                ring = nil
                continue
            }
            brush.radius *= width
            let layer = editor.project.layers[hit.layer]
            guard !layer.isLocked else { continue }
            if isRigid { paintTiles(hit, layer, brush, &weights) } else { paintPoints(hit, layer, brush, amount * touch.pressure, &weights) }
        }
    }

    private func paintTiles(_ hit: VolumeHit, _ layer: ModelLayer, _ brush: WeightBrush, _ weights: inout WeightStroke) {
        let map = weights.tiles[layer.id] ?? TileMap(layer.mesh), mesh = layer.mesh, skeleton = skeleton
        weights.tiles[layer.id] = map
        let faces = tiles(hit, mesh, map, brush.radius)
        ring = BrushRing(center: hit.near, normal: hit.normal, radius: tileScope == .part ? 0 : brush.radius)
        var changes = [brush.bone: faces]
        if let otherBone {
            let middle = skeleton.middle
            let others = faces.compactMap { map.face(at: skeleton.mirrored(map.centers[$0], middle: middle)) }.filter { !faces.contains($0) }
            if otherBone == brush.bone { changes[brush.bone]!.formUnion(others) } else { changes[otherBone] = Set(others) }
        }
        let isNew = changes.contains { bone, faces in faces.contains { mesh.faces[$0].bone != Int32(bone) } }
        guard isNew else { return }
        weights.hasChanged = true
        editor.change(.weights) { project in
            project.skeleton.isPainted = true
            for (bone, faces) in changes { project.layers[hit.layer].mesh.attach(faces, to: bone) }
        }
    }

    /// The tiles that a dab reaches, also on the back of thin parts. All sides of the block under the finger always count,
    /// because a block that follows two bones would come apart.
    private func tiles(_ hit: VolumeHit, _ mesh: Mesh, _ map: TileMap, _ radius: Float) -> Set<Int> {
        if tileScope == .part { return mesh.tilesAround(hit.face, in: hit.piece) }
        let dab = WeightBrush.Dab(hit, in: mesh, radius: radius)
        let core = Bone(id: 0, name: "", parent: nil, head: dab.near, tail: dab.far)
        let block = map.blocks[hit.face]
        return Set(hit.piece.filter { face in
            simd_distance(map.blocks[face], block) < 1e-3 || core.distance(to: map.centers[face]) < radius * 0.8
        })
    }

    private func paintPoints(_ hit: VolumeHit, _ layer: ModelLayer, _ brush: WeightBrush, _ amount: Float, _ weights: inout WeightStroke) {
        let mesh = layer.mesh, skeleton = skeleton
        let dab = WeightBrush.Dab(hit, in: mesh, radius: brush.radius)
        ring = BrushRing(center: hit.near, normal: hit.normal, radius: brush.radius, reached: brush.reach(of: dab, in: mesh).keys.map { mesh.position($0) })
        if brushMode == .smooth, weights.neighbors[layer.id] == nil { weights.neighbors[layer.id] = mesh.neighbors }
        let neighbors = weights.neighbors[layer.id] ?? []
        weights.hasChanged = true
        var other: (brush: WeightBrush, dab: WeightBrush.Dab)?
        if let otherBone {
            var twin = brush
            twin.bone = otherBone
            let middle = skeleton.middle
            other = (twin, dab.mirrored { skeleton.mirrored($0, middle: middle) })
        }
        editor.change(.weights) { project in
            project.skeleton.isPainted = true
            brush.apply(dab, amount: amount, skeleton: skeleton, neighbors: neighbors, to: &project.layers[hit.layer].mesh)
            if let other { other.brush.apply(other.dab, amount: amount, skeleton: skeleton, neighbors: neighbors, to: &project.layers[hit.layer].mesh) }
        }
    }

    /// Shows where the brush would paint under a pointer or a Pencil that hovers.
    func showRing(_ touch: CanvasTouch) {
        guard let hit = volume(touch), let brush = brush(at: hit.near, touch) else { return }
        let mesh = editor.project.layers[hit.layer].mesh
        let reached = isRigid ? [] : brush.reach(of: WeightBrush.Dab(hit, in: mesh, radius: brush.radius), in: mesh).keys.map { mesh.position($0) }
        ring = BrushRing(center: hit.near, normal: hit.normal, radius: isRigid && tileScope == .part ? 0 : brush.radius, reached: reached)
    }
}

extension Editor {
    /// Adds something to the last change that follows from it, without a step of its own to undo.
    func amend(_ body: (inout Project) -> Void) {
        var next = document.project
        body(&next)
        next.followLinks(since: document.project)
        document.project = next
    }
}

nonisolated extension Mesh {
    /// Lets tiles follow a bone as a whole.
    mutating func attach(_ tiles: Set<Int>, to bone: Int) {
        let tiles = tiles.filter { faces[$0].bone != Int32(bone) }
        guard !tiles.isEmpty else { return }
        updateFaces { if tiles.contains($0) { $1.bone = Int32(bone) } }
        updateVertices(vertices(of: tiles)) { $1.setWeight(1, of: bone) }
    }

    /// All tiles of a piece that follow the same bone as this one and hang together.
    func tilesAround(_ start: Int, in piece: [Int]) -> Set<Int> {
        let own = piece.filter { faces[$0].bone == faces[start].bone }
        var owners: [Edge: [Int]] = [:]
        for face in own { for edge in faces[face].edges { owners[edge, default: []].append(face) } }
        var result: Set<Int> = [start], queue = [start]
        while let face = queue.popLast() {
            for edge in faces[face].edges {
                for next in owners[edge] ?? [] where result.insert(next).inserted { queue.append(next) }
            }
        }
        return result
    }
}

nonisolated extension Project {
    /// Lets the other side of the model follow the bones there the way this side follows its own.
    mutating func mirrorWeights(from side: BoneSide) {
        let skeleton = skeleton, middle = skeleton.middle, axis = skeleton.facing.side
        func isOnSide(_ place: SIMD3<Float>) -> Bool {
            let distance = dot(place - skeleton.mirrored(place, middle: middle), axis)
            return side == .left ? distance > 1e-3 : distance < -1e-3
        }
        func key(_ place: SIMD3<Float>) -> SIMD3<Int32> { SIMD3<Int32>((place * 200).rounded(.toNearestOrAwayFromZero)) }
        func twin(_ bone: Int32) -> Int32 { skeleton.counterpart(of: Int(bone)).map(Int32.init) ?? bone }
        // The other side may be a layer of its own.
        var faces: [SIMD3<Int32>: Int32] = [:], points: [SIMD3<Int32>: Vertex] = [:]
        for layer in layers {
            for index in layer.mesh.faces.indices {
                let center = layer.mesh.center(of: index)
                if isOnSide(center) { faces[key(skeleton.mirrored(center, middle: middle))] = layer.mesh.faces[index].bone }
            }
            for vertex in layer.mesh.vertices where isOnSide(vertex.position) { points[key(skeleton.mirrored(vertex.position, middle: middle))] = vertex }
        }
        for index in layers.indices where !layers[index].isLocked {
            let mesh = layers[index].mesh
            layers[index].mesh.updateFaces { face, value in
                if let bone = faces[key(mesh.center(of: face))] { value.bone = bone < 0 ? bone : twin(bone) }
            }
            layers[index].mesh.updateVertices(mesh.vertices.indices) { _, vertex in
                guard let other = points[key(vertex.position)] else { return }
                vertex.weights = other.weights
                for slot in 0..<4 { vertex.bones[slot] = other.bones[slot] < 0 ? other.bones[slot] : twin(other.bones[slot]) }
            }
        }
        self.skeleton.isPainted = true
    }
}
