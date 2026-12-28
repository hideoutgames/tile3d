import Foundation
import simd
import Synchronization

/// What happens to the tiles of a layer before anybody sees them. The tiles that people work on stay as they are.
nonisolated struct Modifiers: Codable, Hashable, Sendable {
    /// Tiles that meet at no more than this angle look like one surface, in degrees. With 0 every tile is flat.
    var smooth = 0
    /// How wide the strips are that take the place of sharp edges, in pixels of a sheet.
    var bevel = 0
    /// How many strips go around each edge. More of them make it round.
    var segments = 1
    /// How often everything is divided and rounded.
    var rounds = 0

    static let angles = 0...180
    static let bevels = 0...16
    static let segmentCounts = 1...4
    static let roundCounts = 0...3

    /// Whether everything looks the way it was built.
    var isEmpty: Bool { smooth == 0 && !changesShape }
    /// Whether there are other tiles than those that people work on. How smooth they look is no part of the shape.
    var changesShape: Bool { bevel > 0 || rounds > 0 }

    /// Rounding makes four tiles out of each, so a large model stops before it gets too slow to work with.
    private static let mostTiles = 80_000
    /// Tiles that meet at a flatter angle than this are one surface that somebody has bent, and no edge.
    private static let edge: Float = 31

    func finish(_ mesh: Mesh, pixel: Float) -> Mesh {
        var result = mesh
        if bevel > 0, let next = result.beveled(result.sharpEdges(from: Self.edge, to: 170), by: Float(bevel) * pixel, segments: segments) { result = next.mesh }
        for _ in 0..<rounds where result.faces.count * 4 <= Self.mostTiles { result = result.rounded() }
        return smooth > 0 ? result.smoothed(upTo: Float(smooth)) : result
    }
}

nonisolated extension Modifiers {
    /// Values from a later version may be out of range.
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        func value(_ key: CodingKeys, _ range: ClosedRange<Int>) -> Int { min(max((try? container.decode(Int.self, forKey: key)) ?? range.lowerBound, range.lowerBound), range.upperBound) }
        self.init(smooth: value(.smooth, Self.angles), bevel: value(.bevel, Self.bevels), segments: value(.segments, Self.segmentCounts), rounds: value(.rounds, Self.roundCounts))
    }
}

/// Remembers finished meshes, because the canvas, the lists and the files all ask for the same ones.
nonisolated enum FinishedMeshes {
    private struct Entry {
        var mesh: Revision
        var modifiers: Modifiers
        var pixel: Float
        var result: Mesh
    }

    /// The last three of each layer. Lists show the one from a moment ago while somebody drags a point, and outlines need no smooth light.
    private static let known = Mutex<[UUID: [Entry]]>([:])

    static func result(of layer: ModelLayer, _ modifiers: Modifiers, pixel: Float) -> Mesh {
        let found = known.withLock { known in
            known[layer.id]?.first { $0.mesh == layer.mesh.revision && $0.modifiers == modifiers && $0.pixel == pixel }?.result
        }
        if let found { return found }
        let result = modifiers.smooth > 0 && modifiers.changesShape ? layer.shape(pixel: pixel).smoothed(upTo: Float(modifiers.smooth)) : modifiers.finish(layer.mesh, pixel: pixel)
        known.withLock { known in
            if known.count > 2000 { known.removeAll() }
            known[layer.id] = [Entry(mesh: layer.mesh.revision, modifiers: modifiers, pixel: pixel, result: result)] + (known[layer.id] ?? []).prefix(2)
        }
        return result
    }
}

nonisolated extension ModelLayer {
    /// Whether modifiers make sense here. Shapes for games stay simple, and tiles of a level are made anew all the time.
    var canBeModified: Bool { !isCollision && !isMade && !isFolder }
    var isModified: Bool { canBeModified && modifiers?.isEmpty == false && !mesh.isEmpty }

    /// The tiles that everybody sees, no matter how smooth they look.
    func shape(pixel: Float) -> Mesh {
        guard isModified, var modifiers, modifiers.changesShape else { return mesh }
        modifiers.smooth = 0
        return FinishedMeshes.result(of: self, modifiers, pixel: pixel)
    }

    /// The layer the way everybody sees it. Whoever works on single tiles needs them where they are, and still sees how smooth they are.
    func finished(pixel: Float, keepsShape: Bool = false) -> ModelLayer {
        guard isModified, var modifiers else { return self }
        if keepsShape { modifiers = Modifiers(smooth: modifiers.smooth) }
        var result = self
        result.modifiers = nil
        if !modifiers.isEmpty { result.mesh = FinishedMeshes.result(of: self, modifiers, pixel: pixel) }
        return result
    }
}

nonisolated extension Project {
    /// The side of a pixel of a sheet in space.
    var pixelLength: Float { 1 / Float(max(pixelsPerUnit, 1)) }
    var hasModifiers: Bool { objects.contains { $0.layers.contains(where: \.isModified) } }

    /// The project the way everybody sees it. Doing that twice changes nothing. Some layers can keep the shape that people work on.
    func finished(keepingShapeOf isBare: (UUID) -> Bool = { _ in false }) -> Project {
        guard hasModifiers else { return self }
        var result = self
        for object in objects.indices {
            for layer in objects[object].layers.indices where objects[object].layers[layer].isModified {
                let id = objects[object].layers[layer].id
                result.objects[object].layers[layer] = objects[object].layers[layer].finished(pixel: pixelLength, keepsShape: isBare(id))
            }
        }
        return result
    }

    /// Makes ordinary tiles out of whatever the modifiers of a layer have changed about its shape. How smooth it looks stays a modifier, because
    /// no tile would be different for it.
    mutating func applyModifiers(ofLayer id: UUID) {
        guard let place = place(ofLayer: id), case let layer = objects[place.object].layers[place.layer], let modifiers = layer.modifiers, modifiers.changesShape else { return }
        let smooth = modifiers.smooth
        var mesh = layer.shape(pixel: pixelLength)
        // Every piece is a tile of its own from now on.
        mesh.updateFaces { $1.innerSides = 0 }
        objects[place.object].layers[place.layer].mesh = mesh
        objects[place.object].layers[place.layer].modifiers = smooth > 0 ? Modifiers(smooth: smooth) : nil
    }
}
