import SwiftUI
import simd

/// Taking hold of the model and pulling it into a pose.
extension AnimationController {
    /// Something round on the canvas that a finger can pull.
    struct Handle {
        enum Kind: Equatable {
            /// The end of a limb takes the whole limb along.
            case end(bone: Int)
            /// A knee or an elbow. The bone is the one above it.
            case joint(bone: Int)
            /// The whole body, over feet that stay where they are.
            case body(bone: Int)
        }

        var kind: Kind
        var place: SIMD3<Float>

        var bone: Int {
            switch kind {
            case .end(let bone), .joint(let bone), .body(let bone): bone
            }
        }
    }

    /// A limb end that stays where it is.
    struct Anchor {
        var bone: Int
        var place: SIMD3<Float>
        var turn: simd_quatf
    }

    /// What the model looked like when a drag began.
    struct PoseStart {
        var ray: Ray
        var poses: [Int: Pose]
        var anchors: [Anchor]
    }

    enum Stroke {
        case none
        case gizmo(Gizmo.Handle, Gizmo, target: TrackTarget, space: PoseSpace, pose: Pose, PoseStart)
        case pivot(Gizmo.Handle, Gizmo, start: Ray, layer: UUID, space: PoseSpace, pose: Pose)
        case handle(Handle, PoseStart)
        /// A selected layer that turns with the finger.
        case layer(UUID, place: SIMD3<Float>, space: PoseSpace, pose: Pose, start: Ray)
    }

    private enum Grab {
        case handle(Handle)
        case gizmo(Gizmo.Handle, Gizmo)
        case layer(UUID, SIMD3<Float>)
    }

    // MARK: Places in the model

    func matrices(_ pose: (TrackTarget) -> Pose) -> [Int: simd_float4x4] {
        let skeleton = editor.project.skeleton
        return Dictionary(uniqueKeysWithValues: zip(skeleton.bones.map(\.id), skeleton.skinMatrices { pose(.bone($0)) }))
    }

    private func space(of target: TrackTarget) -> PoseSpace? {
        let project = editor.project, pose = currentPose
        switch target {
        case .bone(let id):
            guard let bone = project.skeleton.bone(id) else { return nil }
            return PoseSpace(parent: bone.parent.flatMap { matrices(pose)[$0] } ?? .identity, pivot: bone.head)
        case .layer(let id):
            guard let index = project.layerIndex(id) else { return nil }
            let layer = project.layers[index], parent = layer.parent.flatMap { project.layerMatrices { pose(.layer($0)) }[$0] }
            let carrier = carrier(of: layer).flatMap { matrices(pose)[$0.bone] } ?? .identity
            return PoseSpace(parent: parent ?? .identity, pivot: carrier.transform(point: layer.pivotPoint), carrier: carrier)
        }
    }

    /// The bone that moves most of a layer, and whether it moves all of it. Nil for layers that do not follow bones.
    func carrier(of layer: ModelLayer) -> (bone: Int, isAlone: Bool)? {
        guard editor.project.hasRig, layer.ignoresBones != true else { return nil }
        if let known = knownCarriers[layer.id], known.revision == layer.mesh.revision { return known.carrier }
        var shares: [Int32: Float] = [:]
        for vertex in RigidParts.mesh(of: layer).vertices {
            for slot in 0..<4 where vertex.weights[slot] > 0 { shares[vertex.bones[slot], default: 0] += vertex.weights[slot] }
        }
        let carrier = shares.max { ($0.value, $1.key) < ($1.value, $0.key) }.map { (bone: Int($0.key), isAlone: shares.count == 1) }
        knownCarriers[layer.id] = (layer.mesh.revision, carrier)
        return carrier
    }

    var gizmo: Gizmo? {
        guard !isPlaying, let selection, let space = space(of: selection) else { return nil }
        let pose = space.held(currentPose(selection)), mode = tool.gizmoMode
        var gizmo = Gizmo(mode: mode, center: space.center(pose))
        if mode == .rotate, case .bone(let id) = selection, let bone = editor.project.skeleton.bone(id) {
            // One ring runs around the bone, so that twisting and swinging it are different rings.
            let turn = space.parent.turn * pose.rotation
            gizmo.axes = editor.project.skeleton.turningAxes(of: bone).map(turn.act)
        } else if mode != .move {
            gizmo.axes = space.axes(pose)
        }
        return gizmo
    }

