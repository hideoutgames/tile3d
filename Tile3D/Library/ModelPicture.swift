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
        Renderer.thumbnail(of: project.opened, size: size).map { UIImage(cgImage: $0.cgImage) }
    }
}

private extension Project {
    /// Something that opens is worth more when it is open, so models with a moving layer show the end of the movement.
    var opened: Project {
        guard let clip = clips.first, !hasRig else { return self }
        var project = self
        for (id, matrix) in layerMatrices({ clip.pose(of: .layer($0), at: Double(clip.frameCount)) }) {
            guard let index = project.layerIndex(id) else { continue }
            project.layers[index].mesh.updateVertices(layers[index].mesh.vertices.indices) { _, vertex in vertex.position = matrix.transform(point: vertex.position) }
        }
        return project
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
