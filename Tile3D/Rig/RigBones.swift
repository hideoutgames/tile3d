import SwiftUI
import simd

/// Joints on their way to another place.
struct JointMove {
    var handle: Gizmo.Handle
    var gizmo: Gizmo
    var start: Ray
    /// Where all joints were that move.
    var joints: [Joint: SIMD3<Float>]
    /// The joints on the other side of the body that mirror them.
    var twins: [Joint: Joint]
    var skeleton: Skeleton
}

/// Building and changing the skeleton.
extension RigController {
    /// Makes a change that can be undone, and lets the model follow the new bones.
    func change(_ name: StepName? = .bones, _ body: (inout Project) -> Void) {
        editor.change(name, body)
        knownBones = Set(skeleton.bones.map(\.id))
        // While a joint is dragged the model waits for the finger to lift.
        if case .move = stroke { return }
        updateWeights()
    }

    // MARK: Ready made skeletons

    /// Fits a ready made skeleton to the model. It takes the place of the one that is there.
    func fit(_ kind: SkeletonKind, facing: Facing? = nil) {
        takeFolder()
        let project = editor.project
        guard let fitted = Skeleton.fitted(kind, to: riggedMeshes, pixel: 1 / Float(project.pixelsPerUnit), facing: facing) else { return }
        chainStart = nil
        change(StepName("Add Skeleton", "figure.stand")) { $0.replaceSkeleton(with: fitted) }
        selection = nil
        hasNudged = false
        tool = .select
    }

    private var riggedMeshes: [Mesh] { editor.project.layers.filter { $0.isShown && $0.ignoresBones != true }.map(\.mesh) }

    /// Whether the skeleton has a front that can point the wrong way.
    var canTurn: Bool { [.person, .animal, .bird].contains(skeleton.kind) && skeleton.bones.contains { $0.role != nil } }

    /// Fits the same kind of skeleton again, facing the next side of the model.
    func turn() { fit(skeleton.kind, facing: skeleton.facing.next) }

    func removeSkeleton() {
        change(StepName("Remove Skeleton", "trash")) { $0.removeSkeleton() }
        selection = nil
        tool = .add
    }

    // MARK: Bones

    func delete(_ id: Int) {
        guard let bone = skeleton.bone(id) else { return }
        let twin = editsBothSides ? skeleton.counterpart(of: id) : nil
        change(StepName("Delete Bone", "trash")) { project in
            project.removeBone(id)
            if let twin { project.removeBone(twin) }
        }
        endChain()
        guard let parent = bone.parent else { return selection = nil }
        select(parent)
    }

    /// Adds a child at the end of a bone, ready to be moved.
    func extend(_ id: Int) {
        var child: Int?
        let mirrors = editsBothSides && !skeleton.isInMiddle(skeleton.bone(id)?.tail ?? .zero)
        change(.addBone) { project in
            child = project.skeleton.extend(id)
            if mirrors, let child { project.skeleton.mirror(child) }
        }
        guard let child else { return }
        select(child)
        selection?.part = .tail
    }

    /// Adds a child in any tool, and lets people move it.
    func addChild(to id: Int) {
        tool = .select
        extend(id)
    }

    /// Adds a bone that hangs from nothing in the middle of the view, ready to be moved.
    func addRoot() {
        takeFolder()
        let size = editor.project.bounds.map { ($0.max - $0.min).max() } ?? 1, step = max(snapStep, 1 / Float(editor.project.pixelsPerUnit))
        let length = max((size / 4 / step).rounded(), 2) * step
        var head = editor.settledCamera.target.snapped(to: step)
        // Close to the middle of the body, one bone for both sides is meant.
        let isShared = simd_distance(head, skeleton.centered(head)) < length
        if editsBothSides, isShared { head = skeleton.centered(head) }
        let mirrors = editsBothSides && !isShared
        var added: Int?
        tool = .select
        change(.addBone) { project in
            added = project.skeleton.add(parent: nil, head: head, tail: head + .up * length)
            if mirrors, let added { project.skeleton.mirror(added) }
        }
        if let added { select(added) }
    }

    func canMirror(_ id: Int) -> Bool { skeleton.canMirror(id) }