    /// Everything that can be pulled, the most important first.
    func handles(_ matrices: [Int: simd_float4x4]) -> [Handle] {
        let skeleton = editor.project.skeleton
        func place(_ bone: Bone, _ point: SIMD3<Float>) -> SIMD3<Float> { (matrices[bone.id] ?? .identity).transform(point: point) }
        var result: [Handle] = []
        for bone in skeleton.bones {
            let children = skeleton.children(of: bone.id)
            if let next = skeleton.next(after: bone) {
                if skeleton.isInLimb(bone.id) { result.append(Handle(kind: .joint(bone: bone.id), place: place(next, next.head))) }
            } else if children.count < 2 || selection == .bone(bone.id) {
                result.append(Handle(kind: .end(bone: bone.id), place: place(bone, bone.tail)))
            }
        }
        if let root = skeleton.root { result.append(Handle(kind: .body(bone: root.id), place: place(root, root.head))) }
        return result
    }

    // MARK: Picking

    private func grab(_ touch: CanvasTouch) -> Grab? {
        guard !isPlaying else { return nil }
        let nearest = nearestHandle(touch)
        if let (handle, gap) = nearest, gap < 15 { return .handle(handle) }
        if let gizmo, let handle = gizmo.handle(at: touch.location, camera: touch.camera, size: touch.size) { return .gizmo(handle, gizmo) }
        if let (handle, gap) = nearest, gap < 26 { return .handle(handle) }
        // A layer that is selected already turns along with the finger.
        if tool == .rotate, case .layer(let id) = selection, let hit = hit(touch), hit.layer == id { return .layer(id, hit.place) }
        return nil
    }

    /// The handle that a finger means. Where several are close to each other, one that is behind the model has to be a lot closer.
    func nearestHandle(_ touch: CanvasTouch) -> (handle: Handle, gap: CGFloat)? {
        guard CanvasSettings.shared.showsBones else { return nil }
        let near = handles(matrices(currentPose)).compactMap { handle -> (handle: Handle, gap: CGFloat)? in
            guard let point = touch.camera.project(handle.place, in: touch.size) else { return nil }
            let gap = hypot(point.x - touch.location.x, point.y - touch.location.y)
            return gap < 26 ? (handle, gap) : nil
        }
        guard near.count > 1 else { return near.first }
        let behind = Set(near.map(\.handle.bone).filter { bone in
            let place = near.first { $0.handle.bone == bone }!.handle.place
            guard let point = touch.camera.project(place, in: touch.size), let hit = hit(CanvasTouch(location: point, size: touch.size, camera: touch.camera)) else { return false }
            return simd_distance(hit.place, touch.camera.position) < simd_distance(place, touch.camera.position) - room(around: bone)
        })
        return near.min { $0.gap + (behind.contains($0.handle.bone) ? 12 : 0) < $1.gap + (behind.contains($1.handle.bone) ? 12 : 0) }
    }

    /// The front of the posed model under a finger.
    private func hit(_ touch: CanvasTouch) -> (layer: UUID, bone: Int?, place: SIMD3<Float>)? {
        let pose = currentPose, matrices = matrices(pose), places = editor.project.layerMatrices { pose(.layer($0)) }
        let named = Dictionary(uniqueKeysWithValues: matrices.map { (Int32($0.key), $0.value) })
        var best: (layer: UUID, bone: Int?, distance: Float)?
        for layer in editor.project.layers where layer.isShown {
            let mesh = editor.project.hasRig ? RigidParts.mesh(of: layer) : layer.mesh
            let posed = mesh.posed(named, layer: places[layer.id] ?? .identity)
            guard let hit = posed.hit(touch.ray), hit.distance < best?.distance ?? .infinity else { continue }
            let bone = posed.strongestBone(at: touch.ray.point(at: hit.distance), on: hit.face)
            best = (layer.id, bone.flatMap { matrices[$0] == nil ? nil : $0 }, hit.distance)
        }
        return best.map { ($0.layer, $0.bone, touch.ray.point(at: $0.distance)) }
    }

    private enum Find {
        case part(TrackTarget)
        case object(UUID)
    }

    /// A bone right under the finger, else whatever is in front there, else a bone nearby.
    private func find(_ touch: CanvasTouch) -> Find? {
        let bone = nearestBone(touch, matrices(currentPose))
        if let bone, bone.gap < 9 { return .part(.bone(bone.id)) }
        let hit = hit(touch), reach = hit.map { simd_distance($0.place, touch.ray.origin) } ?? .infinity
        if let other = otherObject(touch.ray), other.distance < reach { return .object(other.id) }
        if let hit { return .part(hit.bone.map { .bone($0) } ?? .layer(hit.layer)) }
        return bone.flatMap { $0.gap < 24 ? .part(.bone($0.id)) : nil }
    }

