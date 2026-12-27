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
        /// A shape of a collision.
        case collision(CollisionStroke)
        /// The object brush, which works like the one of Model mode.
        case objects
    }

    /// Changes every cell that the finger passes.
    struct CellStroke {
        var action: Action
        /// In steps. The finger stays on this level, whatever it seems to pass on the way.
        var height: Float
        var pieces: Pieces
        /// The piece that the finger was on last.
        var last = SIMD2<Int>.zero
        var done: Set<SIMD2<Int>> = []
        /// Seen from the side, only cells as high as the first one are meant. In parts of a step, and nil on the map.
        var level: Int32?
    }

    /// A line or a rectangle from the first piece to the one under the finger.
    struct ShapeStroke {
        var action: Action
        var height: Float
        var pieces: Pieces
        var last = SIMD2<Int>.zero
        var level: Int32?
        var start: LevelMap
        var layout: Layout
    }

    enum Layout { case line, area, rim }

    /// Single sides of walls.
    struct SideStroke {
        var side: LevelSide
        /// Where the first tile begins, counted to the right as seen from outside, and how many cells it is to the next one.
        var first: Int
        var unit: Int
        var step: Int
        var brush: LevelBrush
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
        /// How high the one that was touched has been, in steps.
        var height: Float
        var start: LevelMap
    }

    /// Opens a wall. It goes all the way through.
    struct OpeningStroke {
        /// The way through the wall, from the side that was touched.
        var way: LevelSide
        var first: SIMD2<Int>
        var last: SIMD2<Int>
        /// Where it begins along the wall when it is as wide as a tile.
        var corner: Int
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
        /// Heights are in parts of a step.
        case wall(height: Int, side: LevelPaint?, top: LevelPaint?)
        case raise(Int, side: LevelPaint?, slopes: Bool)
        case clear(Clearing)

        var takesPictures: Bool { if case .clear(.pictures) = self { true } else { false } }

        var needsClosedWay: Bool { if case .wall = self { true } else { false } }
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
        return camera.isOrthographic || simd_distance(place, camera.position) < max(camera.distance * 6, 60 * stack.tileLength) ? hit : nil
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
    private func level(at hit: LevelHit) -> Int32? { isMapInFront ? nil : hit.layer == nil ? Int32(reachable.grid * LevelCell.parts) : ground.stack.top(at: hit.cell)?.peak ?? 0 }

    /// The cell below a finger, at the height where it began. Where the ground leans, a finger that stays on it goes up and down with it.
    func cell(_ touch: CanvasTouch, at height: Float, near first: SIMD2<Int>, on level: Int32? = nil) -> SIMD2<Int>? {
        var found = ground.stack.cell(touch.ray, at: height)
        if let level, let hit = hit(touch), hit.part == .ground || hit.part == .top, let top = ground.stack.top(at: hit.cell), top.peak == level, top.rise != .zero { found = hit.cell }
        guard let place = found else { return nil }
        let reach = 255 * tileCells
        return pointwiseMin(pointwiseMax(place, first &- reach), first &+ reach)
    }

    // MARK: Touches

    /// On the map, one finger draws like the Pencil does, because nothing there can be turned.
    private var drawsWithFinger: Bool { isMapInFront && tool != .select }
    var turnsWithTwoFingers: Bool { drawsWithFinger }

    func canGrab(_ touch: CanvasTouch) -> Bool { drawsWithFinger || (tool.isCollision ? canGrabShape(touch) : tool == .select && grip(at: touch) != nil) }

    func tap(_ touch: CanvasTouch) {
        hovered = nil
        if tool == .select { return select(touch) }
        if tool.isCollision { return tapShape(touch) }
        beginStroke(touch)
        endStroke()
    }

    func beginStroke(_ touch: CanvasTouch) {
        hovered = nil
        stopFlight()
        if tool == .select { return beginSelecting(touch) }
        if tool == .objects {
            stroke = .objects
            return editor.modeling.beginStamping(touch)
        }
        if tool.isCollision { return beginShape(touch) }
        takeLevel()
        enterLevel(touch)
        if isGridTooFine { return editor.notice = Editor.Notice(text: "Grid too fine for this level", symbol: "grid") }
        guard let hit = tool.isClearing ? thing(at: touch) : hit(touch) else { return }
        // Every other tool changes what is there.
        if !tool.adds, hit.layer == nil, !tool.isClearing {
            guard tool.worksOnNothing, layer != nil else { return editor.notice = Editor.Notice(text: "Draw some tiles first", symbol: LevelTool.tile(.free).symbol) }
        }
        guard layer != nil || tool.adds else { return }
        editor.beginChange(tool.stepName(at: raisedHeight))
        if layer == nil { addLevel() }
        if tool.changesLayer { takeLayer(hit) }
        guard let layer, layer.isMovable, let map else {
            editor.cancelChange()
            return editor.notice = .cannotChange(layer)
        }
        begin(at: hit, touch, map)
    }

    private func begin(at hit: LevelHit, _ touch: CanvasTouch, _ map: LevelMap) {
        let wallPaint = brush(wall)?.picture, height = hit.point.y, level = level(at: hit), cells = gridCell(hit.cell)
        func paintCells(_ action: Action, _ pieces: Pieces) {
            stroke = .cells(CellStroke(action: action, height: height, pieces: pieces, level: level))
            draw([.zero])
        }
        func layOut(_ action: Action, _ layout: Layout, _ pieces: Pieces) {
            stroke = .shape(ShapeStroke(action: action, height: height, pieces: pieces, level: level, start: map, layout: layout))
            draw(to: .zero)
        }
        switch tool {
        case .tile(let style):
            guard let brush = brush(floor) else { return }
            noteTile(floor)
            if case .side(let side, let step) = hit.part, !isMapInFront { return beginSides(side, step, hit, brush) }
            let pieces = pieces(for: brush, at: hit)
            switch style {
            case .free: paintCells(.tiles(brush), pieces)
            case .line: layOut(.tiles(brush), .line, pieces)
            case .rectangle: layOut(.tiles(brush), .area, pieces)
            }
        case .fill(let isEverywhere): fill(hit, isEverywhere: isEverywhere)
        case .wall(let style):
            noteTile(wall)
            let action = Action.wall(height: Self.parts(wallHeight), side: wallPaint, top: roof.flatMap(brush)?.picture)
            switch style {
            case .free: paintCells(action, cells)
            case .line: layOut(action, .line, cells)
            case .room: layOut(action, .rim, cells)
            }
        case .raise(let scope): raise(scope, hit, touch, map, side: wallPaint, paint: { paintCells($0, cells) }, layOut: { layOut($0, .area, cells) })
        case .opening: beginOpening(hit, map)
        case .slope:
            stroke = .slope(SlopeStroke(first: hit.front, last: hit.front, height: height, point: SIMD2(hit.point.x, hit.point.z), start: map))
            drawSlope()
        case .clear(let scope):
            let cell = map[hit.cell], clearing: Clearing = cell.picture != 0 ? .pictures : cell.solid != 0 || cell.slope != nil || cell.depth > 0 || !cell.isWhole ? .walls : .everything
            switch scope {
            case .area: layOut(.clear(.everything), .area, cells)
            case .connected: apply(.clear(clearing), to: map.region(.connected, around: hit.cell))
            default: paintCells(.clear(clearing), cells)
            }
        case .select, .objects, .collision: break
        }
    }

    func moveStroke(_ touch: CanvasTouch) {
        switch stroke {
        case .none: break
        case .cells(let cells) where cells.action.takesPictures:
            // Trees go one by one, as soon as the finger comes to them.
            if let hit = thing(at: touch), hit.part == .picture { draw([cells.pieces.piece(hit.cell)]) }
        case .cells(var cells):
            guard let place = cell(touch, at: cells.height, near: cells.pieces.corner, on: cells.level).map(cells.pieces.piece), place != cells.last else { return }
            var way = ModelingController.line(from: SIMD3(cells.last, 0), to: SIMD3(place, 0)).map { SIMD2($0.x, $0.y) }
            if cells.action.needsClosedWay { way = Self.closed(way, from: cells.last) }
            cells.last = place
            stroke = .cells(cells)
            draw(way)
        case .shape(let shape):
            guard let place = cell(touch, at: shape.height, near: shape.pieces.corner, on: shape.level).map(shape.pieces.piece), place != shape.last else { return }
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
        case .collision(let shape): moveShape(shape, touch)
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
        case .collision(let shape): return endShape(shape)
        case .objects: return editor.modeling.endStroke()
        default: finishChange()
        }
    }

    /// A stroke that left everything as it was is no step, or undo would seem to do nothing.
    func finishChange() {
        let before = editor.projectBeforeChange, after = editor.project
        func versions(_ project: Project) -> [Revision] { project.allLayers.compactMap { $0.level?.revision ?? ($0.isMade ? nil : $0.mesh.revision) } }
        // Smaller cells on their own are no change that anybody would see.
        let (old, new) = (versions(before), versions(after))
        let isSame = before.objects.count == after.objects.count && before.layers.count == after.layers.count && old.count == new.count && zip(old, new).allSatisfy(isSame)
        if isSame { return editor.cancelChange() }
        editor.endChange()
        followInCorner()
    }

    /// Everything that is typed before the keys close is one step.
    func typeHeight(_ isTyping: Bool) { if isTyping { editor.beginChange(StepName("Height", "arrow.up.and.down")) } else { finishChange() } }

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

    /// Changes some pieces that the finger has just come to.
    private func draw(_ places: [SIMD2<Int>]) {
        guard case .cells(var cells) = stroke else { return }
        // The pattern of a brush goes on where the stroke has begun.
        let next = places.flatMap(cells.pieces.cells).filter { cells.done.insert($0).inserted }.map { (place: $0, part: cells.pieces.part($0)) }
        stroke = .cells(cells)
        apply(cells.action, next, on: cells.level)
    }

    /// Lays the shape out again, now up to another piece.
    private func draw(to place: SIMD2<Int>) {
        guard case .shape(var shape) = stroke else { return }
        shape.last = place
        stroke = .shape(shape)
        let pieces = shape.pieces, unit = pieces.unit, brush = (low: pieces.corner &+ pieces.start, high: pieces.corner &+ pieces.start &+ pieces.size &- 1)
        var low = pieces.corner &+ pointwiseMin(place, .zero) &* unit, high = pieces.corner &+ (pointwiseMax(place, .zero) &+ 1) &* unit &- 1
        var cells: [(place: SIMD2<Int>, part: SIMD2<Int>)] = [], inside: [SIMD2<Int>] = []
        /// Where the picture of a brush begins: its lower left corner.
        var foot = SIMD2(low.x, high.y)
        switch shape.layout {
        case .line:
            // As broad as the brush, and with its pattern from the first piece on.
            let axis = abs(place.x) >= abs(place.y) ? 1 : 0
            (low[axis], high[axis]) = (brush.low[axis], brush.high[axis])
            foot = axis == 1 ? SIMD2(pieces.corner.x, brush.high.y) : SIMD2(brush.low.x, pieces.corner.y + unit - 1)
            dragLabel = tiles(high[1 - axis] - low[1 - axis] + 1)
        case .area, .rim: dragLabel = "\(tiles(high.x - low.x + 1)) × \(tiles(high.y - low.y + 1))"
        }
        for z in low.y...high.y {
            for x in low.x...high.x {
                let place = SIMD2(x, z)
                if shape.layout == .rim, x >= low.x + unit, x <= high.x - unit, z >= low.y + unit, z <= high.y - unit { inside.append(place) } else { cells.append((place, SIMD2(x - foot.x, foot.y - z))) }
            }
        }
        let start = shape.start, level = shape.level, floor = inside.isEmpty ? nil : self.brush(floor)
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

    private func apply(_ action: Action, _ cells: [(place: SIMD2<Int>, part: SIMD2<Int>)], on level: Int32?) {
        var cells = cells
        if let level {
            let stack = ground.stack, grid = Int32(reachable.grid * LevelCell.parts)
            cells.removeAll { (stack.top(at: $0.place)?.peak ?? grid) != level }
        }
        guard !cells.isEmpty else { return }
        let bases = bases
        change { map in
            switch action {
            case .tiles(let brush):
                for (place, part) in cells {
                    guard let paint = brush.paint(part, at: place) else { continue }
                    let number = map.number(of: paint)
                    // What can be seen from above gets the tile.
                    map.update([place]) { if $1.solid != 0 { $1.top = number } else { $1.floor = number } }
                }
            case .wall(let height, let side, let top):
                let side = side.map { map.number(of: $0) } ?? 0, top = top.map { map.number(of: $0) } ?? 0
                map.update(cells.map(\.place)) { _, cell in
                    // On ground that slopes up, a wall begins at the lowest corner.
                    if cell.solid == 0 { cell.lift = cell.rise.min() }
                    (cell.solid, cell.slope, cell.rise) = (0, nil, .zero)
                    cell.setPeak(height)
                    (cell.side, cell.top) = (side, top)
                }
            case .raise(let height, let side, let slopes):
                let side = side.map { map.number(of: $0) } ?? 0
                if slopes { return map.lean(cells.map(\.place), to: .level(height), side: side, on: bases) }
                map.update(cells.map(\.place)) { _, cell in
                    guard cell.exists else { return }
                    cell.setPeak(height)
                    (cell.slope, cell.rise, cell.lift) = (nil, .zero, 0)
                    if cell.side == 0, height != 0 { cell.side = side }
                }
            case .clear(let clearing):
                // Ground that slopes up to one of them goes down with it.
                if case .walls = clearing { map.lean(cells.map(\.place).filter { map[$0].solid == 0 && map[$0].rise != .zero }, to: .level(0), side: 0, on: bases) }
                map.update(cells.map(\.place)) { _, cell in
                    switch clearing {
                    case .pictures: cell.picture = 0
                    case .walls:
                        // The floor below comes back, and a wall without one is gone.
                        cell.rise = SIMD4(repeating: cell.solid != 0 ? cell.lift : 0)
                        (cell.solid, cell.depth, cell.slope, cell.side, cell.top, cell.cut, cell.lift) = (0, 0, nil, 0, 0, 0, 0)
                        if cell.floor == 0 { cell = LevelCell() }
                    case .everything: cell = LevelCell()
                    }
                }
            }
        }
    }

    // MARK: Filling

    private func fill(_ hit: LevelHit, isEverywhere: Bool) {
        guard let brush = brush(floor), let map else { return }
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
        // Tiles stay where they are, only with another picture. Some may lie between the others.
        let corner = map.tileCorners(), first = corner(hit.cell), count = tileCells, pieces = pieces(for: brush, from: first, unit: count)
        apply(.tiles(brush), cells.map { place in
            let own = corner(place)
            return (place, pieces.part(first &+ (own &- first).divided(by: count) &* count &+ place &- own))
        }, on: nil)
    }

    /// How far to the right a cell is, seen from outside of one of its sides.
    private static func place(_ cell: SIMD2<Int>, along side: LevelSide) -> Int {
        let right = side.right.way, axis = right.x != 0 ? 0 : 1
        return right[axis] > 0 ? cell[axis] : -1 - cell[axis]
    }

    private func beginSides(_ side: LevelSide, _ step: Int, _ hit: LevelHit, _ brush: LevelBrush) {
        let right = side.right.way, axis = right.x != 0 ? 0 : 1, span = span, tile = tileCells, unit = max(span, tile), corner = corner(ofTileAt: hit, axis: axis)
        // Seen from the other end, a tile begins where it ends.
        stroke = .sides(SideStroke(side: side, first: right[axis] > 0 ? corner : -corner - unit, unit: unit, step: step, brush: brush))
        paintSide(hit)
    }

    private func paintSide(_ hit: LevelHit) {
        guard case .sides(var sides) = stroke, case .side(let side, let step) = hit.part, side == sides.side else { return }
        guard hit.layer == ground.layer || hit.layer == nil || ground.stack.maps.count == 1 else { return }
        // Seen from outside, to the right and up.
        let right = side.right.way, count = tileCells, own = Self.place(hit.cell, along: side), piece = (own - sides.first).divided(by: sides.unit)
        let middle = SIMD2((sides.brush.columns / count - 1) / 2, (sides.brush.rows / count - 1) / 2)
        var next: [(cell: SIMD2<Int>, paint: LevelPaint)] = []
        for column in 0..<sides.unit {
            let place = sides.first + piece * sides.unit + column, cell = hit.cell &+ right &* (place - own), across = place - sides.first, tile = across.divided(by: count)
            guard sides.done.insert(LevelSpotKey(cell: cell, side: side, step: step)).inserted else { continue }
            if let paint = sides.brush.paint(column: across - tile * count, ofTile: middle &+ SIMD2(tile, step - sides.step), cells: count, at: cell &+ SIMD2(step, step)) { next.append((cell, paint)) }
        }
        stroke = .sides(sides)
        guard !next.isEmpty else { return }
        change { map in
            for (cell, paint) in next where step < LevelCell.highest && map[cell].solid >> UInt32(step) & 1 != 0 { map[cell, side, step] = map.number(of: paint) }
        }
    }

    // MARK: Raising

    private func raise(
        _ scope: RaiseScope, _ hit: LevelHit, _ touch: CanvasTouch, _ map: LevelMap, side: LevelPaint?, paint: (Action) -> Void, layOut: (Action) -> Void
    ) {
        let action = Action.raise(Self.parts(raisedHeight), side: side, slopes: raisesSlopes)
        if scope == .area { return layOut(action) }
        if isMapInFront, scope == .cell { return paint(action) }
        guard map[hit.cell].exists else { return }
        let cells: [SIMD2<Int>] = switch scope {
        case .connected: Array(map.region(.connected, around: hit.cell))
        case .sameTile: Array(map.region(.sameTile, around: hit.cell))
        default: gridCell(hit.cell).cells(.zero).filter { map[$0].exists }
        }
        // On the map there is no up, and a tap only knows the height in the bar.
        apply(action, to: cells)
        guard !isMapInFront else { return }
        stroke = .pull(PullStroke(cells: cells, point: ground.stack.fromGrid.transform(point: hit.point), ray: touch.ray, height: map[hit.cell].reach, start: map))
    }

    private func move(_ pull: PullStroke, _ touch: CanvasTouch) {
        let up = ground.stack.fromGrid.transform(direction: .up).normalizedOrZero
        guard let first = pull.ray.parameter(alongAxis: up, through: pull.point), let last = touch.ray.parameter(alongAxis: up, through: pull.point) else { return }
        let unit = heightStep, height = min(max(((pull.height + (last - first) / ground.stack.stepLength) / unit).rounded(.toNearestOrAwayFromZero) * unit, Float(-LevelCell.deepest)), Float(LevelCell.highest))
        let side = brush(wall)?.picture, slopes = raisesSlopes, bases = bases, label = Fraction.write(Double(height))
        guard label != dragLabel else { return }
        dragLabel = label
        if height != 0 { raisedHeight = height }
        editor.renameChange(tool.stepName(at: height))
        change { map in
            map = pull.start
            let number = side.map { map.number(of: $0) } ?? 0, way = Self.parts(height - pull.height)
            // Cells that were not as high keep their distance.
            if slopes { return map.lean(pull.cells, to: .higher(way), side: number, on: bases) }
            map.update(pull.cells) { _, cell in
                cell.raise(by: way)
                if cell.side == 0, cell.peak != 0 { cell.side = number }
            }
        }
    }

    /// How much a button or a drag changes a height, in steps. A fine grid makes that finer as well.
    var heightStep: Float {
        let step = ground.stack.step
        return Float(min(editor.gridPixels, step)) / Float(step)
    }

    static func parts(_ steps: Float) -> Int { Int((steps * Float(LevelCell.parts)).rounded(.toNearestOrAwayFromZero)) }
    /// Walls always have some height.
    static let lowestWall: Float = 1 / 64

    /// Where the cells of the layer in hand begin.
    var bases: (SIMD2<Int>) -> LevelStack.Base {
        let (stack, layer) = ground
        return stack.bases(of: layer)
    }

    // MARK: Openings

    /// How many steps a door is high, and where a window begins and ends.
    private func standardOpening(isWindow: Bool, in height: Int) -> Range<Int> {
        let stack = ground.stack, tile = max(Int((stack.tileLength / stack.stepLength).rounded()), 1)
        // A window in a low wall has no room for anything above it.
        return isWindow ? min(tile, max(height - tile, 0))..<max(min(2 * tile, height), 1) : 0..<2 * tile
    }

    private func beginOpening(_ hit: LevelHit, _ map: LevelMap) {
        let cell = map[hit.cell]
        guard cell.solid != 0 else {
            return editor.notice = Editor.Notice(text: "Tap a wall", symbol: tool.symbol)
        }
        // Tapping an opening once more closes it.
        if cell.solid != LevelCell.steps(cell.height), hit.part == .ground || hit.part == .under || isMapInFront { return closeOpening(hit, in: map) }
        var way = map.passage(through: hit.cell), step: Int?
        if case .side(let side, let touched) = hit.part { (way, step) = (side.opposite, touched) }
        stroke = .opening(OpeningStroke(
            way: way, first: hit.cell, last: hit.cell, corner: corner(ofTileAt: hit, axis: way.right.way.x != 0 ? 0 : 1), steps: step.map { $0...$0 }, firstStep: step ?? 0,
            point: ground.stack.fromGrid.transform(point: hit.point), start: map))
        drawOpening()
    }

    /// Fills the opening under a finger again, however wide it is.
    func closeOpening(_ hit: LevelHit, in map: LevelMap) {
        let way = map.passage(through: hit.cell), opening = map[hit.cell].solid
        var cells = [hit.cell]
        for side in [way.right.way, way.right.opposite.way] {
            var next = hit.cell &+ side
            while map[next].solid == opening { (cells, next) = (cells + [next], next &+ side) }
        }
        change { map in for cell in cells { map.update(map.throughWall(from: cell, way)) { $1.solid = LevelCell.steps($1.height) } } }
    }

    /// How many cells a door is wide that somebody makes with a tap.
    private var openingWidth: Int { max(span, tileCells) }

    private func move(_ opening: OpeningStroke, _ touch: CanvasTouch) {
        var next = opening
        let stack = ground.stack, across = opening.way.right.way
        if opening.steps != nil {
            // On the wall itself, a finger chooses both the width and the height.
            let normal = stack.fromGrid.transform(direction: opening.way.direction).normalizedOrZero
            guard let distance = touch.ray.distance(toPlaneAt: opening.point, normal: normal) else { return }
            let point = stack.toGrid.transform(point: touch.ray.point(at: distance)), base = stack.base(of: ground.layer, at: opening.first).height(at: SIMD2(0.5, 0.5)) + Float(opening.start[opening.first].lift) / Float(LevelCell.parts)
            let place = SIMD2(Int(point.x.rounded(.down)), Int(point.z.rounded(.down)))
            next.last = across.x != 0 ? SIMD2(place.x, opening.first.y) : SIMD2(opening.first.x, place.y)
            let step = min(max(Int((point.y - base).rounded(.down)), 0), LevelCell.highest - 1)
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
        // As wide as a tile, or from one cell of the grid to another.
        let axis = opening.way.right.way.x != 0 ? 0 : 1, span = span, first = opening.first[axis].divided(by: span), last = opening.last[axis].divided(by: span)
        let places = first == last ? opening.corner..<opening.corner + openingWidth : min(first, last) * span..<(max(first, last) + 1) * span
        change { map in
            map = start
            for place in places {
                var cell = opening.first
                cell[axis] = place
                guard map[cell].solid != 0 else { continue }
                let cells = map.throughWall(from: cell, opening.way)
                map.update(cells) { $1.open(steps) }
                // Whoever walks through stands on the floor of the room.
                guard steps.lowerBound == 0, let last = cells.last else { continue }
                let inside = map[last &+ opening.way.way].floor, outside = map[cell &- opening.way.way].floor
                map.update(cells) { if $1.floor == 0 { $1.floor = inside != 0 ? inside : outside } }
            }
        }
        if opening.hasMoved { dragLabel = "\(tiles(places.count)) × \(steps.count)" }
    }

    // MARK: Ramps and stairs

    private func drawSlope() {
        guard case .slope(let slope) = stroke, case .slope(let isStairs) = tool else { return }
        let start = slope.start, side = brush(wall)?.picture, floor = brush(floor)?.picture
        guard let ramp = start.ramp(from: slope.first, to: slope.last, near: slope.point, span: span) else { return change { $0 = start } }
        change { map in
            map = start
            let wall = side.map { map.number(of: $0) } ?? 0, ground = floor.map { map.number(of: $0) } ?? 0
            for (index, place) in ramp.cells.enumerated() {
                map.update(ramp.lanes.map { place &+ $0 }) { _, cell in
                    if cell.floor == 0 { cell.floor = ground }
                    cell.setPeak(ramp.height + index / ramp.count * LevelCell.parts)
                    cell.slope = LevelSlope(side: ramp.side, part: index % ramp.count, count: ramp.count, isStairs: isStairs)
                    (cell.rise, cell.lift) = (ramp.rise(ofCell: index, isLevel: isStairs), 0)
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
        let most = 6 * tileCells
        var result = [place]
        while result.count < most, case let next = result[result.count - 1] &+ way.way, self[next].solid != 0 { result.append(next) }
        return result.count < most ? result : [place]
    }

    struct Ramp: Equatable {
        /// From where it begins to where it ends, in one row.
        var cells: [SIMD2<Int>]
        /// The way to every row beside that one.
        var lanes: [SIMD2<Int>]
        var side: LevelSide
        /// Where it begins and how much higher it ends, in parts of a step.
        var height: Int
        var way: Int
        /// How many cells it takes for each step. That comes as close as whole cells can.
        var count: Int

        init(cells: [SIMD2<Int>], lanes: [SIMD2<Int>], side: LevelSide, height: Int, way: Int, tile: Int) {
            (self.cells, self.lanes, self.side, self.height, self.way) = (cells, lanes, side, height, way)
            count = min(max(Int((Float(cells.count * LevelCell.parts) / Float(max(way, 1))).rounded()), 1), LevelSlope.longest * tile)
        }

        /// What is missing to the height where it ends. Every corner of a ramp gets its share, but stairs have to stay level.
        func rise(ofCell index: Int, isLevel: Bool) -> SIMD4<Int16> {
            func gap(_ cell: Int) -> Int16 { Int16(way * cell / cells.count - LevelCell.parts * cell / count) }
            let (low, high) = isLevel ? (gap(index + 1), gap(index + 1)) : (gap(index), gap(index + 1))
            return switch side {
            case .north: SIMD4(low, low, high, high)
            case .east: SIMD4(low, high, high, low)
            case .south: SIMD4(high, high, low, low)
            case .west: SIMD4(high, low, low, high)
            }
        }
    }

    /// How high a cell is where a ramp could begin or end, in parts of a step. Where it leans, that is its highest corner.
    private func level(_ place: SIMD2<Int>) -> Int { Int(self[place].corners.max()) }

    /// Finds a ramp from one cell to another. For a tap, it is the one that leads up to the closest higher place. Longer ways make it less steep, and
    /// the steepest one goes up a step on every tile. `span` is how many cells a cell of the grid has.
    func ramp(from first: SIMD2<Int>, to last: SIMD2<Int>, near point: SIMD2<Float>, span: Int = 1) -> Ramp? {
        let height = level(first), parts = LevelCell.parts, tile = tileCells
        let home = first.divided(by: span) &* span, goal = last.divided(by: span) &* span
        /// The outermost cell of a cell of the grid, in the row that was touched.
        func edge(_ side: LevelSide) -> SIMD2<Int> {
            let across = SIMD2(abs(side.way.y), abs(side.way.x))
            return home &+ pointwiseMax(side.way, .zero) &* (span - 1) &+ across &* (first &- home)
        }
        func ramp(_ cells: [SIMD2<Int>], _ side: LevelSide, height: Int, way: Int) -> Ramp {
            let across = SIMD2(abs(side.way.y), abs(side.way.x)), row = (first.x - home.x) * across.x + (first.y - home.y) * across.y
            return Ramp(cells: cells, lanes: (0..<span).map { across &* ($0 - row) }, side: side, height: height, way: way, tile: tile)
        }
        guard home != goal else {
            // As steep as it gets, away from whatever is higher.
            let local = point - SIMD2<Float>(home) - Float(span) / 2
            let sides = LevelSide.allCases.filter { level(edge($0) &+ $0.way) > height && self[edge($0) &+ $0.way].slope == nil }
            guard let side = sides.max(by: { dot(SIMD2<Float>($0.way), local) < dot(SIMD2<Float>($1.way), local) }) else {
                return ramp((0..<span).map { edge(.south) &+ LevelSide.north.way &* $0 }, .north, height: height, way: parts * span / tile)
            }
            let end = level(edge(side) &+ side.way)
            var cells = (0..<span).map { edge(side.opposite) &+ side.way &* $0 }
            // Nothing that is there already gets buried.
            while cells.count * parts < (end - height) * tile, case let next = cells[0] &- side.way, level(next) == height, self[next].slope == nil { cells.insert(next, at: 0) }
            let way = min(end - height, cells.count * parts / tile)
            return ramp(cells, side, height: end - way, way: way)
        }
        let way = (goal &- home).divided(by: span), isLevel = abs(way.x) >= abs(way.y), length = max(abs(way.x), abs(way.y)) * span
        let side: LevelSide = isLevel ? (way.x > 0 ? .east : .west) : (way.y > 0 ? .south : .north), start = edge(side.opposite)
        let reached = level(start &+ side.way &* length), isHigher = reached > height
        // The last cell belongs to the ramp unless it is where the ramp leads to.
        let room = isHigher ? length : length + span, rise = min(isHigher ? reached - height : parts, room * parts / tile), steps = (rise + parts - 1) / parts
        // Every step has as many cells as the others, and a part of one has fewer.
        let count = min(max(room * parts / rise, 1), LevelSlope.longest * tile), needed = rise % parts == 0 ? steps * count : min(max(Int((Float(rise * count) / Float(parts)).rounded()), 1), room)
        let cells = (0..<needed).map { start &+ side.way &* (room - needed + $0) }
        return ramp(cells, side, height: isHigher ? reached - rise : height, way: rise)
    }
}
