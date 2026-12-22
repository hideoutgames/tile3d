import simd
@testable import Tile3D

/// Small things that make a house a home.
extension Piece {
    // MARK: Cloth

    /// A quarter of the pattern, turned over to all four corners. It has a fringe at both short sides.
    static func rug() -> Sculptor {
        var part = Sculptor()
        let wide = 28, deep = 20
        for (x, z, art) in [
            (Float(-wide), Float(0), Art.rug), (0, 0, .rug.mirrored()), (Float(-wide), Float(deep), .rug.mirrored().turned(2)), (0, Float(deep), .rug.turned(2))
        ] {
            part.picture(SIMD3(x, 1, z), right: .right, up: -.forward, width: wide, height: deep, art)
        }
        // Its edge is as thick as a pixel.
        for (origin, right, length) in [
            (SIMD3<Float>(-26, 0, 20), SIMD3<Float>.right, 52), (SIMD3(26, 0, 20), -.forward, 40), (SIMD3(26, 0, -20), -.right, 52), (SIMD3(-26, 0, -20), .forward, 40)
        ] {
            for start in stride(from: 0, to: length, by: 16) {
                part.picture(origin + right * Float(start), right: right, up: .up, width: min(16, length - start), height: 1, length == 52 ? .rug.moved(8, 0) : .rug.moved(2, 2).turned())
            }
        }
        return part
    }

    /// Two curtains on a rod, gathered in the middle, and a frill above them. The wall is behind them at zero.
    static func curtains() -> (rod: Sculptor, left: Sculptor, right: Sculptor) {
        var rod = Sculptor(), sides: [Sculptor] = []
        rod.beam(SIMD3(-17, 0, 2), SIMD3(34, 1, 1), .dark)
        for x in [Float(-18), 17] { rod.box(SIMD3(x, -0.5, 1.5), SIMD3(1, 2, 2), around: Art(Skin(4, 9, 4, 4)), top: Art(Skin(4, 9, 4, 4)), bottom: Art(Skin(4, 9, 4, 4))) }
        for x in [Float(-14), 13] { rod.beam(SIMD3(x, 0, 0), SIMD3(1, 1, 2), .dark, without: [.back, .front]) }
        for (start, width) in [(-16, 16), (0, 16)] {
            rod.picture(SIMD3(Float(start), -3, 4), right: .right, up: .up, width: width, height: 5, .valance)
            rod.picture(SIMD3(Float(start), 2, 4), right: .right, up: -.forward, width: width, height: 2, .valance)
        }
        for side in [Float(-1), 1] {
            var cloth = Sculptor()
            let isRight = side > 0
            // Straight down to the band, and falling open again below it
            func piece(_ x: Float, _ y: Float, _ width: Float, _ height: Float, _ deep: Float, _ art: Art) {
                cloth.box(SIMD3(isRight ? -x - width : x, y, 2.5 - deep / 2), SIMD3(width, height, deep), around: art.mirrored(isRight), top: art, bottom: art, without: [])
            }
            piece(0, -11, 6, 11, 1, .curtain)
            piece(0, -13, 4, 2, 2, .trim)
            piece(0, -22, 5, 9, 1, .curtainEnd)
            sides.append(cloth)
        }
        return (rod, sides[0], sides[1])
    }

    /// A cloth across a table that is 18 pixels deep. Its ends hang down on both sides.
    static func runner() -> Sculptor {
        var part = Sculptor()
        for (z, height) in [(Float(10), 16), (-6, 4)] {
            part.picture(SIMD3(-4, 1, z), right: .right, up: -.forward, width: 8, height: height, .runner)
            part.picture(SIMD3(4, 0, z), right: -.forward, up: .up, width: height, height: 1, .trim)
            part.picture(SIMD3(-4, 0, z - Float(height)), right: .forward, up: .up, width: height, height: 1, .trim)
        }
        for side in [Float(1), -1] {
            part.box(SIMD3(-4, -5, side > 0 ? 9 : -10), SIMD3(8, 6, 1), around: .runnerEnd, bottom: .trim, without: [.top])
        }
        return part
    }

    // MARK: On the wall

    /// A picture in a frame that stands out. The wall is behind it at zero.
    static func painting() -> Sculptor {
        var part = Sculptor()
        part.box(SIMD3(-7, 1, 0), SIMD3(14, 9, 1)) { $0 == .front ? .landscape : nil }
        for y in [Float(-1), 10] { part.beam(SIMD3(-9, y, 0), SIMD3(18, 2, 2), without: [.back]) }
        for x in [Float(-9), 7] { part.beam(SIMD3(x, 1, 0), SIMD3(2, 9, 2), without: [.back, .top, .bottom]) }
        return part
    }

