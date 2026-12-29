import SwiftUI
import simd

extension LevelController {
    /// What a finger or the Pencil would change if it came down.
    enum Hover {
        case cells([SIMD2<Int>])
        case tiles(Mesh)
        case side(SIMD2<Int>, LevelSide, Int)
        /// The next copy of the object brush.
        case object(Mesh, [Sheet])
    }

    func hover(_ touch: CanvasTouch?) {
        guard let touch, !isDrawing else { return hovered = nil }
        if tool == .objects { return hovered = editor.modeling.stampPreview(touch).map { .object($0.mesh, $0.sheets) } }
        guard tool != .select, let hit = tool.isClearing ? thing(at: touch) : hit(touch) else { return hovered = nil }
        switch tool {
        case .tile:
            if case .side(let side, let step) = hit.part, !isMapInFront { return hovered = .side(hit.cell, side, step) }
            hovered = isGridTooFine ? nil : preview(at: hit).map { .tiles($0) }
        case .opening where !isMapInFront:
            if case .side(let side, let step) = hit.part { hovered = .side(hit.cell, side, step) } else { hovered = .cells(gridCell(hit.cell).cells(.zero)) }
        case .collision: hovered = heldShape == nil || !canGrabShape(touch) ? .cells(gridCell(hit.front).cells(.zero)) : nil
        default: hovered = .cells(gridCell(hit.cell).cells(.zero))
        }
    }

    /// The chosen tiles right where they would go.
    private func preview(at hit: LevelHit) -> Mesh? {
        guard let brush = brush(floor) else { return nil }
        let (stack, layer) = ground, map = stack.maps[layer]
        var piece = LevelMap(cell: map.cell, tile: map.tile, step: map.step, density: map.density)
        (piece.hasShades, piece.placement) = (false, map.placement)
        piece.elevation = Int(hit.point.y.rounded(.down))
        // It may lie between two steps.
        let height = Int(((hit.point.y - Float(piece.elevation!)) * Float(LevelCell.parts)).rounded())
        let pieces = pieces(for: brush, at: hit)
        for place in pieces.cells(.zero) {
            guard let paint = brush.paint(pieces.part(place), at: place) else { continue }
            var cell = LevelCell()
            (cell.floor, cell.rise) = (piece.number(of: paint), SIMD4(repeating: Int16(height)))
            piece[place] = cell
        }
        return LevelMesher().meshes(of: LevelStack(maps: [piece]), layers: [UUID()]).first?.mesh
    }

    // MARK: Drawing

    /// The grid lies where the next tile goes.
    var floorPlane: WorkPlane {
        let (stack, layer) = ground
        var plane = WorkPlane()
        if let elevation = stack.maps[layer].elevation { plane.origin = stack.fromGrid.transform(point: SIMD3(0, Float(elevation), 0)) }
        return plane
    }

    /// The map shows colors as they are, and the model shows them in the light.
    func decorate(_ frame: inout SceneFrame, size: CGSize) {
        let (stack, layer) = ground
        frame.plane = floorPlane
        frame.edgeOpacity = CanvasSettings.shared.showsEdges ? (isMapInFront ? 0.1 : 0.12) : 0
        if isMapInFront {
            frame.isLit = false
            frame.overlay.still += contour.overlays(of: saved.stack, frame.colors, numbersIn: numberSight(saved.stack, frame.camera, size))
            drawGrid(stack, into: &frame, size: size)
        }
        if tool.isCollision { drawHeldShape(into: &frame, size: size) }
        drawHover(stack, layer, into: &frame)
        drawSelection(stack, layer, into: &frame)
        drawHeldModel(into: &frame)
        guard !isMapInFront else { return }
        var active: Gizmo.Handle?, shown = gizmo
        if case .move(let move) = stroke { (active, shown) = (move.handle, move.handle == nil ? nil : gizmo) } else if isDrawing { shown = nil }
        shown?.draw(into: &frame.overlay, camera: frame.camera, size: size, colors: frame.colors, active: active)
    }

    /// Tiles hide the grid. That is fine as long as its cells are tiles as well, because everybody can see those.
    private func drawGrid(_ stack: LevelStack, into frame: inout SceneFrame, size: CGSize) {
        guard CanvasSettings.shared.showsGrid, span != tileCells, let bounds = bounds(of: stack) else { return }
        // Lines closer to each other than this would only make everything gray.
        guard editor.gridLength / frame.camera.unitsPerPoint(at: frame.camera.target, in: size) > 7 else { return }
        guard let sight = sight(of: stack, frame.camera, size) else { return }
        let low = pointwiseMax(bounds.low, sight.low).divided(by: span), high = pointwiseMin(bounds.high, sight.high).divided(by: span) &+ 1
        guard low.x < high.x, low.y < high.y else { return }
        let matrix = stack.fromGrid, color = frame.colors.label.opacity(0.2)
        func line(_ start: SIMD2<Int>, _ end: SIMD2<Int>) {
            let ends = [start, end].map { matrix.transform(point: SIMD3(Float($0.x * span), 0, Float($0.y * span))) }
            frame.overlay.line(ends[0], ends[1], color, width: 1, onTop: true)
        }
        for x in low.x...high.x { line(SIMD2(x, low.y), SIMD2(x, high.y)) }
        for z in low.y...high.y { line(SIMD2(low.x, z), SIMD2(high.x, z)) }
    }

