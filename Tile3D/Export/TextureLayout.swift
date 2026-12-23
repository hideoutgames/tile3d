import Foundation
import simd

/// Where everything that a model shows of a sheet lies in the picture of a file.
///
/// Engines read a little beyond the edge of a tile, most of all with smooth filtering and from far away. On a sheet that is where the next
/// tile begins, and its color shows up as a thin line. So in a file, every area has a border that repeats its outermost pixels.
nonisolated struct TextureLayout: Sendable {
    /// A part of the sheet that stays in one piece.
    struct Area: Sendable {
        /// Its place on the sheet.
        var source: PixelRect
        /// Its place in the picture. It is only smaller than the source when all of that has the same color.
        var place: PixelRect
        /// Everything around it that has the colors of its outermost pixels.
        var block: PixelRect
    }

    /// The size of the picture.
    let size: PixelSize
    /// Those that were asked for come first, in the same order.
    let areas: [Area]
    /// The width of the borders when everything is still where it was on the sheet. Nil after areas have moved.
    let margin: Int?
    /// Tiles that nothing shows, and that make room for a border.
    let cleared: [PixelRect]
    /// No more than this of a border can be seen.
    let border: Int

    /// Finds a place for areas that do not overlap. Plain ones have a single color, so they can have their border inside.
    init(_ sources: [PixelRect], isPlain: [Bool], on sheet: Sheet) { self = LayoutMaker(sources, isPlain: isPlain, sheet: sheet).best }

    var isInPlace: Bool { margin != nil }

    fileprivate init(size: PixelSize, areas: [Area], margin: Int? = nil, cleared: [PixelRect] = [], border: Int = 0) {
        (self.size, self.areas, self.margin, self.cleared, self.border) = (size, areas, margin, cleared, border)
    }

    /// Where a point of an area is in the picture.
    func place(_ point: SIMD2<Float>, in area: Int) -> SIMD2<Float> {
        let (source, place) = (areas[area].source, areas[area].place), way = point - SIMD2(Float(source.x), Float(source.y))
        let scale = SIMD2(Float(place.width) / Float(source.width), Float(place.height) / Float(source.height))
        return SIMD2(Float(place.x), Float(place.y)) + way * scale
    }
}