    /// The closest of the other objects that a ray hits, each in the pose that it has now.
    private func otherObject(_ ray: Ray) -> (id: UUID, distance: Float)? {
        let project = editor.project, poses = otherPoses
        var best: (id: UUID, distance: Float)?
        for object in project.objects where object.isVisible && object.id != project.activeObjectID {
            let pose = poses[object.id] ?? { _ in .rest }
            let matrices = Dictionary(uniqueKeysWithValues: zip(object.skeleton.bones.map { Int32($0.id) }, object.skeleton.skinMatrices { pose(.bone($0)) }))
            let places = project.focusing(on: object.id).layerMatrices { pose(.layer($0)) }
            for layer in object.layers where layer.isShown {
                let mesh = object.hasRig ? RigidParts.mesh(of: layer) : layer.mesh
                if let hit = mesh.posed(matrices, layer: places[layer.id] ?? .identity).hit(ray), hit.distance < best?.distance ?? .infinity {
                    best = (object.id, hit.distance)
                }
            }
        }
        return best
    }

    private func nearestBone(_ touch: CanvasTouch, _ matrices: [Int: simd_float4x4]) -> (id: Int, gap: CGFloat)? {
        guard CanvasSettings.shared.showsBones else { return nil }
        return editor.project.skeleton.bones.compactMap { bone -> (id: Int, gap: CGFloat)? in
            guard let matrix = matrices[bone.id],
                  let a = touch.camera.project(matrix.transform(point: bone.head), in: touch.size),
                  let b = touch.camera.project(matrix.transform(point: bone.tail), in: touch.size) else { return nil }
            let along = CGPoint(x: b.x - a.x, y: b.y - a.y), point = touch.location
            let length = max(along.x * along.x + along.y * along.y, 0.001)
            let t = min(max(((point.x - a.x) * along.x + (point.y - a.y) * along.y) / length, 0), 1)
            return (bone.id, hypot(a.x + along.x * t - point.x, a.y + along.y * t - point.y))
        }.min { $0.gap < $1.gap }
    }

    // MARK: Touches

    /// Keys for a folder are for everything in it. Returns whether that has just become one thing.
    @discardableResult
    func takeFolder(_ touch: CanvasTouch? = nil) -> Bool {
        guard let folder = editor.heldFolder else { return false }
        if let touch {
            let hit: UUID? = switch find(touch) {
            case .part: editor.project.activeObjectID
            case .object(let id): id
            case nil: nil
            }
            guard let hit, editor.project.objects(inFolder: folder).contains(hit) else { return false }
        }
        return editor.bindHeldFolder(.animation)
    }

    func tap(_ touch: CanvasTouch) {
        takeFolder(touch)
        // A tap means the part, unless it lands right on a handle.
        let nearest = nearestHandle(touch)
        selectedKeys = []
        if let nearest, nearest.gap < 13 { return select(.bone(nearest.handle.bone)) }
        switch find(touch) {
        case .part(let target): select(target)
        case .object(let id): editor.continueWith(id)
        case nil: select(nil)
        }
    }

    func canGrab(_ touch: CanvasTouch) -> Bool { grab(touch) != nil }

    func beginStroke(_ touch: CanvasTouch) {
        guard let grab = grab(touch) else { return }
        let pose = currentPose, skeleton = editor.project.skeleton
        let poses = Dictionary(uniqueKeysWithValues: skeleton.bones.map { ($0.id, pose(.bone($0.id))) })
        switch grab {
        case .handle(let handle):
            select(.bone(handle.bone))
            stroke = .handle(handle, PoseStart(ray: touch.ray, poses: poses, anchors: anchors(below: handle.bone, handle.kind)))
        case .gizmo(let handle, let gizmo):
            guard let selection, let space = space(of: selection) else { return }
            if tool == .pivot, case .layer(let id) = selection {
                stroke = .pivot(handle, gizmo, start: touch.ray, layer: id, space: space, pose: pose(selection))
            } else {
                var held: [Anchor] = []
                if case .bone(let id) = selection { held = anchors(below: id, .body(bone: id)) }
                stroke = .gizmo(handle, gizmo, target: selection, space: space, pose: space.held(pose(selection)), PoseStart(ray: touch.ray, poses: poses, anchors: held))
            }
        case .layer(let id, let place):
            guard let space = space(of: .layer(id)) else { return }
            stroke = .layer(id, place: place, space: space, pose: space.held(pose(.layer(id))), start: touch.ray)
        }
        looseBeforeStroke = loose
        // Without automatic keys a new pose stays out of the project until it gets one.
        if isAutoKeyOn || tool == .pivot { editor.beginChange(tool == .pivot ? StepName("Move Pivot", "scope") : .pose) }
    }

