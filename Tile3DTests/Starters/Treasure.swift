import Foundation
import simd
@testable import Tile3D

/// A large chest full of gold. The lid is a layer of its own and opens with an animation.
enum Treasure {
    private static let width: Float = 32, height: Float = 15, depth: Float = 20
    /// The lid from the front to the back, as distance from the middle and height above the box.
    private static let arch: [SIMD2<Float>] = [SIMD2(10, 0), SIMD2(10, 5), SIMD2(6, 10), SIMD2(-6, 10), SIMD2(-10, 5), SIMD2(-10, 0)]

    static func project() -> Project {
        let land = Ground([" rrrr ", "rrrrrr", "rrrrrr", " rrrr "], depth: 2).build()
        var box = Sculptor(), lid = Sculptor(), gold = Sculptor()
        buildBox(&box)
        buildLid(&lid)
        let place = SIMD3<Float>(0, 0, -10)

        // Gold in the box and next to it
        gold.add(heap(SIMD2(28, 16), height: 8, salt: 3), at: SIMD3(0, 10, 0))
        gold.box(SIMD3(-9, 13, 1), SIMD3(4, 5, 4)) { side in side == .bottom ? nil : Skin(4, 13, 2, 2) }
        gold.taper(SIMD3(7, 14, 3), bottom: SIMD2(3, 3), top: SIMD2(5, 5), height: 5, skin: Tile.gold, cap: Skin(5, 13, 2, 2))
        var scene = Sculptor()
        scene.add(gold, at: place)
        scene.add(heap(SIMD2(18, 14), height: 6, salt: 5), at: SIMD3(-22, 0, 14))
        scene.add(heap(SIMD2(12, 10), height: 4, salt: 7), at: SIMD3(12, 0, 18))
        scene.add(gem(9), at: SIMD3(-15, 3, 10))
        scene.add(gem(7), at: SIMD3(26, 0, 12))
        scene.add(gem(5), at: SIMD3(31, 0, 9))
        scene.add(Piece.barrel(), at: SIMD3(28, 0, -14))
        scene.add(Piece.rock(height: 12, salt: 14), at: SIMD3(-29, 0, -16))
        scene.add(Piece.rock(height: 6, salt: 15), at: SIMD3(-31, 0, 0))

        var chest = Sculptor(), top = Sculptor()
        chest.add(box, at: place)
        top.add(lid, at: place)
        var project = Scene.project("treasure", [("Ground", land), ("Chest", chest), ("Lid", top), ("Treasure", scene)])
        project.layers[2].pivot = (place + SIMD3(0, height, -depth / 2)) / 16
        var clip = Clip(name: "Open", frameCount: 36, framesPerSecond: 24, loops: false)
        clip.updateTrack(.layer(project.layers[2].id)) { track in
            func turn(_ degrees: Float) -> Pose { Pose(rotation: simd_quatf(angle: -degrees * .pi / 180, axis: .right)) }
            for (frame, degrees) in [(0, Float(0)), (4, 0), (7, 6), (9, 0), (18, 112), (22, 100), (26, 105)] { track.setKey(Keyframe(frame: frame, pose: turn(degrees))) }
        }
        clip.id = UUID(named: "treasure open")
        project.clips = [clip]
        return project
    }

    // MARK: Parts

    private static func buildBox(_ part: inout Sculptor) {
        for side in [BlockSide.front, .right, .back, .left] {
            let (right, up) = Sculptor.axes(side), out = cross(right, up)
            let isEnd = abs(out.x) > 0.5
            let length = isEnd ? depth : width, distance = isEnd ? width / 2 : depth / 2
            let start = out * distance - right * length / 2
            part.wood(start, right: right, up: up, width: Int(length), height: Int(height))
            // Gold along the edges, one pixel proud of the wood
            part.strap(start, right: right, up: up, width: Int(length), height: 2, isUpright: false)
            part.strap(start + up * (height - 2), right: right, up: up, width: Int(length), height: 2, isUpright: false)
            for x in isEnd ? [0, length - 3] : [0, 7, length - 10, length - 3] {
                part.strap(start + right * x + up * 2, right: right, up: up, width: 3, height: Int(height) - 4, isUpright: true)
            }
            if isEnd {
                part.framed(start + right * (length / 2 - 3) + up * 5 + out, right: right, up: up, width: 6, height: 4, x: 5, y: 186)
            }
        }
        part.box(SIMD3(-width / 2, 0, -depth / 2), SIMD3(width, 0, depth)) { $0 == .bottom ? Tile.crateBottom : nil }
        part.rim(from: SIMD2(-width / 2, -depth / 2), to: SIMD2(width / 2, depth / 2), y: height, inset: 2, x: 80, line: 64)
        for side in [BlockSide.front, .right, .back, .left] {
            let (right, up) = Sculptor.axes(side), out = cross(right, up)
            let isEnd = abs(out.x) > 0.5
            let length = (isEnd ? depth : width) - 4, distance = (isEnd ? width : depth) / 2 - 2
            part.wood(out * distance + right * length / 2 + up * 8, right: -right, up: up, width: Int(length), height: Int(height) - 8)
        }
    }

