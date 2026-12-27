import Foundation
import simd

/// Some layers of a level that lie on each other, the lowest first. All of them have the same grid.
nonisolated struct LevelStack: Sendable {
    var maps: [LevelMap]
    /// Layers that nobody can see, by number. Others still lie on them.
    var hidden: Set<Int> = []

    var cell: Int { maps[0].cell }
    var step: Int { maps[0].step }
    var cellLength: Float { maps[0].cellLength }
    var stepLength: Float { maps[0].stepLength }
    var tileLength: Float { maps[0].tileLength }
    /// How many cells a tile has from side to side.
    var tileCells: Int { maps[0].tileCells }

    /// Whether a layer can lie on another one, because both have the same grid in the same place.
    static func fits(_ map: LevelMap, on other: LevelMap) -> Bool {
        map.cell == other.cell && map.tile == other.tile && map.step == other.step && map.density == other.density && map.placement.matrix == other.placement.matrix
    }

    var keys: Set<SIMD2<Int>> { maps.reduce(into: []) { $0.formUnion($1.chunks.keys) } }

    /// Where a cell of a layer begins, and how what is below it rises.
    struct Base: Equatable, Sendable {
        /// In whole steps.
        var height = 0
        var slope: LevelSlope?
        /// How much higher every corner is than that, and how much lower everything is, both in parts of a step.
        var rise = SIMD4<Int32>.zero
        var cut: Int32 = 0

        /// Without the rise, in parts of a step.
        var peak: Int32 { Int32(height * LevelCell.parts) &- cut }
        /// What makes the corners different from whole steps.
        var shift: LevelRelief { LevelRelief(rise &- cut) }
        /// How high the corners are, in parts of a step. Stairs count as a ramp.
        var corners: LevelRelief { LevelRelief(rise &+ peak) + (slope?.relief ?? LevelRelief()) }
        /// How high it is at a place in the cell, in steps.
        func height(at place: SIMD2<Float>) -> Float {
            guard let slope, slope.isStairs else { return corners.at(place) / Float(LevelCell.parts) }
            return Float(height) + slope.height(at: place) + shift.at(place) / Float(LevelCell.parts)
        }
        /// The same for all of it, or nil when it slants.
        var level: Float? { slope == nil && LevelRelief(rise).isLevel ? Float(peak &+ rise.x) / Float(LevelCell.parts) : nil }
    }

    /// The same in as little room as possible, because large maps have millions of them.
    struct PackedBase: Sendable {
        private var rise: (Int32, Int32, Int32, Int32) = (0, 0, 0, 0)
        private var cut: Int32 = 0
        private var height: Int16 = 0
        private var side: Int8 = -1
        private var part: UInt8 = 0
        private var count: UInt8 = 0
        private var isStairs = false

        init() {}

        init(_ base: Base) {
            (rise, cut, height) = ((base.rise.x, base.rise.y, base.rise.z, base.rise.w), base.cut, Int16(clamping: base.height))
            if let slope = base.slope { (side, part, count, isStairs) = (Int8(slope.side.rawValue), UInt8(clamping: slope.part), UInt8(clamping: slope.count), slope.isStairs) }
        }

        var base: Base {
            let slope = side < 0 ? nil : LevelSlope(side: LevelSide(rawValue: Int(side))!, part: Int(part), count: Int(count), isStairs: isStairs)
            return Base(height: Int(height), slope: slope, rise: SIMD4(rise.0, rise.1, rise.2, rise.3), cut: cut)
        }
    }

    /// Steps can be this much below the middle of the scene before they do not count any more for shades and collisions.
    static let bitShift = 16

    /// One bit for each step of a column, counted from `bitShift` steps below the middle of the scene.
    static func bits(_ steps: Range<Int>) -> UInt64 {
        let low = min(max(steps.lowerBound + bitShift, 0), 64), high = min(max(steps.upperBound + bitShift, 0), 64)
        guard high > low else { return 0 }
        return (high - low == 64 ? .max : (1 << UInt64(high - low) - 1)) << UInt64(low)
    }

    /// The raised part of a cell that begins at some height.
    static func bits(_ solid: UInt32, from height: Int) -> UInt64 {
        let shift = height + bitShift
        return shift >= 64 ? 0 : shift >= 0 ? UInt64(solid) << UInt64(shift) : UInt64(solid) >> UInt64(min(-shift, 63))
    }

    /// What one column has in it, from the lowest layer up.
    struct Column: Sendable {
        var base = Base()
        /// Every step that is solid, together with everything below the ground.
        var solid: UInt64 = 0

        /// Puts the cell of the next layer on top. Returns where that begins.
        mutating func add(_ cell: LevelCell, elevation: Int?) -> Base {
            let start = elevation.map { Base(height: $0) } ?? base
            guard cell.exists else { return start }
            let ground = start.height - cell.depth
            // The ground goes all the way down, and the floor of an upper story is as thin as a step.
            if cell.floor != 0 || cell.solid & 1 != 0 { solid |= LevelStack.bits(min(elevation == nil ? -LevelStack.bitShift : ground - 1, ground)..<ground) }
            solid |= LevelStack.bits(cell.solid, from: start.height)
            let slope = cell.slope ?? (cell.height == 0 ? start.slope : nil)
            base = Base(height: start.height + cell.height, slope: slope, rise: start.rise &+ SIMD4<Int32>(truncatingIfNeeded: cell.rise) &+ Int32(cell.lift), cut: start.cut + Int32(cell.cut))
            return start
        }
    }

    /// The whole column at a place.
    func column(at place: SIMD2<Int>, below layer: Int? = nil) -> Column {
        var column = Column()
        for map in maps.prefix(layer ?? maps.count) { _ = column.add(map[place], elevation: map.elevation) }
        return column
    }

    /// Where a cell of a layer begins.
    func base(of layer: Int, at place: SIMD2<Int>) -> Base { maps[layer].elevation.map { Base(height: $0) } ?? column(at: place, below: layer).base }

    /// The same for many cells, without holding on to the layer itself while somebody changes it.
    func bases(of layer: Int) -> (SIMD2<Int>) -> Base {
        if let elevation = maps[layer].elevation { return { _ in Base(height: elevation) } }
        let below = LevelStack(maps: Array(maps.prefix(layer)))
        return { below.column(at: $0).base }
    }

    /// The highest place of a column in steps, or nil where nothing is.
    func top(at place: SIMD2<Int>) -> Base? { maps.contains { $0[place].exists } ? column(at: place).base : nil }

    /// The same for what can be seen. Others lie on hidden layers as if they were there.
    func shownTop(at place: SIMD2<Int>) -> Base? {
        var column = Column(), top: Base?
        for (layer, map) in maps.enumerated() {
            let cell = map[place]
            _ = column.add(cell, elevation: map.elevation)
            if cell.exists, !hidden.contains(layer) { top = column.base }
        }
        return top
    }

    /// Finds the upper left cell of the tile that can be seen at a place.
    func shownTileCorners() -> (SIMD2<Int>) -> SIMD2<Int> {
        guard tileCells > 1 else { return { $0 } }
        let corners = maps.map { $0.tileCorners() }
        return { place in maps.indices.last { maps[$0][place].exists && !hidden.contains($0) }.map { corners[$0](place) } ?? place }
    }

    /// Where a layer ends at a place, whatever lies on it.
    func top(of layer: Int, at place: SIMD2<Int>) -> Base {
        var column = Column(base: base(of: layer, at: place))
        _ = column.add(maps[layer][place], elevation: nil)
        return column.base
    }
}

