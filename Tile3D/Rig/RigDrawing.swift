import SwiftUI
import simd

/// The colors that tell which tiles follow which bone.
nonisolated enum BoneColors {
    /// Shown instead of the sheets of the model while weights are painted.
    static let sheet = Sheet(name: "", image: PixelImage(width: 1, height: 1, pixels: [RGBA(r: 255, g: 255, b: 255, a: 255)]), tileSize: 1)
    static let selected = RGBA(r: 255, g: 141, b: 28, a: 255)
    static let nothing = RGBA(r: 150, g: 150, b: 154, a: 255)

    /// Calm colors that differ from bone to bone and are never close to the one of the selected bone.
    static func color(_ index: Int) -> RGBA {
        let hue = 105 + (Double(index) * 0.618034).truncatingRemainder(dividingBy: 1) * 275
        return Palette.oklch(lightness: index % 2 == 0 ? 0.86 : 0.77, chroma: 0.075, hue: hue)
    }

    static func color(_ index: Int, isSelected: Bool) -> Color {
        let color = isSelected ? selected : color(index)
        return Color(red: Double(color.r) / 255, green: Double(color.g) / 255, blue: Double(color.b) / 255)
    }
}

nonisolated extension Mesh {
    /// The same shape in the colors of its bones. Where several bones pull, their colors mix.
    func inBoneColors(_ skeleton: Skeleton, selected: Int?) -> Mesh {
        let colors = Dictionary(uniqueKeysWithValues: skeleton.bones.enumerated().map { index, bone in
            (Int32(bone.id), bone.id == selected ? BoneColors.selected : BoneColors.color(index))
        })
        func numbers(_ color: RGBA) -> SIMD3<Float> { SIMD3(Float(color.r), Float(color.g), Float(color.b)) }
        let points = vertices.map { vertex -> RGBA in
            var sum = SIMD3<Float>.zero, total: Float = 0
            for slot in 0..<4 where vertex.weights[slot] > 0 {
                guard let color = colors[vertex.bones[slot]] else { continue }
                sum += numbers(color) * vertex.weights[slot]
                total += vertex.weights[slot]
            }
            guard total > 0 else { return BoneColors.nothing }
            let color = (sum / total).rounded(.toNearestOrAwayFromZero)
            return RGBA(r: UInt8(color.x), g: UInt8(color.y), b: UInt8(color.z), a: 255)
        }
        var result = self
        result.updateFaces { _, face in
            face.sheet = BoneColors.sheet.id
            let whole = face.bone >= 0 ? colors[face.bone] : nil
            for corner in 0..<face.count {
                face.setUV(SIMD2(0.5, 0.5), at: corner)
                face.setTint(whole ?? points[face[corner]], at: corner)
            }
        }
        return result
    }
}

/// Everything that Rig mode shows on the canvas.
extension RigController {
    func decorate(_ frame: inout SceneFrame, size: CGSize) {
        if size != canvasSize {
            // The project may be closed, or another mode open, before this runs.
            Task { [weak editor] in if let editor, editor.mode == .rig { editor.rigging.canvasSize = size } }
        }
        frame.plane = WorkPlane()
        frame.plane.orientation = .floor
        frame.snapStep = snapStep
        frame.overlay.showsGrid = settings.showsGrid
        frame.edgeOpacity = settings.showsEdges ? 0.14 : 0

        var bones = skeleton.bones
        if tool == .paint {
            showBoneColors(in: &frame)
        } else if !testPose.isEmpty {
            frame.apply { [testPose] target in if case .bone(let id) = target { testPose[id] ?? .rest } else { .rest } }
            for (index, matrix) in (frame.bones ?? []).enumerated() {
                bones[index].head = matrix.transform(point: bones[index].head)
                bones[index].tail = matrix.transform(point: bones[index].tail)
            }
        }
        if bones.isEmpty { drawOutline(into: &frame, size: size) }
        if settings.showsBones { draw(bones, into: &frame, size: size) }
        if tool == .add { drawChain(into: &frame, size: size) }
        if tool == .paint { drawRing(into: &frame, size: size) }
        if let gizmo {
            var active: Gizmo.Handle?
            if case .move(let move) = stroke { active = move.handle }
            gizmo.draw(into: &frame.overlay, camera: frame.camera, size: size, colors: frame.colors, active: active)
        }
    }

