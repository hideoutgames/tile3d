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
    /// The share of the width that panels cover. The scene shrinks into what is left, and `offset` moves it there.
    var coveredWidth: Float = 0
    /// Moves the point of interest away from the middle of the view. At 1 it reaches the edge.
    var offset = SIMD2<Float>.zero
    /// How much more it sees than usual. A picture in a part of the canvas needs that to look the same on every iPad.
    var wideness: Float = 1

    static let fieldOfView: Float = 0.7
    /// So far out, even the largest level is only a dot. Beyond that, numbers get too coarse for a steady picture.
    static let distanceRange: ClosedRange<Float> = 0.5...100_000

    var back: SIMD3<Float> { SIMD3(sin(yaw) * cos(pitch), sin(pitch), cos(yaw) * cos(pitch)) }
    var right: SIMD3<Float> { SIMD3(cos(yaw), 0, -sin(yaw)) }
    var up: SIMD3<Float> { cross(back, right) }
    var position: SIMD3<Float> { target + back * distance }

    /// World units covered by the shorter side of the free part of the view, at the target.
    var visibleLength: Float { 2 * distance * tan(Self.fieldOfView / 2) * wideness }

    /// The field of view belongs to the shorter side, so turning the iPad never cuts off the model.
    private func visibleHeight(aspect: Float) -> Float {
        let free = 1 - coveredHeight, width = aspect * (1 - coveredWidth)
        return visibleLength / min(width / free, 1) / free
    }

    private func visibleHeight(in size: CGSize) -> Float { visibleHeight(aspect: Float(max(size.width, 1) / max(size.height, 1))) }

    // MARK: Moving

    mutating func orbit(by delta: CGPoint) {
        yaw -= Float(delta.x) * 0.006
        pitch = min(max(pitch + Float(delta.y) * 0.006, -.pi / 2 + 0.001), .pi / 2 - 0.001)
    }

    /// Moves the point that the camera circles, so that content follows the fingers.
    ///
    /// The point slides along the floor and never drifts up or down with the tilt of the view. Only a view from the side moves it upward.
    mutating func pan(by delta: CGPoint, in size: CGSize) {
        let scale = visibleHeight(in: size) / Float(max(size.height, 1)), tilt = sin(pitch)
        let ahead = SIMD3<Float>(-sin(yaw), 0, -cos(yaw))
        target -= right * Float(delta.x) * scale
        target += (abs(tilt) > 0.25 ? ahead / tilt : up) * Float(delta.y) * scale
    }

    /// Moves with the picture instead of along the floor, so what fingers move up really gets higher in it.
    mutating func slide(by delta: CGPoint, in size: CGSize) {
        target += (up * Float(delta.y) - right * Float(delta.x)) * visibleHeight(in: size) / Float(max(size.height, 1))
    }

    /// Gets closer to whatever is between two fingers, or farther away from it, and leaves that where it is on the screen.
    mutating func zoom(by factor: Float, around point: CGPoint, in size: CGSize) {
        func place() -> SIMD3<Float>? {
            let ray = ray(through: point, in: size)
            return ray.distance(toPlaneAt: target, normal: back).map(ray.point)
        }
        let old = place()
        zoom(by: factor)
        if let old, let new = place() { target += old - new }
    }

    /// Moves straight toward the point that the camera circles, or away from it.
    mutating func zoom(by factor: Float) {
        distance = min(max(distance / factor, Self.distanceRange.lowerBound), Self.distanceRange.upperBound)
    }

    /// Moves across the ground, relative to where the camera looks.
    mutating func travel(_ direction: SIMD2<Float>) {
        let ahead = SIMD3<Float>(-sin(yaw), 0, -cos(yaw))
        target += (right * direction.x + ahead * direction.y) * distance
    }

    /// Circles the middle of something and shows all of it. More `space` leaves more of its surroundings in view, and
    /// `closest` keeps the camera away from what is tiny.
    mutating func frame(_ bounds: (min: SIMD3<Float>, max: SIMD3<Float>), space: Float = 1.25, closest: Float = 4) {
        target = (bounds.min + bounds.max) / 2
        let radius = simd_distance(bounds.min, bounds.max) / 2
        distance = min(max(radius / sin(Self.fieldOfView / 2) * space, closest), Self.distanceRange.upperBound)
    }

    /// Whether both look at the same from the same place, as far as anybody can tell, no matter how much of the view is covered.
    func hasSamePlace(as other: OrbitCamera) -> Bool { max(simd_distance(target, other.target), simd_distance(position, other.position)) < distance * 1e-3 }

    /// Moves everything into the part of the view that no panel covers, as a share of half its width.
    mutating func stand(aside: Float) { (offset, coveredWidth) = (SIMD2(aside, 0), abs(aside)) }

    // MARK: Projection

    var viewMatrix: simd_float4x4 { .look(from: position, right: right, up: up, back: back) }

    func projectionMatrix(aspect: Float) -> simd_float4x4 {
        let lift = simd_float4x4(translation: SIMD3(offset.x, offset.y + coveredHeight, 0))
        if isOrthographic { return lift * .orthographic(height: visibleHeight(aspect: aspect), aspect: aspect, near: -far, far: far) }
        let fieldOfView = 2 * atan(visibleHeight(aspect: aspect) / 2 / distance)
        return lift * .perspective(fovY: fieldOfView, aspect: aspect, near: near, far: far)
    }

    private var near: Float { max(0.02, distance * 0.01) }
    private var far: Float { distance * 4 + 400 }

    /// The change in clip space depth that equals moving a point all the way to the camera, to first order.
    var depthUnit: Float { isOrthographic ? distance / (2 * far) : near }
    /// How much depth changes with every unit of distance. With perspective, it is for one divided by the distance instead.
    var depthRate: Float { isOrthographic ? 1 / (2 * far) : near }

    func ray(through point: CGPoint, in size: CGSize) -> Ray {
        let x = Float(point.x / max(size.width, 1)) * 2 - 1 - offset.x
        let y = 1 - Float(point.y / max(size.height, 1)) * 2 - coveredHeight - offset.y
        let halfHeight = visibleHeight(in: size) / 2
        let halfWidth = halfHeight * Float(size.width / max(size.height, 1))
        let onPlane = target + right * (x * halfWidth) + up * (y * halfHeight)
        if isOrthographic { return Ray(origin: onPlane + back * (distance * 2 + 200), direction: -back) }
        return Ray(origin: position, direction: simd_normalize(onPlane - position))
    }

    /// The view position of a point in space, or nil when it is behind the camera.
    func project(_ point: SIMD3<Float>, in size: CGSize) -> CGPoint? {
        let local = point - position
        let depth = -dot(local, back)
        guard isOrthographic || depth > 0.01 else { return nil }
        let halfHeight = visibleHeight(in: size) / 2 * (isOrthographic ? 1 : depth / distance)
        let halfWidth = halfHeight * Float(size.width / max(size.height, 1))
        return CGPoint(
            x: CGFloat(1 + dot(local, right) / halfWidth + offset.x) / 2 * size.width,
            y: CGFloat(1 - dot(local, up) / halfHeight - coveredHeight - offset.y) / 2 * size.height)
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
