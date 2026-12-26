import Foundation
import simd

/// Knows for every tile of a scene how many others are below it in the same plane.
///
/// The graphics chip only goes by how far away things are. In one plane that is nearly the same, so chance would decide about every pixel, and
/// about other ones as soon as the camera moves. With these numbers, whatever comes later is on top, however flat the view is. Tiles that
/// look into opposite directions need none, because the one that faces the viewer always shows.
///
/// After an edit only the tiles that have changed are looked at again, and those that lie on them.
nonisolated struct TileLevels {
    private struct Layer {
        let id: UUID
        var mesh: Mesh
        /// The first piece of every tile. The second half of a bent one comes right after it.
        var pieces: [Int32] = []
        var levels: [UInt8] = []
        var highest: UInt8 = 0
        /// Changes with the levels.
        var revision = Revision()
    }

    private struct Piece {
        var tile: FlatTile
        var box: FlatTile.Box
        var layer: Int32
        var face: Int32
        /// Whether another piece of the same tile follows.
        var hasHalf: Bool
        /// Its tile has changed since. Taking it out of the cells would take longer than leaving it there.
        var isGone = false

        /// Its place in the order in which everything is drawn.
        var order: UInt64 { UInt64(UInt32(bitPattern: layer)) << 32 | UInt64(UInt32(bitPattern: face)) }
    }

    private var layers: [Layer] = []
    private var pieces: [Piece] = []
    private var cells = TileCells(size: 1, slack: 0, count: 0)
    /// Pieces that nobody needs anymore.
    private var gone = 0
    private var pixel: Float = 0
    /// Tiles that are closer than this are in the same plane. Files from this app have the upper ones a fiftieth of a pixel in front.
    private var slack: Float { pixel / 25 }
    /// Those that have less than this in common only touch.
    private var margin: Float { pixel / 16 }

    /// The most tiles that any tile lies on.
    private(set) var highest = 0

    /// How many tiles are below each one of a layer. Nil when none of them lies on another. There can be more tiles in the middle of a movement.
    func levels(ofLayer number: Int) -> (values: [UInt8], revision: Revision)? {
        layers[number].highest > 0 ? (layers[number].levels, layers[number].revision) : nil
    }

    // MARK: Following the scene

    /// Brings everything up to date. The layers are in the order in which they are drawn. `changes` can tell which tiles of a layer are different since
    /// an earlier version, for those who know.
    ///
    /// Somebody may drag thousands of tiles at once. They hardly ever come to lie on others on the way, so with `isHurried` they keep the numbers that
    /// they have until everything rests.
    mutating func update(_ next: [(id: UUID, mesh: Mesh)], pixel: Float, isHurried: Bool = false, changes: (Int) -> (since: Revision, faces: [Int])? = { _ in nil }) {
        guard pixel == self.pixel, next.count == layers.count, zip(next, layers).allSatisfy({ $0.id == $1.id }) else { return rebuild(next, pixel: pixel) }
        for number in next.indices where next[number].mesh.revision != layers[number].mesh.revision {
            let known = changes(number), old = layers[number].mesh, mesh = next[number].mesh
            let faces = known?.since == old.revision ? known!.faces : MeshChanges(from: old, to: mesh)?.faces ?? Array(mesh.faces.indices)
            if isHurried, faces.count > Self.most { continue }
            // Cells that hold more and more of what is gone are worth a fresh start, and so are those that have become too many tiles for them.
            guard gone + faces.count < pieces.count / 2 + 1024, cells.count < pieces.count * 12 + 4096, pieces.count < cells.room * 2 else { return rebuild(next, pixel: pixel) }
            change(number, to: mesh, faces: faces)
        }
        highest = Int(layers.map(\.highest).max() ?? 0)
    }

    /// How many tiles are looked at again in the middle of a movement.
    private static let most = 500

    private mutating func rebuild(_ next: [(id: UUID, mesh: Mesh)], pixel: Float) {
        self.pixel = pixel
        let count = next.reduce(0) { $0 + $1.mesh.faces.count }
        cells = TileCells(size: TileCells.size(for: next.map(\.mesh), pixel: pixel), slack: slack, count: count)
        pieces.removeAll(keepingCapacity: true)
        pieces.reserveCapacity(count)
        gone = 0
        layers = next.map { Layer(id: $0.id, mesh: $0.mesh) }
        for number in layers.indices {
            let mesh = layers[number].mesh
            var starts = [Int32](repeating: 0, count: mesh.faces.count), levels = [UInt8](repeating: 0, count: mesh.faces.count)
            for face in mesh.faces.indices {
                let first = pieces.count
                var level = 0
                starts[face] = Int32(first)
                cut(mesh, face, layer: number)
                // Everything that is there so far comes earlier.
                for index in first..<pieces.count { meet(index) { level = max(level, Int(value(of: $0, among: number, levels)) + 1) } }
                for index in first..<pieces.count { if let area = cells.area(of: pieces[index].box) { cells.add(index, area) } }
                levels[face] = UInt8(min(level, 255))
            }
            (layers[number].pieces, layers[number].levels, layers[number].highest) = (starts, levels, levels.max() ?? 0)
        }
        highest = Int(layers.map(\.highest).max() ?? 0)
    }

    /// The level of a piece, while those of one layer are still being found.
    private func value(of piece: Int, among layer: Int, _ levels: [UInt8]) -> UInt8 {
        let other = pieces[piece]
        return Int(other.layer) == layer ? levels[Int(other.face)] : layers[Int(other.layer)].levels[Int(other.face)]
    }

    /// Adds the flat pieces of a tile to the list.
    private mutating func cut(_ mesh: Mesh, _ face: Int, layer: Int) {
        let corners = mesh.faces[face].corners, first = pieces.count
        let a = mesh.position(Int(corners.x)), b = mesh.position(Int(corners.y)), c = mesh.position(Int(corners.z)), d = corners.w < 0 ? nil : mesh.position(Int(corners.w))
        let normal = (d.map { cross(c - a, $0 - b) } ?? cross(b - a, c - a)).normalizedOrZero
        FlatTile.pieces(a, b, c, d, normal: normal, slack: slack) {
            pieces.append(Piece(tile: $0, box: $0.box, layer: Int32(layer), face: Int32(face), hasHalf: false))
        }
        if pieces.count > first + 1 { pieces[first].hasHalf = true }
    }

    // MARK: Edits

    private mutating func change(_ number: Int, to mesh: Mesh, faces: [Int]) {
        let old = layers[number].mesh.faces.count, count = mesh.faces.count
        var waiting = Waiting(), hasChanged = count != old
        // The old versions of everything that has changed, and whatever is gone.
        var past: [Int32] = []
        for face in faces where face < min(old, count) { past.append(layers[number].pieces[face]) }
        if count < old { past += layers[number].pieces[count...] }
        for first in past.map(Int.init) {
            for index in first...(pieces[first].hasHalf ? first + 1 : first) {
                // Whoever lies on it may come down.
                if highest > 0 { meetLater(than: index) { waiting.add($0) } }
                pieces[index].isGone = true
                gone += 1
            }
        }
        layers[number].mesh = mesh
        if count < old {
            layers[number].pieces.removeLast(old - count)
            layers[number].levels.removeLast(old - count)
        } else if count > old {
            layers[number].pieces += repeatElement(0, count: count - old)
            layers[number].levels += repeatElement(0, count: count - old)
        }
        for face in faces where face < count {
            let first = pieces.count
            layers[number].pieces[face] = Int32(first)
            cut(mesh, face, layer: number)
            for index in first..<pieces.count { if let area = cells.area(of: pieces[index].box) { cells.add(index, area) } }
            waiting.add(pieces[first].order, isNew: true)
        }

        // From the bottom to the top, so that everything below is settled when it is a tile's turn.
        var touched: Set<Int> = hasChanged ? [number] : []
        while let (order, isNew) = waiting.next() {
            let layer = Int(order >> 32), face = Int(order & 0xFFFF_FFFF)
            guard face < layers[layer].levels.count else { continue }
            let first = Int(layers[layer].pieces[face])
            var level = 0
            for index in first...(pieces[first].hasHalf ? first + 1 : first) {
                meet(index) { other in
                    guard pieces[other].order < order else { return }
                    level = max(level, Int(layers[Int(pieces[other].layer)].levels[Int(pieces[other].face)]) + 1)
                }
            }
            let value = UInt8(min(level, 255)), isOther = layers[layer].levels[face] != value
            if isOther {
                layers[layer].levels[face] = value
                touched.insert(layer)
                hasChanged = true
            }
            guard isNew || isOther else { continue }
            for index in first...(pieces[first].hasHalf ? first + 1 : first) { meetLater(than: index) { waiting.add($0) } }
        }
        for layer in touched {
            (layers[layer].highest, layers[layer].revision) = (layers[layer].levels.max() ?? 0, Revision())
        }
    }

    /// Tiles that wait until everything below them is settled, the lowest first.
    private struct Waiting {
        private var heap: [UInt64] = []

        /// Leaves the last bit for whether a tile is new. Nobody has as many layers as that would need room for.
        mutating func add(_ order: UInt64, isNew: Bool = false) {
            heap.append(order << 1 | (isNew ? 1 : 0))
            var child = heap.count - 1
            while child > 0, case let parent = (child - 1) / 2, heap[child] < heap[parent] {
                heap.swapAt(child, parent)
                child = parent
            }
        }

        mutating func next() -> (order: UInt64, isNew: Bool)? {
            guard let first = heap.first else { return nil }
            let last = heap.removeLast()
            if !heap.isEmpty {
                heap[0] = last
                var parent = 0
                while true {
                    var least = parent
                    for child in [parent * 2 + 1, parent * 2 + 2] where child < heap.count && heap[child] < heap[least] { least = child }
                    if least == parent { break }
                    heap.swapAt(least, parent)
                    parent = least
                }
            }
            return (first >> 1, first & 1 == 1)
        }
    }

    // MARK: Finding

    private func meetLater(than index: Int, _ body: (UInt64) -> Void) {
        let order = pieces[index].order
        meet(index) { if pieces[$0].order > order { body(pieces[$0].order) } }
    }

    /// Goes through all pieces that share an area with this one, in the same plane and with the same direction.
    private func meet(_ index: Int, _ body: (Int) -> Void) {
        let piece = pieces[index], slack = slack, margin = margin
        guard piece.tile.normal != .zero, let area = cells.area(of: piece.box) else { return }
        func look(at other: Int) {
            guard !pieces[other].isGone, dot(piece.tile.normal, pieces[other].tile.normal) > 0.9995, piece.box.reaches(pieces[other].box, by: margin),
                  pieces[other].tile.isLevel(with: piece.tile, slack), !piece.tile.isApart(from: pieces[other].tile, margin), !pieces[other].tile.isApart(from: piece.tile, margin),
                  pieces[other].layer != piece.layer || pieces[other].face != piece.face else { return }
            body(other)
        }
        if area.isLarge {
            for other in pieces.indices { look(at: other) }
        } else {
            for other in cells.large { look(at: Int(other)) }
            cells.visit(area, look)
        }
    }
}
