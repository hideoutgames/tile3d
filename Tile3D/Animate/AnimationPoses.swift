import SwiftUI
import simd

/// Reading, writing and passing on poses.
extension AnimationController {
    /// Reads the pose of any part at the playhead.
    var currentPose: (TrackTarget) -> Pose {
        let clip = clip, loose = loose, time = isPlaying && isStepped ? time.rounded(.down) : time
        return { loose[$0] ?? clip?.pose(of: $0, at: time) ?? .rest }
    }

    /// Poses that will be lost when the playhead moves.
    var hasLoosePose: Bool { !loose.isEmpty }

    func write(_ poses: [TrackTarget: Pose]) {
        if isAutoKeyOn { key(poses) } else { loose.merge(poses) { $1 } }
    }

    private func key(_ poses: [TrackTarget: Pose]) {
        guard !poses.isEmpty else { return }
        let frame = frame
        let isNew = poses.keys.contains { clip?.track($0)?.key(at: frame) == nil }
        changeClip(.pose) { clip in
            for (target, pose) in poses { clip.setPose(pose, of: target, at: frame) }
        }
        for target in poses.keys { loose[target] = nil }
        if isNew { newestKeys = (frame, newestKeys.count + 1) }
    }

    /// Leaves out parts that rest and always have, so that they get no needless keys.
    func writeChanged(_ poses: [TrackTarget: Pose]) {
        write(poses.filter { !$0.value.matches(.rest) || clip?.track($0.key) != nil || loose[$0.key] != nil })
    }

    /// Everything that belongs to a pose: all bones, or all layers of a model without a rig.
    var wholePose: [TrackTarget: Pose] {
        let pose = currentPose
        let targets = editor.project.animatedParts.map(\.target).filter { target in
            guard case .layer = target, editor.project.hasRig else { return true }
            return clip?.track(target) != nil || loose[target] != nil
        }
        return Dictionary(uniqueKeysWithValues: targets.map { ($0, pose($0)) })
    }

    /// Keys what has changed, else the selected part, else everything.
    func addKey() {
        pause()
        if !loose.isEmpty {
            key(loose)
        } else if let selection {
            key([selection: currentPose(selection)])
        } else {
            keyWholePose()
        }
    }

    func keyWholePose() {
        pause()
        key(wholePose)
    }

    /// Keeps the pose of the keys before the playhead until here.
    func holdPose() {
        pause()
        let frame = frame
        guard shownClip.keyFrame(before: Double(frame)) != nil else { return }
        changeClip(StepName("Hold Pose", "pause")) { $0.holdPose(until: frame) }
        newestKeys = (frame, newestKeys.count + 1)
    }

    var canHoldPose: Bool { shownClip.keyFrame(before: time) != nil }

    // MARK: Copying

    /// A pose with what it takes to fit it to another object that is built alike.
    struct CopiedPose {
        var object: UUID
        var skeleton: Skeleton
        var poses: [TrackTarget: Pose]
        var names: [TrackTarget: String]
    }

    var canPastePose: Bool { copiedPose != nil }

    func copyPose() {
        let project = editor.project
        copiedPose = CopiedPose(
            object: project.activeObjectID, skeleton: project.skeleton, poses: wholePose,
            names: Dictionary(project.animatedParts.map { ($0.target, $0.name) }) { first, _ in first })
    }

    func pastePose(isMirrored: Bool = false) {
        guard let copiedPose else { return }
        pause()
        let project = editor.project, parts = project.animatedParts
        var pose = copiedPose.poses
        if copiedPose.object != project.activeObjectID {
            // Another object may stand differently and have another size.
            let old = copiedPose.skeleton, new = project.skeleton
            let turn = simd_float3x3(new.facing.turn * old.facing.turn.inverse), size = old.size > 0 && new.size > 0 ? new.size / old.size : 1
            let places = Dictionary(parts.map { ($0.name, $0.target) }) { first, _ in first }
            pose = Dictionary(pose.compactMap { target, pose in
                guard let place = copiedPose.names[target].flatMap({ places[$0] }) else { return nil }
                var pose = pose.turned(by: turn)
                pose.translation *= size
                return (place, pose)
            }) { first, _ in first }
        }
        let known = Set(parts.map(\.target))
        pose = pose.filter { known.contains($0.key) }
        writeChanged(isMirrored ? project.mirrored(pose) : pose)
    }

    func mirrorPose() {
        pause()
        writeChanged(editor.project.mirrored(wholePose))
    }

    func resetPose() {
        pause()
        writeChanged(wholePose.mapValues { _ in .rest })
    }

    func resetSelection() {
        guard let selection else { return }
        pause()
        writeChanged([selection: .rest])
    }

    /// The whole arm or leg around the selected part, with the same parts on the other side.
    private var mirrorableSelection: [(from: TrackTarget, to: TrackTarget)] {
        let project = editor.project
        // A part in the middle has no other side, even though its limbs have one.
        guard let selection, project.counterpart(of: selection) != nil else { return [] }
        var targets = [selection]
        if case .bone(var top) = selection {
            while let parent = project.skeleton.bone(top)?.parent, project.counterpart(of: .bone(parent)) != nil { top = parent }
            targets = ([top] + project.skeleton.descendants(of: top)).map { .bone($0) }
        }
        return targets.compactMap { target in project.counterpart(of: target).map { (target, $0) } }
    }

    var canMirrorSelection: Bool { !mirrorableSelection.isEmpty }

    /// Poses the other arm or leg like the selected one.
    func mirrorSelection() {
        pause()
        let pose = currentPose, side = editor.project.skeleton.facing.side
        writeChanged(Dictionary(mirrorableSelection.map { ($0.to, pose($0.from).mirrored(across: side)) }) { first, _ in first })
    }

    // MARK: Pins

    /// The last bones of all limbs that stay in place while the body moves.
    var pins: Set<Int> { chosenPins[editor.project.activeObjectID] ?? editor.project.skeleton.feet }

    /// The end of the limb that the selected bone belongs to, if it can be pinned.
    private var pinnableLimb: Int? {
        guard case .bone(let id) = selection else { return nil }
        let skeleton = editor.project.skeleton
        let end = [id] + skeleton.descendants(of: id)
        guard let last = end.last, skeleton.children(of: last).isEmpty, skeleton.limb(endingAt: last).contains(where: { $0.id == id }) else { return nil }
        return skeleton.limb(endingAt: last).count > 1 ? last : nil
    }

    var canPin: Bool { pinnableLimb != nil }
    var isPinned: Bool { pinnableLimb.map(pins.contains) ?? false }

    func togglePin() {
        guard let limb = pinnableLimb else { return }
        chosenPins[editor.project.activeObjectID] = pins.symmetricDifference([limb])
    }
}

nonisolated extension Skeleton {
    /// The distance between its outermost joints, from corner to corner.
    var size: Float { ModelShape.Box(bones.flatMap { [$0.head, $0.tail] }).map { simd_length($0.size) } ?? 0 }

    /// The last bones of legs that can bend.
    var feet: Set<Int> {
        let skeleton = withRoles, roles: Set<BoneRole> = [.thigh, .shin, .foot, .frontThigh, .frontShin]
        return Set(skeleton.bones.filter { bone in
            bone.role.map(roles.contains) ?? false && skeleton.children(of: bone.id).isEmpty && skeleton.limb(endingAt: bone.id).count > 1
        }.map(\.id))
    }
}
