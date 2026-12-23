import Foundation
import simd

/// How an engine recognizes the shapes in a file that things bump into. All of them go by names.
nonisolated enum CollisionNaming: Sendable {
    /// Names with an ending that make a body out of a mesh, and take the mesh away.
    case godot
    /// Convex shapes that are called like the mesh that they belong to.
    case unreal
    /// Engines without any rule get meshes whose names say what they are, and that nobody takes for a part of the model.
    case plain
}

extension ModelDestination {
    nonisolated var collisionNaming: CollisionNaming {
        switch self {
        case .godot: .godot
        case .unreal: .unreal
        case .blender, .unity, .haptic: .plain
        }
    }

    /// Whether collisions are a part of the file unless somebody says otherwise. Haptic makes its own from every model.
    nonisolated var takesCollisions: Bool { self != .haptic }
}

nonisolated extension ExportScene {
    /// A shape that things bump into. It has no picture.
    struct Collider: Sendable {
        var name: String
        /// What it moves with. Nil when it stands still in the scene.
        var parent: Target?
        /// Relative to the parent.
        var mesh: Mesh
        /// Whether none of its connected parts has a dent.
        var isConvex: Bool
        var hue: Collision.Hue
        /// Whether the engine leaves the mesh in the scene. It is see-through then.
        var isShown: Bool
    }
}

nonisolated extension Collision.Hue {
    /// The color of the outline, from 0 to 1.
    var color: SIMD3<Double> {
        switch self {
        case .green: SIMD3(0.2, 0.78, 0.35)
        case .blue: SIMD3(0, 0.75, 0.9)
        case .purple: SIMD3(0.69, 0.32, 0.87)
        case .pink: SIMD3(1, 0.18, 0.33)
        case .orange: SIMD3(1, 0.58, 0)
        case .yellow: SIMD3(1, 0.8, 0)
        }
    }

    /// How much of the model is hidden behind a shape.
    static let opacity = 0.25
}

nonisolated extension SceneObject {
    /// Whether there is anything to bump into that is not hidden.
    var hasVisibleCollisions: Bool { isVisible && layers.contains { $0.isVisible && $0.isCollision && !$0.mesh.isEmpty } }
}

nonisolated extension Mesh {
    /// Every connected part as a mesh of its own.
    var separated: [Mesh] {
        let pieces = pieces
        return pieces.count > 1 ? pieces.map { extracting($0) } : [self]
    }

    /// Whether the mesh is a closed shape without any dent.
    var isConvex: Bool {
        // Nobody makes a shape for games out of thousands of tiles, and looking at all of them would take long.
        guard (4...2000).contains(faces.count), let bounds else { return false }
        var sides: [Edge: Int] = [:]
        for face in faces { for edge in face.edges { sides[edge, default: 0] += 1 } }
        guard sides.values.allSatisfy({ $0 == 2 }) else { return false }
        let slack = simd_length(bounds.max - bounds.min) * 0.005, places = vertices.map(\.position)
        return faces.indices.allSatisfy { face in
            let normal = normal(of: face), center = center(of: face)
            return places.allSatisfy { dot($0 - center, normal) <= slack }
        }
    }

    /// Convex shapes that together follow this one.
    var convexParts: [Mesh] {
        guard !isConvex, let sheet = faces.first?.sheet else { return [self] }
        return ConvexParts(faces.indices.map { ConvexParts.Tile(points: positions(of: $0), normal: normal(of: $0)) }).points.map { Mesh(hullAround: $0, sheet: sheet) }
    }
}
