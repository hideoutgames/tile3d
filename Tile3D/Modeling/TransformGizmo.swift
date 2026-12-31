import CoreGraphics
import simd

/// One handle for everything that can be done to a selection: arrows move it, arcs turn it and knobs stretch it.
/// Selected tiles also get a large arrow that pulls them out of the surface and builds sides around them, and outer
/// edges get two: one that continues the surface and one that raises a wall. The knob behind such an arrow only moves
/// the selection, which stretches what it belongs to.
///
/// Whole objects are held at their origin, which they turn and stretch around. A knob on their outline scales them evenly.
nonisolated struct TransformGizmo: Sendable {
    /// Which handles there are. All at once are quick to work with, but they are in each other's way on small things.
    enum Mode: String, CaseIterable, Codable, Sendable { case all, move, rotate, scale }

    enum Handle: Equatable, Sendable {
        case move(Int)
        case turn(Int)
        case stretch(Int)
        /// In all directions alike.
        case scale
        /// Along the plane that faces the viewer most.
        case slide
        /// Builds something new along one of the directions for it.
        case pull(Int)
    }

    var center: SIMD3<Float>
    /// The size of the selection. Directions without any size cannot be stretched.
    var extent: SIMD3<Float>
    /// The directions in which something new can grow out of the selection.
    var pulls: [SIMD3<Float>] = []
    /// Leaves out everything but the arrows that build something new. The first few of them are the ones that people want most.
    var onlyPulls = false
    var mainPulls = 0
    /// Whole objects keep their origin where it is. Parts of a model keep the side across from the finger.
    var isWhole = false
    /// Points of whole objects that stick out, where they can be scaled. The first one that is free of handles gets the knob.
    var tips: [SIMD3<Float>] = []
    /// Where the knob is while it is dragged. It must not change to another point on the way.
    var heldKnob: SIMD3<Float>?
    /// Leaves out everything that depends on the center, for a center that is not the one to turn around.
    var onlyMoves = false
    var mode = Mode.all

    static let axes: [SIMD3<Float>] = [.right, .up, .forward]
    private static let arm: Float = 76
    private static let knobs: Float = 46
    /// Arcs run outside of the knobs, which lie right between two arrows from most points of view.
    private static let radius: Float = 104
    private static let reach: CGFloat = 27

    // MARK: Layout

    private func isVisible(_ axis: SIMD3<Float>, _ camera: OrbitCamera) -> Bool {
        abs(dot(axis, camera.directionToViewer(from: center))) < 0.96
    }

    private func has(_ mode: Mode) -> Bool { !onlyPulls && (self.mode == .all || self.mode == mode) }
    private var hasPulls: Bool { onlyPulls || mode == .all }

    /// The large arrow that lies on an axis and takes the place of its own.
    private func pull(along axis: Int) -> SIMD3<Float>? { mode == .all ? pulls.first { abs(dot($0, Self.axes[axis])) > 0.98 } : nil }

    private func moves(along axis: Int, _ camera: OrbitCamera) -> Bool { has(.move) && isVisible(Self.axes[axis], camera) && pull(along: axis) == nil }

    private func stretches(along axis: Int, _ camera: OrbitCamera) -> Bool {
        has(.scale) && !onlyMoves && (extent[axis] > 1e-3 || pull(along: axis) != nil) && isVisible(Self.axes[axis], camera)
    }

    /// Points that do not have any size look the same after turning and scaling, so they can only be moved.
    var hasSize: Bool { !onlyMoves && extent.max() > 1e-3 }

    /// Where to look for points that stick out: at the upper right first.
    static func tipDirections(_ camera: OrbitCamera) -> [SIMD3<Float>] {
        [(0.8, 0.6), (-0.8, 0.6), (0.8, -0.6), (-0.8, -0.6)].map { camera.right * $0.0 + camera.up * $0.1 }
    }

    /// The knob that scales evenly. It sits on the outline. When the other handles cover all of its corners, it moves away
    /// from them and stays tied to the outline.
    func scaleKnob(_ camera: OrbitCamera, _ size: CGSize) -> (place: SIMD3<Float>, tie: SIMD3<Float>?)? {
        if let heldKnob { return (heldKnob, nil) }
        guard has(.scale), hasSize else { return nil }
        guard let first = tips.first, let middle = camera.project(center, in: size) else {
            guard mode == .scale else { return nil }
            // Parts of a model have it beside the other knobs, where there is the most room.
            let others = (0..<3).filter { stretches(along: $0, camera) }.map { side(of: $0) - camera.back * dot(side(of: $0), camera.back) }
            func room(_ way: SIMD3<Float>) -> Float { others.map { simd_distance($0, way) }.min() ?? 1 }
            let way = Self.tipDirections(camera).max { room($0) < room($1) }!
            return (center + way * Self.arm * camera.unitsPerPoint(at: center, in: size), center)
        }
        let area = CGRect(origin: .zero, size: size).insetBy(dx: 24, dy: 24)
        let free = tips.first { tip in
            camera.project(tip, in: size).map { area.contains($0) && hypot($0.x - middle.x, $0.y - middle.y) > 118 } ?? false
        }
        if let free { return (free, nil) }
        return (center + Self.tipDirections(camera)[0] * 132 * camera.unitsPerPoint(at: center, in: size), first)
    }

    /// The quarter of a ring in front, between the two directions that point toward the viewer. On their own, there is room for half a ring.
    private func arc(_ axis: Int, unit: Float, camera: OrbitCamera) -> [SIMD3<Float>] {
        if mode == .rotate { return Gizmo(mode: .rotate, center: center).ring(axis, unit: unit, camera: camera) }
        let viewer = camera.directionToViewer(from: center)
        var a = Self.axes[(axis + 1) % 3], b = Self.axes[(axis + 2) % 3]
        if dot(a, viewer) < 0 { a = -a }
        if dot(b, viewer) < 0 { b = -b }
        return (0...16).map { step in
            let angle = Float.pi / 2 * (0.27 + 0.46 * Float(step) / 16)
            return center + (a * cos(angle) + b * sin(angle)) * Self.radius * unit
        }
    }

    /// Seen from the edge, an arc is only a line and cannot be used.
    private func isTurnVisible(_ axis: Int, _ camera: OrbitCamera) -> Bool {
        has(.rotate) && hasSize && abs(dot(Self.axes[axis], camera.directionToViewer(from: center))) > 0.12
    }

    // MARK: Picking

    /// Drags begin close to a handle. A tap has to be on what is drawn, because it could also be meant for the model.
    func handle(at location: CGPoint, camera: OrbitCamera, size: CGSize, isTap: Bool = false) -> Handle? {
        let unit = camera.unitsPerPoint(at: center, in: size)
        func gap(_ point: SIMD3<Float>) -> CGFloat {
            guard let place = camera.project(point, in: size) else { return .infinity }
            return hypot(place.x - location.x, place.y - location.y)
        }
        var best: (handle: Handle, gap: CGFloat)?
        func consider(_ handle: Handle, _ gap: CGFloat, reach: CGFloat = Self.reach) {
            let reach = isTap ? reach * 0.55 : reach
            // Distances count as shares of the reach, so that large handles win over small ones next to them.
            if gap < reach, gap / reach < best.map({ $0.gap }) ?? 1 { best = (handle, gap / reach) }
        }
        for (index, pull) in pulls.enumerated() where hasPulls && isVisible(pull, camera) {
            for step in [Float(0.5), 0.7, 0.9, 1.1, 1.3] { consider(.pull(index), gap(center + pull * Self.arm * step * unit), reach: 34) }
        }
        for axis in 0..<3 {
            if moves(along: axis, camera) {
                for step in [Float(0.45), 0.6, 0.75, 0.9, 1.05, 1.2] { consider(.move(axis), gap(center + Self.axes[axis] * Self.arm * step * unit)) }
            }
            if stretches(along: axis, camera) { consider(.stretch(axis), gap(knob(axis, unit: unit))) }
            if isTurnVisible(axis, camera) {
                for point in arc(axis, unit: unit, camera: camera) { consider(.turn(axis), gap(point), reach: 22) }
            }
        }
        if let knob = scaleKnob(camera, size) { consider(.scale, gap(knob.place)) }
        if has(.move) { consider(.slide, gap(center), reach: 24) }
        return best?.handle
    }

    private func knob(_ axis: Int, unit: Float) -> SIMD3<Float> { center + side(of: axis) * (mode == .scale ? Self.arm : Self.knobs) * unit }

    /// The direction that the knob of an axis is in. It sits across from the arrow, and takes its place when there are no arrows.
    private func side(of axis: Int) -> SIMD3<Float> { mode == .scale ? Self.axes[axis] : -(pull(along: axis) ?? Self.axes[axis]) }

    /// On which side of the middle the knobs are. The other side stays where it is.
    var knobSide: Float { mode == .scale ? 1 : -1 }

    // MARK: Drawing

    func draw(into overlay: inout SceneOverlay, camera: OrbitCamera, size: CGSize, colors: CanvasColors, active: Handle?) {
        let unit = camera.unitsPerPoint(at: center, in: size), halo = colors.halo
        // While one handle is used, the others are only in the way.
        func isShown(_ handle: Handle) -> Bool { active == nil || active == handle }

        let scaling = isShown(.scale) ? scaleKnob(camera, size) : nil
        // The line comes first, because it runs below the other handles.
        if let scaling, let tie = scaling.tie { overlay.path([tie, scaling.place], colors.selection, width: 2, halo: halo) }
        for axis in 0..<3 {
            let color = colors.axis(axis)
            if isTurnVisible(axis, camera), isShown(.turn(axis)) { overlay.path(arc(axis, unit: unit, camera: camera), color, width: 3.5, halo: halo) }
            if stretches(along: axis, camera), isShown(.stretch(axis)) {
                overlay.path([center + side(of: axis) * 14 * unit, knob(axis, unit: unit)], color, width: mode == .scale ? 3.5 : 2, halo: halo)
                overlay.knob(knob(axis, unit: unit), color, size: 14, halo: halo)
            }
            if moves(along: axis, camera), isShown(.move(axis)) {
                overlay.arrow(from: center + Self.axes[axis] * 14 * unit, to: center + Self.axes[axis] * Self.arm * unit, unit: unit, camera: camera, color, halo: halo)
            }
        }
        for (index, pull) in pulls.enumerated() where hasPulls && isVisible(pull, camera) && isShown(.pull(index)) {
            let isMain = !onlyPulls || index < mainPulls
            overlay.arrow(
                from: center + pull * 14 * unit, to: center + pull * (isMain ? Self.arm + 6 : Self.arm - 8) * unit, unit: unit, camera: camera,
                colors.selection, width: isMain ? 7 : 4.5, head: isMain ? 28 : 21, halo: halo)
        }
        if let scaling { overlay.point(scaling.place, .white, size: 19, border: colors.selection, borderWidth: 3.5, onTop: true) }
        // Without a handle in the middle, a small point tells what everything goes around.
        if !has(.move) { overlay.knob(center, .white, size: 8, halo: halo) } else if isShown(.slide) { overlay.knob(center, .white, size: 15, halo: halo) }
    }

    // MARK: Dragging

    /// How far a drag went along one of the large arrows.
    func distance(ofPull index: Int, from start: Ray, to current: Ray) -> Float {
        guard let a = start.parameter(alongAxis: pulls[index], through: center),
              let b = current.parameter(alongAxis: pulls[index], through: center) else { return 0 }
        return b - a
    }

    /// The change that a drag from one ray to another asks for, and the point that stays where it is.
    /// Moves by `step` and turns by `turn`. Both are 0 when nothing snaps.
    func change(_ handle: Handle, from start: Ray, to current: Ray, camera: OrbitCamera, step: Float, turn: Float) -> (change: Gizmo.Change, center: SIMD3<Float>) {
        switch handle {
        case .move(let axis): return (Gizmo(mode: .move, center: center).change(.axis(axis), from: start, to: current, camera: camera, step: step), center)
        case .turn(let axis):
            var change = Gizmo(mode: .rotate, center: center).change(.axis(axis), from: start, to: current, camera: camera, step: 0)
            if turn > 0 { change.angle = (change.angle / turn).rounded() * turn }
            return (change, center)
        case .slide: return (Gizmo(mode: .move, center: center).change(.plane(facingPlane(camera)), from: start, to: current, camera: camera, step: step), center)
        case .stretch(let index) where extent[index] <= 1e-3:
            return (Gizmo(mode: .move, center: center).change(.axis(index), from: start, to: current, camera: camera, step: step), center)
        case .stretch(let index):
            // The side with the knob follows the finger and the other one stays. Objects keep their origin instead.
            let axis = Self.axes[index]
            var change = Gizmo.Change(), fixed = center
            if !isWhole { fixed[index] -= knobSide * extent[index] / 2 }
            guard let a = start.parameter(alongAxis: axis, through: center), let b = current.parameter(alongAxis: axis, through: center) else { return (change, fixed) }
            var length = extent[index] + knobSide * (b - a)
            if step > 0 { length = max((length / step).rounded() * step, step) }
            change.scale[index] = max(length, 1e-3) / extent[index]
            return (change, fixed)
        case .scale:
            var change = Gizmo.Change()
            guard let a = start.distance(toPlaneAt: center, normal: camera.back), let b = current.distance(toPlaneAt: center, normal: camera.back) else { return (change, center) }
            let way = start.point(at: a) - center, longest = extent.max()
            var factor = max(dot(current.point(at: b) - center, way) / max(dot(way, way), 1e-6), 0.01)
            if step > 0, longest > 1e-3 {
                // The longest side stays on the grid, but small things can still become a little larger.
                let unit = min(step, longest / 4)
                factor = max((longest * factor / unit).rounded(), 1) * unit / longest
            }
            change.scale = SIMD3(repeating: factor)
            return (change, center)
        case .pull(let index):
            return (Gizmo.Change(translation: pulls[index] * distance(ofPull: index, from: start, to: current)), center)
        }
    }

    /// The axis that looks at the viewer most. The floor wins early, because most things stand on it.
    func facingPlane(_ camera: OrbitCamera) -> Int {
        let facing = simd_abs(camera.directionToViewer(from: center)) * SIMD3(1, isWhole ? 4 : 1.9, 1)
        return facing.y == facing.max() ? 1 : facing.x > facing.z ? 0 : 2
    }
}
