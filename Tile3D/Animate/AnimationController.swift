import Observation
import SwiftUI
import simd

enum PoseTool: String, CaseIterable, Identifiable {
    case rotate, move, scale
    /// Moves the point that a layer turns around.
    case pivot

    var id: Self { self }

    var title: LocalizedStringResource {
        switch self {
        case .rotate: "Rotate"
        case .move: "Move"
        case .scale: "Scale"
        case .pivot: "Pivot"
        }
    }

    var symbol: String {
        switch self {
        case .rotate: "rotate.3d"
        case .move: "move.3d"
        case .scale: "scale.3d"
        case .pivot: "scope"
        }
    }

    var gizmoMode: Gizmo.Mode {
        switch self {
        case .rotate: .rotate
        case .move, .pivot: .move
        case .scale: .scale
        }
    }
}

/// One line of the timeline.
struct TimelineRow {
    var target: TrackTarget
    var name: String
    var track: Track?

    var frames: [Int] { track?.keys.map(\.frame) ?? [] }
}

/// Posing and playback of animation clips.
@Observable
final class AnimationController: CanvasController {
    private unowned let editor: Editor

    var tool = PoseTool.rotate
    /// The bone or layer that is being posed.
    private(set) var selection: TrackTarget?
    private(set) var selectedKeys: Set<KeyID> = []
    /// The playhead, in frames.
    private(set) var time = 0.0
    private(set) var isPlaying = false
    private(set) var dragLabel: String?
    var isExpanded = false { didSet { fitScene() } }

    /// Writes a key whenever a pose changes.
    var isAutoKeyOn = UserDefaults.standard.object(forKey: "animate.autoKey") as? Bool ?? true {
        didSet { UserDefaults.standard.set(isAutoKeyOn, forKey: "animate.autoKey") }
    }
    /// Plays one image per frame of the clip instead of moving smoothly.
    var isStepped = UserDefaults.standard.bool(forKey: "animate.stepped") {
        didSet { UserDefaults.standard.set(isStepped, forKey: "animate.stepped") }
    }

    private var clipID: UUID?
    /// Poses without a key, made while automatic keys are off.
    private var loose: [TrackTarget: Pose] = [:]
    private var copiedPose: [TrackTarget: Pose] = [:]
    private var stroke = Stroke.none
    @ObservationIgnored private var looseBeforeStroke: [TrackTarget: Pose] = [:]
    @ObservationIgnored private var canvasHeight: CGFloat = 0
    @ObservationIgnored private var keyDrag: (clip: Clip, keys: Set<KeyID>)?
    @ObservationIgnored private let clock = PlaybackClock()

    private enum Grab {
        case end(bone: Int, SIMD3<Float>)
        case gizmo(Gizmo.Handle, Gizmo)
    }

    private enum Stroke {
        case none
        case gizmo(Gizmo.Handle, Gizmo, start: Ray, target: TrackTarget, space: PoseSpace, pose: Pose)
        case pivot(Gizmo.Handle, Gizmo, start: Ray, layer: UUID, pose: Pose)
        case limb(bone: Int, end: SIMD3<Float>, start: Ray, poses: [Int: Pose])
    }

    init(editor: Editor) { self.editor = editor }

    // MARK: Clips

    var clips: [Clip] { editor.project.clips }

    var clip: Clip? { editor.project.clipIndex(clipID).map { clips[$0] } ?? clips.first }

    /// What the timeline shows. Before the first pose this is the clip that will be made.
    var shownClip: Clip { clip ?? Clip(name: newClipName) }

    private var newClipName: String {
        var number = clips.count + 1
        let used = Set(clips.map(\.name))
        while used.contains(String(localized: "Animation \(number)")) { number += 1 }
        return String(localized: "Animation \(number)")
    }

    /// Changes the current clip, and makes one if there is none.
    private func changeClip(_ body: (inout Clip) -> Void) {
        let current = shownClip
        editor.change { project in
            if project.clipIndex(current.id) == nil { project.clips.append(current) }
            body(&project.clips[project.clipIndex(current.id)!])
        }
        clipID = current.id
    }

