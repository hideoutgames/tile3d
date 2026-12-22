import Observation
import SwiftUI
import simd

enum RigTool: String, CaseIterable, Identifiable {
    case select, add, paint, test

    var id: Self { self }

    var title: LocalizedStringResource {
        switch self {
        case .select: "Select"
        case .add: "Add Bones"
        case .paint: "Paint Weights"
        case .test: "Test"
        }
    }

    var symbol: String {
        switch self {
        case .select: "cursorarrow"
        case .add: "point.bottomleft.forward.to.point.topright.scurvepath"
        case .paint: "paintbrush"
        case .test: "hand.draw"
        }
    }
}

/// Rigging tools: building a skeleton and painting how much each bone moves the model.
@Observable
final class RigController: CanvasController {
    private unowned let editor: Editor
    private var settings: CanvasSettings { .shared }

    var tool: RigTool {
        didSet { if tool != oldValue { toolChanged() } }
    }
    private(set) var selection: BoneSelection?
    /// The bone whose name is being edited.
    var renaming: Int?
    private(set) var dragLabel: String?

    // Painting
    var brushMode = WeightBrush.Mode.add
    /// Radius in points on screen.
    var brushSize = 48.0
    var brushStrength = 0.6
    /// Shows the brush in the middle of the view while its size changes.
    var isSizingBrush = false

    private(set) var isWeighting = false
    /// Counts finished runs of automatic weights.
    private(set) var weightRuns = 0
    private(set) var hasTested = false

    /// Where the next bone begins.
    private enum ChainStart: Equatable {
        case joint(Joint)
        case place(SIMD3<Float>)
    }

    private enum Stroke {
        case none
        case place(before: ChainStart?, selected: BoneSelection?)
        case move(Gizmo.Handle, Gizmo, start: Ray, joints: [Joint: SIMD3<Float>])
        case paint(StrokePath, neighbors: [UUID: [[Int]]], hasChanged: Bool)
        case test(bone: Int, lever: SIMD3<Float>, from: SIMD3<Float>)
    }

    private struct BrushRing {
        var center: SIMD3<Float>
        var normal: SIMD3<Float>
        var radius: Float
        var reached: [SIMD3<Float>] = []
    }

    private struct TestPose {
        var bone: Int
        var rotation: simd_quatf
    }

    private var stroke = Stroke.none
    private var chainStart: ChainStart?
    /// Earlier starts of the same chain, so that undo steps back along it.
    @ObservationIgnored private var trail: [ChainStart] = []
    /// Where the joint under a finger, Pencil or pointer would go.
    private var ghost: SIMD3<Float>?
    private var ring: BrushRing?
    private var testPose: TestPose?
    @ObservationIgnored private var springTask: Task<Void, Never>?
    @ObservationIgnored private var knownBones: Set<Int> = []
    @ObservationIgnored private var cachedPieces: [UUID: (revision: Revision, pieces: [[Int]])] = [:]

    init(editor: Editor) {
        self.editor = editor
        tool = editor.project.hasRig ? .select : .add
        knownBones = Set(editor.project.skeleton.bones.map(\.id))
    }

    // MARK: State

    private var skeleton: Skeleton { editor.project.skeleton }
    /// Joints sit between tiles, so they always snap by pixels.
    private var snapStep: Float { Float(CanvasSettings.shared.snapPixels) / Float(editor.project.pixelsPerUnit) }

    var selectedBone: Bone? { skeleton.bone(selection?.bone) }
    /// Whether a first joint is waiting for the other end of its bone.
    var isStartingBone: Bool { if case .place = chainStart { true } else { false } }
    var isInChain: Bool { chainStart != nil }
    /// Whether any part of the model follows a bone.
    var hasWeights: Bool { editor.project.layers.contains { $0.isVisible && $0.mesh.vertices.contains(where: \.isWeighted) } }

    /// Whether some bone does not move anything yet, for example because it is new.
    var needsWeights: Bool {
        var idle = Set(skeleton.bones.map { Int32($0.id) })
        for layer in editor.project.layers where layer.isVisible {
            for vertex in layer.mesh.vertices {
                for slot in 0..<4 where vertex.weights[slot] > 0 { idle.remove(vertex.bones[slot]) }
                if idle.isEmpty { return false }
            }
        }
        return true
    }

