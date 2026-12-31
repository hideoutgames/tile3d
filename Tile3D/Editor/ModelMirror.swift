import Observation
import UIKit
import simd

/// The mirror of a model: a sheet of light with a handle. Modeling and painting on the model share it.
///
/// Every object has one of its own. It starts where the object is the same on both sides, and moves along with the object. Where somebody puts it
/// is saved with the object, so that is a step like any other. Whether it is on, and which ways it turns around, belongs to the tools.
@Observable
final class ModelMirror {
    @ObservationIgnored private unowned let editor: Editor

    /// Whether everything that happens on one side happens on the other one too.
    var isOn = false { didSet { if isOn != oldValue { switched() } } }
    /// The directions that turn around: 0 for left and right, 1 for up and down, 2 for front and back.
    var axes: Set<Int> = [0]
    /// The panel with the options is open.
    var showsPanel = false
    /// From 0 to 1, while it comes and goes.
    private(set) var opacity: Float = 0
    /// Places that were found by looking at the object, seen from its origin.
    @ObservationIgnored private var found: [UUID: SIMD3<Float>] = [:]
    /// The same for those that somebody chose in older versions of the app, which saved them with the tools.
    private var known: [UUID: SIMD3<Float>] = [:]

    private struct Drag {
        var object: UUID
        var axis: Int
        var start: Ray
        /// Where it stood, where it is now, and where it was taken.
        var from: SIMD3<Float>
        var place: SIMD3<Float>
        var handle: SIMD3<Float>
        /// The middle of the object holds on to it.
        var middle: Float
    }

    private var drag: Drag?
    @ObservationIgnored private var fadeTask: Task<Void, Never>?
    @ObservationIgnored private var knownShape: Shape?

    init(editor: Editor) { self.editor = editor }

    /// What is saved with the project.
    var memory: ToolMemory.Mirror {
        get { ToolMemory.Mirror(isOn: isOn, axes: axes, places: known) }
        set { (axes, known, isOn) = (newValue.axes.isEmpty ? [0] : newValue.axes, newValue.places, newValue.isOn) }
    }

    // MARK: Place

    /// The mirror of the active object, while it is switched on.
    var current: Mirror? { isOn ? mirror(of: editor.project.activeObject) : nil }

    func mirror(of object: SceneObject) -> Mirror { Mirror(axes: axes.sorted(), place: place(of: object)) }

    private var halfTile: Float { editor.modeling.tileLength / 2 }

    private func middle(of object: SceneObject) -> SIMD3<Float> {
        let step = halfTile
        return SIMD3(object.middle(along: 0, step: step), object.middle(along: 1, step: step), object.middle(along: 2, step: step))
    }

    private func place(of object: SceneObject) -> SIMD3<Float> {
        if let drag, drag.object == object.id { return drag.place }
        if let place = object.mirrorPlace { return place }
        if let offset = known[object.id] ?? found[object.id] { return object.origin + offset }
        let place = middle(of: object)
        found[object.id] = place - object.origin
        return place
    }

    /// Puts the mirror of the active object to a place, in one undoable step.
    func put(at place: SIMD3<Float>) {
        guard editor.project.activeObject.mirrorPlace != place else { return }
        editor.change(.moveMirror) { project in project.updateObject(project.activeObjectID) { $0.mirrorPlace = place } }
    }

    private func isChosen(for object: SceneObject) -> Bool { object.mirrorPlace != nil || known[object.id] != nil }

    /// The first thing of an object carries a flat mirror on its top, unless somebody chose another place for it.
    func rest(at height: Float) -> Mirror {
        let object = editor.project.activeObject
        if !isChosen(for: object) {
            var place = place(of: object)
            place.y = height
            found[object.id] = place - object.origin
        }
        return mirror(of: object)
    }

    /// Puts the origin of an object somewhere else without moving its mirror.
    func keepPlace(of object: SceneObject, origin: SIMD3<Float>) {
        let way = object.origin - origin
        if let offset = known[object.id] { known[object.id] = offset + way }
        if let offset = found[object.id] { found[object.id] = offset + way }
    }

