import CoreGraphics
import simd

/// What the camera for pictures looks like in the scene: a small body with a hood that opens toward what it sees, and a finder on top that tells
/// where up is. It is as large on the screen from far away as it is up close.
nonisolated struct CameraMark {
    let camera: PictureCamera
    /// What the canvas is seen through, and how large that is.
    let view: OrbitCamera
    let size: CGSize

    /// Where the back of the body and the end of the hood are, in points in front of the place of the camera.
    private static let ends: (back: Float, front: Float) = (-26, 10)

    /// A block with a rectangle at each end. All lengths are points.
    private struct Block {
        var back: (at: Float, half: SIMD2<Float>)
        var front: (at: Float, half: SIMD2<Float>)
        /// How far its middle is above the middle of the camera.
        var lift: Float = 0
        /// Whether nothing closes its front, so that the inside shows there.
        var isOpen = false
    }

    private static let blocks = [
        Block(back: (ends.back, SIMD2(10, 9)), front: (-3, SIMD2(10, 9))),
        Block(back: (-22, SIMD2(4, 3.6)), front: (-9, SIMD2(4, 3.6)), lift: 12.6),
        Block(back: (-3, SIMD2(4.5, 4.5)), front: (ends.front, SIMD2(11.5, 9.5)), isOpen: true)
    ]

    private var unit: Float { view.unitsPerPoint(at: camera.place, in: size) }

    /// How far a finger is from it, in points.
    func gap(to point: CGPoint) -> CGFloat {
        guard let back = view.project(camera.place(ahead: Self.ends.back * unit), in: size), let front = view.project(camera.place(ahead: Self.ends.front * unit), in: size) else { return .infinity }
        let way = CGVector(dx: front.x - back.x, dy: front.y - back.y), length = way.dx * way.dx + way.dy * way.dy
        let along = length > 0 ? min(max(((point.x - back.x) * way.dx + (point.y - back.y) * way.dy) / length, 0), 1) : 0
        return hypot(back.x + way.dx * along - point.x, back.y + way.dy * along - point.y)
    }

    /// Adds it to the overlay. With a `tint`, it has that color. Otherwise it stands apart from the canvas by day and by night.
    func draw(into overlay: inout SceneOverlay, tint: SIMD4<Float>? = nil, halo: SIMD4<Float>, opacity: Float = 1, onTop: Bool) {
        let axes = OrbitCamera(yaw: camera.yaw, pitch: camera.pitch), unit = unit, viewer = view.directionToViewer(from: camera.place), isDark = halo.x < 0.5
        // As if a lamp was above the viewer and a little to the left.
        let lamp = (viewer - view.right * 0.6 + view.up * 0.9).normalizedOrZero

        func corners(_ block: Block, _ grow: Float) -> [SIMD3<Float>] {
            [(block.back, -grow), (block.front, grow)].flatMap { end, more in
                [SIMD2<Float>(-1, 1), SIMD2(1, 1), SIMD2(1, -1), SIMD2(-1, -1)].map { side in
                    let place = side * (end.half + grow) * unit + SIMD2(0, block.lift * unit)
                    return camera.place(ahead: (end.at + more) * unit) + axes.right * place.x + axes.up * place.y
                }
            }
        }
        /// The sides that can be seen. Nothing of a block is in front of another side of it, so their order does not matter.
        func sides(_ block: Block, _ grow: Float) -> [(corners: [SIMD3<Float>], normal: SIMD3<Float>, isFront: Bool)] {
            let all = corners(block, grow)
            return [[1, 0, 3, 2], [4, 5, 6, 7], [0, 1, 5, 4], [2, 3, 7, 6], [1, 2, 6, 5], [3, 0, 4, 7]].enumerated().compactMap { index, side in
                let points = side.map { all[$0] }, normal = cross(points[1] - points[0], points[2] - points[0]).normalizedOrZero
                return dot(normal, view.directionToViewer(from: points[0])) > 0 ? (points, normal, index == 1) : nil
            }
        }
        for (grow, color) in [(Float(3.4), SIMD4(1 - halo.x, 1 - halo.y, 1 - halo.z, 0.22)), (2, halo)] {
            for block in Self.blocks { for side in sides(block, grow) { overlay.fill(side.corners, color.opacity(opacity), onTop: onTop) } }
        }
        // What is farther away comes first.
        func distance(_ block: Block) -> Float { dot(camera.place(ahead: (block.back.at + block.front.at) / 2 * unit) + axes.up * block.lift * unit, viewer) }
        for block in Self.blocks.sorted(by: { distance($0) < distance($1) }) {
            for side in sides(block, 0) {
                let light = max(dot(side.normal, lamp), 0), gray: Float = isDark ? 0.5 + 0.42 * light : 0.14 + 0.34 * light
                var color = tint.map { SIMD4($0.x, $0.y, $0.z, 1) * SIMD4(SIMD3(repeating: 0.6 + 0.4 * light), 1) } ?? SIMD4(gray, gray, gray * 1.04, 1)
                if block.isOpen, side.isFront { color = SIMD4(color.x * 0.35, color.y * 0.35, color.z * 0.35, 1) }
                overlay.fill(side.corners, color.opacity(opacity), onTop: onTop)
            }
        }
    }
}
