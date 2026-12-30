import Foundation
import simd

/// What the object brush puts down, and how much one copy differs from the next.
struct ObjectStamp: Codable, Equatable {
    /// Something to make copies of.
    enum Source: Codable, Hashable {
        case object(UUID)
        /// A file in the library, by its name.
        case library(String)
    }

    enum Turn: String, CaseIterable, Codable, Identifiable {
        case none, quarters, free

        var id: Self { self }

        var title: LocalizedStringResource {
            switch self {
            case .none: "None"
            case .quarters: "90°"
            case .free: "Any"
            }
        }
    }

    /// The first copy of a file, which is the one that all others are made from. It was turned and scaled by chance like them.
    struct Original: Codable, Equatable {
        var object: UUID
        var angle: Float
        var scale: Float
    }

    /// What is painted with. Several of them are mixed.
    var sources: [Source] = []
    /// Choosing something adds it to the others.
    var mixes = false
    /// By the name of the file.
    var originals: [String: Original] = [:]
    var turn = Turn.free
    /// How much larger or smaller a copy may be, as a share of its size.
    var variation = 0.2
    /// How far copies stay apart. At 1, two of them just do not touch.
    var spacing = 1.0
    /// Copies follow every change of the others.
    var isLinked = true

    static let variations = 0.0...0.6
    static let spacings = 0.4...3.0

    /// Whether every copy looks exactly like the first one, so that it can stand on the grid like something that is placed by hand.
    var isExact: Bool { turn != .free && variation < 0.01 }
    /// Whether copies are turned or scaled by chance.
    var varies: Bool { turn != .none || variation >= 0.01 }
}

/// Copies that are being put down with one drag.
struct StampStroke {
    /// Where the finger was last.
    var last: CanvasTouch
    /// Where something stands already, and how much room it takes.
    var taken: [(place: SIMD3<Float>, radius: Float)]
    /// What the next copy will be, chosen in advance, so that its preview tells the truth.
    var next: StampPlan
}

/// One copy before it is put down.
struct StampPlan {
    var source: ObjectStamp.Source
    var angle: Float
    var scale: Float
}

nonisolated extension Project {
    /// The room that an object takes up on the ground, as the radius of a circle around the point that it stands on.
    func standingRadius(of object: SceneObject) -> Float {
        guard let bounds = object.bounds else { return 0.5 }
        return max(bounds.max.x - bounds.min.x, bounds.max.z - bounds.min.z) / 2
    }

    /// The first surface below a finger that something can stand on. Some objects are looked through, because nobody plants a tree on
    /// top of another one.
    func ground(_ ray: Ray, ignoring ignored: Set<UUID>) -> SIMD3<Float>? {
        var best: (distance: Float, normal: SIMD3<Float>)?
        for object in objects where object.isVisible && !ignored.contains(object.id) {
            for layer in object.layers where layer.isShown {
                guard let hit = layer.mesh.hit(ray), hit.distance < best?.distance ?? .infinity else { continue }
                let normal = layer.mesh.normal(of: hit.face)
                best = (hit.distance, dot(normal, ray.direction) > 0 ? -normal : normal)
            }
        }
        if let best { return best.normal.y > 0.35 ? ray.point(at: best.distance) : nil }
        guard let distance = ray.distance(toPlaneAt: .zero, normal: .up) else { return nil }
        let point = ray.point(at: distance)
        return SIMD3(point.x, 0, point.z)
    }

    /// Puts a copy of an object somewhere, and leaves the object in hand alone. Returns the id of the copy.
    mutating func stamp(_ id: UUID, at place: SIMD3<Float>, angle: Float, scale: Float, isLinked: Bool) -> UUID? {
        if isLinked { prepareLink(of: id) }
        guard let index = objectIndex(id) else { return nil }
        let active = activeObjectID, original = objects[index]
        var copy = original.copied(named: freeObjectName(like: original.name))
        if !isLinked { copy.unlink() }
        (copy.sinceCopy, copy.isVisible) = (nil, true)
        copy.transform(by: simd_float4x4(translation: place, rotation: simd_quatf(angle: angle, axis: .up), scale: SIMD3(repeating: scale)) * simd_float4x4(translation: -original.origin), .stretches)
        add(copy, after: id)
        activeObjectID = active
        return copy.id
    }
}
