import SwiftUI
import simd

/// Shapes that stop people in a game, drawn right into a level. They have a layer of their own, next to the one that follows the tiles.
///
/// One tool does everything, like it does for models that stand in a level: a drag draws a shape, and a tap takes one in hand. That one can be
/// moved, and pulled at its sides.
extension LevelController {
    /// A shape in hand, which is a part of its layer.
    struct HeldShape: Equatable {
        var layer: UUID
        var faces: Set<Int>
    }

    /// The room that a shape takes up, in cells and steps.
    struct ShapeBox: Equatable {
        var low: SIMD3<Float>
        var high: SIMD3<Float>

        var size: SIMD3<Float> { high - low }
        var middle: SIMD3<Float> { (low + high) / 2 }
    }

    struct CollisionStroke {
        enum Action {
            /// From this cell of the grid to the one under the finger.
            case draw(SIMD2<Int>)
            /// The place where the finger took hold of it.
            case move(SIMD3<Float>)
            /// `start` is where the handle was.
            case pull(SolidHandle, start: SIMD3<Float>, ray: Ray)
        }

        var action: Action
        var layer: UUID
        /// All other shapes of the layer.
        var others: Mesh
        /// The shape and its room as they were in the beginning. Nothing for a new one.
        var part: Mesh
        var start: ShapeBox
        /// How they are now.
        var box: ShapeBox?
        /// Whether it stood on the level, and goes up and down with it.
        var stands = true
    }

    /// Enough for a level. Model mode has all others.
    static let shapeKinds: [SolidKind] = [.box, .ramp, .cylinder, .sphere]

    // MARK: Finding

    /// The layers that people draw into. The one that is made from the tiles is none of them.
    private var shapeLayers: [ModelLayer] { object?.layers.filter { $0.isCollision && $0.isEditable } ?? [] }

    var hasShapes: Bool { shapeLayers.contains { !$0.mesh.isEmpty } }

    /// The shape in hand as a mesh, together with all others of its layer.
    private var inHand: (part: Mesh, others: Mesh, box: ShapeBox)? {
        guard let heldShape, let mesh = shapeLayers.first(where: { $0.id == heldShape.layer })?.mesh, case let part = mesh.extracting(heldShape.faces), let box = box(of: part) else { return nil }
        var others = mesh
        others.removeFaces(heldShape.faces)
        return (part, others, box)
    }

    private func box(of part: Mesh) -> ShapeBox? {
        let matrix = ground.stack.toGrid, points = part.vertices.map { (matrix.transform(point: $0.position) * 1024).rounded(.toNearestOrAwayFromZero) / 1024 }
        return points.first.map { ShapeBox(low: points.reduce($0, simd_min), high: points.reduce($0, simd_max)) }
    }

    /// The shape that a finger means. Tiles never hide one. Where several lie behind each other, the next tap takes the next one.
    private func shape(at touch: CanvasTouch) -> HeldShape? {
        let ray = touch.ray
        var found: [(shape: HeldShape, distance: Float)] = []
        for layer in shapeLayers {
            for part in editor.parts(of: layer) { if let distance = layer.mesh.distance(along: ray, to: part) { found.append((HeldShape(layer: layer.id, faces: Set(part)), distance)) } }
        }
        found.sort { $0.distance < $1.distance }
        guard let index = found.firstIndex(where: { $0.shape == heldShape }) else { return found.first?.shape }
        return found[(index + 1) % found.count].shape
    }

    /// How high the level is at a place, in steps.
    private func surface(at place: SIMD2<Float>) -> Float {
        let (stack, layer) = ground, cell = SIMD2<Int>(place.rounded(.down))
        return stack.top(at: cell)?.height(at: place - SIMD2<Float>(cell)) ?? Float(stack.maps[layer].elevation ?? 0)
    }

    // MARK: Handles

