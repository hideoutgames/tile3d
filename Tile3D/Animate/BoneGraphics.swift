import CoreGraphics
import simd

/// The look of a bone on the canvas: a slim octahedron that is widest near its joint, always in front of the model.
nonisolated enum BoneGraphics {
    static func draw(
        from head: SIMD3<Float>, to tail: SIMD3<Float>, isSelected: Bool,
        into overlay: inout SceneOverlay, camera: OrbitCamera, size: CGSize, colors: CanvasColors
    ) {
        let length = simd_distance(head, tail)
        guard length > 1e-5 else { return }
        let unit = camera.unitsPerPoint(at: head, in: size)
        let axis = (tail - head) / length
        let side = axis.anyPerpendicular, front = cross(axis, side)
        // Slim at any zoom level, but never too thin to see.
        let radius = min(max(length * 0.09, 3 * unit), 8 * unit)
        let middle = head + axis * min(length * 0.16, 14 * unit)
        let ring = [side, front, -side, -front].map { middle + $0 * radius }

        let color = isSelected ? colors.selection : SIMD4(0.95, 0.95, 0.97, 1)
        let edge = SIMD4<Float>(0, 0, 0, isSelected ? 0.45 : 0.5)
        let light = simd_normalize(camera.up + camera.right * 0.4 + camera.back * 0.6)
        for index in 0..<4 {
            let a = ring[index], b = ring[(index + 1) % 4]
            for corners in [[head, b, a], [tail, a, b]] {
                var normal = cross(corners[1] - corners[0], corners[2] - corners[0]).normalizedOrZero
                if dot(normal, corners[1] - middle) < 0 { normal = -normal }
                guard dot(normal, camera.directionToViewer(from: middle)) > 0 else { continue }
                let shade = 0.74 + 0.26 * max(dot(normal, light), 0)
                overlay.fill(corners, SIMD4(color.xyz * shade, 0.92), onTop: true)
                overlay.outline(corners, edge, width: 1, onTop: true)
            }
        }
    }

    /// Marks the end of a bone that can be dragged.
    static func drawHandle(at point: SIMD3<Float>, isActive: Bool, into overlay: inout SceneOverlay, colors: CanvasColors) {
        overlay.point(point, isActive ? colors.selection : .white, size: 15, border: colors.accent, borderWidth: 3, onTop: true)
    }
}
