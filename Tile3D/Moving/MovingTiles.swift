import Foundation

nonisolated extension Sheet {
    /// The picture of a moving tile that an area lies in.
    func picture(at area: PixelRect) -> (tile: Int, frame: Int)? {
        for (index, tile) in moving.enumerated() {
            if let frame = tile.areas.firstIndex(where: { $0.intersection(area) == area }) { return (index, frame) }
        }
        return nil
    }

    /// Where the model shows what is in an area. For every picture of a moving tile, that is the tile itself.
    func home(of area: PixelRect) -> PixelRect {
        guard let (index, frame) = picture(at: area) else { return area }
        return area.moved(by: moving[index].frames[frame].way(to: moving[index].frames[0]))
    }

    func home(ofTile tile: PixelPoint) -> PixelPoint { self.tile(at: home(of: area(ofTile: tile)).corner) }

    /// The way there in pixels.
    func wayHome(fromTile tile: PixelPoint) -> PixelPoint {
        let area = area(ofTile: tile)
        return area.corner.way(to: home(of: area).corner)
    }

    /// What people work on at once: a tile, or the whole picture when it belongs to a larger one that moves.
    func workArea(ofTile tile: PixelPoint) -> PixelRect {
        let area = area(ofTile: tile)
        return picture(at: area).map { moving[$0.tile].area(of: $0.frame) } ?? area
    }

    /// The tiles that pictures of moving tiles are on.
    var pictureTiles: Set<PixelPoint> { Set(moving.flatMap(\.areas).flatMap(tiles(in:))) }

    func tiles(in area: PixelRect) -> [PixelPoint] {
        let tiles = tiles(touching: area)
        return (tiles.y..<max(tiles.maxY, tiles.y)).flatMap { y in (tiles.x..<max(tiles.maxX, tiles.x)).map { PixelPoint(x: $0, y: y) } }
    }

    /// Shows the content of one place at another one as well.
    mutating func copyPicture(from old: PixelRect, to new: PixelRect) {
        updateBitmaps { $0.image.replace(new, with: $0.image.cropped(to: old)) }
    }

    mutating func swapPictures(_ a: PixelRect, _ b: PixelRect) {
        updateBitmaps { layer in
            let first = layer.image.cropped(to: a)
            layer.image.replace(a, with: layer.image.cropped(to: b))
            layer.image.replace(b, with: first)
        }
    }

    /// Pictures follow when two tiles have traded places. Those that are larger than a tile only lose a piece to the other one.
    mutating func exchangePlaces(_ a: PixelRect, _ b: PixelRect) {
        let first = PixelPoint(x: a.x, y: a.y), second = PixelPoint(x: b.x, y: b.y)
        func moved(_ place: PixelPoint) -> PixelPoint { place == first ? second : place == second ? first : place }
        for index in moving.indices where moving[index].width == a.width && moving[index].height == a.height {
            moving[index].frames = moving[index].frames.map(moved)
            moving[index].added = moving[index].added.map(moved)
        }
    }

    /// What becomes of a tile in every other picture of a ready made motion.
    private func changes(of tile: MovingTile) -> [PictureChange] {
        tile.motion?.changes(of: TileShape(composite.cropped(to: tile.area)), way: tile.way ?? .right) ?? []
    }

    /// Where every pixel of each picture comes from in the tile itself, or -1 for nothing. The first picture is the tile.
    func sources(of tile: MovingTile) -> [[Int]] { [Array(0..<tile.width * tile.height)] + changes(of: tile).map(\.sources) }

    /// Draws all pictures of a ready made motion again, from what the tile looks like now.
    mutating func drawPictures(of tile: MovingTile, palette: [RGBA]) {
        guard tile.motion != nil else { return }
        let colors = TileColors(composite.cropped(to: tile.area), palette: palette)
        for (area, change) in zip(tile.areas.dropFirst(), changes(of: tile)) {
            for index in layers.indices { layers[index].image.replace(area, with: change.apply(to: layers[index].image.cropped(to: tile.area), colors: colors)) }
            // Light goes where its pixels go.
            if let light = glow?.image.cropped(to: tile.area) { glow?.image.replace(area, with: change.apply(to: light)) }
        }
    }
}

