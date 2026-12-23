import CoreGraphics
import simd

/// Where a picture stands in the scene: upright behind the model, or flat below it.
nonisolated struct PictureStand: Codable, Equatable, Sendable {
    /// Where right and up are in the picture. Both follow the axes of the scene.
    var right = SIMD3<Float>.right
    var up = SIMD3<Float>.up
    /// The middle of the lower edge.
    var foot = SIMD3<Float>.zero
    /// Width and height in space.
    var size = SIMD2<Float>(1, 1)

    /// Points at whoever looks at the picture.
    var normal: SIMD3<Float> { cross(right, up) }
    var isFlat: Bool { abs(normal.y) > 0.5 }
    var middle: SIMD3<Float> { foot + up * size.y / 2 }
    /// Where the handle is that moves it closer or away.
    var handle: SIMD3<Float> { isFlat ? middle : foot }

    /// Counterclockwise, from the lower left.
    var corners: [SIMD3<Float>] {
        let half = right * size.x / 2, rise = up * size.y
        return [foot - half, foot + half, foot + half + rise, foot - half + rise]
    }

    /// Whether a camera sees the front. The back shows nothing, because it would only be in the way of the model.
    func faces(_ camera: OrbitCamera) -> Bool { dot(camera.isOrthographic ? camera.back : camera.position - foot, normal) > 0 }

    /// Where a ray meets the picture, from 0 to 1 to the right and down.
    func hit(_ ray: Ray) -> (share: SIMD2<Float>, distance: Float)? {
        guard let distance = ray.distance(toPlaneAt: foot, normal: normal) else { return nil }
        let place = ray.point(at: distance) - foot
        let share = SIMD2(dot(place, right) / size.x + 0.5, 1 - dot(place, up) / size.y)
        return all(share .>= 0) && all(share .<= 1) ? (share, distance) : nil
    }
}

// MARK: Placing

nonisolated extension PictureStand {
    enum Direction: Hashable, CaseIterable, Sendable { case front, side, floor }

    var direction: Direction { isFlat ? .floor : abs(normal.z) > 0.5 ? .front : .side }
    var bounds: (min: SIMD3<Float>, max: SIMD3<Float>) { (corners.reduce(foot, simd_min), corners.reduce(foot, simd_max)) }

    /// Shows a chosen side of the model, from the half of the scene that a camera is in.
    init(_ direction: Direction, facing camera: OrbitCamera) {
        let view = switch direction {
        case .front: OrbitCamera(yaw: cos(camera.yaw) < -0.01 ? .pi : 0, pitch: 0)
        case .side: OrbitCamera(yaw: sin(camera.yaw) < -0.01 ? -.pi / 2 : .pi / 2, pitch: 0)
        case .floor: OrbitCamera(yaw: camera.yaw, pitch: .pi / 2)
        }
        self.init(facing: view)
    }

    /// Faces a camera as straight as the axes of the scene allow. Most things are built standing, so a picture only lies
    /// down for a view that comes from high above.
    init(facing camera: OrbitCamera) {
        func closest(to way: SIMD3<Float>) -> SIMD3<Float> {
            let size = simd_abs(way), axis = size.y > max(size.x, size.z) ? 1 : size.x > size.z ? 0 : 2
            var result = SIMD3<Float>.zero
            result[axis] = way[axis] < 0 ? -1 : 1
            return result
        }
        let normal = closest(to: camera.back * SIMD3(1, 0.7, 1))
        if normal.y == 0 {
            (right, up) = (cross(.up, normal), .up)
        } else {
            right = closest(to: camera.right)
            up = cross(normal, right)
        }
    }

    /// Puts it on the floor behind a model, or in the middle of an empty scene. A flat one goes below the model. When it is so small that
    /// nobody could see it there, it goes next to the model instead.
    mutating func settle(behind model: (min: SIMD3<Float>, max: SIMD3<Float>)?, gap: Float = 1) {
        let model = model ?? (.zero, .zero), normal = normal, middle = (model.min + model.max) / 2, room = covering(model)
        foot = middle + normal * (min(dot(model.min, normal), dot(model.max, normal)) - dot(middle, normal))
        if isFlat { foot -= up * size.y / 2 } else { foot.y = 0 }
        if size.x < room.x, size.y < (isFlat ? room.y : model.max.y) { foot -= right * (room.x / 2 + gap + size.x / 2) }
    }

    /// Moves it by less than a pixel, so that its own pixels lie on those of the tiles.
    mutating func align(to pixel: Float) {
        for (way, edge) in [(right, dot(foot, right) - size.x / 2), (up, dot(foot, up))] { foot += way * ((edge / pixel).rounded() * pixel - edge) }
    }

    /// The width and height that cover a model from here.
    func covering(_ model: (min: SIMD3<Float>, max: SIMD3<Float>)) -> SIMD2<Float> {
        let length = model.max - model.min
        return SIMD2(abs(dot(length, right)), abs(dot(length, up)))
    }
}

