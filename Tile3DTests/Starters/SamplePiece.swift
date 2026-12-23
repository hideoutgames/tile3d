import Foundation
import simd
@testable import Tile3D

/// Single pieces as projects of their own. The main menu has pictures of the cloud, and tests place the others.
enum SamplePiece: String, CaseIterable {
    case cloud, crate, barrel, wall, tree, lamp, cat

    var project: Project {
        let name = rawValue.capitalized
        var project = Scene.project(rawValue, [Thing(name, parts(name))])
        project.objects[0].origin = project.objects[0].foot ?? .zero
        if self == .cat { project.teach(name, .sleep, in: rawValue) }
        return project
    }

    private func parts(_ name: String) -> [Thing.Part] {
        switch self {
        case .cloud: [.init(name, Piece.cloud())]
        case .crate: [.init(name, Piece.crate())]
        case .barrel: [.init(name, Piece.barrel())]
        case .wall: [.init(name, Piece.wall())]
        case .tree: [.init(name, Piece.tree(radius: 22, salt: 21))]
        case .lamp: [.init(name, Piece.lamp())]
        case .cat: Piece.cat()
        }
    }
}
