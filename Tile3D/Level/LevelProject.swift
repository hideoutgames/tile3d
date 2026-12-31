import Foundation
import simd

nonisolated extension ModelLayer {
    /// Whether the app makes the tiles of this layer itself, so that nobody else can change them.
    var isMade: Bool { level != nil || collision?.followsLevel == true }
}

nonisolated extension SceneObject {
    var isLevel: Bool { layers.contains { $0.level != nil } }

    /// The layers of a level that lie on each other, by number, the lowest first. Those that somebody has moved away from the others lie on nothing.
    var levelStacks: [[Int]] {
        var stacks: [[Int]] = []
        for index in layers.indices {
            guard let map = layers[index].level else { continue }
            if let stack = stacks.firstIndex(where: { LevelStack.fits(map, on: layers[$0[0]].level!) }) { stacks[stack].append(index) } else { stacks.append([index]) }
        }
        return stacks
    }

    func levelStack(_ indices: [Int]) -> LevelStack {
        LevelStack(maps: indices.map { layers[$0].level! }, hidden: Set(indices.indices.filter { !layers[indices[$0]].isVisible }))
    }

    /// The layers that a layer lies on, with itself, and which of them it is.
    func levelStack(around id: UUID) -> (stack: LevelStack, layer: Int, ids: [UUID])? {
        guard let index = layers.firstIndex(where: { $0.id == id && $0.level != nil }), let indices = levelStacks.first(where: { $0.contains(index) }) else { return nil }
        return (levelStack(indices), indices.firstIndex(of: index)!, indices.map { layers[$0].id })
    }

    /// Everything that the tiles of a level are made from.
    private struct LevelLook: Equatable {
        var layer: UUID
        var revision: Revision
        var place: simd_float4x4
    }

    private var levelLook: [LevelLook] { layers.compactMap { layer in layer.level.map { LevelLook(layer: layer.id, revision: $0.revision, place: $0.placement.matrix) } } }

    /// Makes the tiles again when something about the level has changed since then, and the collision that follows it.
    fileprivate mutating func updateLevel(since past: SceneObject?, using mesher: LevelMesher, withCollision: Bool) {
        guard isLevel else {
            // Nobody makes these any more.
            for index in layers.indices where layers[index].collision?.followsLevel == true { layers[index].collision?.followsLevel = nil }
            return
        }
        if let past { takeTiles(since: past) }
        let isNew = levelLook != past?.levelLook
        if isNew { makeLevel(using: mesher) }
        guard withCollision else { return }
        for index in layers.indices where layers[index].collision?.followsLevel == true && (isNew || layers[index].mesh.isEmpty) { makeLevelCollision(index) }
    }

    fileprivate mutating func makeLevel(using mesher: LevelMesher) {
        for indices in levelStacks {
            for (index, made) in zip(indices, mesher.meshes(of: levelStack(indices), layers: indices.map { layers[$0].id })) { layers[index].mesh = made.mesh }
        }
    }

    fileprivate mutating func makeLevelCollision(_ index: Int) {
        var mesh = Mesh()
        for indices in levelStacks {
            guard let sheet = layers[indices[0]].level?.paints.first?.sheet, let collision = LevelCollision(levelStack(indices)) else { continue }
            mesh.append(collision.mesh(sheet: sheet))
        }
        layers[index].mesh = mesh
    }

    /// Whoever changes the texture of single tiles only knows about tiles. The level takes that over, or it would be gone with the next change.
    private mutating func takeTiles(since past: SceneObject) {
        for indices in levelStacks {
            let changed = indices.filter { index in
                guard let old = past.layers.first(where: { $0.id == layers[index].id }), let map = old.level, map.revision == layers[index].level!.revision else { return false }
                return old.mesh.revision != layers[index].mesh.revision && old.mesh.faces.count == layers[index].mesh.faces.count
                    && map.placement.matrix == layers[index].level!.placement.matrix
            }
            guard !changed.isEmpty else { continue }
            let made = LevelMesher(keepsSpots: true).meshes(of: levelStack(indices), layers: indices.map { layers[$0].id })
            for index in changed {
                let old = made[indices.firstIndex(of: index)!], new = layers[index].mesh
                guard old.mesh.faces.count == new.faces.count, old.spots.count == new.faces.count else { continue }
                for face in new.faces.indices where new.faces[face].uv != old.mesh.faces[face].uv || new.faces[face].sheet != old.mesh.faces[face].sheet {
                    let way = new.faces[face].uv(at: 0) - old.mesh.faces[face].uv(at: 0)
                    layers[index].level!.showOther(at: old.spots[face], movedBy: SIMD2<Int>(way.rounded(.toNearestOrAwayFromZero)), on: new.faces[face].sheet)
                }
            }
        }
    }
}

