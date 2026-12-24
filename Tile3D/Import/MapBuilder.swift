import Foundation
import simd

/// Makes levels from the maps of a file: a sheet for each tileset, an object for each map, and a grid for each of its layers.
nonisolated struct MapBuilder {
    /// What a tile brings to its place.
    private struct Look {
        var paint: LevelPaint
        var stands: Bool
        /// By cell, row by row from its upper left one: whether there is something to see, and whether anything below it is hidden. Empty for
        /// what stands.
        var cells: [(paint: LevelPaint?, hides: Bool)] = []
    }

    private struct Request: Hashable {
        var tile: Int32
        var cell: Int
    }

    private let scene: MapScene
    private let sheets: MapSheets
    private var looks: [Request: Look?] = [:]
    /// What tiles between the cells show.
    private var strayPaints: Set<LevelPaint> = []

    /// How many tiles may lie on each other in one cell. More than that nobody could tell apart.
    private static let mostPiled = 8
    /// How far apart two floors of a house are, in cells.
    private static let story = 4

    static func model(from scene: MapScene, files: ImportFiles, named name: String) throws -> ImportedModel {
        let pictures = MapPictures(files), shown = scene.maps.map { shownLayers(of: $0, in: scene, pictures) }
        var isUsed = [Bool](repeating: false, count: scene.tiles.count)
        for layer in shown.joined() { for spot in layer.spots { isUsed[Int(spot.tile)] = true } }
        var builder = MapBuilder(scene: scene, sheets: MapSheets(for: zip(scene.tiles, isUsed).filter(\.1).map(\.0), of: scene, pictures))
        try Task.checkCancellation()
        guard builder.sheets.freePixels >= 0 else { throw ImportError.largeMap }
        let missing = scene.missing + builder.sheets.missing.filter { !scene.missing.contains($0) }
        guard let project = try builder.project(shown, named: name) else { throw missing.first.map(ImportError.missing) ?? .emptyMap }
        return ImportedModel(name: name, project: project, missing: missing)
    }

    private init(scene: MapScene, sheets: MapSheets) { (self.scene, self.sheets) = (scene, sheets) }

    // MARK: What there is to see

    /// Layers that only say where nobody can walk have nothing to show, and numbers without tiles only get in the way of those that have some.
    /// When there is nothing else, they are what people see, because nobody wants to open an empty map.
    private static func shownLayers(of map: MapScene.Map, in scene: MapScene, _ pictures: MapPictures) -> [MapScene.Layer] {
        let markers = map.layers.map { $0.kind == .numbers ? $0.word != .none : isMarker($0, in: map, scene, pictures) }
        var result: [MapScene.Layer] = []
        for (layer, isMarker) in zip(map.layers, markers) where !isMarker {
            var layer = layer
            if layer.kind == .numbers { layer.isVisible = false }
            result.append(layer)
        }
        let hasPictures = result.contains { layer in layer.kind == .tiles && layer.spots.contains { MapSheets.source(of: scene.tiles[Int($0.tile)].number, in: scene.tilesets[scene.tiles[Int($0.tile)].set], pictures) != nil } }
        if !hasPictures { result = map.layers }
        if !result.contains(where: \.isVisible) { for index in result.indices { result[index].isVisible = true } }
        return result
    }

    /// Whether a layer is only there for collisions. Then it is hidden, or its tiles are plain signs, such as a red square. A layer may be called
    /// that way for its houses and trees as well, and nobody should lose those.
    private static func isMarker(_ layer: MapScene.Layer, in map: MapScene.Map, _ scene: MapScene, _ pictures: MapPictures) -> Bool {
        guard layer.word != .none, !layer.isPicture else { return false }
        if layer.word == .collision, !layer.isVisible { return true }
        let tiles = Set(layer.spots.map(\.tile)).map { scene.tiles[Int($0)] }
        guard !tiles.contains(where: { $0.pose == .standing }) else { return false }
        var colors: Set<RGBA> = [], hasPicture = false
        for tile in tiles where colors.count < 4 {
            guard let (image, area) = MapSheets.source(of: tile.number, in: scene.tilesets[tile.set], pictures) else { continue }
            hasPicture = true
            for y in area.y..<area.maxY { for x in area.x..<area.maxX where image[x, y].a > 0 && colors.count < 4 { colors.insert(image[x, y]) } }
        }
        guard hasPicture else { return layer.word == .collision }
        if layer.word == .collision { return colors.count < 4 || Set(tiles.map(\.number)).count < 2 }
        // Some people draw everything with two colors.
        let sets = Set(tiles.map(\.set))
        return colors.count < 4 && tiles.count < 3 && !map.layers.contains { other in other.word == .none && other.spots.contains { sets.contains(scene.tiles[Int($0.tile)].set) } }
    }

    // MARK: Project

    private mutating func project(_ shown: [[MapScene.Layer]], named name: String) throws -> Project? {
        var objects: [SceneObject] = [], names = UniqueNames()
        let frames = zip(scene.maps, shown).map { map, layers in frame(of: map, layers) }
        // All of them together stand around the middle of the scene.
        let low = frames.map(\.low).reduce(frames.first?.low ?? .zero, pointwiseMin), high = frames.map(\.high).reduce(frames.first?.high ?? .zero, pointwiseMax)
        let middle = SIMD2((low.x + high.x) >> 1, (low.y + high.y) >> 1), folders = scene.worlds.map { SceneFolder(name: $0.isEmpty ? String(localized: "Folder") : $0) }
        for (index, map) in scene.maps.enumerated() {
            let isAlone = scene.maps.count == 1, own = frames[index].middle
            guard var object = try object(from: map, shown[index], middle: own, named: isAlone || map.name.isEmpty ? name : map.name) else { continue }
            object.name = names.next(object.name, fallback: name)
            // Farther away, numbers are no longer exact enough for a tile.
            let reach = SIMD2(repeating: 1 << 16), way = pointwiseMax(pointwiseMin(own &+ frames[index].place &- middle, reach), 0 &- reach)
            if !isAlone, way != .zero || map.floor != 0 { object.transform(by: simd_float4x4(translation: SIMD3(Float(way.x), Float(map.floor * Self.story), Float(way.y)))) }
            object.folder = folders.indices.contains(map.world) ? folders[map.world].id : nil
            objects.append(object)
        }
        guard !objects.isEmpty else { return nil }
        let paints = Set(objects.flatMap(\.layers).flatMap { $0.level?.paints ?? [] }).union(strayPaints), used = Set(paints.map(\.sheet))
        var project = Project(layers: [], sheets: sheets.sheets.filter { used.contains($0.id) }, palette: palette(of: paints))
        project.pixelsPerUnit = scene.cell
        (project.objects, project.activeObjectID) = (objects, objects[0].id)
        project.folders = folders.filter { folder in objects.contains { $0.folder == folder.id } }
        project.updateLevels(since: Project(layers: [], sheets: [], palette: []), using: LevelMesher())
        project.settleFolders()
        return project
    }

    /// The main colors of what the map shows.
    private func palette(of paints: Set<LevelPaint>) -> [RGBA] {
        var pixels: [RGBA] = []
        let places = Dictionary(uniqueKeysWithValues: sheets.sheets.enumerated().map { ($1.id, $0) })
        func order(_ paint: LevelPaint) -> (Int, Int, Int, Int) { (places[paint.sheet] ?? 0, paint.y, paint.x, paint.turn) }
        for paint in paints.sorted(by: { order($0) < order($1) }) where pixels.count < 1 << 18 {
            guard let image = places[paint.sheet].map({ sheets.sheets[$0].layers[0].image }) else { continue }
            // A few thousand pixels say enough about a large picture.
            let area = paint.area, step = max(Int((Double(area.width * area.height) / 8192).squareRoot()), 1)
            for y in stride(from: area.y, to: area.maxY, by: step) { for x in stride(from: area.x, to: area.maxX, by: step) { pixels.append(image[x, y]) } }
        }
        guard !pixels.isEmpty else { return Palette.standard }
        let image = PixelImage(width: pixels.count, height: 1, pixels: pixels), colors = image.isPixelArt ? image.dominantColors(limit: 64) : image.typicalColors(limit: 32)
        return colors.isEmpty ? Palette.standard : Palette.sorted(Palette.unique(colors))
    }

    /// The cells that a map takes up in its world, and the one in its middle, counted from its own first cell.
    private func frame(of map: MapScene.Map, _ layers: [MapScene.Layer]) -> (place: SIMD2<Int>, low: SIMD2<Int>, high: SIMD2<Int>, middle: SIMD2<Int>) {
        func cells(_ pixels: Int) -> Int { Int((Double(pixels) / Double(scene.cell)).rounded(.toNearestOrAwayFromZero)) }
        let place = SIMD2(cells(map.place.x), cells(map.place.y))
        var low = SIMD2(0, 0), high = SIMD2(0, 0)
        if let size = map.size {
            high = SIMD2(cells(size.x), cells(size.y))
        } else if let first = layers.lazy.flatMap(\.spots).first {
            var (least, most) = (first.place, first.place)
            for layer in layers { for spot in layer.spots { (least, most) = (pointwiseMin(least, spot.place), pointwiseMax(most, spot.place)) } }
            (low, high) = (SIMD2<Int>(truncatingIfNeeded: least), SIMD2<Int>(truncatingIfNeeded: most) &+ 1)
        }
        // Layers with other cells have to begin where one of theirs does.
        func divisor(_ a: Int, _ b: Int) -> Int { b == 0 ? a : divisor(b, a % b) }
        let steps = Set(layers.map { $0.cell / divisor($0.cell, scene.cell) }).reduce(1) { min($0 / divisor($0, $1) * $1, 1 << 20) }, step = steps < LevelMap.limit ? steps : 1
        func middle(_ a: Int, _ b: Int) -> Int { Int((Double((a + b) >> 1) / Double(step)).rounded(.down)) * step }
        return (place, place &+ low, place &+ high, SIMD2(middle(low.x, high.x), middle(low.y, high.y)))
    }

    // MARK: Objects

    private mutating func object(from map: MapScene.Map, _ layers: [MapScene.Layer], middle: SIMD2<Int>, named name: String) throws -> SceneObject? {
        var grids: [(layer: Int, map: LevelMap)] = [], strays: [(layer: Int, ground: Int, first: Int, tiles: [MapPiles.Stray])] = [], most: [Int: Int] = [:]
        for (index, layer) in layers.enumerated() {
            try Task.checkCancellation()
            let part = try self.grids(of: layer, in: map, middle: middle)
            grids += part.grids.map { (index, $0) }
            guard let last = part.strays.map(\.order).max() else { continue }
            // Tiles without a grid lie on the last one, where those of the layer below may already be.
            let ground = grids.count - 1, first = most[ground] ?? 0
            strays.append((index, ground, first, part.strays))
            most[ground] = first + last
            strayPaints.formUnion(part.strays.map(\.paint))
        }
        guard !grids.isEmpty || !strays.isEmpty else { return nil }
        // Numbers that nobody sees are no ground to stand on.
        for index in grids.indices where layers[grids[index].layer].kind == .numbers && !layers[grids[index].layer].isVisible { grids[index].map.isSolid = false }
        let reach = reach(of: map, grids, middle: middle), isBlocked = mark(&grids, cover(of: map, within: reach), withEmptyCells: reach.withEmptyCells, middle: middle)
        let heights = lift(&grids, isRaised: most[-1] != nil)
        var parts: [(layer: Int, map: LevelMap?, mesh: Mesh)] = []
        for (index, layer) in layers.enumerated() {
            parts += grids.filter { $0.layer == index }.map { (index, $0.map, Mesh()) }
            guard let own = strays.first(where: { $0.layer == index }) else { continue }
            let low = own.ground < 0 ? 0 : heights[own.ground], high = own.ground + 1 < heights.count ? heights[own.ground + 1] : low + 1, count = most[own.ground]!
            let mesh = mesh(of: own.tiles, cell: layer.cell, end: map.isCut ? map.size : nil, middle: middle) { order in
                // The lowest of all lies on the floor.
                (low + (high - low) * (own.ground < 0 ? Float(own.first + order - 1) / Float(count) : Float(own.first + order) / Float(count + 1))) * LevelMesher.lift
            }
            if !mesh.isEmpty { parts.append((index, nil, mesh)) }
        }

        var names = UniqueNames(), result: [ModelLayer] = [], open: [(folder: Int, id: UUID)] = []
        if isBlocked {
            var collision = ModelLayer(name: names.next(String(localized: "Collision"), fallback: ""))
            (collision.collision, collision.ignoresBones) = (Collision(followsLevel: true), true)
            result.append(collision)
        }
        // A folder lies above everything that is in it.
        func close(to depth: Int) {
            while open.count > depth {
                let (number, id) = open.removeLast()
                var folder = ModelLayer(id: id, name: names.next(map.folders[number].name, fallback: String(localized: "Folder")), isVisible: map.folders[number].isVisible)
                (folder.folder, folder.parent) = (LayerFolder(), open.last?.id)
                result.append(folder)
            }
        }
        for (index, grid, mesh) in parts {
            var path: [Int] = [], next = layers[index].folder
            while let folder = next { (path, next) = ([folder] + path, map.folders[folder].parent) }
            let shared = zip(open, path).prefix { $0.folder == $1 }.count
            close(to: shared)
            for folder in path.dropFirst(shared) { open.append((folder, UUID())) }
            var layer = ModelLayer(name: names.next(layers[index].name, fallback: String(localized: "Layer")), isVisible: layers[index].isVisible)
            (layer.level, layer.mesh, layer.parent) = (grid, mesh, open.last?.id)
            result.append(layer)
        }
        close(to: 0)
        return SceneObject(name: name, layers: result)
    }

    /// Whether a grid has the cells of the map, so that it can lie on others like it.
    private func isUsual(_ map: LevelMap) -> Bool { map.cell == scene.cell && map.placement.matrix == .identity }

    /// Layers with other cells than most, or with cells between those, cannot lie on them, so they need a little room between them to be seen. Tells
    /// how high every grid is, counted in layers. All of them can be raised to leave room for something below.
    private func lift(_ grids: inout [(layer: Int, map: LevelMap)], isRaised: Bool) -> [Float] {
        let isUsual = grids.map { self.isUsual($0.map) }, begins = isRaised || isUsual.first == false ? 1 : 0
        var heights: [Float] = [], below = begins
        for index in grids.indices {
            var place = grids[index].map.placement.matrix.translation
            if isUsual[index] {
                heights.append(Float(below))
                // They lie on each other by themselves.
                place.y = Float(begins)
                below += 1
            } else {
                // Between the two that it lies between, or right on the floor.
                let start = isUsual[..<index].lastIndex(of: true).map { $0 + 1 } ?? 0, end = isUsual[index...].firstIndex(of: true) ?? grids.count, more = start > 0 || isRaised ? 1 : 0
                heights.append(Float(below - 1) + Float(index - start + more) / Float(end - start + more))
                place.y = heights[index]
            }
            if place != .zero { grids[index].map.placement = SceneObject.Movement(simd_float4x4(translation: SIMD3(place.x, place.y * LevelMesher.lift, place.z))) }
        }
        return heights
    }

    /// Tiles without a grid are the same as those that somebody draws. They share their corners, and what lies beyond the end of the map is cut off.
    private func mesh(of strays: [MapPiles.Stray], cell: Int, end: SIMD2<Int>?, middle: SIMD2<Int>, height: (Int) -> Float) -> Mesh {
        var vertices: [Vertex] = [], faces: [Face] = [], numbers: [SIMD3<Int>: Int32] = [:]
        for stray in strays {
            let low = end == nil ? stray.low : pointwiseMax(stray.low, .zero), high = end == nil ? stray.high : pointwiseMin(stray.high, end!)
            guard all(low .< high) else { continue }
            var face = Face(corners: .zero, uv: .zero, sheet: stray.paint.sheet)
            for (slot, corner) in [SIMD2(low.x, high.y), high, SIMD2(high.x, low.y), low].enumerated() {
                let key = SIMD3(corner.x, corner.y, stray.order)
                if numbers[key] == nil {
                    let place = SIMD2<Float>(corner &- middle &* scene.cell) / Float(scene.cell)
                    numbers[key] = Int32(vertices.count)
                    vertices.append(Vertex(position: SIMD3(place.x, height(stray.order), place.y)))
                }
                face.corners[slot] = numbers[key]!
                face.setUV(stray.paint.pixel(at: SIMD2<Float>(corner &- stray.corner) / Float(cell)), at: slot)
            }
            faces.append(face)
        }
        return Mesh(vertices: vertices, faces: faces)
    }

    // MARK: Tiles

    private mutating func look(of number: Int32, cell: Int) -> Look? {
        let request = Request(tile: number, cell: cell)
        if let known = looks[request] { return known }
        let look = makeLook(of: scene.tiles[Int(number)], cell: cell)
        looks[request] = look
        return look
    }

    private func makeLook(of tile: MapScene.Tile, cell: Int) -> Look? {
        guard let place = sheets.place(of: tile) else { return nil }
        let sheet = sheets.sheets[place.sheet], image = sheet.layers[0].image, area = place.area
        var pixels = scene.tilesets[tile.set].fillsCells ? area.width : cell
        if let size = tile.size, size.x > 0, size.y > 0 {
            // Larger or smaller than its picture. That works as long as whole pixels fill a cell.
            let across = Double(place.picture.width * cell) / Double(size.x), down = Double(place.picture.height * cell) / Double(size.y), whole = Int(min(across, 1e6).rounded())
            if whole > 0, abs(across - Double(whole)) < 0.02, abs(down - Double(whole)) < 0.02, area.width % whole == 0, area.height % whole == 0 { pixels = whole }
        }
        guard area.width >= pixels, area.height >= pixels, !image.isClear(in: area) else { return nil }
        let paint = LevelPaint(sheet: sheet.id, x: area.x, y: area.y, size: pixels, width: area.width / pixels, height: area.height / pixels, turn: tile.turn)
        var look = Look(paint: paint, stands: tile.pose == .standing || tile.pose == .automatic && paint.width * paint.height > 1)
        guard !look.stands else { return look }
        // More different tiles do not fit into a level.
        guard paint.width * paint.height <= Int(UInt16.max) else { return nil }
        for row in 0..<paint.rows {
            for column in 0..<paint.columns {
                let part = paint.tile(column: column, row: row)
                look.cells.append(image.isClear(in: part.area) ? (nil, false) : (part, image.isSolid(in: part.area)))
            }
        }
        return look
    }

    /// How far a layer lies beside the cells of the map. A few of its tiles may still have a place of their own.
    private static func shift(of layer: MapScene.Layer) -> SIMD2<Int16> {
        guard let first = layer.spots.first?.shift, layer.spots.contains(where: { $0.shift != .zero }) else { return .zero }
        // Whatever most of them have in common stays when one is taken away for each that differs.
        var most = (shift: first, count: 0)
        for spot in layer.spots { most = spot.shift == most.shift ? (most.shift, most.count + 1) : most.count > 0 ? (most.shift, most.count - 1) : (spot.shift, 1) }
        return layer.spots.count(where: { $0.shift == most.shift }) * 2 > layer.spots.count ? most.shift : .zero
    }

    /// The tiles of a layer on a grid, those that lie on others on further ones, and those that lie between the cells.
    private mutating func grids(of layer: MapScene.Layer, in map: MapScene.Map, middle: SIMD2<Int>) throws -> (grids: [LevelMap], strays: [MapPiles.Stray]) {
        struct Entry {
            var floors: [(number: UInt16, hides: Bool)] = []
            var picture: UInt16 = 0
            var columns = 1
        }
        var grid = LevelMap(cell: layer.cell, density: scene.cell), entries: [Int32: Entry] = [:]
        var low = SIMD2<Int>(repeating: .max), high = SIMD2<Int>(repeating: .min), count = 0
        for spot in layer.spots {
            if entries[spot.tile] == nil {
                var entry = Entry()
                if let look = look(of: spot.tile, cell: layer.cell) {
                    entry.columns = look.paint.columns
                    if look.stands { entry.picture = grid.number(of: look.paint) } else { entry.floors = look.cells.map { ($0.paint.map { grid.number(of: $0) } ?? 0, $0.hides) } }
                }
                entries[spot.tile] = entry
            }
            guard let entry = entries[spot.tile], entry.picture != 0 || !entry.floors.isEmpty else { continue }
            let place = SIMD2<Int>(truncatingIfNeeded: spot.place)
            count += max(entry.floors.count, 1)
            guard count <= MapScene.mostTiles else { throw ImportError.largeMap }
            (low, high) = (pointwiseMin(low, place), pointwiseMax(high, entry.picture != 0 ? place : place &+ SIMD2(entry.columns, entry.floors.count / entry.columns) &- 1))
        }
        guard low.x <= high.x else { return ([], []) }
        // Levels end where the app does not go.
        let way = SIMD2(middle.x * scene.cell / layer.cell, middle.y * scene.cell / layer.cell), reach = SIMD2(repeating: LevelMap.limit)
        guard all((low &- way) .> (0 &- reach)), all((high &- way) .< reach) else { throw ImportError.largeMap }
        let shift = Self.shift(of: layer), end = !map.isCut ? nil : map.size.map { SIMD2(($0.x + layer.cell - 1) / layer.cell, ($0.y + layer.cell - 1) / layer.cell) }
        // Tiles between the cells also touch those next to theirs.
        if layer.spots.contains(where: { $0.shift != shift }) { (low, high) = (low &- 1, high &+ 1) }
        let size = high &- low &+ 1

        // Where a few tiles are far apart, the room between them already takes up a lot of memory.
        let most = size.x * size.y > 1 << 22 ? 2 : Self.mostPiled
        var piles = MapPiles(from: low, size: size, cell: layer.cell, shift: SIMD2<Int>(truncatingIfNeeded: shift), most: most)
        for spot in layer.spots {
            guard let entry = entries[spot.tile] else { continue }
            let place = SIMD2<Int>(truncatingIfNeeded: spot.place)
            if entry.picture != 0 { piles.stand(entry.picture, at: place) }
            for (index, floor) in entry.floors.enumerated() where floor.number != 0 {
                let cell = place &+ SIMD2(index % entry.columns, index / entry.columns)
                guard let paint = grid.paint(floor.number) else { continue }
                if spot.shift != shift {
                    piles.lay(paint, beside: cell &* layer.cell &+ SIMD2<Int>(truncatingIfNeeded: spot.shift))
                } else if end.map({ all(cell .>= 0) && all(cell .< $0) }) ?? true {
                    piles.lay(floor.number, paint, at: cell, hides: floor.hides)
                }
            }
        }
        piles.tidy()
        if shift != .zero { grid.placement = SceneObject.Movement(simd_float4x4(translation: SIMD3(Float(shift.x), 0, Float(shift.y)) / Float(scene.cell))) }
        let grids = (0..<max(piles.floors.count, piles.pictures.count)).map { level in
            var result = grid
            let floor = level < piles.floors.count ? piles.floors[level] : [], picture = level < piles.pictures.count ? piles.pictures[level] : []
            let used = (0..<size.x * size.y).filter { index in !floor.isEmpty && floor[index] != 0 || !picture.isEmpty && picture[index] != 0 }, start = low &- way
            result.update(used.lazy.map { start &+ SIMD2($0 % size.x, $0 / size.x) }) { place, cell in
                let index = (place.y - start.y) * size.x + place.x - start.x
                if !floor.isEmpty { cell.floor = floor[index] }
                if !picture.isEmpty { cell.picture = picture[index] }
            }
            return result
        }
        return (grids, piles.strays)
    }

    // MARK: Collisions

    /// The first and the last cell where a wall is of any use: on the map and right beside it, because nobody gets past the first one. Beside a
    /// level of a world there may be another one, so it has to keep to itself. Where a few tiles are extremely far apart, only what is drawn counts.
    private func reach(of map: MapScene.Map, _ grids: [(layer: Int, map: LevelMap)], middle: SIMD2<Int>) -> (low: SIMD2<Int>, high: SIMD2<Int>, withEmptyCells: Bool) {
        var low = SIMD2<Int>(repeating: .max), high = SIMD2<Int>(repeating: .min)
        for grid in grids {
            guard let bounds = grid.map.bounds else { continue }
            let cell = grid.map.cell, last = (bounds.high &+ 1) &* cell &- 1
            (low, high) = (pointwiseMin(low, (bounds.low &* cell).divided(by: scene.cell)), pointwiseMax(high, last.divided(by: scene.cell)))
        }
        guard low.x <= high.x else { return (.zero, .zero, false) }
        (low, high) = (low &+ middle, high &+ middle)
        func fits(_ low: SIMD2<Int>, _ high: SIMD2<Int>) -> Bool { (high.x - low.x + 1) * (high.y - low.y + 1) <= MapScene.mostTiles }
        if let size = map.size {
            let end = (size &- 1).divided(by: scene.cell), first = map.isCut ? .zero : pointwiseMin(low, .zero) &- 1, last = map.isCut ? end : pointwiseMax(high, end) &+ 1
            if fits(first, last) { return (first, last, true) }
        }
        return !map.isCut && fits(low &- 1, high &+ 1) ? (low &- 1, high &+ 1, true) : (low, high, false)
    }

    /// Everything on a map that says that nobody can walk there: tiles, layers, objects and numbers.
    private mutating func cover(of map: MapScene.Map, within reach: (low: SIMD2<Int>, high: SIMD2<Int>, withEmptyCells: Bool)) -> MapCover {
        var cover = MapCover(from: reach.low, to: reach.high)
        cover.add(map.cover)
        for shape in map.shapes { cover.add(shape) }
        for layer in map.layers where layer.kind == .tiles && (layer.isVisible || layer.word != .none) {
            let ratio = Double(layer.cell) / Double(scene.cell)
            var known: [Int32: MapCover] = [:]
            for spot in layer.spots {
                let set = scene.tilesets[scene.tiles[Int(spot.tile)].set], number = scene.tiles[Int(spot.tile)].number
                let isSolid = layer.word != .none || spot.isSolid || set.solid.contains(number)
                guard isSolid || set.shapes[number] != nil else { continue }
                let place = SIMD2<Int>(truncatingIfNeeded: spot.place)
                if ratio != 1 {
                    let start = SIMD2(Double(place.x), Double(place.y))
                    for shape in outline(of: spot.tile, cell: layer.cell, isSolid: isSolid).shapes { cover.add(shape.map { ($0 + start) * ratio }) }
                    continue
                }
                let key = isSolid ? spot.tile : -1 - spot.tile
                if known[key] == nil {
                    let (shapes, length) = outline(of: spot.tile, cell: layer.cell, isSolid: isSolid)
                    known[key] = shapes.reduce(into: MapCover(from: SIMD2(repeating: -length), to: SIMD2(repeating: length))) { $0.add($1) }
                }
                cover.add(known[key]!, at: place)
            }
        }
        return cover
    }

    /// What a tile covers, in cells from the place that it has on its layer, and how far that can be from there.
    private mutating func outline(of number: Int32, cell: Int, isSolid: Bool) -> (shapes: [[SIMD2<Double>]], length: Int) {
        let tile = scene.tiles[Int(number)], set = scene.tilesets[tile.set], look = look(of: number, cell: cell), place = sheets.place(of: tile)
        // Layers for collisions show nothing, so their tiles are on no sheet.
        let own = SIMD2(place?.area.width ?? set.tileSize.x, place?.area.height ?? set.tileSize.y)
        let paint = look?.paint ?? LevelPaint(sheet: UUID(), x: 0, y: 0, size: cell, width: max((own.x + cell - 1) / cell, 1), height: max((own.y + cell - 1) / cell, 1), turn: tile.turn)
        let stands = look?.stands ?? (tile.pose != .lying && paint.width * paint.height > 1), top = stands ? Double(1 - paint.rows) : 0, length = max(paint.width, paint.height)
        if let shapes = set.shapes[tile.number] {
            let corner = place.map { SIMD2(Double($0.picture.x), Double($0.picture.y)) } ?? SIMD2(0, Double(paint.height * cell - set.tileSize.y)), scale = Double(paint.size)
            return (shapes.map { shape in shape.map { paint.turned(($0 + corner) / scale) + SIMD2(0, top) } }, length)
        }
        func box(_ low: SIMD2<Double>, _ high: SIMD2<Double>) -> [SIMD2<Double>] { [low, SIMD2(high.x, low.y), high, SIMD2(low.x, high.y)] }
        guard stands, let place else { return ([box(SIMD2(0, top), SIMD2(Double(paint.columns), top + Double(paint.rows)))], length) }
        // Nobody walks through the trunk of a tree, but below its leaves.
        let image = sheets.sheets[place.sheet].layers[0].image, steps = (0..<8).map { (Float($0) + 0.5) / 8 }
        let counts = (0..<paint.columns).map { column in
            steps.reduce(0) { sum, y in sum + steps.count { x in
                let pixel = paint.pixel(at: SIMD2(Float(column) + x, Float(paint.rows - 1) + y))
                return image[Int(pixel.x), Int(pixel.y)].a > 127
            } }
        }
        let most = counts.max() ?? 0
        return (counts.indices.filter { counts[$0] >= min(most, 16) && counts[$0] > 0 }.map { box(SIMD2(Double($0), 0), SIMD2(Double($0 + 1), 1)) }, length)
    }

    /// Marks every blocked cell on the lowest layer that has something there. Where nothing is drawn, the mark goes to the lowest layer of all, and
    /// keeps people from walking off the edge. Returns whether there was any.
    private func mark(_ grids: inout [(layer: Int, map: LevelMap)], _ cover: MapCover, withEmptyCells: Bool, middle: SIMD2<Int>) -> Bool {
        let all = cover.blocked
        guard !all.isEmpty else { return false }
        // Grids that lie beside the cells only get what no other one has.
        let isUsual = grids.map { $0.map.placement.matrix == .identity }, order = grids.indices.filter { isUsual[$0] } + grids.indices.filter { !isUsual[$0] }
        var done: Set<SIMD2<Int>> = []
        for index in order where grids[index].map.isSolid {
            let cell = grids[index].map.cell
            var blocked: [SIMD2<Int>] = [], places: Set<SIMD2<Int>> = []
            grids[index].map.forEachCell { place, _ in
                // The cell of the map that its middle is in.
                let home = cell == scene.cell ? place : SIMD2((place.x * 2 + 1) * cell, (place.y * 2 + 1) * cell).divided(by: scene.cell * 2)
                guard cover.blocks(home &+ middle), !done.contains(home) else { return }
                blocked.append(place)
                places.insert(home)
            }
            done.formUnion(places)
            if !blocked.isEmpty { grids[index].map.update(blocked) { $1.mark = .blocked } }
        }
        guard withEmptyCells, let lowest = order.first(where: { grids[$0].map.isSolid && grids[$0].map.cell == scene.cell }) else { return !done.isEmpty }
        grids[lowest].map.update(all.lazy.map { $0 &- middle }.filter { !done.contains($0) }) { $1.mark = .blocked }
        return true
    }
}

private nonisolated extension LevelPaint {
    /// Where a place on the tile is once it has been turned. Both count in cells from the upper left corner. This is the opposite of `pixel`.
    func turned(_ place: SIMD2<Double>) -> SIMD2<Double> {
        var place = place, across = Double(width), down = Double(height)
        if turn >= 4 { place.x = across - place.x }
        for _ in 0..<turn % 4 { (place, across, down) = (SIMD2(down - place.y, place.x), down, across) }
        return place
    }
}

private nonisolated extension PixelImage {
    func isClear(in area: PixelRect) -> Bool { allPixels(in: area) { $0.a == 0 } }
    func isSolid(in area: PixelRect) -> Bool { allPixels(in: area) { $0.a == 255 } }

    private func allPixels(in area: PixelRect, _ fits: (RGBA) -> Bool) -> Bool {
        let area = area.intersection(bounds)
        return pixels.withUnsafeBufferPointer { pixels in (area.y..<max(area.maxY, area.y)).allSatisfy { y in (area.x..<area.maxX).allSatisfy { fits(pixels[y * width + $0]) } } }
    }
}
