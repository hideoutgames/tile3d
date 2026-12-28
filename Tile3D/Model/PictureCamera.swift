import CoreGraphics
import Foundation
import simd

/// Where pictures, videos and sprites of a project are taken from. Every project has exactly one.
nonisolated struct PictureCamera: Equatable, Sendable {
    /// What it looks at and circles. That is always in the middle of the picture.
    var target: SIMD3<Float>
    var yaw: Float
    var pitch: Float
    var distance: Float
    var isOrthographic = false
    /// How much the shorter side of the picture shows at the target, for every unit of distance.
    var width = PictureCamera.usualWidth
    /// Whether the app chose how close it is. It goes on with that when the model or the shape of the picture changes.
    var isFitted = true
    /// Whether its mark shows in the scene.
    var isVisible = true

    /// A little less than a phone sees. That way it stands close to a model, has all of it in the picture, and does not bend it.
    static let usualWidth: Float = 0.86

    /// The one that every project starts with. It looks at the model a little more from the front than the canvas does, so it can be seen there right
    /// beside the first cube. The sun of pictures comes from the left, and from this side it shines on the front.
    static let first = PictureCamera(target: SIMD3(0, 0.5, 0), yaw: 0.35, pitch: 0.45, distance: 5)

    // MARK: Moving

    var place: SIMD3<Float> { target + back * distance }
    private var back: SIMD3<Float> { SIMD3(sin(yaw) * cos(pitch), sin(pitch), cos(yaw) * cos(pitch)) }
    /// A place in the middle of the picture.
    func place(ahead distance: Float) -> SIMD3<Float> { place - back * distance }

    /// Looks at something from a place.
    mutating func look(at target: SIMD3<Float>, from place: SIMD3<Float>) {
        let way = place - target, length = simd_length(way), range = OrbitCamera.distanceRange
        guard length > 1e-3 else { return }
        self.target = target
        // Straight from above, any side could be up, so it keeps the one that it had.
        if simd_length(SIMD2(way.x, way.z)) > length * 0.001 { yaw = atan2(way.x, way.z) }
        pitch = min(max(asin(min(max(way.y / length, -1), 1)), -.pi / 2 + 0.001), .pi / 2 - 0.001)
        distance = min(max(length, range.lowerBound), range.upperBound)
        isFitted = false
    }

    /// Moves back and sideways until some points fill the picture, with a little room around them.
    mutating func fit(_ points: [SIMD3<Float>], around middle: SIMD3<Float>, aspect: CGFloat) {
        width = Self.usualWidth
        let size = CGSize(width: 600 * aspect, height: 600), area = CGRect(origin: .zero, size: size)
        var camera = view(in: area, of: size)
        camera.compose(points, around: middle, in: area.insetBy(dx: size.width * 0.1, dy: size.height * 0.1), of: size)
        (target, distance, isFitted) = (camera.target, camera.distance, true)
    }
}

// MARK: On a canvas

nonisolated extension PictureCamera {
    /// The camera of a canvas that shows the picture in an area. What it looks at has to be in the middle of that.
    init(_ camera: OrbitCamera, area: CGRect, in size: CGSize) {
        (target, yaw, pitch, distance, isOrthographic) = (camera.target, camera.yaw, camera.pitch, camera.distance, camera.isOrthographic)
        width = camera.visibleLength / camera.distance * Self.share(of: area, in: size)
    }

    /// Shows exactly this picture in an area of a canvas, however large both are.
    func view(in area: CGRect, of size: CGSize) -> OrbitCamera {
        var camera = OrbitCamera(target: target, yaw: yaw, pitch: pitch, distance: distance, isOrthographic: isOrthographic)
        camera.wideness = width * distance / camera.visibleLength / Self.share(of: area, in: size)
        camera.offset = SIMD2(Float(area.midX / max(size.width, 1)) * 2 - 1, 1 - Float(area.midY / max(size.height, 1)) * 2)
        return camera
    }

    private static func share(of area: CGRect, in size: CGSize) -> Float { Float(max(min(area.width, area.height), 1) / max(min(size.width, size.height), 1)) }

    /// Whether two of them take the same picture, as far as anybody can tell.
    func isClose(to other: PictureCamera) -> Bool {
        isOrthographic == other.isOrthographic && isFitted == other.isFitted && isVisible == other.isVisible && simd_distance(target, other.target) < distance * 1e-4
            && abs(yaw - other.yaw) < 1e-4 && abs(pitch - other.pitch) < 1e-4 && abs(distance / other.distance - 1) < 1e-4 && abs(width / other.width - 1) < 1e-4
    }

    /// Whether both are in the same place, no matter whether they show.
    func hasSamePlace(as other: PictureCamera?) -> Bool {
        guard var other else { return false }
        other.isVisible = isVisible
        return self == other
    }
}

nonisolated extension PictureCamera: Codable {
    /// Only a camera that somebody has hidden is marked. Older files say `isVisible` instead, which was false for nearly all of them, so nothing
    /// reads that anymore.
    private enum CodingKeys: String, CodingKey { case target, yaw, pitch, distance, isOrthographic, width, isFitted, isHidden }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self), range = OrbitCamera.distanceRange
        target = try container.decode(SIMD3<Float>.self, forKey: .target)
        yaw = try container.decode(Float.self, forKey: .yaw)
        pitch = min(max(try container.decode(Float.self, forKey: .pitch), -.pi / 2 + 0.001), .pi / 2 - 0.001)
        distance = min(max(try container.decode(Float.self, forKey: .distance), range.lowerBound), range.upperBound)
        isOrthographic = try container.decodeIfPresent(Bool.self, forKey: .isOrthographic) ?? false
        let width = try container.decodeIfPresent(Float.self, forKey: .width) ?? Self.usualWidth
        self.width = width.isFinite && width > 0.001 ? width : Self.usualWidth
        isFitted = try container.decodeIfPresent(Bool.self, forKey: .isFitted) ?? true
        isVisible = try container.decodeIfPresent(Bool.self, forKey: .isHidden) != true
        // It used to begin right where the canvas does, in front of everything. Nobody has turned that one.
        let start = OrbitCamera()
        if isFitted, yaw == start.yaw, pitch == start.pitch { (yaw, pitch) = (Self.first.yaw, Self.first.pitch) }
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(target, forKey: .target)
        try container.encode(yaw, forKey: .yaw)
        try container.encode(pitch, forKey: .pitch)
        try container.encode(distance, forKey: .distance)
        try container.encode(isOrthographic, forKey: .isOrthographic)
        try container.encode(width, forKey: .width)
        try container.encode(isFitted, forKey: .isFitted)
        if !isVisible { try container.encode(true, forKey: .isHidden) }
    }
}
