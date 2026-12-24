import Foundation
import simd
@testable import Tile3D

/// Small maps the way Tiled and LDtk write them.
enum MapSample {
    typealias JSON = [String: Any]

    // MARK: Pictures

    /// Every quarter of a tile has a color of its own, so that all eight ways to turn it can be told apart.
    static func color(ofTile number: Int, x: Int, y: Int, size: Int = 16) -> RGBA {
        let shade = UInt8(number * 20 % 200)
        switch (x * 2 >= size, y * 2 >= size) {
        case (false, false): return RGBA(r: 220, g: shade, b: 0, a: 255)
        case (true, false): return RGBA(r: 0, g: 220, b: shade, a: 255)
        case (false, true): return RGBA(r: shade, g: 0, b: 220, a: 255)
        case (true, true): return RGBA(r: 220, g: 220, b: shade, a: 255)
        }
    }

    /// Tiles in rows, with a gap between them if there is one.
    static func sheet(columns: Int = 4, rows: Int = 2, margin: Int = 0, spacing: Int = 0, gap: RGBA = .clear) -> PixelImage {
        let step = 16 + spacing
        return ImportSample.picture(margin * 2 + columns * step - spacing, margin * 2 + rows * step - spacing) { x, y in
            let place = SIMD2(x - margin, y - margin), tile = SIMD2(place.x / step, place.y / step), at = SIMD2(place.x % step, place.y % step)
            guard place.x >= 0, place.y >= 0, tile.x < columns, tile.y < rows, at.x < 16, at.y < 16 else { return gap }
            return color(ofTile: tile.y * columns + tile.x, x: at.x, y: at.y)
        }
    }

    /// A trunk with leaves around its upper part.
    static func tree(_ width: Int = 32, _ height: Int = 48) -> PixelImage {
        ImportSample.picture(width, height) { x, y in
            if y < height * 2 / 3 { return x == 0 || x == width - 1 ? .clear : RGBA(r: 40, g: 140, b: UInt8(60 + y), a: 255) }
            return abs(x * 2 - width + 1) < 12 ? RGBA(r: 120, g: 80, b: 50, a: 255) : .clear
        }
    }

    static func plain(_ color: RGBA, _ size: Int = 16) -> PixelImage { ImportSample.picture(size, size) { _, _ in color } }

    // MARK: Tiled

    static let flips: [UInt32] = (0..<8).map { UInt32($0) << 29 }

    /// The color that Tiled shows at a pixel of a cell. A tile is mirrored along its diagonal first, then from left to right, then from top to bottom.
    static func color(shownBy number: UInt32, x: Int, y: Int) -> RGBA {
        var place = SIMD2(x, y)
        if number & 0x4000_0000 != 0 { place.y = 15 - place.y }
        if number & 0x8000_0000 != 0 { place.x = 15 - place.x }
        if number & 0x2000_0000 != 0 { place = SIMD2(place.y, place.x) }
        return color(ofTile: Int(number & 0x0FFF_FFFF) - 1, x: place.x, y: place.y)
    }

    /// How the numbers of a layer are written.
    enum Packing: String, CaseIterable, Sendable {
        case tiles, csv, plain, zlib, gzip

        func text(_ numbers: [UInt32]) -> String {
            switch self {
            case .tiles: numbers.map { "<tile gid=\"\($0)\"/>" }.joined(separator: "\n")
            case .csv: "\n" + stride(from: 0, to: numbers.count, by: 7).map { numbers[$0..<min($0 + 7, numbers.count)].map(String.init).joined(separator: ",") }.joined(separator: ",\n") + "\n"
            default: "\n   \(packed(numbers).base64EncodedString())\n  "
            }
        }

        func packed(_ numbers: [UInt32]) -> Data {
            var data = Data()
            for number in numbers { data.append(littleEndian: number) }
            let small = (try? (data as NSData).compressed(using: .zlib)) as Data? ?? Data()
            switch self {
            case .zlib: return Data([0x78, 0x9C]) + small + MapSample.adler(data)
            case .gzip:
                // With the name of a file, which Tiled leaves out but others may write.
                var result = Data([0x1F, 0x8B, 8, 8, 0, 0, 0, 0, 0, 3]) + Data("map\0".utf8) + small
                result.append(littleEndian: PNG.crc32(data))
                result.append(littleEndian: UInt32(data.count))
                return result
            default: return data
            }
        }