    private func toolChanged() {
        cancelStroke()
        stopTest()
        ghost = nil
        ring = nil
        selection?.part = .whole
        chainStart = nil
        trail = []
        if tool == .add, let selection { chainStart = .joint(Joint(bone: selection.bone, end: .tail)) }
        if tool == .paint, selection == nil { selectFirst() }
    }

    func finish() {
        cancelStroke()
        stopTest()
        if isStartingBone { chainStart = nil }
        ghost = nil
        ring = nil
    }

    func validate() {
        let ids = Set(skeleton.bones.map(\.id))
        let added = ids.subtracting(knownBones).max()
        knownBones = ids
        if let bone = selection?.bone, !ids.contains(bone) { selection = nil }
        if let bone = testPose?.bone, !ids.contains(bone) { stopTest() }
        if let renaming, !ids.contains(renaming) { self.renaming = nil }
        if tool == .paint, selection == nil { selectFirst() }
        guard tool == .add else { return }
        if let added {
            if let chainStart { trail.append(chainStart) }
            continueChain(from: added)
        } else if case .joint(let joint) = chainStart, !ids.contains(joint.bone) {
            chainStart = nil
            while chainStart == nil, let previous = trail.popLast() {
                if case .joint(let joint) = previous {
                    guard ids.contains(joint.bone) else { continue }
                    selection = BoneSelection(bone: joint.bone)
                }
                chainStart = previous
            }
        }
    }

    // MARK: Bones

    func select(_ id: Int) {
        selection = BoneSelection(bone: id)
        guard tool == .add else { return }
        trail = []
        chainStart = .joint(Joint(bone: id, end: .tail))
    }

    private func selectFirst() { selection = skeleton.tree.first.map { BoneSelection(bone: $0.bone.id) } }

    private func change(_ body: (inout Project) -> Void) {
        editor.change(body)
        knownBones = Set(skeleton.bones.map(\.id))
    }

    func delete(_ id: Int) {
        guard let bone = skeleton.bone(id) else { return }
        change { $0.removeBone(id) }
        endChain()
        guard let parent = bone.parent else { return selection = nil }
        select(parent)
    }

    /// Adds a child at the end of a bone, ready to be moved.
    func extend(_ id: Int) {
        var child: Int?
        change { child = $0.skeleton.extend(id) }
        guard let child else { return }
        select(child)
        selection?.part = .tail
    }

    func canMirror(_ id: Int) -> Bool { skeleton.canMirror(id) }

    func mirror(_ id: Int) {
        var twin: Int?
        change { twin = $0.skeleton.mirror(id) }
        if let twin { select(twin) }
    }

    func rename(_ id: Int, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != skeleton.bone(id)?.name else { return }
        change { project in
            let name = project.skeleton.availableName(name, for: id)
            project.skeleton.update(id) { $0.name = name }
        }
    }

    /// Bones that can take this one as a child.
    func possibleParents(of id: Int) -> [Bone] {
        let excluded = Set(skeleton.descendants(of: id) + [id])
        return skeleton.tree.map(\.bone).filter { !excluded.contains($0.id) }
    }

    func setParent(of id: Int, to parent: Int?) {
        guard skeleton.bone(id)?.parent != parent else { return }
        change { $0.skeleton.setParent(of: id, to: parent) }
    }

    // MARK: Building a chain

    /// Lets the next tap start somewhere else.
    func endChain() {
        chainStart = nil
        trail = []
        if tool == .add { selection = nil }
    }

    private func continueChain(from id: Int) {
        selection = BoneSelection(bone: id)
        chainStart = .joint(Joint(bone: id, end: .tail))
    }

    private func position(of start: ChainStart?) -> SIMD3<Float>? {
        switch start {
        case .joint(let joint): skeleton.bone(joint.bone)?.position(joint.end)
        case .place(let place): place
        case nil: nil
        }
    }

    private func beginChain(at joint: Joint) {
        trail = []
        chainStart = .joint(joint)
        selection = BoneSelection(bone: joint.bone)
    }

    private func addJoint(at position: SIMD3<Float>) {
        guard let start = chainStart, let head = self.position(of: start) else {
            chainStart = .place(position)
            return
        }
        guard simd_distance(head, position) > Skeleton.touchDistance else { return }
        var parent: Int?
        if case .joint(let joint) = start {
            // A bone that starts at the first joint of the skeleton still hangs from the first bone.
            parent = joint.end == .tail ? joint.bone : skeleton.bone(joint.bone)?.parent ?? joint.bone
        }
        var added: Int?
        change { added = $0.skeleton.add(parent: parent, head: head, tail: position) }
        trail.append(start)
        if let added { continueChain(from: added) }
    }