nonisolated extension LevelMap {
    /// Lets one tile show another place on a sheet.
    fileprivate mutating func showOther(at spot: LevelSpot, movedBy way: SIMD2<Int>, on sheet: UUID) {
        func moved(_ paint: LevelPaint?) -> UInt16? {
            guard var paint else { return nil }
            (paint.x, paint.y, paint.sheet) = (paint.x + way.x, paint.y + way.y, sheet)
            return number(of: paint)
        }
        switch spot {
        case .floor(let first, let count):
            for index in 0..<count * count {
                let place = first &+ SIMD2(index % count, index / count)
                if let next = moved(paint(self[place].floor)) { self[place].floor = next }
            }
        case .top(let first, let count):
            for index in 0..<count * count {
                let place = first &+ SIMD2(index % count, index / count), cell = self[place]
                if let next = moved(paint(cell.top) ?? paint(cell.floor) ?? paint(cell.side)) { self[place].top = next }
            }
        case .side(let first, let side, let step, let count):
            for index in 0..<count {
                let place = first &+ side.right.way &* index
                if let next = moved(sidePaint(at: place, side, step)) { self[place, side, step] = next }
            }
        case .picture(let place): if let next = moved(paint(self[place].picture)) { self[place].picture = next }
        case .other: break
        }
    }

    /// The single tile that a side of a wall shows.
    func sidePaint(at place: SIMD2<Int>, _ side: LevelSide, _ step: Int) -> LevelPaint? {
        let cell = self[place]
        if let own = paint(self[place, side, step]) { return own }
        guard let paint = paint(cell.side) ?? (paint(cell.top) ?? paint(cell.floor))?.whole(tileCells) else { return nil }
        let part = LevelTiles.part(of: paint, side, place, fromTop: cell.height - 1 - step, of: cell.height, self)
        return paint.tile(column: part.column, row: min(part.row * self.step / self.cell, paint.rows - 1))
    }
}

nonisolated extension LevelPaint {
    /// One cell of the picture on its own, counted from its upper left corner the way it lies in the level.
    func tile(column: Int, row: Int) -> LevelPaint {
        guard width * height > 1 else { return self }
        let low = SIMD2(Float(column), Float(row))
        return LevelPaint(corners: [SIMD2(0, 1), SIMD2(1, 1), SIMD2(1, 0), SIMD2(0, 0)].map { pixel(at: low + $0) }, sheet: sheet) ?? self
    }
}

nonisolated extension Project {
    /// Whether there is a level in a folder. Then it is a place, and nothing that somebody could put somewhere.
    func hasLevel(inFolder id: UUID) -> Bool {
        let inside = contents(ofFolder: id)
        return objects.contains { inside.contains($0.id) && $0.isLevel }
    }

    /// Keeps levels and their tiles in step after a change. In the middle of a drag their collisions stay as they are, because nobody needs
    /// them before it is over.
    mutating func updateLevels(since past: Project, using mesher: LevelMesher, withCollisions: Bool = true) {
        for index in objects.indices where objects[index].layers.contains(where: \.isMade) {
            let id = objects[index].id
            objects[index].updateLevel(since: past.objects.first { $0.id == id }, using: mesher, withCollision: withCollisions)
        }
    }

    /// Brings back the tiles of levels that the history did not keep. Everything that is the same in another state comes from there. Whoever only
    /// looks at many states, one after the other, has a mesher for all of them. Then only the pieces that change are made, and no collisions.
    mutating func restoreLevels(from present: Project, using lasting: LevelMesher? = nil) {
        for index in objects.indices where objects[index].layers.contains(where: \.isMade) {
            let now = objects[index]
            if let other = present.objects.first(where: { $0.id == now.id }), now.hasSameLevel(as: other) {
                for layer in now.layers.indices where now.layers[layer].isMade {
                    objects[index].layers[layer].mesh = other.layers.first { $0.id == now.layers[layer].id }!.mesh
                }
            } else {
                objects[index].makeLevel(using: lasting ?? LevelMesher())
                guard lasting == nil else { continue }
                for layer in now.layers.indices where now.layers[layer].collision?.followsLevel == true { objects[index].makeLevelCollision(layer) }
            }
        }
    }
}

private nonisolated extension SceneObject {
    func hasSameLevel(as other: SceneObject) -> Bool {
        let own = layers.filter(\.isMade), others = other.layers.filter(\.isMade)
        return own.map(\.id) == others.map(\.id) && zip(own, others).allSatisfy { $0.level?.revision == $1.level?.revision && $0.level?.placement.matrix == $1.level?.placement.matrix }
    }
}
