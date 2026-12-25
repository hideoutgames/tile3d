import SwiftUI
import simd

extension LevelController {
    enum Stroke {
        case none
        case cells(CellStroke)
        case shape(ShapeStroke)
        case sides(SideStroke)
        case pull(PullStroke)
        case opening(OpeningStroke)
        case slope(SlopeStroke)
        case box(BoxStroke)
        case move(MoveStroke)
        /// Models that follow the finger from cell to cell.
        case carry(CarryStroke)
        /// The object brush, which works like the one of Model mode.
        case objects
    }

    /// Changes every cell that the finger passes.
    struct CellStroke {
        var action: Action
        /// In steps. The finger stays on this level, whatever it seems to pass on the way.
        var height: Float
        var first: SIMD2<Int>
        var last: SIMD2<Int>
        var done: Set<SIMD2<Int>> = []
        /// Seen from the side, only cells as high as the first one are meant. Nil on the map.
        var level: Int?
    }

    /// A line or a rectangle from the first cell to the one under the finger.
    struct ShapeStroke {
        var action: Action
        var height: Float
        var first: SIMD2<Int>
        var last: SIMD2<Int>
        var level: Int?
        var start: LevelMap
        var layout: Layout
    }

    enum Layout { case line, area, rim }

    /// Single sides of walls.
    struct SideStroke {
        var side: LevelSide
        var first: SIMD2<Int>
        var step: Int
        var brush: LevelBrush?
        var done: Set<LevelSpotKey> = []
    }

    struct LevelSpotKey: Hashable {
        var cell: SIMD2<Int>
        var side: LevelSide
        var step: Int
    }

    /// Cells that rise with the finger.
    struct PullStroke {
        var cells: [SIMD2<Int>]
        var point: SIMD3<Float>
        var ray: Ray
        var height: Int
        var start: LevelMap
    }

    /// Opens a wall. It goes all the way through.
    struct OpeningStroke {
        /// The way through the wall, from the side that was touched.
        var way: LevelSide
        var first: SIMD2<Int>
        var last: SIMD2<Int>
        /// The steps under the finger, or nil on the map, where nobody can tell.
        var steps: ClosedRange<Int>?
        var firstStep = 0
        var point: SIMD3<Float>
        var start: LevelMap
        var hasMoved = false
    }

    struct SlopeStroke {
        var first: SIMD2<Int>
        var last: SIMD2<Int>
        var height: Float
        var point: SIMD2<Float>
        var start: LevelMap
    }

    /// What happens to a cell.
    enum Action {
        case tiles(LevelBrush)
        case picture(LevelPaint)
        case wall(height: Int, side: LevelPaint?, top: LevelPaint?)
        case raise(Int, side: LevelPaint?)
        case mark(LevelMark)
        case clear(Clearing)

        var takesPictures: Bool { if case .clear(.pictures) = self { true } else { false } }

        var needsClosedWay: Bool {
            switch self {
            case .wall, .mark: true
            default: false
            }
        }
    }

    /// What an eraser takes away. What was touched first decides, so that nobody loses the floor below a wall.
    enum Clearing { case pictures, walls, everything }

    // MARK: Finding places

    /// The layers that a finger can touch. An upper story hides what is below it.
    private var reachable: (stack: LevelStack, layer: Int, grid: Int) {
        let ground = ground, map = ground.stack.maps[ground.layer]
        guard let elevation = map.elevation else { return (ground.stack, ground.layer, 0) }
        return (LevelStack(maps: [map]), 0, elevation)
    }

    /// What is under a finger. The layer is counted among those that lie on each other.
    func hit(_ touch: CanvasTouch) -> LevelHit? {
        let (stack, _, grid) = reachable
        guard var hit = stack.hit(touch.ray, grid: grid) else { return nil }
        if stack.maps.count < ground.stack.maps.count, hit.layer != nil { hit.layer = ground.layer }
        // Close to the horizon, one cell is as wide as a point.
        let camera = touch.camera, place = ground.stack.fromGrid.transform(point: hit.point)
        return camera.isOrthographic || simd_distance(place, camera.position) < max(camera.distance * 6, 60 * stack.cellLength) ? hit : nil
    }

