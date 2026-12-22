import Observation
import UIKit
import simd

/// Decides which plane new things are drawn on.
///
/// Left alone it follows the view, but calmly: not before the view has come to rest or is far past the border between
/// two planes, never during a stroke, and with grids that fade into each other instead of moving. A direction that
/// someone picked stays until they pick another one.
@Observable
final class DrawingPlane {
    enum Direction: Hashable {
        case automatic, floor, front, side
        /// The surface of a tile that was picked.
        case surface
    }

    private(set) var direction = Direction.automatic
    /// The plane in use.
    private(set) var plane = WorkPlane()
    /// How visible its grid is, from 0 to 1.
    private(set) var opacity: Float = 1
    /// The plane that was used before, for as long as its grid fades.
    private(set) var leaving: WorkPlane?
    private(set) var leavingOpacity: Float = 0

    /// Where the model was touched or something was placed last. Standing planes go through it.
    @ObservationIgnored var lastPlace: SIMD3<Float>?
    /// The plane to go back to after a stroke on some surface.
    @ObservationIgnored private var resting: WorkPlane?
    @ObservationIgnored private var lastCamera: OrbitCamera?
    @ObservationIgnored private var restTask: Task<Void, Never>?
    @ObservationIgnored private var fadeTask: Task<Void, Never>?

    var isStanding: Bool { plane.orientation == .front || plane.orientation == .side }

    // MARK: Following the view

    /// The plane that the view asks for, and how many degrees it is past the border to it.
    nonisolated static func choice(for camera: OrbitCamera, insteadOf current: WorkPlane.Orientation) -> (orientation: WorkPlane.Orientation, degrees: Float) {
        // Below this angle the floor is too thin on screen to draw on.
        let border: Float = 20
        let back = camera.back, height = abs(asin(min(max(back.y, -1), 1))) * 180 / .pi
        // 0 looks along the front, 90 along the side.
        let turn = atan2(abs(back.x), abs(back.z)) * 180 / .pi
        switch current {
        case .floor, .surface:
            return height < border ? (turn < 45 ? .front : .side, border - height) : (.floor, 0)
        case .front, .side:
            if height > border { return (.floor, height - border) }
            let past = current == .front ? turn - 45 : 45 - turn
            return past > 0 ? (current == .front ? .side : .front, past) : (current, 0)
        }
    }

    private static let farDegrees: Float = 12
    private static let nearDegrees: Float = 3

    /// Called for every frame. `fingers` tells how many are on the canvas, and `isBusy` whether something is being drawn.
    func follow(_ camera: OrbitCamera, size: CGSize, tile: Float, fingers: @escaping () -> Int, isBusy: @escaping () -> Bool) {
        guard camera != lastCamera else { return }
        lastCamera = camera
        restTask?.cancel()
        guard direction == .automatic else { return }
        let choice = Self.choice(for: camera, insteadOf: plane.orientation)
        guard choice.degrees > Self.nearDegrees else { return }
        if choice.degrees > Self.farDegrees, fingers() < 2, !isBusy() { return show(plane(choice.orientation, camera, size, tile)) }
        restTask = Task { [weak self] in
            // A finger that is still down may go on at any moment.
            repeat { try? await Task.sleep(for: .milliseconds(250)) } while !Task.isCancelled && (fingers() > 0 || isBusy())
            guard !Task.isCancelled, let self, direction == .automatic else { return }
            show(plane(choice.orientation, camera, size, tile))
        }
    }

    /// A plane through a place that makes sense: where something happened last, or else the middle of the view.
    private func plane(_ orientation: WorkPlane.Orientation, _ camera: OrbitCamera, _ size: CGSize, _ tile: Float) -> WorkPlane {
        var plane = WorkPlane(orientation)
        guard orientation != .floor else { return plane }
        let isSeen = lastPlace.flatMap { camera.project($0, in: size) }.map(CGRect(origin: .zero, size: size).contains) ?? false
        plane.move(to: isSeen ? lastPlace! : camera.target, step: tile)
        return plane
    }

    /// The upright plane that looks at the viewer, for touches that go past the floor into the sky.
    func upright(for camera: OrbitCamera, size: CGSize, tile: Float) -> WorkPlane {
        plane(Self.choice(for: camera, insteadOf: .front).orientation == .side ? .side : abs(camera.back.x) > abs(camera.back.z) ? .side : .front, camera, size, tile)
    }

    // MARK: Choosing

    func choose(_ direction: Direction, _ camera: OrbitCamera, size: CGSize, tile: Float) {
        self.direction = direction
        restTask?.cancel()
        lastCamera = nil
        let orientation: WorkPlane.Orientation = switch direction {
        case .automatic: Self.choice(for: camera, insteadOf: plane.orientation).orientation
        case .floor: .floor
        case .front: .front
        case .side: .side
        case .surface: .surface
        }
        if orientation != plane.orientation { show(plane(orientation, camera, size, tile)) }
    }

    /// Stays on one plane from now on.
    func hold(_ plane: WorkPlane) {
        direction = switch plane.orientation {
        case .floor: .floor
        case .front: .front
        case .side: .side
        case .surface: .surface
        }
        restTask?.cancel()
        show(plane)
    }

    func reset() {
        direction = .automatic
        lastCamera = nil
        show(WorkPlane())
    }

    func move(by distance: Float) { plane.origin += plane.normal * distance }

    // MARK: Strokes

    /// Shows the grid of a surface for as long as something is drawn on it.
    func visit(_ surface: WorkPlane) {
        guard surface != plane else { return }
        resting = resting ?? plane
        show(surface)
    }

    /// Ends a stroke. A standing plane goes to where it was put to work, so that the next row can go on top.
    func settle(on surface: WorkPlane) {
        let own = resting ?? plane
        resting = nil
        show(own.orientation != .floor && surface.orientation == own.orientation ? surface : own)
    }

    // MARK: Fading

    private func show(_ next: WorkPlane) {
        guard next != plane else { return }
        // Coming back to a plane that has not left yet goes on from there.
        let start = next == leaving ? leavingOpacity : 0, end = opacity
        (leaving, leavingOpacity) = (plane, opacity)
        (plane, opacity) = (next, start)
        fadeTask?.cancel()
        guard !UIAccessibility.isReduceMotionEnabled else {
            (leaving, leavingOpacity, opacity) = (nil, 0, 1)
            return
        }
        fadeTask = Task { [weak self] in
            let began = ContinuousClock.now
            while !Task.isCancelled, let self {
                let share = min(Float((ContinuousClock.now - began) / .milliseconds(250)), 1)
                opacity = start + (1 - start) * share
                leavingOpacity = end * (1 - share)
                if share >= 1 {
                    leaving = nil
                    break
                }
                try? await Task.sleep(for: .milliseconds(8))
            }
        }
    }
}
