import SwiftUI
import simd

/// How the next shape of a kind will be made. Follows what was adjusted last.
struct SolidOptions: Codable, Equatable {
    /// Width, height and depth of what a tap places.
    var size: SIMD3<Float>
    /// How high a shape is after its footprint was drawn.
    var height: Float
    var detail: Int
    var turns = 0

    init(_ kind: SolidKind, tileSize: Int = 16) {
        size = kind.standardSize
        height = size.y
        detail = kind == .sprite ? Self.spriteDepth(tileSize: tileSize) : kind.standardDetail
    }

    /// Thick enough not to look like paper, and still flat.
    nonisolated static func spriteDepth(tileSize: Int) -> Int { tileSize <= 8 ? 1 : max(tileSize / 16, 2) }
}

/// The spot on the ground or on the model where a shape begins.
struct Footing {
    /// Which side of things was touched. Shapes stand on it.
    var side: BlockSide
    /// The corner of the tile in front of the surface that a tap would fill, in tiles.
    var cell: SIMD3<Float>
    var grid = BuildGrid()
    /// Where the surface is along the axis of its side, in tiles.
    var base: Float
    /// Where it was touched, in tiles.
    var place: SIMD3<Float>
    /// The side of a wall or of an upright plane that something stands in front of.
    var wall: BlockSide?

    /// The side that a drag moves along.
    var drawn: BlockSide { wall ?? side }
}

/// A shape that can be adjusted.
struct SolidDraft {
    var shape: LayerShape
    /// What it was added to. A layer that is a shape has nothing else in it.
    var base = Mesh()
    /// The footprint was drawn or fitted for this one place. Shapes placed with a tap stand for the next ones too.
    var isDrawn = false

    var solid: Solid { shape.solid }
    var tileLength: Float { shape.tileLength }
    /// The part of the space that it takes up, from corner to corner.
    var extent: SIMD3<Float> { solid.size * tileLength }

    /// Where a point of its own space is in the scene.
    func place(_ point: SIMD3<Float>) -> SIMD3<Float> { shape.placement.matrix.transform(point: point) }
    /// Where one of its axes points in the scene, and how much longer things are along it there.
    func way(_ axis: Int) -> (direction: SIMD3<Float>, stretch: Float) {
        let column = shape.placement.matrix[axis].xyz, length = max(simd_length(column), 1e-6)
        // Turning leaves tiny errors behind, and whole tiles have to stay whole.
        return (column / length, abs(length - 1) < 1e-5 ? 1 : length)
    }
}

/// A side of a shape that can be dragged.
struct SolidHandle: Equatable {
    var axis: Int
    var isUpper: Bool

    var sign: Float { isUpper ? 1 : -1 }
    /// Where it points on something that stands along the axes.
    var direction: SIMD3<Float> {
        var result = SIMD3<Float>.zero
        result[axis] = sign
        return result
    }
}

extension ModelingController {
    func options(for kind: SolidKind) -> SolidOptions { solidOptions[kind] ?? SolidOptions(kind, tileSize: editor.activeSheet?.plainTileSize ?? 16) }

    // MARK: Finding a place

    /// Where a new shape goes: onto the surface that was touched, or on the plane in use. Shapes that stay upright stand
    /// in front of walls instead of lying on them.
    func footing(for touch: CanvasTouch, staysUpright: Bool) -> Footing? {
        let length = tileLength, ground = ground(for: touch)
        if let hit = surface(at: touch, inFrontOf: ground?.point) {
            return footing(at: hit.point / length, normal: hit.normal, staysUpright: staysUpright)
        }
        guard let ground else { return nil }
        // Shapes grow toward the viewer, but nothing hangs below the floor.
        let faces = ground.plane.orientation == .floor || dot(ground.plane.normal, touch.camera.directionToViewer(from: ground.point)) >= 0
        return footing(at: ground.point / length, normal: ground.plane.normal * (faces ? 1 : -1), staysUpright: staysUpright)
    }

