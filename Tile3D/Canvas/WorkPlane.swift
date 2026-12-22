import simd

/// The grid that new tiles are drawn on. It only moves when someone moves it.
nonisolated struct WorkPlane: Sendable, Equatable {
    enum Orientation: String, CaseIterable, Sendable {
        case floor, front, side
        /// Follows the surface of a chosen tile.
        case surface
    }

    var orientation = Orientation.floor
    /// A corner of a cell on the plane.
    var origin = SIMD3<Float>.zero
    private var surface: (right: SIMD3<Float>, up: SIMD3<Float>) = (.right, .up)

    init(_ orientation: Orientation = .floor) { self.orientation = orientation }

    /// A plane that lies on a surface. Straight ones keep to the grid of the world.
    init(facing normal: SIMD3<Float>, through point: SIMD3<Float>) {
        let size = simd_abs(normal)
        if size.max() > 0.999 {
            self.init(size.y > 0.9 ? .floor : size.z > 0.9 ? .front : .side)
            move(to: point)
        } else {
            self.init(.surface)
            origin = point
            surface = Mesh.surfaceAxes(normal: normal)
        }
    }

    static func == (a: WorkPlane, b: WorkPlane) -> Bool {
        a.orientation == b.orientation && a.origin == b.origin && a.surface == b.surface
    }

    /// Moves the plane along its normal until it passes through a point.
    mutating func move(to point: SIMD3<Float>, step: Float = 0) {
        let distance = dot(point, normal)
        origin += normal * ((step > 0 ? (distance / step).rounded() * step : distance) - dot(origin, normal))
    }

    var normal: SIMD3<Float> {
        switch orientation {
        case .floor: .up
        case .front: .forward
        case .side: .right
        case .surface: cross(surface.right, surface.up)
        }
    }

    /// How far the plane is from the middle of the world.
    var height: Float { dot(origin, normal) }

    /// Right and up on the plane as seen from the camera, so that tiles always read correctly.
    func axes(facing camera: OrbitCamera) -> (right: SIMD3<Float>, up: SIMD3<Float>) {
        let front = dot(camera.isOrthographic ? camera.back : camera.position - origin, normal) >= 0
        switch orientation {
        case .floor: return (.right, front ? -.forward : .forward)
        case .front: return (front ? .right : -.right, .up)
        case .side: return (front ? -.forward : .forward, .up)
        case .surface: return front ? surface : (-surface.right, surface.up)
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