    private func pieces(of layer: ModelLayer) -> [[Int]] {
        if let cached = cachedPieces[layer.id], cached.revision == layer.mesh.revision { return cached.pieces }
        let pieces = layer.mesh.pieces
        cachedPieces[layer.id] = (layer.mesh.revision, pieces)
        return pieces
    }

    private func volume(_ touch: CanvasTouch) -> VolumeHit? {
        VolumeHit(touch.ray, layers: editor.project.layers, pieces: pieces)
    }

    /// The place for a joint under a finger: in the middle of the model there, or beside it at the depth of the chain.
    private func place(for touch: CanvasTouch) -> SIMD3<Float>? {
        if let hit = volume(touch) {
            let reach = 28 * touch.camera.unitsPerPoint(at: hit.near, in: touch.size)
            return hit.joint(in: editor.project.layers[hit.layer].mesh, camera: touch.camera, reach: reach, step: snapStep)
        }
        let middle = editor.project.bounds.map { ($0.min + $0.max) / 2 } ?? .zero
        var plane = WorkPlane()
        plane.origin = position(of: chainStart) ?? middle.snapped(to: snapStep)
        let facing = simd_abs(touch.camera.back)
        plane.orientation = facing.y == facing.max() ? .floor : facing.x > facing.z ? .side : .front
        guard let point = plane.hit(touch.ray) else { return nil }
        let normal = simd_abs(plane.normal)
        return point.snapped(to: snapStep) * (1 - normal) + plane.origin * normal
    }

    // MARK: Weights

    /// Lets every visible layer follow the skeleton.
    func addWeights(_ style: WeightStyle) {
        let project = editor.project
        let layers = project.layers.filter { $0.isVisible && !$0.mesh.isEmpty }
        guard !isWeighting, project.hasRig, !layers.isEmpty else { return }
        isWeighting = true
        Task { [weak self] in
            let pixel = 1 / Float(project.pixelsPerUnit)
            let result = await AutoWeights.solve(layers.map(\.mesh), skeleton: project.skeleton, style: style, pixel: pixel)
            guard let self else { return }
            isWeighting = false
            // The result only fits the shape and the bones it was made for.
            guard skeleton == project.skeleton else { return }
            change { project in
                for (layer, influences) in zip(layers, result) {
                    guard let index = project.layerIndex(layer.id), project.layers[index].mesh.revision == layer.mesh.revision else { continue }
                    project.layers[index].mesh.apply(influences)
                }
            }
            weightRuns += 1
        }
    }

    private func brush(at place: SIMD3<Float>, _ touch: CanvasTouch) -> WeightBrush? {
        guard let bone = selection?.bone else { return nil }
        return WeightBrush(
            mode: brushMode, bone: bone, radius: Float(brushSize) * touch.camera.unitsPerPoint(at: place, in: touch.size),
            strength: Float(brushStrength))
    }

    /// Paints a number of dabs in one go and moves the ring to the last one. Returns whether something was hit.
    private func paint(_ samples: [CanvasTouch], amount: Float, neighbors: inout [UUID: [[Int]]]) -> Bool {
        var dabs: [(layer: Int, brush: WeightBrush, dab: WeightBrush.Dab, amount: Float)] = []
        for touch in samples {
            guard let hit = volume(touch), let brush = brush(at: hit.near, touch) else {
                ring = nil
                continue
            }
            let layer = editor.project.layers[hit.layer]
            let dab = WeightBrush.Dab(hit, in: layer.mesh, radius: brush.radius)
            showRing(hit, dab, brush, in: layer.mesh)
            guard !layer.isLocked else { continue }
            if brushMode == .smooth, neighbors[layer.id] == nil { neighbors[layer.id] = layer.mesh.neighbors }
            dabs.append((hit.layer, brush, dab, amount * touch.pressure))
        }
        guard !dabs.isEmpty else { return false }
        let neighbors = neighbors
        change { project in
            for (layer, brush, dab, amount) in dabs {
                brush.apply(
                    dab, amount: amount, skeleton: project.skeleton, neighbors: neighbors[project.layers[layer].id] ?? [],
                    to: &project.layers[layer].mesh)
            }
        }
        return true
    }

