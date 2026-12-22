import simd
@testable import Tile3D

/// A half timbered cottage with a steep roof. The door looks to the front, the ground is at zero.
enum Cottage {
    /// The roof line from the ridge to the eaves, as distance from the middle and height below the ridge. Every step is one tile long.
    private static let line: [SIMD2<Float>] = [SIMD2(0, 0), SIMD2(8, 14), SIMD2(17, 27), SIMD2(27, 39), SIMD2(40, 48)]
    private static let ridge: Float = 91
    private static let thickness: Float = 3
    private static let size = SIMD2<Float>(64, 48)

    static func walls() -> Sculptor {
        var part = Sculptor()
        let half = size / 2, floor: Float = 6

        // Foundation
        for side in [BlockSide.front, .right, .back, .left] {
            part.box(SIMD3(-half.x - 2, 0, -half.y - 2), SIMD3(size.x + 4, floor, size.y + 4)) { $0 == side ? Tile.stoneCap : nil }
        }
        part.rim(from: -half - 2, to: half + 2, y: floor, inset: 2, x: 48, line: 49)

        // Walls. Three rows of tiles, the upper one cut in half.
        let walls: [(side: BlockSide, width: Int, holes: [SIMD2<Int>: Skin])] = [
            (.front, 64, [SIMD2(1, 1): Tile.doorTop, SIMD2(1, 2): Tile.doorBottom, SIMD2(2, 1): Tile.litWindow]),
            (.back, 64, [SIMD2(1, 1): Tile.window, SIMD2(2, 1): Tile.window]),
            (.right, 48, [SIMD2(1, 1): Tile.litWindow]),
            (.left, 48, [SIMD2(1, 1): Tile.litWindow])
        ]
        for wall in walls {
            let (right, up) = Sculptor.axes(wall.side), out = cross(right, up)
            let start = out * (abs(out.x) > 0.5 ? half.x : half.y) - right * Float(wall.width) / 2
            for (row, y, height) in [(0, Float(38), 8), (1, 22, 16), (2, floor, 16)] {
                part.panel(start + up * y, right: right, up: up, width: wall.width, height: height) { column, _ in
                    let last = wall.width / 16 - 1
                    return wall.holes[SIMD2(column, row)] ?? Tile.plaster(column == 0 ? 0 : column == last ? 2 : 1, row)
                }
            }
        }

        // Gables reach up into the roof.
        for side in [BlockSide.front, .back] {
            let (right, up) = Sculptor.axes(side), out = cross(right, up)
            let levels = [SIMD2<Float>(half.x, 46), SIMD2(27, 50), SIMD2(17, 62), SIMD2(8, 75), SIMD2(1, 88)]
            for (low, high) in zip(levels, levels.dropFirst()) {
                part.shape([SIMD2(-low.x, low.y), SIMD2(low.x, low.y), SIMD2(high.x, high.y), SIMD2(-high.x, high.y)],
                           origin: out * half.y, right: right, up: up, skin: Tile.plaster(1, 1))
            }
            // A small window under the roof stands out a little.
            let window = out * half.y - right * 6 + up * 53
            part.quad([window + out, window + right * 12 + out, window + right * 12 + up * 13 + out, window + up * 13 + out], x: 50, y: 98, width: 12, height: 13)
            for (a, b) in [(SIMD3<Float>.zero, right * 12), (right * 12, right * 12 + up * 13), (right * 12 + up * 13, up * 13), (up * 13, .zero)] {
                part.quad([window + a, window + b, window + b + out, window + a + out], x: 80, y: 64, width: 12, height: 1)
            }
        }
        return part
    }

