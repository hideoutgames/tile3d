import SwiftUI
import simd

/// Tiles that are being laid out on a plane.
struct TileStroke {
    var style: DrawStyle
    var plane: WorkPlane
    var camera: OrbitCamera
    /// Bottom left of the first tile on the plane.
    var origin: SIMD2<Float>
    /// From where the finger meets the plane to where the stroke began on the model.
    var offset: SIMD3<Float>
    /// How many tiles the finger was away from the first one when it began. On a coarse grid that can be a few.
    var grip = SIMD2<Int>.zero
    /// The model as it was, or with what was drawn so far when drawing freely.
    var builder: MeshBuilder
    var done: Set<SIMD2<Int>> = []
    var last = SIMD2<Int>.zero
    /// Cells with locked tiles in them, when the stroke began on one of these. The drawing without the tile there is kept until the first step.
    var locked: Set<SIMD2<Int>> = []
    var bare: MeshBuilder?
    /// Whether the stroke goes out over the rim of what is locked. Then new tiles only come beside it. Everywhere else they go on top.
    var isBeside = false
    /// How much later the pattern of the brush begins, so that it starts right beside what is locked.
    var shift = SIMD2<Int>.zero

    /// Whether the next cell on the way from the first one is free, for a rectangle in one of its two directions.
    private func leaves(toward cell: SIMD2<Int>) -> Bool {
        let across = SIMD2(cell.x.signum(), 0), up = SIMD2(0, cell.y.signum())
        let steps = switch style {
        case .free: ModelingController.line(from: .zero, to: SIMD3(cell, 0)).prefix(1).map { SIMD2($0.x, $0.y) }
        case .line: [abs(cell.x) >= abs(cell.y) ? across : up]
        case .rectangle: [across, up]
        }
        return steps.contains { $0 != .zero && !locked.contains($0) }
    }

    /// Finds out whether the way to a cell goes on beside what is locked, and where the pattern begins then. `cells` are all places on that way.
    mutating func decide(toward cell: SIMD2<Int>, _ cells: [SIMD2<Int>]) {
        isBeside = !locked.isEmpty && leaves(toward: cell)
        shift = .zero
        guard isBeside else { return }
        for axis in 0..<2 where cell[axis] > 0 && cells.allSatisfy({ $0[axis] != 0 || locked.contains($0) }) { shift[axis] = 1 }
    }
}

struct BlockStroke {
    var plane: WorkPlane
    /// The corner of the first block, in tiles. All others are counted from there.
    var origin: SIMD3<Float>
    /// How many blocks the finger was away from the first one when it began.
    var grip = SIMD3<Int>.zero
    var last = SIMD3<Int>.zero
    var builder: MeshBuilder
    var done: Set<SIMD3<Int>> = []
}

extension ModelingController {
    // MARK: Drawing plane

    /// The plane through a face. Faces that do not lie on the grid of the world start a grid of their own.
    private func plane(on face: Int, in mesh: Mesh, normal: SIMD3<Float>) -> WorkPlane {
        let points = mesh.positions(of: face)
        var plane = WorkPlane(facing: normal, through: points[0])
        if plane.orientation == .surface {
            let axes = Mesh.surfaceAxes(normal: normal)
            let left = points.map { dot($0 - points[0], axes.right) }.min()!, low = points.map { dot($0 - points[0], axes.up) }.min()!
            plane.origin += axes.right * left + axes.up * low
        } else {
            let length = tileLength, grid = grid, along = SIMD3<Float>(1, 1, 1) - simd_abs(plane.normal)
            let isOnGrid = points.contains { grid.holds($0 * along / length) }
            if !isOnGrid { plane.origin = points.dropFirst().reduce(points[0], simd_min) }
        }
        return plane
    }

    /// Keeps drawing in the plane of one tile, also where there is nothing yet.
    func alignPlane(to face: Int, in mesh: Mesh) {
        if case .draw = tool {} else { tool = .tile }
        drawingPlane.hold(plane(on: face, in: mesh, normal: mesh.normal(of: face)))
    }

    func choose(_ direction: DrawingPlane.Direction) {
        drawingPlane.choose(direction, editor.camera, step: editor.gridLength)
    }

