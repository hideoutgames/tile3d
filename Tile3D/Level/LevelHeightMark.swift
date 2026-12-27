import Foundation
import simd

/// A place on a map that tells how high it is. Every tile that lies higher or lower than the ground has one.
///
/// On a fine grid, a tile can have parts of different heights. Then each of them has its own, as long as nothing connects them.
nonisolated struct LevelHeightMark: Equatable {
    /// The first cell, and how many of them have the room for the number.
    var place: SIMD2<Int>
    var size: SIMD2<Int>
    /// In parts of a step.
    var height: Int32

    /// All cells around it.
    var border: [SIMD2<Int>] {
        let across = (-1...size.x).flatMap { [SIMD2($0, -1), SIMD2($0, size.y)] }, down = (0..<size.y).flatMap { [SIMD2(-1, $0), SIMD2(size.x, $0)] }
        return (across + down).map { place &+ $0 }
    }

    /// Looks at a whole tile. `height` is nil where a number would make no sense, such as on a slope.
    static func marks(ofTileAt corner: SIMD2<Int>, cells count: Int, height: (SIMD2<Int>) -> Int32?) -> [LevelHeightMark] {
        guard count > 1 else { return height(corner).flatMap { $0 == 0 ? nil : [LevelHeightMark(place: corner, size: .one, height: $0)] } ?? [] }
        var rest = (0..<count * count).map { height(corner &+ SIMD2($0 % count, $0 / count)) }
        if let first = rest[0], rest.allSatisfy({ $0 == first }) { return first == 0 ? [] : [LevelHeightMark(place: corner, size: SIMD2(count, count), height: first)] }
        var marks: [LevelHeightMark] = []
        for index in rest.indices {
            guard let own = rest[index], own != 0 else { continue }
            let first = SIMD2(index % count, index / count)
            func isSame(_ place: SIMD2<Int>) -> Bool { all(place .>= 0) && all(place .< count) && rest[place.y * count + place.x] == own }
            var size = SIMD2(1, 1)
            while isSame(first &+ SIMD2(size.x, 0)) { size.x += 1 }
            while (0..<size.x).allSatisfy({ isSame(first &+ SIMD2($0, size.y)) }) { size.y += 1 }
            marks.append(LevelHeightMark(place: corner &+ first, size: size, height: own))
            // Everything connected has its number now.
            var next = [first]
            while let place = next.popLast() {
                guard isSame(place) else { continue }
                rest[place.y * count + place.x] = nil
                next += LevelSide.allCases.map { place &+ $0.way }
            }
        }
        return marks
    }
}
