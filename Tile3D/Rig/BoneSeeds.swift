import simd

/// Finds out which parts of a model its bones run through. Everything else goes with one of those.
nonisolated struct BoneSeeds {
    /// What each block belongs to. Blocks can be told apart in pieces that several bones run through. All others stay whole.
    private(set) var parts: [Int]
    /// The bone that runs through each part, or -1.
    private(set) var bones: [Int]
    /// How thick the model is around each bone.
    private(set) var thickness: [Float]
    /// Whether a part is a piece of its own that no bone runs through, such as a hat or a sword.
    private(set) var isThing: [Bool]

    private static let count = 24

    private struct Sample {
        var cell: Int
        /// How far it is to the closest side of the piece along each axis. Endless along the bone itself.
        var room: SIMD3<Float>
    }

    /// `distances` tell how far every cell is away from every bone, cell by cell. Bones may miss thin tiles by `reach`.
    init(_ grid: SolidGrid, _ skeleton: [Bone], distances: [Float], reach: Float) {
        parts = Array(0..<grid.blockCount)
        bones = [Int](repeating: -1, count: grid.blockCount)
        isThing = [Bool](repeating: false, count: grid.blockCount)

        // What each bone runs through, piece by piece.
        let samples = Self.samples(grid, skeleton, reach: reach)
        let own: [[Int]] = samples.map { samples in
            let shares = samples.mapValues { Float($0.count { $0 != nil }) / Float(Self.count) }
            let most = shares.filter { $0.value >= 0.5 }.keys.sorted()
            // Without a bone that is mostly inside, the longest stretch counts.
            return most.isEmpty ? shares.max { ($0.value * skeleton[$0.key].length, $1.key) < ($1.value * skeleton[$1.key].length, $0.key) }.map { [$0.key] } ?? [] : most
        }
        let thickness = skeleton.indices.map { bone in
            let rooms = samples.flatMap { $0[bone]?.compactMap { $0?.room.min() } ?? [] }.sorted()
            return rooms.isEmpty ? reach : rooms[rooms.count / 2] * 2
        }
        self.thickness = thickness

        var firsts = [Int](repeating: -1, count: grid.pieceCount)
        for cell in grid.cells where own[Int(cell.piece)].count < 2 {
            let piece = Int(cell.piece), block = Int(cell.block)
            if firsts[piece] < 0 { firsts[piece] = block }
            parts[block] = firsts[piece]
            isThing[firsts[piece]] = own[piece].isEmpty
        }
        for (piece, bones) in own.enumerated() where bones.count == 1 && firsts[piece] >= 0 { self.bones[firsts[piece]] = bones[0] }

        /// The joint may lie inside of the body that a limb hangs from, so the bone only counts after this share of it.
        func start(_ bone: Int) -> Float { skeleton[bone].parent == nil ? 0 : min(0.2, thickness[bone] / 4 / max(skeleton[bone].length, 1e-4)) }
        // Right beside a bone, everything follows it, as far as there is the same room on both sides.
        var amounts: [Int: [Int: Float]] = [:]
        for (index, cell) in grid.cells.enumerated() where own[Int(cell.piece)].count > 1 {
            let piece = Int(cell.piece), row = index * skeleton.count
            let nearest = own[piece].min { distances[row + $0] < distances[row + $1] }!, bone = skeleton[nearest], along = bone.tail - bone.head
            let share = dot(cell.center - bone.head, along) / max(length_squared(along), 1e-10)
            guard share >= start(nearest), share <= 1, let sample = samples[piece][nearest]?[min(Int(share * Float(Self.count)), Self.count - 1)],
                  all(simd_abs(cell.center - bone.head - along * share) .< sample.room * 0.85) else { continue }
            amounts[Int(cell.block), default: [:]][nearest, default: 0] += cell.volume
        }
        // A bone in something thin still runs through it.
        for (piece, samples) in samples.enumerated() where own[piece].count > 1 {
            for (bone, samples) in samples where own[piece].contains(bone) {
                for (index, sample) in samples.enumerated() where Float(index) >= Float(Self.count) * start(bone) {
                    guard let sample else { continue }
                    amounts[Int(grid.cells[sample.cell].block), default: [:]][bone, default: 0] += grid.cells[sample.cell].volume * 1e-3
                }
            }
        }
        for (block, amounts) in amounts { bones[block] = amounts.max { ($0.value, $1.key) < ($1.value, $0.key) }!.key }
    }

    /// Follows each bone from its joint to its end. Tells for each piece which bones run through it, and where.
    private static func samples(_ grid: SolidGrid, _ skeleton: [Bone], reach: Float) -> [[Int: [Sample?]]] {
        var volumes = [Float](repeating: 0, count: grid.pieceCount)
        for cell in grid.cells { volumes[Int(cell.piece)] += cell.volume }
        var result: [[Int: [Sample?]]] = Array(repeating: [:], count: grid.pieceCount)
        for (number, bone) in skeleton.enumerated() {
            for index in 0..<count {
                let point = simd_mix(bone.head, bone.tail, SIMD3(repeating: (Float(index) + 0.5) / Float(count)))
                // The tightest piece around a bone is the one that it was made for.
                guard let cell = cells(at: point, in: grid, reach: reach).min(by: { volumes[Int(grid.cells[$0].piece)] < volumes[Int(grid.cells[$1].piece)] }) else { continue }
                let sample = Sample(cell: cell, room: room(around: point, cell, in: grid, along: bone.tail - bone.head))
                result[Int(grid.cells[cell].piece)][number, default: Array(repeating: nil, count: count)][index] = sample
            }
        }
        return result
    }

    /// What lies at a point, or right beside it when nothing does.
    private static func cells(at point: SIMD3<Float>, in grid: SolidGrid, reach: Float) -> [Int] {
        guard let place = grid.place(at: point) else { return [] }
        let own = grid.cells(at: place)
        guard own.isEmpty else { return own }
        let index = SIMD3(place % grid.count.x, place / grid.count.x % grid.count.y, place / (grid.count.x * grid.count.y))
        var best: (cells: [Int], away: Float) = ([], reach)
        for axis in 0..<3 {
            for way in [1, -1] {
                var number = index[axis] + way
                while number >= 0, number < grid.count[axis] {
                    let away = abs((way > 0 ? grid.lines[axis][number] : grid.lines[axis][number + 1]) - point[axis])
                    guard away <= best.away else { break }
                    let cells = grid.cells(at: place + (number - index[axis]) * grid.strides[axis])
                    if !cells.isEmpty { best = (cells, away) }
                    number += way
                }
            }
        }
        return best.cells
    }

    private static func room(around point: SIMD3<Float>, _ cell: Int, in grid: SolidGrid, along bone: SIMD3<Float>) -> SIMD3<Float> {
        let direction = simd_abs(bone.normalizedOrZero)
        var result = SIMD3<Float>(repeating: .infinity)
        for axis in 0..<3 where direction[axis] < 0.9 {
            result[axis] = min(grid.room(from: point, in: cell, along: axis, forward: true), grid.room(from: point, in: cell, along: axis, forward: false))
        }
        // Around a bone that stands at an angle, the axes do not tell how thick anything is.
        let least = result.min()
        for axis in 0..<3 where direction[axis] > 0.3 && direction[axis] < 0.9 { result[axis] = least }
        return result
    }
}