    /// What a finger means that takes hold of what is there. A tree is in front of the ground behind it, except where it is clear.
    func thing(at touch: CanvasTouch) -> LevelHit? {
        let ground = hit(touch), (stack, layer, _) = reachable, project = editor.project
        // The eraser only takes away what is on the layer in hand.
        var picture = stack.picture(touch.ray, onMap: isMapInFront, only: tool.isClearing ? layer : nil) { paint, place in
            guard let sheet = project.sheet(paint.sheet) else { return false }
            // A finger is not exact enough for a stem.
            let image = sheet.composite, reach = max(Float(paint.size) / 8, 1)
            return [SIMD2<Float>.zero, SIMD2(-1, 0), SIMD2(1, 0), SIMD2(0, -1), SIMD2(0, 1)].contains { way in
                let pixel = paint.pixel(at: place) + way * reach, x = Int(pixel.x.rounded(.down)), y = Int(pixel.y.rounded(.down))
                return paint.area.contains(x, y) && image.bounds.contains(x, y) && image[x, y].a > 0
            }
        }
        guard isMapInFront || picture?.distance ?? .infinity < (ground?.distance ?? .infinity) + 1e-3, picture != nil else { return ground }
        if stack.maps.count < self.ground.stack.maps.count { picture?.layer = self.ground.layer }
        return picture
    }

    /// Another level that is closer to the finger than the one in hand.
    func enterLevel(_ touch: CanvasTouch) {
        let project = editor.project, ray = touch.ray
        var best: (object: UUID, layer: UUID, distance: Float)?
        for object in project.objects where object.isVisible && object.isLevel {
            for layer in object.layers where layer.level != nil && layer.isVisible {
                if let hit = layer.mesh.hit(ray), hit.distance < best?.distance ?? .infinity { best = (object.id, layer.id, hit.distance) }
            }
        }
        guard let best, best.object != project.activeObjectID || layer == nil else { return }
        clearSelection()
        editor.activateLayer(best.layer)
    }

    /// Goes on with the layer that something is on, unless there is something on the one in hand as well.
    func takeLayer(_ hit: LevelHit) {
        guard let number = hit.layer, let id = layer?.id, let ids = object?.levelStack(around: id)?.ids, ids.indices.contains(number), ids[number] != id else { return }
        let own = ground.stack.maps[ground.layer][hit.cell]
        guard !own.exists else { return }
        editor.activeLayerID = ids[number]
    }

    /// How high the ground is that a finger moves on, seen from the side. Nil on the map, where everything lies next to each other.
    private func level(at hit: LevelHit) -> Int? { isMapInFront ? nil : hit.layer == nil ? reachable.grid : ground.stack.top(at: hit.cell)?.height ?? 0 }

    private func cell(_ touch: CanvasTouch, at height: Float, near first: SIMD2<Int>) -> SIMD2<Int>? {
        guard let place = ground.stack.cell(touch.ray, at: height) else { return nil }
        let reach = 255
        return pointwiseMin(pointwiseMax(place, first &- reach), first &+ reach)
    }

    // MARK: Touches

    /// On the map, one finger draws like the Pencil does, because nothing there can be turned.
    private var drawsWithFinger: Bool { isMapInFront && tool != .select }
    var turnsWithTwoFingers: Bool { drawsWithFinger }

    func canGrab(_ touch: CanvasTouch) -> Bool { drawsWithFinger || tool == .select && grip(at: touch) != nil }

    func tap(_ touch: CanvasTouch) {
        hovered = nil
        if tool == .select { return select(touch) }
        beginStroke(touch)
        endStroke()
    }