    /// The pinned ends of limbs that would move along with a bone.
    private func anchors(below bone: Int, _ kind: Handle.Kind) -> [Anchor] {
        guard case .body = kind else { return [] }
        let skeleton = editor.project.skeleton, matrices = matrices(currentPose), moving = Set(skeleton.descendants(of: bone))
        return pins.compactMap { end in
            // The first bone of the limb has to hang from what moves, or else its foot is on its own.
            guard let first = skeleton.limb(endingAt: end).first, moving.contains(first.id), let last = skeleton.bone(end), let matrix = matrices[end] else { return nil }
            return Anchor(bone: end, place: matrix.transform(point: last.tail), turn: matrix.turn)
        }
    }

    /// Brings pinned limbs back to where they were after the body has moved.
    private func holding(_ start: PoseStart, _ changes: [Int: Pose]) -> [TrackTarget: Pose] {
        var poses = start.poses.merging(changes) { $1 }, result = changes
        for anchor in start.anchors {
            let limb = editor.project.skeleton.reach(anchor.bone, to: anchor.place, turn: anchor.turn) { poses[$0] ?? .rest }
            poses.merge(limb) { $1 }
            result.merge(limb) { $1 }
        }
        return Dictionary(uniqueKeysWithValues: result.map { (.bone($0.key), $0.value) })
    }

    func moveStroke(_ touch: CanvasTouch) {
        switch stroke {
        case .none: break
        case .gizmo(let handle, let gizmo, let target, let space, let pose, let start):
            let change = change(handle, gizmo, from: start.ray, touch)
            let next = switch gizmo.mode {
            case .move: space.moved(pose, by: change.translation)
            case .rotate: space.turned(pose, by: simd_quatf(angle: change.angle, axis: change.axis))
            case .scale: space.scaled(pose, by: change.scale)
            }
            if case .bone(let id) = target { write(holding(start, [id: next])) } else { write([target: space.stored(next)]) }
            dragLabel = label(for: change, mode: gizmo.mode)
        case .pivot(let handle, let gizmo, let start, let layer, let space, let pose):
            let change = change(handle, gizmo, from: start, touch)
            let offset = space.parent.inverse.transform(direction: change.translation)
            movePivot(of: layer, by: space.carrier.inverse.transform(direction: pose.rotation.inverse.act(offset) / pose.scale), pose)
            dragLabel = label(for: change, mode: .move)
        case .handle(let handle, let start):
            guard let offset = offset(from: start.ray, to: touch, at: handle.place) else { return }
            pull(handle, by: offset, start)
        case .layer(let id, let place, let space, let pose, let start):
            guard let offset = offset(from: start, to: touch, at: place) else { return }
            let center = space.center(pose)
            write([.layer(id): space.stored(space.turned(pose, by: simd_quatf(turning: place - center, to: place + offset - center)))])
        }
    }

    private func pull(_ handle: Handle, by offset: SIMD3<Float>, _ start: PoseStart) {
        let skeleton = editor.project.skeleton, pose: (Int) -> Pose = { start.poses[$0] ?? .rest }
        switch handle.kind {
        case .end(let bone): write(holding(start, skeleton.reach(bone, to: handle.place + offset, from: pose)))
        case .joint(let bone): write(holding(start, skeleton.bend(bone, to: handle.place + offset, from: pose)))
        case .body(let bone):
            guard let root = skeleton.bone(bone) else { return }
            write(holding(start, [bone: PoseSpace(pivot: root.head).moved(pose(bone), by: offset)]))
        }
    }

    /// How far a finger has moved something, in the plane that faces the viewer.
    private func offset(from start: Ray, to touch: CanvasTouch, at place: SIMD3<Float>) -> SIMD3<Float>? {
        let normal = touch.camera.back
        guard let a = start.distance(toPlaneAt: place, normal: normal), let b = touch.ray.distance(toPlaneAt: place, normal: normal) else { return nil }
        return touch.ray.point(at: b) - start.point(at: a)
    }

    func endStroke() {
        if case .none = stroke { return }
        stroke = .none
        dragLabel = nil
        editor.endChange()
    }