/// Finds the layout that people can read best among those that are not too large.
private nonisolated struct LayoutMaker {
    private struct Item {
        var source: PixelRect
        var isPlain: Bool

        /// A plain tile only needs its middle, which leaves the rest of it as a border.
        var inner: PixelRect {
            guard isPlain else { return source }
            let x = source.width >= 16 ? source.width / 4 : 0, y = source.height >= 16 ? source.height / 4 : 0
            return PixelRect(x: source.x + x, y: source.y + y, width: source.width - 2 * x, height: source.height - 2 * y)
        }
        var hasOwnBorder: Bool { inner.width < source.width && inner.height < source.height }

        /// The space that it needs on every side. Narrow pieces can do with less, because from far away they are gone before anybody could see
        /// what is next to them.
        func margin(_ border: Int, isTight: Bool) -> Int {
            hasOwnBorder ? 0 : isTight && min(source.width, source.height) < 16 ? min(2, border) : border
        }
    }

    /// Areas that share a tile of the sheet, and all tiles that they touch.
    private struct Group {
        var tiles: PixelRect
        var items: [Int] = []
    }

    private enum Order {
        /// The same rows and columns as on the sheet, with all of its tiles.
        case sheet
        /// The same without rows and columns that nothing shows.
        case table
        /// One tile after the other, like words on a page.
        case page
    }

    private let sheet: Sheet
    private let tile: Int
    private let sizes: [PixelSize]
    private var items: [Item] = []
    /// In the order in which somebody would read the sheet.
    private var groups: [Group] = []
    private var old: Int { sheet.width * sheet.height }
    private var wholeSheet: PixelSize { PixelSize(width: sheet.width, height: sheet.height) }

    init(_ sources: [PixelRect], isPlain: [Bool], sheet: Sheet) {
        (self.sheet, sizes) = (sheet, Self.sizes(for: sheet))
        tile = max(sheet.tileSize, 1)
        items = zip(sources, isPlain).map { Item(source: $0, isPlain: $1) }
        var joined = JoinedAreas(sources.map { [tile] in Self.tiles(of: $0, tile) })
        joined.settle()
        let (tiles, numbers) = joined.result
        groups = tiles.map { Group(tiles: $0) }
        for index in items.indices.sorted(by: { (sources[$0].y, sources[$0].x) < (sources[$1].y, sources[$1].x) }) { groups[numbers[index]].items.append(index) }
        groups.sort { ($0.tiles.y, $0.tiles.x) < ($1.tiles.y, $1.tiles.x) }
    }

    private static func tiles(of area: PixelRect, _ tile: Int) -> PixelRect {
        func number(_ place: Int) -> Int { Int((Double(place) / Double(tile)).rounded(.down)) }
        return PixelRect(from: PixelPoint(x: number(area.x), y: number(area.y)), to: PixelPoint(x: number(area.maxX - 1), y: number(area.maxY - 1)))
    }

    // MARK: Choosing

    var best: TextureLayout {
        // Nothing is next to a picture that is shown as a whole.
        if items.count == 1, items[0].source == sheet.bounds { return untouched }
        let stays = inPlace(border: 4)
        // Many models can share a sheet of colors as long as it stays the same.
        if let stays, items.allSatisfy(\.hasOwnBorder) { return stays }
        for border in [max(4, tile / 8), 4, 2, 1] {
            guard let (least, packed) = smallest(border) else { continue }
            if let stays, stays.cleared.isEmpty, old <= max(least * 4, 1 << 18) { return stays }
            if least > old, let layout = stays ?? inPlace(border: 2) { return layout }
            // What is easy to read may take some room, but no more than the sheet did if there is a way. Small pictures cost next to nothing.
            for room in [least > old ? least * 2 : min(least * 4, old), 1 << 16] {
                for order in [Order.sheet, .table, .page] {
                    for size in sizes where size.width * size.height <= room { if let layout = cells(size, order, border: border) { return layout } }
                }
            }
            return packed
        }
        return stays ?? inPlace(border: 2) ?? inPlace(border: 1) ?? untouched
    }

    private func smallest(_ border: Int) -> (pixels: Int, layout: TextureLayout)? {
        for size in sizes {
            if let packed = pack(groups.flatMap(\.items), into: size, border: border, isTight: true) { return (size.width * size.height, layout(size, packed)) }
        }
        return nil
    }

    /// Powers of two, because some engines resize everything else, and that blurs every pixel. Small ones come first, and then those that
    /// are closest to a square.
    private static let allSizes: [PixelSize] = {
        let sides = (3...13).map { 1 << $0 }
        let all = sides.flatMap { width in sides.filter { max($0, width) <= min($0, width) * 4 }.map { PixelSize(width: width, height: $0) } }
        func shape(_ size: PixelSize) -> Int { max(size.width, size.height) / min(size.width, size.height) }
        return all.sorted { ($0.width * $0.height, shape($0), -$0.width) < ($1.width * $1.height, shape($1), -$1.width) }
    }()

    /// Those that are not too large for a sheet. No side gets more than twice as long as the longer one of the sheet, and large pictures only
    /// get twice as large as a whole.
    private static func sizes(for sheet: Sheet) -> [PixelSize] {
        func rounded(_ side: Int) -> Int { allSizes.lazy.map(\.width).filter { $0 >= side }.min() ?? 8192 }
        let (width, height) = (rounded(sheet.width), rounded(sheet.height)), longest = min(max(width, height) * 2, 8192), most = max(width * height * 2, min(width * height * 4, 1 << 20))
        return allSizes.filter { max($0.width, $0.height) <= longest && $0.width * $0.height <= most }
    }

    private func layout(_ size: PixelSize, _ places: [(item: Int, area: TextureLayout.Area)], more: [TextureLayout.Area] = []) -> TextureLayout {
        TextureLayout(size: size, areas: places.sorted { $0.item < $1.item }.map(\.area) + more, border: visibleBorder)
    }

    private var visibleBorder: Int { max(tile * 5 / 16, 5) }

    // MARK: In place

    private var untouched: TextureLayout {
        TextureLayout(size: wholeSheet, areas: items.map { TextureLayout.Area(source: $0.source, place: $0.source, block: $0.source) }, margin: 0)
    }

    /// Everything stays where it is. Nil when there is no room for the borders.
    private func inPlace(border: Int) -> TextureLayout? {
        let areas = items.map { item in
            TextureLayout.Area(source: item.source, place: item.inner, block: item.source.expanded(by: item.margin(border, isTight: false)))
        }
        guard areas.allSatisfy({ $0.block.intersection(sheet.bounds) == $0.block }) else { return nil }
        var joined = JoinedAreas(areas.map(\.block))
        joined.settle()
        guard joined.result.areas.count == areas.count else { return nil }
        // A border would take a piece out of a tile that nothing shows, so the rest of that goes too.
        let shown = Set(groups.flatMap { Self.places(in: $0.tiles) }), reached = Set(areas.filter { $0.block != $0.source }.flatMap { Self.places(in: Self.tiles(of: $0.block, tile)) })
        let cleared = reached.subtracting(shown).map { area(ofTile: $0) }.filter { !sheet.isEmpty(in: $0) }
        return TextureLayout(size: wholeSheet, areas: areas, margin: border, cleared: cleared, border: visibleBorder)
    }

    private static func places(in area: PixelRect) -> [PixelPoint] {
        (area.y..<area.maxY).flatMap { y in (area.x..<area.maxX).map { PixelPoint(x: $0, y: y) } }
    }

    private func area(ofTile place: PixelPoint) -> PixelRect {
        PixelRect(x: place.x * tile, y: place.y * tile, width: tile, height: tile).intersection(sheet.bounds)
    }

    // MARK: Cells

    /// Every tile gets a cell of the same size with room for a border, and everything in it stays where it is.
    private func cells(_ size: PixelSize, _ order: Order, border: Int) -> TextureLayout? {
        let whole = Self.tiles(of: sheet.bounds, tile)
        var pitch = tile + 2 * border, left: [Int] = [], top: [Int] = []
        if order != .page {
            guard groups.allSatisfy({ $0.tiles.intersection(whole) == $0.tiles }) else { return nil }
            // How many columns and rows come before each one.
            var across = [Int](repeating: order == .sheet ? 1 : 0, count: whole.width), down = [Int](repeating: order == .sheet ? 1 : 0, count: whole.height)
            for group in groups {
                for x in group.tiles.x..<group.tiles.maxX { across[x] = 1 }
                for y in group.tiles.y..<group.tiles.maxY { down[y] = 1 }
            }
            (left, top) = (across.reduce(into: [0]) { $0.append($0.last! + $1) }, down.reduce(into: [0]) { $0.append($0.last! + $1) })
            pitch = max(pitch, min(size.width / left.last!, size.height / top.last!, tile * 2))
        }
        // Smaller copies of the picture put four or eight pixels together, which should all belong to the same cell.
        pitch = pitch / 8 * 8 >= tile + 2 * border ? pitch / 8 * 8 : (pitch + 3) / 4 * 4
        // The same pixels come together there as on the sheet when tiles begin at a multiple of four.
        let margin = max((pitch - tile) / 8 * 4, border), count = PixelSize(width: size.width / pitch, height: size.height / pitch)
        guard groups.reduce(0, { $0 + $1.tiles.width * $1.tiles.height }) <= count.width * count.height else { return nil }
        if order != .page, left.last! > count.width || top.last! > count.height { return nil }

        var skyline = Skyline(count), result: [(item: Int, area: TextureLayout.Area)] = []
        for group in groups {
            guard let (cells, content) = content(of: group, pitch: pitch, margin: margin, border: border, grows: order == .page),
                  let corner = order == .page ? skyline.place(cells) : PixelPoint(x: left[group.tiles.x], y: top[group.tiles.y]) else { return nil }
            result += content.map { ($0.item, $0.area.moved(x: corner.x * pitch, y: corner.y * pitch)) }
        }
        guard order == .sheet else { return layout(size, result) }
        // There is room for tiles that nothing shows as well, so whoever opens the picture finds the whole sheet.
        let shown = Set(groups.flatMap { Self.places(in: $0.tiles) }), others = Self.places(in: whole).filter { !shown.contains($0) && !sheet.isEmpty(in: area(ofTile: $0)) }
        return layout(size, result, more: others.map { place in
            area(area(ofTile: place), in: PixelRect(x: place.x, y: place.y, width: 1, height: 1), pitch: pitch, margin: margin).moved(x: place.x * pitch, y: place.y * pitch)
        })
    }

    /// An area at its place in a cell, or in several of them that belong together.
    private func area(_ source: PixelRect, in tiles: PixelRect, pitch: Int, margin: Int) -> TextureLayout.Area {
        TextureLayout.Area(
            source: source, place: source.moved(x: margin - tiles.x * tile, y: margin - tiles.y * tile),
            block: PixelRect(x: 0, y: 0, width: tiles.width * pitch, height: tiles.height * pitch))
    }

    /// Everything in a cell, and how many cells that takes. Pieces of the same tile move apart where they have no room for their borders.
    private func content(of group: Group, pitch: Int, margin: Int, border: Int, grows: Bool) -> (cells: PixelSize, areas: [(item: Int, area: TextureLayout.Area)])? {
        let cells = PixelSize(width: group.tiles.width, height: group.tiles.height)
        var areas = group.items.map { (item: $0, area: area(items[$0].source, in: group.tiles, pitch: pitch, margin: margin)) }
        if areas.count == 1 { return (cells, areas) }
        for more in 0...(grows ? 4 : 0) {
            let cells = PixelSize(width: cells.width + (more + 1) / 2, height: cells.height + more / 2)
            for isTight in [false, true] {
                for index in areas.indices { areas[index].area.block = areas[index].area.place.expanded(by: items[areas[index].item].margin(border, isTight: isTight)) }
                if areas.indices.allSatisfy({ a in (0..<a).allSatisfy { areas[a].area.block.intersection(areas[$0].area.block).isEmpty } }) { return (cells, areas) }
                if let packed = pack(group.items, into: PixelSize(width: cells.width * pitch, height: cells.height * pitch), border: border, isTight: isTight) { return (cells, packed) }
            }
        }
        return nil
    }

    // MARK: Packing

    /// Puts every area as far up as it goes, and then as far to the left.
    private func pack(_ list: [Int], into size: PixelSize, border: Int, isTight: Bool) -> [(item: Int, area: TextureLayout.Area)]? {
        func rounded(_ length: Int) -> Int { (length + 3) / 4 * 4 }
        let margins = list.map { items[$0].margin(border, isTight: isTight) }
        let blocks = zip(list, margins).map { PixelSize(width: rounded(items[$0].source.width + 2 * $1), height: rounded(items[$0].source.height + 2 * $1)) }
        guard blocks.reduce(0, { $0 + $1.width * $1.height }) <= size.width * size.height else { return nil }
        var skyline = Skyline(size), result: [(Int, TextureLayout.Area)] = []
        for (place, index) in list.enumerated() {
            guard let corner = skyline.place(blocks[place]) else { return nil }
            let (source, inner) = (items[index].source, items[index].inner), way = PixelPoint(x: corner.x + margins[place] - source.x, y: corner.y + margins[place] - source.y)
            let block = PixelRect(x: corner.x, y: corner.y, width: blocks[place].width, height: blocks[place].height)
            result.append((index, TextureLayout.Area(source: source, place: inner.moved(x: way.x, y: way.y), block: block)))
        }
        return result
    }
}

