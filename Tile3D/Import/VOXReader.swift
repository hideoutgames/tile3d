import Foundation
import simd

/// Reads the files of voxel editors. A voxel becomes a pixel: flat sides turn into whole tiles, and the colors of their voxels
/// into the pixels of a sheet. In these files z is up, and the front looks along negative y.
nonisolated struct VOXReader {
    /// A part of the scene in the file. Groups and shapes hang from places.
    private enum Node {
        case place(child: Int, name: String, isHidden: Bool, layer: Int, matrix: simd_float4x4)
        case group([Int])
        case shape(Int)
    }

    private var models: [VoxelModel] = []
    private var nodes: [Int: Node] = [:]
    private var hiddenLayers: Set<Int> = []
    private var colors = VOXReader.standardColors
    /// How strongly a color shines.
    private var lights: [Int: UInt8] = [:]
    private var size = SIMD3<Int>(0, 0, 0)
    /// The volume of all models together.
    private var space = 0

    static func read(_ data: Data) throws -> ImportScene {
        var reader = VOXReader(), bytes = ByteReader(data)
        guard data.starts(with: Data("VOX ".utf8)) else { throw ImportError.unreadable }
        bytes.position = 8
        try reader.readChunks(&bytes)
        return try reader.scene()
    }

    // MARK: File

    private mutating func readChunks(_ bytes: inout ByteReader) throws {
        while !bytes.isAtEnd {
            let name = String(decoding: try bytes.bytes(4), as: UTF8.self), length = Int(try bytes.next(UInt32.self))
            _ = try bytes.next(UInt32.self)
            // Everything lies inside of one chunk, whose own content is empty.
            var content = ByteReader(try bytes.bytes(length))
            switch name {
            case "SIZE": size = SIMD3(Int(try content.next(UInt32.self)), Int(try content.next(UInt32.self)), Int(try content.next(UInt32.self)))
            case "XYZI":
                guard all(size .> 0), all(size .<= 256) else { throw ImportError.unreadable }
                space += size.x * size.y * size.z
                guard space < 1 << 28 else { throw ImportError.tooLarge }
                var model = VoxelModel(size: size)
                for _ in 0..<Int(try content.next(UInt32.self)) {
                    let place = SIMD3(Int(try content.next(UInt8.self)), Int(try content.next(UInt8.self)), Int(try content.next(UInt8.self)))
                    model.set(try content.next(UInt8.self), at: place)
                }
                models.append(model)
            case "RGBA":
                // The first color of the list belongs to number 1.
                for index in 1...255 {
                    let channels = [UInt8](try content.bytes(4))
                    colors[index] = RGBA(r: channels[0], g: channels[1], b: channels[2], a: colors[index].a)
                }
            case "MATL":
                let index = Int(try content.next(Int32.self)) & 255
                readMaterial(index, try Self.dictionary(&content))
            case "nTRN":
                let index = Int(try content.next(Int32.self)), notes = try Self.dictionary(&content), child = Int(try content.next(Int32.self))
                _ = try content.next(Int32.self)
                let layer = Int(try content.next(Int32.self))
                _ = try content.next(Int32.self)
                let frame = try Self.dictionary(&content)
                nodes[index] = .place(child: child, name: notes["_name"] ?? "", isHidden: notes["_hidden"] == "1", layer: layer, matrix: Self.matrix(frame))
            case "nGRP":
                let index = Int(try content.next(Int32.self))
                _ = try Self.dictionary(&content)
                let count = Int(try content.next(Int32.self))
                guard count >= 0, count < 1 << 20 else { throw ImportError.unreadable }
                nodes[index] = .group(try (0..<count).map { _ in Int(try content.next(Int32.self)) })
            case "nSHP":
                let index = Int(try content.next(Int32.self))
                _ = try Self.dictionary(&content)
                if try content.next(Int32.self) > 0 { nodes[index] = .shape(Int(try content.next(Int32.self))) }
            case "LAYR":
                let index = Int(try content.next(Int32.self))
                if try Self.dictionary(&content)["_hidden"] == "1" { hiddenLayers.insert(index) }
            default: break
            }
        }
    }

    private static func dictionary(_ bytes: inout ByteReader) throws -> [String: String] {
        func text() throws -> String {
            let length = Int(try bytes.next(Int32.self))
            return String(decoding: try bytes.bytes(length), as: UTF8.self)
        }
        var result: [String: String] = [:]
        for _ in 0..<max(Int(try bytes.next(Int32.self)), 0) {
            let key = try text()
            result[key] = try text()
        }
        return result
    }

    private mutating func readMaterial(_ index: Int, _ notes: [String: String]) {
        func number(_ name: String) -> Float { notes[name].flatMap(Float.init).map { $0.isFinite ? min(max($0, 0), 1) : 0 } ?? 0 }
        switch notes["_type"] {
        case "_emit": lights[index] = UInt8(max(number("_emit"), 0.3) * 255)
        case "_glass", "_blend": colors[index].a = UInt8((1 - min(max(number("_trans"), number("_alpha"), 0.35), 0.8)) * 255)
        default: break
        }
    }

    /// A turn is packed into one number: where the first two rows have their one, and the signs of all three.
    private static func matrix(_ notes: [String: String]) -> simd_float4x4 {
        var result = simd_float4x4.identity
        if let bits = notes["_r"].flatMap(Int.init), case let (first, second) = (bits & 3, bits >> 2 & 3), first < 3, second < 3, first != second {
            var rows = [SIMD3<Float>](repeating: .zero, count: 3)
            for (row, column) in [first, second, 3 - first - second].enumerated() { rows[row][column] = bits >> (4 + row) & 1 == 1 ? -1 : 1 }
            for column in 0..<3 { result[column] = SIMD4(rows[0][column], rows[1][column], rows[2][column], 0) }
        }
        if let move = notes["_t"]?.split(separator: " ").compactMap({ Float($0) }), move.count == 3, move.allSatisfy(\.isFinite) { result[3] = SIMD4(move[0], move[1], move[2], 1) }
        return result
    }

    /// The colors of files that do not bring their own: six steps of every channel, and then ramps.
    private static let standardColors: [RGBA] = {
        let steps: [UInt8] = [255, 204, 153, 102, 51, 0], ramp: [UInt8] = [238, 221, 187, 170, 136, 119, 85, 68, 34, 17]
        let cube = steps.flatMap { r in steps.flatMap { g in steps.map { b in RGBA(r: r, g: g, b: b, a: 255) } } }.dropLast()
        let ramps = ramp.map { RGBA(r: $0, a: 255) } + ramp.map { RGBA(g: $0, a: 255) } + ramp.map { RGBA(b: $0, a: 255) } + ramp.map { RGBA(r: $0, g: $0, b: $0, a: 255) }
        return [.clear] + cube + ramps
    }()

    // MARK: Scene

    private func scene() throws -> ImportScene {
        var scene = ImportScene(), painter = VoxelPainter(models, colors: colors, lights: lights), sides: [Int: ImportScene.Part] = [:]
        scene.space = .zUp * simd_float4x4(scale: SIMD3(repeating: 1 / 16))
        func add(_ model: Int, _ name: String, _ matrix: simd_float4x4) throws {
            guard models.indices.contains(model) else { return }
            var part = sides[model] ?? painter.part(of: models[model])
            sides[model] = part
            scene.nodes.append(ImportScene.Node(name: name, place: matrix))
            (part.name, part.node) = (name, scene.nodes.count - 1)
            try scene.add(part)
        }
        var pending = [(node: 0, name: "", matrix: simd_float4x4.identity)], seen = 0
        if nodes.isEmpty { try add(0, "", .identity) }
        while !nodes.isEmpty, let (index, name, matrix) = pending.popLast() {
            seen += 1
            guard seen < 20_000, let node = nodes[index] else { continue }
            switch node {
            case .place(let child, let own, let isHidden, let layer, let move):
                if !isHidden, !hiddenLayers.contains(layer) { pending.append((child, own.isEmpty ? name : own, matrix * move)) }
            case .group(let children): pending += children.reversed().map { ($0, name, matrix) }
            case .shape(let model): try add(model, name, matrix)
            }
        }
        let (picture, light) = painter.pictures()
        scene.pictures = [ImportScene.Picture(name: "", image: picture, tileSize: VoxelPainter.tile)]
        if let light { scene.pictures.append(ImportScene.Picture(name: "", image: light, tileSize: VoxelPainter.tile)) }
        scene.materials = [ImportScene.Material(picture: 0, alpha: .clear, light: light == nil ? .black : .white, lightPicture: light == nil ? nil : 1, isSharp: true)]
        // The size of the sheet is only known now.
        scene.updateCorners { $0.uv /= SIMD2(Float(picture.width), Float(picture.height)) }
        return scene
    }
}