    private static func buildLid(_ part: inout Sculptor) {
        func point(_ x: Float, _ index: Int, grow: Float = 0) -> SIMD3<Float> {
            let p = arch[index]
            let away = SIMD2(p.x == 0 ? 0 : (p.x > 0 ? grow : -grow), index == 2 || index == 3 ? grow : 0)
            return SIMD3(x, height + p.y + away.y, p.x + away.x)
        }
        let lengths = [5, 6, 12, 6, 5]
        for index in 0..<5 {
            var x = -width / 2
            while x < width / 2 {
                part.quad([point(x, index), point(x + 8, index), point(x + 8, index + 1), point(x, index + 1)], x: 4, y: 148, width: 8, height: min(lengths[index], 8))
                x += 8
            }
            for x in [-width / 2, -width / 2 + 7, width / 2 - 10, width / 2 - 3] {
                part.quad([point(x, index, grow: 1), point(x + 3, index, grow: 1), point(x + 3, index + 1, grow: 1), point(x, index + 1, grow: 1)], x: 0, y: 146, width: 3, height: lengths[index])
                for (edge, isRight) in [(x, false), (x + 3, true)] {
                    let corners = [point(edge, index), point(edge, index + 1), point(edge, index + 1, grow: 1), point(edge, index, grow: 1)]
                    part.quad(isRight ? corners : [corners[1], corners[0], corners[3], corners[2]], x: 2, y: 146, width: 1, height: lengths[index])
                }
            }
        }
        for side in [Float(1), -1] {
            let x = side * width / 2
            for order in [[0, 5, 4, 1], [1, 4, 3, 2]] {
                part.map((side > 0 ? order : order.reversed()).map { point(x, $0) }) { SIMD2(8 - $0.z * side * 0.4, 158 - ($0.y - height)) }
            }
        }
        part.box(SIMD3(-width / 2, height, -depth / 2), SIMD3(width, 0, depth)) { $0 == .bottom ? Tile.crateBottom : nil }
        // The lock hangs down over the box.
        part.box(SIMD3(-3, height - 4, depth / 2 + 1), SIMD3(6, 7, 2)) {
            switch $0 {
            case .front: Skin(0, 10, 5, 4)
            case .back: nil
            default: Skin(4, 9, 4, 4)
            }
        }
    }

    /// Coins piled up into a flat hill.
    private static func heap(_ size: SIMD2<Float>, height: Float, salt: UInt64) -> Sculptor {
        var part = Sculptor()
        func ring(_ share: Float, _ y: Float) -> [SIMD3<Float>] {
            (0..<8).map { index in
                let angle = (Float(index) + 0.5) / 8 * 2 * .pi
                let p = SIMD3(sin(angle) * size.x / 2 * share, y, cos(angle) * size.y / 2 * share)
                return (p + SIMD3(Dice.at(p, -1...1, salt: salt), 0, Dice.at(p, -1...1, salt: salt + 1)) * (y > 0 ? 1 : 0)).rounded(.toNearestOrAwayFromZero)
            }
        }
        let low = ring(1, 0), high = ring(0.55, (height * 0.7).rounded()), top = SIMD3<Float>(0, height, 0)
        func uv(_ p: SIMD3<Float>) -> SIMD2<Float> { SIMD2(8 + p.x * 7.5 / (size.x / 2), 216 + p.z * 7.5 / (size.y / 2)) }
        for index in 0..<8 {
            let next = (index + 1) % 8
            part.map([low[index], low[next], high[next], high[index]], uv: uv)
            part.map([high[index], high[next], top], uv: uv)
        }
        return part
    }

    private static func gem(_ size: Float) -> Sculptor {
        var part = Sculptor()
        let half = (size / 2).rounded(), shoulder = (size * 0.8).rounded()
        part.taper(.zero, bottom: SIMD2(half, half), top: SIMD2(size, size) * 0.8, height: shoulder, lean: SIMD2(1, 0), skin: Tile.ice)
        part.taper(SIMD3(1, shoulder, 0), bottom: SIMD2(size, size) * 0.8, top: SIMD2(1, 1), height: half, skin: Tile.ice, cap: Skin(4, 13, 4, 3))
        return part
    }
}

private extension Sculptor {
    /// Dark planks from the lid of the chest, repeated in pieces of eight pixels.
    mutating func wood(_ origin: Point, right: Point, up: Point, width: Int, height: Int) {
        var top = height
        while top > 0 {
            let tall = min(8, top)
            var left = 0
            while left < width {
                let wide = min(8, width - left), low = origin + right * Float(left) + up * Float(top - tall)
                quad([low, low + right * Float(wide), low + right * Float(wide) + up * Float(tall), low + up * Float(tall)], x: 4, y: 148, width: wide, height: tall)
                left += wide
            }
            top -= tall
        }
    }

    /// A band of gold that stands out one pixel.
    mutating func strap(_ origin: Point, right: Point, up: Point, width: Int, height: Int, isUpright: Bool) {
        let out = cross(right, up)
        var left = 0
        while left < width {
            let wide = min(16, width - left)
            let low = origin + out + right * Float(left), w = right * Float(wide), h = up * Float(height)
            quad([low, low + w, low + w + h, low + h], x: 0, y: isUpright ? 146 : 158, width: wide, height: height)
            quad([low + h, low + w + h, low + w + h - out, low + h - out], x: 0, y: 144, width: wide, height: 1)
            quad([low - out, low + w - out, low + w, low], x: 0, y: 159, width: wide, height: 1)
            left += wide
        }
        let w = right * Float(width), h = up * Float(height), low = origin + out
        quad([low - out, low, low + h, low + h - out], x: 0, y: 146, width: 1, height: min(height, 12))
        quad([low + w, low + w - out, low + w - out + h, low + w + h], x: 2, y: 146, width: 1, height: min(height, 12))
    }
}