/// Where a tile of a level comes from. When it covers several cells, that is the first one of them, and how many there are in a row.
nonisolated enum LevelSpot: Equatable, Sendable {
    case floor(SIMD2<Int>, cells: Int = 1)
    case top(SIMD2<Int>, cells: Int = 1)
    /// On a side, they follow each other to the right as seen from outside.
    case side(SIMD2<Int>, LevelSide, Int, cells: Int = 1)
    /// The underside of an opening, or the sides of something that rises.
    case other(SIMD2<Int>)
    case picture(SIMD2<Int>)
}

/// Makes tiles out of levels. It remembers every piece of the grid that it has made, so that drawing in a large level only costs as much as in a
/// small one.
nonisolated final class LevelMesher {
    /// A piece of one layer. Corners at its border are shared with the pieces around it.
    private struct Piece {
        var signature: [Revision] = []
        var places: [SIMD3<Int32>] = []
        /// Pictures may reach into the pieces around, so all of their places can be shared.
        var firstPicture = 0
        var faces: [Face] = []
        var spots: [LevelSpot] = []
    }

    /// All layers of a piece of the grid at once.
    private struct Columns {
        var signature: [Revision?] = []
        var revision = Revision()
        /// By layer, and then by cell.
        var bases: [[LevelStack.PackedBase]] = []
        var solid: [UInt64] = []
        /// The upper side of everything.
        var tops: [LevelStack.PackedBase] = []
    }

    private struct PieceKey: Hashable {
        var layer: UUID
        var place: SIMD2<Int>
    }

    private var columns: [UUID: [SIMD2<Int>: Columns]] = [:]
    private var pieces: [PieceKey: Piece] = [:]
    /// Tells where each tile comes from. Only needed when somebody else has changed the tiles.
    private let keepsSpots: Bool

    init(keepsSpots: Bool = false) { self.keepsSpots = keepsSpots }

    /// Makes the tiles of some layers that lie on each other.
    func meshes(of stack: LevelStack, layers: [UUID]) -> [(mesh: Mesh, spots: [LevelSpot])] {
        guard let first = layers.first else { return [] }
        let keys = stack.keys.sorted { ($0.y, $0.x) < ($1.y, $1.x) }
        prepareColumns(of: stack, keys, for: first)
        let known = columns[first] ?? [:]
        // Large jumps, such as another project, must not fill the memory with pieces that nobody needs again.
        if pieces.count > 4 * keys.count * layers.count + 256 { pieces = [:] }
        return layers.indices.map { layer in
            let map = stack.maps[layer]
            var parts: [Piece] = []
            for key in keys where map.chunks[key] != nil {
                var signature: [Revision] = []
                for z in -1...1 { for x in -1...1 { if let around = known[key &+ SIMD2(x, z)] { signature.append(around.revision) } } }
                let id = PieceKey(layer: layers[layer], place: key)
                if let piece = pieces[id], piece.signature == signature {
                    parts.append(piece)
                } else {
                    var piece = Piece(signature: signature)
                    var maker = LevelTiles(map: map, layer: layer, key: key, keepsSpots: keepsSpots) { known[$0].map { ($0.bases[layer], $0.solid, $0.tops) } }
                    maker.make()
                    (piece.places, piece.firstPicture, piece.faces, piece.spots) = (maker.places, maker.firstPicture, maker.faces, maker.spots)
                    pieces[id] = piece
                    parts.append(piece)
                }
            }
            return (join(parts, map, lift: Self.lift * Float(layer) * map.tileLength), parts.flatMap(\.spots))
        }
    }

    /// How much higher each layer lies than the one below it, as a part of a tile. Otherwise both would flicker.
    static let lift: Float = 0.01

    private func prepareColumns(of stack: LevelStack, _ keys: [SIMD2<Int>], for id: UUID) {
        var known = columns.removeValue(forKey: id) ?? [:]
        let settings = stack.maps.map { "\($0.elevation ?? .min) \($0.hasShades)" }.joined(separator: ",")
        if settingsBefore[id] != settings { known = [:] }
        settingsBefore[id] = settings
        var result: [SIMD2<Int>: Columns] = [:]
        for key in keys {
            let chunks = stack.maps.map { $0.chunks[key] }, signature = chunks.map(\.?.revision)
            if let old = known[key], old.signature == signature {
                result[key] = old
                continue
            }
            let count = LevelMap.Chunk.size * LevelMap.Chunk.size
            let none = [LevelStack.PackedBase](repeating: .init(), count: count)
            var next = Columns(signature: signature, bases: stack.maps.map { _ in none }, solid: [UInt64](repeating: 0, count: count), tops: none)
            for index in 0..<count {
                var column = LevelStack.Column()
                for (layer, chunk) in chunks.enumerated() { next.bases[layer][index] = .init(column.add(chunk?.cells[index] ?? LevelCell(), elevation: stack.maps[layer].elevation)) }
                (next.solid[index], next.tops[index]) = (column.solid, .init(column.base))
            }
            result[key] = next
        }
        columns = [id: result]
    }

    private var settingsBefore: [UUID: String] = [:]

    private func join(_ parts: [Piece], _ map: LevelMap, lift: Float) -> Mesh {
        var vertices: [Vertex] = [], faces: [Face] = [], borders: [SIMD3<Int32>: Int32] = [:]
        vertices.reserveCapacity(parts.reduce(0) { $0 + $1.places.count })
        faces.reserveCapacity(parts.reduce(0) { $0 + $1.faces.count })
        let across = map.cellLength / Float(LevelTiles.unit), step = Double(map.stepLength), width = Int32(LevelMap.Chunk.size) * LevelTiles.unit
        for part in parts {
            let numbers = part.places.enumerated().map { index, place -> Int32 in
                let isShared = place.x % width == 0 || place.z % width == 0 || index >= part.firstPicture
                if isShared, let known = borders[place] { return known }
                // Whole steps have to come out exactly.
                let height = Float(Double(place.y) * step / Double(LevelCell.parts))
                vertices.append(Vertex(position: SIMD3(Float(place.x) * across, height + lift, Float(place.z) * across)))
                if isShared { borders[place] = Int32(vertices.count - 1) }
                return Int32(vertices.count - 1)
            }
            for face in part.faces {
                var face = face
                for corner in 0..<face.count { face.corners[corner] = numbers[Int(face.corners[corner])] }
                faces.append(face)
            }
        }
        var mesh = Mesh(vertices: vertices, faces: faces)
        if map.placement.matrix != .identity { mesh.transform(by: map.placement.matrix) }
        return mesh
    }
}