        var attributes: String {
            switch self {
            case .tiles: ""
            case .csv: " encoding=\"csv\""
            case .plain: " encoding=\"base64\""
            case .zlib, .gzip: " encoding=\"base64\" compression=\"\(rawValue)\""
            }
        }
    }

    private static func adler(_ data: Data) -> Data {
        var a: UInt32 = 1, b: UInt32 = 0
        for byte in data { (a, b) = ((a + UInt32(byte)) % 65521, (b + (a + UInt32(byte)) % 65521) % 65521) }
        let sum = b << 16 | a
        return Data([UInt8(sum >> 24), UInt8(sum >> 16 & 255), UInt8(sum >> 8 & 255), UInt8(sum & 255)])
    }

    static let tileset = "<tileset firstgid=\"1\" name=\"Quarters\" tilewidth=\"16\" tileheight=\"16\" tilecount=\"8\" columns=\"4\"><image source=\"tiles.png\" width=\"64\" height=\"32\"/></tileset>"

    static func tmx(_ width: Int, _ height: Int, isEndless: Bool = false, tilesets: String = tileset, _ content: String) -> Data {
        Data("""
            <?xml version="1.0" encoding="UTF-8"?>
            <map version="1.10" tiledversion="1.11.0" orientation="orthogonal" renderorder="right-down" width="\(width)" height="\(height)" tilewidth="16" tileheight="16" infinite="\(isEndless ? 1 : 0)">
             \(tilesets)
             \(content)
            </map>
            """.utf8)
    }

    static func layer(_ name: String, _ width: Int, _ height: Int, _ numbers: [UInt32], _ attributes: String = "", packing: Packing = .csv) -> String {
        "<layer id=\"1\" name=\"\(name)\" width=\"\(width)\" height=\"\(height)\" \(attributes)><data\(packing.attributes)>\(packing.text(numbers))</data></layer>"
    }

    static func objects(_ name: String, _ content: String, _ attributes: String = "") -> String { "<objectgroup id=\"9\" name=\"\(name)\" \(attributes)>\(content)</objectgroup>" }

    /// The same map as JSON.
    static func tmj(_ width: Int, _ height: Int, isEndless: Bool = false, layers: [JSON], tilesets: [JSON]? = nil) -> Data {
        let sets = tilesets ?? [["firstgid": 1, "name": "Quarters", "tilewidth": 16, "tileheight": 16, "tilecount": 8, "columns": 4, "image": "tiles.png", "imagewidth": 64, "imageheight": 32, "margin": 0, "spacing": 0]]
        return data(["type": "map", "version": "1.10", "orientation": "orthogonal", "infinite": isEndless, "width": width, "height": height, "tilewidth": 16, "tileheight": 16, "tilesets": sets, "layers": layers])
    }

    static func jsonLayer(_ name: String, _ width: Int, _ height: Int, _ numbers: [UInt32], packing: Packing) -> JSON {
        var layer: JSON = ["type": "tilelayer", "name": name, "width": width, "height": height, "visible": true, "opacity": 1, "x": 0, "y": 0]
        switch packing {
        case .tiles, .csv: layer["data"] = numbers.map { Int($0) }
        default: (layer["data"], layer["encoding"], layer["compression"]) = (packing.packed(numbers).base64EncodedString(), "base64", packing == .plain ? "" : packing.rawValue)
        }
        return layer
    }

    static func data(_ json: JSON) -> Data { (try? JSONSerialization.data(withJSONObject: json, options: .sortedKeys)) ?? Data() }

    // MARK: LDtk

    /// A tile of LDtk at a place in pixels.
    static func tile(_ number: Int, _ x: Int, _ y: Int, flip: Int = 0, alpha: Double = 1, columns: Int = 4, size: Int = 16) -> JSON {
        ["px": [x, y], "src": [number % columns * size, number / columns * size], "f": flip, "t": number, "d": [0], "a": alpha]
    }