nonisolated extension PixelPoint {
    static let zero = PixelPoint(x: 0, y: 0)

    func moved(by way: PixelPoint) -> PixelPoint { PixelPoint(x: x + way.x, y: y + way.y) }
    /// The way from here to another place.
    func way(to other: PixelPoint) -> PixelPoint { PixelPoint(x: other.x - x, y: other.y - y) }
}

nonisolated extension PixelRect {
    var corner: PixelPoint { PixelPoint(x: x, y: y) }
    func moved(by way: PixelPoint) -> PixelRect { moved(x: way.x, y: way.y) }
}

nonisolated extension PixelImage {
    /// Puts another picture in the place of an area, clear pixels included.
    mutating func replace(_ area: PixelRect, with other: PixelImage) {
        let part = area.intersection(bounds), width = width
        guard !part.isEmpty, other.width == area.width, other.height == area.height else { return }
        edit(in: part) { out in
            other.pixels.withUnsafeBufferPointer { source in
                for y in part.y..<part.maxY {
                    (out.baseAddress! + y * width + part.x).update(from: source.baseAddress! + (y - area.y) * other.width + part.x - area.x, count: part.width)
                }
            }
        }
    }

    /// Whether an area looks the same in another picture of the same size.
    func isSame(in area: PixelRect, as other: PixelImage) -> Bool {
        let part = area.intersection(bounds)
        guard width == other.width, part == area.intersection(other.bounds) else { return false }
        return pixels.withUnsafeBufferPointer { a in
            other.pixels.withUnsafeBufferPointer { b in
                (part.y..<part.maxY).allSatisfy { y in
                    memcmp(a.baseAddress! + y * width + part.x, b.baseAddress! + y * width + part.x, part.width * MemoryLayout<RGBA>.stride) == 0
                }
            }
        }
    }
}