    func beginStroke(_ touch: CanvasTouch) {
        hovered = nil
        flight.stop()
        if tool == .select { return beginSelecting(touch) }
        if tool == .objects {
            stroke = .objects
            return editor.modeling.beginStamping(touch)
        }
        takeLevel()
        enterLevel(touch)
        guard let hit = tool.isClearing ? thing(at: touch) : hit(touch) else { return }
        // Every other tool changes what is there.
        if !tool.adds, hit.layer == nil, !tool.isClearing {
            guard tool.worksOnNothing, layer != nil else { return editor.notice = Editor.Notice(text: "Draw Some Tiles First", symbol: LevelTool.tile(.free).symbol) }
        }
        guard layer != nil || tool.adds else { return }
        editor.beginChange(tool.stepName)
        if layer == nil { addLevel() }
        if tool.changesLayer { takeLayer(hit) }
        guard let layer, layer.isMovable, let map = layer.level else {
            editor.cancelChange()
            return editor.notice = Editor.Notice(text: layer?.isVisible == false ? "Layer Is Hidden" : "Layer Is Locked", symbol: layer?.isVisible == false ? "eye.slash" : "lock")
        }
        if tool.isMark, !hasCollision { hasCollision = true }
        begin(at: hit, touch, map)
    }

    private func begin(at hit: LevelHit, _ touch: CanvasTouch, _ map: LevelMap) {
        let wallPaint = brush(wall)?.picture, height = hit.point.y, level = level(at: hit)
        func paintCells(_ action: Action, at place: SIMD2<Int>? = nil) {
            let place = place ?? hit.cell
            stroke = .cells(CellStroke(action: action, height: height, first: place, last: place, level: level))
            draw([place])
        }
        func layOut(_ action: Action, _ layout: Layout) {
            stroke = .shape(ShapeStroke(action: action, height: height, first: hit.cell, last: hit.cell, level: level, start: map, layout: layout))
            draw(to: hit.cell)
        }
        switch tool {
        case .tile(let style):
            guard let brush = brush(floor) else { return }
            noteTile(floor)
            if case .side(let side, let step) = hit.part, !isMapInFront {
                stroke = .sides(SideStroke(side: side, first: hit.cell, step: step, brush: self.brush(floor)))
                return paintSide(hit)
            }
            switch style {
            case .free: paintCells(.tiles(brush))
            case .line: layOut(.tiles(brush), .line)
            case .rectangle: layOut(.tiles(brush), .area)
            }
        case .stand:
            guard let picture = brush(floor)?.picture else { return }
            noteTile(floor)
            paintCells(.picture(picture))
        case .fill(let isEverywhere): fill(hit, isEverywhere: isEverywhere)
        case .wall(let style):
            noteTile(wall)
            let action = Action.wall(height: wallHeight, side: wallPaint, top: roof.flatMap(brush)?.picture)
            switch style {
            case .free: paintCells(action)
            case .line: layOut(action, .line)
            case .room: layOut(action, .rim)
            }
        case .raise(let scope): raise(scope, hit, touch, map, side: wallPaint, paint: { paintCells($0) }, layOut: { layOut($0, .area) })
        case .opening: beginOpening(hit, map)
        case .slope:
            stroke = .slope(SlopeStroke(first: hit.front, last: hit.front, height: height, point: SIMD2(hit.point.x, hit.point.z), start: map))
            drawSlope()
        case .mark(let isOpen):
            let mark: LevelMark = isOpen ? .open : .blocked
            // Going over the same place again takes the mark away.
            paintCells(.mark(map[hit.cell].mark == mark ? .automatic : mark))
        case .clear(let scope):
            let cell = map[hit.cell], clearing: Clearing = cell.picture != 0 ? .pictures : cell.solid != 0 || cell.slope != nil || cell.depth > 0 ? .walls : .everything
            switch scope {
            case .area: layOut(.clear(.everything), .area)
            case .connected: apply(.clear(clearing), to: map.region(.connected, around: hit.cell))
            default: paintCells(.clear(clearing))
            }
        case .select, .objects: break
        }
    }