// MARK: Dragging

/// A finger that moves or scales a picture in the scene.
nonisolated struct PictureGrip: Sendable {
    enum Handle: Equatable, Sendable {
        /// Moves the picture without changing how far away it is.
        case picture
        /// Moves it toward the viewer or away.
        case depth
        case corner(Int)
    }

    var handle: Handle
    var start: Ray
    /// The picture before it was dragged.
    var stand: PictureStand
    /// The size of a pixel on a tile, which everything moves by.
    var pixel: Float
    /// Whole tiles are good heights.
    var tile: Float
    /// The width at which a pixel of the picture is as large as one on a tile, if people can tell its pixels apart.
    var exactWidth: Float?
    /// The space that the model takes up. Its middle and its sides are good places.
    var model: (min: SIMD3<Float>, max: SIMD3<Float>)?

    /// The picture after the finger has moved on. It holds on to good places that are within reach.
    func moved(to ray: Ray, reach: Float) -> PictureStand {
        var result = stand
        switch handle {
        case .picture:
            guard let a = point(start), let b = point(ray) else { return stand }
            let left = dot(stand.foot + b - a, stand.right) - stand.size.x / 2, low = dot(stand.foot + b - a, stand.up)
            let x = held(left, by: marks(along: stand.right, \.middle).map { $0 - stand.size.x / 2 }, reach)
            let y = held(low, by: stand.isFlat ? marks(along: stand.up, \.middle).map { $0 - stand.size.y / 2 } : [0], reach)
            result.foot += stand.right * (x + stand.size.x / 2 - dot(stand.foot, stand.right)) + stand.up * (y - dot(stand.foot, stand.up))
        case .depth:
            let way = stand.normal, now = dot(stand.foot, way)
            guard let a = start.parameter(alongAxis: way, through: stand.handle), let b = ray.parameter(alongAxis: way, through: stand.handle) else { return stand }
            result.foot += way * (held(now + b - a, by: marks(along: way, \.middle) + marks(along: way, \.low) + marks(along: way, \.high), reach) - now)
        case .corner(let index):
            // Upright pictures stay on the floor while they grow, and flat ones around their middle.
            let anchor = stand.isFlat ? stand.middle : stand.foot, way = stand.corners[index] - anchor, length = simd_length_squared(way)
            guard let a = point(start), let b = point(ray), length > 0 else { return stand }
            let factor = max(1 + dot(b - a, way) / length, 0.01), slack = reach / length.squareRoot()
            result.size = stand.size * max(good(factor, within: slack), pixel / stand.size.max())
            if stand.isFlat { result.foot = anchor - stand.up * result.size.y / 2 }
        }
        return result
    }

    private func point(_ ray: Ray) -> SIMD3<Float>? { ray.distance(toPlaneAt: stand.foot, normal: stand.normal).map(ray.point) }

    private struct Range {
        var low: Float
        var high: Float
        var middle: Float { (low + high) / 2 }
    }

    /// The middle of the scene, and a place of the model.
    private func marks(along way: SIMD3<Float>, _ place: KeyPath<Range, Float>) -> [Float] {
        guard let model else { return [0] }
        let a = dot(model.min, way), b = dot(model.max, way)
        return [0, Range(low: min(a, b), high: max(a, b))[keyPath: place]]
    }

    /// The closest mark within reach, or else whole pixels.
    private func held(_ value: Float, by marks: [Float], _ reach: Float) -> Float {
        if let mark = marks.min(by: { abs($0 - value) < abs($1 - value) }), abs(mark - value) < reach { return mark }
        return (value / pixel).rounded() * pixel
    }

    /// The closest factor that gives the picture a good size: pixels that match those on tiles, or else a height of whole tiles.
    private func good(_ factor: Float, within slack: Float) -> Float {
        var marks = [((stand.size.y * factor) / tile).rounded() * tile / stand.size.y]
        if let exactWidth {
            let times = stand.size.x * factor / exactWidth
            marks = [(times < 1 ? 1 / (1 / times).rounded() : times.rounded()) * exactWidth / stand.size.x]
        }
        return marks.first { $0 > 0 && abs($0 - factor) < slack } ?? factor
    }
}