    private var settings: CanvasSettings { .shared }

    /// With several objects, nobody could tell which one gets the bones. From the first bone on, those show it.
    private func drawOutline(into frame: inout SceneFrame, size: CGSize) {
        let project = frame.project, folder = editor.folderToBind.map { Set(project.objects(inFolder: $0)) } ?? []
        let ids = folder.isEmpty ? [project.activeObjectID] : folder, objects = project.objects.filter { ids.contains($0.id) && $0.hasVisibleTiles }
        guard !objects.isEmpty, project.objects.contains(where: { !ids.contains($0.id) && $0.hasVisibleTiles }) else { return }
        let meshes = objects.flatMap(\.layers).filter(\.isShown).map(\.mesh).filter { !$0.isEmpty }, key = meshes.map(\.revision)
        if outlined?.key != key { outlined = ObjectShape(key: key, meshes: meshes) }
        frame.addOutline(of: outlined?.contours ?? [], size: size)
    }

    private func showBoneColors(in frame: inout SceneFrame) {
        frame.project.sheets.append(BoneColors.sheet)
        (frame.edgeOpacity, frame.showsSmoothEdges) = (0.22, true)
        for index in frame.project.layers.indices where frame.project.layers[index].isVisible {
            let layer = frame.project.layers[index]
            let key: [AnyHashable] = [layer.mesh.revision, selection?.bone] + skeleton.bones.map { AnyHashable($0.id) }
            if cachedColors[layer.id]?.key != key {
                cachedColors[layer.id] = (key, layer.mesh.inBoneColors(skeleton, selected: selection?.bone))
            }
            frame.project.layers[index].mesh = cachedColors[layer.id]!.mesh
        }
    }

    private func draw(_ bones: [Bone], into frame: inout SceneFrame, size: CGSize) {
        let camera = frame.camera, accent = frame.colors.selection
        // Painting needs a clear view of the colors on the model.
        let strength: Float = tool == .paint ? 0.4 : 1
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
        // Joints that can be dragged look like handles.
        let isHandle = tool == .select
        var drawn: [SIMD3<Float>] = []
        for place in bones.flatMap({ [$0.head, $0.tail] }) where !drawn.contains(where: { simd_distance($0, place) < Skeleton.touchDistance }) {
            drawn.append(place)
            frame.overlay.point(
                place, .white.opacity(strength), size: isHandle ? 13 : 9, border: isHandle ? frame.colors.accent : outline.opacity(strength),
                borderWidth: isHandle ? 2.5 : 1, onTop: true)
        }
    }

    /// Marks where the next bone begins, and shows it while its end is being placed.
    private func drawChain(into frame: inout SceneFrame, size: CGSize) {
        let accent = frame.colors.selection
        let start = position(of: chainStart)
        if let ghost {
            let places = [(start, ghost)] + (twin(of: ghost).map { [(start.map { skeleton.mirrored($0) }, $0)] } ?? [])
            for (from, to) in places {
                if let from, simd_distance(from, to) > Skeleton.touchDistance {
                    BoneShape(head: from, tail: to).draw(
                        into: &frame.overlay, camera: frame.camera, size: size, color: accent.opacity(0.6), outline: SIMD4(0, 0, 0, 0.3))
                }
                frame.overlay.point(to, .white, size: 12, border: accent, borderWidth: 2.5, onTop: true)
            }
        }
        if let start {
            frame.overlay.point(start, accent.opacity(0), size: 34, border: accent.opacity(0.9), borderWidth: 2.5, onTop: true)
            frame.overlay.point(start, accent, size: 15, border: .white, borderWidth: 2.5, onTop: true)
        }
    }

    /// Where a joint appears on the other side of the body.
    private func twin(of place: SIMD3<Float>) -> SIMD3<Float>? {
        editsBothSides && !skeleton.isInMiddle(place) ? skeleton.mirrored(place) : nil
    }

    private func drawRing(into frame: inout SceneFrame, size: CGSize) {
        var ring = ring
        if isSizingBrush {
            let camera = frame.camera
            let radius = Float(brushSize) * camera.unitsPerPoint(at: camera.target, in: size)
            ring = BrushRing(center: camera.target, normal: camera.back, radius: radius)
        }
        guard let ring, ring.radius > 0 else { return }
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