    /// The sides that a finger can pull. A map shows all four from above, and the model those that face the viewer.
    private func handles(of box: ShapeBox, _ camera: OrbitCamera) -> [SolidHandle] {
        if isMapInFront { return [0, 2].flatMap { [SolidHandle(axis: $0, isUpper: false), SolidHandle(axis: $0, isUpper: true)] } }
        let matrix = ground.stack.fromGrid, viewer = camera.directionToViewer(from: matrix.transform(point: box.middle))
        return [SolidHandle(axis: 1, isUpper: true)] + [0, 2].compactMap { axis in
            let share = dot(viewer, matrix.transform(direction: SolidHandle(axis: axis, isUpper: true).direction).normalizedOrZero)
            return abs(share) > 0.2 ? SolidHandle(axis: axis, isUpper: share > 0) : nil
        }
    }

    /// Where a handle begins and ends. It floats in front of its side.
    private func ends(of handle: SolidHandle, on box: ShapeBox, _ camera: OrbitCamera, _ size: CGSize) -> (start: SIMD3<Float>, end: SIMD3<Float>) {
        let matrix = ground.stack.fromGrid, side = matrix.transform(point: box.middle + handle.direction * box.size / 2)
        return (side, side + matrix.transform(direction: handle.direction).normalizedOrZero * 40 * camera.unitsPerPoint(at: side, in: size))
    }

    private func handle(at touch: CanvasTouch) -> SolidHandle? {
        guard let box = inHand?.box else { return nil }
        var best: (handle: SolidHandle, gap: CGFloat)?
        for handle in handles(of: box, touch.camera) {
            let (start, end) = ends(of: handle, on: box, touch.camera, touch.size)
            for share in [Float(0.5), 1, 1.4] {
                guard let place = touch.camera.project(simd_mix(start, end, SIMD3(repeating: share)), in: touch.size) else { continue }
                let gap = hypot(place.x - touch.location.x, place.y - touch.location.y)
                if gap < best?.gap ?? 30 { best = (handle, gap) }
            }
        }
        return best?.handle
    }

    // MARK: Touches

    func canGrabShape(_ touch: CanvasTouch) -> Bool { handle(at: touch) != nil || inHand?.part.hit(touch.ray) != nil }

    func tapShape(_ touch: CanvasTouch) {
        if handle(at: touch) != nil { return }
        if let shape = shape(at: touch) { return hold(shape) }
        // Beside all shapes, a tap lets go first.
        guard heldShape == nil else { return hold(nil) }
        beginShape(touch)
        endStroke()
    }

    func beginShape(_ touch: CanvasTouch) {
        if let heldShape, let (part, others, box) = inHand {
            func begin(_ action: CollisionStroke.Action, _ name: StepName) {
                editor.beginChange(name)
                stroke = .collision(CollisionStroke(
                    action: action, layer: heldShape.layer, others: others, part: part, start: box, box: box, stands: abs(surface(at: SIMD2(box.middle.x, box.middle.z)) - box.low.y) < 0.01))
            }
            if let handle = handle(at: touch) { return begin(.pull(handle, start: ends(of: handle, on: box, touch.camera, touch.size).end, ray: touch.ray), StepName("Size", "arrow.up.left.and.arrow.down.right")) }
            if let hit = part.hit(touch.ray) { return begin(.move(ground.stack.toGrid.transform(point: touch.ray.point(at: hit.distance))), .move) }
        }
        guard let object = object?.id else { return editor.notice = Editor.Notice(text: "Draw some tiles first", symbol: LevelTool.tile(.free).symbol) }
        guard let hit = hit(touch) else { return }
        // A layer that has to be added for this is a part of the same step.
        editor.beginChange(StepName(shapeKind.title, shapeKind.symbol))
        if shapeLayers.isEmpty { editor.change { _ = $0.addCollision(nil, to: object) } }
        guard let layer = shapeLayers.last else { return editor.cancelChange() }
        let first = hit.front.divided(by: span), low = SIMD2<Float>(first &* span), base = surface(at: low + Float(span) / 2), corner = SIMD3(low.x, base, low.y)
        stroke = .collision(CollisionStroke(action: .draw(first), layer: layer.id, others: layer.mesh, part: Mesh(), start: ShapeBox(low: corner, high: corner)))
        drawShape(to: first)
    }

