import SwiftUI
import simd

/// How the next shape of a kind will be made. Follows what was adjusted last.
struct SolidOptions {
    /// Width, height and depth of what a tap places.
    var size: SIMD3<Float>
    /// How high a shape is after its footprint was drawn.
    var height: Float
    var detail: Int
    var turns = 0

    init(_ kind: SolidKind) {
        size = kind.standardSize
        height = size.y
        detail = kind.standardDetail
    }
}

/// The spot on the ground or on the model where a shape begins.
struct Footing {
    /// Which side of things was touched. Shapes stand on it.
    var side: BlockSide
    /// The cell in front of the surface.
    var cell: SIMD3<Int>
    /// Where the surface is along the axis of its side, in tiles.
    var base: Float
    /// Where it was touched, in tiles.
    var place: SIMD3<Float>
}

/// A shape that was just placed, with the model as it was before.
struct SolidDraft {
    var solid: Solid
    /// Where the shape grows when it is pulled up.
    var side: BlockSide
    var base: Mesh
    var brush: TileBrush
    var sheet: Sheet
    var tileLength: Float
    var isMirrored: Bool
    /// The footprint was drawn or fitted for this one place. Shapes placed with a tap stand for the next ones too.
    var isDrawn = false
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

    // MARK: Finding a place

    /// Where a new shape goes: onto the surface that was touched, or on the floor. Shapes that stay upright stand in
    /// front of walls instead of lying on them.
    func footing(for touch: CanvasTouch, staysUpright: Bool) -> Footing? {
        let length = tileLength, floor = WorkPlane().hit(touch.ray)
        if let hit = hit(touch), hit.distance < (floor.map { simd_distance($0, touch.ray.origin) } ?? .infinity) + length * 0.02 {
            let side = BlockSide(facing: hit.normal), place = hit.point / length
            let cell = SIMD3<Int>((place + side.direction * 0.5).rounded(.down))
            if staysUpright, side != .top { return Footing(side: .top, cell: cell, base: Float(cell.y), place: place) }
            // Slopes have no level of their own, so shapes on them begin with the cell.
            let isStraight = simd_abs(hit.normal).max() > 0.999
            let base = isStraight ? place[side.axis] : Float(cell[side.axis]) + (side.isPositive ? 0 : 1)
            return Footing(side: side, cell: cell, base: (base * 1024).rounded() / 1024, place: place)
        }
        guard let floor, simd_abs(floor).max() < 512 * length else { return nil }
        let place = floor / length
        return Footing(side: .top, cell: SIMD3(Int(place.x.rounded(.down)), 0, Int(place.z.rounded(.down))), base: 0, place: place)
    }

    /// The shape that a tap places.
    func solid(_ kind: SolidKind, for touch: CanvasTouch) -> Solid? {
        if let roof = roof(kind, touch) { return roof }
        return footing(for: touch, staysUpright: kind.staysUpright).map { solid(kind, at: $0, touch.camera) }
    }

    private func solid(_ kind: SolidKind, at footing: Footing, _ camera: OrbitCamera) -> Solid {
        if kind == .wall { return wall(from: footing, to: nil, height: options(for: kind).size.y, camera) }
        let options = options(for: kind), side = footing.side, size = side.lying(options.size)
        var origin = SIMD3<Float>(footing.cell)
        origin[side.axis] = side.isPositive ? footing.base : footing.base - size[side.axis]
        return Solid(
            kind: kind, origin: origin * tileLength, size: size, detail: options.detail, turns: options.turns, facing: kind == .box ? .top : side)
    }

    /// The shape over the cells between the start and another point of the same surface.
    private func solid(_ kind: SolidKind, from footing: Footing, to end: SIMD3<Float>, height: Float, _ camera: OrbitCamera) -> Solid {
        if kind == .wall { return wall(from: footing, to: end, height: height, camera) }
        let side = footing.side, limit = SIMD3<Float>(repeating: 47)
        var way = SIMD3<Int>(simd_clamp((end + 1e-3).rounded(.down) - SIMD3<Float>(footing.cell), -limit, limit))
        way[side.axis] = 0
        var origin = SIMD3<Float>(footing.cell &+ pointwiseMin(way, .zero)), size = SIMD3<Float>(pointwiseMax(way, .zero &- way) &+ 1)
        size[side.axis] = height
        origin[side.axis] = side.isPositive ? footing.base : footing.base - height
        return Solid(
            kind: kind, origin: origin * tileLength, size: size, detail: options(for: kind).detail, turns: Self.turns(of: kind, along: way),
            facing: kind == .box ? .top : side)
    }

    /// Ramps and stairs go up the way they were drawn. Roofs and openings follow the longer side.
    private static func turns(of kind: SolidKind, along way: SIMD3<Int>) -> Int {
        let isDeep = abs(way.z) > abs(way.x)
        switch kind {
        case .ramp, .stairs: return isDeep ? (way.z < 0 ? 0 : 2) : (way.x > 0 ? 3 : 1)
        case .roof, .arch, .frame: return isDeep ? 1 : 0
        default: return 0
        }
    }