private nonisolated extension TextureLayout.Area {
    func moved(x: Int, y: Int) -> Self { Self(source: source, place: place.moved(x: x, y: y), block: block.moved(x: x, y: y)) }
}

/// The lower edge of everything that has a place already.
private nonisolated struct Skyline {
    private let size: PixelSize
    private var steps: [(x: Int, y: Int, width: Int)]

    init(_ size: PixelSize) {
        self.size = size
        steps = [(0, 0, size.width)]
    }

    mutating func place(_ block: PixelSize) -> PixelPoint? {
        var best: (step: Int, y: Int)?
        for start in steps.indices {
            guard steps[start].x + block.width <= size.width else { break }
            var y = 0, width = 0, index = start
            while width < block.width {
                y = max(y, steps[index].y)
                width += steps[index].width
                index += 1
            }
            if y + block.height <= size.height, y < best?.y ?? .max { best = (start, y) }
        }
        guard let best else { return nil }
        let x = steps[best.step].x, end = x + block.width
        var next = best.step
        while next < steps.count, steps[next].x + steps[next].width <= end { next += 1 }
        if next < steps.count, steps[next].x < end { (steps[next].width, steps[next].x) = (steps[next].x + steps[next].width - end, end) }
        steps.replaceSubrange(best.step..<next, with: [(x, best.y + block.height, block.width)])
        return PixelPoint(x: x, y: best.y)
    }
}