    static func ldtkLayer(_ name: String, _ type: String, _ width: Int, _ height: Int, grid: Int = 16, tileset: Int? = 1, _ more: JSON = [:]) -> JSON {
        let usual: JSON = [
            "__identifier": name, "__type": type, "__cWid": width, "__cHei": height, "__gridSize": grid, "__opacity": 1, "__pxTotalOffsetX": 0, "__pxTotalOffsetY": 0,
            "__tilesetDefUid": tileset ?? NSNull(), "layerDefUid": name.count, "visible": true, "intGridCsv": [Int](), "autoLayerTiles": [JSON](), "gridTiles": [JSON](), "entityInstances": [JSON]()
        ]
        return usual.merging(more) { $1 }
    }

    static func level(_ name: String, x: Int = 0, y: Int = 0, _ width: Int, _ height: Int, depth: Int = 0, layers: [JSON]?) -> JSON {
        var level: JSON = ["identifier": name, "worldX": x, "worldY": y, "worldDepth": depth, "pxWid": width * 16, "pxHei": height * 16, "layerInstances": layers ?? NSNull()]
        if layers == nil { level["externalRelPath"] = "World/\(name).ldtkl" }
        return level
    }

    static func definitions(layers: [JSON] = [], entities: [JSON] = [], tilesets: [JSON]? = nil) -> JSON {
        let usual: JSON = ["uid": 1, "identifier": "Quarters", "relPath": "tiles.png", "pxWid": 64, "pxHei": 32, "tileGridSize": 16, "spacing": 0, "padding": 0, "__cWid": 4, "__cHei": 2, "enumTags": [JSON](), "customData": [JSON]()]
        return ["layers": layers, "entities": entities, "tilesets": tilesets ?? [usual], "enums": [JSON]()]
    }

    static func ldtk(_ levels: [JSON], _ definitions: JSON = definitions(), layout: String = "Free", more: JSON = [:]) -> Data {
        data((["__header__": ["fileType": "LDtk Project JSON"], "jsonVersion": "1.5.3", "worldLayout": layout, "defs": definitions, "levels": levels, "worlds": [JSON]()] as JSON).merging(more) { $1 })
    }

    // MARK: Levels

    /// What people see of a level from straight above. Whatever lies deeper shows through clear pixels.
    static func seen(_ project: Project, at place: SIMD2<Float>, layers: [ModelLayer]? = nil) -> RGBA? {
        var found: [(height: Float, color: RGBA)] = []
        for layer in layers ?? project.objects.flatMap(\.layers) where layer.isShown {
            for face in layer.mesh.faces.indices where layer.mesh.normal(of: face).y > 0.9 {
                let points = layer.mesh.positions(of: face), corners = points.map { SIMD2($0.x, $0.z) }
                for (b, c) in points.count == 4 ? [(1, 2), (2, 3)] : [(1, 2)] {
                    let edges = simd_float2x2(corners[b] - corners[0], corners[c] - corners[0]), share = edges.inverse * (place - corners[0])
                    guard share.x >= 0, share.y >= 0, share.x + share.y <= 1 else { continue }
                    let uvs = (0..<points.count).map { layer.mesh.faces[face].uv(at: $0) }, uv = uvs[0] + (uvs[b] - uvs[0]) * share.x + (uvs[c] - uvs[0]) * share.y
                    guard let color = project.sheet(layer.mesh.faces[face].sheet)?.composite[Int(uv.x), Int(uv.y)], color.a > 0 else { continue }
                    found.append((points[0].y, color))
                    break
                }
            }
        }
        return found.max { $0.height < $1.height }?.color
    }

    /// The middle of every quarter of a cell, in pixels.
    static let spots = [SIMD2(4, 4), SIMD2(12, 4), SIMD2(4, 12), SIMD2(12, 12)]

    static func places(_ map: LevelMap, _ fits: (LevelCell) -> Bool) -> Set<SIMD2<Int>> {
        var result: Set<SIMD2<Int>> = []
        map.forEachCell { place, cell in if fits(cell) { result.insert(place) } }
        return result
    }
}