    func showClip(_ id: UUID) {
        pause()
        clipID = id
        selectedKeys = []
        loose = [:]
        time = min(time, Double(shownClip.frameCount))
    }

    func addClip() {
        let clip = Clip(name: newClipName)
        editor.change { $0.clips.append(clip) }
        showClip(clip.id)
        setTime(0)
    }

    func duplicateClip() {
        guard var copy = clip, let index = editor.project.clipIndex(copy.id) else { return }
        copy.id = UUID()
        copy.name = String(localized: "\(copy.name) copy")
        editor.change { $0.clips.insert(copy, at: index + 1) }
        showClip(copy.id)
    }

    func deleteClip() {
        guard let id = clip?.id else { return }
        pause()
        editor.change { $0.clips.removeAll { $0.id == id } }
        validate()
    }

    func renameClip(_ name: String) { changeClip { $0.name = name } }
    func setLoops(_ loops: Bool) { changeClip { $0.loops = loops } }
    func setSpeed(_ framesPerSecond: Int) { changeClip { $0.framesPerSecond = framesPerSecond } }

    /// Changes the length. Working from the clip as it was at first lets a longer clip get its keys back.
    func setLength(_ frames: Int, of original: Clip, stretching: Bool) {
        let resized = original.resized(to: frames, stretching: stretching)
        changeClip { clip in
            clip.frameCount = resized.frameCount
            clip.tracks = resized.tracks
        }
        validate()
    }

    func closeLoop() { changeClip { $0.closeLoop() } }

    // MARK: Time

    /// The whole frame under the playhead.
    var frame: Int { isPlaying ? Int(time) : Int(time.rounded()) }

    func setTime(_ frame: Double) {
        pause()
        loose = [:]
        time = min(max(frame, 0), Double(shownClip.frameCount))
    }

    func step(by frames: Int) { setTime(Double(frame + frames)) }

    func goToPreviousKey() { setTime(Double(shownClip.keyFrame(before: time) ?? 0)) }
    func goToNextKey() { setTime(Double(shownClip.keyFrame(after: time) ?? shownClip.frameCount)) }

    func togglePlayback() { isPlaying ? pause() : play() }

    private func play() {
        guard let clip, clip.hasKeys else { return }
        cancelStroke()
        loose = [:]
        if time >= Double(clip.frameCount) { time = 0 }
        isPlaying = true
        clock.start { [weak self] seconds in
            self?.advance(by: seconds)
            return self?.isPlaying ?? false
        }
    }

    func pause() {
        guard isPlaying else { return }
        isPlaying = false
        clock.stop()
        time = time.rounded(.down)
    }

    private func advance(by seconds: Double) {
        guard let clip else { return pause() }
        let end = Double(clip.frameCount), next = time + seconds * Double(clip.framesPerSecond)
        if next < end {
            time = next
        } else if clip.loops {
            time = next.truncatingRemainder(dividingBy: end)
        } else {
            time = end
            pause()
        }
    }

    // MARK: Poses

    /// Reads the pose of any part at the playhead.
    private var currentPose: (TrackTarget) -> Pose {
        let clip = clip, loose = loose, time = isPlaying && isStepped ? time.rounded(.down) : time
        return { loose[$0] ?? clip?.pose(of: $0, at: time) ?? .rest }
    }

    /// Poses that will be lost when the playhead moves.
    var hasLoosePose: Bool { !loose.isEmpty }

    private func write(_ poses: [TrackTarget: Pose]) {
        if isAutoKeyOn { key(poses) } else { loose.merge(poses) { $1 } }
    }

    private func key(_ poses: [TrackTarget: Pose]) {
        guard !poses.isEmpty else { return }
        let frame = frame
        changeClip { clip in
            for (target, pose) in poses { clip.setPose(pose, of: target, at: frame) }
        }
        for target in poses.keys { loose[target] = nil }
    }

