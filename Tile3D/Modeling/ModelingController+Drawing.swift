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
    var base: Mesh
    var done: Set<SIMD2<Int>> = []
    var last = SIMD2<Int>.zero
    var place: SIMD3<Float>
}

struct BlockStroke {
    var plane: WorkPlane
    var first: SIMD3<Int>
    var last: SIMD3<Int>
    var done: Set<SIMD3<Int>> = []
}

extension ModelingController {
    // MARK: Drawing plane

    func setPlane(_ orientation: WorkPlane.Orientation) {
        if plane.orientation == .surface, orientation != .surface { plane.origin = plane.origin.snapped(to: tileLength) }
        plane.orientation = orientation
        plane.update(for: editor.camera)
    }

    /// Turns an automatic plane toward the camera. Only a real change counts, so that nothing redraws for no reason.
    func updatePlane(for camera: OrbitCamera) {
        var next = plane
        next.update(for: camera)
        if next != plane { plane = next }
    }

    func resetPlane() {
        plane = WorkPlane()
        plane.update(for: editor.camera)
    }

    /// The plane through a face. Faces that lie straight keep the grid of the world where they can.
    private func plane(on face: Int, in mesh: Mesh, normal: SIMD3<Float>, for camera: OrbitCamera, from old: WorkPlane) -> WorkPlane {
        var plane = old
        let points = mesh.positions(of: face), size = simd_abs(normal)
        if size.max() > 0.999 {
            plane.hold(size.y > 0.9 ? .floor : size.z > 0.9 ? .front : .side, for: camera)
            plane.move(to: points[0])
            let length = tileLength, along = SIMD3<Float>(1, 1, 1) - simd_abs(plane.normal)
            let isOnGrid = points.contains { point in
                let cell = (point - plane.origin) * along / length
                return simd_distance(cell, cell.rounded(.toNearestOrAwayFromZero)) < 0.02
            }
            if !isOnGrid { plane.origin = points.dropFirst().reduce(points[0], simd_min) }
        } else {
            let axes = Mesh.surfaceAxes(normal: normal)
            let left = points.map { dot($0 - points[0], axes.right) }.min()!, low = points.map { dot($0 - points[0], axes.up) }.min()!
            plane.align(origin: points[0] + axes.right * left + axes.up * low, right: axes.right, up: axes.up)
        }
        return plane
    }

    /// Keeps drawing on the surface of one tile, also from other sides.
    func alignPlane(to face: Int, in mesh: Mesh) {
        let normal = mesh.normal(of: face), size = simd_abs(normal)
        if !tool.usesPlane { tool = .tile(.free) }
        plane = plane(on: face, in: mesh, normal: normal, for: editor.camera, from: plane)
        if size.max() > 0.999 { setPlane(size.y > 0.9 ? .floor : size.z > 0.9 ? .front : .side) }
    }

    /// Where a touch draws. What is seen under the finger decides: a surface in front of the plane is continued, and a
    /// plane in front of the model is used as it is.
    private func canvas(for touch: CanvasTouch) -> (plane: WorkPlane, point: SIMD3<Float>)? {
        let onPlane = plane.hit(touch.ray)
        guard plane.orientation != .surface, let hit = hit(touch),
              hit.distance < (onPlane.map { simd_distance($0, touch.ray.origin) } ?? .infinity) + tileLength * 0.02 else {
            return onPlane.map { (plane, $0) }
        }
        let viewer = touch.camera.directionToViewer(from: hit.point)
        if plane.orientation == .automatic, dot(hit.normal, viewer) > 0.3 {
            return (plane(on: hit.face, in: hit.mesh, normal: hit.normal, for: touch.camera, from: plane), hit.point)
        }
        // A plane that was chosen moves to where the model was touched, so that a wall stands where the finger is.
        var moved = plane
        moved.move(to: hit.point, step: abs(dot(hit.normal, plane.normal)) > 0.999 ? 0 : placingStep)
        let normal = moved.normal
        return (moved, hit.point + normal * dot(moved.origin - hit.point, normal))
    }

    // MARK: Tiles

    /// Bottom left of the tile under a point, on whole cells or on snapping steps.
    private func placement(of point: SIMD3<Float>, on plane: WorkPlane, _ camera: OrbitCamera) -> SIMD2<Float> {
        let local = plane.local(point, facing: camera), length = tileLength
        if settings.placesOnCells { return ((local + 1e-3 * length) / length).rounded(.down) * length }
        let corner = local - length / 2
        return snapStep > 0 ? (corner / snapStep).rounded(.toNearestOrAwayFromZero) * snapStep : corner
    }

