import simd
@testable import Tile3D

/// A cat that sleeps, curled up, with its nose on its paws and its tail around it.
extension Piece {
    private static func fur(_ dx: Int, _ dy: Int) -> Art { .room(4, 3, dx, dy) }

    /// Every part that moves on its own, built where it lies.
    static func cat() -> [Thing.Part] {
        var body = Sculptor(), back = Sculptor(), head = Sculptor(), ear = Sculptor(), tail = Sculptor()
        // Two boxes across each other make the outline round.
        body.box(SIMD3(-6, 0, -4), SIMD3(13, 3, 7), around: fur(9, 9), top: fur(18, 1), without: [.bottom])
        body.box(SIMD3(-5, 0, -5), SIMD3(11, 4, 9), around: fur(10, 9), top: fur(19, 0), without: [.bottom])
        // Paws below the chin
        for x in [Float(-8), -4] { body.box(SIMD3(x, 0, 7), SIMD3(3, 1, 3), around: fur(40, 0), top: fur(40, 0), without: [.bottom]) }

        // The back begins inside of the body, so no gap opens when it rises.
        back.box(SIMD3(-4, 3, -4), SIMD3(9, 3, 7), around: fur(9, 13), top: fur(0, 9), without: [.bottom])
        back.box(SIMD3(-3, 6, -3), SIMD3(7, 1, 5), around: fur(10, 13), top: fur(1, 10), without: [.bottom])

        head.box(SIMD3(-9, 1, 2), SIMD3(9, 6, 6)) { side in
            switch side {
            case .front: fur(0, 0)
            case .top: fur(9, 0)
            case .left: fur(31, 0)
            case .right: fur(31, 0).mirrored()
            case .back: fur(20, 1)
            case .bottom: nil
            }
        }
        head.box(SIMD3(-6, 1, 8), SIMD3(3, 2, 1), around: fur(37, 0), top: fur(37, 2), bottom: fur(37, 2), without: [.back])
        // Ears are pointed, and pink inside.
        for isRight in [false, true] {
            var one = Sculptor()
            for (row, wide) in [Float(3), 2, 1].enumerated() {
                let x = isRight ? -wide : -9, front = fur(43, 2 - row)
                one.box(SIMD3(x, Float(7 + row), 4), SIMD3(wide, 1, 1), around: fur(43, 3), top: fur(43, 3), without: [.bottom, .front])
                one.picture(SIMD3(x, Float(7 + row), 5), right: .right, up: .up, width: Int(wide), height: 1, front.mirrored(isRight))
            }
            if isRight { ear.add(one) } else { head.add(one) }
        }
        // The tail comes around from behind, step by step, and its light tip ends at the nose.
        tail.box(SIMD3(7, 0, -4), SIMD3(2, 2, 7), around: fur(23, 9), top: fur(23, 9).turned(), without: [.bottom])
        tail.box(SIMD3(5, 0, 3), SIMD3(3, 2, 2), around: fur(24, 9), top: fur(24, 9), without: [.bottom])
        tail.box(SIMD3(2, 0, 4), SIMD3(3, 2, 2), around: fur(25, 9), top: fur(25, 9), without: [.bottom])
        tail.box(SIMD3(-1, 0, 5), SIMD3(3, 2, 2), around: fur(30, 9), top: fur(30, 9), without: [.bottom])
        return [
            .init("Body", body), .init("Back", back, hinge: SIMD3(0, 3, -1)), .init("Head", head, hinge: SIMD3(-3, 1, 2)), .init("Ear", ear, hinge: SIMD3(-1, 7, 4.5), follows: "Head"),
            .init("Tail", tail, hinge: SIMD3(8, 0, -4))
        ]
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