    private func footing(at place: SIMD3<Float>, normal: SIMD3<Float>, staysUpright: Bool) -> Footing {
        let side = BlockSide(facing: normal), grid = grid, cell = grid.tile(place + side.direction * 0.5)
        if staysUpright, side != .top { return Footing(side: .top, cell: cell, grid: grid, base: cell.y, place: place, wall: side) }
        // Slopes have no level of their own, so shapes on them begin with the cell.
        let isStraight = simd_abs(normal).max() > 0.999
        let base = isStraight ? place[side.axis] : cell[side.axis] + (side.isPositive ? 0 : 1)
        return Footing(side: side, cell: cell, grid: grid, base: (base * 1024).rounded() / 1024, place: place)
    }

    /// The shape that a tap places.
    func solid(_ kind: SolidKind, for touch: CanvasTouch) -> Solid? {
        if let roof = roof(kind, touch) { return roof }
        return footing(for: touch, staysUpright: kind.staysUpright).map { solid(kind, at: $0, touch.camera) }
    }

    private func solid(_ kind: SolidKind, at footing: Footing, _ camera: OrbitCamera) -> Solid {
        let options = options(for: kind)
        if kind == .sprite { return sprite(at: footing, camera) }
        if kind == .wall { return wall(from: footing, to: nil, height: options.size.y, camera) }
        var turns = options.turns, standing = options.size
        if let wall = footing.wall, kind.facesViewer, turns % 2 != (wall.axis == 0 ? 1 : 0) {
            turns = wall.axis == 0 ? 1 : 0
            (standing.x, standing.z) = (standing.z, standing.x)
        }
        let size = footing.side.lying(standing)
        var origin = footing.cell
        origin[footing.side.axis] = footing.side.isPositive ? footing.base : footing.base - size[footing.side.axis]
        if let wall = footing.wall, !wall.isPositive { origin[wall.axis] += 1 - size[wall.axis] }
        return Solid(
            kind: kind, origin: origin * tileLength, size: size, detail: options.detail, turns: turns, facing: kind == .box ? .top : footing.side)
    }

    /// The shape over the cells between the start and another point of the same surface.
    ///
    /// On a surface this is the footprint, and the shape gets its height afterwards. Shapes that stay upright are drawn
    /// with width and height when they stand in front of a wall or on an upright plane.
    private func solid(_ kind: SolidKind, from footing: Footing, to end: SIMD3<Float>, _ camera: OrbitCamera) -> Solid {
        let options = options(for: kind)
        if kind == .sprite { return sprite(at: footing.moved(to: end), camera) }
        if kind == .wall { return wall(from: footing, to: end, height: options.height, camera) }
        let drawn = footing.drawn, grid = footing.grid, limit = SIMD3<Float>(repeating: 47), first = grid.cell(footing.place)
        // From cell to cell.
        var way = SIMD3<Int>(simd_clamp(((grid.cell(end + 1e-3) - first) / grid.size).rounded(.toNearestOrAwayFromZero), -limit, limit))
        way[drawn.axis] = 0
        let depth = footing.wall == nil ? options.height : 1, base = footing.wall == nil ? footing.base : grid.line(footing.place[drawn.axis])
        var origin = first + SIMD3<Float>(pointwiseMin(way, .zero)) * grid.size, size = SIMD3<Float>(pointwiseMax(way, .zero &- way) &+ 1) * grid.size
        size[drawn.axis] = depth
        origin[drawn.axis] = drawn.isPositive ? base : base - depth
        return Solid(
            kind: kind, origin: origin * tileLength, size: size, detail: options.detail,
            turns: Self.turns(of: kind, along: way, isDeep: footing.wall.map { $0.axis == 0 } ?? (abs(way.z) > abs(way.x))),
            facing: kind == .box ? .top : footing.side)
    }

