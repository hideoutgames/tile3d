import SwiftUI
import simd

/// Everything that Animate mode shows on the canvas.
extension AnimationController {
    func decorate(_ frame: inout SceneFrame, size: CGSize) {
        let project = editor.project, pose = currentPose
        if size.height != canvasHeight {
            canvasHeight = size.height
            // The project may be closed before this runs.
            Task { [weak editor] in editor?.animation.fitScene() }
        }
        frame.plane.orientation = .floor
        frame.plane.origin = .zero
        frame.tileLength = editor.activeSheet.map(project.tileLength) ?? 1
        frame.overlay.showsGrid = CanvasSettings.shared.showsGrid
        frame.apply(pose)
        frame.objectPoses = otherPoses
        // Only the model shows while it plays.
        guard !isPlaying else { return }

        if showsGhosts { addGhosts(to: &frame) }
        if showsPath { drawPath(into: &frame) }
        let matrices = matrices(pose)
        if CanvasSettings.shared.showsBones { drawBones(matrices, into: &frame, size: size) }
        drawSelection(matrices, into: &frame)
        if let gizmo {
            var active: Gizmo.Handle?
            switch stroke {
            case .gizmo(let handle, _, _, _, _, _), .pivot(let handle, _, _, _, _, _): active = handle
            case .handle, .layer: return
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
            // The character matters more than its bones, and bones leave room for the dots at their ends.
            let isSelected = selection == .bone(bone.id), way = bone.tail - bone.head, length = simd_length(way)
            let gap = min(camera.unitsPerPoint(at: bone.head, in: size) * 6 / max(length, 1e-5), 0.22)
            BoneShape(head: bone.head + way * gap, tail: bone.tail - way * gap).draw(
                into: &frame.overlay, camera: camera, size: size,
                color: isSelected ? colors.selection : BoneShape.color.opacity(0.5), outline: BoneShape.outline.opacity(isSelected ? 1 : 0.5))
        }
        var active: Handle.Kind?
        if case .handle(let handle, _) = stroke { active = handle.kind }
        for handle in handles(matrices).reversed() { draw(handle, isActive: active == handle.kind, into: &frame, size: size) }
    }

    /// Small bones get small dots, and what is behind the model only shines through.
    private func draw(_ handle: Handle, isActive: Bool, into frame: inout SceneFrame, size: CGSize) {
        let camera = frame.camera, accent = frame.colors.accent, project = editor.project
        // A pinned end is filled, as if a pin was stuck into it.
        let isPinned = handle.kind == .end(bone: handle.bone) && pins.contains(handle.bone)
        let (largest, border): (Float, Float) = switch handle.kind {
        case .end: (16, 3)
        case .joint: (11, 2)
        case .body: (20, 5)
        }
        let length = handle.kind == .body(bone: handle.bone) ? (project.bounds.map { simd_distance($0.min, $0.max) } ?? 1) * 0.3 : project.skeleton.bone(handle.bone)?.length ?? 0
        let share = isActive ? 1 : min(max(length / camera.unitsPerPoint(at: handle.place, in: size) * 0.4 / largest, 0.5), 1)
        let color = isActive ? frame.colors.selection : isPinned ? accent : .white, edge = isPinned ? .white : accent
        func dot(at place: SIMD3<Float>, opacity: Float, onTop: Bool) {
            frame.overlay.point(place, color.opacity(opacity), size: largest * share, border: edge.opacity(opacity), borderWidth: border * share, onTop: onTop)
        }
        dot(at: handle.place, opacity: isActive ? 1 : 0.35, onTop: true)
        dot(at: handle.place + camera.directionToViewer(from: handle.place) * room(around: handle.bone), opacity: 1, onTop: false)
    }

    /// How far the surface of a bone's own part may be in front of its joints.
    func room(around bone: Int) -> Float {
        let own = bounds(of: bone).map { simd_distance($0.min, $0.max) / 2 } ?? 0
        return min(max(own, (editor.project.skeleton.bone(bone)?.length ?? 0) / 2), editor.camera.distance * 0.3)
    }

    // MARK: Selection

    /// A frame around everything that the selected bone or layer moves.
    private func drawSelection(_ matrices: [Int: simd_float4x4], into frame: inout SceneFrame) {
        let project = editor.project
        switch selection {
        case .bone(let id):
            guard let box = bounds(of: id), let matrix = matrices[id] else { return }
            draw(box, matrix, into: &frame)
        case .layer(let id):
            guard let index = project.layerIndex(id), project.layers[index].isVisible, let bounds = project.layers[index].mesh.bounds else { return }
            let layer = project.layers[index], move = frame.layerTransforms[id] ?? .identity, carrier = carrier(of: layer)
            if let carrier, !carrier.isAlone {
                // Several bones bend it, so the frame goes around what can be seen.
                let bones = Dictionary(uniqueKeysWithValues: matrices.map { (Int32($0.key), $0.value) })
                let posed = RigidParts.mesh(of: layer).posed(bones, layer: .identity)
                if let box = ModelShape.Box(posed.vertices.map(\.position)) { draw(box, move, into: &frame) }
            } else if let box = ModelShape.Box([bounds.min, bounds.max]) {
                draw(box, move * (carrier.flatMap { matrices[$0.bone] } ?? .identity), into: &frame)
            }
        case nil: break
        }
    }

    /// The space around the tiles that follow a bone, while the model is at rest.
    private func bounds(of bone: Int) -> ModelShape.Box? {
        let layers = editor.project.layers.filter(\.isVisible), key = layers.map(\.mesh.revision)
        if let cached = cachedBounds[bone], cached.key == key { return cached.box }
        let places = layers.flatMap { layer -> [SIMD3<Float>] in
            let mesh = layer.mesh
            let tiles = mesh.faces.indices.filter { mesh.faces[$0].bone == Int32(bone) }
            if !tiles.isEmpty { return mesh.vertices(of: tiles).map(mesh.position) }
            return mesh.hasRigidTiles ? [] : mesh.vertices.filter { $0.weight(of: bone) > 0.5 }.map(\.position)
        }
        let box = ModelShape.Box(places)
        cachedBounds[bone] = (key, box)
        return box
    }

    private func draw(_ box: ModelShape.Box, _ matrix: simd_float4x4, into frame: inout SceneFrame) {
        // A little room keeps the lines apart from the edges of the model.
        let room = SIMD3<Float>(repeating: 0.2 / Float(editor.project.pixelsPerUnit)), low = box.min - room, high = box.max + room
        let corners = (0..<8).map { corner in
            matrix.transform(point: SIMD3(corner & 1 == 0 ? low.x : high.x, corner & 2 == 0 ? low.y : high.y, corner & 4 == 0 ? low.z : high.z))
        }
        for corner in 0..<8 {
            for bit in [1, 2, 4] where corner & bit == 0 {
                frame.overlay.line(corners[corner], corners[corner | bit], frame.colors.selection.opacity(0.85), width: 1.5, onTop: true)
            }
        }
    }

    // MARK: Path

    /// The way that the end of the selected part takes, with a dot for every frame and a larger one for every key.
    private func drawPath(into frame: inout SceneFrame) {
        guard let clip, let selection, clip.track(selection) != nil || isCarried(selection, in: clip) else { return }
        // Long clips only show the time around the playhead.
        let now = self.frame, first = max(0, now - 60), last = min(clip.frameCount, now + 60)
        let places = (first...last).compactMap { place(of: selection, in: clip, at: Double($0)) }
        guard places.count == last - first + 1, places.contains(where: { simd_distance($0, places[0]) > 0.01 }) else { return }
        let keys = Set(clip.track(selection)?.keys.map(\.frame) ?? []), color = frame.colors.selection
        for index in places.indices.dropFirst() {
            frame.overlay.line(places[index - 1], places[index], color.opacity(0.55), width: 2, onTop: true)
        }
        for (index, place) in places.enumerated() where keys.contains(first + index) {
            frame.overlay.point(place, .white, size: 8, border: color, borderWidth: 2, onTop: true)
        }
        for (index, place) in places.enumerated() where !keys.contains(first + index) && places.count < 80 {
            frame.overlay.point(place, color, size: 4, onTop: true)
        }
    }

    /// Whether something above a part moves it.
    private func isCarried(_ target: TrackTarget, in clip: Clip) -> Bool {
        let project = editor.project
        switch target {
        case .bone(let id): return project.skeleton.path(toRootFrom: id).contains { clip.track(.bone($0)) != nil }
        case .layer(let id):
            if let layer = project.layerIndex(id).map({ project.layers[$0] }), let carrier = carrier(of: layer), isCarried(.bone(carrier.bone), in: clip) { return true }
            return project.ancestors(ofLayer: id).contains { clip.track(.layer($0)) != nil }
        }
    }

    private func place(of target: TrackTarget, in clip: Clip, at time: Double) -> SIMD3<Float>? {
        let project = editor.project
        /// Only the bones that lead to this one matter.
        func carried(_ place: SIMD3<Float>, by bone: Int) -> SIMD3<Float> {
            project.skeleton.path(toRootFrom: bone).reduce(place) { place, id in
                PoseSpace(pivot: project.skeleton.bone(id)!.head).matrix(clip.pose(of: .bone(id), at: time)).transform(point: place)
            }
        }
        switch target {
        case .bone(let id): return project.skeleton.bone(id).map { carried($0.tail, by: id) }
        case .layer(let id):
            guard let index = project.layerIndex(id), let bounds = project.layers[index].mesh.bounds else { return nil }
            var place = (bounds.min + bounds.max) / 2
            if let carrier = carrier(of: project.layers[index]) { place = carried(place, by: carrier.bone) }
            for id in [id] + project.ancestors(ofLayer: id) {
                let layer = project.layers[project.layerIndex(id)!]
                place = layer.matrix(for: clip.pose(of: .layer(id), at: time)).transform(point: place)
            }
            return place
        }
    }

    // MARK: Ghosts

    /// The key frames next to the playhead, of the selected part if it has any.
    private var neighborKeys: (before: Int?, after: Int?) {
        guard let clip else { return (nil, nil) }
        let own = selection.flatMap { clip.track($0)?.keys.map(\.frame) } ?? [], frames = own.count > 1 ? own : clip.keyFrames
        return (frames.last { Double($0) < time - 0.01 }, frames.first { Double($0) > time + 0.01 })
    }

    private func addGhosts(to frame: inout SceneFrame) {
        guard let clip else { return }
        let keys = neighborKeys
        for (kind, key) in [(GhostMeshes.Kind.before, keys.before), (.after, keys.after)] {
            guard let key else { continue }
            ghosts.add(kind, of: editor.project, posed: { clip.pose(of: $0, at: Double(key)) }, to: &frame)
        }
    }
}

/// Faint copies of the model in another pose, which only show beside the model and never cover it.
///
/// They are layers of their own with bones of their own, so the renderer treats them like anything else.
@MainActor
final class GhostMeshes {
    enum Kind: Int { case before, after }