    /// Where a touch meets the plane in use. There always is a place: a touch that goes past the floor into the sky meets
    /// an upright plane, and one that meets the floor in front of an upright plane brings that plane there.
    func ground(for touch: CanvasTouch) -> (plane: WorkPlane, point: SIMD3<Float>)? {
        let reach = max(touch.camera.distance * 6, 64 * tileLength)
        func hit(_ plane: WorkPlane) -> SIMD3<Float>? {
            plane.hit(touch.ray).flatMap { simd_distance($0, touch.camera.target) < reach ? $0 : nil }
        }
        let point = hit(plane)
        if plane.orientation == .front || plane.orientation == .side {
            if let floor = hit(WorkPlane()), touch.ray.origin.y > 0, point.map({ $0.y < 0 }) ?? true {
                return stand(plane, at: floor, step: editor.gridLength)
            }
        } else if point == nil, plane.orientation == .floor, drawingPlane.direction == .automatic {
            let upright = drawingPlane.upright(for: touch.camera, step: editor.gridLength)
            return hit(upright).map { (upright, $0) }
        }
        return point.map { (plane, $0) }
    }

    /// Moves a plane to where the finger is.
    private func stand(_ plane: WorkPlane, at point: SIMD3<Float>, step: Float) -> (plane: WorkPlane, point: SIMD3<Float>) {
        var moved = plane
        moved.move(to: point, step: step)
        let normal = moved.normal
        return (moved, point + normal * dot(moved.origin - point, normal))
    }

    /// The part of the scene in front of the plane under a finger. Things can stand on any object.
    func surface(at touch: CanvasTouch, inFrontOf ground: SIMD3<Float>?) -> Hit? {
        guard let hit = sceneHit(touch) else { return nil }
        let limit = ground.map { simd_distance($0, touch.ray.origin) } ?? .infinity
        return hit.distance < limit + tileLength * 0.02 ? hit : nil
    }

    /// Where a touch draws. What is seen under the finger decides: a surface in front of the plane is continued, and a
    /// plane in front of the model is used as it is.
    private func canvas(for touch: CanvasTouch) -> (plane: WorkPlane, point: SIMD3<Float>, layer: UUID?)? {
        let ground = ground(for: touch).map { (plane: $0.plane, point: $0.point, layer: nil as UUID?) }
        guard drawingPlane.direction != .surface, let hit = surface(at: touch, inFrontOf: ground?.point) else { return ground }
        let isSeenWell = dot(hit.normal, touch.camera.directionToViewer(from: hit.point)) > 0.3
        // A surface wins over the floor, and in a view from the side when it can be seen well. Someone who chose an
        // upright plane, or looks across the floor, wants to build upward from where the finger is.
        let wins = plane.orientation == .floor || drawingPlane.direction == .automatic && isSeenWell
        if wins { return (plane(on: hit.face, in: hit.mesh, normal: hit.normal), hit.point, hit.layer) }
        let place = stand(plane, at: hit.point, step: abs(dot(hit.normal, plane.normal)) > 0.999 ? 0 : placingStep)
        return (place.plane, place.point, hit.layer)
    }

    /// The cells of a stroke with locked tiles in the same plane, when it begins on one of them. A cell belongs to the tile in its middle.
    private func lockedCells(_ tiles: TileStroke, from layer: UUID?) -> Set<SIMD2<Int>> {
        let locked = visibleLayers.filter(\.isLocked), normal = tiles.plane.normal, length = tileLength, limit = SIMD2<Float>(repeating: 256)
        guard layer == nil || locked.contains(where: { $0.id == layer }) else { return [] }
        var cells: Set<SIMD2<Int>> = []
        for mesh in locked.map(\.mesh) {
            for face in mesh.faces where face.indices.allSatisfy({ abs(dot(mesh.position($0) - tiles.plane.origin, normal)) < length / 256 }) {
                let outline = face.indices.map { (tiles.plane.local(mesh.position($0), facing: tiles.camera) - tiles.origin) / length }
                let low = simd_max(outline.reduce(outline[0], simd_min) - 0.5, -limit).rounded(.up), high = simd_min(outline.reduce(outline[0], simd_max) - 0.5, limit)
                for y in stride(from: low.y, through: high.y, by: 1) {
                    for x in stride(from: low.x, through: high.x, by: 1) where Mesh.contains(SIMD2(x, y) + 0.5, in: outline) { cells.insert(SIMD2(Int(x), Int(y))) }
                }
            }
        }
        return cells.contains(.zero) ? cells : []
    }