    /// Ramps and stairs go up the way they were drawn. Roofs and openings follow the longer side.
    static func turns(of kind: SolidKind, along way: SIMD3<Int>, isDeep: Bool) -> Int {
        switch kind {
        case .ramp, .stairs: isDeep ? (way.z < 0 ? 0 : 2) : (way.x > 0 ? 3 : 1)
        case .roof, .arch, .frame: isDeep ? 1 : 0
        default: 0
        }
    }

    /// On the floor, walls stand on the line of the grid that is closest to where they begin, and look at the viewer.
    /// On an upright plane they are drawn in the plane itself, from corner to corner.
    private func wall(from footing: Footing, to end: SIMD3<Float>?, height: Float, _ camera: OrbitCamera) -> Solid {
        let place = footing.place, way = (end ?? place) - place, options = options(for: .wall), grid = footing.grid
        let rest = simd_abs(place - grid.line(place))
        let across = footing.wall?.axis ?? ((end == nil ? rest.z <= rest.x : abs(way.x) >= abs(way.z)) ? 2 : 0), along = 2 - across
        let first = grid.cell(place), limit = SIMD3<Float>(repeating: 47 * grid.size)
        let last = simd_clamp(grid.cell(place + way + 1e-3), first - limit, first + limit)
        var origin = simd_min(first, last), size = simd_max(first, last) - origin + grid.size
        if end == nil { (origin[along], size[along]) = (grid.tile(place)[along], max(options.size.x, 1)) }
        if footing.wall == nil || end == nil { (origin.y, size.y) = (footing.base, height) }
        (origin[across], size[across]) = (grid.line(place[across]), 0)
        let isBehind = footing.wall.map { !$0.isPositive } ?? (camera.directionToViewer(from: origin * tileLength)[across] < 0)
        return Solid(kind: .wall, origin: origin * tileLength, size: size, detail: 1, turns: (across == 2 ? 0 : 1) + (isBehind ? 2 : 0))
    }

    /// A roof that covers the whole top of what was touched. Nil on the ground and on anything that is not on the grid.
    private func roof(_ kind: SolidKind, _ touch: CanvasTouch) -> Solid? {
        let length = tileLength
        guard kind.isRoof, let hit = sceneHit(touch), hit.normal.y > 0.999, let bounds = hit.mesh.bounds,
              hit.point.y > bounds.min.y + length / 2 else { return nil }
        let points = hit.mesh.vertices(of: hit.seen.flatArea(around: hit.face)).map { hit.mesh.position($0) / length }
        let low = points.reduce(points[0], simd_min), high = points.reduce(points[0], simd_max), size = high - low, grid = grid
        guard grid.holds(low), grid.holds(high), max(size.x, size.z) <= 24, min(size.x, size.z) >= min(grid.size, 1) - 0.02 else { return nil }
        return Solid(
            kind: kind, origin: grid.line(low) * length, size: grid.line(SIMD3(size.x, max(min(size.x, size.z) / 2, grid.size), size.z)),
            detail: options(for: kind).detail, turns: kind == .roof && size.z > size.x ? 1 : 0)
    }

    // MARK: Placing

    /// Whether the tool in hand gives every shape a layer of its own. All shapes of a collision are in the same one.
    var makesShapeLayers: Bool { tool.solid != nil && !editsCollision }

    /// The shape that has handles right now: the layer in hand, as long as the tool for it is in hand as well, or the last one in a collision.
    var draft: SolidDraft? {
        guard let kind = tool.solid else { return nil }
        guard makesShapeLayers else { return placedShape }
        guard let layer = editor.activeLayer, layer.isEditable, layer.id != restingShape, let shape = layer.shape, shape.solid.kind == kind, editor.project.activeObject.isVisible,
              // Pixels that are cut out have to be there for that.
              kind != .sprite || editor.project.sheet(shape.sheet)?.tileSize == shape.tileSize else { return nil }
        return SolidDraft(shape: shape, isDrawn: layer.id == drawnShape)
    }