    private func showRing(_ hit: VolumeHit, _ dab: WeightBrush.Dab, _ brush: WeightBrush, in mesh: Mesh) {
        ring = BrushRing(
            center: hit.near, normal: hit.normal, radius: brush.radius, reached: brush.reach(of: dab, in: mesh).keys.map { mesh.position($0) })
    }

    /// The bones that move the tile under a finger, strongest first.
    private func bones(under touch: CanvasTouch) -> [Bone] {
        guard let hit = volume(touch) else { return [] }
        let mesh = editor.project.layers[hit.layer].mesh
        var total: [Int: Float] = [:]
        for corner in mesh.faces[hit.face].indices {
            let vertex = mesh.vertices[corner], closeness = 1 / (simd_distance(vertex.position, hit.near) + 0.01)
            for slot in 0..<4 where vertex.weights[slot] > 0 { total[Int(vertex.bones[slot]), default: 0] += vertex.weights[slot] * closeness }
        }
        return total.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.compactMap { skeleton.bone($0.key) }
    }

    // MARK: Testing

    /// The bone to turn, and the place where it was grabbed.
    private func grab(_ touch: CanvasTouch) -> (bone: Bone, place: SIMD3<Float>)? {
        if let bone = skeleton.pick(at: touch.location, camera: touch.camera, size: touch.size).flatMap({ skeleton.bone($0.bone) }) {
            guard let distance = touch.ray.distance(toPlaneAt: (bone.head + bone.tail) / 2, normal: touch.camera.back) else { return nil }
            return (bone, touch.ray.point(at: distance))
        }
        guard let bone = bones(under: touch).first, let hit = volume(touch) else { return nil }
        return (bone, hit.near)
    }

    private func stopTest() {
        springTask?.cancel()
        springTask = nil
        testPose = nil
    }

    /// Lets the turned bone swing back to rest.
    private func releaseTest() {
        guard let pose = testPose, !UIAccessibility.isReduceMotionEnabled else { return stopTest() }
        let angle = pose.rotation.angle, axis = pose.rotation.axis
        guard angle > 0.001 else { return stopTest() }
        springTask = Task { [weak self] in
            let began = ContinuousClock.now
            while true {
                try? await Task.sleep(for: .milliseconds(8))
                guard !Task.isCancelled, let self else { return }
                let t = Float((ContinuousClock.now - began) / .seconds(1))
                guard t < 0.7 else { return stopTest() }
                testPose?.rotation = simd_quatf(angle: angle * exp(-8 * t) * cos(13 * t), axis: axis)
            }
        }
    }

    // MARK: Touches

    private var gizmo: Gizmo? {
        guard tool == .select, let selection, let bone = selectedBone else { return nil }
        let center = switch selection.part {
        case .whole: (bone.head + bone.tail) / 2
        case .head: bone.head
        case .tail: bone.tail
        }
        return Gizmo(mode: .move, center: center, showsPlanes: false)
    }

    /// The end of the selected bone under a finger, which can be dragged right away.
    private func selectedJoint(at touch: CanvasTouch) -> BonePart? {
        guard let bone = selectedBone else { return nil }
        return [BonePart.tail, .head].first { part in
            guard let place = touch.camera.project(part == .tail ? bone.tail : bone.head, in: touch.size) else { return false }
            return hypot(place.x - touch.location.x, place.y - touch.location.y) < 22
        }
    }

    func tap(_ touch: CanvasTouch) {
        ghost = nil
        switch tool {
        case .select:
            selection = skeleton.pick(at: touch.location, camera: touch.camera, size: touch.size)
        case .add:
            if let joint = skeleton.pickJoint(at: touch.location, camera: touch.camera, size: touch.size) {
                if chainStart == .joint(joint) { endChain() } else { beginChain(at: joint) }
            } else if let place = place(for: touch) {
                addJoint(at: place)
            }
        case .paint:
            if let bone = skeleton.pick(at: touch.location, camera: touch.camera, size: touch.size, reach: 16)?.bone {
                selection = BoneSelection(bone: bone)
            } else {
                editor.beginChange()
                var neighbors: [UUID: [[Int]]] = [:]
                if paint([touch], amount: 1, neighbors: &neighbors) { editor.endChange() } else { editor.cancelChange() }
                ring = nil
            }
        case .test:
            selection = grab(touch).map { BoneSelection(bone: $0.bone.id) }
        }
    }

