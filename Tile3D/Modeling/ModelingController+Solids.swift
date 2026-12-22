import SwiftUI
import simd

/// How the next shape of a kind will be made. Follows what was adjusted last.
struct SolidOptions {
    var size: SIMD3<Float>
    var detail: Int
    var turns = 0

    init(_ kind: SolidKind) {
        size = switch kind {
        case .roof, .pyramid: SIMD3(2, 1, 2)
        case .sphere: SIMD3(2, 2, 2)
        case .arch: SIMD3(3, 3, 1)
        default: .one
        }
        detail = kind.standardDetail
    }
}

/// A shape that was just placed, with the model as it was before.
struct SolidDraft {
    var solid: Solid
    var base: Mesh
    var brush: TileBrush
    var sheet: Sheet
    var tileLength: Float
    var isMirrored: Bool
}

/// A side of a shape that can be dragged.
struct SolidHandle: Equatable {
    var axis: Int
    var isUpper: Bool

    var direction: SIMD3<Float> {
        var result = SIMD3<Float>.zero
        result[axis] = isUpper ? 1 : -1
        return result
    }
}

extension ModelingController {
    func options(for kind: SolidKind) -> SolidOptions { solidOptions[kind] ?? SolidOptions(kind) }

    func solid(_ kind: SolidKind, at cell: SIMD3<Int>) -> Solid {
        let options = options(for: kind)
        return Solid(kind: kind, origin: SIMD3<Float>(cell) * tileLength, size: options.size, detail: options.detail, turns: options.turns)
    }

    // MARK: Placing

    func beginSolid(_ kind: SolidKind, _ touch: CanvasTouch) {
        if let draft, let handle = solidHandle(at: touch) {
            editor.beginChange()
            stroke = .resize(handle, start: place(of: handle, on: draft, touch.camera, touch.size), ray: touch.ray, draft: draft)
            return
        }
        draft = nil
        guard let cell = cell(for: touch), let sheet = editor.activeSheet, let layer = editor.activeLayer, layer.isEditable else { return }
        editor.beginChange()
        noteTile()
        stroke = .footprint(start: cell, height: options(for: kind).size.y)
        show(SolidDraft(
            solid: solid(kind, at: cell), base: layer.mesh, brush: brush, sheet: sheet, tileLength: tileLength, isMirrored: isMirrored))
    }

    /// Draws the footprint from the first cell to the one under the finger.
    func moveFootprint(from start: SIMD3<Int>, height: Float, _ touch: CanvasTouch) {
        guard var draft else { return }
        let length = draft.tileLength, floor = SIMD3<Float>(start) * length
        guard let distance = touch.ray.distance(toPlaneAt: floor, normal: .up) else { return }
        let point = touch.ray.point(at: distance) / length + 1e-3
        let limit = SIMD3<Float>(repeating: 47)
        let way = SIMD3<Int>(simd_clamp(point.rounded(.down) - SIMD3<Float>(start), -limit, limit))
        let low = SIMD3(min(way.x, 0), 0, min(way.z, 0))
        draft.solid.origin = SIMD3<Float>(start &+ low) * length
        draft.solid.size = SIMD3(Float(abs(way.x) + 1), height, Float(abs(way.z) + 1))
        if way.x != 0 || way.z != 0 { draft.solid.turns = Self.turns(of: draft.solid.kind, along: way) }
        dragLabel = "\(abs(way.x) + 1) × \(abs(way.z) + 1)"
        guard draft.solid != self.draft?.solid else { return }
        show(draft)
    }

    /// Ramps and stairs go up the way they were drawn. Roofs and arches follow the longer side.
    private static func turns(of kind: SolidKind, along way: SIMD3<Int>) -> Int {
        let isDeep = abs(way.z) > abs(way.x)
        switch kind {
        case .ramp, .stairs: return isDeep ? (way.z < 0 ? 0 : 2) : (way.x > 0 ? 3 : 1)
        case .roof, .arch: return isDeep ? 1 : 0
        default: return 0
        }
    }

    /// Puts a shape into the model it was placed in, instead of what it looked like before.
    private func show(_ draft: SolidDraft) {
        var mesh = draft.base
        add(draft.solid, of: draft, to: &mesh)
        if draft.isMirrored {
            var other = draft.solid
            other.origin.x = -other.origin.x - other.size.x * draft.tileLength
            if other.kind == .box { add(other, of: draft, to: &mesh) } else { join(draft, mirrored: true, to: &mesh) }
        }
        editor.changeMesh { $0 = mesh }
        self.draft = draft
        if let revision = editor.activeLayer?.mesh.revision { knownDrafts.set(draft, for: revision) }
        solidOptions[draft.solid.kind, default: SolidOptions(draft.solid.kind)].size = draft.solid.size
        solidOptions[draft.solid.kind]?.detail = draft.solid.detail
        solidOptions[draft.solid.kind]?.turns = draft.solid.turns
    }

