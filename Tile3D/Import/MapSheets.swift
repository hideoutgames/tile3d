import Foundation
import ImageIO
import simd

/// Reads the pictures of tilesets, each of them once.
nonisolated final class MapPictures {
    private struct Key: Hashable {
        var path: String
        var data: Data?
        var clearColor: RGBA?
    }

    private let files: ImportFiles
    private var known: [Key: PixelImage?] = [:]
    /// Pixels that may still be read. Some files are made to fill up the memory.
    private var room = 1 << 27

    init(_ files: ImportFiles) { self.files = files }

    func image(of picture: MapScene.Picture) -> PixelImage? {
        if let image = picture.image { return image }
        let key = Key(path: picture.path, data: picture.data, clearColor: picture.clearColor)
        if let image = known[key] { return image }
        var image = (picture.data ?? files.data(picture.path)).flatMap(read)
        if image == nil, picture.data == nil {
            // Drawing apps have formats of their own. Many people keep a copy beside such a file that everybody can read.
            let name = (ImportFiles.name(of: picture.path) as NSString).deletingPathExtension.lowercased()
            image = files.pictures.first { $0.deletingPathExtension().lastPathComponent.lowercased() == name }.flatMap(ImportFiles.read).flatMap(read)
        }
        if let color = picture.clearColor {
            image?.edit { pixels in for index in pixels.indices where pixels[index].r == color.r && pixels[index].g == color.g && pixels[index].b == color.b { pixels[index] = .clear } }
        }
        known[key] = image
        return image
    }

    private func read(_ data: Data) -> PixelImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), let notes = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = notes[kCGImagePropertyPixelWidth] as? Int, let height = notes[kCGImagePropertyPixelHeight] as? Int,
              (1...1 << 16).contains(width), (1...1 << 16).contains(height), width * height <= min(room, 1 << 26) else { return nil }
        room -= width * height
        return PixelImage(data: data)
    }
}