    func canGrab(_ touch: CanvasTouch) -> Bool {
        switch tool {
        case .select: gizmo?.handle(at: touch.location, camera: touch.camera, size: touch.size) != nil || selectedJoint(at: touch) != nil
        case .add: skeleton.pickJoint(at: touch.location, camera: touch.camera, size: touch.size) != nil
        case .paint: selection != nil && volume(touch) != nil
        case .test: grab(touch) != nil
        }
    }

    func beginStroke(_ touch: CanvasTouch) {
        ghost = nil
        switch tool {
        case .select: beginMove(touch)
        case .add:
            stroke = .place(before: chainStart, selected: selection)
            if let joint = skeleton.pickJoint(at: touch.location, camera: touch.camera, size: touch.size) {
                chainStart = .joint(joint)
                selection = BoneSelection(bone: joint.bone)
            } else if chainStart == nil, let place = place(for: touch) {
                chainStart = .place(place)
            }
        case .paint:
            guard selection != nil else { return }
            editor.beginChange()
            stroke = .paint(StrokePath(spacing: brushSize / 4), neighbors: [:], hasChanged: false)
        case .test:
            guard let (bone, place) = grab(touch) else { return }
            stopTest()
            selection = BoneSelection(bone: bone.id)
            // Close to the joint a small movement would turn the bone wildly, so the whole bone is the lever there.
            let lever = place - bone.head
            stroke = .test(bone: bone.id, lever: length(lever) > bone.length * 0.35 ? lever : bone.tail - bone.head, from: place)
        }
    }

    private func beginMove(_ touch: CanvasTouch) {
        var handle = gizmo?.handle(at: touch.location, camera: touch.camera, size: touch.size)
        if handle == nil || handle == .center && selection?.part == .whole {
            if let part = selectedJoint(at: touch) {
                selection?.part = part
                handle = .center
            } else if handle == nil, let picked = skeleton.pick(at: touch.location, camera: touch.camera, size: touch.size) {
                selection = picked
                handle = .center
            }
        }
        guard let handle, let gizmo, let selection else { return }
        var joints: [Joint: SIMD3<Float>] = [:]
        for end in selection.part.ends {
            for joint in skeleton.joints(touching: Joint(bone: selection.bone, end: end)) {
                joints[joint] = skeleton.bone(joint.bone)?.position(joint.end)
            }
        }
        editor.beginChange()
        stroke = .move(handle, gizmo, start: touch.ray, joints: joints)
    }

    func moveStroke(_ touch: CanvasTouch) {
        switch stroke {
        case .none: break
        case .place:
            ghost = place(for: touch)
        case .move(let handle, let gizmo, let start, let joints):
            let step = snapStep
            let offset = gizmo.change(handle, from: start, to: touch.ray, camera: touch.camera, step: step).translation
            let isSingle = selection?.part != .whole
            change { project in
                project.skeleton.place(joints.mapValues { position in
                    var next = position + offset
                    // A single joint lands on the grid, but only along the directions it moves in.
                    for axis in 0..<3 where isSingle && step > 0 && offset[axis] != 0 { next[axis] = (next[axis] / step).rounded() * step }
                    return next
                })
            }
            dragLabel = label(for: offset)
        case .paint(var path, var neighbors, let hasChanged):
            let samples = path.add(touch.location, pressure: touch.pressure).map { sample in
                var touch = touch
                (touch.location, touch.pressure) = (sample.point, sample.pressure)
                return touch
            }
            guard !samples.isEmpty else { return stroke = .paint(path, neighbors: neighbors, hasChanged: hasChanged) }
            // About four dabs cross each point, so one pass has the full effect of the strength setting.
            let didPaint = paint(samples, amount: 1 / 4.25, neighbors: &neighbors)
            stroke = .paint(path, neighbors: neighbors, hasChanged: hasChanged || didPaint)
        case .test(let id, let lever, let from):
            guard let distance = touch.ray.distance(toPlaneAt: from, normal: touch.camera.back) else { return }
            let target = lever + touch.ray.point(at: distance) - from
            guard length(target) > 1e-4 else { return }
            let a = normalize(lever), b = normalize(target)
            guard dot(a, b) > -0.999 else { return }
            testPose = TestPose(bone: id, rotation: simd_quatf(from: a, to: b))
        }
    }

