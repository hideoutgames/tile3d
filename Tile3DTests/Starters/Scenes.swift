import Foundation
import simd
@testable import Tile3D

/// One object of a scene. Its parts are built around the point that it stands on.
struct Thing {
    struct Part {
        var name: String
        var shape: Sculptor
        /// The point that the part turns around when it moves on its own.
        var hinge: SIMD3<Float>?
        /// The part that it moves along with.
        var follows: String?

        init(_ name: String, _ shape: Sculptor, hinge: SIMD3<Float>? = nil, follows: String? = nil) {
            (self.name, self.shape, self.hinge, self.follows) = (name, shape, hinge, follows)
        }

        /// A part that was built around its hinge.
        init(_ name: String, _ shape: Sculptor, at place: SIMD3<Float>) { self.init(name, shape.moved(place), hinge: place) }
    }

    let name: String
    /// In pixels, like everything here.
    let place: SIMD3<Float>
    let parts: [Part]

    init(_ name: String, at place: SIMD3<Float> = .zero, quarters: Int = 0, _ parts: [Part]) {
        (self.name, self.place) = (name, place)
        self.parts = parts.map { part in
            var shape = Sculptor()
            shape.add(part.shape, at: place, quarters: quarters)
            return Part(part.name, shape, hinge: part.hinge.map { Sculptor.turned($0, by: quarters) + place }, follows: part.follows)
        }
    }

    /// Parts that were built where they belong in the scene.
    init(_ name: String, around place: SIMD3<Float>, _ parts: [Part]) {
        self.init(name, at: place, parts.map { part in Part(part.name, part.shape.moved(-place), hinge: part.hinge.map { $0 - place }, follows: part.follows) })
    }

    init(_ name: String, at place: SIMD3<Float> = .zero, quarters: Int = 0, _ shape: Sculptor) {
        self.init(name, at: place, quarters: quarters, [Part(name, shape)])
    }

    /// The lid is a part of its own, so that it can open.
    static func chest(at place: SIMD3<Float>, quarters: Int = 0) -> Thing {
        let chest = Piece.chest()
        return Thing("Chest", at: place, quarters: quarters, [Part("Chest", chest.body), Part("Lid", chest.lid, hinge: SIMD3(0, 9, -6))])
    }
}

extension SceneObject {
    /// Adds a motion that goes around once. `pose` tells where a part is at an angle from 0 to 2 pi. Parts without a pose rest.
    mutating func addLoop(_ name: String, in scene: String, frames: Int = 96, every step: Int = 8, pose: (_ part: String, _ angle: Float) -> Pose?) {
        var clip = Clip(name: name, frameCount: frames, framesPerSecond: 24)
        clip.id = UUID(named: "\(scene) \(self.name) \(name)")
        for layer in layers where pose(layer.name, 0) != nil {
            clip.updateTrack(.layer(layer.id)) { track in
                for frame in stride(from: 0, through: frames, by: step) { track.setKey(Keyframe(frame: frame, pose: pose(layer.name, Float(frame) / Float(frames) * 2 * .pi)!)) }
            }
        }
        clips.append(clip)
    }
}

/// The projects in the template picker.
enum Scene {
    /// The first thing is the one that people start with.
    static func project(_ scene: String, _ things: [Thing]) -> Project {
        var project = Project.tileSet()
        project.objects = things.map { thing in
            var object = SceneObject(name: thing.name, layers: thing.parts.map { part in
                var layer = ModelLayer(name: part.name)
                layer.id = UUID(named: "\(scene) \(thing.name) \(part.name)")
                layer.mesh = part.shape.mesh
                layer.pivot = part.hinge.map { $0 * Sculptor.pixel }
                layer.parent = part.follows.map { UUID(named: "\(scene) \(thing.name) \($0)") }
                return layer
            })
            object.id = UUID(named: "\(scene) \(thing.name)")
            object.origin = thing.place * Sculptor.pixel
            return object
        }
        project.activeObjectID = project.objects[0].id
        return project
    }
}

extension Sculptor {
    /// A picture that stands out one pixel from the wall behind it. `origin` is its bottom left corner.
    mutating func framed(_ origin: Point, right: Point, up: Point, width: Int, height: Int, x: Int, y: Int) {
        let out = cross(right, up), w = right * Float(width), h = up * Float(height)
        quad([origin, origin + w, origin + w + h, origin + h], x: x, y: y, width: width, height: height)
        for (a, b, length) in [(.zero, w, width), (w, w + h, height), (w + h, h, width), (h, .zero, height)] as [(Point, Point, Int)] {
            quad([origin + a - out, origin + b - out, origin + b, origin + a], x: 80, y: 65, width: length, height: 1)
        }
    }
}