    func moveStroke(_ touch: CanvasTouch) {
        switch stroke {
        case .none: break
        case .cells(let cells) where cells.action.takesPictures:
            // Trees go one by one, as soon as the finger comes to them.
            if let hit = thing(at: touch), hit.part == .picture { draw([hit.cell]) }
        case .cells(var cells):
            guard let place = cell(touch, at: cells.height, near: cells.first), place != cells.last else { return }
            var way = ModelingController.line(from: SIMD3(cells.last, 0), to: SIMD3(place, 0)).map { SIMD2($0.x, $0.y) }
            if cells.action.needsClosedWay { way = Self.closed(way, from: cells.last) }
            cells.last = place
            stroke = .cells(cells)
            draw(way)
        case .shape(let shape):
            guard let place = cell(touch, at: shape.height, near: shape.first), place != shape.last else { return }
            draw(to: place)
        case .sides: if let hit = hit(touch) { paintSide(hit) }
        case .pull(let pull): move(pull, touch)
        case .opening(let opening): move(opening, touch)
        case .slope(var slope):
            guard let place = cell(touch, at: slope.height, near: slope.first), place != slope.last else { return }
            slope.last = place
            stroke = .slope(slope)
            drawSlope()
        case .box, .move, .carry: moveSelecting(touch)
        case .objects: editor.modeling.moveStroke(touch)
        }
    }

    /// Goes around corners, because two walls that only touch at an edge leave a gap.
    private static func closed(_ way: [SIMD2<Int>], from start: SIMD2<Int>) -> [SIMD2<Int>] {
        var result: [SIMD2<Int>] = [], last = start
        for place in way {
            if place.x != last.x, place.y != last.y { result.append(SIMD2(place.x, last.y)) }
            result.append(place)
            last = place
        }
        return result
    }

    func endStroke() {
        defer {
            stroke = .none
            dragLabel = nil
            remember()
        }
        switch stroke {
        case .none: return
        case .box, .move, .carry: return endSelecting()
        case .objects: return editor.modeling.endStroke()
        default: finishChange()
        }
    }

    /// A stroke that left everything as it was is no step, or undo would seem to do nothing.
    func finishChange() {
        let before = editor.projectBeforeChange, after = editor.project
        func versions(_ project: Project) -> [Revision] { project.allLayers.compactMap(\.level?.revision) }
        let isSame = before.objects.count == after.objects.count && before.layers.count == after.layers.count && versions(before) == versions(after)
        if isSame { return editor.cancelChange() }
        editor.endChange()
        followInCorner()
    }

    func cancelStroke() {
        switch stroke {
        case .none: return
        case .box(let box): selection = box.kept
        case .objects: editor.modeling.cancelStroke()
        default: editor.cancelChange()
        }
        stroke = .none
        dragLabel = nil
    }

    // MARK: Cells

    /// Changes some cells that the finger has just come to.
    private func draw(_ places: [SIMD2<Int>]) {
        guard case .cells(var cells) = stroke else { return }
        var next: [(place: SIMD2<Int>, part: SIMD2<Int>)] = []
        for place in places {
            switch cells.action {
            case .tiles(let brush):
                // The pattern of the brush goes on where the stroke has begun.
                for stamp in brush.stamp(around: place) where cells.done.insert(stamp.place).inserted {
                    let way = stamp.place &- cells.first
                    next.append((stamp.place, brush.middle &+ SIMD2(way.x, -way.y)))
                }
            case .picture(let picture):
                // Wide pictures stand next to each other.
                let isFree = cells.done.allSatisfy { $0.y != place.y || abs($0.x - place.x) >= picture.columns }
                if isFree, cells.done.insert(place).inserted { next.append((place, .zero)) }
            default: if cells.done.insert(place).inserted { next.append((place, .zero)) }
            }
        }
        stroke = .cells(cells)
        let action = cells.action, level = cells.level
        apply(action, next, on: level)
    }