    /// From the first cell to the last one that is on the screen. Levels can be turned, so this takes all of its corners.
    private func sight(of stack: LevelStack, _ camera: OrbitCamera, _ size: CGSize) -> (low: SIMD2<Int>, high: SIMD2<Int>)? {
        let matrix = stack.toGrid, limit = SIMD2(repeating: Float(LevelMap.limit))
        let places = [CGPoint.zero, CGPoint(x: size.width, y: 0), CGPoint(x: 0, y: size.height), CGPoint(x: size.width, y: size.height)].compactMap { corner -> SIMD2<Int>? in
            let ray = camera.ray(through: corner, in: size), start = matrix.transform(point: ray.origin), way = matrix.transform(direction: ray.direction)
            guard abs(way.y) > 1e-6 else { return nil }
            let place = start - way * (start.y / way.y)
            return SIMD2<Int>(simd_clamp(SIMD2(place.x, place.z), -limit, limit).rounded(.down))
        }
        return places.count < 4 ? nil : (places.reduce(places[0], pointwiseMin), places.reduce(places[0], pointwiseMax))
    }

    /// The pieces of the grid that are close enough to read a number in them.
    private func numberSight(_ stack: LevelStack, _ camera: OrbitCamera, _ size: CGSize) -> (SIMD2<Int>) -> Bool {
        guard stack.tileLength / camera.unitsPerPoint(at: camera.target, in: size) > CanvasDigits.shared.height, let sight = sight(of: stack, camera, size) else { return { _ in false } }
        // A tile that begins in one piece may reach into the next.
        let size = LevelMap.Chunk.size, low = (sight.low &- stack.tileCells).divided(by: size), high = sight.high.divided(by: size)
        return { all($0 .>= low) && all($0 .<= high) }
    }

    /// From the first cell to the last one of all layers. Looking at every cell takes a moment, so it only happens after a change.
    private func bounds(of stack: LevelStack) -> (low: SIMD2<Int>, high: SIMD2<Int>)? {
        let key = stack.maps.map(\.revision)
        if let knownBounds, knownBounds.key == key { return knownBounds.bounds }
        let all = stack.maps.compactMap(\.bounds), bounds = all.first.map { first in all.reduce(first) { (pointwiseMin($0.low, $1.low), pointwiseMax($0.high, $1.high)) } }
        knownBounds = (key, bounds)
        return bounds
    }

    /// The upper corners of a cell in the scene, counterclockwise from the lower left one on the map.
    private func corners(of place: SIMD2<Int>, _ stack: LevelStack, _ matrix: simd_float4x4) -> [SIMD3<Float>] {
        let heights = (stack.top(at: place) ?? LevelStack.Base(height: stack.maps[0].elevation ?? 0)).corners.corners
        return (0..<4).map { corner in
            let flat = SIMD2<Float>(place) + LevelRelief.places[corner]
            return matrix.transform(point: SIMD3(flat.x, Float(heights[corner]) / Float(LevelCell.parts), flat.y))
        }
    }

    private func drawHover(_ stack: LevelStack, _ layer: Int, into frame: inout SceneFrame) {
        let matrix = stack.fromGrid, accent = tool.isClearing ? frame.colors.red : frame.colors.accent
        switch hovered {
        case .cells(let cells):
            let all = Set(cells)
            for cell in cells {
                let corners = corners(of: cell, stack, matrix)
                frame.overlay.fill(corners, accent.opacity(0.18))
                for (index, side) in [LevelSide.south, .east, .north, .west].enumerated() where !all.contains(cell &+ side.way) { frame.overlay.line(corners[index], corners[(index + 1) % 4], accent, width: 2.5) }
            }
        case .side(let cell, let side, let step):
            let base = stack.base(of: layer, at: cell), own = stack.maps[layer][cell], ends = side.corners
            // The lowest row may not be whole.
            let corners = [(ends.left, 1), (ends.right, 1), (ends.right, 0), (ends.left, 0)].map { corner, down in
                let flat = SIMD2<Float>(cell) + LevelRelief.places[corner], height = max(own.rowTop(step, at: corner) - down * LevelCell.parts, 0) + Int(own.lift)
                return matrix.transform(point: SIMD3(flat.x, Float(base.height) + (Float(base.shift.corners[corner]) + Float(height)) / Float(LevelCell.parts), flat.y))
            }
            frame.overlay.fill(corners, accent.opacity(0.18))
            frame.overlay.outline(corners, accent, width: 2.5)
        case .tiles(let mesh):
            frame.overlay.preview = mesh
            for edge in mesh.uniqueEdges { frame.overlay.line(mesh.position(edge.a), mesh.position(edge.b), accent.opacity(0.7), width: 1.5) }
        case .object(let mesh, let sheets):
            PlacingPreview(mesh: mesh, sheets: sheets).add(to: &frame)
            frame.overlay.previewOpacity = 0.75
        case nil: break
        }
    }