    /// The tool for the shape in hand, or else for the kind that was used last.
    var nextShape: ModelTool {
        guard let layer = editor.activeLayer, layer.isEditable, !layer.isCollision, let shape = layer.shape else { return shape }
        return .solid(shape.solid.kind)
    }

    /// With the tool for shapes in hand, another shape that somebody goes on with has its handles right away.
    func followShape() {
        restingShape = nil
        if makesShapeLayers, !editor.isInsideChange, case let next = nextShape, editor.activeLayer?.shape != nil, next != tool { tool = next }
    }

    func beginSolid(_ kind: SolidKind, _ touch: CanvasTouch) {
        guard makesShapeLayers || canChange() else { return }
        // Nobody would see a new layer in there.
        if makesShapeLayers, !editor.project.activeObject.isVisible, !editor.addsOnItsOwn, editor.heldFolder == nil { return editor.notice = Editor.Notice(text: "This layer is hidden", symbol: "eye.slash") }
        if let draft, let handle = solidHandle(at: touch) {
            editor.beginChange(tool.stepName)
            stroke = .resize(
                handle, start: place(of: handle, on: draft, touch.camera, touch.size), ray: touch.ray, draft: draft, builder(on: draft.base))
            return
        }
        placedShape = nil
        guard let footing = footing(for: touch, staysUpright: kind.staysUpright), let sheet = editor.activeSheet else { return }
        if kind == .sprite, sheet.body(of: brush, depth: 1).isEmpty { return editor.notice = .emptyTile }
        editor.beginChange(tool.stepName)
        noteTile()
        drawingPlane.lastPlace = footing.place * tileLength
        // All of this looks at what was in hand before.
        let roof = roof(kind, touch), solid = roof ?? solid(kind, at: footing, touch.camera), isFirst = editor.projectBeforeChange.activeObject.isEmpty, mirror = mirror
        if makesShapeLayers { editor.addShapeLayer(named: String(localized: kind.title)) }
        guard let layer = editor.activeLayer, layer.isEditable else { return }
        var shape = LayerShape(solid, side: footing.side, brush: brush, sheet: sheet, tileLength: tileLength, mirror: mirror)
        if let mirror, isFirst, mirror.axes.contains(1), solid.size.y > 0 { shape.carry(mirror) }
        let builder = builder(on: layer.mesh)
        stroke = .footprint(footing, builder)
        show(SolidDraft(shape: shape, base: layer.mesh, isDrawn: roof != nil), over: builder)
    }

    /// Draws the shape from the first cell to the one under the finger.
    func moveFootprint(from footing: Footing, over builder: MeshBuilder, _ touch: CanvasTouch) {
        guard var draft else { return }
        guard let distance = touch.ray.distance(toPlaneAt: footing.place * draft.tileLength, normal: footing.drawn.direction) else { return }
        let end = touch.ray.point(at: distance) / draft.tileLength, kind = draft.solid.kind
        let next = solid(kind, from: footing, to: end, touch.camera)
        // What a drag does not decide: the height above a surface, and the depth in front of a wall.
        let given = kind == .wall ? (footing.wall == nil ? 1 : nil) : footing.drawn.axis
        // A finger that only trembles leaves the shape that the touch placed. Sprites are as large as they are, so they follow the finger.
        if kind != .sprite, dragLabel == nil, (0..<3).allSatisfy({ $0 == given || next.size[$0] <= footing.grid.size * 1.01 }) { return }
        if kind != .sprite { dragLabel = label(for: next.size, without: given) }
        guard next != draft.solid else { return }
        draft.shape.change { $0 = next }
        draft.isDrawn = true
        show(draft, over: builder)
    }

