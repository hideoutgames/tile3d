import CoreGraphics
import simd

/// Handles for moving, turning and scaling, sized the same at any zoom level.
nonisolated struct Gizmo: Sendable {
    enum Mode: String, CaseIterable, Sendable { case move, rotate, scale }

    enum Handle: Equatable, Sendable {
        case axis(Int)
        /// The plane that leaves out one axis.
        case plane(Int)
        case center
    }

    struct Change: Equatable, Sendable {
        var translation = SIMD3<Float>.zero
        var axis = SIMD3<Float>.up
        var angle: Float = 0
        var scale = SIMD3<Float>.one

        func apply(to point: SIMD3<Float>, around center: SIMD3<Float>, axes: [SIMD3<Float>]) -> SIMD3<Float> {
            var local = point - center
            if scale != .one {
                local = axes.indices.reduce(.zero) { $0 + axes[$1] * dot(local, axes[$1]) * scale[$1] }
            }
            if angle != 0 { local = simd_quatf(angle: angle, axis: axis).act(local) }
            return center + local + translation
        }

        /// The same change as a matrix, along the axes of the scene.
        func matrix(around center: SIMD3<Float>) -> simd_float4x4 {
            simd_float4x4(translation: center + translation) * simd_float4x4(simd_quatf(angle: angle, axis: axis))
                * simd_float4x4(scale: scale) * simd_float4x4(translation: -center)
        }
    }

    var mode: Mode
    var center: SIMD3<Float>
    var axes: [SIMD3<Float>] = [.right, .up, .forward]
    var showsPlanes = true

    private static let armLength: Float = 84
    private static let ringRadius: Float = 78
    private static let planeOffset: Float = 34
    private static let reach: CGFloat = 26

    // MARK: Picking

    func handle(at location: CGPoint, camera: OrbitCamera, size: CGSize) -> Handle? {
        let unit = camera.unitsPerPoint(at: center, in: size)
        func gap(_ point: SIMD3<Float>) -> CGFloat {
            guard let place = camera.project(point, in: size) else { return .infinity }
            return hypot(place.x - location.x, place.y - location.y)
        }
        switch mode {
        case .rotate:
            var best: (Handle, CGFloat)?
            for axis in 0..<3 {
                for point in ring(axis, unit: unit, camera: camera) where gap(point) < best?.1 ?? Self.reach { best = (.axis(axis), gap(point)) }
            }
            return best?.0
        case .move, .scale:
            var best: (Handle, CGFloat)?
            func consider(_ handle: Handle, _ distance: CGFloat) {
                if distance < best?.1 ?? Self.reach { best = (handle, distance) }
            }
            for axis in 0..<3 where isAxisVisible(axis, camera: camera) {
                for step in stride(from: Float(0.45), through: 1.1, by: 0.13) {
                    consider(.axis(axis), gap(center + axes[axis] * Self.armLength * unit * step))
                }
            }
            if mode == .move, showsPlanes {
                for axis in 0..<3 where isPlaneVisible(axis, camera: camera) { consider(.plane(axis), gap(planeCenter(axis, unit: unit)) * 1.2) }
            }
            if gap(center) < 20 { return .center }
            return best?.0
        }
    }

    private func isAxisVisible(_ axis: Int, camera: OrbitCamera) -> Bool {
        abs(dot(axes[axis], camera.directionToViewer(from: center))) < 0.97
    }

    private func isPlaneVisible(_ axis: Int, camera: OrbitCamera) -> Bool {
        abs(dot(axes[axis], camera.directionToViewer(from: center))) > 0.25
    }

    private func planeCenter(_ axis: Int, unit: Float) -> SIMD3<Float> {
        center + (axes[(axis + 1) % 3] + axes[(axis + 2) % 3]) * Self.planeOffset * unit
    }

    /// Points on the half of a ring that faces the viewer.
    private func ring(_ axis: Int, unit: Float, camera: OrbitCamera) -> [SIMD3<Float>] {
        let a = axes[(axis + 1) % 3], b = axes[(axis + 2) % 3]
        let viewer = camera.directionToViewer(from: center)
        let facing = abs(dot(axes[axis], viewer)) > 0.94
        let middle = atan2(dot(b, viewer), dot(a, viewer))
        let span: Float = facing ? .pi : .pi / 2
        return (0...48).map { step in
            let angle = middle - span + 2 * span * Float(step) / 48
            return center + (a * cos(angle) + b * sin(angle)) * Self.ringRadius * unit
        }
    }

    // MARK: Drawing

    func draw(into overlay: inout SceneOverlay, camera: OrbitCamera, size: CGSize, colors: CanvasColors, active: Handle?) {
        let unit = camera.unitsPerPoint(at: center, in: size)
        func color(_ axis: Int, _ handle: Handle) -> SIMD4<Float> {
            colors.axis(axis).opacity(active == nil || active == handle ? 1 : 0.25)
        }
        switch mode {
        case .rotate:
            for axis in 0..<3 {
                overlay.path(ring(axis, unit: unit, camera: camera), color(axis, .axis(axis)), halo: colors.halo)
            }
            overlay.knob(center, .white, size: 10, halo: colors.halo)
        case .move, .scale:
            if mode == .move, showsPlanes {
                for axis in 0..<3 where isPlaneVisible(axis, camera: camera) {
                    let middle = planeCenter(axis, unit: unit)
                    let a = axes[(axis + 1) % 3] * 9 * unit, b = axes[(axis + 2) % 3] * 9 * unit
                    let corners = [middle - a - b, middle + a - b, middle + a + b, middle - a + b]
                    overlay.fill(corners, color(axis, .plane(axis)).opacity(0.45), onTop: true)
                    overlay.outline(corners, color(axis, .plane(axis)), width: 1.5, onTop: true)
                }
            }
            for axis in 0..<3 where isAxisVisible(axis, camera: camera) {
                let tip = center + axes[axis] * Self.armLength * unit, color = color(axis, .axis(axis))
                if mode == .move {
                    overlay.arrow(from: center + axes[axis] * 12 * unit, to: tip, unit: unit, camera: camera, color, halo: colors.halo)
                } else {
                    overlay.path([center + axes[axis] * 12 * unit, tip], color, halo: colors.halo)
                    overlay.knob(tip, color, size: 16, halo: colors.halo)
                }
            }
            overlay.knob(center, .white, size: 14, halo: colors.halo)
        }
    }

    // MARK: Dragging

    /// The change that a drag from one ray to another asks for. `step` is the snapping distance, or 0.
    func change(_ handle: Handle, from start: Ray, to current: Ray, camera: OrbitCamera, step: Float) -> Change {
        var change = Change()
        func snap(_ value: Float, _ step: Float) -> Float { step > 0 ? (value / step).rounded() * step : value }
        switch (mode, handle) {
        case (.move, .axis(let index)):
            guard let a = start.parameter(alongAxis: axes[index], through: center),
                  let b = current.parameter(alongAxis: axes[index], through: center) else { return change }
            change.translation = axes[index] * snap(b - a, step)
        case (.move, .plane(let index)):
            guard let delta = delta(onPlane: axes[index], from: start, to: current) else { return change }
            for other in 0..<3 where other != index { change.translation += axes[other] * snap(dot(delta, axes[other]), step) }
        case (.move, .center):
            guard let delta = delta(onPlane: camera.back, from: start, to: current) else { return change }
            for axis in axes { change.translation += axis * snap(dot(delta, axis), step) }
        case (.rotate, .axis(let index)):
            let axis = axes[index]
            guard let a = start.distance(toPlaneAt: center, normal: axis).map({ start.point(at: $0) - center }),
                  let b = current.distance(toPlaneAt: center, normal: axis).map({ current.point(at: $0) - center }) else { return change }
            change.axis = axis
            change.angle = snap(atan2(dot(cross(a, b), axis), dot(a, b)), step > 0 ? .pi / 12 : 0)
        case (.scale, .axis(let index)):
            guard let a = start.parameter(alongAxis: axes[index], through: center),
                  let b = current.parameter(alongAxis: axes[index], through: center), abs(a) > 1e-4 else { return change }
            change.scale[index] = max(b / a, 0.01)
        case (.scale, .center):
            guard let delta = delta(onPlane: camera.back, from: start, to: current) else { return change }
            let amount = dot(delta, camera.right + camera.up) / (camera.visibleLength * 0.12)
            change.scale = SIMD3(repeating: max(1 + amount, 0.01))
        default: break
        }
        return change
    }

    private func delta(onPlane normal: SIMD3<Float>, from start: Ray, to current: Ray) -> SIMD3<Float>? {
        guard let a = start.distance(toPlaneAt: center, normal: normal),
              let b = current.distance(toPlaneAt: center, normal: normal) else { return nil }
        return current.point(at: b) - start.point(at: a)
    }
}