    func endStroke() {
        switch stroke {
        case .none: break
        case .place:
            if let ghost { addJoint(at: ghost) }
            ghost = nil
        case .move(_, _, _, let joints):
            let hasMoved = joints.contains { skeleton.bone($0.key.bone)?.position($0.key.end) != $0.value }
            if hasMoved { editor.endChange() } else { editor.cancelChange() }
        case .paint(_, _, let hasChanged):
            if hasChanged { editor.endChange() } else { editor.cancelChange() }
            ring = nil
        case .test:
            if testPose != nil { hasTested = true }
            releaseTest()
        }
        stroke = .none
        dragLabel = nil
    }

    func cancelStroke() {
        let cancelled = stroke
        stroke = .none
        dragLabel = nil
        switch cancelled {
        case .none: break
        case .place(let before, let selected):
            (chainStart, selection, ghost) = (before, selected, nil)
        case .move, .paint:
            editor.cancelChange()
            ring = nil
        case .test: releaseTest()
        }
    }

    func hover(_ touch: CanvasTouch?) {
        guard case .none = stroke else { return }
        ghost = nil
        ring = nil
        guard let touch else { return }
        switch tool {
        case .add:
            if skeleton.pickJoint(at: touch.location, camera: touch.camera, size: touch.size) == nil { ghost = place(for: touch) }
        case .paint:
            guard let hit = volume(touch), let brush = brush(at: hit.near, touch) else { return }
            let mesh = editor.project.layers[hit.layer].mesh
            showRing(hit, WeightBrush.Dab(hit, in: mesh, radius: brush.radius), brush, in: mesh)
        case .select, .test: break
        }
    }

    private func label(for offset: SIMD3<Float>) -> String {
        func pixels(_ distance: Float) -> String {
            let value = Double(distance) * Double(editor.project.pixelsPerUnit)
            return "\(value.formatted(.number.precision(.fractionLength(0...1)))) px"
        }
        let parts = (0..<3).filter { abs(offset[$0]) > 1e-5 }
        guard !parts.isEmpty else { return pixels(0) }
        return parts.map { "\(["X", "Y", "Z"][$0]) \(pixels(offset[$0]))" }.joined(separator: "  ")
    }

    // MARK: Menu

    func menu(_ touch: CanvasTouch) -> UIMenu? {
        if tool == .paint {
            // Holding a place lists the bones that move it.
            let bones = bones(under: touch)
            guard !bones.isEmpty else { return nil }
            return UIMenu(children: bones.map { bone in
                UIAction(title: bone.name, state: bone.id == selection?.bone ? .on : .off) { [weak self] _ in self?.select(bone.id) }
            })
        }
        guard let id = skeleton.pick(at: touch.location, camera: touch.camera, size: touch.size)?.bone else { return nil }
        select(id)
        var actions = [
            UIAction(title: String(localized: "Rename")) { [weak self] _ in self?.renaming = id },
            UIAction(title: String(localized: "Add Child")) { [weak self] _ in self?.extend(id) }
        ]
        if canMirror(id) { actions.append(UIAction(title: String(localized: "Mirror")) { [weak self] _ in self?.mirror(id) }) }
        actions.append(UIAction(title: String(localized: "Delete"), attributes: .destructive) { [weak self] _ in self?.delete(id) })
        return UIMenu(children: actions)
    }

    // MARK: Drawing helpers

    func decorate(_ frame: inout SceneFrame, size: CGSize) {
        frame.plane = WorkPlane()
        frame.plane.orientation = .floor
        frame.tileLength = editor.activeSheet.map(editor.project.tileLength) ?? 1
        frame.snapStep = snapStep
        frame.overlay.showsGrid = settings.showsGrid
        frame.edgeOpacity = settings.showsEdges ? 0.14 : 0
        if tool == .paint { frame.overlay.weightBone = selection?.bone }

        var bones = skeleton.bones
        if let testPose {
            let matrices = skeleton.skinMatrices { $0 == testPose.bone ? Pose(rotation: testPose.rotation) : .rest }
            frame.bones = matrices
            for index in bones.indices {
                bones[index].head = matrices[index].transform(point: bones[index].head)
                bones[index].tail = matrices[index].transform(point: bones[index].tail)
            }
        }
        draw(bones, into: &frame, size: size)
        if tool == .add { drawChain(into: &frame, size: size) }
        if tool == .paint { drawRing(into: &frame, size: size) }
        if let gizmo {
            var active: Gizmo.Handle?
            if case .move(let handle, _, _, _) = stroke { active = handle }
            gizmo.draw(into: &frame.overlay, camera: frame.camera, size: size, colors: frame.colors, active: active)
        }
    }