    private func stamp(around cell: SIMD2<Int>) -> [SIMD2<Int>] {
        let start = cell &- SIMD2((brush.columns - 1) / 2, (brush.rows - 1) / 2)
        return (0..<brush.rows).flatMap { row in (0..<brush.columns).map { start &+ SIMD2($0, row) } }
    }

    func beginTiles(_ style: DrawStyle, _ touch: CanvasTouch) {
        guard let (plane, point) = canvas(for: touch), let mesh = editor.activeLayer?.mesh, let met = plane.hit(touch.ray) else { return }
        editor.beginChange()
        noteTile()
        let tiles = TileStroke(
            style: style, plane: plane, camera: touch.camera, origin: placement(of: point, on: plane, touch.camera),
            offset: point - met, base: mesh, place: point)
        moveTiles(tiles, touch)
    }

    func moveTiles(_ tiles: TileStroke, _ touch: CanvasTouch) {
        var tiles = tiles
        guard let sheet = editor.activeSheet, let met = tiles.plane.hit(touch.ray) else { return }
        let point = met + tiles.offset, length = tileLength
        let steps = ((tiles.plane.local(point, facing: tiles.camera) - tiles.origin) / length + 1e-3).rounded(.down)
        let limit: Float = tiles.style == .free ? 512 : 127
        let cell = SIMD2<Int>(simd_clamp(steps, SIMD2(repeating: -limit), SIMD2(repeating: limit)))
        let phase = SIMD2((brush.columns - 1) / 2, (brush.rows - 1) / 2)
        // Places on the plane, and which tile of the brush each of them shows.
        var cells: [(place: SIMD2<Int>, shown: SIMD2<Int>)] = []
        switch tiles.style {
        case .free:
            for step in Self.line(from: SIMD3(tiles.last, 0), to: SIMD3(cell, 0)) {
                cells += stamp(around: SIMD2(step.x, step.y)).filter { tiles.done.insert($0).inserted }.map { ($0, $0 &+ phase) }
            }
        case .line:
            let isLevel = abs(cell.x) >= abs(cell.y), end = isLevel ? cell.x : cell.y
            for step in min(end, 0)...max(end, 0) {
                for row in 0..<(isLevel ? brush.rows : brush.columns) {
                    cells.append(isLevel ? (SIMD2(step, row - phase.y), SIMD2(step, row)) : (SIMD2(row - phase.x, step), SIMD2(row, step)))
                }
            }
            dragLabel = "\(abs(end) + 1)"
        case .rectangle:
            let low = pointwiseMin(cell, .zero), high = pointwiseMax(cell, .zero)
            for y in low.y...high.y { for x in low.x...high.x { cells.append((SIMD2(x, y), SIMD2(x, y) &- low)) } }
            dragLabel = "\(high.x - low.x + 1) × \(high.y - low.y + 1)"
        }
        tiles.last = cell
        tiles.place = point
        stroke = .tiles(tiles)
        guard !cells.isEmpty else { return }

        var builder = MeshBuilder(tiles.style == .free ? editor.activeLayer?.mesh ?? tiles.base : tiles.base)
        for cell in cells {
            let corner = tiles.origin + SIMD2(Float(cell.place.x), Float(cell.place.y)) * length
            add(corner, shown: cell.shown, on: tiles.plane, tiles.camera, sheet: sheet, to: &builder)
        }
        let mesh = builder.mesh
        editor.changeMesh { $0 = mesh }
    }

    /// Adds a tile, and its reflection when mirroring is on.
    private func add(_ corner: SIMD2<Float>, shown: SIMD2<Int>, on plane: WorkPlane, _ camera: OrbitCamera, sheet: Sheet, to builder: inout MeshBuilder) {
        let corners = plane.corners(at: corner, size: SIMD2(repeating: tileLength), facing: camera)
        let uv = brush.corners(cell: shown, tileSize: sheet.tileSize, noise: brush.noise(at: (corners[0] + corners[2]) / 2))
        builder.add(corners, uv: uv, sheet: sheet.id)
        if isMirrored { builder.add(corners.reversed().map(mirrored), uv: uv.reversed(), sheet: sheet.id) }
    }

    func mirrored(_ point: SIMD3<Float>) -> SIMD3<Float> { SIMD3(-point.x, point.y, point.z) }

