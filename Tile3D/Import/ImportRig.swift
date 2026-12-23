import Foundation
import simd

/// The bones of a file, what they hold, and the layers that move on their own.
nonisolated struct ImportRig {
    /// Something that moves: a bone, or a layer.
    struct Mover {
        /// Its position in the nodes of the file.
        var node: Int
        /// The position of the mover that it follows.
        var parent: Int?
        var target: TrackTarget
        /// The point it turns around.
        var pivot: SIMD3<Float>
    }

    /// What holds the points of a part.
    struct Hold {
        /// The bone that all of it hangs from, or -1.
        var bone: Int32 = -1
        /// The bone of every joint of the skin, or -1.
        var joints: [Int32] = []
        var influences: [ImportScene.Influence] = []

        func vertex(_ point: Int, at position: SIMD3<Float>) -> Vertex {
            var vertex = Vertex(position: position)
            if bone >= 0 { (vertex.bones[0], vertex.weights[0]) = (bone, 1) }
            guard influences.indices.contains(point) else { return vertex }
            for slot in 0..<4 where influences[point].weights[slot] > 0 {
                (vertex.bones[slot], vertex.weights[slot]) = (joints[Int(influences[point].joints[slot])], influences[point].weights[slot])
                if vertex.bones[slot] < 0 { vertex.weights[slot] = 0 }
            }
            vertex.normalizeWeights()
            return vertex
        }

        /// The bone that pulls the most at some points, and whether it is the only one.
        func main(of points: some Sequence<Int>) -> (bone: Int32, isAlone: Bool) {
            if bone >= 0 || influences.isEmpty { return (bone, true) }
            var totals: [(bone: Int32, weight: Float)] = [], all: Float = 0
            for point in points where influences.indices.contains(point) {
                for slot in 0..<4 where influences[point].weights[slot] > 0 {
                    let bone = joints[Int(influences[point].joints[slot])], weight = influences[point].weights[slot]
                    all += weight
                    if let place = totals.firstIndex(where: { $0.bone == bone }) { totals[place].weight += weight } else { totals.append((bone, weight)) }
                }
            }
            guard let most = totals.max(by: { $0.weight < $1.weight }) else { return (-1, true) }
            return (most.bone, most.weight > all * 0.98)
        }
    }

    private(set) var skeleton = Skeleton()
    private(set) var movers: [Mover] = []
    /// The nodes that have become bones.
    private(set) var bones: Set<Int> = []
    /// What holds every part, in their order.
    private(set) var holds: [Hold] = []
    /// Tiles follow one bone as a whole.
    private(set) var isRigid = true
    /// The layer mover that every part follows, or nil.
    private(set) var layerMovers: [Int?] = []

    /// More layers than this that move on their own become bones, which keep them together.
    private static let mostMovingLayers = 24
    private static let mostBones = 512

    /// Shapes that nobody sees come after all parts. They follow bones and layers as well, but say nothing about the skeleton.
    init(_ scene: ImportScene, parts shown: [ImportScene.Part], colliders: [ImportScene.Part], animated: Set<Int>, places: [simd_float4x4], size: Float) {
        let parts = shown + colliders, nodes = scene.nodes
        var joints = Set(parts.flatMap { $0.skin?.joints ?? [] })

        /// The closest node of a kind above a node, or the node itself.
        func closest(_ node: Int?, in kind: Set<Int>) -> Int? {
            var next = node
            while let index = next, !kind.contains(index) { next = nodes[index].parent }
            return next
        }
        // Without a skin, everything that moves on its own is a layer, as long as there are not too many.
        var loose = parts.map { part in part.skin == nil && closest(part.node, in: joints) == nil ? closest(part.node, in: animated) : nil }
        var moving: Set<Int> = []
        for node in loose {
            var next = node
            while let index = next {
                moving.insert(index)
                next = closest(nodes[index].parent, in: animated)
            }
        }
        if moving.count > Self.mostMovingLayers || !joints.isEmpty && moving.count > 6 {
            joints.formUnion(moving)
            (moving, loose) = ([], loose.map { _ in nil })
        }

        // Which joints matter: those that hold something, and those that move others.
        var holding: Set<Int> = []
        for part in parts {
            guard let skin = part.skin else {
                if let joint = closest(part.node, in: joints) { holding.insert(joint) }
                continue
            }
            for polygon in part.polygons {
                for corner in part.corners[Int(polygon.start)..<Int(polygon.start + polygon.count)] {
                    let influence = skin.influences[Int(corner.point)]
                    for slot in 0..<4 where influence.weights[slot] > 0 { holding.insert(skin.joints[Int(influence.joints[slot])]) }
                }
            }
        }
        if scene.isFromHere {
            holding = holding.filter { nodes[$0].name != "Root" || animated.contains($0) || closest(nodes[$0].parent, in: joints) != nil }
        }
        var carrying: Set<Int> = []
        for node in holding {
            var next = nodes[node].parent
            while let index = next, carrying.insert(index).inserted { next = nodes[index].parent }
        }
        var kept = joints.filter { holding.contains($0) || animated.contains($0) && carrying.contains($0) }
        // Nobody can pose something with this many bones, so it stands still.
        if kept.count > Self.mostBones { kept = [] }

        // Bones keep the order that they have in their skin, as far as parents come first.
        var sorted: [Int] = [], isListed: Set<Int> = []
        func list(_ node: Int) {
            guard kept.contains(node), isListed.insert(node).inserted else { return }
            if let parent = closest(nodes[node].parent, in: kept) { list(parent) }
            sorted.append(node)
        }
        for node in parts.flatMap({ $0.skin?.joints ?? [] }) + kept.sorted() { list(node) }

        var names = UniqueNames(), ids: [Int: Int32] = [:]
        for node in sorted {
            let parent = closest(nodes[node].parent, in: kept), place = places[node].translation
            // A joint far away from everything is a mistake.
            let head = simd_reduce_max(simd_abs(place)) < size * 1000 ? place : parent.flatMap { ids[$0] }.flatMap { skeleton.bone(Int($0))?.head } ?? .zero
            let name = nodes[node].name.split(separator: ":").last.map(String.init) ?? ""
            let id = skeleton.add(name: names.next(name, fallback: "Bone"), parent: parent.map { Int(ids[$0]!) }, head: head, tail: head)
            ids[node] = Int32(id)
            movers.append(Mover(node: node, parent: parent.flatMap { parent in movers.firstIndex { $0.node == parent } }, target: .bone(id), pivot: head))
        }
        holds = parts.map { part in
            if let skin = part.skin { return Hold(joints: skin.joints.map { ids[$0] ?? -1 }, influences: skin.influences) }
            return Hold(bone: closest(part.node, in: joints).flatMap { closest($0, in: kept) }.flatMap { ids[$0] } ?? -1)
        }
        bones = kept
        addTails(shown, places: places, kept: kept, ids: ids, nodes: nodes, size: size)
        findStyle(shown)

        for node in moving.sorted() {
            let parent = closest(nodes[node].parent, in: moving), pivot = places[node].translation
            movers.append(Mover(
                node: node, parent: parent.flatMap { parent in movers.firstIndex { $0.node == parent } }, target: .layer(UUID()), pivot: ImportBuilder.isNear(pivot) ? pivot : .zero))
        }
        layerMovers = loose.map { node in node.flatMap { node in movers.firstIndex { $0.node == node } } }
    }

    /// Every node that some motion really moves.
    static func animated(in scene: ImportScene) -> Set<Int> {
        Set(scene.motions.flatMap { motion in motion.tracks.filter { node, track in !isStill(track, at: scene.nodes[node].place) }.map(\.key) })
    }

    /// Whether a track never leaves the place that the node has anyway.
    private static func isStill(_ track: ImportScene.Track, at place: simd_float4x4) -> Bool {
        track.times.prefix(2000).allSatisfy { time in
            let there = simd_float4x4(track.pose(at: time))
            return (0..<4).allSatisfy { simd_distance(there[$0], place[$0]) < 1e-4 * max(simd_length(place[$0]), 1) }
        }
    }

    // MARK: Bones

    /// Files only know where bones begin. They end where the next one begins, or where what they hold ends.
    private mutating func addTails(
        _ parts: [ImportScene.Part], places: [simd_float4x4], kept: Set<Int>, ids: [Int: Int32], nodes: [ImportScene.Node], size: Float
    ) {
        guard !kept.isEmpty else { return }
        // Joints that hold nothing only mark the end of the one before.
        var ends: [Int: SIMD3<Float>] = [:]
        let used = Set(parts.compactMap(\.node)).union(nodes.compactMap(\.parent))
        for index in nodes.indices where !kept.contains(index) && !used.contains(index) {
            guard let parent = nodes[index].parent, let id = ids[parent], simd_distance(places[index].translation, places[parent].translation) > size * 0.01 else { continue }
            ends[Int(id)] = places[index].translation
        }
        var held: [Int: [SIMD3<Float>]] = [:]
        for (part, hold) in zip(parts, holds) {
            for point in part.usedPoints {
                let (bone, isAlone) = hold.main(of: CollectionOfOne(point))
                if bone >= 0, isAlone || hold.vertex(point, at: .zero).weight(of: Int(bone)) > 0.5 { held[Int(bone), default: []].append(part.points[point]) }
            }
        }
        for bone in skeleton.bones {
            let points = held[bone.id] ?? []
            let children = skeleton.children(of: bone.id).map(\.head).filter { head in
                let way = head - bone.head, distance = simd_length(way)
                guard distance > size * 0.005 else { return false }
                // Eyes sit on a head that goes on far beyond them.
                return (points.map { dot($0 - bone.head, way) / distance }.max() ?? 0) < distance * 1.5
            }
            let middle = children.filter { abs($0.x - bone.head.x) < simd_distance($0, bone.head) * 0.1 }
            var tail: SIMD3<Float>
            if children.count == 1 {
                tail = children[0]
            } else if middle.count == 1, abs(bone.head.x) < size * 0.02 {
                // The spine goes on in the middle, between arms and legs.
                tail = middle[0]
            } else if !children.isEmpty {
                tail = children.reduce(.zero, +) / Float(children.count)
            } else {
                tail = ends[bone.id] ?? Self.end(of: points, bone, after: skeleton.bone(bone.parent))
            }
            if simd_distance(tail, bone.head) < size * 0.01 {
                let way = skeleton.bone(bone.parent).map { bone.head - $0.head }?.normalizedOrZero ?? .zero
                tail = bone.head + (way == .zero ? .up : way) * size * 0.08
            }
            skeleton.update(bone.id) { $0.tail = tail }
        }
    }

    /// Where the last bone of a limb ends, judged by what it holds.
    private static func end(of points: [SIMD3<Float>], _ bone: Bone, after parent: Bone?) -> SIMD3<Float> {
        guard !points.isEmpty else { return bone.head }
        let middle = points.reduce(.zero) { $0 + ($1 - bone.head) } / Float(points.count)
        func reach(_ way: SIMD3<Float>) -> Float { points.map { dot($0 - bone.head, way) }.max() ?? 0 }
        if bone.name.contains(/(?i)foot|toe|paw|hoof/) {
            // Feet point forward, and end in the middle of their front.
            let way = SIMD3(middle.x, 0, middle.z).normalizedOrZero, far = reach(way), front = points.filter { dot($0 - bone.head, way) > far * 0.9 }
            if !front.isEmpty { return front.reduce(.zero, +) / Float(front.count) }
        }
        if let parent {
            // A hand goes on along the arm, whatever it holds.
            let before = bone.head - parent.head, length = simd_length(before), way = before.normalizedOrZero, far = reach(way)
            if far > length * 0.4 { return bone.head + way * min(far, length * 2) }
        }
        return bone.head + middle.normalizedOrZero * reach(middle.normalizedOrZero)
    }

    /// Finds out whether tiles keep their shape. When only a few of them bend, they can just as well follow a single bone.
    private mutating func findStyle(_ parts: [ImportScene.Part]) {
        guard !skeleton.isEmpty else { return }
        var whole = 0, bent = 0
        for (part, hold) in zip(parts, holds) {
            for polygon in part.polygons {
                let corners = part.corners[Int(polygon.start)..<Int(polygon.start + polygon.count)]
                if hold.main(of: corners.lazy.map { Int($0.point) }).isAlone { whole += 1 } else { bent += 1 }
            }
        }
        isRigid = bent * 50 < whole
        skeleton.weightStyle = isRigid ? .rigid : .smooth
        skeleton.isPainted = true
    }

    /// Names the layer that stands for a mover.
    mutating func setLayer(_ id: UUID, of mover: Int) { movers[mover].target = .layer(id) }
}