/// A box full of numbers of colors, where zero is empty.
nonisolated struct VoxelModel: Sendable {
    let size: SIMD3<Int>
    fileprivate var cells: [UInt8]

    init(size: SIMD3<Int>) { (self.size, cells) = (size, [UInt8](repeating: 0, count: size.x * size.y * size.z)) }

    /// How far apart neighbors are in the list, in every direction.
    fileprivate func step(_ way: SIMD3<Int>) -> Int { (way.z * size.y + way.y) * size.x + way.x }

    mutating func set(_ color: UInt8, at place: SIMD3<Int>) {
        if all(place .< size) { cells[step(place)] = color }
    }
}

/// Finds the visible sides of voxels, joins them into tiles, and paints a sheet for them.
nonisolated struct VoxelPainter {
    static let tile = 16

    private struct Piece: Hashable {
        var width: Int
        var height: Int
        /// Row by row from the top left.
        var pixels: [UInt8]
    }

    /// One side of a block, as somebody sees it who stands in front of it.
    private struct Side {
        let right: SIMD3<Int>
        let up: SIMD3<Int>

        var out: SIMD3<Int> { SIMD3(right.y * up.z - right.z * up.y, right.z * up.x - right.x * up.z, right.x * up.y - right.y * up.x) }

        static let all = [
            Side(right: SIMD3(0, 1, 0), up: SIMD3(0, 0, 1)), Side(right: SIMD3(0, -1, 0), up: SIMD3(0, 0, 1)), Side(right: SIMD3(-1, 0, 0), up: SIMD3(0, 0, 1)),
            Side(right: SIMD3(1, 0, 0), up: SIMD3(0, 0, 1)), Side(right: SIMD3(1, 0, 0), up: SIMD3(0, 1, 0)), Side(right: SIMD3(1, 0, 0), up: SIMD3(0, -1, 0))
        ]
    }

    private let colors: [RGBA]
    private let lights: [Int: UInt8]
    private let columns: Int
    /// Where a piece is on the sheet. Those that look the same share a place.
    private var places: [Piece: SIMD2<Int>] = [:]
    /// Tiles that still have room, with the height of the lines in them.
    private var open: [(tile: Int, next: SIMD2<Int>, line: Int)] = []
    private var count = 0

    init(_ models: [VoxelModel], colors: [RGBA], lights: [Int: UInt8]) {
        (self.colors, self.lights) = (colors, lights)
        // About two sides of a voxel at the surface can be seen. Large models get a wide sheet, so that it is not too long.
        let tiles = models.reduce(0) { $0 + 2 * ($1.size.x * $1.size.y + $1.size.y * $1.size.z + $1.size.z * $1.size.x) } / (Self.tile * Self.tile)
        columns = tiles < 300 ? 8 : tiles < 1200 ? 16 : tiles < 5000 ? 32 : 64
    }

    /// The sides of a model, with points in voxels around its middle and corners in pixels of the sheet.
    mutating func part(of model: VoxelModel) -> ImportScene.Part {
        var part = ImportScene.Part(), points: [SIMD3<Int>: Int32] = [:]
        let size = model.size, middle = SIMD3<Float>(Float(size.x / 2), Float(size.y / 2), Float(size.z / 2))
        func point(_ place: SIMD3<Int>) -> Int32 {
            if let known = points[place] { return known }
            let number = Int32(part.points.count)
            points[place] = number
            part.points.append(SIMD3<Float>(Float(place.x), Float(place.y), Float(place.z)) - middle)
            return number
        }
        for side in Side.all {
            let (right, up, out) = (side.right, side.up, side.out)
            func length(_ way: SIMD3<Int>) -> Int { abs(way.x * size.x + way.y * size.y + way.z * size.z) }
            let width = length(right), height = length(up)
            // Pictures begin at the top left, and layers with the one that is closest.
            let first = (size &- 1).replacing(with: 0, where: right &- up &- out .> 0)
            let start = model.step(first), across = model.step(right), down = -model.step(up), inward = -model.step(out)
            for layer in 0..<length(out) {
                var shown = [UInt8](repeating: 0, count: width * height), isEmpty = true
                for y in 0..<height {
                    for x in 0..<width {
                        let cell = start + x * across + y * down + layer * inward, color = model.cells[cell]
                        guard color != 0 else { continue }
                        // What stands behind glass can be seen, but there is nothing to see between glass and glass.
                        let cover = layer == 0 ? 0 : model.cells[cell - inward]
                        guard cover == 0 || colors[Int(cover)].a < 255 && colors[Int(color)].a == 255 else { continue }
                        (shown[y * width + x], isEmpty) = (color, false)
                    }
                }
                if isEmpty { continue }
                for (area, piece) in Self.pieces(of: shown, width: width, height: height) {
                    let spot = place(for: piece), voxel = first &+ right &* area.x &- up &* area.y &- out &* layer
                    // The outer corner at the top left of that voxel.
                    let corner = voxel &+ (up &- right &+ out &+ 1) / 2
                    part.add([(0, area.height), (area.width, area.height), (area.width, 0), (0, 0)].map { x, y in
                        ImportScene.Corner(uv: SIMD2(Float(spot.x + x), Float(spot.y + y)), point: point(corner &+ right &* x &- up &* y))
                    }, material: 0)
                }
            }
        }
        return part
    }

    /// Divides what is visible of a layer into rectangles that are as large as possible, but not larger than a tile. Things on
    /// top of a wall should not cut it into strips, and neither should what hangs below, so it tries both ways.
    private static func pieces(of shown: [UInt8], width: Int, height: Int) -> [(area: PixelRect, piece: Piece)] {
        let areas = [false, true].map { isUpward in
            var left = shown, result: [PixelRect] = []
            for line in 0..<height {
                let step = isUpward ? -width : width, row = isUpward ? height - 1 - line : line
                for x in 0..<width where left[row * width + x] != 0 {
                    var right = x + 1, lines = 1
                    while right < min(width, x + tile), left[row * width + right] != 0 { right += 1 }
                    while line + lines < height, lines < tile, (x..<right).allSatisfy({ left[row * width + lines * step + $0] != 0 }) { lines += 1 }
                    for other in 0..<lines { for column in x..<right { left[row * width + other * step + column] = 0 } }
                    result.append(PixelRect(x: x, y: isUpward ? row - lines + 1 : row, width: right - x, height: lines))
                }
            }
            return result
        }
        return (areas[1].count < areas[0].count ? areas[1] : areas[0]).map { area in
            (area, Piece(width: area.width, height: area.height, pixels: (area.y..<area.maxY).flatMap { shown[$0 * width + area.x..<$0 * width + area.maxX] }))
        }
    }

    // MARK: Sheet

    /// Finds room for a piece. Small ones fill up a tile line by line, and none reaches into the next tile.
    private mutating func place(for piece: Piece) -> SIMD2<Int> {
        if let known = places[piece] { return known }
        var spot: (tile: Int, at: SIMD2<Int>)?
        for index in open.indices.reversed() {
            var room = open[index]
            if room.next.x + piece.width > Self.tile { (room.next, room.line) = (SIMD2(0, room.next.y + room.line), 0) }
            guard room.next.x + piece.width <= Self.tile, room.next.y + piece.height <= Self.tile else { continue }
            spot = (room.tile, room.next)
            (room.next.x, room.line) = (room.next.x + piece.width, max(room.line, piece.height))
            open[index] = room
            break
        }
        if spot == nil {
            spot = (count, SIMD2(0, 0))
            if piece.width < Self.tile || piece.height < Self.tile {
                open.append((count, SIMD2(piece.width, 0), piece.height))
                if open.count > 24 { open.removeFirst() }
            }
            count += 1
        }
        let place = SIMD2(spot!.tile % columns, spot!.tile / columns) &* Self.tile &+ spot!.at
        places[piece] = place
        return place
    }

    /// The sheet, and one of the same size with everything that shines.
    func pictures() -> (colors: PixelImage, light: PixelImage?) {
        let width = columns * Self.tile, height = max((count + columns - 1) / columns, 1) * Self.tile
        var shown = [RGBA](repeating: .clear, count: width * height), light = [RGBA](repeating: .black, count: lights.isEmpty ? 0 : width * height), shines = false
        for (piece, place) in places {
            for (index, number) in piece.pixels.enumerated() {
                let at = (place.y + index / piece.width) * width + place.x + index % piece.width, color = colors[Int(number)]
                shown[at] = color
                if let strength = lights[Int(number)] { (light[at], shines) = (color.full * RGBA(r: strength, g: strength, b: strength, a: 255), true) }
            }
        }
        return (PixelImage(width: width, height: height, pixels: shown), shines ? PixelImage(width: width, height: height, pixels: light) : nil)
    }
}