    /// What is built beside something else on both sides of its mirror goes on with the same one.
    func pass(from old: SceneObject, to new: SceneObject) {
        let place = place(of: old)
        if isChosen(for: old) { editor.change { $0.updateObject(new.id) { $0.mirrorPlace = place } } } else { found[new.id] = place - new.origin }
    }

    /// Everything of the active object was moved, and the mirror goes with it. Without a way it looks for its place again. That belongs to the
    /// same step as the move.
    func follow(_ way: SIMD3<Float>?) {
        let id = editor.project.activeObjectID
        if let place = editor.project.activeObject.mirrorPlace { editor.change { $0.updateObject(id) { $0.mirrorPlace = way.map { place + $0 } } } }
        if let way, let offset = known[id] { known[id] = offset + way } else { known[id] = nil }
        found[id] = nil
    }

    private func switched() {
        // The object may have changed since the last time.
        if isOn { found = [:] }
        fadeTask?.cancel()
        let start = opacity, end: Float = isOn ? 1 : 0
        guard !UIAccessibility.isReduceMotionEnabled else { return opacity = end }
        fadeTask = Task { [weak self] in
            let began = ContinuousClock.now
            while !Task.isCancelled, let self {
                let share = min(Float((ContinuousClock.now - began) / .milliseconds(320)), 1)
                opacity = start + (end - start) * (1 - pow(1 - share, 3))
                guard share < 1 else { return }
                try? await Task.sleep(for: .milliseconds(8))
            }
        }
    }

    // MARK: Handle

    private static let axisWays: [SIMD3<Float>] = [.right, .up, .forward]

    /// Where the handle is: at the end that is closest to the viewer, where the mirror meets the ground. When that is out of
    /// sight or below a panel, the handle slides along the mirror until it can be reached.
    func handle(_ axis: Int, _ camera: OrbitCamera, _ size: CGSize) -> SIMD3<Float> {
        if let drag, drag.axis == axis {
            var place = drag.handle
            place[axis] = self.place(of: editor.project.activeObject)[axis]
            return place
        }
        let shape = shape(), middle = shape.middle(axis), viewer = camera.directionToViewer(from: middle)
        let x: Float = viewer.x >= 0 ? 1 : -1, z: Float = viewer.z >= 0 ? 1 : -1
        /// From 1 at the closest corner to -1 at the farthest one.
        func point(_ along: Float, _ height: Float, _ deep: Float) -> SIMD3<Float> {
            var point = middle + SIMD3(along * x, height, deep * z) * (shape.high - shape.low) / 2
            point[axis] = middle[axis]
            return point
        }
        let area = CGRect(origin: .zero, size: size).inset(by: UIEdgeInsets(top: 110, left: 100, bottom: 100, right: 40))
        let corner = editor.canvasFrame.origin, covered = editor.panels.map { $0.offsetBy(dx: -corner.x, dy: -corner.y).insetBy(dx: -30, dy: -30) }
        func isReachable(_ place: SIMD3<Float>) -> Bool {
            guard let spot = camera.project(place, in: size), area.contains(spot) else { return false }
            return !covered.contains { $0.contains(spot) }
        }
        let steps = stride(from: Float(1), through: -1, by: -0.125)
        if axis == 1 {
            for step in steps {
                if let found = [point(step, 0, 1), point(1, 0, step)].first(where: isReachable) { return found }
            }
            for deep in steps { for step in steps where isReachable(point(step, 0, deep)) { return point(step, 0, deep) } }
        } else {
            for height in steps { for step in steps where isReachable(point(step, -height, step)) { return point(step, -height, step) } }
        }
        return point(1, -1, 1)
    }

    /// Whether the mirror can be moved when it is seen from there.
    private func canMove(_ axis: Int, _ camera: OrbitCamera, at place: SIMD3<Float>) -> Bool {
        abs(dot(Self.axisWays[axis], camera.directionToViewer(from: place))) < 0.97
    }

