import Foundation
import simd

/// Reads worlds from LDtk. Every level becomes a map of its own at its place in the world.
nonisolated struct LDtkReader {
    private let files: ImportFiles
    private var scene = MapScene()
    /// Positions of the tilesets, and what the file says about layers and entities, by the numbers that they have there.
    private var sets: [Int: Int] = [:]
    private var layers: [Int: JSONValue] = [:]
    private var entities: [Int: JSONValue] = [:]
    /// Tilesets with a tile for every color that the numbers of a layer have.
    private var colors: [Int: (set: Int, places: [Int: Int])] = [:]

    static func read(_ data: Data, files: ImportFiles) throws -> MapScene {
        guard let root = JSONValue(data), root["defs"].exists, root["levels"].exists || root["worlds"].exists else { throw ImportError.unreadable }
        var reader = LDtkReader(files: files)
        reader.addDefinitions(root["defs"])
        let worlds = root["worlds"].list.filter { $0["levels"].count > 0 }
        try reader.addLevels(of: worlds.isEmpty ? [root] : worlds)
        if worlds.count > 1 { reader.scene.worlds = worlds.map { $0["identifier"].text ?? "" } }
        return reader.scene
    }

    private init(files: ImportFiles) { self.files = files }

    private mutating func addDefinitions(_ definitions: JSONValue) {
        for tileset in definitions["tilesets"].list {
            guard let number = tileset["uid"].int else { continue }
            var set = MapScene.Tileset()
            set.name = tileset["identifier"].text ?? ""
            // The icons that come with LDtk are no file that anybody could bring along.
            set.picture = tileset["relPath"].text.map { MapScene.Picture(path: $0) }
            set.tileSize = SIMD2(repeating: min(max(tileset["tileGridSize"].length, 1), 8192))
            (set.margin, set.spacing) = (max(tileset["padding"].length, 0), max(tileset["spacing"].length, 0))
            if tileset["__cWid"].length > 0 { set.columns = tileset["__cWid"].length }
            for tag in tileset["enumTags"].list where MapWord(tag["enumValueId"].text ?? "") != .none { set.solid.formUnion(tag["tileIds"].list.compactMap(\.int)) }
            for note in tileset["customData"].list { if let text = note["data"].text, text.count < 40, MapWord(note: "", value: text) != nil, let tile = note["tileId"].int { set.solid.insert(tile) } }
            set.anchor = SIMD2(0.5, 1)
            sets[number] = scene.tilesets.count
            scene.tilesets.append(set)
        }
        for layer in definitions["layers"].list { if let number = layer["uid"].int { layers[number] = layer } }
        for entity in definitions["entities"].list { if let number = entity["uid"].int { entities[number] = entity } }
    }

    // MARK: Levels

    private mutating func addLevels(of worlds: [JSONValue]) throws {
        // Levels may be in files of their own. What the main file knows about them is where they are.
        var found: [(world: Int, level: JSONValue, layers: JSONValue)] = []
        for (world, content) in worlds.enumerated() {
            for level in content["levels"].list {
                try Task.checkCancellation()
                if level["layerInstances"].exists {
                    found.append((world, level, level["layerInstances"]))
                } else if let path = level["externalRelPath"].text {
                    if let file = files.data(path).flatMap({ JSONValue($0) }) { found.append((world, level, file["layerInstances"])) } else { scene.noteMissing(path) }
                }
            }
        }
        scene.cell = mostUsedCell(in: found.map(\.layers))
        let floors = found.map(\.level["worldDepth"].length)
        var edge = 0
        for (world, content) in worlds.enumerated() {
            let own = found.indices.filter { found[$0].world == world }, sizes = own.map { SIMD2(max(found[$0].level["pxWid"].length, 1), max(found[$0].level["pxHei"].length, 1)) }
            var places = Self.places(of: own.map { found[$0].level }, sizes, layout: content["worldLayout"].text ?? "", gap: scene.cell * 2)
            // Worlds know nothing about each other, so they go side by side.
            if worlds.count > 1, let left = places.map(\.x).min() {
                places = places.map { SIMD2($0.x - left + edge, $0.y) }
                edge = zip(places, sizes).map { $0.x + $1.x }.max()! + scene.cell * 4
            }
            let hasFloors = Self.overlaps(places, sizes, floors: own.map { floors[$0] })
            for (index, number) in own.enumerated() {
                var map = MapScene.Map(name: found[number].level["identifier"].text ?? "", place: places[index], floor: hasFloors ? floors[number] : 0, world: world, size: sizes[index], isCut: true)
                for layer in found[number].layers.list.reversed() { try add(layer, to: &map) }
                scene.add(map)
            }
        }
    }

    private static func places(of levels: [JSONValue], _ sizes: [SIMD2<Int>], layout: String, gap: Int) -> [SIMD2<Int>] {
        guard layout.hasPrefix("Linear") else { return levels.map { SIMD2($0["worldX"].length, $0["worldY"].length) } }
        // Those in a row have no place of their own.
        var next = SIMD2(0, 0)
        return sizes.map { size in
            let place = next
            if layout == "LinearVertical" { next.y += size.y + gap } else { next.x += size.x + gap }
            return place
        }
    }

    /// Whether a level lies above another one, such as the upper floor of a house. Otherwise all of them can stay on the ground.
    private static func overlaps(_ places: [SIMD2<Int>], _ sizes: [SIMD2<Int>], floors: [Int]) -> Bool {
        guard Set(floors).count > 1 else { return false }
        guard places.count < 2000 else { return true }
        return places.indices.contains { a in
            places.indices.contains { b in floors[a] < floors[b] && all(places[a] .< places[b] &+ sizes[b]) && all(places[b] .< places[a] &+ sizes[a]) }
        }
    }

    /// Layers may have grids of different sizes. The one with the most tiles sets the size of everything.
    private func mostUsedCell(in levels: [JSONValue]) -> Int {
        var tiles: [Int: Int] = [:], numbers: [Int: Int] = [:]
        for layer in levels.flatMap(\.list) {
            let grid = Self.grid(of: layer), count = layer["gridTiles"].count + layer["autoLayerTiles"].count
            if count > 0 { tiles[cell(of: layer), default: 0] += count } else { numbers[grid, default: 0] += max(layer["intGridCsv"].count, 1) }
        }
        return min((tiles.isEmpty ? numbers : tiles).max { ($0.value, $0.key) < ($1.value, $1.key) }?.key ?? 16, 1024)
    }

    // MARK: Layers

    private func set(of layer: JSONValue) -> Int? { layer["__tilesetDefUid"].int.flatMap { sets[$0] } }

    private static func grid(of layer: JSONValue) -> Int { min(max(layer["__gridSize"].length, 1), 1024) }

    /// Tiles may be larger or smaller than the cells of their layer. These cells fit both.
    private func cell(of layer: JSONValue) -> Int {
        func divisor(_ a: Int, _ b: Int) -> Int { b == 0 ? a : divisor(b, a % b) }
        let grid = Self.grid(of: layer)
        return set(of: layer).map { divisor(grid, scene.tilesets[$0].tileSize.x) } ?? grid
    }

    private mutating func add(_ layer: JSONValue, to map: inout MapScene.Map) throws {
        try Task.checkCancellation()
        let definition = layer["layerDefUid"].int.flatMap { layers[$0] }, tiles = layer["gridTiles"].list + layer["autoLayerTiles"].list
        let name = layer["__identifier"].text ?? "", way = SIMD2(layer["__pxTotalOffsetX"].length, layer["__pxTotalOffsetY"].length)
        // Where there are numbers, they know best where the walls are.
        let hasNumbers = layer["intGridCsv"].count > 0
        var result = MapScene.Layer(name: name, isVisible: layer["visible"].exists ? layer["visible"].isTrue : true, word: hasNumbers ? .none : MapWord(name), cell: cell(of: layer))
        result.isPicture = layer["autoLayerTiles"].count > 0
        let opacity = min(max(layer["__opacity"].number ?? 1, 0), 1)
        if opacity < 0.02 { result.isVisible = false }
        addNumbers(of: layer, definition, shows: tiles.isEmpty, way, to: &map)
        if let set = set(of: layer), !tiles.isEmpty {
            // A tile that is larger or smaller than its cell says itself which part of both is at the same place.
            let grid = Self.grid(of: layer), rest = Double(grid - scene.tilesets[set].tileSize.x)
            let shift = way &+ SIMD2(Int(rest * (definition?["tilePivotX"].share ?? 0)), Int(rest * (definition?["tilePivotY"].share ?? 0)))
            result.spots.reserveCapacity(tiles.count)
            for tile in tiles {
                guard let number = tile["t"].int else { continue }
                let corner = SIMD2(tile["px"][0].length, tile["px"][1].length) &+ shift, alpha = (tile["a"].number ?? 1) * (opacity < 0.02 ? 1 : opacity)
                let look = MapScene.Tile(set: set, number: number, turn: [0, 4, 6, 2][tile["f"].length & 3], pose: .lying, tint: RGBA(shown: SIMD4(1, 1, 1, Float(alpha))))
                result.spots.append(MapScene.Spot(place: Self.place(corner, cell: result.cell), tile: scene.number(of: look)))
            }
        }
        for entity in layer["entityInstances"].list { add(entity, way, opacity: opacity < 0.02 ? 1 : opacity, to: &result, &map) }
        // Entities stand on what is there, so they need the same cells.
        if tiles.isEmpty { result.cell = scene.cell }
        try scene.reserve(result.spots.count)
        if !result.spots.isEmpty { map.layers.append(result) }
    }

    /// The cell that begins closest to a pixel.
    private static func place(_ corner: SIMD2<Int>, cell: Int) -> SIMD2<Int32> {
        func nearest(_ value: Int) -> Int32 { Int32((Double(value) / Double(cell)).rounded(.toNearestOrAwayFromZero)) }
        return SIMD2(nearest(corner.x), nearest(corner.y))
    }

    // MARK: Numbers

    /// What people can walk through or climb, even on a layer for collisions.
    private static let passable: Set = [
        "ladder", "ladders", "stairs", "stair", "ramp", "slope", "water", "rope", "vine", "vines", "bridge", "door", "doors", "path", "floor", "grass", "platform", "platforms", "trigger", "empty", "none", "air", "open"
    ]

    /// Numbers say what is where. They only get tiles of their own when the layer has no others.
    private mutating func addNumbers(of layer: JSONValue, _ definition: JSONValue?, shows: Bool, _ way: SIMD2<Int>, to map: inout MapScene.Map) {
        let numbers = layer["intGridCsv"], grid = Self.grid(of: layer), width = layer["__cWid"].length, name = layer["__identifier"].text ?? ""
        guard numbers.count > 0, width > 0 else { return }
        let values = definition?["intGridValues"].list ?? [], groups = definition?["intGridValuesGroups"].list ?? [], isWall = MapWord(name) != .none
        var solid: [Int: Bool] = [:]
        for value in values {
            guard let number = value["value"].int else { continue }
            let group = groups.first { $0["uid"].int == value["groupUid"].int }, names = [value["identifier"].text, group?["identifier"].text].compactMap(\.self)
            let isPassable = names.contains { !Self.passable.isDisjoint(with: $0.lowercased().split { !$0.isLetter }.map(String.init)) }
            solid[number] = names.contains { MapWord($0) != .none } || isWall && !isPassable
        }
        var result = MapScene.Layer(name: name, isVisible: layer["visible"].exists ? layer["visible"].isTrue : true, kind: .numbers, cell: grid), isOnlySolid = true
        for (index, value) in numbers.list.enumerated() {
            guard let number = value.int, number != 0 else { continue }
            let corner = SIMD2(index % width * grid, index / width * grid) &+ way
            if solid[number] ?? isWall {
                let low = SIMD2(Double(corner.x), Double(corner.y)) / Double(scene.cell), side = Double(grid) / Double(scene.cell)
                if side == 1, low == low.rounded(.down) { map.cover.add(SIMD2<Int>(low)) } else { map.cover.add([low, low + SIMD2(side, 0), low + side, low + SIMD2(0, side)]) }
            } else {
                isOnlySolid = false
            }
            if shows, let tile = tile(for: number, of: layer["layerDefUid"].int ?? 0, named: name, values, grid) { result.spots.append(MapScene.Spot(place: Self.place(corner, cell: grid), tile: tile)) }
        }
        if isOnlySolid { result.word = .collision }
        if !result.spots.isEmpty { map.layers.append(result) }
    }

    /// The tile that has the color of a number.
    private mutating func tile(for number: Int, of layer: Int, named name: String, _ values: [JSONValue], _ grid: Int) -> Int32? {
        if colors[layer] == nil {
            // One more for numbers that have no color.
            let shades = values.prefix(1024).map { $0["color"].text.flatMap(RGBA.init(hex:)) ?? .gray } + [.gray], columns = min(shades.count, 8), side = min(grid, 64)
            var set = MapScene.Tileset(name: name, tileSize: SIMD2(side, side), columns: columns)
            let size = PixelSize(width: columns * side, height: (shades.count + columns - 1) / columns * side)
            set.picture = MapScene.Picture(image: PixelImage(width: size.width, height: size.height, pixels: (0..<size.width * size.height).map { place in
                let shade = place / size.width / side * columns + place % size.width / side
                return shade < shades.count ? shades[shade] : .clear
            }))
            var places: [Int: Int] = [:]
            for (place, value) in values.prefix(1024).enumerated() { if let number = value["value"].int { places[number] = place } }
            colors[layer] = (scene.tilesets.count, places)
            scene.tilesets.append(set)
        }
        return colors[layer].map { scene.number(of: MapScene.Tile(set: $0.set, number: $0.places[number] ?? min(values.count, 1024), pose: .lying)) }
    }

    // MARK: Entities

    /// Those with a tile become pictures that stand there. Nobody walks through one that says so.
    private mutating func add(_ entity: JSONValue, _ way: SIMD2<Int>, opacity: Double, to layer: inout MapScene.Layer, _ map: inout MapScene.Map) {
        let side = Double(scene.cell), pivot = SIMD2(entity["__pivot"][0].share, entity["__pivot"][1].share)
        let place = SIMD2(Double(entity["px"][0].length + way.x), Double(entity["px"][1].length + way.y)), size = SIMD2(Double(max(entity["width"].length, 0)), Double(max(entity["height"].length, 0)))
        let low = place - pivot * size, names = [entity["__identifier"].text].compactMap(\.self) + entity["__tags"].list.compactMap(\.text)
        // Lists and fields that are empty say nothing.
        let notes = entity["fieldInstances"].list.compactMap { field in
            (field["__value"].text ?? field["__value"].number.map { $0 == 0 ? "false" : "true" }).flatMap { MapWord(note: field["__identifier"].text ?? "", value: $0) }
        }
        if notes.first.map({ $0 != .none }) ?? (layer.word != .none || names.contains { MapWord($0) != .none }), size.x > 0, size.y > 0 {
            map.shapes.append([low, low + SIMD2(size.x, 0), low + size, low + SIMD2(0, size.y)].map { $0 / side })
        }
        let part = entity["__tile"], area = PixelRect(x: part["x"].length, y: part["y"].length, width: part["w"].length, height: part["h"].length)
        guard let set = part["tilesetUid"].int.flatMap({ sets[$0] }), let picture = scene.tilesets[set].picture, area.width > 0, area.height > 0 else { return }
        let known = scene.tilesets[set].pieces.first { $0.value.area == area }?.key, number = known ?? 1 << 24 + scene.tilesets[set].pieces.count
        if known == nil { scene.tilesets[set].pieces[number] = MapScene.Piece(picture: picture, area: area) }

        let own = SIMD2(Double(area.width), Double(area.height)), ratio = size / own
        let scale = switch entity["defUid"].int.flatMap({ entities[$0]?["tileRenderMode"].text }) {
        case "Cover": ratio.max()
        case "FitInside", "Stretch": ratio.min()
        default: 1.0
        }
        let shown = own * (scale > 0 ? scale : 1), foot = place + (1 - pivot) * shown, middle = foot.x - shown.x / 2
        let tile = MapScene.Tile(set: set, number: number, pose: .standing, tint: RGBA(shown: SIMD4(1, 1, 1, Float(opacity))), size: SIMD2<Int>(shown.rounded(.toNearestOrAwayFromZero)))
        // It takes up whole cells, and stands in their middle.
        let start = SIMD2((middle / side - (shown.x / side).rounded(.up) / 2).rounded(.toNearestOrAwayFromZero), (foot.y / side - 1.001).rounded(.up))
        guard simd_reduce_max(simd_abs(start)) < 1e6 else { return }
        layer.spots.append(MapScene.Spot(place: SIMD2<Int32>(start), tile: scene.number(of: tile)))
    }
}

private nonisolated extension JSONValue {
    /// In pixels or cells, and never so large that counting with it could fail. 0 when there is none.
    var length: Int { min(max(int ?? number.flatMap { abs($0) < 1e9 ? Int($0) : nil } ?? 0, -1 << 24), 1 << 24) }
    /// From 0 to 1.
    var share: Double { number.map { $0 > 0 ? min($0, 1) : 0 } ?? 0 }
}

private nonisolated extension RGBA {
    static let gray = RGBA(r: 150, g: 150, b: 156, a: 255)
}
