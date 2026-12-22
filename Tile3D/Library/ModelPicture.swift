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
        Renderer.thumbnail(of: project, size: size).map { UIImage(cgImage: $0.cgImage) }
    }
}