/// Areas that become one as soon as they overlap.
nonisolated struct JoinedAreas {
    private var areas: [PixelRect]
    /// The area that each one has become a part of.
    private var owners: [Int]

    init(_ areas: [PixelRect]) { (self.areas, owners) = (areas, Array(areas.indices)) }

    private mutating func owner(_ index: Int) -> Int {
        var index = index
        while owners[index] != index {
            owners[index] = owners[owners[index]]
            index = owners[index]
        }
        return index
    }

    mutating func join(_ a: Int, _ b: Int) {
        let first = owner(a), second = owner(b)
        guard first != second else { return }
        areas[min(first, second)] = areas[first].union(areas[second])
        owners[max(first, second)] = min(first, second)
    }

    /// Goes on until no area overlaps another one.
    mutating func settle() {
        guard let all = areas.first.map({ areas.reduce($0) { $0.union($1) } }) else { return }
        // Only looks at areas that are close to each other.
        let side = max((max(all.width, all.height) + 127) / 128, 8), columns = all.width / side + 1, rows = all.height / side + 1
        var isSettled = false
        while !isSettled {
            isSettled = true
            var latest = [Int](repeating: -1, count: columns * rows), entries: [(area: Int, before: Int)] = []
            for index in areas.indices where owners[index] == index {
                let area = areas[index]
                for y in (area.y - all.y) / side...(area.maxY - 1 - all.y) / side {
                    for x in (area.x - all.x) / side...(area.maxX - 1 - all.x) / side {
                        var entry = latest[y * columns + x], isKnown = false
                        while entry >= 0 {
                            let other = owner(entries[entry].area), own = owner(index)
                            if other != own, !areas[other].intersection(areas[own]).isEmpty {
                                join(other, own)
                                isSettled = false
                            }
                            // Whatever has become a part of another area is there already.
                            isKnown = isKnown || owner(other) == owner(index)
                            entry = entries[entry].before
                        }
                        guard !isKnown else { continue }
                        entries.append((index, latest[y * columns + x]))
                        latest[y * columns + x] = entries.count - 1
                    }
                }
            }
        }
    }

    /// What is left, and which of them every area has become a part of.
    var result: (areas: [PixelRect], numbers: [Int]) {
        var copy = self, left: [PixelRect] = [], numbers = [Int](repeating: -1, count: areas.count)
        for index in areas.indices {
            let owner = copy.owner(index)
            if numbers[owner] < 0 {
                numbers[owner] = left.count
                left.append(areas[owner])
            }
            numbers[index] = numbers[owner]
        }
        return (left, numbers)
    }
}