    /// Leaves out parts that rest and always have, so that they get no needless keys.
    private func writeChanged(_ poses: [TrackTarget: Pose]) {
        write(poses.filter { !$0.value.matches(.rest) || clip?.track($0.key) != nil || loose[$0.key] != nil })
    }

    /// Everything that belongs to a pose: all bones, or all layers of a model without a rig.
    private var wholePose: [TrackTarget: Pose] {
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

    var canPastePose: Bool { !copiedPose.isEmpty }

    func copyPose() { copiedPose = wholePose }

    func pastePose() {
        pause()
        let parts = Set(editor.project.animatedParts.map(\.target))
        writeChanged(copiedPose.filter { parts.contains($0.key) })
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
        guard let selection else { return [] }
        let project = editor.project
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
        let pose = currentPose
        writeChanged(Dictionary(mirrorableSelection.map { ($0.to, pose($0.from).mirrored) }) { first, _ in first })
    }

    // MARK: Selection

    var bottomInset: CGFloat { TimelinePanel.height(isExpanded: isExpanded) + 12 }

    /// Keeps the model in the free part of the canvas above the timeline.
    private func fitScene() {
        let covered = canvasHeight > 0 ? min(Float(bottomInset / canvasHeight), 0.6) : 0
        if editor.camera.coveredHeight != covered { editor.withCameraAnimation { $0.coveredHeight = covered } }
    }

    func select(_ target: TrackTarget?) {
        selection = target
        if case .layer(let id) = target { editor.activeLayerID = id } else if tool == .pivot { tool = .rotate }
    }

    var selectionName: String? { editor.project.animatedParts.first { $0.target == selection }?.name }

    var tools: [PoseTool] {
        if case .layer = selection { return PoseTool.allCases }
        return [.rotate, .move, .scale]
    }

    var hasModel: Bool { !editor.project.isEmpty }

    /// A short hint for the first steps.
    var hint: LocalizedStringResource? {
        guard clips.isEmpty, selection == nil else { return nil }
        return hasModel ? "Tap a part to pose it" : "Build a model to animate it"
    }

    func finish() {
        pause()
        cancelStroke()
        cancelKeyDrag()
        loose = [:]
        canvasHeight = 0
        fitScene()
    }

    func validate() {
        let project = editor.project
        if project.clipIndex(clipID) == nil { clipID = nil }
        let clip = shownClip
        selectedKeys = selectedKeys.filter { clip.key($0) != nil }
        if time > Double(clip.frameCount) { time = Double(clip.frameCount) }
        let parts = Set(project.animatedParts.map(\.target))
        loose = loose.filter { parts.contains($0.key) }
        if let selection, !parts.contains(selection) { select(nil) }
        if !clip.hasKeys { pause() }
    }

    // MARK: Keys

    /// Parts with keys come first, then the rest of what can be posed.
    var rows: [TimelineRow] {
        let clip = shownClip, project = editor.project
        let all = project.animatedParts.map { TimelineRow(target: $0.target, name: $0.name, track: clip.track($0.target)) }
        return all.filter { $0.track != nil } + all.filter { row in
            guard row.track == nil else { return false }
            if case .layer = row.target { return !project.hasRig || row.target == selection }
            return true
        }
    }

    func selectKeys(_ keys: Set<KeyID>) { selectedKeys = keys }

    /// Starts moving keys. Grabbing one that is not selected selects it.
    func beginKeyDrag(_ keys: Set<KeyID>) {
        guard let clip else { return }
        pause()
        if !keys.isSubset(of: selectedKeys) { selectedKeys = keys }
        keyDrag = (clip, selectedKeys)
        editor.beginChange()
    }

    func dragKeys(by offset: Int) {
        guard let keyDrag else { return }
        var moved = keyDrag.clip
        let keys = moved.moveKeys(keyDrag.keys, by: offset)
        guard keys != selectedKeys else { return }
        changeClip { $0.tracks = moved.tracks }
        selectedKeys = keys
    }

    /// How far the dragged keys have really moved.
    var keyDragOffset: Int {
        guard let before = keyDrag?.keys.map(\.frame).min(), let now = selectedKeys.map(\.frame).min() else { return 0 }
        return now - before
    }

    func endKeyDrag() {
        guard let keyDrag else { return }
        self.keyDrag = nil
        if selectedKeys == keyDrag.keys { editor.cancelChange() } else { editor.endChange() }
    }

    func cancelKeyDrag() {
        guard let keyDrag else { return }
        self.keyDrag = nil
        selectedKeys = keyDrag.keys
        editor.cancelChange()
    }

    func deleteSelectedKeys() {
        guard !selectedKeys.isEmpty else { return }
        let keys = selectedKeys
        changeClip { $0.removeKeys(keys) }
        validate()
    }

    func duplicateSelectedKeys() {
        guard var next = clip, let copies = next.duplicateKeys(selectedKeys) else { return }
        changeClip { $0 = next }
        selectedKeys = copies
    }

    var selectedEasing: Easing? { clip?.easing(of: selectedKeys) }

    func setSelectedEasing(_ easing: Easing) {
        let keys = selectedKeys
        changeClip { $0.setEasing(easing, of: keys) }
    }

    // MARK: Places in the model

    private func matrices(_ pose: (TrackTarget) -> Pose) -> [Int: simd_float4x4] {
        let skeleton = editor.project.skeleton
        return Dictionary(uniqueKeysWithValues: zip(skeleton.bones.map(\.id), skeleton.skinMatrices { pose(.bone($0)) }))
    }

    private func space(of target: TrackTarget) -> PoseSpace? {
        switch target {
        case .bone(let id):
            guard let bone = editor.project.skeleton.bone(id) else { return nil }
            return PoseSpace(parent: bone.parent.flatMap { matrices(currentPose)[$0] } ?? .identity, pivot: bone.head)
        case .layer(let id):
            return editor.project.layerIndex(id).map { PoseSpace(pivot: editor.project.layers[$0].pivotPoint) }
        }
    }

    private var gizmo: Gizmo? {
        guard !isPlaying, let selection, let space = space(of: selection) else { return nil }
        let pose = currentPose(selection), mode = tool.gizmoMode
        var gizmo = Gizmo(mode: mode, center: space.center(pose))
        if mode != .move { gizmo.axes = space.axes(pose) }
        return gizmo
    }

    /// Ends of limbs, and of the selected bone, that can be pulled.
    private func handles(_ matrices: [Int: simd_float4x4]) -> [(bone: Int, point: SIMD3<Float>)] {
        let skeleton = editor.project.skeleton
        let parents = Set(skeleton.bones.compactMap(\.parent))
        return skeleton.bones.filter { !parents.contains($0.id) || selection == .bone($0.id) }.map { bone in
            (bone.id, (matrices[bone.id] ?? .identity).transform(point: bone.tail))
        }
    }

    // MARK: Picking

    private func grab(_ touch: CanvasTouch) -> Grab? {
        guard !isPlaying else { return nil }
        let nearest = handles(matrices(currentPose)).compactMap { handle in
            touch.camera.project(handle.point, in: touch.size).map { (handle, hypot($0.x - touch.location.x, $0.y - touch.location.y)) }
        }.min { $0.1 < $1.1 }
        if let (handle, gap) = nearest, gap < 15 { return .end(bone: handle.bone, handle.point) }
        if let gizmo, let handle = gizmo.handle(at: touch.location, camera: touch.camera, size: touch.size) { return .gizmo(handle, gizmo) }
        if let (handle, gap) = nearest, gap < 26 { return .end(bone: handle.bone, handle.point) }
        return nil
    }

    /// A bone right under the finger, else the part of the model there, else a bone nearby.
    private func part(at touch: CanvasTouch) -> TrackTarget? {
        let pose = currentPose, matrices = matrices(pose)
        let bone = nearestBone(touch, matrices)
        if let bone, bone.gap < 11 { return .bone(bone.id) }

        var best: (target: TrackTarget, distance: Float)?
        let named = Dictionary(uniqueKeysWithValues: matrices.map { (Int32($0.key), $0.value) })
        for layer in editor.project.layers where layer.isVisible {
            let mesh = layer.mesh.posed(named, layer: layer.matrix(for: pose(.layer(layer.id))))
            guard let hit = mesh.hit(touch.ray), hit.distance < best?.distance ?? .infinity else { continue }
            let strongest = mesh.strongestBone(at: touch.ray.point(at: hit.distance), on: hit.face)
            let target = strongest.flatMap { matrices[$0] == nil ? nil : TrackTarget.bone($0) } ?? .layer(layer.id)
            best = (target, hit.distance)
        }
        if let best { return best.target }
        return bone.flatMap { $0.gap < 24 ? .bone($0.id) : nil }
    }

    private func nearestBone(_ touch: CanvasTouch, _ matrices: [Int: simd_float4x4]) -> (id: Int, gap: CGFloat)? {
        editor.project.skeleton.bones.compactMap { bone -> (id: Int, gap: CGFloat)? in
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

    func tap(_ touch: CanvasTouch) {
        select(part(at: touch))
        selectedKeys = []
    }

    func canGrab(_ touch: CanvasTouch) -> Bool { grab(touch) != nil }

    func beginStroke(_ touch: CanvasTouch) {
        guard let grab = grab(touch) else { return }
        let pose = currentPose
        switch grab {
        case .end(let bone, let point):
            select(.bone(bone))
            let limb = editor.project.skeleton.bones.map { ($0.id, pose(.bone($0.id))) }
            stroke = .limb(bone: bone, end: point, start: touch.ray, poses: Dictionary(uniqueKeysWithValues: limb))
        case .gizmo(let handle, let gizmo):
            guard let selection, let space = space(of: selection) else { return }
            if tool == .pivot, case .layer(let id) = selection {
                stroke = .pivot(handle, gizmo, start: touch.ray, layer: id, pose: pose(selection))
            } else {
                stroke = .gizmo(handle, gizmo, start: touch.ray, target: selection, space: space, pose: pose(selection))
            }
        }
        looseBeforeStroke = loose
        // Without automatic keys a new pose stays out of the project until it gets one.
        if isAutoKeyOn || tool == .pivot { editor.beginChange() }
    }

    func moveStroke(_ touch: CanvasTouch) {
        switch stroke {
        case .none: break
        case .gizmo(let handle, let gizmo, let start, let target, let space, let pose):
            let change = change(handle, gizmo, from: start, touch)
            let next = switch gizmo.mode {
            case .move: space.moved(pose, by: change.translation)
            case .rotate: space.turned(pose, by: simd_quatf(angle: change.angle, axis: change.axis))
            case .scale: space.scaled(pose, by: change.scale)
            }
            write([target: next])
            dragLabel = label(for: change, mode: gizmo.mode)
        case .pivot(let handle, let gizmo, let start, let layer, let pose):
            let change = change(handle, gizmo, from: start, touch)
            movePivot(of: layer, by: pose.rotation.inverse.act(change.translation) / pose.scale, pose)
            dragLabel = label(for: change, mode: .move)
        case .limb(let bone, let end, let start, let poses):
            let normal = touch.camera.back
            guard let a = start.distance(toPlaneAt: end, normal: normal), let b = touch.ray.distance(toPlaneAt: end, normal: normal) else { return }
            let target = end + touch.ray.point(at: b) - start.point(at: a)
            let reached = editor.project.skeleton.reach(bone, to: target) { poses[$0] ?? .rest }
            write(Dictionary(uniqueKeysWithValues: reached.map { (.bone($0.key), $0.value) }))
        }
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
        guard let target = part(at: touch) else { return nil }
        select(target)
        var actions = [
            UIAction(title: String(localized: "Add Key")) { [weak self] _ in self?.addKey() },
            UIAction(title: String(localized: "Reset")) { [weak self] _ in self?.resetSelection() }
        ]
        if canMirrorSelection {
            actions.append(UIAction(title: String(localized: "Mirror to Other Side")) { [weak self] _ in self?.mirrorSelection() })
        }
        return UIMenu(children: actions)
    }

    // MARK: Drawing

    func decorate(_ frame: inout SceneFrame, size: CGSize) {
        let project = editor.project, pose = currentPose
        if size.height != canvasHeight {
            canvasHeight = size.height
            Task { fitScene() }
        }
        frame.plane.orientation = .floor
        frame.plane.origin = .zero
        frame.plane.update(for: frame.camera)
        frame.tileLength = editor.activeSheet.map(project.tileLength) ?? 1
        frame.overlay.showsGrid = CanvasSettings.shared.showsGrid
        if project.hasRig { frame.bones = project.skeleton.skinMatrices { pose(.bone($0)) } }
        for layer in project.layers {
            let pose = pose(.layer(layer.id))
            if !pose.isRest { frame.layerTransforms[layer.id] = layer.matrix(for: pose) }
        }
        // Only the model shows while it plays.
        guard !isPlaying else { return }

        let matrices = matrices(pose)
        drawBones(matrices, into: &frame, size: size)
        if case .layer(let id) = selection, let index = project.layerIndex(id), project.layers[index].isVisible {
            drawBox(around: project.layers[index], pose(.layer(id)), into: &frame)
        }
        if let gizmo {
            var active: Gizmo.Handle?
            switch stroke {
            case .gizmo(let handle, _, _, _, _, _), .pivot(let handle, _, _, _, _): active = handle
            case .limb: return
            case .none: break
            }
            gizmo.draw(into: &frame.overlay, camera: frame.camera, size: size, colors: frame.colors, active: active)
        }
    }

    private func drawBones(_ matrices: [Int: simd_float4x4], into frame: inout SceneFrame, size: CGSize) {
        let camera = frame.camera, colors = frame.colors
        let bones = editor.project.skeleton.bones.map { bone in
            let matrix = matrices[bone.id] ?? .identity
            return (id: bone.id, head: matrix.transform(point: bone.head), tail: matrix.transform(point: bone.tail))
        }
        for bone in bones.sorted(by: { dot($0.head, camera.back) < dot($1.head, camera.back) }) {
            BoneGraphics.draw(
                from: bone.head, to: bone.tail, isSelected: selection == .bone(bone.id),
                into: &frame.overlay, camera: camera, size: size, colors: colors)
        }
        for handle in handles(matrices) {
            var isActive = false
            if case .limb(let bone, _, _, _) = stroke { isActive = bone == handle.bone }
            BoneGraphics.drawHandle(at: handle.point, isActive: isActive, into: &frame.overlay, colors: colors)
        }
    }

    private func drawBox(around layer: ModelLayer, _ pose: Pose, into frame: inout SceneFrame) {
        guard let bounds = layer.mesh.bounds else { return }
        let matrix = layer.matrix(for: pose)
        let corners = (0..<8).map { corner in
            matrix.transform(point: SIMD3(
                corner & 1 == 0 ? bounds.min.x : bounds.max.x,
                corner & 2 == 0 ? bounds.min.y : bounds.max.y,
                corner & 4 == 0 ? bounds.min.z : bounds.max.z))
        }
        for corner in 0..<8 {
            for bit in [1, 2, 4] where corner & bit == 0 {
                frame.overlay.line(corners[corner], corners[corner | bit], frame.colors.selection, width: 2, onTop: true)
            }
        }
    }
}

/// Reports the time that passes between images on the screen.
private final class PlaybackClock: NSObject {
    private var link: CADisplayLink?
    private var last: CFTimeInterval = 0
    private var tick: ((Double) -> Bool)?

    /// Calls `tick` with seconds until it returns false or `stop` is called.
    func start(_ tick: @escaping (Double) -> Bool) {
        stop()
        self.tick = tick
        let link = CADisplayLink(target: self, selector: #selector(step))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        self.link = link
        last = CACurrentMediaTime()
    }

    func stop() {
        link?.invalidate()
        link = nil
        tick = nil
    }

    @objc private func step(_ link: CADisplayLink) {
        let seconds = max(link.targetTimestamp - last, 0)
        last = link.targetTimestamp
        if tick?(seconds) != true { stop() }
    }
}
