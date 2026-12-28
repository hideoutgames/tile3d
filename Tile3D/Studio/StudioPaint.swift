import Foundation
import simd

/// The colors of a divided sprite from the front and from behind, and the shape that every part has without the line around it.
nonisolated struct StudioPaint: Sendable {
    let width: Int
    let height: Int
    /// The part that every pixel belongs to once the line is gone, or -1.
    let owners: [Int]
    /// Seen from the front, both of them. Clear where no part is.
    let front: [RGBA]
    let back: [RGBA]
    /// What a part has behind others that stand in front of it, such as clothes behind a beard. Nobody has drawn that, so it goes on with the colors beside it.
    let covered: [Int: [Int: RGBA]]

    init(_ sprite: StudioSprite, _ recipe: StudioRecipe) {
        let width = sprite.width, count = sprite.isSolid.count, all = 0..<count
        var owners = recipe.owners, front = [RGBA](repeating: .clear, count: count)
        let drops = !recipe.keepsOutline && sprite.hasOutline, isDrawn = drops ? sprite.isDrawn : []
        if drops { for index in all where sprite.isRim[index] { owners[index] = -1 } }
        // Without its line a part can be gone, such as something that is as thin as that.
        for part in recipe.parts.indices where !owners.contains(part) { for index in all where recipe.owners[index] == part { owners[index] = part } }
        let inside = Dictionary(grouping: all.filter { owners[$0] >= 0 && !sprite.isLine[$0] }) { owners[$0] }
        for index in all where owners[index] >= 0 {
            front[index] = sprite.image.pixels[index]
            guard drops, sprite.isLine[index] else { continue }
            // Lines that somebody has drawn on a part stay. Those between two parts would be a dark stripe at the edge of one of them.
            let beside = Set(StudioSprite.around(index, width: width, count: count, steps: sprite.lineWidth).filter { owners[$0] >= 0 && !sprite.isLine[$0] }.map { owners[$0] })
            if !isDrawn[index] || beside != [owners[index]], let near = Self.nearest(to: index, width: width, among: inside[owners[index]] ?? []) { front[index] = sprite.image.pixels[near] }
        }
        (self.width, height, self.owners, self.front) = (width, sprite.height, owners, front)

        var back = front, covered: [Int: [Int: RGBA]] = [:]
        for (number, part) in recipe.parts.enumerated() {
            let pixels = Set(all.filter { owners[$0] == number })
            // Lines that stay are on the back as well, but they are nothing that would go around a body.
            if part.back == .plain { for (index, color) in Self.plain(drops ? pixels : pixels.filter { !sprite.isLine[$0] }, front, width: width) { back[index] = color } }
            let hidden = Self.covered(pixels, owners, width: width)
            if !hidden.isEmpty {
                let rows = Dictionary(grouping: pixels) { $0 / width }
                covered[number] = Dictionary(uniqueKeysWithValues: hidden.map { ($0, front[Self.nearest(to: $0, width: width, among: rows[$0 / width] ?? Array(pixels))!]) })
            }
        }
        (self.back, self.covered) = (back, covered)
    }

    private static func nearest(to index: Int, width: Int, among others: [Int]) -> Int? {
        let (x, y) = (index % width, index / width)
        var best: (way: Int, index: Int)?
        for other in others {
            let (across, down) = (other % width - x, other / width - y)
            // Rows go on around a body, so the same row is better than another one.
            let next = (way: across * across + down * down * 3, index: other)
            if best.map({ next < $0 }) ?? true { best = next }
        }
        return best?.index
    }

    // MARK: Behind

    /// What changes on a part that shows no face behind. Only what reaches the side of a part goes around it, such as hair, a belt or a sleeve.
    private static func plain(_ pixels: Set<Int>, _ colors: [RGBA], width: Int) -> [(Int, RGBA)] {
        let tones = Dictionary(uniqueKeysWithValues: Set(pixels.map { colors[$0] }).map { ($0, $0.lab) })
        func isAlike(_ a: Int, _ b: Int) -> Bool { StudioSprite.gap(tones[colors[a]]!, tones[colors[b]]!) < 0.075 }
        func neighbors(_ index: Int) -> [Int] { StudioSprite.neighbors(index, width: width, count: colors.count).filter(pixels.contains) }
        /// Whether the row of a part ends here.
        func isEnd(_ index: Int) -> Bool { index % width == 0 || index % width == width - 1 || !pixels.contains(index - 1) || !pixels.contains(index + 1) }

        var rest = pixels, areas: [Set<Int>] = []
        for start in pixels.sorted() where rest.remove(start) != nil {
            var piece: Set<Int> = [start], open = [start]
            while let index = open.popLast() {
                for next in neighbors(index) where isAlike(index, next) && rest.remove(next) != nil {
                    piece.insert(next)
                    open.append(next)
                }
            }
            areas.append(piece)
        }
        var gone: Set<Int> = []
        for piece in areas where piece.count * 10 <= pixels.count * 3 && !piece.contains(where: isEnd) { gone.formUnion(piece) }
        // The dark line around a soft picture is not known as one, so whatever is dark only goes around something dark.
        func isDark(_ index: Int) -> Bool { tones[colors[index]]!.x < 0.3 }
        let isBright = pixels.count(where: isDark) * 3 < pixels.count
        // Hair comes down on both sides of a face, and a jacket on both sides of a shirt. Behind, they go all the way.
        for (_, row) in Dictionary(grouping: pixels, by: { $0 / width }) {
            // The outermost pixels can be only an edge, so it takes a few of them until both sides look the same.
            guard let first = row.min(), let last = row.max(), last - first + 1 == row.count,
                  let inset = (0...max(row.count / 8, 1)).first(where: { first + $0 <= last - $0 && isAlike(first + $0, last - $0) && !(isBright && isDark(first + $0)) }) else { continue }
            gone.formUnion((first + inset...last - inset).filter { !isAlike($0, first + inset) && !isAlike($0, last - inset) })
        }
        guard gone.count < pixels.count else { return [] }
        let kept = Array(pixels.subtracting(gone)), rows = Dictionary(grouping: kept) { $0 / width }
        return gone.compactMap { index in nearest(to: index, width: width, among: rows[index / width] ?? kept).map { (index, colors[$0]) } }
    }

    /// The pixels of others that a piece of a part has on both sides.
    private static func covered(_ pixels: Set<Int>, _ owners: [Int], width: Int) -> Set<Int> {
        var result: Set<Int> = []
        for piece in pieces(pixels, width: width) {
            let rows = Dictionary(grouping: piece) { $0 / width }
            for (row, inRow) in rows {
                let inRow = inRow.sorted()
                for (a, b) in zip(inRow, inRow.dropFirst()) where b > a + 1 {
                    let between = a + 1..<b
                    // A gap that shows nothing at all is a gap, and stays one.
                    if between.allSatisfy({ owners[$0] >= 0 && $0 / width == row }) { result.formUnion(between) }
                }
            }
        }
        // A single row is only where two parts meet, such as a crown and its trunk.
        return pieces(result, width: width).filter { Set($0.map { $0 / width }).count > 1 }.reduce(into: []) { $0.formUnion($1) }
    }

    /// Everything that hangs together, from left to right.
    static func pieces(_ pixels: Set<Int>, width: Int) -> [Set<Int>] {
        var rest = pixels, result: [Set<Int>] = []
        for start in pixels.sorted() where rest.remove(start) != nil {
            var piece: Set<Int> = [start], open = [start]
            while let index = open.popLast() {
                let x = index % width
                for next in [x > 0 ? index - 1 : -1, x < width - 1 ? index + 1 : -1, index - width, index + width] where rest.remove(next) != nil {
                    piece.insert(next)
                    open.append(next)
                }
            }
            result.append(piece)
        }
        func middle(_ piece: Set<Int>) -> Float { Float(piece.reduce(0) { $0 + $1 % width }) / Float(piece.count) }
        return result.sorted { middle($0) < middle($1) }
    }
}
