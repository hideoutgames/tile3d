import simd
@testable import Tile3D

/// A cat that sleeps, curled up, with its nose on its paws.
extension Piece {
    private static func fur(_ dx: Int, _ dy: Int) -> Art { .room(4, 3, dx, dy) }

    /// Every part that moves on its own, built where it lies.
    static func cat() -> (body: Sculptor, back: Sculptor, head: Sculptor, ear: Sculptor, tail: Sculptor) {
        var body = Sculptor(), back = Sculptor(), head = Sculptor(), ear = Sculptor(), tail = Sculptor()
        // Two boxes across each other make the outline round.
        body.box(SIMD3(-7, 0, -4), SIMD3(13, 3, 7), around: fur(9, 9), top: fur(18, 1), without: [.bottom])
        body.box(SIMD3(-6, 0, -5), SIMD3(11, 4, 9), around: fur(10, 9), top: fur(19, 0), without: [.bottom])
        // Paws below the chin
        for x in [Float(1), 5] { body.box(SIMD3(x, 0, 7), SIMD3(3, 1, 3), around: fur(40, 0), top: fur(40, 0), without: [.bottom]) }

        // The back begins inside of the body, so no gap opens when it rises.
        back.box(SIMD3(-5, 3, -4), SIMD3(9, 3, 7), around: fur(9, 13), top: fur(0, 9), without: [.bottom])
        back.box(SIMD3(-4, 6, -3), SIMD3(7, 1, 5), around: fur(10, 13), top: fur(1, 10), without: [.bottom])

        head.box(SIMD3(0, 1, 2), SIMD3(9, 6, 6)) { side in
            switch side {
            case .front: fur(0, 0)
            case .top: fur(9, 0)
            case .left: fur(31, 0)
            case .right: fur(31, 0).mirrored()
            case .back: fur(20, 1)
            case .bottom: nil
            }
        }
        head.box(SIMD3(3, 1, 8), SIMD3(3, 2, 1), around: fur(37, 0), top: fur(37, 2), bottom: fur(37, 2), without: [.back])
        // Ears are pointed, and pink inside.
        for x in [Float(0), 6] {
            var one = Sculptor()
            one.box(SIMD3(x, 7, 4), SIMD3(3, 1, 1)) { $0 == .front ? fur(43, 0) : $0 == .bottom ? nil : fur(43, 1) }
            one.box(SIMD3(x == 0 ? x : x + 1, 8, 4), SIMD3(2, 1, 1), around: fur(43, 1), top: fur(43, 1), without: [.bottom])
            if x == 0 { head.add(one) } else { ear.add(one) }
        }
        // The tail comes around from behind, and its light tip lies in front.
        tail.box(SIMD3(-9, 0, -2), SIMD3(2, 2, 6), around: fur(23, 9), top: fur(23, 9).turned(), without: [.bottom])
        tail.box(SIMD3(-8, 0, 4), SIMD3(5, 2, 2), around: fur(23, 9), top: fur(23, 9), without: [.bottom])
        tail.box(SIMD3(-4, 0, 5), SIMD3(4, 2, 2), around: fur(29, 9), top: fur(29, 9), without: [.bottom])
        return (body, back, head, ear, tail)
    }

    /// A ball of wool with a loose end.
    static func wool() -> Sculptor {
        var part = Sculptor()
        let thread = Art.room(6, 6)
        for size in [SIMD3<Float>(5, 3, 3), SIMD3(3, 5, 3), SIMD3(3, 3, 5)] {
            part.box(SIMD3(0, 2.5, 0) - size / 2, size, around: thread.moved(Int(size.y), 0), top: thread, bottom: thread)
        }
        for (x, z, long) in [(Float(-6), Float(2), Float(5)), (-9, 3, 3), (-8, 4, 5)] {
            part.picture(SIMD3(x, 0.15, z), right: .right, up: -.forward, width: Int(long), height: 1, thread.moved(0, 8))
        }
        return part
    }
}