    // MARK: Tiles

    /// Bottom left of the tile under a point, on the grid or on snapping steps.
    private func placement(of point: SIMD3<Float>, on plane: WorkPlane, _ camera: OrbitCamera) -> SIMD2<Float> {
        let local = plane.local(point, facing: camera), length = tileLength
        if settings.placesOnCells { return grid.tile(local / length + 1e-3) * length }
        let corner = local - length / 2
        return snapStep > 0 ? (corner / snapStep).rounded(.toNearestOrAwayFromZero) * snapStep : corner
    }

    private func stamp(around cell: SIMD2<Int>) -> [SIMD2<Int>] {
        let start = cell &- SIMD2((brush.columns - 1) / 2, (brush.rows - 1) / 2)
        return (0..<brush.rows).flatMap { row in (0..<brush.columns).map { start &+ SIMD2($0, row) } }
    }

    func beginTiles(_ style: DrawStyle, _ touch: CanvasTouch) {
        // New tiles go into the layer in hand like everything else, also on top of another object.
        guard let (plane, point, layer) = canvas(for: touch), let met = plane.hit(touch.ray) else { return }
        guard canChange(), let mesh = editor.activeLayer?.mesh else { return }
        editor.beginChange(tool.stepName)
        noteTile()
        drawingPlane.lastPlace = point
        var tiles = TileStroke(
            style: style, plane: plane, camera: touch.camera, origin: placement(of: point, on: plane, touch.camera), offset: point - met,
            builder: builder(on: mesh))
        if let cell = cell(under: touch, in: tiles) { tiles.grip = cell }
        tiles.locked = lockedCells(tiles, from: layer)
        if style == .free, !tiles.locked.isEmpty { tiles.bare = tiles.builder }
        moveTiles(tiles, touch)
    }

    /// Which tile is under a finger, counted from the first one of a stroke.
    private func cell(under touch: CanvasTouch, in tiles: TileStroke) -> SIMD2<Int>? {
        guard let met = tiles.plane.hit(touch.ray) else { return nil }
        let steps = ((tiles.plane.local(met + tiles.offset, facing: tiles.camera) - tiles.origin) / tileLength + 1e-3).rounded(.down), limit: Float = tiles.style == .free ? 512 : 127
        return SIMD2<Int>(simd_clamp(steps - SIMD2<Float>(tiles.grip), SIMD2(repeating: -limit), SIMD2(repeating: limit)))
    }

