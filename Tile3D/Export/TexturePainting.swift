import Foundation

nonisolated extension TextureLayout {
    /// Clear pixels that nothing shows are filled with the color next to them. This alpha looks the same as that of all others, and tells
    /// the import of this app which ones they were.
    static let filledAlpha: UInt8 = 254

    /// The picture that the pixels of the sheet become. `holes` says which of the clear ones can be seen on the model.
    func paint(_ image: PixelImage, holes: [Bool]) -> PixelImage {
        paint(image, ground: ground(of: image)) { area, out in
            Self.fillClearPixels(of: area, from: image, holes: holes, in: out, size.width)
            Self.addBorder(to: area, in: out, size.width)
            clearRim(of: area, in: out)
        }
    }

    /// The same for a picture without clear pixels, which is black wherever nothing is shown.
    func paint(light image: PixelImage) -> PixelImage {
        paint(image, ground: .black) { area, out in Self.addBorder(to: area, in: out, size.width) }
    }

    private typealias Pixels = UnsafeMutableBufferPointer<RGBA>

    private func paint(_ image: PixelImage, ground: RGBA, finish: (Area, Pixels) -> Void) -> PixelImage {
        var pixels = isInPlace ? image.pixels : [RGBA](repeating: ground, count: size.width * size.height)
        pixels.withUnsafeMutableBufferPointer { out in
            for area in cleared {
                for y in area.y..<area.maxY { (out.baseAddress! + y * size.width + area.x).update(repeating: ground, count: area.width) }
            }
            for area in areas {
                if !isInPlace { copy(area, from: image, to: out) }
                finish(area, out)
            }
        }
        return PixelImage(width: size.width, height: size.height, pixels: pixels)
    }

    /// A clear pixel with the average color of everything that is shown. Seen from far away, all pixels come together in a few, and black
    /// ones between the areas would make the model darker there.
    private func ground(of image: PixelImage) -> RGBA {
        guard !isInPlace else { return .clear }
        var sum = SIMD4<Int>.zero
        image.pixels.withUnsafeBufferPointer { pixels in
            for area in areas.lazy.map({ $0.source.intersection(image.bounds) }) {
                for y in area.y..<max(area.maxY, area.y) {
                    for color in pixels[y * image.width + area.x..<y * image.width + area.maxX] where color.a > 0 { sum &+= SIMD4(Int(color.r), Int(color.g), Int(color.b), 1) }
                }
            }
        }
        return sum.w == 0 ? .clear : RGBA(r: UInt8(sum.x / sum.w), g: UInt8(sum.y / sum.w), b: UInt8(sum.z / sum.w))
    }

    private func copy(_ area: Area, from image: PixelImage, to out: Pixels) {
        let (source, place) = (area.source, area.place), isInside = source.intersection(image.bounds) == source
        image.pixels.withUnsafeBufferPointer { pixels in
            for y in 0..<place.height {
                let row = out.baseAddress! + (place.y + y) * size.width + place.x
                if isInside {
                    row.update(from: pixels.baseAddress! + (source.y + y) * image.width + source.x, count: place.width)
                } else {
                    // Beyond the sheet, its last pixels go on.
                    let from = min(max(source.y + y, 0), image.height - 1) * image.width
                    for x in 0..<place.width { row[x] = pixels[from + min(max(source.x + x, 0), image.width - 1)] }
                }
            }
        }
    }

    /// Every clear pixel takes on the color of the closest visible one. Those that can be seen stay clear, but smooth filtering mixes them in
    /// where a hole begins, and black ones would give every hole a dark rim.
    private static func fillClearPixels(of area: Area, from image: PixelImage, holes: [Bool], in out: Pixels, _ width: Int) {
        let place = area.place, count = place.width * place.height
        guard (place.y..<place.maxY).contains(where: { y in out[y * width + place.x..<y * width + place.maxX].contains { $0.a == 0 } }) else { return }
        var colors = [RGBA](repeating: .clear, count: count), pending: [Int] = []
        pending.reserveCapacity(count)
        for index in 0..<count {
            colors[index] = out[(place.y + index / place.width) * width + place.x + index % place.width]
            if colors[index].a > 0 { pending.append(index) }
        }
        var next = 0
        while next < pending.count {
            let index = pending[next], x = index % place.width, y = index / place.width, color = colors[index]
            next += 1
            func fill(_ x: Int, _ y: Int) {
                let index = y * place.width + x
                guard colors[index].a == 0 else { return }
                colors[index] = color
                pending.append(index)
                let source = (area.source.y + y) * image.width + area.source.x + x, isShown = !holes.indices.contains(source) || holes[source]
                out[(place.y + y) * width + place.x + x] = RGBA(r: color.r, g: color.g, b: color.b, a: isShown ? 0 : min(color.a, filledAlpha))
            }
            if x > 0 { fill(x - 1, y) }
            if x < place.width - 1 { fill(x + 1, y) }
            if y > 0 { fill(x, y - 1) }
            if y < place.height - 1 { fill(x, y + 1) }
        }
    }

    /// The outermost pixels go on up to the end of the block, and around its corners.
    private static func addBorder(to area: Area, in out: Pixels, _ width: Int) {
        let (place, block) = (area.place, area.block)
        guard place != block else { return }
        for y in place.y..<place.maxY {
            let row = out.baseAddress! + y * width
            (row + block.x).update(repeating: row[place.x], count: place.x - block.x)
            (row + place.maxX).update(repeating: row[place.maxX - 1], count: block.maxX - place.maxX)
        }
        let first = out.baseAddress! + block.x
        for y in block.y..<place.y { (first + y * width).update(from: first + place.y * width, count: block.width) }
        for y in place.maxY..<block.maxY { (first + y * width).update(from: first + (place.maxY - 1) * width, count: block.width) }
    }

    /// Where a border is wide enough, its end is clear, so that people can tell the areas apart. It keeps its color, which is all that most
    /// engines look at, and there is enough of the rest that no hole can appear.
    private func clearRim(of area: Area, in out: Pixels) {
        let (place, block) = (area.place, area.block)
        // Plain areas have their border inside.
        guard place != block, place.width == area.source.width, place.height == area.source.height else { return }
        func shown(_ margin: Int) -> Int { margin < 4 ? margin : min(margin - 1, border) }
        let columns = place.x - shown(place.x - block.x)..<place.maxX + shown(block.maxX - place.maxX)
        let rows = place.y - shown(place.y - block.y)..<place.maxY + shown(block.maxY - place.maxY)
        guard columns.count < block.width || rows.count < block.height else { return }
        for y in block.y..<block.maxY {
            let row = y * size.width, isOutside = !rows.contains(y)
            for x in block.x..<block.maxX where isOutside || !columns.contains(x) { out[row + x].a = 0 }
        }
    }
}