// MARK: Parts of handles

/// Everything that can be grabbed on the canvas is drawn from these. A thin rim and a faint one around it keep it apart
/// from any texture, also from tiles of the same color.
nonisolated extension SceneOverlay {
    private static func rim(around halo: SIMD4<Float>, _ opacity: Float) -> SIMD4<Float> { SIMD4(1 - halo.x, 1 - halo.y, 1 - halo.z, 0.22 * opacity) }

    mutating func path(_ points: [SIMD3<Float>], _ color: SIMD4<Float>, width: Float = 4, halo: SIMD4<Float>) {
        for index in points.indices.dropFirst() { line(points[index - 1], points[index], Self.rim(around: halo, color.w), width: width + 5.5, onTop: true) }
        for index in points.indices.dropFirst() { line(points[index - 1], points[index], halo.opacity(color.w), width: width + 3, onTop: true) }
        for index in points.indices.dropFirst() { line(points[index - 1], points[index], color, width: width, onTop: true) }
    }

    mutating func knob(_ place: SIMD3<Float>, _ color: SIMD4<Float>, size: Float, halo: SIMD4<Float>) {
        point(place, Self.rim(around: halo, color.w), size: size + 6.5, onTop: true)
        point(place, color, size: size + 4, border: halo.opacity(color.w), borderWidth: 2, onTop: true)
    }

    /// A flat arrow that always faces the viewer. The head begins at `end`.
    mutating func arrow(from start: SIMD3<Float>, to end: SIMD3<Float>, unit: Float, camera: OrbitCamera, _ color: SIMD4<Float>,
                        width: Float = 4, head: Float = 20, halo: SIMD4<Float>) {
        let along = (end - start).normalizedOrZero * unit
        let across = cross(along, camera.directionToViewer(from: end)).normalizedOrZero * unit
        for (grow, color) in [(Float(3), Self.rim(around: halo, color.w)), (1.8, halo.opacity(color.w)), (0, color)] {
            let half = width / 2 + grow, wing = head * 0.48 + grow * 1.5
            // The round end at the start, the shaft and the head.
            let round = (0...8).map { step -> SIMD3<Float> in
                let angle = Float.pi * (0.5 + Float(step) / 8)
                return start + (along * cos(angle) + across * sin(angle)) * half
            }
            fill(round, color, onTop: true)
            fill([start - across * half, end - across * half, end + across * half, start + across * half], color, onTop: true)
            fill([end - across * wing - along * grow, end + across * wing - along * grow, end + along * (head + grow * 2)], color, onTop: true)
        }
    }
}

nonisolated extension CanvasColors {
    /// The rim around handles.
    var halo: SIMD4<Float> { background.opacity(0.9) }
}