    func moveShape(_ stroke: CollisionStroke, _ touch: CanvasTouch) {
        let stack = ground.stack
        switch stroke.action {
        case .draw(let first):
            if let place = cell(touch, at: stroke.start.low.y, near: first &* span) { drawShape(to: place.divided(by: span)) }
        case .move(let grip):
            let normal = stack.fromGrid.transform(direction: .up).normalizedOrZero
            guard let distance = touch.ray.distance(toPlaneAt: stack.fromGrid.transform(point: grip), normal: normal) else { return }
            var way = ((stack.toGrid.transform(point: touch.ray.point(at: distance)) - grip) / Float(span)).rounded(.toNearestOrAwayFromZero) * Float(span)
            way.y = 0
            if stroke.stands { way.y = surface(at: SIMD2(stroke.start.middle.x + way.x, stroke.start.middle.z + way.z)) - stroke.start.low.y }
            show(ShapeBox(low: stroke.start.low + way, high: stroke.start.high + way))
            dragLabel = "\(tiles(Int(way.x))), \(tiles(Int(way.z)))"
        case .pull(let handle, let start, let ray):
            let along = stack.fromGrid.transform(direction: handle.direction), direction = along.normalizedOrZero
            guard let from = ray.parameter(alongAxis: direction, through: start), let to = touch.ray.parameter(alongAxis: direction, through: start) else { return }
            var box = stroke.start
            let way = (to - from) / max(simd_length(along), 1e-6), axis = handle.axis, unit = axis == 1 ? heightStep : Float(span)
            // A side stops one cell of the grid before the one across from it.
            if handle.isUpper {
                box.high[axis] = max(((box.high[axis] + way) / unit).rounded(), (box.low[axis] / unit + 1).rounded(.down)) * unit
            } else {
                box.low[axis] = min(((box.low[axis] - way) / unit).rounded(), (box.high[axis] / unit - 1).rounded(.up)) * unit
            }
            show(box)
            dragLabel = label(for: box)
        }
    }

    func endShape(_ stroke: CollisionStroke) {
        if stroke.box == nil || stroke.box == stroke.start { editor.cancelChange() } else { editor.endChange() }
        rememberShape()
    }

    /// In tiles, and upward in steps.
    private func label(for box: ShapeBox) -> String {
        let size = box.size / SIMD3(Float(tileCells), 1, Float(tileCells))
        return (0..<3).map { Double(size[$0]).formatted(.number.precision(.fractionLength(0...2))) }.joined(separator: " × ")
    }

    // MARK: Showing

    /// Lays out a new shape from the first cell to another one.
    private func drawShape(to place: SIMD2<Int>) {
        guard case .collision(var stroke) = stroke, case .draw(let first) = stroke.action, let sheet = layer?.level?.paints.first.flatMap({ editor.project.sheet($0.sheet) }) ?? editor.activeSheet else { return }
        let low = pointwiseMin(first, place) &* span, size = (pointwiseMax(first, place) &+ 1) &* span &- low, way = place &- first
        let corner = SIMD3(Float(low.x), stroke.start.low.y, Float(low.y)), box = ShapeBox(low: corner, high: corner + SIMD3(Float(size.x), shapeHeight, Float(size.y)))
        guard box != stroke.box else { return }
        let turns = ModelingController.turns(of: shapeKind, along: SIMD3(way.x, 0, way.y), isDeep: abs(way.y) > abs(way.x))
        // Games know shapes and not tiles, so nothing is left of their seams.
        // It is made of whole tiles, whatever size the cells have.
        let tile = SIMD3(Float(tileCells), 1, Float(tileCells))
        var part = Solid(kind: shapeKind, origin: .zero, size: box.size / tile, detail: shapeKind.standardDetail, turns: turns).mesh(brush: TileBrush(), sheet: sheet, tileLength: 1).withoutSeams()
        part.transform(by: ground.stack.fromGrid * simd_float4x4(translation: box.low) * simd_float4x4(scale: tile))
        stroke.box = box
        self.stroke = .collision(stroke)
        put(part, beside: stroke.others, in: stroke.layer)
        dragLabel = "\(tiles(size.x)) × \(tiles(size.y))"
    }

