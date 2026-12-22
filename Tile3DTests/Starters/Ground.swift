import simd
@testable import Tile3D

/// A floating piece of land, drawn as a map with one letter per tile.
///
/// `g` is grass, `p` is a path, `w` is water, `r` is rock and a space is nothing. The first line is the far edge.
struct Ground {
    private let map: [[Character]]
    /// The tile that ends up at the origin.
    private let middle: SIMD2<Int>
    private let depth: Int

    init(_ lines: [String], depth: Int = 4) {
        map = lines.map(Array.init)
        middle = SIMD2((lines.map(\.count).max() ?? 0) / 2, lines.count / 2)
        self.depth = depth
    }

    private func at(_ x: Int, _ z: Int) -> Character {
        map.indices.contains(z) && map[z].indices.contains(x) ? map[z][x] : " "
    }

    /// Tiles to the nearest edge, so that the land gets thinner toward its sides.
    private func reach(_ x: Int, _ z: Int) -> Int {
        guard at(x, z) != " " else { return 0 }
        var steps = 1
        while steps < 6 {
            for dx in -steps...steps {
                for dz in -steps...steps where abs(dx) + abs(dz) <= steps && at(x + dx, z + dz) == " " { return steps }
            }
            steps += 1
        }
        return steps
    }

    private func top(_ x: Int, _ z: Int) -> Skin? {
        switch at(x, z) {
        case "r": return Tile.rockTop
        case "w": return nil
        case "p":
            // A path that runs off the land stays open at that end.
            func isPath(_ dx: Int, _ dz: Int) -> Bool { [" ", "p"].contains(at(x + dx, z + dz)) }
            let column = isPath(-1, 0) ? (isPath(1, 0) ? 1 : 2) : 0, row = isPath(0, -1) ? (isPath(0, 1) ? 1 : 2) : 0
            return Tile.path(column, row)
        default: return Tile.grassTop
        }
    }

    func build() -> Sculptor {
        var cells: Set<SIMD3<Int>> = []
        for z in map.indices {
            for x in map[z].indices where map[z][x] != " " {
                let layers = min(depth, 1 + reach(x, z) * depth / 3)
                for layer in 0..<layers { cells.insert(SIMD3(x - middle.x, -1 - layer, z - middle.y)) }
            }
        }
        var land = Sculptor()
        land.blocks(cells) { cell, side in
            let kind = at(cell.x + middle.x, cell.z + middle.y)
            switch (side, cell.y) {
            case (.top, -1): return top(cell.x + middle.x, cell.z + middle.y)
            case (_, -1) where kind == "r": return Tile.rock
            case (_, _) where kind == "r": return Tile.darkRock
            case (.top, _), (.bottom, -1): return Tile.dirt
            case (_, -1): return kind == "p" ? Tile.dirt : Tile.grassSide
            case (_, -2): return (cell.x &* 7 &+ cell.z &* 3) % 3 == 0 ? Tile.stonyDirt : Tile.dirt
            case (_, -3): return Tile.rock
            default: return Tile.darkRock
            }
        }
        land.roundEdges()

        for z in map.indices {
            for x in map[z].indices where map[z][x] == "w" {
                let corner = SIMD3(Float(x - middle.x), 0, Float(z - middle.y)) * 16
                land.box(corner + SIMD3(0, -4, 0), SIMD3(16, 0, 16)) { $0 == .top ? Tile.water : nil }
                // The banks look inward, so each one belongs to the opposite side of its neighbor.
                for (dx, dz, side) in [(0, -1, BlockSide.front), (0, 1, .back), (-1, 0, .right), (1, 0, .left)] where at(x + dx, z + dz) != "w" {
                    let bank = corner + SIMD3(Float(dx), 0, Float(dz)) * 16 + SIMD3(0, -4, 0)
                    land.box(bank, SIMD3(16, 4, 16)) { $0 == side ? Tile.grassSide : nil }
                }
            }
        }
        return land
    }
}

extension Sculptor {
    /// Turns the steps along the edge of the land into a soft outline, and makes the rock below it uneven.
    mutating func roundEdges() {
        var around: [Int: Set<Int>] = [:]
        for edge in mesh.uniqueEdges {
            around[edge.a, default: []].insert(edge.b)
            around[edge.b, default: []].insert(edge.a)
        }
        // On top, only corners with a side below them move, and only along the edge.
        var below: Set<Int> = []
        for face in mesh.faces.indices where abs(mesh.normal(of: face).y) < 0.5 { below.formUnion(mesh.faces[face].indices) }
        for pass in 0..<2 {
            let old = mesh.vertices.map { $0.position / Self.pixel }
            mesh.updateVertices(mesh.vertices.indices) { index, vertex in
                let p = old[index], isTop = p.y > -1
                guard !isTop || below.contains(index) else { return }
                let near = (around[index] ?? []).filter { isTop ? old[$0].y > -1 && below.contains($0) : true }
                guard near.count > 1 else { return }
                let average = near.map { old[$0] }.reduce(.zero, +) / Float(near.count)
                var next = simd_mix(p, average, SIMD3(repeating: isTop ? 0.5 : 0.35))
                if isTop { next.y = 0 }
                if pass == 1, !isTop { next += SIMD3(Dice.at(p, -2...2, salt: 1), p.y < -40 ? Dice.at(p, -6...3, salt: 2) : 0, Dice.at(p, -2...2, salt: 3)) }
                vertex.position = next.rounded(.toNearestOrAwayFromZero) * Self.pixel
            }
        }
    }
}