    func moveTiles(_ tiles: TileStroke, _ touch: CanvasTouch) {
        var tiles = tiles
        guard let sheet = editor.activeSheet, let cell = cell(under: touch, in: tiles) else { return }
        let length = tileLength
        if case .tiles = stroke {
            guard cell != tiles.last else { return }
            // The grid of a surface helps while a drag goes past its rim. A tap is over before anyone could see it.
            drawingPlane.visit(tiles.plane)
        }
        let phase = SIMD2((brush.columns - 1) / 2, (brush.rows - 1) / 2)
        // Places on the plane, and which tile of the brush each of them shows.
        var cells: [(place: SIMD2<Int>, shown: SIMD2<Int>)] = []
        switch tiles.style {
        case .free:
            var steps = Self.line(from: SIMD3(tiles.last, 0), to: SIMD3(cell, 0))
            // The first step decides for all of the stroke, so that nothing vanishes later.
            if cell != .zero, let bare = tiles.bare {
                tiles.bare = nil
                tiles.decide(toward: cell, stamp(around: .zero) + steps.flatMap { stamp(around: SIMD2($0.x, $0.y)) })
                if tiles.isBeside { (tiles.done, tiles.builder, steps) = ([], bare, [.zero] + steps) }
            }
            for step in steps {
                cells += stamp(around: SIMD2(step.x, step.y)).filter { tiles.done.insert($0).inserted }.map { ($0, $0 &+ phase) }
            }
        case .line:
            let isLevel = abs(cell.x) >= abs(cell.y), end = isLevel ? cell.x : cell.y
            for step in min(end, 0)...max(end, 0) {
                for row in 0..<(isLevel ? brush.rows : brush.columns) {
                    cells.append(isLevel ? (SIMD2(step, row - phase.y), SIMD2(step, row)) : (SIMD2(row - phase.x, step), SIMD2(row, step)))
                }
            }
            tiles.decide(toward: cell, cells.map(\.place))
        case .rectangle:
            let low = pointwiseMin(cell, .zero), high = pointwiseMax(cell, .zero)
            for y in low.y...high.y { for x in low.x...high.x { cells.append((SIMD2(x, y), SIMD2(x, y) &- low)) } }
            tiles.decide(toward: cell, cells.map(\.place))
        }
        if tiles.isBeside { cells = cells.filter { !tiles.locked.contains($0.place) }.map { ($0.place, $0.shown &- tiles.shift) } }
        if tiles.style != .free, let first = cells.first?.place {
            let size = cells.map(\.place).reduce(first, pointwiseMax) &- cells.map(\.place).reduce(first, pointwiseMin) &+ 1
            dragLabel = tiles.style == .rectangle ? "\(size.x) × \(size.y)" : "\(abs(cell.x) >= abs(cell.y) ? size.x : size.y)"
        }
        tiles.last = cell
        var builder = tiles.builder
        for cell in cells {
            let corner = tiles.origin + SIMD2(Float(cell.place.x), Float(cell.place.y)) * length
            add(corner, shown: cell.shown, on: tiles.plane, tiles.camera, sheet: sheet, to: &builder)
        }
        if tiles.style == .free { tiles.builder = builder }
        stroke = .tiles(tiles)
        guard !cells.isEmpty else { return }
        show(builder)
    }

    /// Adds to a version of the layer in hand. New tiles never care about hidden ones, and take the place of those that were just there.
    func builder(on mesh: Mesh) -> MeshBuilder {
        MeshBuilder(mesh, hiding: editor.activeLayer.map { editor.isolation.hiddenTiles(of: $0.id, mesh) } ?? [])
    }

    /// Shows what has been built so far. All of that can be seen, whatever is hidden.
    func show(_ builder: MeshBuilder) {
        let mesh = builder.mesh
        editor.isolation.tell(builder.hiddenFaces, about: mesh)
        editor.changeMesh { $0 = mesh }
    }

    /// Adds a tile, and the ones that mirror it.
    private func add(_ corner: SIMD2<Float>, shown: SIMD2<Int>, on plane: WorkPlane, _ camera: OrbitCamera, sheet: Sheet, to builder: inout MeshBuilder) {
        let corners = plane.corners(at: corner, size: SIMD2(repeating: tileLength), facing: camera)
        let uv = brush.corners(cell: shown, tileSize: sheet.tileSize, noise: brush.noise(at: (corners[0] + corners[2]) / 2))
        let low = corners.dropFirst().reduce(corners[0], simd_min), high = corners.dropFirst().reduce(corners[0], simd_max)
        for (reflection, _) in mirror?.others(of: low, size: high - low) ?? [] {
            let order = reflection.reverses ? [0, 3, 2, 1] : [0, 1, 2, 3]
            builder.add(order.map { reflection(corners[$0]) }, uv: order.map { uv[$0] }, sheet: sheet.id)
        }
        builder.add(corners, uv: uv, sheet: sheet.id)
    }

    /// All cells between two cells, so that quick strokes have no gaps.
    static func line(from start: SIMD3<Int>, to end: SIMD3<Int>) -> [SIMD3<Int>] {
        let way = end &- start, count = max(abs(way.x), abs(way.y), abs(way.z))
        guard count > 1 else { return [end] }
        return (1...count).map { step in
            let share = Float(step) / Float(count)
            return start &+ SIMD3<Int>((SIMD3<Float>(way) * share).rounded(.toNearestOrAwayFromZero))
        }
    }