    /// Lays the shape out again, now up to another cell.
    private func draw(to place: SIMD2<Int>) {
        guard case .shape(var shape) = stroke else { return }
        shape.last = place
        stroke = .shape(shape)
        let way = place &- shape.first, low = pointwiseMin(shape.first, place), high = pointwiseMax(shape.first, place)
        var cells: [(place: SIMD2<Int>, part: SIMD2<Int>)] = [], inside: [SIMD2<Int>] = []
        switch shape.layout {
        case .line:
            let isLevel = abs(way.x) >= abs(way.y), end = isLevel ? way.x : way.y
            var breadth = 1, middle = SIMD2<Int>.zero
            if case .tiles(let brush) = shape.action { (breadth, middle) = (isLevel ? brush.rows : brush.columns, brush.middle) }
            for step in min(end, 0)...max(end, 0) {
                for row in 0..<breadth {
                    cells.append(isLevel ? (shape.first &+ SIMD2(step, middle.y - row), SIMD2(step, row)) : (shape.first &+ SIMD2(row - middle.x, step), SIMD2(row, -step)))
                }
            }
            dragLabel = "\(abs(end) + 1)"
        case .area, .rim:
            for z in low.y...high.y {
                for x in low.x...high.x {
                    let place = SIMD2(x, z)
                    if shape.layout == .rim, x > low.x, x < high.x, z > low.y, z < high.y { inside.append(place) } else { cells.append((place, SIMD2(x - low.x, high.y - z))) }
                }
            }
            dragLabel = "\(high.x - low.x + 1) × \(high.y - low.y + 1)"
        }
        let start = shape.start, level = shape.level, floor = inside.isEmpty ? nil : brush(floor)
        change { $0 = start }
        apply(shape.action, cells, on: level)
        guard let floor else { return }
        // A room comes with a floor, wherever there is none yet.
        change { map in
            for place in inside where !map[place].exists {
                if let paint = floor.paint(SIMD2(place.x - low.x, high.y - place.y), at: place) { map[place].floor = map.number(of: paint) }
            }
        }
    }

    private func apply(_ action: Action, to places: some Sequence<SIMD2<Int>>) { apply(action, places.map { ($0, .zero) }, on: nil) }

    private func apply(_ action: Action, _ cells: [(place: SIMD2<Int>, part: SIMD2<Int>)], on level: Int?) {
        var cells = cells
        if let level {
            let stack = ground.stack, grid = reachable.grid
            cells.removeAll { (stack.top(at: $0.place)?.height ?? grid) != level }
        }
        guard !cells.isEmpty else { return }
        let stand: LevelStand = if case .stand(let stand) = tool { stand } else { .cross }
        change { map in
            switch action {
            case .tiles(let brush):
                for (place, part) in cells {
                    guard let paint = brush.paint(part, at: place) else { continue }
                    let number = map.number(of: paint)
                    // What can be seen from above gets the tile.
                    map.update([place]) { if $1.solid != 0 { $1.top = number } else { $1.floor = number } }
                }
            case .picture(let picture):
                let number = map.number(of: picture)
                map.update(cells.map(\.place)) { ($1.picture, $1.stand) = (number, stand) }
            case .wall(let height, let side, let top):
                let side = side.map { map.number(of: $0) } ?? 0, top = top.map { map.number(of: $0) } ?? 0
                map.update(cells.map(\.place)) { _, cell in
                    (cell.solid, cell.depth, cell.slope) = (LevelCell.steps(height), 0, nil)
                    (cell.side, cell.top) = (side, top)
                }
            case .raise(let height, let side):
                let side = side.map { map.number(of: $0) } ?? 0
                map.update(cells.map(\.place)) { _, cell in
                    guard cell.exists else { return }
                    cell.setHeight(height)
                    cell.slope = nil
                    if cell.side == 0, height != 0 { cell.side = side }
                }
            case .mark(let mark): map.update(cells.map(\.place)) { if $1.exists || mark != .open { $1.mark = mark } }
            case .clear(let clearing):
                map.update(cells.map(\.place)) { _, cell in
                    switch clearing {
                    case .pictures: cell.picture = 0
                    case .walls:
                        // The floor below comes back, and a wall without one is gone.
                        (cell.solid, cell.depth, cell.slope, cell.side, cell.top) = (0, 0, nil, 0, 0)
                        if cell.floor == 0 { cell = LevelCell() }
                    case .everything: cell = LevelCell()
                    }
                }
            }
        }
    }

    // MARK: Filling

