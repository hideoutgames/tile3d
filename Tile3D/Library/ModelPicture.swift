import SwiftUI
import simd

/// Pictures of models for cards. Each one is drawn once and kept.
@MainActor
enum ModelPicture {
    private static var pictures: [String: UIImage] = [:]

    static func known(_ key: String) -> UIImage? { pictures[key] }

    /// Gives other work a turn before it draws, so that a sheet full of cards opens without a hitch.
    static func image(_ key: String, project: () -> Project?) async -> UIImage? {
        if let known = pictures[key] { return known }
        await Task.yield()
        guard !Task.isCancelled, let project = project(), let image = draw(project, size: 480) else { return nil }
        pictures[key] = image
        return image
    }

    static func draw(_ project: Project, size: Int) -> UIImage? {
        var frame = SceneFrame(project: project, camera: OrbitCamera(), plane: WorkPlane(), colors: CanvasColors(.current))
        if let clip = project.clips.first, !project.hasRig {
            // Something that opens is worth more when it is open.
            frame.apply { clip.pose(of: $0, at: Double(clip.frameCount)) }
        }
        frame.camera.fit(project, poses: frame.layerTransforms)
        return Renderer.pictures?.picture(of: frame, width: size, height: size).map { UIImage(cgImage: $0.cgImage) }
    }
}

extension OrbitCamera {
    /// Fills a view with everything that is visible, as seen from the current angle. `space` is the share of the view
    /// to use, and `shape` is its width divided by its height.
    mutating func fit(_ project: Project, poses: [UUID: simd_float4x4] = [:], space: Float = 0.9, shape: Float = 1) {
        let points = project.layers.filter(\.isVisible).flatMap { layer -> [SIMD3<Float>] in
            let matrix = poses[layer.id]
            return layer.mesh.vertices.map { matrix?.transform(point: $0.position) ?? $0.position }
        }
        guard let first = points.first else { return }
        target = (points.reduce(first, simd_min) + points.reduce(first, simd_max)) / 2
        distance = 10
        // The field of view belongs to the shorter side.
        let slope = tan(Self.fieldOfView / 2) * space, slopes = SIMD2(max(shape, 1), max(1 / shape, 1)) * slope
        for _ in 0..<6 {
            var low = SIMD2<Float>(repeating: .infinity), high = -low, needed: Float = 0.5
            for point in points {
                let local = point - target, depth = dot(local, back)
                let place = SIMD2(dot(local, right), dot(local, up))
                needed = max(needed, (simd_abs(place) / slopes).max() + depth)
                let seen = place / max(distance - depth, 0.1)
                low = simd_min(low, seen)
                high = simd_max(high, seen)
            }
            // Perspective moves the visual middle away from the real one, so the target follows it.
            let middle = (low + high) / 2 * distance
            target += right * middle.x + up * middle.y
            distance = needed
        }
    }
}

extension Project {
    /// A few blocks that show what a sheet is made for. Every block lists its tiles as column and row.
    static func sample(_ base: Project, blocks: [(place: SIMD3<Float>, sheet: Int, top: SIMD2<Int>, side: SIMD2<Int>)]) -> Project {
        var project = base
        var mesh = Mesh()
        for block in blocks where project.sheets.indices.contains(block.sheet) {
            let sheet = project.sheets[block.sheet], length = project.tileLength(of: sheet)
            mesh.addBlock(at: block.place * length, size: length, uv: { side in
                let tile = side == .top ? block.top : block.side
                return TileBrush(area: PixelRect(x: tile.x, y: tile.y, width: 1, height: 1)).corners(for: .front, tileSize: sheet.tileSize)
            }, sheet: sheet.id)
        }
        project.layers[0].mesh = mesh
        return project
    }
}
