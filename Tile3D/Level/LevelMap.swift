import Foundation
import simd

/// A part of a level: tiles on a grid that can be raised to walls. The tiles of its layer are made from it, see `LevelMesh`.
///
/// Nothing has to be said about its size, because it only keeps the pieces of the grid that something is in.
nonisolated struct LevelMap: Sendable {
    /// How many sheet pixels a cell has from side to side, how many a step has upward, and how many there are per unit in space.
    private(set) var cell: Int
    /// The same for a whole tile. Somebody who builds on a finer grid makes the cells smaller, and everything else goes on in whole tiles.
    private(set) var tile: Int
    var step: Int { didSet { changed() } }
    private(set) var density: Int
    /// How many steps above the middle of the scene it lies. Nil for one that lies on top of the layers below it.
    var elevation: Int? { didSet { changed() } }
    /// Whether a game stops at its walls and stands on its floors.
    var isSolid = true { didSet { changed() } }
    /// Whether corners are a little darker than the rest.
    var hasShades = true { didSet { changed() } }
    /// Where the whole grid went when it was moved.
    var placement = SceneObject.Movement(.identity)

    private(set) var paints: [LevelPaint] = []
    private(set) var chunks: [SIMD2<Int>: Chunk] = [:]
    /// Changes with everything that the tiles are made from.
    private(set) var revision = Revision()
    private var numbers: [LevelPaint: UInt16] = [:]

    /// A square piece of the grid.
    struct Chunk: Sendable {
        static let size = 16
        fileprivate(set) var cells = [LevelCell](repeating: LevelCell(), count: size * size)
        /// Single sides of walls that show something else than the rest.
        fileprivate(set) var painted: [LevelFace: UInt16] = [:]
        fileprivate(set) var revision = Revision()

        fileprivate var isEmpty: Bool { painted.isEmpty && cells.allSatisfy(\.isEmpty) }
    }

    /// How far a level reaches at most in each direction.
    static let limit = 2048

    init(cell: Int = 16, tile: Int? = nil, step: Int? = nil, density: Int = 16) {
        (self.cell, self.tile, self.step, self.density) = (max(cell, 1), max(tile ?? cell, cell, 1), max(step ?? tile ?? cell, 1), max(density, 1))
    }

    /// The same grid without anything in it.
    var empty: LevelMap {
        var map = LevelMap(cell: cell, tile: tile, step: step, density: density)
        (map.placement, map.elevation, map.isSolid, map.hasShades) = (placement, elevation, isSolid, hasShades)
        return map
    }

    /// In space.
    var cellLength: Float { Float(cell) / Float(density) }
    var stepLength: Float { Float(step) / Float(density) }
    var tileLength: Float { Float(tile) / Float(density) }
    /// How many cells a tile has from side to side.
    var tileCells: Int { tile / cell }

    /// Finds the upper left cell of the tile that a cell shows a part of. Tiles can begin anywhere.
    func tileCorners() -> (SIMD2<Int>) -> SIMD2<Int> {
        let count = tileCells
        guard count > 1 else { return { $0 } }
        var known: [UInt16: SIMD2<Int>?] = [:]
        return { place in
            let cell = self[place], number = cell.solid != 0 && cell.top != 0 ? cell.top : cell.floor
            let part = known[number] ?? paint(number)?.place(inTileOf: count)
            known[number] = part
            return part.map { place &- $0 } ?? place.divided(by: count) &* count
        }
    }

    private mutating func changed() { revision = Revision() }

    // MARK: Cells

    private static func chunk(of place: SIMD2<Int>) -> (chunk: SIMD2<Int>, index: Int) {
        let shift = Chunk.size.trailingZeroBitCount, rest = Chunk.size - 1
        return (SIMD2(place.x >> shift, place.y >> shift), (place.y & rest) << shift | place.x & rest)
    }

    /// Counted along x and z.
    subscript(place: SIMD2<Int>) -> LevelCell {
        get {
            let (chunk, index) = Self.chunk(of: place)
            return chunks[chunk]?.cells[index] ?? LevelCell()
        }
        set {
            guard abs(place.x) < Self.limit, abs(place.y) < Self.limit else { return }
            let (key, index) = Self.chunk(of: place)
            var chunk = chunks.removeValue(forKey: key) ?? Chunk()
            defer { if !chunk.isEmpty { chunks[key] = chunk } }
            guard chunk.cells[index] != newValue else { return }
            chunk.cells[index] = newValue
            if newValue.solid == 0 { chunk.painted = chunk.painted.filter { $0.key.cell != index } }
            chunk.revision = Revision()
            changed()
        }
    }

    /// Changes many cells at once.
    mutating func update(_ places: some Sequence<SIMD2<Int>>, _ change: (SIMD2<Int>, inout LevelCell) -> Void) {
        for (key, group) in Dictionary(grouping: places.filter { abs($0.x) < Self.limit && abs($0.y) < Self.limit }, by: { Self.chunk(of: $0).chunk }) {
            var chunk = chunks.removeValue(forKey: key) ?? Chunk(), isNew = false
            for place in group {
                let index = Self.chunk(of: place).index, old = chunk.cells[index]
                change(place, &chunk.cells[index])
                guard chunk.cells[index] != old else { continue }
                isNew = true
                if chunk.cells[index].solid == 0, !chunk.painted.isEmpty { chunk.painted = chunk.painted.filter { $0.key.cell != index } }
            }
            if isNew {
                chunk.revision = Revision()
                changed()
            }
            if !chunk.isEmpty { chunks[key] = chunk }
        }
    }

    /// Fills a whole piece of the grid at once.
    mutating func fill(_ key: SIMD2<Int>, with cells: [LevelCell]) {
        var chunk = chunks[key] ?? Chunk()
        (chunk.cells, chunk.revision) = (cells, Revision())
        chunks[key] = chunk.isEmpty ? nil : chunk
        changed()
    }

    /// What one side of a wall shows when it differs from the rest. 0 when it does not.
    subscript(place: SIMD2<Int>, side: LevelSide, step: Int) -> UInt16 {
        get {
            let (chunk, index) = Self.chunk(of: place)
            return chunks[chunk]?.painted[LevelFace(cell: index, side: side, step: step)] ?? 0
        }
        set {
            let (key, index) = Self.chunk(of: place), face = LevelFace(cell: index, side: side, step: step)
            guard chunks[key] != nil, chunks[key]!.painted[face] ?? 0 != newValue else { return }
            chunks[key]!.painted[face] = newValue == 0 ? nil : newValue
            chunks[key]!.revision = Revision()
            changed()
        }
    }

    var isEmpty: Bool { chunks.isEmpty }

    /// Every cell with something in it.
    func forEachCell(_ body: (SIMD2<Int>, LevelCell) -> Void) {
        for (key, chunk) in chunks {
            for index in chunk.cells.indices where !chunk.cells[index].isEmpty {
                body(key &* Chunk.size &+ SIMD2(index % Chunk.size, index / Chunk.size), chunk.cells[index])
            }
        }
    }

    /// Sides that were painted one by one, by the cell that they belong to.
    func forEachPaintedSide(_ body: (SIMD2<Int>, LevelSide, Int, UInt16) -> Void) {
        for (key, chunk) in chunks {
            for (face, paint) in chunk.painted {
                body(key &* Chunk.size &+ SIMD2(face.cell % Chunk.size, face.cell / Chunk.size), face.side, face.step, paint)
            }
        }
    }

    /// From the first cell to the last one in both directions.
    var bounds: (low: SIMD2<Int>, high: SIMD2<Int>)? {
        var result: (low: SIMD2<Int>, high: SIMD2<Int>)?
        forEachCell { place, _ in result = (pointwiseMin(result?.low ?? place, place), pointwiseMax(result?.high ?? place, place)) }
        return result
    }

    /// The same as far as it can be told without looking into the pieces of the grid. Never smaller, and much quicker to find.
    var roughBounds: (low: SIMD2<Int>, high: SIMD2<Int>)? {
        guard let first = chunks.keys.first else { return nil }
        let low = chunks.keys.reduce(first, pointwiseMin), high = chunks.keys.reduce(first, pointwiseMax)
        return (low &* Chunk.size, high &* Chunk.size &+ (Chunk.size - 1))
    }

    /// The same grid with nothing but some of its cells.
    func keeping(_ places: Set<SIMD2<Int>>) -> LevelMap {
        var map = self, others: [SIMD2<Int>] = []
        forEachCell { place, _ in if !places.contains(place) { others.append(place) } }
        map.update(others) { $1 = LevelCell() }
        map.tidyPaints()
        map.countPaints()
        return map
    }

    // MARK: Paints

    /// Nil for 0, and for numbers that nobody knows.
    func paint(_ number: UInt16) -> LevelPaint? { number > 0 && Int(number) <= paints.count ? paints[Int(number) - 1] : nil }

    /// The number of a paint, which joins the others when it is new.
    mutating func number(of paint: LevelPaint) -> UInt16 {
        if let known = numbers[paint] { return known }
        guard paints.count < Int(UInt16.max) else { return 0 }
        paints.append(paint)
        numbers[paint] = UInt16(paints.count)
        return UInt16(paints.count)
    }

    /// Changes paints wherever they are used, such as after their sheet has changed.
    mutating func updatePaints(_ change: (inout LevelPaint) -> Void) {
        let old = paints
        for index in paints.indices { change(&paints[index]) }
        guard paints != old else { return }
        countPaints()
        for key in chunks.keys { chunks[key]!.revision = Revision() }
        changed()
    }

    private mutating func countPaints() {
        numbers = Dictionary(paints.enumerated().map { ($1, UInt16($0 + 1)) }) { first, _ in first }
    }

    /// Forgets the paints that nothing shows any more. All others get new numbers.
    private mutating func tidyPaints() {
        var used = [Bool](repeating: false, count: paints.count + 1)
        func note(_ number: UInt16) { if Int(number) < used.count { used[Int(number)] = true } }
        for chunk in chunks.values {
            for cell in chunk.cells { [cell.floor, cell.top, cell.side, cell.picture].forEach(note) }
            chunk.painted.values.forEach(note)
        }
        guard used.dropFirst().contains(false) else { return }
        var next: [UInt16] = [0], kept: [LevelPaint] = []
        for (index, paint) in paints.enumerated() {
            if used[index + 1] { kept.append(paint) }
            next.append(used[index + 1] ? UInt16(kept.count) : 0)
        }
        func new(_ number: UInt16) -> UInt16 { Int(number) < next.count ? next[Int(number)] : 0 }
        for key in chunks.keys {
            for index in chunks[key]!.cells.indices {
                let cell = chunks[key]!.cells[index]
                (chunks[key]!.cells[index].floor, chunks[key]!.cells[index].top) = (new(cell.floor), new(cell.top))
                (chunks[key]!.cells[index].side, chunks[key]!.cells[index].picture) = (new(cell.side), new(cell.picture))
            }
            chunks[key]!.painted = chunks[key]!.painted.mapValues(new)
        }
        paints = kept
    }
}

