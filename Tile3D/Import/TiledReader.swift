import Foundation
import simd

/// Reads maps from Tiled, as XML or JSON, with everything that lies in files of its own.
nonisolated struct TiledReader {
    private let files: ImportFiles
    private var scene = MapScene()
    private var map = MapScene.Map()
    /// The number that the first tile of each tileset has on the map, in order.
    private var starts: [(number: UInt32, set: Int)] = []
    /// What the numbers on the map stand for, or -1 for nothing.
    private var known: [UInt32: Int32] = [:]
    /// Tilesets by the path of their file, because templates bring their own.
    private var loaded: [String: Int] = [:]
    private var templates: [String: (node: TiledNode, start: UInt32, set: Int?)?] = [:]
    /// Where the place of an object is on its tile, for tilesets that say so. The usual one is the lower left corner.
    private var anchors: [Int: SIMD2<Double>] = [:]
    /// Cells of the map that may still be read.
    private var budget = 1 << 24

    static func read(_ data: Data, files: ImportFiles) throws -> MapScene {
        guard let root = TiledNode(data), let width = root.int("tilewidth"), let height = root.int("tileheight") else { throw ImportError.unreadable }
        guard root.values["orientation"] ?? "orthogonal" == "orthogonal" else { throw ImportError.tiltedMap }
        guard (1...1024).contains(width), (1...1024).contains(height) else { throw ImportError.unreadable }
        guard width == height else { throw ImportError.stretchedMap }
        var reader = TiledReader(files: files)
        reader.scene.cell = width
        for node in root.all("tileset") { reader.addTileset(node, start: UInt32(clamping: node.int("firstgid") ?? 1)) }
        reader.starts.sort { $0.number < $1.number }
        try reader.addLayers(of: root, in: nil, Setting())
        if !root.isTrue("infinite", usually: false), let columns = root.int("width"), let rows = root.int("height"), (1...4096).contains(columns), (1...4096).contains(rows) {
            reader.map.size = SIMD2(columns, rows) &* width
        }
        reader.scene.add(reader.map)
        return reader.scene
    }

    private init(files: ImportFiles) { self.files = files }

    private var cell: Double { Double(scene.cell) }

    // MARK: Tilesets

    /// A path in another file, seen from the map.
    private static func path(_ path: String, from other: String) -> String {
        guard !path.hasPrefix("/"), !path.contains(":") else { return path }
        var folders = other.split(whereSeparator: { "/\\".contains($0) }).dropLast().map(String.init)
        for part in path.split(whereSeparator: { "/\\".contains($0) }) {
            if part == "..", let last = folders.last, last != ".." { folders.removeLast() } else if part != "." { folders.append(String(part)) }
        }
        return folders.joined(separator: "/")
    }

    private mutating func addTileset(_ node: TiledNode, start: UInt32) { starts.append((start, tileset(node))) }

    /// The position of a tileset, which may be in a file of its own.
    private mutating func tileset(_ node: TiledNode) -> Int {
        let source = node.values["source"]
        if let source, let known = loaded[source] { return known }
        let position = scene.tilesets.count
        scene.tilesets.append(MapScene.Tileset())
        if let source { loaded[source] = position }
        let content = source == nil ? node : files.data(source!).flatMap { TiledNode($0) }
        if let content {
            scene.tilesets[position] = tileset(from: content, at: source ?? "")
            anchors[position] = Self.anchors[content.values["objectalignment"] ?? ""]
        } else {
            // Without its file, nobody knows what its tiles look like.
            scene.tilesets[position].picture = MapScene.Picture(path: source ?? "")
        }
        return position
    }

    private static let anchors: [String: SIMD2<Double>] = [
        "topleft": SIMD2(0, 0), "top": SIMD2(0.5, 0), "topright": SIMD2(1, 0), "left": SIMD2(0, 0.5), "center": SIMD2(0.5, 0.5), "right": SIMD2(1, 0.5), "bottom": SIMD2(0.5, 1), "bottomright": SIMD2(1, 1)
    ]

    private func tileset(from node: TiledNode, at path: String) -> MapScene.Tileset {
        var set = MapScene.Tileset()
        set.name = node.values["name"] ?? (ImportFiles.name(of: path) as NSString).deletingPathExtension
        func length(_ name: String, _ usual: Int) -> Int { min(max(node.int(name) ?? usual, usual == 0 ? 0 : 1), 8192) }
        set.tileSize = SIMD2(length("tilewidth", scene.cell), length("tileheight", scene.cell))
        (set.margin, set.spacing, set.unit) = (length("margin", 0), length("spacing", 0), scene.cell)
        if let columns = node.int("columns"), columns > 0 { set.columns = columns }
        set.fillsCells = node.values["tilerendersize"] == "grid"
        set.picture = node["image"].flatMap { Self.picture($0, at: path) }
        for tile in node.all("tile") {
            guard let number = tile.int("id"), number >= 0 else { continue }
            if let picture = tile["image"].flatMap({ Self.picture($0, at: path) }) {
                let area = PixelRect(x: tile.int("x") ?? 0, y: tile.int("y") ?? 0, width: tile.int("width") ?? 0, height: tile.int("height") ?? 0)
                set.pieces[number] = MapScene.Piece(picture: picture, area: area.isEmpty ? nil : area)
            }
            if word(of: tile) != .none { set.solid.insert(number) }
            let shapes = tile["objectgroup"].map { $0.all("object").compactMap(Self.shape) } ?? []
            if !shapes.isEmpty { set.shapes[number] = shapes }
            let frames = tile["animation"]?.all("frame").compactMap { frame in frame.int("tileid").map { MapScene.Frame(number: $0, milliseconds: frame.int("duration") ?? 0) } } ?? []
            if frames.count > 1 { set.motions[number] = frames }
        }
        return set
    }

    private static func picture(_ node: TiledNode, at path: String) -> MapScene.Picture? {
        var picture = MapScene.Picture(clearColor: node.color("trans"))
        if let source = node.values["source"] {
            picture.path = self.path(source, from: path)
        } else if let data = node["data"], data.values["encoding"] == "base64" {
            picture.data = Data(base64Encoded: Data(data.text), options: .ignoreUnknownCharacters)
        } else {
            return nil
        }
        return picture
    }

    // MARK: Words

    /// What the name, the class and the notes of something say about whether somebody can walk there. Notes know it best.
    private func word(of node: TiledNode) -> MapWord {
        let notes = node["properties"]?.all("property") ?? []
        for note in notes {
            // A note with several parts has no value of its own.
            let value = note.values["value"] ?? (note.children.isEmpty ? String(decoding: note.text, as: UTF8.self) : "true")
            if let word = MapWord(note: note.values["name"] ?? "", value: value) { return word }
        }
        return [node.values["class"], node.values["type"], node.values["name"]].lazy.compactMap { $0.map(MapWord.init) }.first { $0 != .none } ?? .none
    }

    // MARK: Layers

    /// What a folder does to everything in it.
    private struct Setting {
        var way = SIMD2<Double>.zero
        var isVisible = true
        var tint = SIMD4<Double>(1, 1, 1, 1)
        var word = MapWord.none
        var depth = 0
    }

    private func setting(of node: TiledNode, in outer: Setting) -> Setting {
        var result = outer
        result.way += SIMD2(node.number("offsetx") ?? 0, node.number("offsety") ?? 0)
        result.isVisible = outer.isVisible && node.isTrue("visible", usually: true)
        if let color = node.color("tintcolor") { result.tint *= SIMD4(Double(color.r), Double(color.g), Double(color.b), Double(color.a)) / 255 }
        let opacity = min(max(node.number("opacity") ?? 1, 0), 1)
        // Something that cannot be seen at all is hidden, and comes back as a whole.
        if opacity < 0.02 { result.isVisible = false } else { result.tint.w *= opacity }
        let word = word(of: node)
        if word != .none { result.word = word }
        result.depth += 1
        return result
    }

    private static func color(_ tint: SIMD4<Double>) -> RGBA { RGBA(shown: SIMD4<Float>(tint)) }

    private mutating func addLayers(of node: TiledNode, in folder: Int?, _ outer: Setting) throws {
        for child in node.children {
            try Task.checkCancellation()
            guard ["layer", "group", "objectgroup", "imagelayer"].contains(child.name) else { continue }
            let setting = setting(of: child, in: outer), name = child.values["name"] ?? ""
            if child.name == "group" {
                guard setting.depth < 32 else { continue }
                map.folders.append(MapScene.Folder(name: name, parent: folder, isVisible: setting.isVisible))
                try addLayers(of: child, in: map.folders.count - 1, setting)
                continue
            }
            var layer = MapScene.Layer(name: name, isVisible: setting.isVisible, folder: folder, word: setting.word, cell: scene.cell)
            switch child.name {
            case "layer": try addTiles(of: child, to: &layer, setting)
            case "objectgroup": addObjects(of: child, to: &layer, setting)
            default: addPicture(of: child, to: &layer, setting)
            }
            try scene.reserve(layer.spots.count)
            if !layer.spots.isEmpty { map.layers.append(layer) }
        }
    }

    /// Where the first cell of a layer is after it has been moved.
    private func start(_ setting: Setting, tile: Int32 = 0) -> MapScene.Spot {
        let reach = SIMD2(repeating: 1e6)
        return MapScene.Spot(corner: SIMD2<Int>(simd_clamp(setting.way, -reach, reach).rounded(.toNearestOrAwayFromZero)), cell: scene.cell, tile: tile)
    }

    /// A picture that somebody has painted as a whole is cut into cells. What only passes by in the distance, such as a sky, is no ground.
    private mutating func addPicture(of node: TiledNode, to layer: inout MapScene.Layer, _ setting: Setting) {
        guard let picture = node["image"].flatMap({ Self.picture($0, at: "") }) else { return }
        let isFar = node.isTrue("repeatx", usually: false) || node.isTrue("repeaty", usually: false) || node.number("parallaxx") ?? 1 != 1 || node.number("parallaxy") ?? 1 != 1
        if isFar { layer.isVisible = false }
        let name = (ImportFiles.name(of: picture.path) as NSString).deletingPathExtension
        scene.tilesets.append(MapScene.Tileset(name: name, tileSize: SIMD2(repeating: scene.cell), unit: scene.cell, pieces: [0: MapScene.Piece(picture: picture)], anchor: .zero))
        layer.spots = [start(setting, tile: scene.number(of: MapScene.Tile(set: scene.tilesets.count - 1, number: 0, pose: .lying, tint: Self.color(setting.tint))))]
    }

    private mutating func addTiles(of node: TiledNode, to layer: inout MapScene.Layer, _ setting: Setting) throws {
        guard let data = node["data"] else { return }
        let first = start(setting), tint = Self.color(setting.tint)
        known = [:]
        for piece in data.all("chunk").isEmpty ? [data] : data.all("chunk") {
            let isChunk = piece.name == "chunk", width = (isChunk ? piece : node).int("width") ?? 0, height = (isChunk ? piece : node).int("height") ?? 0
            guard width > 0, height > 0, width < 1 << 24, height < 1 << 24 else { continue }
            budget -= width * height
            guard budget >= 0 else { throw ImportError.largeMap }
            let start = SIMD2(Int32(piece.int("x") ?? 0), Int32(piece.int("y") ?? 0)) &+ first.place
            let numbers = try piece.tiles(width * height, encoding: data.values["encoding"], compression: data.values["compression"])
            for (index, number) in numbers.prefix(width * height).enumerated() where number != 0 {
                let tile = tile(for: number, tint: tint)
                if tile >= 0 { layer.spots.append(MapScene.Spot(place: start &+ SIMD2(Int32(index % width), Int32(index / width)), shift: first.shift, tile: tile)) }
            }
            if layer.spots.count > MapScene.mostTiles { throw ImportError.largeMap }
        }
    }

    /// Numbers have the ways that a tile is flipped in their highest bits. It is mirrored along its diagonal first, and then in both directions.
    private static let turns = [0, 6, 4, 2, 7, 3, 1, 5]

    private mutating func tile(for number: UInt32, tint: RGBA) -> Int32 {
        if let tile = known[number] { return tile }
        var result: Int32 = -1
        if let (set, id) = place(of: number) { result = scene.number(of: MapScene.Tile(set: set, number: id, turn: Self.turns[Int(number >> 30) | Int(number >> 27 & 4)], tint: tint)) }
        known[number] = result
        return result
    }

    private func place(of number: UInt32) -> (set: Int, id: Int)? {
        let plain = number & 0x0FFF_FFFF
        return starts.last { $0.number <= plain }.map { ($0.set, Int(plain - $0.number)) }
    }

    // MARK: Objects

    /// Tiles among the objects become pictures that stand there, and shapes tell where nobody can walk.
    private mutating func addObjects(of node: TiledNode, to layer: inout MapScene.Layer, _ setting: Setting) {
        for object in node.all("object") {
            var object = object, stamp: (set: Int, id: Int)?, number = object.tile
            if number != 0 { stamp = place(of: number) }
            if let path = object.values["template"], let template = template(at: path) {
                object.values.merge(template.node.values) { own, _ in own }
                if object["properties"] == nil, let notes = template.node["properties"] { object.children.append(notes) }
                if object.children.allSatisfy({ $0.name == "properties" }) { object.children += template.node.children.filter { $0.name != "properties" } }
                if number == 0, let set = template.set, template.node.tile != 0 {
                    number = template.node.tile
                    stamp = (set, Int(number & 0x0FFF_FFFF) - Int(template.start))
                }
            }
            guard object.isTrue("visible", usually: true) else { continue }
            let word = word(of: object), isSolid = word != .none || setting.word != .none
            if let stamp, stamp.id >= 0 {
                add(stamp, number, object, to: &layer, setting, isSolid: isSolid)
            } else if number == 0, isSolid, let shape = Self.shape(object) {
                map.shapes.append(shape.map { ($0 + setting.way) / cell })
            }
        }
    }

    private mutating func add(_ stamp: (set: Int, id: Int), _ number: UInt32, _ object: TiledNode, to layer: inout MapScene.Layer, _ setting: Setting, isSolid: Bool) {
        let usual = scene.tilesets[stamp.set].tileSize, size = SIMD2(object.number("width") ?? Double(usual.x), object.number("height") ?? Double(usual.y))
        guard size.x > 0, size.y > 0 else { return }
        let anchor = (anchors[stamp.set] ?? SIMD2(0, 1)) * size, angle = object.number("rotation") ?? 0
        let corners = Self.turned([SIMD2(0, 0), SIMD2(size.x, 0), size, SIMD2(0, size.y)].map { $0 - anchor }, by: angle)
        let left = (object.number("x") ?? 0) + corners.map(\.x).min()! + setting.way.x, foot = (object.number("y") ?? 0) + corners.map(\.y).max()! + setting.way.y
        // It stands where its lower side was, which is the middle of a cell in here. Right between two cells, it belongs to the upper one.
        let place = SIMD2((left / cell).rounded(.toNearestOrAwayFromZero), (foot / cell - 1.001).rounded(.up))
        guard simd_reduce_max(simd_abs(place)) < 1e6 else { return }
        let turn = Self.turns[Int(number >> 30) | Int(number >> 27 & 4)], quarters = Int((angle / 90).rounded(.toNearestOrAwayFromZero).truncatingRemainder(dividingBy: 4)) + 4
        var tint = setting.tint
        tint.w *= min(max(object.number("opacity") ?? 1, 0.02), 1)
        let tile = MapScene.Tile(
            set: stamp.set, number: stamp.id, turn: turn & 4 | (turn + quarters) & 3, pose: .standing, tint: Self.color(tint), size: SIMD2<Int>(size.rounded(.toNearestOrAwayFromZero)))
        layer.spots.append(MapScene.Spot(place: SIMD2<Int32>(place), tile: scene.number(of: tile), isSolid: isSolid))
    }

    /// Objects may take what they do not say themselves from a file.
    private mutating func template(at path: String) -> (node: TiledNode, start: UInt32, set: Int?)? {
        if let known = templates[path] { return known }
        var result: (node: TiledNode, start: UInt32, set: Int?)?
        if let root = files.data(path).flatMap(TiledNode.init), let object = root["object"] {
            result = (object, 1, nil)
            if var tileset = root["tileset"] {
                result?.start = UInt32(clamping: tileset.int("firstgid") ?? 1)
                tileset.values["source"] = tileset.values["source"].map { Self.path($0, from: path) }
                result?.set = self.tileset(tileset)
            }
        }
        templates[path] = result
        return result
    }

    /// The corners of an object, or nil when it takes up no room.
    private static func shape(_ object: TiledNode) -> [SIMD2<Double>]? {
        guard object["point"] == nil, object["polyline"] == nil, object["text"] == nil else { return nil }
        let place = SIMD2(object.number("x") ?? 0, object.number("y") ?? 0), size = SIMD2(object.number("width") ?? 0, object.number("height") ?? 0)
        var corners = [SIMD2(0, 0), SIMD2(size.x, 0), size, SIMD2(0, size.y)]
        if let points = object["polygon"]?.values["points"] {
            corners = points.split(separator: " ").prefix(4096).compactMap { point in
                let parts = point.split(separator: ",").compactMap { Double($0) }
                return parts.count == 2 && parts.allSatisfy { abs($0) < 1e9 } ? SIMD2(parts[0], parts[1]) : nil
            }
        } else if size.x <= 0 || size.y <= 0 {
            return nil
        } else if object["ellipse"] != nil {
            corners = (0..<24).map { (SIMD2(cos(Double($0) * .pi / 12), sin(Double($0) * .pi / 12)) + 1) / 2 * size }
        }
        return corners.count < 3 ? nil : turned(corners, by: object.number("rotation") ?? 0).map { $0 + place }
    }

    /// Clockwise, in degrees.
    private static func turned(_ points: [SIMD2<Double>], by angle: Double) -> [SIMD2<Double>] {
        guard angle != 0 else { return points }
        let (sine, cosine) = (sin(angle * .pi / 180), cos(angle * .pi / 180))
        return points.map { SIMD2($0.x * cosine - $0.y * sine, $0.x * sine + $0.y * cosine) }
    }
}