    private func fill(_ hit: LevelHit, isEverywhere: Bool) {
        guard let brush = brush(floor), let map = layer?.level else { return }
        noteTile(floor)
        let cells = map.region(isEverywhere ? .sameTile : .connected, around: hit.cell)
        if case .side = hit.part, !isMapInFront {
            // On a wall, all of it gets the new picture.
            let old = map[hit.cell].side
            var walls: Set<SIMD2<Int>> = []
            if isEverywhere { map.forEachCell { if $1.solid != 0, $1.side == old { walls.insert($0) } } } else { walls = map.wall(around: hit.cell) }
            return change { map in
                let number = map.number(of: brush.picture)
                map.update(walls) { $1.side = number }
            }
        }
        apply(.tiles(brush), cells.map { place in
            let way = place &- hit.cell
            return (place, brush.middle &+ SIMD2(way.x, -way.y))
        }, on: nil)
    }

    private func paintSide(_ hit: LevelHit) {
        guard case .sides(var sides) = stroke, case .side(let side, let step) = hit.part, side == sides.side, let brush = sides.brush else { return }
        guard sides.done.insert(LevelSpotKey(cell: hit.cell, side: side, step: step)).inserted else { return }
        stroke = .sides(sides)
        guard hit.layer == ground.layer || hit.layer == nil || ground.stack.maps.count == 1 else { return }
        // Seen from outside, to the right and up.
        let way = hit.cell &- sides.first, right = side.right.way, across = way.x * right.x + way.y * right.y
        guard let paint = brush.paint(brush.middle &+ SIMD2(across, step - sides.step), at: hit.cell &+ SIMD2(step, step)) else { return }
        change { map in
            guard map[hit.cell].solid != 0 else { return }
            map[hit.cell, side, step] = map.number(of: paint)
        }
    }

    // MARK: Raising

    private func raise(
        _ scope: RaiseScope, _ hit: LevelHit, _ touch: CanvasTouch, _ map: LevelMap, side: LevelPaint?, paint: (Action) -> Void, layOut: (Action) -> Void
    ) {
        let action = Action.raise(raisedHeight, side: side)
        if scope == .area { return layOut(action) }
        if isMapInFront, scope == .cell { return paint(action) }
        guard map[hit.cell].exists else { return }
        let cells: [SIMD2<Int>] = switch scope {
        case .connected: Array(map.region(.connected, around: hit.cell))
        case .sameTile: Array(map.region(.sameTile, around: hit.cell))
        default: [hit.cell]
        }
        // On the map there is no up, and a tap only knows the height in the bar.
        apply(action, to: cells)
        guard !isMapInFront else { return }
        stroke = .pull(PullStroke(cells: cells, point: ground.stack.fromGrid.transform(point: hit.point), ray: touch.ray, height: map[hit.cell].height, start: map))
    }

    private func move(_ pull: PullStroke, _ touch: CanvasTouch) {
        let up = ground.stack.fromGrid.transform(direction: .up).normalizedOrZero
        guard let first = pull.ray.parameter(alongAxis: up, through: pull.point), let last = touch.ray.parameter(alongAxis: up, through: pull.point) else { return }
        let steps = Int(((last - first) / ground.stack.stepLength).rounded(.toNearestOrAwayFromZero)), height = min(max(pull.height + steps, -LevelCell.deepest), LevelCell.highest)
        let side = brush(wall)?.picture, label = "\(height)"
        guard label != dragLabel else { return }
        dragLabel = label
        if height != 0 { raisedHeight = height }
        change { map in
            map = pull.start
            let number = side.map { map.number(of: $0) } ?? 0
            // Cells that were not as high keep their distance.
            map.update(pull.cells) { _, cell in
                cell.setHeight(cell.height + height - pull.height)
                if cell.side == 0, cell.height != 0 { cell.side = number }
            }
        }
    }

    // MARK: Openings

    /// How many steps a door is high, and where a window begins and ends.
    private func standardOpening(isWindow: Bool, in height: Int) -> Range<Int> {
        let stack = ground.stack, tile = max(Int((Float(stack.cell) / Float(stack.step)).rounded()), 1)
        // A window in a low wall has no room for anything above it.
        return isWindow ? min(tile, max(height - tile, 0))..<max(min(2 * tile, height), 1) : 0..<2 * tile
    }

