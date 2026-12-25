import Foundation

/// The way back for a sheet that somebody went on with in another app.
nonisolated extension Sheet {
    /// Shows a new picture. Whatever is the same in it stays on its layer, and nothing beyond its edges changes. A larger picture makes room for
    /// itself. Returns whether anything is different now.
    ///
    /// `isExact` says that no color had to be converted, so that every little difference is meant.
    mutating func take(_ picture: PixelImage, isExact: Bool = true) -> Bool {
        let picture = unscaled(picture), grows = picture.width > width || picture.height > height
        if grows { resize(width: max(width, picture.width), height: max(height, picture.height)) }
        let shown = composite.pixels, width = width
        var changed: [Int] = []
        picture.pixels.withUnsafeBufferPointer { new in
            shown.withUnsafeBufferPointer { old in
                for y in 0..<picture.height {
                    for x in 0..<picture.width {
                        let color = new[y * picture.width + x], before = old[y * width + x]
                        if color != before, color.a > 0 || before.a > 0, isExact || !color.looks(like: before) { changed.append(y * width + x) }
                    }
                }
            }
        }
        guard !changed.isEmpty else { return grows }

        // Behind a layer that lets others shine through, a color would not look the way it does in the picture.
        if !layers.contains(where: { $0.isVisible && $0.opacity >= 1 }) {
            layers.append(PixelLayer(name: String(localized: "Layer \(layers.count + 1)"), image: PixelImage(width: width, height: height)))
        }
        let visible = layers.indices.filter { layers[$0].isVisible && layers[$0].opacity > 0 }, solid = visible.filter { layers[$0].opacity >= 1 }
        var strokes = [[(index: Int, color: RGBA)]](repeating: [], count: layers.count)
        for index in changed {
            // It goes onto the topmost layer that has a color there. What would cover it or shine through it gives way.
            let color = picture.pixels[index / width * picture.width + index % width], home = solid.last { layers[$0].image.pixels[index].a > 0 } ?? solid[0]
            strokes[home].append((index, color.a == 0 ? .clear : color))
            for layer in visible where layer != home && (layer > home || color.a < 255) && layers[layer].image.pixels[index].a > 0 { strokes[layer].append((index, .clear)) }
        }
        for (layer, strokes) in strokes.enumerated() where !strokes.isEmpty {
            guard let area = PixelRect(around: strokes.map { PixelPoint(x: $0.index % width, y: $0.index / width) }) else { continue }
            layers[layer].image.edit(in: area) { out in for (index, color) in strokes { out[index] = color } }
        }
        dropLostGlow()
        return true
    }

    /// Takes over what is different between two versions of a picture. Everything else stays the way it is, also where somebody has painted here
    /// meanwhile. Returns whether anything is different now.
    mutating func take(_ news: SheetNews) -> Bool {
        guard let old = news.old.map(unscaled) else { return take(news.picture, isExact: news.isExact) }
        // The edges only move when they did in the file as well.
        let new = unscaled(news.picture), wide = new.width > old.width ? new.width : min(new.width, width), high = new.height > old.height ? new.height : min(new.height, height)
        var picture = new.cropped(to: PixelRect(x: 0, y: 0, width: wide, height: high))
        let shown = composite
        picture.edit { out in
            for y in 0..<high {
                for x in 0..<wide {
                    let color = out[y * wide + x], before = x < old.width && y < old.height ? old[x, y] : .clear
                    guard color == before || !news.isExact && color.looks(like: before) else { continue }
                    out[y * wide + x] = x < width && y < height ? shown[x, y] : .clear
                }
            }
        }
        return take(picture, isExact: news.isExact)
    }

    /// Some apps save a picture larger than it is, with a square for every pixel. The same size could also mean that there is more room now, but
    /// then what was on the sheet is still at its old place.
    private func unscaled(_ picture: PixelImage) -> PixelImage {
        let scale = picture.width / width
        guard scale > 1, picture.width == width * scale, picture.height == height * scale else { return picture }
        let small = PixelImage(width: width, height: height, pixels: (0..<width * height).map { picture[$0 % width * scale + scale / 2, $0 / width * scale + scale / 2] })
        let shown = composite.pixels
        func likeness(_ other: PixelImage) -> Int {
            shown.indices.reduce(0) { $0 + (shown[$1].a == 0 ? 0 : other[$1 % width, $1 / width].looks(like: shown[$1]) ? 1 : -1) }
        }
        let own = likeness(small), other = likeness(picture)
        return own > other || own == other && picture.isEnlarged(by: scale) ? small : picture
    }
}

