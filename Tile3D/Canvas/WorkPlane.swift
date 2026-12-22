import simd

/// The grid that new tiles are drawn on.
nonisolated struct WorkPlane: Sendable, Equatable {
    enum Orientation: String, CaseIterable, Sendable {
        case automatic, floor, front, side
        /// Follows the surface of a chosen tile.
        case surface
    }

    enum Axis: Sendable { case floor, front, side }

    var orientation = Orientation.automatic
    /// A corner of a cell on the plane.
    var origin = SIMD3<Float>.zero
    private(set) var axis = Axis.floor
    private var surface: (right: SIMD3<Float>, up: SIMD3<Float>) = (.right, .up)
    /// The view in which an axis was chosen by drawing on something. The automatic choice waits until it changes.
    private var heldView: SIMD3<Float>?

    static func == (a: WorkPlane, b: WorkPlane) -> Bool {
        a.orientation == b.orientation && a.origin == b.origin && a.axis == b.axis && a.surface == b.surface
    }

    /// Picks the plane that faces the camera. A margin keeps it from flickering between two choices.
    mutating func update(for camera: OrbitCamera) {
        switch orientation {
        case .floor: axis = .floor
        case .front: axis = .front
        case .side: axis = .side
        case .surface: break
        case .automatic:
            if let heldView, dot(heldView, camera.back) > 0.92 { return }
            heldView = nil
            let facing = simd_abs(camera.back)
            func strength(_ candidate: Axis) -> Float {
                let base = switch candidate {
                case .floor: facing.y * 1.9
                case .front: facing.z
                case .side: facing.x
                }
                return base + (candidate == axis ? 0.12 : 0)
            }
            axis = [Axis.floor, .front, .side].max { strength($0) < strength($1) }!
        }
    }

    /// Continues along a surface that is parallel to one of the main planes.
    mutating func hold(_ axis: Axis, for camera: OrbitCamera) {
        self.axis = axis
        heldView = camera.back
    }

    /// Moves the plane along its normal until it passes through a point.
    mutating func move(to point: SIMD3<Float>, step: Float = 0) {
        let distance = dot(point, normal)
        origin += normal * ((step > 0 ? (distance / step).rounded() * step : distance) - dot(origin, normal))
    }

    mutating func align(origin: SIMD3<Float>, right: SIMD3<Float>, up: SIMD3<Float>) {
        orientation = .surface
        self.origin = origin
        surface = (right, up)
    }

    var normal: SIMD3<Float> {
        switch orientation == .surface ? nil : axis {
        case .floor: .up
        case .front: .forward
        case .side: .right
        case nil: cross(surface.right, surface.up)
        }
    }

    /// How far the plane is from the middle of the world. Nil on slopes.
    var height: Float? { orientation == .surface ? nil : dot(origin, normal) }

    /// Right and up on the plane as seen from the camera, so that tiles always read correctly.
    func axes(facing camera: OrbitCamera) -> (right: SIMD3<Float>, up: SIMD3<Float>) {
        let front = dot(camera.isOrthographic ? camera.back : camera.position - origin, normal) >= 0
        if orientation == .surface {
            return front ? surface : (-surface.right, surface.up)
        }
        switch axis {
        case .floor: return (.right, front ? -.forward : .forward)
        case .front: return (front ? .right : -.right, .up)
        case .side: return (front ? -.forward : .forward, .up)
        }
    }

    func hit(_ ray: Ray) -> SIMD3<Float>? { ray.distance(toPlaneAt: origin, normal: normal).map(ray.point) }

    /// Position on the plane, measured from the origin along right and up.
    func local(_ point: SIMD3<Float>, facing camera: OrbitCamera) -> SIMD2<Float> {
        let axes = axes(facing: camera)
        return SIMD2(dot(point - origin, axes.right), dot(point - origin, axes.up))
    }

    /// Counterclockwise corners of a rectangle on the plane, starting bottom left.
    func corners(at local: SIMD2<Float>, size: SIMD2<Float>, facing camera: OrbitCamera) -> [SIMD3<Float>] {
        let axes = axes(facing: camera)
        let base = origin + axes.right * local.x + axes.up * local.y
        let across = axes.right * size.x, upward = axes.up * size.y
        return [base, base + across, base + across + upward, base + upward]
    }
}
