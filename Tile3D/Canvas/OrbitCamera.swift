import CoreGraphics
import simd

/// A camera that circles a point of interest.
nonisolated struct OrbitCamera: Sendable, Equatable {
    var target = SIMD3<Float>(0, 0.5, 0)
    /// Horizontal angle. Zero looks along negative z.
    var yaw: Float = 0.6
    var pitch: Float = 0.5
    var distance: Float = 12
    var isOrthographic = false
    /// The share of the view that a panel along the bottom covers. The scene shrinks into the free part above it.
    var coveredHeight: Float = 0

    static let fieldOfView: Float = 0.7
    static let distanceRange: ClosedRange<Float> = 0.5...400

    var back: SIMD3<Float> { SIMD3(sin(yaw) * cos(pitch), sin(pitch), cos(yaw) * cos(pitch)) }
    var right: SIMD3<Float> { SIMD3(cos(yaw), 0, -sin(yaw)) }
    var up: SIMD3<Float> { cross(back, right) }
    var position: SIMD3<Float> { target + back * distance }

    /// World units covered by the shorter side of the free part of the view, at the target.
    var visibleLength: Float { 2 * distance * tan(Self.fieldOfView / 2) }

    /// The field of view belongs to the shorter side, so turning the iPad never cuts off the model.
    private func visibleHeight(aspect: Float) -> Float {
        let free = 1 - coveredHeight
        return visibleLength / min(aspect / free, 1) / free
    }

    private func visibleHeight(in size: CGSize) -> Float { visibleHeight(aspect: Float(max(size.width, 1) / max(size.height, 1))) }

    // MARK: Moving

    mutating func orbit(by delta: CGPoint) {
        yaw -= Float(delta.x) * 0.006
        pitch = min(max(pitch + Float(delta.y) * 0.006, -.pi / 2 + 0.001), .pi / 2 - 0.001)
    }

    /// Moves the camera so that content follows the fingers.
    mutating func pan(by delta: CGPoint, in size: CGSize) {
        let scale = visibleHeight(in: size) / Float(max(size.height, 1))
        target += (right * -Float(delta.x) + up * Float(delta.y)) * scale
    }

    mutating func zoom(by factor: Float, toward point: CGPoint, in size: CGSize) {
        let before = pointOnTargetPlane(point, in: size)
        distance = min(max(distance / factor, Self.distanceRange.lowerBound), Self.distanceRange.upperBound)
        target += before - pointOnTargetPlane(point, in: size)
    }

    /// Moves across the ground, relative to where the camera looks.
    mutating func travel(_ direction: SIMD2<Float>) {
        let ahead = SIMD3<Float>(-sin(yaw), 0, -cos(yaw))
        target += (right * direction.x + ahead * direction.y) * distance
    }

    mutating func frame(_ bounds: (min: SIMD3<Float>, max: SIMD3<Float>)) {
        target = (bounds.min + bounds.max) / 2
        let radius = max(simd_distance(bounds.min, bounds.max) / 2, 1)
        distance = min(max(radius / sin(Self.fieldOfView / 2) * 1.25, 4), Self.distanceRange.upperBound)
    }

    // MARK: Projection

    var viewMatrix: simd_float4x4 { .look(from: position, right: right, up: up, back: back) }

    func projectionMatrix(aspect: Float) -> simd_float4x4 {
        let lift = simd_float4x4(translation: SIMD3(0, coveredHeight, 0))
        if isOrthographic { return lift * .orthographic(height: visibleHeight(aspect: aspect), aspect: aspect, near: -far, far: far) }
        let fieldOfView = 2 * atan(visibleHeight(aspect: aspect) / 2 / distance)
        return lift * .perspective(fovY: fieldOfView, aspect: aspect, near: near, far: far)
    }

    private var near: Float { max(0.02, distance * 0.01) }
    private var far: Float { distance * 4 + 400 }

    /// The change in clip space depth that equals moving a point all the way to the camera, to first order.
    var depthUnit: Float { isOrthographic ? distance / (2 * far) : near }

    func ray(through point: CGPoint, in size: CGSize) -> Ray {
        let x = Float(point.x / max(size.width, 1)) * 2 - 1
        let y = 1 - Float(point.y / max(size.height, 1)) * 2 - coveredHeight
        let halfHeight = visibleHeight(in: size) / 2
        let halfWidth = halfHeight * Float(size.width / max(size.height, 1))
        let onPlane = target + right * (x * halfWidth) + up * (y * halfHeight)
        if isOrthographic { return Ray(origin: onPlane + back * (distance * 2 + 200), direction: -back) }
        return Ray(origin: position, direction: simd_normalize(onPlane - position))
    }

    private func pointOnTargetPlane(_ point: CGPoint, in size: CGSize) -> SIMD3<Float> {
        let ray = ray(through: point, in: size)
        return ray.distance(toPlaneAt: target, normal: back).map(ray.point) ?? target
    }

    /// The view position of a point in space, or nil when it is behind the camera.
    func project(_ point: SIMD3<Float>, in size: CGSize) -> CGPoint? {
        let local = point - position
        let depth = -dot(local, back)
        guard isOrthographic || depth > 0.01 else { return nil }
        let halfHeight = visibleHeight(in: size) / 2 * (isOrthographic ? 1 : depth / distance)
        let halfWidth = halfHeight * Float(size.width / max(size.height, 1))
        return CGPoint(
            x: CGFloat(dot(local, right) / halfWidth + 1) / 2 * size.width,
            y: CGFloat(1 - dot(local, up) / halfHeight - coveredHeight) / 2 * size.height)
    }

    /// World units per point on screen at a place in the scene.
    func unitsPerPoint(at point: SIMD3<Float>, in size: CGSize) -> Float {
        let depth = isOrthographic ? distance : max(-dot(point - position, back), 0.01)
        return visibleHeight(in: size) / Float(max(size.height, 1)) * depth / distance
    }

    /// Direction that points from a place toward the viewer.
    func directionToViewer(from point: SIMD3<Float>) -> SIMD3<Float> {
        isOrthographic ? back : (position - point).normalizedOrZero
    }
}