    /// Makes the tiles of a shape anew. In a collision, they are added to the others that were there before.
    func show(_ draft: SolidDraft, over builder: MeshBuilder) {
        let shape = draft.shape, sheet = editor.project.sheet(shape.sheet)
        if editsCollision {
            var builder = builder
            shape.add(to: &builder, on: sheet, staysApart: true)
            show(builder)
            placedShape = draft
        } else if let id = editor.activeLayer?.id {
            let mesh = shape.mesh(on: sheet)
            editor.isolation.tell(mesh.faces.map { _ in false }, about: mesh)
            editor.change { project in
                guard let index = project.layerIndex(id) else { return }
                (project.layers[index].shape, project.layers[index].mesh) = (shape, mesh)
            }
            (drawnShape, restingShape) = (draft.isDrawn ? id : nil, nil)
        }
        // The mirror that people see goes up along with the top that it sits on.
        if editor.mirror.isOn, shape.carriesMirror, shape.placement.matrix == .identity, let mirror = shape.mirror { _ = editor.mirror.rest(at: mirror.place.y) }
        if !isDrawing { remember() }

        var options = options(for: draft.solid.kind)
        guard draft.solid.kind != .sprite else {
            options.detail = draft.solid.detail
            // Small tiles start thinner, so only what somebody has changed counts for the next sheet.
            return solidOptions[.sprite] = options == SolidOptions(.sprite, tileSize: shape.tileSize) ? nil : options
        }
        let size = draft.solid.kind == .wall ? SIMD3(max(draft.solid.size.x, draft.solid.size.z), draft.solid.size.y, 0) : shape.side.standing(draft.solid.size)
        if draft.isDrawn { options.height = max(size.y, options.height > 0 ? 1 : 0) } else { (options.size, options.turns) = (size, draft.solid.turns) }
        options.detail = draft.solid.detail
        solidOptions[draft.solid.kind] = options
    }

    // MARK: Adjusting

    /// The way up, and the sides that face the viewer. Walls can be made longer at both ends.
    func solidHandles(_ camera: OrbitCamera) -> [SolidHandle] {
        guard let draft else { return [] }
        let size = draft.solid.size, side = draft.shape.side, viewer = camera.directionToViewer(from: draft.place(draft.solid.origin + draft.extent / 2))
        return (0..<3).filter { size[$0] > 0 && (draft.solid.kind != .sprite || $0 == draft.solid.depthAxis) }.flatMap { axis -> [SolidHandle] in
            if axis == side.axis { return [SolidHandle(axis: axis, isUpper: side.isPositive)] }
            if draft.solid.kind == .wall { return [SolidHandle(axis: axis, isUpper: false), SolidHandle(axis: axis, isUpper: true)] }
            let share = dot(draft.way(axis).direction, viewer)
            return abs(share) > 0.2 ? [SolidHandle(axis: axis, isUpper: share > 0)] : []
        }
    }

    /// Handles float in front of the sides they belong to.
    func place(of handle: SolidHandle, on draft: SolidDraft, _ camera: OrbitCamera, _ size: CGSize) -> SIMD3<Float> {
        var middle = draft.solid.origin + draft.extent / 2
        middle[handle.axis] += draft.extent[handle.axis] / 2 * handle.sign
        let side = draft.place(middle)
        return side + direction(of: handle, on: draft) * 40 * camera.unitsPerPoint(at: side, in: size)
    }

    /// Where a handle points in the scene.
    func direction(of handle: SolidHandle, on draft: SolidDraft) -> SIMD3<Float> { draft.way(handle.axis).direction * handle.sign }

    func solidHandle(at touch: CanvasTouch) -> SolidHandle? {
        guard let draft else { return nil }
        var best: (handle: SolidHandle, gap: CGFloat)?
        for handle in solidHandles(touch.camera) {
            let tip = place(of: handle, on: draft, touch.camera, touch.size)
            let side = tip - direction(of: handle, on: draft) * 40 * touch.camera.unitsPerPoint(at: tip, in: touch.size)
            for share in [Float(0.5), 1, 1.4] {
                guard let place = touch.camera.project(simd_mix(side, tip, SIMD3(repeating: share)), in: touch.size) else { continue }
                let gap = hypot(place.x - touch.location.x, place.y - touch.location.y)
                if gap < best?.gap ?? 30 { best = (handle, gap) }
            }
        }
        return best?.handle
    }