    /// The direction of the mirror whose handle is under a finger.
    func grabbed(_ touch: CanvasTouch, isTap: Bool = false) -> Int? {
        guard isOn else { return nil }
        var best: (axis: Int, gap: CGFloat)?
        for axis in axes {
            let place = handle(axis, touch.camera, touch.size)
            guard isTap || canMove(axis, touch.camera, at: place) else { continue }
            let unit = touch.camera.unitsPerPoint(at: place, in: touch.size), reach: CGFloat = isTap ? 17 : 24
            for step in [Float(-22), 0, 22] {
                guard let spot = touch.camera.project(place + Self.axisWays[axis] * step * unit, in: touch.size) else { continue }
                let gap = hypot(spot.x - touch.location.x, spot.y - touch.location.y)
                if gap < best?.gap ?? reach { best = (axis, gap) }
            }
        }
        return best?.axis
    }

    func begin(_ axis: Int, _ touch: CanvasTouch) {
        let object = editor.project.activeObject, place = place(of: object)
        drag = Drag(
            object: object.id, axis: axis, start: touch.ray, from: place, place: place, handle: handle(axis, touch.camera, touch.size),
            middle: middle(of: object)[axis])
    }

    /// Follows a finger. Returns what to show next to it.
    func move(_ touch: CanvasTouch) -> String? {
        guard let drag else { return nil }
        let way = Self.axisWays[drag.axis]
        guard let a = drag.start.parameter(alongAxis: way, through: drag.handle), let b = touch.ray.parameter(alongAxis: way, through: drag.handle) else { return nil }
        let wanted = drag.from[drag.axis] + b - a, modeling = editor.modeling!, unit = touch.camera.unitsPerPoint(at: drag.handle, in: touch.size)
        // The middle of things often lies in the middle of a step.
        let step = CanvasSettings.shared.placesOnCells ? editor.gridLength / 2 : modeling.snapStep / 2
        var place = drag.from
        place[drag.axis] = step > 0 ? (wanted / step).rounded() * step : wanted
        if abs(wanted - drag.middle) < max(9 * unit, step / 2) { place[drag.axis] = drag.middle }
        if place != drag.place { self.drag?.place = place }
        let distance = place[drag.axis] - drag.middle
        return distance == 0 ? String(localized: "Middle") : "\(["X", "Y", "Z"][drag.axis]) \(modeling.pixels(distance))"
    }

    /// Leaves the mirror where it is now. That is a step, unless it is back where it was.
    func end() {
        guard let drag else { return }
        self.drag = nil
        if drag.place != drag.from { put(at: drag.place) }
    }

    func cancel() { drag = nil }

    // MARK: Drawing

    /// The space that the mirror takes up, and where it cuts through the model.
    private struct Shape {
        var key: [Revision]
        var mirror: Mirror
        var low: SIMD3<Float>
        var high: SIMD3<Float>
        var lines: [(SIMD3<Float>, SIMD3<Float>)]

        func middle(_ axis: Int) -> SIMD3<Float> {
            var middle = (low + high) / 2
            middle[axis] = mirror.place[axis]
            return middle
        }
    }

    private func shape() -> Shape {
        // It stands where the whole object needs it, and is as large as what can be seen.
        let object = editor.project.activeObject, layers = editor.visibleProject.activeObject.layers.filter { $0.isVisible && !$0.mesh.isEmpty }
        let key = layers.map(\.mesh.revision), mirror = mirror(of: object), tile = halfTile * 2
        if let knownShape, knownShape.key == key, knownShape.mirror == mirror { return knownShape }
        var low = mirror.place - tile * 2, high = mirror.place + tile * 2
        (low.y, high.y) = (object.origin.y, object.origin.y + tile * 2)
        for bounds in layers.compactMap(\.mesh.bounds) { (low, high) = (simd_min(low, bounds.min), simd_max(high, bounds.max)) }
        // Whole tiles, so that it does not change with everything that is placed.
        let margin = SIMD3<Float>(1, 0, 1) * tile
        (low, high) = (((low - margin) / tile).rounded(.down) * tile, ((high + margin + SIMD3(0, tile / 2, 0)) / tile).rounded(.up) * tile)
        low.y = min(layers.compactMap { $0.mesh.bounds?.min.y }.min() ?? object.origin.y, object.origin.y)
        let lines = mirror.axes.flatMap { axis in layers.flatMap { $0.mesh.section(across: axis, at: mirror.place[axis]) } }
        let shape = Shape(key: key, mirror: mirror, low: low, high: high, lines: lines)
        knownShape = shape
        return shape
    }