    private func beginOpening(_ hit: LevelHit, _ map: LevelMap) {
        let cell = map[hit.cell]
        guard cell.solid != 0 else {
            return editor.notice = Editor.Notice(text: "Tap a Wall", symbol: tool.symbol)
        }
        // Tapping an opening once more closes it.
        if cell.solid != LevelCell.steps(cell.height), hit.part == .ground || hit.part == .under || isMapInFront {
            let way = map.passage(through: hit.cell)
            return change { map in map.update(map.throughWall(from: hit.cell, way)) { $1.solid = LevelCell.steps($1.height) } }
        }
        var way = map.passage(through: hit.cell), step: Int?
        if case .side(let side, let touched) = hit.part { (way, step) = (side.opposite, touched) }
        stroke = .opening(OpeningStroke(
            way: way, first: hit.cell, last: hit.cell, steps: step.map { $0...$0 }, firstStep: step ?? 0, point: ground.stack.fromGrid.transform(point: hit.point), start: map))
        drawOpening()
    }

    private func move(_ opening: OpeningStroke, _ touch: CanvasTouch) {
        var next = opening
        let stack = ground.stack, across = opening.way.right.way
        if opening.steps != nil {
            // On the wall itself, a finger chooses both the width and the height.
            let normal = stack.fromGrid.transform(direction: opening.way.direction).normalizedOrZero
            guard let distance = touch.ray.distance(toPlaneAt: opening.point, normal: normal) else { return }
            let point = stack.toGrid.transform(point: touch.ray.point(at: distance)), base = stack.base(of: ground.layer, at: opening.first).height
            let place = SIMD2(Int(point.x.rounded(.down)), Int(point.z.rounded(.down)))
            next.last = across.x != 0 ? SIMD2(place.x, opening.first.y) : SIMD2(opening.first.x, place.y)
            let step = min(max(Int((point.y - Float(base)).rounded(.down)), 0), LevelCell.highest - 1)
            next.steps = min(step, opening.firstStep)...max(step, opening.firstStep)
        } else {
            guard let place = cell(touch, at: stack.toGrid.transform(point: opening.point).y, near: opening.first) else { return }
            next.last = across.x != 0 ? SIMD2(place.x, opening.first.y) : SIMD2(opening.first.x, place.y)
        }
        guard next.last != opening.last || next.steps != opening.steps else { return }
        next.hasMoved = true
        stroke = .opening(next)
        drawOpening()
    }

    private func drawOpening() {
        guard case .opening(let opening) = stroke, case .opening(let isWindow) = tool else { return }
        let start = opening.start, height = start[opening.first].height, standard = standardOpening(isWindow: isWindow, in: height)
        var steps = standard
        if opening.hasMoved, let range = opening.steps {
            // A door always begins on the floor.
            steps = isWindow ? range.lowerBound..<range.upperBound + 1 : 0..<range.upperBound + 1
        }
        let low = pointwiseMin(opening.first, opening.last), high = pointwiseMax(opening.first, opening.last)
        change { map in
            map = start
            for z in low.y...high.y {
                for x in low.x...high.x where map[SIMD2(x, z)].solid != 0 {
                    let cells = map.throughWall(from: SIMD2(x, z), opening.way)
                    map.update(cells) { $1.open(steps) }
                    // Whoever walks through stands on the floor of the room.
                    guard steps.lowerBound == 0, let last = cells.last else { continue }
                    let inside = map[last &+ opening.way.way].floor, outside = map[SIMD2(x, z) &- opening.way.way].floor
                    map.update(cells) { if $1.floor == 0 { $1.floor = inside != 0 ? inside : outside } }
                }
            }
        }
        if opening.hasMoved { dragLabel = "\(max(high.x - low.x, high.y - low.y) + 1) × \(steps.count)" }
    }

    // MARK: Ramps and stairs