    func resize(_ handle: SolidHandle, from start: SIMD3<Float>, ray: Ray, draft old: SolidDraft, over builder: MeshBuilder, _ touch: CanvasTouch) {
        let direction = direction(of: handle, on: old), length = old.tileLength * old.way(handle.axis).stretch
        guard let a = ray.parameter(alongAxis: direction, through: start), let b = touch.ray.parameter(alongAxis: direction, through: start) else { return }
        let isSprite = old.solid.kind == .sprite, step = isSprite ? 1 / Float(old.shape.tileSize) : placingStep / length
        var size = old.solid.size[handle.axis] + (b - a) / length
        size = min(max(step > 0 ? (size / step).rounded() * step : size, step > 0 ? step : 0.05), isSprite ? 64 * step : max(48, old.solid.size[handle.axis]))
        var next = old
        next.shape.change { solid in
            solid.size[handle.axis] = size
            if !handle.isUpper { solid.origin[handle.axis] -= (size - old.solid.size[handle.axis]) * old.tileLength }
            if isSprite { solid.detail = Int((size / step).rounded()) }
        }
        dragLabel = isSprite ? "\(next.solid.detail) px" : label(for: next.solid.size)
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
            draft.shape.change(change)
            adjust(to: draft)
        } else {
            var options = options(for: kind), solid = Solid(kind: kind, origin: .zero, size: options.size, detail: options.detail, turns: options.turns)
            change(&solid)
            (options.size, options.detail, options.turns) = (solid.size, solid.detail, solid.turns)
            solidOptions[kind] = options
        }
    }

    /// Shows the shape in hand in another way, as a step of its own.
    func adjust(to draft: SolidDraft) {
        inOneStep {
            show(draft, over: builder(on: draft.base))
            settleOrigin()
        }
    }

    func turnSolid(_ kind: SolidKind) {
        if kind == .sprite { return turnSprite() }
        adjust(kind) { solid in
            solid.turns = (solid.turns + 3) % 4
            // Turns around the corner where it stands, so that it stays on the grid.
            (solid.size.x, solid.size.z) = (solid.size.z, solid.size.x)
        }
    }

    func setDetail(_ detail: Int, of kind: SolidKind) {
        guard let range = kind.detail else { return }
        let detail = min(max(detail, range.lowerBound), range.upperBound)
        let tileSize = draft?.shape.tileSize ?? editor.activeSheet?.plainTileSize ?? 16, length = draft?.tileLength ?? tileLength
        adjust(kind) { if kind == .sprite { $0.setDepth(detail, tileSize: tileSize, tileLength: length) } else { $0.detail = detail } }
    }

    /// What the bar shows for a kind: sides, segments or steps.
    func detailCount(of kind: SolidKind) -> Int {
        let options = options(for: kind)
        return (draft?.solid ?? Solid(kind: kind, origin: .zero, size: options.size, detail: options.detail)).count
    }

    /// Takes the shape away that has handles right now. After that no other one has any, so that deleting once more does no harm.
    func removeDraft() {
        guard let draft, let layer = editor.activeLayer else { return }
        guard makesShapeLayers else {
            placedShape = nil
            return editor.changeMesh(.delete) { $0 = draft.base }
        }
        let tool = tool
        editor.delete(editor.project.activeObject.onlyLayer?.id == layer.id ? ModelSelection(objects: [editor.project.activeObjectID]) : ModelSelection(layers: [layer.id]))
        // Another kind of shape may be in hand now, and nobody has asked for that one.
        self.tool = tool
        restingShape = editor.activeLayer?.id
    }
}