    /// Draws the mirror over the model. It has less `strength` where colors have to stay as they are.
    func draw(into frame: inout SceneFrame, size: CGSize, isBusy: Bool, strength: Float = 1) {
        guard opacity > 0.01 else { return }
        let shape = shape(), color = frame.colors.accent, halo = frame.colors.halo
        for axis in shape.mirror.axes {
            let isLevel = axis == 1, across = axis == 0 ? 2 : 0, up = isLevel ? 2 : 1, isHeld = drag?.axis == axis
            func point(_ x: Float, _ y: Float) -> SIMD3<Float> {
                var point = shape.mirror.place
                point[across] = simd_mix(shape.low[across], shape.high[across], x)
                point[up] = simd_mix(shape.low[up], shape.high[up], y)
                return point
            }
            frame.overlay.light(color.opacity(opacity * strength * (isLevel ? 0.13 : 0.2) * (isHeld ? 1.7 : 1)), fadesAround: isLevel, point)
            // The line on the ground, or the rim of a mirror that lies flat.
            let rim = isLevel ? [point(0, 0), point(1, 0), point(1, 1), point(0, 1), point(0, 0)] : [point(0, 0), point(1, 0)]
            for index in rim.indices.dropFirst() { frame.overlay.line(rim[index - 1], rim[index], color.opacity(opacity * (isLevel ? 0.35 : 0.6)), width: isLevel ? 1.5 : 2) }
        }
        for (a, b) in shape.lines { frame.overlay.line(a, b, halo.opacity(0.7 * opacity), width: 5.5) }
        for (a, b) in shape.lines {
            frame.overlay.line(a, b, color.opacity(opacity), width: 3)
            frame.overlay.line(a, b, color.opacity(opacity * 0.22), width: 1.5, onTop: true)
        }
        guard isOn, !isBusy || drag != nil else { return }
        for axis in shape.mirror.axes where drag == nil || drag?.axis == axis {
            let place = handle(axis, frame.camera, size), unit = frame.camera.unitsPerPoint(at: place, in: size)
            if canMove(axis, frame.camera, at: place) {
                for side in [Self.axisWays[axis], -Self.axisWays[axis]] {
                    frame.overlay.arrow(
                        from: place + side * 8 * unit, to: place + side * 17 * unit, unit: unit, camera: frame.camera, color.opacity(opacity),
                        width: 5, head: 14, halo: halo)
                }
            }
            frame.overlay.knob(place, SIMD4<Float>.white.opacity(opacity), size: 15, halo: halo)
        }
    }
}

private nonisolated extension SceneOverlay {
    /// A sheet of light. An upright one is strongest at the bottom, and one that lies flat in the middle.
    mutating func light(_ color: SIMD4<Float>, fadesAround: Bool, _ place: (Float, Float) -> SIMD3<Float>) {
        let columns = 14, rows = fadesAround ? 14 : 8
        func soft(_ value: Float) -> Float { let t = min(max(value, 0), 1); return t * t * (3 - 2 * t) }
        func vertex(_ column: Int, _ row: Int) -> SolidVertex {
            let x = Float(column) / Float(columns), y = Float(row) / Float(rows)
            let upward = fadesAround ? 0.25 + 0.75 * soft(min(y, 1 - y) * 4) : 1 - soft(y * 1.15 - 0.15) * 0.92
            return SolidVertex(position: place(x, y), color: color.opacity((0.25 + 0.75 * soft(min(x, 1 - x) * 4)) * upward))
        }
        for row in 0..<rows {
            for column in 0..<columns {
                let corners = [vertex(column, row), vertex(column + 1, row), vertex(column + 1, row + 1), vertex(column, row + 1)]
                solids += [corners[0], corners[1], corners[2], corners[0], corners[2], corners[3]]
            }
        }
    }
}

nonisolated extension Skeleton {
    /// The bones that trade places in a mirror. None do when left and right stay where they are.
    func counterparts(in reflection: Reflection) -> [Int32: Int32] {
        guard dot(reflection.direction(facing.side), facing.side) < 0 else { return [:] }
        return Dictionary(uniqueKeysWithValues: bones.compactMap { bone in counterpart(of: bone.id).map { (Int32(bone.id), Int32($0)) } })
    }
}