    private func drawSelection(_ stack: LevelStack, _ layer: Int, into frame: inout SceneFrame) {
        guard !selection.isEmpty else { return }
        let key = SelectionKey(version: selectionVersion, revisions: stack.maps.map(\.revision), isMap: isMapInFront, isDark: frame.colors.label.x > 0.5)
        if selectionMarks?.key != key { selectionMarks = (key, marks(stack, layer, frame.colors)) }
        if let selectionMarks { frame.overlay.still.append(selectionMarks.overlay) }
    }

    struct SelectionKey: Equatable {
        var version: Int
        var revisions: [Revision]
        var isMap: Bool
        var isDark: Bool
    }

    private func marks(_ stack: LevelStack, _ layer: Int, _ colors: CanvasColors) -> SceneOverlay {
        let matrix = stack.fromGrid, color = colors.selection, halo = colors.halo.opacity(0.7)
        var overlay = SceneOverlay(), rims: [(SIMD3<Float>, SIMD3<Float>)] = []
        for place in selection {
            let corners = corners(of: place, stack, matrix)
            overlay.fill(corners, color.opacity(0.22))
            let height = stack.top(at: place)
            for (index, side) in [LevelSide.south, .east, .north, .west].enumerated() {
                let next = place &+ side.way
                let other = stack.top(at: next)
                if selection.contains(next), other == height { continue }
                let start = corners[index], end = corners[(index + 1) % 4]
                rims.append((start, end))
                // The sides of something raised belong to it.
                guard !isMapInFront, let height, stack.maps.contains(where: { $0[place].solid != 0 }) else { continue }
                let ends = side.opposite.corners, own = LevelRelief(height.rise &+ height.peak)[side.corners], its = other.map { LevelRelief($0.rise &+ $0.peak)[(ends.right, ends.left)] } ?? .zero
                let drop = SIMD2<Float>(own &- pointwiseMax(its, .zero)) / Float(LevelCell.parts)
                guard drop.min() >= 0, drop.max() > 0 else { continue }
                overlay.fill([start + matrix.transform(direction: SIMD3(0, -drop.x, 0)), end + matrix.transform(direction: SIMD3(0, -drop.y, 0)), end, start], color.opacity(0.16))
            }
        }
        for (start, end) in rims { overlay.line(start, end, halo, width: 5.5) }
        for (start, end) in rims {
            overlay.line(start, end, color, width: 3)
            overlay.line(start, end, color.opacity(0.3), width: 1.5, onTop: true)
        }
        return overlay
    }

    /// A box around the model, with a mark on the ground that it stands on. That can be read from above as well.
    private func drawHeldModel(into frame: inout SceneFrame) {
        let models = heldModels, boxes = editor.project.objects.filter { models.contains($0.id) }.compactMap(\.bounds)
        guard let first = boxes.first else { return }
        let bounds = boxes.dropFirst().reduce(first) { (simd_min($0.min, $1.min), simd_max($0.max, $1.max)) }
        if let carried { for id in models { frame.objectTransforms[id] = carried } }
        let way = carried?.translation ?? .zero, low = bounds.min + way - 0.02, high = bounds.max + way + 0.02, color = frame.colors.selection, halo = frame.colors.halo.opacity(0.7)
        func ring(_ height: Float) -> [SIMD3<Float>] { [SIMD3(low.x, height, high.z), SIMD3(high.x, height, high.z), SIMD3(high.x, height, low.z), SIMD3(low.x, height, low.z)] }
        let below = ring(bounds.min.y + way.y + 0.01), above = ring(high.y)
        frame.overlay.fill(below, color.opacity(0.22))
        var lines: [(SIMD3<Float>, SIMD3<Float>)] = []
        for corner in 0..<4 {
            lines.append((below[corner], below[(corner + 1) % 4]))
            lines.append((above[corner], above[(corner + 1) % 4]))
            if !isMapInFront { lines.append((below[corner], above[corner])) }
        }
        for (start, end) in lines { frame.overlay.line(start, end, halo, width: 5) }
        for (start, end) in lines {
            frame.overlay.line(start, end, color, width: 2.5)
            frame.overlay.line(start, end, color.opacity(0.35), width: 1.5, onTop: true)
        }
    }
}
