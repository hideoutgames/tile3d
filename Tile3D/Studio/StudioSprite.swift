import Foundation
import simd

/// A picture of one thing, with what can be told about its pixels before anybody has divided it.
nonisolated struct StudioSprite: Sendable, Equatable {
    /// Without anything clear around it.
    let image: PixelImage
    var width: Int { image.width }
    var height: Int { image.height }
    let isSolid: [Bool]
    /// The dark line that many sprites have around them and between their parts. All false for those without one.
    let isLine: [Bool]
    /// The part of the line that has nothing behind it: all around the thing, and where two lines run side by side, such as between two legs.
    let isRim: [Bool]
    /// What the colors look like, see `RGBA.lab`.
    let tones: [SIMD3<Float>]
    var hasOutline: Bool { isLine.contains(true) }

    static func == (a: StudioSprite, b: StudioSprite) -> Bool { a.image.revision == b.image.revision }

    /// Nil for a picture that shows nothing.
    init?(_ picture: PixelImage) {
        let filled = picture.pixels.indices.filter { picture.pixels[$0].a >= 128 }.map { PixelPoint(x: $0 % picture.width, y: $0 / picture.width) }
        guard let area = PixelRect(around: filled) else { return nil }
        let image = picture.cropped(to: area), solid = image.pixels.map { $0.a >= 128 }
        (self.image, isSolid, tones) = (image, solid, Self.tones(of: image))
        (isLine, isRim) = Self.lines(of: image, solid, tones)
    }

    private static func tones(of image: PixelImage) -> [SIMD3<Float>] {
        var known: [RGBA: SIMD3<Float>] = [:]
        return image.pixels.map { color in
            if let tone = known[color] { return tone }
            known[color] = color.lab
            return known[color]!
        }
    }

    /// Whether two pixels look like the same material, one of them maybe in the shade.
    func isAlike(_ a: Int, _ b: Int) -> Bool { Self.gap(tones[a], tones[b]) < 0.075 }

    /// Shade changes how light something is much more than which color it has.
    static func gap(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float { simd_length((a - b) * SIMD3(0.35, 1, 1)) }

    func neighbors(_ index: Int) -> [Int] { Self.neighbors(index, width: width, count: isSolid.count) }

    /// Those that share a side.
    static func neighbors(_ index: Int, width: Int, count: Int) -> [Int] {
        let x = index % width
        return [x > 0 ? index - 1 : -1, x < width - 1 ? index + 1 : -1, index - width, index + width].filter { $0 >= 0 && $0 < count }
    }

    /// Those that share a corner as well.
    static func around(_ index: Int, width: Int, count: Int) -> [Int] {
        let x = index % width, y = index / width, height = count / width
        return (max(y - 1, 0)...min(y + 1, height - 1)).flatMap { row in (max(x - 1, 0)...min(x + 1, width - 1)).map { row * width + $0 } }.filter { $0 != index }
    }

    // MARK: Outline

    private static func lines(of image: PixelImage, _ solid: [Bool], _ tones: [SIMD3<Float>]) -> (all: [Bool], rim: [Bool]) {
        let (width, height) = (image.width, image.height), none = [Bool](repeating: false, count: solid.count)
        func isOutside(_ x: Int, _ y: Int) -> Bool { x < 0 || y < 0 || x >= width || y >= height || !solid[y * width + x] }
        func touchesOutside(_ index: Int) -> Bool {
            let (x, y) = (index % width, index / width)
            return isOutside(x - 1, y) || isOutside(x + 1, y) || isOutside(x, y - 1) || isOutside(x, y + 1)
        }
        // Only the colors that go around the thing. Others that are as dark may be hair or a boot.
        let edge = solid.indices.filter { solid[$0] && touchesOutside($0) }
        var counts: [RGBA: Int] = [:]
        for index in edge where tones[index].x < 0.42 { counts[image.pixels[index], default: 0] += 1 }
        let colors = Set(counts.filter { $0.value * 12 >= edge.count }.keys), isDark = solid.indices.map { solid[$0] && colors.contains(image.pixels[$0]) }
        // Dark hair and the like are more than a line. One of those is never wider than two pixels, where it goes around two things that touch.
        var isThick = none
        if width > 2, height > 2 {
            for y in 0..<height - 2 {
                for x in 0..<width - 2 {
                    let block = (0..<3).flatMap { row in (0..<3).map { (y + row) * width + x + $0 } }
                    if block.allSatisfy({ isDark[$0] }) { for index in block { isThick[index] = true } }
                }
            }
        }
        let start = edge.filter { isDark[$0] && !isThick[$0] }
        guard start.count * 10 >= edge.count * 6 else { return (none, none) }
        var isLine = none, open = start
        for index in start { isLine[index] = true }
        while let index = open.popLast() {
            for next in around(index, width: width, count: solid.count) where isDark[next] && !isThick[next] && !isLine[next] {
                isLine[next] = true
                open.append(next)
            }
        }
        // Whiskers and other things that are nothing but a line stay what they are.
        let loose = solid.indices.filter { index in isLine[index] && !around(index, width: width, count: solid.count).contains { solid[$0] && !isLine[$0] } }
        for index in loose { isLine[index] = false }
        // Without anything inside, there would be nothing left.
        guard solid.indices.contains(where: { solid[$0] && !isLine[$0] }) else { return (none, none) }

        /// How far a line goes on from a pixel in both directions along a row or a column.
        func run(_ index: Int, _ step: Int, _ place: Int, _ limit: Int) -> (length: Int, isInside: Bool) {
            var (first, last) = (place, place)
            while first > 0, isLine[index - (place - first + 1) * step] { first -= 1 }
            while last < limit - 1, isLine[index + (last - place + 1) * step] { last += 1 }
            let before = first > 0 ? index - (place - first + 1) * step : -1, after = last < limit - 1 ? index + (last - place + 1) * step : -1
            return (last - first + 1, before >= 0 && after >= 0 && solid[before] && solid[after])
        }
        func isInside(_ x: Int, _ y: Int) -> Bool { !isOutside(x, y) && !isLine[y * width + x] }
        let isRim = solid.indices.map { index -> Bool in
            guard isLine[index] else { return false }
            let (x, y) = (index % width, index / width)
            // Between two things that touch, there would be a gap without it.
            if isInside(x - 1, y) && isInside(x + 1, y) || isInside(x, y - 1) && isInside(x, y + 1) { return false }
            // Also where it only turns around a corner.
            if around(index, width: width, count: solid.count).count < 8 || around(index, width: width, count: solid.count).contains(where: { !solid[$0] }) { return true }
            let across = run(index, 1, index % width, width), down = run(index, width, index / width, height)
            return across.length == 2 && across.isInside && down.length > 2 || down.length == 2 && down.isInside && across.length > 2
        }
        return (isLine, isRim)
    }

    /// Lines that go through a part, such as between a lid and its chest. What is left in the corners of an outline is none.
    var isDrawn: [Bool] {
        var result = [Bool](repeating: false, count: isSolid.count), rest = Set(isLine.indices.filter { isLine[$0] && !isRim[$0] })
        while let start = rest.popFirst() {
            var piece = [start], next = 0
            while next < piece.count {
                for other in Self.around(piece[next], width: width, count: isSolid.count) where rest.remove(other) != nil { piece.append(other) }
                next += 1
            }
            if piece.count > 2 { for index in piece { result[index] = true } }
        }
        return result
    }
}
