import Foundation
import simd

/// What a handle does to something, and how far it went. The numbers of the last one can still be typed.
struct Transformation {
    enum Subject {
        case points(PointMove)
        /// Something new that grows out of the selection.
        case pull(MirroredPull)
        /// Whole objects and layers.
        case whole(ModelSelection)
    }

    enum Unit { case pixels, degrees, percent }

    /// One number of the change. It has no axis when it belongs to all of them, or to a direction without a name.
    struct Amount: Equatable {
        var axis: Int?
        var value: Double
        var unit: Unit

        var text: String {
            let number = value.formatted(.number.precision(.fractionLength(0...1)))
            return switch unit {
            case .pixels: "\(number) px"
            case .degrees: "\(number)°"
            case .percent: "\(number) %"
            }
        }
    }

    /// Nothing goes farther from the middle of the world than this, and nothing gets larger, in units. Nobody would find it out there.
    static let reach: Float = 4096
    /// Ten times around.
    static let mostDegrees = 3600.0

    let subject: Subject
    let handle: TransformGizmo.Handle
    let gizmo: TransformGizmo
    /// The axes that sliding goes along.
    let plane: [Int]
    let pixelsPerUnit: Float
    /// How a copy had been moved before this.
    let earlier: simd_float4x4?
    var change = Gizmo.Change()
    /// The point that stays where it is.
    var center: SIMD3<Float>
    /// The step of the editor that made this change.
    var step = 0

    init(_ subject: Subject, _ handle: TransformGizmo.Handle, _ gizmo: TransformGizmo, _ camera: OrbitCamera, pixelsPerUnit: Int, earlier: simd_float4x4? = nil) {
        (self.subject, self.gizmo, center, self.earlier) = (subject, gizmo, gizmo.center, earlier)
        // Without any size there is nothing to stretch, so the knob only moves.
        if case .stretch(let axis) = handle, gizmo.extent[axis] <= 1e-3 { self.handle = .move(axis) } else { self.handle = handle }
        plane = (0..<3).filter { $0 != gizmo.facingPlane(camera) }
        self.pixelsPerUnit = Float(pixelsPerUnit)
    }

    var isApplied: Bool { change != Gizmo.Change() }

    var stepName: StepName {
        switch handle {
        case .move, .slide: .move
        case .pull: .extrude
        case .turn: .turn
        case .stretch: .stretch
        case .scale: .scale
        }
    }
    var matrix: simd_float4x4 { change.matrix(around: center) }

    /// The handles where they are now.
    var movedGizmo: TransformGizmo {
        var gizmo = gizmo
        gizmo.center += change.translation
        if case .turn = handle {} else {
            gizmo.tips = gizmo.tips.map { matrix.transform(point: $0) }
            gizmo.heldKnob = gizmo.heldKnob.map { matrix.transform(point: $0) }
        }
        return gizmo
    }

    // MARK: Amounts

    private func pixels(_ distance: Float) -> Double { (Double(distance * pixelsPerUnit) * 1000).rounded() / 1000 }

    var amounts: [Amount] {
        switch handle {
        case .move(let axis): [Amount(axis: axis, value: pixels(change.translation[axis]), unit: .pixels)]
        case .slide: plane.map { Amount(axis: $0, value: pixels(change.translation[$0]), unit: .pixels) }
        case .pull(let index): [Amount(value: pixels(dot(change.translation, gizmo.pulls[index])), unit: .pixels)]
        case .turn(let axis): [Amount(axis: axis, value: (Double(change.angle) * 180_000 / .pi).rounded() / 1000, unit: .degrees)]
        case .stretch(let axis): [Amount(axis: axis, value: pixels(gizmo.extent[axis] * change.scale[axis]), unit: .pixels)]
        case .scale: [Amount(value: (Double(change.scale.x) * 100_000).rounded() / 1000, unit: .percent)]
        }
    }

    /// Takes a number that somebody has typed. One that is far too long stops where there is nothing more to see.
    mutating func set(_ value: Double, at index: Int) {
        guard !value.isNaN else { return }
        let distance = Float(value) / pixelsPerUnit
        switch handle {
        case .move(let axis): change.translation[axis] = held(distance, along: TransformGizmo.axes[axis])
        case .slide: change.translation[plane[index]] = held(distance, along: TransformGizmo.axes[plane[index]])
        case .pull(let index): change.translation = gizmo.pulls[index] * held(distance, along: gizmo.pulls[index])
        case .turn(let axis):
            change.axis = .zero
            change.axis[axis] = 1
            change.angle = Float(min(max(value, -Self.mostDegrees), Self.mostDegrees) * .pi / 180)
        case .stretch(let axis):
            change.scale[axis] = min(max(distance, 1 / pixelsPerUnit), Self.reach) / gizmo.extent[axis]
            if !gizmo.isWhole { center[axis] = gizmo.center[axis] - gizmo.knobSide * gizmo.extent[axis] / 2 }
        case .scale: change.scale = SIMD3(repeating: min(max(Float(value), 1) / 100, max(Self.reach / max(gizmo.extent.max(), 1e-3), 1)))
        }
        // Nothing at all is the same change, whatever it goes around.
        if change.angle == 0 { change.axis = .up }
    }

    /// As much of a way as there is before something would be out of reach.
    private func held(_ distance: Float, along way: SIMD3<Float>) -> Float {
        let way = distance < 0 ? -way : way
        let room = (0..<3).filter { way[$0] != 0 }.map { (copysign(Self.reach, way[$0]) - gizmo.center[$0]) / way[$0] }.min() ?? 0
        return copysign(min(abs(distance), max(room, 0)), distance)
    }

    /// What is shown during a drag. Sliding leaves out directions that did not change.
    var label: String {
        let amounts = amounts, changed = amounts.filter { $0.value != 0 }
        return (changed.isEmpty ? Array(amounts.prefix(1)) : changed)
            .map { amount in amount.axis.map { "\(["X", "Y", "Z"][$0]) \(amount.text)" } ?? amount.text }.joined(separator: "  ")
    }

    // MARK: Dragging

    /// Follows a finger from one ray to another.
    mutating func follow(from start: Ray, to current: Ray, camera: OrbitCamera, step: Float, turn: Float) {
        (change, center) = gizmo.change(handle, from: start, to: current, camera: camera, step: step, turn: turn)
        if change.angle == 0 { change.axis = .up }
        // A single point lands on the grid itself, wherever it was before.
        guard case .points(let move) = subject, move.points.count == 1, step > 0 else { return }
        let place = move.mesh.position(move.points[0]), target = (place + change.translation).snapped(to: step)
        for axis in 0..<3 where change.translation[axis] != 0 { change.translation[axis] = target[axis] - place[axis] }
    }
}