    /// Walls stand on the line of the grid that is closest to where they begin, and look at the viewer.
    private func wall(from footing: Footing, to end: SIMD3<Float>?, height: Float, _ camera: OrbitCamera) -> Solid {
        let place = footing.place, options = options(for: .wall)
        let rest = simd_abs(place - place.rounded(.toNearestOrAwayFromZero)), way = (end ?? place) - place
        let isLevel = end == nil ? rest.z <= rest.x : abs(way.x) >= abs(way.z)
        let along = isLevel ? 0 : 2, across = 2 - along
        var origin = SIMD3<Float>(0, footing.base, 0), size = SIMD3<Float>(0, height, 0)
        let first = place[along].rounded(.down), last = min(max((place[along] + way[along]).rounded(.down), first - 47), first + 47)
        origin[along] = min(first, last)
        origin[across] = place[across].rounded()
        size[along] = end == nil ? max(options.size.x, 1) : abs(last - first) + 1
        let isBehind = camera.directionToViewer(from: origin * tileLength)[across] < 0
        return Solid(kind: .wall, origin: origin * tileLength, size: size, detail: 1, turns: (isLevel ? 0 : 1) + (isBehind ? 2 : 0))
    }

    /// A roof that covers the whole top of what was touched. Nil on the ground and on anything that is not on the grid.
    private func roof(_ kind: SolidKind, _ touch: CanvasTouch) -> Solid? {
        let length = tileLength
        guard kind.isRoof, let hit = hit(touch), hit.normal.y > 0.999, let bounds = editor.project.bounds,
              hit.point.y > bounds.min.y + length / 2 else { return nil }
        let points = hit.mesh.vertices(of: hit.mesh.flatArea(around: hit.face)).map { hit.mesh.position($0) / length }
        let low = points.reduce(points[0], simd_min), high = points.reduce(points[0], simd_max), size = high - low
        guard simd_distance(low, low.rounded(.toNearestOrAwayFromZero)) < 0.02, simd_distance(high, high.rounded(.toNearestOrAwayFromZero)) < 0.02,
              max(size.x, size.z) <= 24, min(size.x, size.z) >= 1 else { return nil }
        return Solid(
            kind: kind, origin: low.rounded(.toNearestOrAwayFromZero) * length,
            size: SIMD3(size.x, max(min(size.x, size.z) / 2, 1), size.z).rounded(.toNearestOrAwayFromZero),
            detail: options(for: kind).detail, turns: kind == .roof && size.z > size.x ? 1 : 0)
    }

    // MARK: Placing

    func beginSolid(_ kind: SolidKind, _ touch: CanvasTouch) {
        if let draft, let handle = solidHandle(at: touch) {
            editor.beginChange()
            stroke = .resize(
                handle, start: place(of: handle, on: draft, touch.camera, touch.size), ray: touch.ray, draft: draft, MeshBuilder(draft.base))
            return
        }
        draft = nil
        guard let footing = footing(for: touch, staysUpright: kind.staysUpright), let sheet = editor.activeSheet,
              let layer = editor.activeLayer, layer.isEditable else { return }
        editor.beginChange()
        noteTile()
        let roof = roof(kind, touch), builder = MeshBuilder(layer.mesh)
        stroke = .footprint(footing, builder)
        show(SolidDraft(
            solid: roof ?? solid(kind, at: footing, touch.camera), side: footing.side, base: layer.mesh, brush: brush, sheet: sheet,
            tileLength: tileLength, isMirrored: isMirrored, isDrawn: roof != nil), over: builder)
    }

    /// Draws the footprint from the first cell to the one under the finger.
    func moveFootprint(from footing: Footing, over builder: MeshBuilder, _ touch: CanvasTouch) {
        guard var draft else { return }
        var level = footing.place
        level[footing.side.axis] = footing.base
        guard let distance = touch.ray.distance(toPlaneAt: level * draft.tileLength, normal: footing.side.direction) else { return }
        let end = touch.ray.point(at: distance) / draft.tileLength, kind = draft.solid.kind
        let next = solid(kind, from: footing, to: end, height: options(for: kind).height, touch.camera)
        // A finger that only trembles leaves the shape that the touch placed.
        let isOneCell = next.size.max() <= 1 || kind != .wall && footing.side.standing(next.size).x * footing.side.standing(next.size).z <= 1
        if dragLabel == nil, isOneCell { return }
        dragLabel = label(for: next.size, without: kind == .wall ? 1 : footing.side.axis)
        guard next != draft.solid else { return }
        draft.solid = next
        draft.isDrawn = true
        show(draft, over: builder)
    }