    /// The grid stays with what was drawn, so that the next tile can go right next to it.
    func finishTiles(_ tiles: TileStroke) {
        guard plane.orientation != .surface, tiles.plane.orientation != .surface else { return }
        var next = tiles.plane
        // A new automatic plane continues from the last tile when the camera turns.
        let along = SIMD3<Float>(1, 1, 1) - simd_abs(next.normal), length = tileLength
        next.origin += ((tiles.place - next.origin) / length + 1e-3).rounded(.down) * length * along
        plane = next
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
        updatePlane(for: touch.camera)
        guard let sheet = editor.activeSheet, let (plane, point) = canvas(for: touch) else { return nil }
        let origin = placement(of: point, on: plane, touch.camera), phase = SIMD2((brush.columns - 1) / 2, (brush.rows - 1) / 2)
        var builder = MeshBuilder()
        for cell in stamp(around: .zero) {
            add(origin + SIMD2(Float(cell.x), Float(cell.y)) * tileLength, shown: cell &+ phase, on: plane, touch.camera, sheet: sheet, to: &builder)
        }
        return builder.mesh
    }

    // MARK: Blocks

    /// The cell that a new block or shape goes into: in front of the surface that was touched, or on the plane.
    func cell(for touch: CanvasTouch) -> SIMD3<Int>? {
        let length = tileLength
        let onPlane = plane.hit(touch.ray)
        if let hit = hit(touch), hit.distance < (onPlane.map { simd_distance($0, touch.ray.origin) } ?? .infinity) + length * 0.02 {
            return SIMD3<Int>(((hit.point + hit.normal * length * 0.5) / length).rounded(.down))
        }
        guard let onPlane, simd_abs(onPlane).max() < 512 * length else { return nil }
        let viewer = touch.camera.directionToViewer(from: onPlane)
        let outward = plane.normal * (dot(plane.normal, viewer) >= 0 ? 1 : -1)
        return SIMD3<Int>(((onPlane + outward * length * 0.5) / length).rounded(.down))
    }

    func beginBlocks(_ touch: CanvasTouch) {
        guard let cell = cell(for: touch) else { return }
        editor.beginChange()
        noteTile()
        // A drag goes on in the layer of cells that the first block started, on the plane that faces the camera.
        var next = plane
        if plane.orientation == .surface { next.orientation = .automatic }
        next.update(for: touch.camera)
        next.origin = (SIMD3<Float>(cell) + 0.5) * tileLength
        addBlocks([cell], to: BlockStroke(plane: next, first: cell, last: cell))
    }

    func moveBlocks(_ blocks: BlockStroke, _ touch: CanvasTouch) {
        guard let point = blocks.plane.hit(touch.ray), simd_abs(point).max() < 512 * tileLength else { return }
        let cell = SIMD3<Int>((point / tileLength + 1e-3 * blocks.plane.normal).rounded(.down))
        addBlocks(Self.line(from: blocks.last, to: cell), to: blocks)
    }

    private func addBlocks(_ cells: [SIMD3<Int>], to blocks: BlockStroke) {
        var blocks = blocks
        blocks.last = cells.last ?? blocks.last
        let new = cells.filter { blocks.done.insert($0).inserted }
        stroke = .blocks(blocks)
        guard !new.isEmpty, let sheet = editor.activeSheet else { return }
        editor.changeMesh { mesh in
            for cell in new {
                addBlock(cell, shown: cell &- blocks.first, sheet: sheet, to: &mesh)
                let other = SIMD3(-cell.x - 1, cell.y, cell.z)
                if isMirrored, other != cell { addBlock(other, shown: other &- blocks.first, sheet: sheet, to: &mesh) }
            }
        }
    }

    private func addBlock(_ cell: SIMD3<Int>, shown: SIMD3<Int>, sheet: Sheet, to mesh: inout Mesh) {
        let corner = SIMD3<Float>(cell) * tileLength
        mesh.addBlocks(at: corner, count: .one, size: tileLength, uv: { side, _ in
            let noise = brush.noise(at: corner + SIMD3<Float>(side.step) * tileLength)
            return brush.corners(cell: brush.cell(side.place(of: shown, in: .one), on: side), tileSize: sheet.tileSize, noise: noise)
        }, sheet: sheet.id)
    }

    func blockPreview(_ touch: CanvasTouch) -> Mesh? {
        updatePlane(for: touch.camera)
        guard let sheet = editor.activeSheet, let cell = cell(for: touch) else { return nil }
        if let kind = tool.solid { return solid(kind, at: cell).mesh(brush: brush, sheet: sheet, tileLength: tileLength) }
        var mesh = Mesh()
        addBlock(cell, shown: .zero, sheet: sheet, to: &mesh)
        return mesh
    }
}