    func mirror(_ id: Int) {
        var twin: Int?
        change(.addBone) { twin = $0.skeleton.mirror(id) }
        if let twin { select(twin) }
    }

    func rename(_ id: Int, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != skeleton.bone(id)?.name else { return }
        editor.change(.rename) { project in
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
        if skeleton.bone(id)?.parent != parent { hang(id, from: parent) }
    }

    /// Hangs a bone somewhere else in the tree. With the mirror on, the one on the other side goes along.
    func hang(_ id: Int, from parent: Int?, above sibling: Int? = nil) {
        guard let bone = skeleton.bone(id) else { return }
        var next = skeleton
        next.hang(id, from: parent, above: sibling)
        if editsBothSides, bone.parent != parent, let twin = skeleton.counterpart(of: id) {
            next.hang(twin, from: parent.map { skeleton.counterpart(of: $0) ?? $0 })
        }
        if next != skeleton { change { $0.skeleton = next } }
    }

    // MARK: Building a chain

    /// Lets the next tap start somewhere else.
    func endChain() {
        chainStart = nil
        trail = []
        if tool == .add { selection = nil }
    }

    func continueChain(from id: Int) {
        selection = BoneSelection(bone: id)
        chainStart = .joint(Joint(bone: id, end: .tail))
    }

    func position(of start: ChainStart?) -> SIMD3<Float>? {
        switch start {
        case .joint(let joint): skeleton.bone(joint.bone)?.position(joint.end)
        case .place(let place): place
        case nil: nil
        }
    }

    func placeJoint(_ touch: CanvasTouch) {
        if let joint = skeleton.pickJoint(at: touch.location, camera: touch.camera, size: touch.size) {
            if chainStart == .joint(joint) { return endChain() }
            trail = []
            chainStart = .joint(joint)
            selection = BoneSelection(bone: joint.bone)
        } else if let place = place(for: touch) {
            addJoint(at: place)
        }
    }

    func beginPlacing(_ touch: CanvasTouch) {
        stroke = .place(before: chainStart, selected: selection)
        if let joint = skeleton.pickJoint(at: touch.location, camera: touch.camera, size: touch.size) {
            chainStart = .joint(joint)
            selection = BoneSelection(bone: joint.bone)
        } else if chainStart == nil, let place = place(for: touch) {
            chainStart = .place(place)
        }
    }

    func addJoint(at position: SIMD3<Float>) {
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
        let mirrors = editsBothSides
        // The first bone decides how the body stands and where its middle is.
        let shape = skeleton.isEmpty ? ModelShape(riggedMeshes, facing: .along(riggedMeshes)) : nil
        change(.addBone) { project in
            if let shape { (project.skeleton.facing, project.skeleton.center) = (shape.facing, shape.center) }
            added = project.skeleton.add(parent: parent, head: head, tail: position)
            if mirrors, let added { project.skeleton.mirror(added) }
        }
        trail.append(start)
        if let added { continueChain(from: added) }
    }

    /// The place for a joint under a finger: in the middle of the model there, or beside it at the depth of the chain.
    func place(for touch: CanvasTouch) -> SIMD3<Float>? {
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

    // MARK: Moving joints

    var gizmo: Gizmo? {
        guard tool == .select, CanvasSettings.shared.showsBones, let selection, let bone = selectedBone else { return nil }
        let center = switch selection.part {
        case .whole: (bone.head + bone.tail) / 2
        case .head: bone.head
        case .tail: bone.tail
        }
        return Gizmo(mode: .move, center: center, showsPlanes: false)
    }

    /// The end of the selected bone under a finger, which can be dragged right away.
    private func selectedJoint(at touch: CanvasTouch) -> BonePart? {
        guard CanvasSettings.shared.showsBones, let bone = selectedBone else { return nil }
        return [BonePart.tail, .head].first { part in
            guard let place = touch.camera.project(part == .tail ? bone.tail : bone.head, in: touch.size) else { return false }
            return hypot(place.x - touch.location.x, place.y - touch.location.y) < 22
        }
    }

    /// Any joint can be dragged without selecting it first. Between joints a drag still turns the view.
    func canMoveJoint(_ touch: CanvasTouch) -> Bool {
        guard CanvasSettings.shared.showsBones else { return false }
        return gizmo?.handle(at: touch.location, camera: touch.camera, size: touch.size) != nil || selectedJoint(at: touch) != nil
            || skeleton.pickJoint(at: touch.location, camera: touch.camera, size: touch.size) != nil
    }

    func beginMove(_ touch: CanvasTouch) {
        var handle = gizmo?.handle(at: touch.location, camera: touch.camera, size: touch.size)
        if handle == nil || handle == .center && selection?.part == .whole {
            if let part = selectedJoint(at: touch) {
                selection?.part = part
                handle = .center
            } else if handle == nil, let joint = skeleton.pickJoint(at: touch.location, camera: touch.camera, size: touch.size) {
                selection = BoneSelection(bone: joint.bone, part: joint.end == .head ? .head : .tail)
                handle = .center
            } else if handle == nil, let picked = pick(touch) {
                selection = picked
                handle = .center
            }
        }
        guard let handle, let gizmo, let selection else { return }
        let skeleton = skeleton
        var joints: [Joint: SIMD3<Float>] = [:]
        for end in selection.part.ends {
            for joint in skeleton.joints(touching: Joint(bone: selection.bone, end: end)) {
                joints[joint] = skeleton.bone(joint.bone)?.position(joint.end)
            }
        }
        var twins: [Joint: Joint] = [:]
        if editsBothSides {
            for joint in joints.keys { if let twin = skeleton.twin(of: joint), joints[twin] == nil { twins[joint] = twin } }
        }
        editor.beginChange(StepName("Move Bone", "arrow.up.and.down.and.arrow.left.and.right"))
        stroke = .move(JointMove(handle: handle, gizmo: gizmo, start: touch.ray, joints: joints, twins: twins, skeleton: skeleton))
    }

    func continueMove(_ move: JointMove, _ touch: CanvasTouch) {
        let step = snapStep
        var offset = move.gizmo.change(move.handle, from: move.start, to: touch.ray, camera: touch.camera, step: step).translation
        // A spine that belongs to both sides stays between them.
        let isCentered = editsBothSides && move.joints.values.allSatisfy(move.skeleton.isInMiddle)
        if isCentered { offset = offset.across(move.skeleton.facing.side) }
        let isSingle = selection?.part != .whole
        var places = move.joints.mapValues { position in
            var next = position + offset
            // A single joint lands on the grid, but only along the directions it moves in.
            for axis in 0..<3 where isSingle && step > 0 && offset[axis] != 0 { next[axis] = (next[axis] / step).rounded() * step }
            return isCentered ? move.skeleton.centered(next) : next
        }
        let middle = move.skeleton.middle
        for (joint, twin) in move.twins { places[twin] = move.skeleton.mirrored(places[joint]!, middle: middle) }
        change { $0.skeleton.place(places) }
        dragLabel = label(for: offset)
    }

    func endMove(_ move: JointMove) {
        guard skeleton != move.skeleton else { return editor.cancelChange() }
        hasNudged = true
        editor.endChange()
        updateWeights()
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
}

nonisolated extension Project {
    /// Puts another skeleton in place. Clips keep moving bones that have the same names in both.
    mutating func replaceSkeleton(with next: Skeleton) {
        let old = skeleton
        var next = next
        next.weightStyle = skeleton.weightStyle ?? .rigid
        skeleton = next
        for index in layers.indices { layers[index].mesh.removeWeights() }
        for index in clips.indices {
            clips[index].tracks = clips[index].tracks.compactMap { track in
                guard case .bone(let id) = track.target else { return track }
                guard let name = old.bone(id)?.name, let bone = next.bones.first(where: { $0.name == name }) else { return nil }
                return track.following(.bone(bone.id))
            }
        }
    }

    mutating func removeSkeleton() {
        skeleton = Skeleton()
        for index in layers.indices { layers[index].mesh.removeWeights() }
        for index in clips.indices {
            clips[index].tracks.removeAll { if case .bone = $0.target { true } else { false } }
        }
    }
}