    private struct Entry {
        var revision: Revision
        var bones: [Int]
        /// The first one is almost invisible. It only settles which tiles are in front, so that those behind them
        /// do not shine through the second one.
        var layers: [ModelLayer]
    }

    /// One see through pixel each. The color comes from the tint of the tiles.
    private static let sheets = [UInt8(6), 92].map { alpha in
        Sheet(name: "", image: PixelImage(width: 1, height: 1, pixels: [RGBA(r: 255, g: 255, b: 255, a: alpha)]), tileSize: 1)
    }
    private static let colors = [RGBA(r: 104, g: 116, b: 255, a: 255), RGBA(r: 32, g: 186, b: 140, a: 255)]
    private var known: [UUID: [Kind: Entry]] = [:]

    func add(_ kind: Kind, of project: Project, posed pose: (TrackTarget) -> Pose, to frame: inout SceneFrame) {
        if !frame.project.sheets.contains(where: { $0.id == Self.sheets[0].id }) { frame.project.sheets += Self.sheets }
        // Both ghosts always take the same places after the real bones, so that their meshes stay valid.
        let first = (project.skeleton.bones.map(\.id).max() ?? -1) + 1 + kind.rawValue * project.skeleton.bones.count
        let ids = project.skeleton.bones.indices.map { first + $0 }
        if project.hasRig {
            frame.project.skeleton.append(ids)
            frame.bones? += project.skeleton.skinMatrices { pose(.bone($0)) }
        }
        let places = project.layerMatrices { pose(.layer($0)) }, back = pushedBack(kind, project, frame.camera)
        let shown = project.layers.filter { $0.isVisible && !$0.mesh.isEmpty }
        let ghosts = shown.map { ghost(kind, of: $0, project, ids) }
        for pass in 0..<2 {
            for (layer, ghost) in zip(shown, ghosts) {
                frame.project.layers.append(ghost[pass])
                frame.layerTransforms[ghost[pass].id] = back * (places[layer.id] ?? .identity)
            }
        }
    }