private nonisolated extension RGBA {
    /// Whether both could be the same color. On the way through the color space of a screen and back, numbers change a little, and most where a
    /// color has hardly anything of red, green or blue beside a lot of another one.
    func looks(like other: RGBA) -> Bool {
        if self == other || a == 0 && other.a == 0 { return true }
        func parts(_ color: RGBA) -> SIMD3<Int> { SIMD3(Int(color.r), Int(color.g), Int(color.b)) &* Int(color.a) / 255 }
        let one = parts(self), two = parts(other), most = max(one.max(), two.max()), isSolid = a == 255 && other.a == 255
        /// What rounding does to a number at most, measured with colors of every kind.
        func slack(_ least: Int) -> Int {
            switch (least, most) {
            case (64..., _): isSolid ? 2 : 3
            case (32..., _): 4
            case (_, ..<64): isSolid ? 2 : 5
            case (_, ..<160): isSolid ? 4 : 12
            default: isSolid ? 9 : 12
            }
        }
        return abs(Int(a) - Int(other.a)) <= 1 && (0..<3).allSatisfy { abs(one[$0] - two[$0]) <= slack(min(one[$0], two[$0])) }
    }
}

/// Why a picture cannot go onto a sheet.
nonisolated enum SheetUpdateError: LocalizedError {
    case unreadable
    case tooLarge
    /// None of several files has the name of a sheet.
    case unknownNames
    case fileIsGone

    var errorDescription: String? {
        switch self {
        case .unreadable: String(localized: "This is no picture that the app knows.")
        case .tooLarge: String(localized: "A sheet can have \(Project.largestSheet) pixels on each side at most.")
        case .unknownNames: String(localized: "Several files need the names of their sheets.")
        case .fileIsGone: String(localized: "The file is not there any more.")
        }
    }
}

nonisolated extension PixelImage {
    /// Reads a picture for a sheet, without holding up the interface.
    @concurrent static func forSheet(_ data: Data?) async throws -> (image: PixelImage, isExact: Bool) {
        let exact = data.flatMap(PNG.decode)
        guard let image = exact ?? data.flatMap({ $0.isWholePicture ? PixelImage(data: $0) : nil }) else { throw SheetUpdateError.unreadable }
        guard max(image.width, image.height) <= Project.largestSheet else { throw SheetUpdateError.tooLarge }
        return (image, exact != nil)
    }
}

nonisolated extension Project {
    /// The names that the files of some sheets get, which is also how they are found again.
    static func fileNames(of sheets: [Sheet]) -> [String] {
        var names = UniqueNames()
        // Neither of these can be in the name of a file.
        return sheets.map { names.next($0.name.replacing("/", with: "-").replacing(":", with: "-"), fallback: String(localized: "Tiles")) }
    }

    /// Which sheet each file belongs to. A name may go on, such as after a copy was made.
    func sheets(named files: [String]) -> [(file: Int, sheet: UUID)] {
        let names = Self.fileNames(of: sheets).map { $0.lowercased() }
        var free = Set(sheets.indices), result: [(file: Int, sheet: UUID)] = []
        for isExact in [true, false] {
            for (index, file) in files.enumerated() where !result.contains(where: { $0.file == index }) {
                let file = file.lowercased(), fitting = free.filter { isExact ? file == names[$0] : file.hasPrefix(names[$0]) }
                guard let best = fitting.max(by: { (names[$0].count, $1) < (names[$1].count, $0) }) else { continue }
                free.remove(best)
                result.append((index, sheets[best].id))
            }
        }
        return result.sorted { $0.file < $1.file }
    }
}