    static func roof() -> Sculptor {
        var part = Sculptor()
        let depth: Float = 64
        for side in [Float(1), -1] {
            func point(_ index: Int, _ z: Float, _ drop: Float = 0) -> SIMD3<Float> {
                SIMD3(line[index].x * side, ridge - line[index].y - drop, z * side)
            }
            for step in 0..<4 {
                let row = step == 0 ? 0 : step == 3 ? 2 : 1
                for tile in 0..<4 {
                    // Seen from outside, the tiles run from the near end to the far end on the right slope.
                    let near = depth / 2 - Float(tile) * 16, far = near - 16
                    let skin = Tile.roof(tile == 0 ? 0 : tile == 3 ? 2 : 1, row)
                    part.quad([point(step + 1, near), point(step + 1, far), point(step, far), point(step, near)], x: skin.column * 16, y: skin.row * 16, width: 16, height: 16)
                    part.quad([point(step, near, thickness), point(step, far, thickness), point(step + 1, far, thickness), point(step + 1, near, thickness)], x: 80, y: 64, width: 16, height: 16)
                    if step == 3 {
                        part.quad([point(4, near, thickness), point(4, far, thickness), point(4, far), point(4, near)], x: 96, y: 141, width: 16, height: 3)
                    }
                }
                // The ends show how thick the roof is.
                for end in [depth / 2, -depth / 2] {
                    let corners = [point(step, end, thickness), point(step + 1, end, thickness), point(step + 1, end), point(step, end)]
                    part.quad(end > 0 ? corners : [corners[1], corners[0], corners[3], corners[2]], x: 96, y: 141, width: 16, height: 3)
                }
            }
        }
        return part
    }

    static func chimney() -> Sculptor {
        var part = Sculptor()
        part.box(SIMD3(12, 58, -16), SIMD3(12, 30, 12)) { $0 == .top || $0 == .bottom ? nil : Tile.brick }
        part.box(SIMD3(11, 88, -17), SIMD3(14, 3, 14)) { $0 == .top || $0 == .bottom ? nil : Tile.stoneCap }
        part.rim(from: SIMD2(11, -17), to: SIMD2(25, -3), y: 91, inset: 3, x: 48, line: 48)
        part.box(SIMD3(14, 89, -14), SIMD3(8, 0, 8)) { $0 == .top ? Skin(5, 13, 6, 6) : nil }
        for side in [BlockSide.front, .right, .back, .left] {
            let (right, up) = Sculptor.axes(side), out = cross(right, up)
            let start = SIMD3<Float>(18, 89, -10) + out * 4 + right * 4
            part.quad([start, start - right * 8, start - right * 8 + up * 2, start + up * 2], x: 48, y: 52, width: 8, height: 1)
        }
        return part
    }

    /// The steps and the small roof in front of the door.
    static func porch() -> Sculptor {
        var part = Sculptor()
        let door: Float = -8, wall: Float = 24
        for (width, depth, y) in [(Float(24), Float(16), Float(0)), (20, 9, 3)] {
            part.box(SIMD3(door - width / 2, y, wall + 2), SIMD3(width, 3, depth)) { $0 == .back || $0 == .bottom ? nil : Tile.stoneCap }
        }
        for x in [door - 13, door + 11] {
            part.box(SIMD3(x, 0, wall + 13), SIMD3(2, 37, 2)) { $0 == .top || $0 == .bottom ? nil : Skin(0, 7, 0, 0) }
        }
        let left = door - 16, right = door + 16
        let back = SIMD2<Float>(wall, 45), front = SIMD2<Float>(wall + 18, 36)
        for (index, x) in [left, left + 16].enumerated() {
            func p(_ x: Float, _ place: SIMD2<Float>, _ drop: Float = 0) -> SIMD3<Float> { SIMD3(x, place.y - drop, place.x) }
            let column = index == 0 ? 0 : 2
            part.quad([p(x, front), p(x + 16, front), p(x + 16, back), p(x, back)], x: (5 + column) * 16, y: 8 * 16, width: 16, height: 16)
            part.quad([p(x + 16, front, 2), p(x, front, 2), p(x, back, 2), p(x + 16, back, 2)], x: 80, y: 64, width: 16, height: 16)
            part.quad([p(x, front, 2), p(x + 16, front, 2), p(x + 16, front), p(x, front)], x: 96, y: 141, width: 16, height: 2)
        }
        for x in [left, right] {
            let corners = [SIMD3(x, front.y - 2, front.x), SIMD3(x, back.y - 2, back.x), SIMD3(x, back.y, back.x), SIMD3(x, front.y, front.x)]
            part.quad(x > door ? corners : [corners[1], corners[0], corners[3], corners[2]], x: 96, y: 141, width: 16, height: 2)
        }
        return part
    }
}