    private func drawSlope() {
        guard case .slope(let slope) = stroke, case .slope(let isStairs) = tool else { return }
        let start = slope.start, side = brush(wall)?.picture, floor = brush(floor)?.picture
        guard let ramp = start.ramp(from: slope.first, to: slope.last, near: slope.point) else {
            change { $0 = start }
            return
        }
        change { map in
            map = start
            let wall = side.map { map.number(of: $0) } ?? 0, ground = floor.map { map.number(of: $0) } ?? 0
            for (index, place) in ramp.cells.enumerated() {
                map.update([place]) { _, cell in
                    let level = ramp.height + index / ramp.count
                    if cell.floor == 0 { cell.floor = ground }
                    if cell.height != level { cell.setHeight(level) }
                    cell.slope = LevelSlope(side: ramp.side, part: index % ramp.count, count: ramp.count, isStairs: isStairs)
                    if cell.side == 0 { cell.side = wall }
                }
            }
        }
    }
}

nonisolated extension LevelMap {
    /// Walls that touch each other and show the same tiles.
    func wall(around place: SIMD2<Int>) -> Set<SIMD2<Int>> {
        let paint = self[place].side
        var result: Set = [place], next = [place]
        while let place = next.popLast() {
            for side in LevelSide.allCases {
                let other = place &+ side.way, cell = self[other]
                if cell.solid != 0, cell.side == paint, result.insert(other).inserted { next.append(other) }
            }
        }
        return result
    }

    /// The way through a wall, where it is thinnest.
    func passage(through place: SIMD2<Int>) -> LevelSide {
        func thickness(_ side: LevelSide) -> Int { throughWall(from: place, side).count + throughWall(from: place, side.opposite).count }
        return thickness(.north) <= thickness(.east) ? .north : .east
    }

    /// All cells of a wall that lie behind each other. Whatever is thicker than a few cells is no wall.
    func throughWall(from place: SIMD2<Int>, _ way: LevelSide) -> [SIMD2<Int>] {
        var result = [place]
        while result.count < 6, case let next = result[result.count - 1] &+ way.way, self[next].solid != 0 { result.append(next) }
        return result.count < 6 ? result : [place]
    }

    struct Ramp: Equatable {
        var cells: [SIMD2<Int>]
        var side: LevelSide
        /// Where it begins, in steps, and how many cells it takes for each step.
        var height: Int
        var count: Int
    }

    /// Finds a ramp from one cell to another. For a tap, it is the one that leads up to the closest higher place. Longer ways make it less steep.
    func ramp(from first: SIMD2<Int>, to last: SIMD2<Int>, near point: SIMD2<Float>) -> Ramp? {
        let height = self[first].height
        guard first != last else {
            // As steep as it gets, away from whatever is higher.
            let local = point - SIMD2<Float>(first) - 0.5
            let sides = LevelSide.allCases.filter { self[first &+ $0.way].height > height && self[first &+ $0.way].slope == nil }
            guard let side = sides.max(by: { dot(SIMD2<Float>($0.way), local) < dot(SIMD2<Float>($1.way), local) }) else {
                return Ramp(cells: [first], side: .north, height: height, count: 1)
            }
            var rise = self[first &+ side.way].height - height, cells = [first]
            // Nothing that is there already gets buried.
            while cells.count < rise, case let next = cells[0] &- side.way, self[next].height == height, self[next].slope == nil { cells.insert(next, at: 0) }
            rise = min(rise, cells.count)
            return Ramp(cells: cells, side: side, height: self[first &+ side.way].height - rise, count: 1)
        }
        let way = last &- first, isLevel = abs(way.x) >= abs(way.y), length = max(abs(way.x), abs(way.y))
        let side: LevelSide = isLevel ? (way.x > 0 ? .east : .west) : (way.y > 0 ? .south : .north), end = first &+ side.way &* length
        let reached = self[end].height, isHigher = reached > height
        // The last cell belongs to the ramp unless it is where the ramp leads to.
        let room = isHigher ? length : length + 1, rise = isHigher ? min(reached - height, room) : 1, count = min(max(room / rise, 1), LevelSlope.longest)
        let cells = (0..<rise * count).map { first &+ side.way &* (room - rise * count + $0) }
        return Ramp(cells: cells, side: side, height: isHigher ? reached - rise : height, count: count)
    }
}