    /// Moves something behind the model without changing where it is on screen, by growing it away from the camera.
    private func pushedBack(_ kind: Kind, _ project: Project, _ camera: OrbitCamera) -> simd_float4x4 {
        let bounds = project.bounds ?? (.zero, .zero), radius = simd_distance(bounds.min, bounds.max)
        if camera.isOrthographic { return simd_float4x4(translation: -camera.back * radius * (kind == .before ? 2 : 4)) }
        let distance = simd_distance(camera.position, (bounds.min + bounds.max) / 2)
        let factor = min((distance + radius) / max(distance - radius, distance * 0.2), 6) * (kind == .before ? 1.1 : 1.4)
        return simd_float4x4(translation: camera.position) * simd_float4x4(scale: SIMD3(repeating: factor)) * simd_float4x4(translation: -camera.position)
    }

    private func ghost(_ kind: Kind, of layer: ModelLayer, _ project: Project, _ ids: [Int]) -> [ModelLayer] {
        let old = known[layer.id]?[kind]
        if let old, old.revision == layer.mesh.revision, old.bones == ids { return old.layers }
        let bones = Dictionary(uniqueKeysWithValues: zip(project.skeleton.bones.map { Int32($0.id) }, ids.map(Int32.init)))
        var mesh = project.hasRig ? RigidParts.mesh(of: layer) : layer.mesh
        mesh.updateVertices(mesh.vertices.indices) { _, vertex in
            for slot in 0..<4 where vertex.bones[slot] >= 0 { vertex.bones[slot] = bones[vertex.bones[slot]] ?? -1 }
        }
        let layers = Self.sheets.indices.map { pass in
            var result = old?.layers[pass] ?? ModelLayer(name: "")
            result.mesh = mesh
            result.mesh.updateFaces { _, face in
                face.sheet = Self.sheets[pass].id
                for corner in 0..<face.count {
                    face.setUV(SIMD2(0.5, 0.5), at: corner)
                    face.setTint(Self.colors[kind.rawValue], at: corner)
                }
            }
            return result
        }
        known[layer.id, default: [:]][kind] = Entry(revision: layer.mesh.revision, bones: ids, layers: layers)
        return layers
    }
}
