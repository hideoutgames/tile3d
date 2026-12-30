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

    private struct Known {
        /// The last three of each layer, and when somebody has asked for one of them. Lists show the one from a moment ago while somebody drags a
        /// point, and outlines need no smooth light.
        private var layers: [UUID: (entries: [Entry], time: ContinuousClock.Instant)] = [:]
        private var tiles = 0
        private var most = 400_000

        mutating func find(_ id: UUID, _ isRight: (Entry) -> Bool) -> Mesh? {
            guard let found = layers[id]?.entries.first(where: isRight) else { return nil }
            layers[id]?.time = .now
            return found.result
        }

        mutating func add(_ entry: Entry, of id: UUID) {
            let old = layers[id]?.entries ?? [], now = ContinuousClock.now
            layers[id] = ([entry] + old.prefix(2), now)
            tiles += Self.tiles([entry]) - Self.tiles(old.dropFirst(2))
            guard tiles > most else { return }
            // Whatever nobody needs anymore goes, such as a project that was closed. A scene that is on the screen stays, however large it is.
            layers = layers.filter { now - $0.value.time < .seconds(3) }
            tiles = layers.values.reduce(0) { $0 + Self.tiles($1.entries[...]) }
            most = max(400_000, tiles * 2)
        }

        private static func tiles(_ entries: ArraySlice<Entry>) -> Int { entries.reduce(0) { $0 + $1.result.faces.count } }
    }

    private static let known = Mutex(Known())

    static func result(of layer: ModelLayer, _ modifiers: Modifiers, pixel: Float) -> Mesh {
        let mesh = layer.mesh.revision
        if let found = known.withLock({ $0.find(layer.id) { $0.mesh == mesh && $0.modifiers == modifiers && $0.pixel == pixel } }) { return found }
        let isRound = modifiers.smooth > 0 && modifiers.changesShape
        let result = isRound ? layer.visibleMesh(pixel: pixel).smoothed(upTo: Float(modifiers.smooth)) : modifiers.finish(layer.mesh, pixel: pixel)
        known.withLock { $0.add(Entry(mesh: mesh, modifiers: modifiers, pixel: pixel, result: result), of: layer.id) }
        return result
    }
}

nonisolated extension ModelLayer {
    /// Whether modifiers make sense here. Shapes for games stay simple, and tiles of a level are made anew all the time.
    var canBeModified: Bool { !isCollision && !isMade && !isFolder }
    var isModified: Bool { canBeModified && modifiers?.isEmpty == false && !mesh.isEmpty }

    /// The tiles that everybody sees, no matter how smooth they look.
    func visibleMesh(pixel: Float) -> Mesh {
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
        objects[place.object].layers[place.layer].mesh = applied(layer)
        objects[place.object].layers[place.layer].modifiers = modifiers.smooth > 0 ? Modifiers(smooth: modifiers.smooth) : nil
    }

    /// The tiles of a layer with every piece as a tile of its own.
    private func applied(_ layer: ModelLayer) -> Mesh {
        var mesh = layer.visibleMesh(pixel: pixelLength)
        if layer.modifiers?.changesShape == true { mesh.updateFaces { $1.innerSides = 0 } }
        return mesh
    }

    /// What several layers bring along when they become one, without looking different. Modifiers stay when all of them have the same ones.
    /// Otherwise each layer gets its shape for good, and the result is as smooth as the smoothest one.
    func merging(_ layers: [ModelLayer]) -> (meshes: [Mesh], modifiers: Modifiers?) {
        let all = Set(layers.filter { !$0.mesh.isEmpty }.map { $0.modifiers ?? Modifiers() })
        if all.count < 2 { return (layers.map(\.mesh), all.first.flatMap { $0.isEmpty ? nil : $0 }) }
        let smooth = all.map(\.smooth).max()!
        return (layers.map(applied), smooth > 0 ? Modifiers(smooth: smooth) : nil)
    }
}