    /// Shows the shape in hand somewhere else, or with other sides.
    private func show(_ box: ShapeBox) {
        guard case .collision(var stroke) = stroke, box != stroke.box else { return }
        stroke.box = box
        self.stroke = .collision(stroke)
        put(fitted(stroke.part, from: stroke.start, to: box), beside: stroke.others, in: stroke.layer)
    }

    private func fitted(_ part: Mesh, from old: ShapeBox, to new: ShapeBox) -> Mesh {
        let toGrid = ground.stack.toGrid, fromGrid = ground.stack.fromGrid
        var part = part, scale = SIMD3<Float>.one
        for axis in 0..<3 where old.size[axis] > 1e-4 { scale[axis] = new.size[axis] / old.size[axis] }
        part.updateVertices(part.vertices.indices) { $1.position = fromGrid.transform(point: new.low + (toGrid.transform(point: $1.position) - old.low) * scale) }
        return part
    }

    /// Adds a shape to the others of its layer, and holds it.
    private func put(_ part: Mesh, beside others: Mesh, in layer: UUID, _ name: StepName? = nil) {
        var mesh = others
        mesh.append(part)
        editor.change(name) { project in if let place = project.place(ofLayer: layer) { project.objects[place.object].layers[place.layer].mesh = mesh } }
        heldShape = HeldShape(layer: layer, faces: Set(others.faces.count..<mesh.faces.count))
    }

    func drawHeldShape(into frame: inout SceneFrame, size: CGSize) {
        guard let (part, _, box) = inHand else { return }
        let color = frame.colors.selection, halo = frame.colors.halo
        for face in part.faces.indices { frame.overlay.fill(part.positions(of: face), color.opacity(0.18), onTop: isMapInFront) }
        let lines = Contour(part).lines(frame.camera, moved: .identity)
        for (start, end) in lines { frame.overlay.line(start, end, halo.opacity(0.7), width: 6) }
        for (start, end) in lines {
            frame.overlay.line(start, end, color, width: 3.5)
            frame.overlay.line(start, end, color.opacity(isMapInFront ? 1 : 0.3), width: isMapInFront ? 3 : 2, onTop: true)
        }
        var active: SolidHandle?
        if case .collision(let stroke) = stroke {
            guard case .pull(let handle, _, _) = stroke.action else { return }
            active = handle
        }
        for handle in handles(of: box, frame.camera) where active == nil || active == handle {
            let (start, end) = ends(of: handle, on: box, frame.camera, size), unit = frame.camera.unitsPerPoint(at: end, in: size)
            frame.overlay.arrow(from: end - (end - start).normalizedOrZero * 30 * unit, to: end, unit: unit, camera: frame.camera, color, width: 6, head: 24, halo: halo)
        }
    }

    // MARK: In hand

    func hold(_ shape: HeldShape?) {
        heldShape = shape
        rememberShape()
    }

    /// Notes which shape belongs to the current version of its layer.
    private func rememberShape() {
        for layer in shapeLayers { knownShapes.set(heldShape?.layer == layer.id ? heldShape : nil, for: layer.mesh.revision) }
    }

    /// Undo and redo bring back what was in hand at that time.
    func restoreShape() {
        let known = tool.isCollision ? shapeLayers.compactMap { knownShapes[$0.mesh.revision] ?? nil }.first : nil
        if known != heldShape { heldShape = known }
    }