    func cancelStroke() {
        if case .none = stroke { return }
        stroke = .none
        dragLabel = nil
        loose = looseBeforeStroke
        editor.cancelChange()
    }

    private func change(_ handle: Gizmo.Handle, _ gizmo: Gizmo, from start: Ray, _ touch: CanvasTouch) -> Gizmo.Change {
        let snap = CanvasSettings.shared.snapPixels
        let step = gizmo.mode == .move ? Float(snap) / Float(editor.project.pixelsPerUnit) : 0
        var change = gizmo.change(handle, from: start, to: touch.ray, camera: touch.camera, step: step)
        // Poses need finer turns than building does.
        if snap > 0 { change.angle = (change.angle / Self.angleStep).rounded() * Self.angleStep }
        return change
    }

    private static let angleStep: Float = .pi / 36

    /// Moves a pivot and adjusts every key, so that nothing jumps.
    private func movePivot(of id: UUID, by offset: SIMD3<Float>, _ pose: Pose) {
        guard let index = editor.project.layerIndex(id) else { return }
        let before = editor.projectBeforeChange
        let layer = before.layers[index], pivot = layer.pivotPoint + offset
        if loose[.layer(id)] != nil { loose[.layer(id)] = layer.pose(pose, afterMovingPivotTo: pivot) }
        editor.change { project in
            project.layers[index].pivot = pivot
            for clip in before.clips.indices {
                project.clips[clip] = before.clips[clip]
                project.clips[clip].updateTrack(.layer(id)) { track in
                    for var key in track.keys {
                        key.pose = layer.pose(key.pose, afterMovingPivotTo: pivot)
                        track.setKey(key)
                    }
                }
            }
        }
    }

    private func label(for change: Gizmo.Change, mode: Gizmo.Mode) -> String {
        switch mode {
        case .move:
            let pixels = Double(simd_length(change.translation)) * Double(editor.project.pixelsPerUnit)
            return "\(pixels.formatted(.number.precision(.fractionLength(0...1)))) px"
        case .rotate:
            return Measurement(value: Double(change.angle * 180 / .pi), unit: UnitAngle.degrees)
                .formatted(.measurement(width: .narrow, numberFormatStyle: .number.precision(.fractionLength(0))))
        case .scale:
            let value = (0..<3).map { change.scale[$0] }.max { abs($0 - 1) < abs($1 - 1) } ?? 1
            return Double(value).formatted(.percent.precision(.fractionLength(0)))
        }
    }

    func menu(_ touch: CanvasTouch) -> UIMenu? {
        guard case .part(let target) = find(touch) else { return nil }
        select(target)
        var actions = [
            UIAction(title: String(localized: "Add Key"), image: UIImage(systemName: "plus.diamond")) { [weak self] _ in self?.addKey() },
            UIAction(title: String(localized: "Reset"), image: UIImage(systemName: "arrow.counterclockwise")) { [weak self] _ in self?.resetSelection() }
        ]
        if canPin {
            let title = isPinned ? String(localized: "Unpin") : String(localized: "Pin")
            actions.append(UIAction(title: title, image: UIImage(systemName: isPinned ? "pin.slash" : "pin")) { [weak self] _ in self?.togglePin() })
        }
        if canMirrorSelection {
            actions.append(UIAction(title: String(localized: "Mirror to Other Side"), image: UIImage(systemName: "arrow.left.arrow.right")) { [weak self] _ in self?.mirrorSelection() })
        }
        return UIMenu(children: actions)
    }
}

nonisolated extension Skeleton {
    /// The bone that carries the whole body, unless there is only this one.
    var root: Bone? { bones.first { $0.parent == nil } }

    /// Whether a bone is part of a limb that bends below it.
    func isInLimb(_ id: Int) -> Bool {
        guard let last = descendants(of: id).last ?? bone(id)?.id else { return false }
        return children(of: last).isEmpty && limb(endingAt: last).contains { $0.id == id }
    }

    /// Directions at rest for the rings that turn a bone: across it, along it, and across both.
    func turningAxes(of bone: Bone) -> [SIMD3<Float>] {
        let along = (bone.tail - bone.head).normalizedOrZero
        guard along != .zero else { return [.right, .up, .forward] }
        let side = facing.side.across(along).normalizedOrZero
        let first = simd_length(facing.side.across(along)) > 0.2 ? side : facing.forward.across(along).normalizedOrZero
        // Bones that point down keep their ring in the usual direction.
        let axis = dot(along, facing.up) < 0 ? -along : along
        return [first, axis, cross(first, axis)]
    }
}