/// Letting tiles move. The index says which sheet they are on.
nonisolated extension Project {
    /// Lets a piece of a sheet move in a ready made way. Returns whether there was room for its pictures.
    @discardableResult
    mutating func animate(_ area: PixelRect, onSheet index: Int, with motion: TileMotion, way: TileWay = .right, rate: Double? = nil) -> Bool {
        settle(area, onSheet: index)
        let count = motion.changes(of: TileShape(sheets[index].composite.cropped(to: area)), way: way).count
        guard let places = placesForPictures(count, like: area, onSheet: index) else { return false }
        var tile = MovingTile(width: area.width, height: area.height, frames: [PixelPoint(x: area.x, y: area.y)] + places, rate: rate ?? motion.rate, added: places)
        (tile.motion, tile.way) = (motion, way)
        sheets[index].moving.append(tile)
        sheets[index].drawPictures(of: tile, palette: palette)
        return true
    }

    /// Shows tiles that are on the sheet already one after another.
    mutating func play(_ pictures: [PixelRect], onSheet index: Int, rate: Double = MovingTile.usualRate) {
        guard let first = pictures.first, pictures.count > 1 else { return }
        for picture in pictures { settle(picture, onSheet: index) }
        sheets[index].moving.append(MovingTile(width: first.width, height: first.height, frames: pictures.map { PixelPoint(x: $0.x, y: $0.y) }, rate: rate))
    }

    /// Gives a tile that stands still a second picture, for whoever wants to draw them. Returns whether there was room for it.
    @discardableResult
    mutating func addPictures(to area: PixelRect, onSheet index: Int) -> Bool {
        settle(area, onSheet: index)
        guard let places = placesForPictures(1, like: area, onSheet: index) else { return false }
        sheets[index].moving.append(MovingTile(
            width: area.width, height: area.height, frames: [PixelPoint(x: area.x, y: area.y)] + places, rate: MovingTile.usualRate, added: places))
        sheets[index].copyPicture(from: area, to: sheets[index].moving.last!.area(of: 1))
        return true
    }

    /// Lets everything stand still that has a picture in an area. Pictures that were made for it leave the sheet, and so do the rows
    /// that it got for them.
    mutating func settle(_ area: PixelRect, onSheet index: Int) {
        let settled = sheets[index].moving.filter { $0.areas.contains { !$0.intersection(area).isEmpty } }
        guard !settled.isEmpty else { return }
        sheets[index].moving.removeAll { tile in settled.contains { $0.id == tile.id } }
        for tile in settled { clear(tile.added, of: tile, onSheet: index) }
        shrink(sheet: index)
    }

    /// Frees places, unless the model shows them by now.
    private mutating func clear(_ places: [PixelPoint], of tile: MovingTile, onSheet index: Int) {
        let used = usedTiles(of: sheets[index])
        for place in places {
            let area = PixelRect(x: place.x, y: place.y, width: tile.width, height: tile.height)
            if used.isDisjoint(with: sheets[index].tiles(in: area)) { sheets[index].updateBitmaps { $0.image.clear(area) } }
        }
    }

    /// Gives a sheet its own height back when nothing is left in the rows that it got for pictures.
    private mutating func shrink(sheet index: Int) {
        let sheet = sheets[index]
        guard let height = sheet.ownHeight, height < sheet.height else { return sheets[index].ownHeight = nil }
        let added = PixelRect(x: 0, y: height, width: sheet.width, height: sheet.height - height)
        guard sheet.moving.flatMap(\.areas).allSatisfy({ $0.intersection(added).isEmpty }), sheet.isEmpty(in: added),
              usedTiles(of: sheet).isDisjoint(with: sheet.tiles(in: added)) else { return }
        sheets[index].resize(width: sheet.width, height: height)
    }

    /// Free places for pictures as large as an area. They end up next to each other, so that people can still find their way around the sheet.
    private mutating func placesForPictures(_ count: Int, like area: PixelRect, onSheet index: Int) -> [PixelPoint]? {
        let sheet = sheets[index], size = sheet.tileSize, width = (area.width + size - 1) / size, height = (area.height + size - 1) / size
        let columns = max(min(count, sheet.columns / width), 1), rows = (count + columns - 1) / columns
        guard let start = freePlace(for: PixelSize(width: columns * width, height: rows * height), sheet: index, growsBy: rows * height) else { return nil }
        if sheets[index].height > sheet.height { sheets[index].ownHeight = sheet.ownHeight ?? sheet.height }
        return (0..<count).map { PixelPoint(x: (start.x + $0 % columns * width) * size, y: (start.y + $0 / columns * height) * size) }
    }

    /// A tile that got a copy of its own moves like the one that it was copied from.
    mutating func copyMotion(of source: PixelRect, by offset: PixelPoint, onSheet index: Int) {
        guard let tile = sheets[index].moving.first(where: { $0.area.intersection(source) == source }),
              let places = placesForPictures(tile.frames.count - 1, like: source, onSheet: index) else { return }
        var copy = tile
        copy.id = UUID()
        (copy.width, copy.height, copy.added) = (source.width, source.height, places)
        copy.frames = [PixelPoint(x: source.x + offset.x, y: source.y + offset.y)] + places
        // A part of a picture does not move the way the whole picture does.
        if source != tile.area { copy.motion = nil }
        for frame in 1..<copy.frames.count {
            let picture = source.moved(x: tile.frames[frame].x - tile.area.x, y: tile.frames[frame].y - tile.area.y)
            sheets[index].copyPicture(from: picture, to: copy.area(of: frame))
        }
        sheets[index].moving.append(copy)
    }

    // MARK: Pictures

    private mutating func changePictures(of id: UUID, onSheet index: Int, _ body: (inout Project, inout MovingTile) -> Void) {
        guard let place = sheets[index].moving.firstIndex(where: { $0.id == id }) else { return }
        var tile = sheets[index].moving[place]
        body(&self, &tile)
        // From here on, the pictures are what somebody made of them.
        tile.motion = nil
        if let place = sheets[index].moving.firstIndex(where: { $0.id == id }) { sheets[index].moving[place] = tile }
    }

    /// Adds a copy of a picture right after it. Returns whether there was room.
    mutating func duplicatePicture(_ frame: Int, of id: UUID, onSheet index: Int) -> Bool {
        var isDone = false
        changePictures(of: id, onSheet: index) { project, tile in
            guard let place = project.placesForPictures(1, like: tile.area, onSheet: index)?.first else { return }
            tile.frames.insert(place, at: frame + 1)
            tile.added.append(place)
            project.sheets[index].copyPicture(from: tile.area(of: frame), to: tile.area(of: frame + 1))
            isDone = true
        }
        return isDone
    }

    /// The first picture is the tile itself, so it stays where it is. When it is taken away, the next one trades places with it first.
    mutating func removePicture(_ frame: Int, of id: UUID, onSheet index: Int) {
        guard let tile = sheets[index].moving.first(where: { $0.id == id }), tile.frames.count > 1 else { return }
        if frame == 0 { sheets[index].swapPictures(tile.area, tile.area(of: 1)) }
        // A single picture does not move.
        if tile.frames.count == 2 { return settle(tile.area, onSheet: index) }
        let place = tile.frames[max(frame, 1)]
        changePictures(of: id, onSheet: index) { _, tile in
            tile.frames.removeAll { $0 == place }
            tile.added.removeAll { $0 == place }
        }
        if tile.added.contains(place) {
            clear([place], of: tile, onSheet: index)
            shrink(sheet: index)
        }
    }

    /// Lets a picture show at another time. Again the tile itself stays where it is, and gets the content of whatever is shown first.
    mutating func movePicture(_ frame: Int, to target: Int, of id: UUID, onSheet index: Int) {
        guard frame != target else { return }
        changePictures(of: id, onSheet: index) { project, tile in
            let home = tile.frames[0]
            tile.frames.insert(tile.frames.remove(at: frame), at: target)
            guard let other = tile.frames.firstIndex(of: home), other != 0 else { return }
            project.sheets[index].swapPictures(tile.area, tile.area(of: other))
            tile.frames.swapAt(0, other)
        }
    }

    // MARK: Following

    /// Pictures of ready made motions follow after their tile was drawn on. Whoever draws on one of the others takes over.
    mutating func updatePictures(since old: Project) {
        for index in sheets.indices where sheets[index].moving.contains(where: { $0.motion != nil }) {
            guard let before = old.sheet(sheets[index].id) else { continue }
            let known = Dictionary(before.bitmaps.map { ($0.id, $0.image) }) { first, _ in first }
            let changed = sheets[index].bitmaps.filter { known[$0.id]?.revision != $0.image.revision }
            guard !changed.isEmpty else { continue }
            func hasChanged(_ area: PixelRect) -> Bool {
                changed.contains { layer in !(known[layer.id].map { $0.isSame(in: area, as: layer.image) } ?? layer.image.isEmpty(in: area)) }
            }
            for (place, tile) in sheets[index].moving.enumerated() where tile.motion != nil {
                let past = before.moving.first { $0.id == tile.id }
                // Pictures that have only just been made are right. The copy of a tile may have been painted on since then.
                if let past, past.frames != tile.frames || past.motion != tile.motion || past.way != tile.way { continue }
                if hasChanged(tile.area) {
                    sheets[index].drawPictures(of: tile, palette: palette)
                } else if past != nil, tile.areas.contains(where: hasChanged) {
                    sheets[index].moving[place].motion = nil
                }
            }
        }
    }
}

private nonisolated extension PixelImage {
    func isEmpty(in area: PixelRect) -> Bool {
        let area = area.intersection(bounds)
        return (area.y..<area.maxY).allSatisfy { y in pixels[y * width + area.x..<y * width + area.maxX].allSatisfy { $0.a == 0 } }
    }
}