/// Makes sheets out of the tilesets that something on a map comes from.
///
/// Sheets have no gaps between their tiles. Tiles that do not fill their cells get clear pixels around them, and stay at the lower side.
nonisolated struct MapSheets {
    /// Where a tile is on its sheet.
    struct Place: Sendable {
        /// A position in `sheets`.
        var sheet: Int
        /// With the clear pixels around it.
        var area: PixelRect
        /// The tile itself, counted from the corner of that.
        var picture: PixelRect
    }

    /// Colors of a whole layer, such as half of its opacity, need a sheet of their own.
    private struct Key: Hashable {
        var set: Int
        var tint: RGBA
    }

    private(set) var sheets: [Sheet] = []
    /// Pictures that were not there.
    private(set) var missing: [String] = []
    /// Pixels that all sheets together may still have. Below zero when they would not fit into the memory.
    private(set) var freePixels = 1 << 26
    private var places: [Key: [Int: Place]] = [:]
    private var names = UniqueNames()
    private let cell: Int

    init(for tiles: [MapScene.Tile], of scene: MapScene, _ pictures: MapPictures) {
        cell = scene.cell
        var used: [Key: Set<Int>] = [:]
        for tile in tiles { used[Key(set: tile.set, tint: tile.tint), default: []].insert(tile.number) }
        // The plain ones come first and get the better names.
        for (key, numbers) in used.sorted(by: { ($0.key.set, $1.key.tint.number) < ($1.key.set, $0.key.tint.number) }) {
            add(scene.tilesets[key.set], numbers, as: key, pictures)
        }
    }

    func place(of tile: MapScene.Tile) -> Place? { places[Key(set: tile.set, tint: tile.tint)]?[tile.number] }

    // MARK: Layout

    private static func columns(of set: MapScene.Tileset, _ image: PixelImage) -> Int { max(set.columns ?? (image.width - set.margin + set.spacing) / (set.tileSize.x + set.spacing), 1) }

    /// The picture of a tile, and which part of it that is.
    static func source(of number: Int, in set: MapScene.Tileset, _ pictures: MapPictures) -> (image: PixelImage, area: PixelRect)? {
        if let piece = set.pieces[number] {
            guard let image = pictures.image(of: piece.picture) else { return nil }
            let area = (piece.area ?? image.bounds).intersection(image.bounds)
            return area.isEmpty ? nil : (image, area)
        }
        guard number >= 0, let image = set.picture.flatMap(pictures.image) else { return nil }
        let columns = columns(of: set, image), row = number / columns
        guard row < image.height else { return nil }
        let corner = SIMD2(number % columns, row) &* (set.tileSize &+ set.spacing) &+ set.margin
        let area = PixelRect(x: corner.x, y: corner.y, width: set.tileSize.x, height: set.tileSize.y)
        return area.intersection(image.bounds).isEmpty ? nil : (image, area)
    }

    private mutating func add(_ set: MapScene.Tileset, _ numbers: Set<Int>, as key: Key, _ pictures: MapPictures) {
        let isPlain = key.tint == .white, side = set.fillsCells ? set.tileSize.max() : set.unit > 1 ? set.unit : set.tileSize.x
        // Everything that moves needs all of its pictures.
        let wanted = numbers.union(numbers.flatMap { set.motions[$0]?.map(\.number) ?? [] })
        for number in wanted where Self.source(of: number, in: set, pictures) == nil { noteMissing(number, of: set, pictures) }

        func room(_ size: SIMD2<Int>, isPiece: Bool) -> SIMD2<Int> {
            if set.fillsCells { return SIMD2(repeating: size.max()) }
            let unit = isPiece ? cell : set.unit
            return (size &+ (unit - 1)) / unit &* unit
        }
        var areas: [Int: PixelRect] = [:], size = SIMD2(0, 0), base: PixelImage?, grid: (columns: Int, count: Int, tile: SIMD2<Int>)?
        func area(of number: Int) -> PixelRect? {
            if let known = areas[number] { return known }
            guard let grid, (0..<grid.count).contains(number), set.pieces[number] == nil else { return nil }
            return PixelRect(x: number % grid.columns * grid.tile.x, y: number / grid.columns * grid.tile.y, width: grid.tile.x, height: grid.tile.y)
        }
        // The sheet looks like the picture that people know, as long as that is not too large.
        if isPlain, let picture = set.picture, let image = pictures.image(of: picture) {
            let columns = Self.columns(of: set, image), rows = max((image.height - set.margin + set.spacing) / (set.tileSize.y + set.spacing), 1), tile = room(set.tileSize, isPiece: false)
            if columns <= Project.largestSheet / tile.x, rows <= Project.largestSheet / tile.y {
                (size, grid) = (SIMD2(columns, rows) &* tile, (columns, columns * rows, tile))
                if set.margin == 0, set.spacing == 0, tile == set.tileSize {
                    let whole = PixelRect(x: 0, y: 0, width: size.x, height: size.y)
                    base = image.bounds == whole ? image : image.cropped(to: whole)
                    // Pictures of several tiles are there already.
                    for number in wanted { if let area = set.pieces[number]?.area, area.intersection(whole) == area, area.width % cell == 0, area.height % cell == 0 { areas[number] = area } }
                }
            }
        }
        let others = wanted.filter { area(of: $0) == nil }.sorted() + (isPlain ? rest(of: set, besides: wanted, pictures) : [])
        let boxes = others.compactMap { number in Self.source(of: number, in: set, pictures).map { (number, room(SIMD2($0.area.width, $0.area.height), isPiece: set.pieces[number] != nil)) } }
        size = Self.pack(boxes, side: side, below: size, into: &areas)
        guard size.x > 0, size.y > 0 else { return }
        freePixels -= size.x * size.y
        guard freePixels >= 0 else { return }

        // Only what the picture does not have yet has to be drawn.
        let drawn = (base == nil ? Array(0..<(grid?.count ?? 0)) : []) + others
        var image = base.map { $0.width == size.x && $0.height == size.y ? $0 : $0.resized(width: size.x, height: size.y) } ?? PixelImage(width: size.x, height: size.y)
        var pieces: [Int: PixelRect] = [:]
        if !drawn.isEmpty {
            image.edit(in: image.bounds) { pixels in
                for number in drawn {
                    guard let area = area(of: number), let (source, part) = Self.source(of: number, in: set, pictures) else { continue }
                    let corner = SIMD2(Int(Double(area.width - part.width) * set.anchor.x), Int(Double(area.height - part.height) * set.anchor.y))
                    pieces[number] = PixelRect(x: corner.x, y: corner.y, width: part.width, height: part.height)
                    source.draw(part, onto: pixels, width: size.x, at: SIMD2(area.x, area.y) &+ corner, tint: key.tint)
                }
            }
        }
        let alpha = Int((Double(key.tint.a) / 2.55).rounded()), name = key.tint == RGBA(r: 255, g: 255, b: 255, a: key.tint.a) && !isPlain ? "\(set.name) \(alpha)%" : set.name
        var sheet = Sheet(name: names.next(name, fallback: String(localized: "Tiles")), image: image, tileSize: side), found: [Int: PixelRect] = [:]
        for number in wanted { found[number] = area(of: number) }
        sheet.moving = Self.moving(set, area, used: numbers, all: grid != nil, &found)
        places[key] = Dictionary(uniqueKeysWithValues: found.map { number, area in
            (number, Place(sheet: sheets.count, area: area, picture: pieces[number] ?? PixelRect(x: 0, y: 0, width: area.width, height: area.height)))
        })
        sheets.append(sheet)
    }

    private mutating func noteMissing(_ number: Int, of set: MapScene.Tileset, _ pictures: MapPictures) {
        guard let picture = set.pieces[number]?.picture ?? set.picture, !picture.path.isEmpty, pictures.image(of: picture) == nil else { return }
        let name = ImportFiles.name(of: picture.path)
        if !missing.contains(name) { missing.append(name) }
    }

    /// The other pictures of a collection, for whoever goes on with the map. Not when they would make a huge sheet.
    private func rest(of set: MapScene.Tileset, besides wanted: Set<Int>, _ pictures: MapPictures) -> [Int] {
        guard set.picture == nil, set.pieces.count < 1024 else { return [] }
        var room = 1 << 22
        return set.pieces.keys.sorted().filter { number in
            guard !wanted.contains(number), room > 0, let (_, area) = Self.source(of: number, in: set, pictures) else { return false }
            room -= area.width * area.height
            return room > 0
        }
    }

    /// Finds room for tiles of any size, row by row and the tallest first. Returns the size of the sheet.
    private static func pack(_ boxes: [(number: Int, size: SIMD2<Int>)], side: Int, below grid: SIMD2<Int>, into areas: inout [Int: PixelRect]) -> SIMD2<Int> {
        guard !boxes.isEmpty else { return grid }
        func whole(_ length: Int) -> Int { (length + side - 1) / side * side }
        let space = boxes.reduce(0) { $0 + whole($1.size.x) * whole($1.size.y) }
        let width = min(max(grid.x, whole(Int(Double(space).squareRoot().rounded(.up))), whole(boxes.map(\.size.x).max()!)), Project.largestSheet)
        var next = SIMD2(0, whole(grid.y)), row = 0
        for (number, size) in boxes.sorted(by: { ($1.size.y, $0.number) < ($0.size.y, $1.number) }) {
            if next.x + size.x > width { (next, row) = (SIMD2(0, next.y + row), 0) }
            // What does not fit on any sheet stays away.
            guard next.x + size.x <= width, next.y + size.y <= Project.largestSheet else { continue }
            areas[number] = PixelRect(x: next.x, y: next.y, width: size.x, height: size.y)
            (next.x, row) = (next.x + whole(size.x), max(row, whole(size.y)))
        }
        return SIMD2(width, next.y + row)
    }

    // MARK: Motion

    /// Tiles that show several pictures. On a map, such a tile shows the first of them, even when that is another tile.
    private static func moving(_ set: MapScene.Tileset, _ area: (Int) -> PixelRect?, used: Set<Int>, all: Bool, _ found: inout [Int: PixelRect]) -> [MovingTile] {
        var result: [MovingTile] = [], taken: Set<PixelPoint> = []
        for (number, frames) in set.motions.sorted(by: { (used.contains($1.key) ? 1 : 0, $0.key) < (used.contains($0.key) ? 1 : 0, $1.key) }) {
            guard let first = frames.first?.number, let home = area(first), used.contains(number) || all && first == number else { continue }
            if used.contains(number) { found[number] = home }
            // Other tiles with the same picture must not start to move.
            if first != number, used.contains(first), set.motions[first] == nil { continue }
            let (numbers, rate, swings) = steps(frames), places = numbers.compactMap(area)
            guard places.count == numbers.count, Set(numbers).count > 1, places.allSatisfy({ $0.width == home.width && $0.height == home.height }), taken.insert(home.corner).inserted else { continue }
            result.append(MovingTile(width: home.width, height: home.height, frames: places.map(\.corner), rate: rate, swings: swings))
        }
        return result
    }

    /// Every picture is there equally long here, so one that stays longer comes several times.
    private static func steps(_ frames: [MapScene.Frame]) -> (numbers: [Int], rate: Double, swings: Bool) {
        func divisor(_ a: Int, _ b: Int) -> Int { b == 0 ? a : divisor(b, a % b) }
        let times = frames.map { min(max($0.milliseconds, 1), 60_000) }, shared = times.reduce(0, divisor), all = times.reduce(0, +)
        var numbers = frames.map(\.number), length = Double(all) / Double(frames.count)
        if all / shared <= 48 {
            // Nothing stays longer than a second.
            let parts = (shared + 999) / 1000
            (numbers, length) = (zip(frames, times).flatMap { Array(repeating: $0.number, count: $1 / shared * parts) }, Double(shared) / Double(parts))
        }
        let count = numbers.count / 2 + 1, swings = numbers.count > 3 && numbers.count % 2 == 0 && (1..<count).allSatisfy { numbers[$0] == numbers[numbers.count - $0] }
        return (swings ? Array(numbers.prefix(count)) : numbers, min(max(1000 / length, MovingTile.rates.lowerBound), MovingTile.rates.upperBound), swings)
    }
}

private nonisolated extension RGBA {
    var number: UInt32 { UInt32(r) << 24 | UInt32(g) << 16 | UInt32(b) << 8 | UInt32(a) }
}

private nonisolated extension PixelImage {
    /// Copies a part into the pixels of a larger picture. What is beyond the edge of this one stays clear.
    func draw(_ part: PixelRect, onto target: UnsafeMutableBufferPointer<RGBA>, width targetWidth: Int, at corner: SIMD2<Int>, tint: RGBA) {
        let inside = part.intersection(bounds)
        pixels.withUnsafeBufferPointer { source in
            for y in inside.y..<max(inside.maxY, inside.y) {
                let from = y * width, to = (y - part.y + corner.y) * targetWidth + corner.x - part.x
                for x in inside.x..<max(inside.maxX, inside.x) { target[to + x] = source[from + x] * tint }
            }
        }
    }
}