    func tilePreview(_ touch: CanvasTouch) -> Mesh? {
        guard let sheet = editor.activeSheet, let (plane, point, _) = canvas(for: touch) else { return nil }
        let origin = placement(of: point, on: plane, touch.camera), phase = SIMD2((brush.columns - 1) / 2, (brush.rows - 1) / 2)
        var builder = MeshBuilder()
        for cell in stamp(around: .zero) {
            add(origin + SIMD2(Float(cell.x), Float(cell.y)) * tileLength, shown: cell &+ phase, on: plane, touch.camera, sheet: sheet, to: &builder)
        }
        return builder.mesh
    }

    // MARK: Blocks

    func beginBlocks(_ touch: CanvasTouch) {
        guard let footing = footing(for: touch, staysUpright: false), canChange(), let mesh = editor.activeLayer?.mesh else { return }
        editor.beginChange(tool.stepName)
        noteTile()
        // A drag goes on in the layer of cells that the first block started, along the surface that was touched.
        let plane = WorkPlane(facing: footing.side.direction, through: (footing.cell + 0.5) * tileLength)
        var blocks = BlockStroke(plane: plane, origin: footing.cell, builder: builder(on: mesh))
        if let cell = cell(under: touch, in: blocks) { blocks.grip = cell }
        addBlocks([.zero], to: blocks)
    }

    func moveBlocks(_ blocks: BlockStroke, _ touch: CanvasTouch) {
        if let cell = cell(under: touch, in: blocks) { addBlocks(Self.line(from: blocks.last, to: cell), to: blocks) }
    }

    /// The same for blocks. The plane goes through their middle, which is not where the finger began.
    private func cell(under touch: CanvasTouch, in blocks: BlockStroke) -> SIMD3<Int>? {
        guard let point = blocks.plane.hit(touch.ray), simd_abs(point).max() < 512 * tileLength else { return nil }
        return SIMD3<Int>((point / tileLength - blocks.origin).rounded(.down)) &- blocks.grip
    }

    private func addBlocks(_ cells: [SIMD3<Int>], to blocks: BlockStroke) {
        var blocks = blocks
        blocks.last = cells.last ?? blocks.last
        let new = cells.filter { blocks.done.insert($0).inserted }
        guard !new.isEmpty, let sheet = editor.activeSheet else { return stroke = .blocks(blocks) }
        for cell in new { addBlock(at: blocks.origin + SIMD3<Float>(cell), shown: cell, sheet: sheet, to: &blocks.builder) }
        stroke = .blocks(blocks)
        show(blocks.builder)
    }

    private func addBlock(at place: SIMD3<Float>, shown: SIMD3<Int>, sheet: Sheet, to builder: inout MeshBuilder) {
        let corner = place * tileLength, size = SIMD3<Float>(repeating: tileLength)
        func pattern(_ side: BlockSide, _ cell: SIMD2<Int>) -> [SIMD2<Float>] {
            let noise = brush.noise(at: corner + side.direction * tileLength)
            return brush.corners(cell: brush.cell(side.place(of: shown, in: .one), on: side), tileSize: sheet.tileSize, noise: noise)
        }
        for (reflection, other) in mirror?.others(of: corner, size: size) ?? [] {
            builder.addBlocks(at: other, count: .one, size: tileLength, uv: { reflection.pattern($0, $1, in: .one, from: pattern) }, sheet: sheet.id)
        }
        builder.addBlocks(at: corner, count: .one, size: tileLength, uv: pattern, sheet: sheet.id)
    }

    func shapePreview(_ touch: CanvasTouch) -> Mesh? {
        guard let sheet = editor.activeSheet else { return nil }
        if let kind = tool.solid {
            guard let solid = solid(kind, for: touch) else { return nil }
            let mesh = solid.mesh(brush: brush, sheet: sheet, tileLength: tileLength)
            return (mirror(for: solid)?.others(of: solid.origin, size: solid.size * tileLength) ?? []).reduce(into: mesh) { $0.append(mesh.reflected($1.reflection)) }
        }
        guard let footing = footing(for: touch, staysUpright: false) else { return nil }
        var builder = MeshBuilder()
        addBlock(at: footing.cell, shown: .zero, sheet: sheet, to: &builder)
        return builder.mesh
    }
}
