import Foundation

/// How a picture is divided into tiles.
nonisolated struct TileGrid: Codable, Equatable, Sendable {
    var tileSize: Int
    /// Empty pixels between two tiles.
    var spacing = 0
    /// Empty pixels around the whole sheet.
    var margin = 0

    static let sizes = 4...256

    func columns(in width: Int) -> Int { max(1, (width - 2 * margin + spacing) / (tileSize + spacing)) }

    /// The picture without margins and gaps, cut to whole tiles.
    func pack(_ image: PixelImage) -> PixelImage {
        let columns = columns(in: image.width), rows = self.columns(in: image.height)
        guard spacing > 0 || margin > 0 || columns * tileSize != image.width || rows * tileSize != image.height else { return image }
        let step = tileSize + spacing, width = columns * tileSize, height = rows * tileSize
        var out = [RGBA](repeating: .clear, count: width * height)
        for y in 0..<height {
            for x in 0..<width {
                out[y * width + x] = image[margin + x / tileSize * step + x % tileSize, margin + y / tileSize * step + y % tileSize]
            }
        }
        return PixelImage(width: width, height: height, pixels: out)
    }

    // MARK: Recognition

    /// Finds the grid of a sheet. Neighboring tiles rarely continue each other, so colors change more along the borders
    /// of tiles than inside of them.
    init(recognizing image: PixelImage) {
        self = Self.gaps(in: image) ?? TileGrid(tileSize: Self.size(of: image))
    }

    init(tileSize: Int, spacing: Int = 0, margin: Int = 0) {
        (self.tileSize, self.spacing, self.margin) = (tileSize, spacing, margin)
    }

    private static func size(of image: PixelImage) -> Int {
        let width = image.width, height = image.height
        let across = changes(image, count: width, length: height) { image.pixels[$1 * width + $0] }
        let down = changes(image, count: height, length: width) { image.pixels[$0 * width + $1] }
        let candidates = sizes.filter { width % $0 == 0 && height % $0 == 0 && (width > $0 || height > $0) }
        guard let typical = candidates.first(where: { $0 == 16 }) ?? candidates.min(by: { abs($0 - 16) < abs($1 - 16) }) else {
            return min(max(min(width, height), sizes.lowerBound), sizes.upperBound)
        }

        func strength(_ size: Int) -> Double {
            var border = 0.0, inside = 0.0, borders = 0, insides = 0
            for lines in [across, down] {
                for index in lines.indices.dropFirst() where lines[index] >= 0 {
                    if index % size == 0 { (border, borders) = (border + lines[index], borders + 1) } else { (inside, insides) = (inside + lines[index], insides + 1) }
                }
            }
            guard borders > 0, insides > 0 else { return 0 }
            return border / Double(borders) / max(inside / Double(insides), 1)
        }
        let strengths = candidates.map { ($0, strength($0)) }
        guard let best = strengths.map(\.1).max(), best > 1.15 else { return typical }
        // Every second border of a grid is as strong as the grid itself, so the smallest size with strong borders is right.
        return strengths.first { $0.1 > 1 + (best - 1) * 0.72 }?.0 ?? typical
    }

    /// The average change of color between one line and the line before it. Lines without any content are negative.
    private static func changes(_ image: PixelImage, count: Int, length: Int, pixel: (_ line: Int, _ index: Int) -> RGBA) -> [Double] {
        (0..<count).map { line in
            guard line > 0 else { return -1 }
            var total = 0, used = 0
            for index in 0..<length {
                let a = pixel(line - 1, index), b = pixel(line, index)
                guard a.a > 0 || b.a > 0 else { continue }
                used += 1
                guard a != b else { continue }
                total += a.a == 0 || b.a == 0 ? 255 : (abs(Int(a.r) - Int(b.r)) + abs(Int(a.g) - Int(b.g)) + abs(Int(a.b) - Int(b.b))) / 3
            }
            return used > 0 ? Double(total) / Double(used) : -1
        }
    }

    /// Looks for lines of a single color that repeat at the same distance in both directions.
    private static func gaps(in image: PixelImage) -> TileGrid? {
        let width = image.width, height = image.height
        // The color between tiles is the one in the first gap. Sheets are usually empty there.
        func isPlain(_ line: Int, isColumn: Bool, _ color: RGBA) -> Bool {
            let length = isColumn ? height : width
            return (0..<length).allSatisfy { index in
                let p = isColumn ? image.pixels[index * width + line] : image.pixels[line * width + index]
                return p == color || p.a == 0 && color.a == 0
            }
        }
        func isFilled(_ grid: TileGrid, _ color: RGBA) -> Bool {
            // Lines next to the gaps have to show something, or any empty sheet would match.
            let step = grid.tileSize + grid.spacing
            let first = grid.margin + grid.tileSize - 1, second = grid.margin + step
            return !isPlain(first, isColumn: true, color) && !isPlain(second, isColumn: true, color)
                && !isPlain(first, isColumn: false, color) && !isPlain(second, isColumn: false, color)
        }
        for spacing in 1...4 {
            for margin in [0, spacing] {
                for size in 8...128 {
                    let grid = TileGrid(tileSize: size, spacing: spacing, margin: margin), step = size + spacing
                    let across = width - 2 * margin + spacing, down = height - 2 * margin + spacing
                    guard across % step == 0, down % step == 0, across / step > 1, down / step > 1 else { continue }
                    let color = image.pixels[(margin + size) * width + margin + size]
                    let lines = { (count: Int) in (1..<count).flatMap { tile in (0..<spacing).map { margin + tile * step - spacing + $0 } } }
                    guard lines(across / step).allSatisfy({ isPlain($0, isColumn: true, color) }),
                          lines(down / step).allSatisfy({ isPlain($0, isColumn: false, color) }), isFilled(grid, color) else { continue }
                    return grid
                }
            }
        }
        return nil
    }
}

nonisolated extension PixelImage {
    /// Brings enlarged pixel art back to its real size, where one pixel is one pixel again.
    var withoutEnlargement: PixelImage {
        let square = plainSquare, side = min(square.width, square.height), limit = min(width, height) / 8
        guard side > 1, limit > 1, let scale = (2...min(side, limit)).reversed().first(where: { square.width % $0 == 0 && square.height % $0 == 0 }) else { return self }
        return reduced(by: scale)
    }

    /// The first pixel of every square.
    func reduced(by scale: Int) -> PixelImage {
        let width = width / scale, height = height / scale
        var out = [RGBA](repeating: .clear, count: width * height)
        for y in 0..<height {
            for x in 0..<width { out[y * width + x] = pixels[y * scale * self.width + x * scale] }
        }
        return PixelImage(width: width, height: height, pixels: out)
    }

    /// Whether the picture consists of plain squares with this side length.
    func isEnlarged(by scale: Int) -> Bool {
        guard width % scale == 0, height % scale == 0, width / scale >= 8, height / scale >= 8 else { return false }
        for y in 0..<height {
            for x in 0..<width where pixels[y * width + x] != pixels[(y - y % scale) * width + x - x % scale] { return false }
        }
        return true
    }
}