    /// Puts a shape into the model it was placed in, instead of what it looked like before.
    private func show(_ draft: SolidDraft, over builder: MeshBuilder) {
        var builder = builder
        add(draft.solid, of: draft, to: &builder)
        if draft.isMirrored {
            var other = draft.solid
            other.origin.x = -other.origin.x - other.size.x * draft.tileLength
            if other.kind == .box { add(other, of: draft, to: &builder) } else { join(draft, mirrored: true, to: &builder) }
        }
        let mesh = builder.mesh
        editor.changeMesh { $0 = mesh }
        self.draft = draft
        if case .none = stroke { remember() }

        var options = options(for: draft.solid.kind)
        let size = draft.solid.kind == .wall ? SIMD3(max(draft.solid.size.x, draft.solid.size.z), draft.solid.size.y, 0) : draft.side.standing(draft.solid.size)
        if draft.isDrawn { options.height = size.y } else { (options.size, options.turns) = (size, draft.solid.turns) }
        options.detail = draft.solid.detail
        solidOptions[draft.solid.kind] = options
    }

    private func add(_ solid: Solid, of draft: SolidDraft, to builder: inout MeshBuilder) {
        let length = draft.tileLength, corner = solid.origin / length
        // Boxes of whole tiles melt into other blocks.
        let isWhole = simd_distance(solid.size, solid.size.rounded(.toNearestOrAwayFromZero)) < 1e-3
            && simd_distance(corner, corner.rounded(.toNearestOrAwayFromZero)) < 1e-3
        guard solid.kind == .box, isWhole else { return join(draft, mirrored: false, to: &builder) }
        let brush = draft.brush, tileSize = draft.sheet.tileSize
        builder.addBlocks(at: solid.origin, count: SIMD3<Int>(solid.size.rounded(.toNearestOrAwayFromZero)), size: length, uv: { side, cell in
            let noise = brush.noise(at: SIMD3(Float(cell.x), Float(cell.y), 0) + side.direction * 100 + corner)
            return brush.corners(cell: brush.cell(cell, on: side), tileSize: tileSize, noise: noise)
        }, sheet: draft.sheet.id)
    }

    private func join(_ draft: SolidDraft, mirrored isMirrored: Bool, to builder: inout MeshBuilder) {
        var shape = draft.solid.mesh(brush: draft.brush, sheet: draft.sheet, tileLength: draft.tileLength)
        if isMirrored {
            shape.updateVertices(shape.vertices.indices) { _, vertex in vertex.position.x = -vertex.position.x }
            shape.flip(Set(shape.faces.indices))
        }
        builder.join(shape)
    }

    // MARK: Adjusting

    /// The way up, and the sides that face the viewer. Walls can be made longer at both ends.
    func solidHandles(_ camera: OrbitCamera) -> [SolidHandle] {
        guard let draft else { return [] }
        let size = draft.solid.size, viewer = camera.directionToViewer(from: draft.solid.origin + size * draft.tileLength / 2)
        return (0..<3).filter { size[$0] > 0 }.flatMap { axis -> [SolidHandle] in
            if axis == draft.side.axis { return [SolidHandle(axis: axis, isUpper: draft.side.isPositive)] }
            if draft.solid.kind == .wall { return [SolidHandle(axis: axis, isUpper: false), SolidHandle(axis: axis, isUpper: true)] }
            return abs(viewer[axis]) > 0.2 ? [SolidHandle(axis: axis, isUpper: viewer[axis] > 0)] : []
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

    func resize(_ handle: SolidHandle, from start: SIMD3<Float>, ray: Ray, draft old: SolidDraft, over builder: MeshBuilder, _ touch: CanvasTouch) {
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
        show(next, over: builder)
    }

    private func label(for size: SIMD3<Float>, without axis: Int? = nil) -> String {
        (0..<3).filter { $0 != axis && size[$0] > 0 }.map { Double(size[$0]).formatted(.number.precision(.fractionLength(0...2))) }.joined(separator: " × ")
    }

    // MARK: Options in the bar

    /// Changes the shape that was just placed, or how the next one will look.
    private func adjust(_ kind: SolidKind, _ change: (inout Solid) -> Void) {
        if var draft, draft.solid.kind == kind {
            change(&draft.solid)
            show(draft, over: MeshBuilder(draft.base))
        } else {
            var options = options(for: kind), solid = Solid(kind: kind, origin: .zero, size: options.size, detail: options.detail, turns: options.turns)
            change(&solid)
            (options.size, options.detail, options.turns) = (solid.size, solid.detail, solid.turns)
            solidOptions[kind] = options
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

    /// What the bar shows for a kind: sides, segments or steps.
    func detailCount(of kind: SolidKind) -> Int {
        let options = options(for: kind)
        return (draft?.solid ?? Solid(kind: kind, origin: .zero, size: options.size, detail: options.detail)).count
    }

    func removeDraft() {
        guard let draft else { return }
        self.draft = nil
        editor.changeMesh { $0 = draft.base }
    }
}