    static func smallPainting() -> Sculptor {
        var part = Sculptor()
        part.box(SIMD3(-4, 1, 0), SIMD3(8, 7, 1)) { $0 == .front ? .portrait : nil }
        for y in [Float(0), 8] { part.beam(SIMD3(-5, y, 0), SIMD3(10, 1, 2), .dark, without: [.back]) }
        for x in [Float(-5), 4] { part.beam(SIMD3(x, 1, 0), SIMD3(1, 7, 2), .dark, without: [.back, .top, .bottom]) }
        return part
    }

    /// A board with three pegs. A scarf hangs from one of them.
    static func hooks() -> Sculptor {
        var part = Sculptor()
        part.beam(SIMD3(-8, -1, 0), SIMD3(16, 3, 1), without: [.back])
        for x in [Float(-6), -0.5, 5] { part.box(SIMD3(x, 0, 1), SIMD3(1, 1, 2), around: .brass, top: .brass, bottom: .brass, without: [.back]) }
        part.box(SIMD3(-7.5, -11, 1), SIMD3(2, 13, 1), around: .scarf, top: .trim, bottom: .trim, without: [.back])
        part.box(SIMD3(-6, -8, 1.5), SIMD3(2, 10, 1), around: .scarf.moved(2, 3), top: .trim, bottom: .trim, without: [.back])
        return part
    }

    /// A board on two brackets.
    static func shelf() -> Sculptor {
        var part = Sculptor()
        part.beam(SIMD3(-9, 0, 0), SIMD3(18, 2, 7), without: [.back])
        for x in [Float(-7), 5] {
            part.beam(SIMD3(x, -4, 0), SIMD3(2, 4, 2), .dark, without: [.back, .top])
            part.beam(SIMD3(x, -2, 2), SIMD3(2, 2, 3), .dark, without: [.back, .top])
        }
        return part
    }

    /// A jug, a jar and a bowl for a shelf.
    static func crockery() -> Sculptor {
        var part = Sculptor()
        part.box(SIMD3(-8, 0, 1), SIMD3(5, 5, 5), around: .jug, top: .jugTop, without: [.bottom])
        part.box(SIMD3(-7, 5, 2), SIMD3(3, 2, 3), around: .jug, top: .jugTop.moved(1, 1), without: [.bottom])
        part.box(SIMD3(-3, 2, 3), SIMD3(1, 3, 1), around: .jug.moved(0, 1), top: .jug, bottom: .jug, without: [.left])
        part.box(SIMD3(-1, 0, 2), SIMD3(4, 5, 4), around: .jar, without: [.bottom, .top])
        part.box(SIMD3(-1.5, 5, 1.5), SIMD3(5, 1, 5), around: .jarTop, top: .jarTop, without: [.bottom])
        part.box(SIMD3(5, 0, 1.5), SIMD3(3, 1, 3), around: .bowl.moved(1, 2), without: [.bottom, .top])
        part.box(SIMD3(4, 1, 0.5), SIMD3(5, 2, 5), around: .bowl, top: .bowlTop, without: [.bottom])
        return part
    }

    // MARK: On the table

    static func mug() -> Sculptor {
        var part = Sculptor()
        part.box(SIMD3(-1.5, 0, -1.5), SIMD3(3, 4, 3), around: .mug, top: .mugTop, without: [.bottom])
        part.box(SIMD3(1.5, 1, -0.5), SIMD3(1, 2, 1), around: .mug, top: .mug, bottom: .mug, without: [.left])
        return part
    }

    /// Picked flowers in a small jug.
    static func bouquet() -> Sculptor {
        var part = Sculptor()
        part.box(SIMD3(-2, 0, -2), SIMD3(4, 4, 4), around: .jug, top: .jugTop, without: [.bottom])
        for (right, art) in [(SIMD3<Float>.right, Art.room(0, 5, 3)), (.forward, .room(0, 5, 1, 8))] {
            part.picture(right * -5 + .up * 3, right: right, up: .up, width: 10, height: 8, art)
        }
        return part
    }

    /// An open book.
    static func openBook() -> Sculptor {
        var part = Sculptor()
        part.box(SIMD3(-5, 0, -3.5), SIMD3(10, 1, 7), around: .trim, without: [.bottom, .top])
        part.box(SIMD3(-5, 1, -2.5), SIMD3(10, 1, 5), around: .linen, top: .openBook, without: [.bottom])
        for z in [Float(-2.5), 3.5] { part.picture(SIMD3(-5, 1, z), right: .right, up: -.forward, width: 10, height: 1, .trim) }
        return part
    }
}
