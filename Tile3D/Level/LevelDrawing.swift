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
        guard tool != .select, let hit = hit(touch) else { return hovered = nil }
        switch tool {
        case .tile, .stand:
            if case .side(let side, let step) = hit.part, !isMapInFront, case .tile = tool { return hovered = .side(hit.cell, side, step) }
            hovered = preview(at: hit).map { .tiles($0) }
        case .opening where !isMapInFront:
            if case .side(let side, let step) = hit.part { hovered = .side(hit.cell, side, step) } else { hovered = .cells([hit.cell]) }
        default: hovered = .cells([hit.cell])
        }
    }

    /// The chosen tiles right where they would go.
    private func preview(at hit: LevelHit) -> Mesh? {
        guard let brush = brush(floor) else { return nil }
        let (stack, layer) = ground, map = stack.maps[layer]
        if case .stand = tool, isMapInFront { return LevelFlatPictures.flat([(hit.cell, brush.picture)], on: hit.point.y + Float(LevelCell.highest) * 2, in: stack) }
        var piece = LevelMap(cell: map.cell, step: map.step, density: map.density)
        (piece.hasShades, piece.placement) = (false, map.placement)
        piece.elevation = Int(hit.point.y.rounded(.down))
        if case .stand(let stand) = tool {
            let number = piece.number(of: brush.picture)
            piece.update([hit.cell]) { ($1.picture, $1.stand) = (number, stand) }
        } else {
            for (place, part) in brush.stamp(around: hit.cell) {
                if let paint = brush.paint(part, at: place) { piece[place].floor = piece.number(of: paint) }
            }
        }
        return LevelMesher().meshes(of: LevelStack(maps: [piece]), layers: [UUID()]).first?.mesh
    }

    // MARK: Drawing

    /// The map shows colors as they are, and the model shows them in the light.
    func decorate(_ frame: inout SceneFrame, size: CGSize) {
        let (stack, layer) = ground, map = stack.maps[layer], matrix = stack.fromGrid
        frame.tileLength = stack.cellLength
        frame.plane = WorkPlane()
        // The grid lies where the next tile goes.
        if let elevation = map.elevation { frame.plane.origin = matrix.transform(point: SIMD3(0, Float(elevation), 0)) }
        frame.edgeOpacity = CanvasSettings.shared.showsEdges ? (isMapInFront ? 0.1 : 0.12) : 0
        if isMapInFront {
            frame.isLit = false
            drawContours(stack, into: &frame)
        }
        if tool.isMark { drawMarks(stack, layer, into: &frame) }
        drawHover(stack, layer, into: &frame)
        drawSelection(stack, layer, into: &frame)
        drawHeldModel(into: &frame)
        guard !isMapInFront else { return }
        var active: Gizmo.Handle?, shown = gizmo
        if case .move(let move) = stroke { (active, shown) = (move.handle, move.handle == nil ? nil : gizmo) } else if isDrawing { shown = nil }
        shown?.draw(into: &frame.overlay, camera: frame.camera, size: size, colors: frame.colors, active: active)
    }

    /// The upper corners of a cell in the scene, counterclockwise from the lower left one on the map.
    private func corners(of place: SIMD2<Int>, _ stack: LevelStack, _ matrix: simd_float4x4, on height: Float? = nil) -> [SIMD3<Float>] {
        let top = stack.top(at: place), level = height ?? Float(top?.height ?? stack.maps[0].elevation ?? 0), slope = height == nil ? top?.slope : nil
        return [SIMD2<Float>(0, 1), SIMD2(1, 1), SIMD2(1, 0), SIMD2(0, 0)].map { corner in
            var rise: Float = 0
            if var slope { slope.isStairs = false; rise = slope.height(at: corner) }
            return matrix.transform(point: SIMD3(Float(place.x) + corner.x, level + rise, Float(place.y) + corner.y))
        }
    }

    /// Lines between cells of different heights, because from above both look the same.
    private func drawContours(_ stack: LevelStack, into frame: inout SceneFrame) {
        let key = LevelContour.Key(revisions: stack.maps.map(\.revision), place: stack.maps[0].placement.matrix, isDark: frame.colors.label.x > 0.5)
        if contours?.key != key { contours = (key, LevelContour.lines(of: stack, frame.colors)) }
        if let contours { frame.overlay.still.append(contours.overlay) }
    }

    private func drawMarks(_ stack: LevelStack, _ layer: Int, into frame: inout SceneFrame) {
        let matrix = stack.fromGrid
        for map in stack.maps {
            map.forEachCell { place, cell in
                guard cell.mark != .automatic else { return }
                let color = cell.mark == .blocked ? frame.colors.red : frame.colors.green, corners = corners(of: place, stack, matrix)
                frame.overlay.fill(corners, color.opacity(0.35), onTop: true)
                frame.overlay.outline(corners, color, width: 2, onTop: true)
            }
        }
    }

    private func drawHover(_ stack: LevelStack, _ layer: Int, into frame: inout SceneFrame) {
        let matrix = stack.fromGrid, accent = tool.isClearing ? frame.colors.red : frame.colors.accent
        switch hovered {
        case .cells(let cells):
            for cell in cells {
                let corners = corners(of: cell, stack, matrix)
                frame.overlay.fill(corners, accent.opacity(0.18))
                frame.overlay.outline(corners, accent, width: 2.5)
            }
        case .side(let cell, let side, let step):
            let middle = SIMD2<Float>(cell) + 0.5 + SIMD2<Float>(side.way) / 2, right = SIMD2<Float>(side.right.way) / 2, low = Float(stack.base(of: layer, at: cell).height + step)
            let corners = [(-1, 0), (1, 0), (1, 1), (-1, 1)].map { across, up in
                matrix.transform(point: SIMD3(middle.x + right.x * Float(across), low + Float(up), middle.y + right.y * Float(across)))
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
                guard !isMapInFront, let height, case let drop = Float(height.height - max(other?.height ?? 0, 0)), drop > 0 else { continue }
                let down = matrix.transform(direction: SIMD3(0, -drop, 0))
                overlay.fill([start + down, end + down, end, start], color.opacity(0.16))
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
        guard let held, let bounds = editor.project.objects.first(where: { $0.id == held })?.bounds else { return }
        if let carried { frame.objectTransforms[held] = carried }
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

/// The lines on a map where the ground gets higher.
nonisolated enum LevelContour {
    struct Key: Equatable {
        var revisions: [Revision]
        var place: simd_float4x4
        var isDark: Bool
    }

    /// Pieces of a line that can be drawn in one go.
    private struct Row: Hashable {
        var side: LevelSide
        /// How far it is from the middle of the scene, along the side.
        var place: Int
        var height: Int
        var style: Style
    }

    /// The step at a door is only hinted at, like the gap in a floor plan.
    private enum Style { case step, end, gap }

    /// An opening in a wall. The wall above it hides it from above.
    private struct Opening {
        var isDoor: Bool
        var steps: UInt64
    }

    private static func openings(in stack: LevelStack) -> [SIMD2<Int>: Opening] {
        var result: [SIMD2<Int>: Opening] = [:]
        for (layer, map) in stack.maps.enumerated() {
            map.forEachCell { place, cell in
                let gap = LevelCell.steps(cell.height) & ~cell.solid
                guard cell.solid != 0, gap != 0 else { return }
                result[place] = Opening(isDoor: gap & 1 != 0, steps: LevelStack.bits(gap, from: stack.base(of: layer, at: place).height))
            }
        }
        return result
    }

    static func lines(of stack: LevelStack, _ colors: CanvasColors) -> SceneOverlay {
        var overlay = SceneOverlay(), cells: [SIMD2<Int>: LevelStack.Base] = [:]
        for map in stack.maps { map.forEachCell { place, cell in if cell.exists { cells[place] = stack.top(at: place) } } }
        let matrix = stack.fromGrid, color = colors.label.opacity(0.75), openings = openings(in: stack)
        /// Whether somebody could look into an opening from this side.
        func isOpen(_ opening: Opening, _ place: SIMD2<Int>, _ side: LevelSide) -> Bool { stack.column(at: place &+ side.way).solid & opening.steps == 0 }
        var rows: [Row: [Int]] = [:]
        for (place, base) in cells {
            for side in LevelSide.allCases {
                // The higher one of two cells has the line. A slope that ends there is no step.
                let other = cells[place &+ side.way] ?? .init(), next = other.height
                guard base.height > next || base.height == next && base.slope != nil && other.slope == nil && base.slope?.side == side.opposite else { continue }
                if let slope = other.slope, slope.side == side.opposite, next + (slope.part + 1 == slope.count ? 1 : 0) == base.height { continue }
                if base.slope?.side == side, base.height == next { continue }
                var style: Style = base.height > next ? .step : .end
                if let opening = openings[place], opening.isDoor, isOpen(opening, place, side) { style = .gap }
                let isAcross = side.way.x == 0
                rows[Row(side: side, place: isAcross ? place.y : place.x, height: base.height, style: style), default: []].append(isAcross ? place.x : place.y)
            }
        }
        for (row, places) in rows {
            let isAcross = row.side.way.x == 0, edge = Float(row.place) + 0.5 + Float(isAcross ? row.side.way.y : row.side.way.x) / 2, height = Float(row.height) + 0.02
            func add(_ from: Int, _ to: Int) {
                let ends = [Float(from), Float(to + 1)].map { matrix.transform(point: isAcross ? SIMD3($0, height, edge) : SIMD3(edge, height, $0)) }
                overlay.line(ends[0], ends[1], row.style == .gap ? color.opacity(0.3) : color, width: row.style == .step ? 2 : 1)
            }
            var start: Int?, last = 0
            for place in places.sorted() {
                if let first = start, place > last + 1 { add(first, last) }
                if start == nil || place > last + 1 { start = place }
                last = place
            }
            if let start { add(start, last) }
        }
        for (place, opening) in openings {
            let sides = LevelSide.allCases.filter { isOpen(opening, place, $0) }
            guard let height = cells[place].map({ Float($0.height) + 0.02 }), let way = sides.first else { continue }
            let middle = SIMD2<Float>(place) + 0.5, across = SIMD2<Float>(way.right.way) / 2, along = SIMD2<Float>(way.way) / 2
            func point(_ place: SIMD2<Float>) -> SIMD3<Float> { matrix.transform(point: SIMD3(place.x, height, place.y)) }
            if opening.isDoor {
                // The way through, with the wall ending on both sides of it.
                overlay.fill([middle - across + along, middle + across + along, middle + across - along, middle - across - along].map(point), colors.background.opacity(0.45))
                for side in [across, -across] where stack.column(at: place &+ (side == across ? way.right.way : way.right.opposite.way)).solid & opening.steps != 0 {
                    overlay.line(point(middle + side - along), point(middle + side + along), color, width: 2)
                }
            } else {
                for shift in [-0.12, 0.12] as [Float] { overlay.line(point(middle - across + along * shift * 2), point(middle + across + along * shift * 2), color, width: 1.5) }
            }
        }
        // An arrow tells which way a ramp leads up.
        for (place, base) in cells {
            guard let slope = base.slope else { continue }
            let middle = SIMD2<Float>(place) + 0.5, way = SIMD2<Float>(slope.side.way), across = SIMD2(-way.y, way.x), height = Float(base.height) + slope.high + 0.05
            func point(_ place: SIMD2<Float>) -> SIMD3<Float> { matrix.transform(point: SIMD3(place.x, height, place.y)) }
            let tip = middle + way * 0.28
            for (start, end) in [(middle - way * 0.28, tip), (tip - way * 0.22 + across * 0.2, tip), (tip - way * 0.22 - across * 0.2, tip)] { overlay.line(point(start), point(end), color, width: 2) }
        }
        return overlay
    }
}