    /// The height of the shape in hand, or else of the next one, in steps.
    var heightOfShape: Float {
        get { inHand?.box.size.y ?? shapeHeight }
        set {
            shapeHeight = newValue
            guard let heldShape, let (part, others, box) = inHand, box.size.y != newValue else { return }
            var next = box
            next.high.y = box.low.y + newValue
            put(fitted(part, from: box, to: next), beside: others, in: heldShape.layer, StepName("Height", "arrow.up.and.down"))
            rememberShape()
        }
    }

    /// A quarter turn clockwise, seen from above. The corner at the upper left stays where it is, like for cells.
    func turnShape() {
        guard let heldShape, case (var part, let others, let box)? = inHand else { return }
        let toGrid = ground.stack.toGrid, fromGrid = ground.stack.fromGrid
        part.updateVertices(part.vertices.indices) { _, vertex in
            let place = toGrid.transform(point: vertex.position) - box.low
            vertex.position = fromGrid.transform(point: box.low + SIMD3(box.size.z - place.z, place.y, place.x))
        }
        put(part, beside: others, in: heldShape.layer, .turn)
        rememberShape()
    }

    /// A copy right beside the shape.
    func duplicateShape() {
        guard let heldShape, let (part, _, box) = inHand, let mesh = shapeLayers.first(where: { $0.id == heldShape.layer })?.mesh else { return }
        let way = SIMD3<Float>((box.size.x / Float(span)).rounded(.up) * Float(span), 0, 0)
        put(fitted(part, from: box, to: ShapeBox(low: box.low + way, high: box.high + way)), beside: mesh, in: heldShape.layer, .duplicate)
        rememberShape()
    }

    func deleteShape() {
        guard let heldShape, let (_, others, _) = inHand else { return }
        self.heldShape = nil
        editor.change(.delete) { project in
            guard let place = project.place(ofLayer: heldShape.layer) else { return }
            // Nobody needs an empty layer that came with the first shape.
            if others.isEmpty { project.objects[place.object].layers.remove(at: place.layer) } else { project.objects[place.object].layers[place.layer].mesh = others }
        }
        rememberShape()
    }

    /// Makes ordinary shapes out of those that follow the level, so that single ones can be changed or taken away. They stay as they are from then on.
    func editCollision() {
        guard let object = object?.id else { return }
        editor.change(StepName("Edit Shapes", "cube.transparent")) { project in
            project.updateObject(object) { object in for index in object.layers.indices where object.layers[index].collision?.followsLevel == true { object.layers[index].collision?.followsLevel = nil } }
        }
    }

    /// What a finger can do that rests on a shape.
    func shapeMenu(_ touch: CanvasTouch) -> UIMenu? {
        if inHand?.part.hit(touch.ray) == nil {
            guard let shape = shape(at: touch) else { return nil }
            hold(shape)
        }
        func action(_ title: LocalizedStringResource, _ symbol: String, isDestructive: Bool = false, _ body: @escaping () -> Void) -> UIAction {
            UIAction(title: String(localized: title), image: UIImage(systemName: symbol), attributes: isDestructive ? .destructive : []) { _ in body() }
        }
        return UIMenu(children: [
            action("Turn", "rotate.right") { [weak self] in self?.turnShape() },
            action("Duplicate", "plus.square.on.square") { [weak self] in self?.duplicateShape() },
            action("Delete", "trash", isDestructive: true) { [weak self] in self?.deleteShape() }
        ])
    }
}

private nonisolated extension Mesh {
    /// How far away the closest of some faces is.
    func distance(along ray: Ray, to part: [Int]) -> Float? {
        var best: Float?
        for face in part {
            let corners = faces[face].corners
            let hit = ray.hit(face, position(Int(corners.x)), position(Int(corners.y)), position(Int(corners.z)), corners.w < 0 ? nil : position(Int(corners.w)))
            if let hit, hit.distance < best ?? .infinity { best = hit.distance }
        }
        return best
    }
}