    private func add(_ solid: Solid, of draft: SolidDraft, to mesh: inout Mesh) {
        let length = draft.tileLength, corner = solid.origin / length
        // Boxes of whole tiles melt into other blocks.
        let isWhole = simd_distance(solid.size, solid.size.rounded(.toNearestOrAwayFromZero)) < 1e-3
            && simd_distance(corner, corner.rounded(.toNearestOrAwayFromZero)) < 1e-3
        guard solid.kind == .box, isWhole else { return join(draft, mirrored: false, to: &mesh) }
        let brush = draft.brush, tileSize = draft.sheet.tileSize
        mesh.addBlocks(at: solid.origin, count: SIMD3<Int>(solid.size.rounded(.toNearestOrAwayFromZero)), size: length, uv: { side, cell in
            let noise = brush.noise(at: SIMD3(Float(cell.x), Float(cell.y), 0) + SIMD3<Float>(side.step) * 100 + corner)
            return brush.corners(cell: brush.cell(cell, on: side), tileSize: tileSize, noise: noise)
        }, sheet: draft.sheet.id)
    }

    private func join(_ draft: SolidDraft, mirrored isMirrored: Bool, to mesh: inout Mesh) {
        var shape = draft.solid.mesh(brush: draft.brush, sheet: draft.sheet, tileLength: draft.tileLength)
        if isMirrored {
            shape.updateVertices(shape.vertices.indices) { _, vertex in vertex.position.x = -vertex.position.x }
            shape.flip(Set(shape.faces.indices))
        }
        var builder = MeshBuilder(mesh)
        builder.join(shape)
        mesh = builder.mesh
    }

    // MARK: Adjusting

    /// Sides that face the viewer, and always the top.
    func solidHandles(_ camera: OrbitCamera) -> [SolidHandle] {
        guard let draft else { return [] }
        let middle = draft.solid.origin + draft.solid.size * draft.tileLength / 2, viewer = camera.directionToViewer(from: middle)
        return [SolidHandle(axis: 1, isUpper: true)] + [0, 2].compactMap { axis in
            abs(viewer[axis]) > 0.2 ? SolidHandle(axis: axis, isUpper: viewer[axis] > 0) : nil
        }
    }

    /// Handles float in front of the sides they belong to.
    func place(of handle: SolidHandle, on draft: SolidDraft, _ camera: OrbitCamera, _ size: CGSize) -> SIMD3<Float> {
        let extent = draft.solid.size * draft.tileLength
        let side = draft.solid.origin + extent / 2 + handle.direction * extent / 2
        return side + handle.direction * 40 * camera.unitsPerPoint(at: side, in: size)
    }

    func solidHandle(at touch: CanvasTouch) -> SolidHandle? {
        guard let draft else { return nil }
        var best: (handle: SolidHandle, gap: CGFloat)?
        for handle in solidHandles(touch.camera) {
            let tip = place(of: handle, on: draft, touch.camera, touch.size)
            let side = tip - handle.direction * 40 * touch.camera.unitsPerPoint(at: tip, in: touch.size)
            for share in [Float(0.5), 1, 1.4] {
                guard let place = touch.camera.project(simd_mix(side, tip, SIMD3(repeating: share)), in: touch.size) else { continue }
                let gap = hypot(place.x - touch.location.x, place.y - touch.location.y)
                if gap < best?.gap ?? 30 { best = (handle, gap) }
            }
        }
        return best?.handle
    }

    func resize(_ handle: SolidHandle, from start: SIMD3<Float>, ray: Ray, draft old: SolidDraft, _ touch: CanvasTouch) {
        let direction = handle.direction, length = old.tileLength
        guard let a = ray.parameter(alongAxis: direction, through: start), let b = touch.ray.parameter(alongAxis: direction, through: start) else { return }
        let step = placingStep / length
        var size = old.solid.size[handle.axis] + (b - a) / length
        size = min(max(step > 0 ? (size / step).rounded() * step : size, step > 0 ? step : 0.05), 48)
        var next = old
        next.solid.size[handle.axis] = size
        if !handle.isUpper { next.solid.origin[handle.axis] -= (size - old.solid.size[handle.axis]) * length }
        dragLabel = label(for: next.solid.size)
        guard next.solid != draft?.solid else { return }
        show(next)
    }

    private func label(for size: SIMD3<Float>) -> String {
        [size.x, size.y, size.z].map { Double($0).formatted(.number.precision(.fractionLength(0...2))) }.joined(separator: " × ")
    }

    // MARK: Options in the bar

    /// Changes the shape that was just placed, or how the next one will look.
    private func adjust(_ kind: SolidKind, _ change: (inout Solid) -> Void) {
        if var draft, draft.solid.kind == kind {
            change(&draft.solid)
            show(draft)
        } else {
            var solid = solid(kind, at: .zero)
            change(&solid)
            solidOptions[kind, default: SolidOptions(kind)].size = solid.size
            solidOptions[kind]?.detail = solid.detail
            solidOptions[kind]?.turns = solid.turns
        }
    }

    func turnSolid(_ kind: SolidKind) {
        adjust(kind) { solid in
            solid.turns = (solid.turns + 3) % 4
            // Turns around the corner where it stands, so that it stays on the grid.
            (solid.size.x, solid.size.z) = (solid.size.z, solid.size.x)
        }
    }

    func setDetail(_ detail: Int, of kind: SolidKind) {
        guard let range = kind.detail else { return }
        adjust(kind) { $0.detail = min(max(detail, range.lowerBound), range.upperBound) }
    }

    func removeDraft() {
        guard let draft else { return }
        self.draft = nil
        editor.changeMesh { $0 = draft.base }
    }
}