/// One side of one step of a cell. Saved as a number.
nonisolated struct LevelFace: Hashable, Sendable {
    /// Counted in its piece of the grid.
    let cell: Int
    let side: LevelSide
    let step: Int

    init(cell: Int, side: LevelSide, step: Int) { (self.cell, self.side, self.step) = (cell, side, step) }

    fileprivate var code: UInt32 { UInt32(cell) | UInt32(side.rawValue) << 8 | UInt32(step & 63) << 10 }
    fileprivate init(code: UInt32) {
        (cell, side, step) = (Int(code & 255), LevelSide(rawValue: Int(code >> 8 & 3))!, Int(code >> 10 & 63))
    }
}

// MARK: Storage

nonisolated extension LevelMap: Codable {
    private enum CodingKeys: String, CodingKey { case cell, tile, step, density, elevation, isSolid, hasShades, placement, paints, chunks }

    private struct StoredChunk: Codable {
        var x: Int
        var z: Int
        var cells: Data
        var painted: Data?
        /// What cells had no room for in the beginning. Older versions of the app do not know it.
        var more: Data?
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            cell: try container.decode(Int.self, forKey: .cell), tile: try container.decodeIfPresent(Int.self, forKey: .tile), step: try container.decode(Int.self, forKey: .step), density: try container.decode(Int.self, forKey: .density))
        elevation = try container.decodeIfPresent(Int.self, forKey: .elevation)
        isSolid = try container.decodeIfPresent(Bool.self, forKey: .isSolid) ?? true
        hasShades = try container.decodeIfPresent(Bool.self, forKey: .hasShades) ?? true
        placement = try container.decodeIfPresent(SceneObject.Movement.self, forKey: .placement) ?? placement
        paints = try container.decode([LevelPaint].self, forKey: .paints)
        for stored in try container.decode([StoredChunk].self, forKey: .chunks) {
            var chunk = Chunk()
            guard let cells = LevelCell.unpack(stored.cells, stored.more, count: chunk.cells.count) else { throw CocoaError(.fileReadCorruptFile) }
            chunk.cells = cells
            let painted = [UInt32](bytes: stored.painted ?? Data())
            for index in stride(from: 0, to: painted.count - 1, by: 2) { chunk.painted[LevelFace(code: painted[index])] = UInt16(truncatingIfNeeded: painted[index + 1]) }
            chunks[SIMD2(stored.x, stored.z)] = chunk
        }
        tidyPaints()
        countPaints()
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(cell, forKey: .cell)
        if tile != cell { try container.encode(tile, forKey: .tile) }
        try container.encode(step, forKey: .step)
        try container.encode(density, forKey: .density)
        try container.encodeIfPresent(elevation, forKey: .elevation)
        if !isSolid { try container.encode(isSolid, forKey: .isSolid) }
        if !hasShades { try container.encode(hasShades, forKey: .hasShades) }
        if placement.matrix != .identity { try container.encode(placement, forKey: .placement) }
        try container.encode(paints, forKey: .paints)
        // Always in the same order, so that a step of the history only differs where something has changed.
        let keys = chunks.keys.sorted { ($0.y, $0.x) < ($1.y, $1.x) }
        try container.encode(keys.map { key in
            let chunk = chunks[key]!, painted = chunk.painted.sorted { $0.key.code < $1.key.code }.flatMap { [$0.key.code, UInt32($0.value)] }
            let cells = LevelCell.pack(chunk.cells)
            return StoredChunk(x: key.x, z: key.y, cells: cells.first, painted: painted.isEmpty ? nil : painted.bytes, more: cells.second)
        }, forKey: .chunks)
    }
}