    private func draw(_ bones: [Bone], into frame: inout SceneFrame, size: CGSize) {
        let camera = frame.camera, accent = frame.colors.selection
        // Painting needs a clear view of the colors on the model.
        let strength: Float = tool == .paint ? 0.35 : 1
        let outline = BoneShape.outline
        func depth(_ bone: Bone) -> Float { dot((bone.head + bone.tail) / 2, camera.back) }
        for bone in bones.sorted(by: { depth($0) < depth($1) }) {
            let isSelected = bone.id == selection?.bone
            if let parent = bones.first(where: { $0.id == bone.parent }) {
                // Ties a bone that starts somewhere else to the closest end of its parent.
                let end = [parent.tail, parent.head].min { simd_distance($0, bone.head) < simd_distance($1, bone.head) }!
                if simd_distance(end, bone.head) > Skeleton.touchDistance {
                    frame.overlay.line(end, bone.head, frame.colors.label.opacity(0.35 * strength), width: 1.5, onTop: true)
                }
            }
            let color = isSelected ? accent.opacity(tool == .paint ? 0.75 : 1) : BoneShape.color.opacity(strength)
            BoneShape(head: bone.head, tail: bone.tail)
                .draw(into: &frame.overlay, camera: camera, size: size, color: color, outline: outline.opacity(isSelected ? 1 : strength))
        }
        var drawn: [SIMD3<Float>] = []
        for place in bones.flatMap({ [$0.head, $0.tail] }) where !drawn.contains(where: { simd_distance($0, place) < Skeleton.touchDistance }) {
            drawn.append(place)
            frame.overlay.point(place, .white.opacity(strength), size: 9, border: outline.opacity(strength), borderWidth: 1, onTop: true)
        }
    }

    /// Marks where the next bone begins, and shows it while its end is being placed.
    private func drawChain(into frame: inout SceneFrame, size: CGSize) {
        let accent = frame.colors.selection
        let start = position(of: chainStart)
        if let start, let ghost, simd_distance(start, ghost) > Skeleton.touchDistance {
            BoneShape(head: start, tail: ghost).draw(
                into: &frame.overlay, camera: frame.camera, size: size, color: accent.opacity(0.6), outline: SIMD4(0, 0, 0, 0.3))
        }
        if let ghost { frame.overlay.point(ghost, .white, size: 12, border: accent, borderWidth: 2.5, onTop: true) }
        if let start {
            frame.overlay.point(start, accent.opacity(0), size: 34, border: accent.opacity(0.9), borderWidth: 2.5, onTop: true)
            frame.overlay.point(start, accent, size: 15, border: .white, borderWidth: 2.5, onTop: true)
        }
    }

    private func drawRing(into frame: inout SceneFrame, size: CGSize) {
        var ring = ring
        if isSizingBrush {
            let camera = frame.camera
            let radius = Float(brushSize) * camera.unitsPerPoint(at: camera.target, in: size)
            ring = BrushRing(center: camera.target, normal: camera.back, radius: radius)
        }
        guard let ring else { return }
        let side = cross(ring.normal, abs(ring.normal.y) > 0.9 ? .forward : .up).normalizedOrZero, up = cross(ring.normal, side)
        let points = (0..<48).map { step in
            let angle = Float(step) / 48 * 2 * .pi
            return ring.center + (side * cos(angle) + up * sin(angle)) * ring.radius
        }
        frame.overlay.outline(points, SIMD4(0, 0, 0, 0.35), width: 4.5, onTop: true)
        frame.overlay.outline(points, .white, width: 2, onTop: true)
        for place in ring.reached { frame.overlay.point(place, .white, size: 7, border: SIMD4(0, 0, 0, 0.45), borderWidth: 1, onTop: true) }
    }
}
