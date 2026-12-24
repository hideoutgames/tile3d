import Compression
import Foundation

/// An element of a file from Tiled. These files are XML or JSON, which say the same in slightly other words, so JSON is put into the words of
/// the XML here.
nonisolated struct TiledNode: Sendable {
    var name: String
    var values: [String: String] = [:]
    var children: [TiledNode] = []
    /// What is written between its tags.
    var text: [UInt8] = []
    /// The tiles of a layer, when they are a plain list.
    var numbers: [UInt32]?

    /// No folder is in more folders than this. Damaged files must not lead into the depths.
    fileprivate static let deepest = 64

    init(_ name: String) { self.name = name }

    /// Reads a whole file. Nil when it is neither XML nor JSON.
    init?(_ data: Data) {
        let first = data.first { $0 > 32 && $0 < 128 }
        let root = if first == UInt8(ascii: "<") { TiledXML.read(data) } else { (try? JSONSerialization.jsonObject(with: data)).flatMap { $0 as? [String: Any] }.map { TiledNode("map", $0, depth: 0) } }
        guard let root else { return nil }
        self = root
    }

    subscript(name: String) -> TiledNode? { children.first { $0.name == name } }
    func all(_ name: String) -> [TiledNode] { children.filter { $0.name == name } }

    func number(_ name: String) -> Double? { values[name].flatMap(Double.init).flatMap { abs($0) < 1e9 ? $0 : nil } }
    func int(_ name: String) -> Int? { number(name).map { Int($0) } }
    /// The number of a tile on the map, which also says how it is flipped. 0 for none.
    var tile: UInt32 { values["gid"].flatMap(UInt32.init) ?? 0 }
    func isTrue(_ name: String, usually: Bool) -> Bool { values[name].map { $0 != "0" && $0 != "false" } ?? usually }

    /// Colors have their alpha in front, if they have any.
    func color(_ name: String) -> RGBA? {
        guard var digits = values[name] else { return nil }
        if digits.hasPrefix("#") { digits.removeFirst() }
        return RGBA(hex: digits.count == 8 ? String(digits.dropFirst(2) + digits.prefix(2)) : digits)
    }
}

// MARK: JSON

private nonisolated extension TiledNode {
    /// What the items of a list are called.
    static let items = ["tilesets": "tileset", "tiles": "tile", "objects": "object", "chunks": "chunk"]
    static let layers = ["objectgroup": "objectgroup", "imagelayer": "imagelayer", "group": "group"]

    init(_ name: String, _ json: [String: Any], depth: Int) {
        self.init(name)
        guard depth < Self.deepest else { return }
        func nodes(_ name: String, _ list: Any) -> [TiledNode] { (list as? [Any] ?? []).compactMap { $0 as? [String: Any] }.map { TiledNode(name, $0, depth: depth + 1) } }
        for (key, value) in json {
            switch key {
            case "layers": children += (value as? [Any] ?? []).compactMap { $0 as? [String: Any] }.map { TiledNode(Self.layers[$0["type"] as? String ?? ""] ?? "layer", $0, depth: depth + 1) }
            case "tiles", "tilesets", "objects":
                children += nodes(Self.items[key]!, value)
                // Old files have a table with the number of each tile.
                for (number, tile) in value as? [String: [String: Any]] ?? [:] { children.append(TiledNode("tile", tile.merging(["id": number]) { $1 }, depth: depth + 1)) }
            case "tileproperties":
                for (number, notes) in value as? [String: Any] ?? [:] { children.append(TiledNode("tile", ["id": number, "properties": notes], depth: depth + 1)) }
            case "properties":
                var list = TiledNode("properties")
                list.children = nodes("property", value) + (value as? [String: Any] ?? [:]).map { name, value in
                    var note = TiledNode("property")
                    note.values = ["name": name, "value": "\(value)"]
                    return note
                }
                children.append(list)
            case "animation":
                var list = TiledNode(key)
                list.children = nodes("frame", value)
                children.append(list)
            case "polygon", "polyline":
                var shape = TiledNode(key)
                shape.values["points"] = nodes("point", value).map { "\($0.values["x"] ?? "0"),\($0.values["y"] ?? "0")" }.joined(separator: " ")
                children.append(shape)
            case "ellipse", "capsule", "point": if (value as? NSNumber)?.boolValue == true { children.append(TiledNode(key)) }
            case "text": children.append(TiledNode(key))
            case "data", "chunks": continue
            default:
                if let inside = value as? [String: Any] { children.append(TiledNode(key, inside, depth: depth + 1)) } else if let text = value as? String ?? (value as? NSNumber)?.stringValue { values[key] = text }
            }
        }
        // The picture of a tileset is an element of its own there, and so are the tiles of a layer.
        if let source = values["image"] {
            var image = TiledNode("image")
            image.values = ["source": source, "width": values["imagewidth"], "height": values["imageheight"], "trans": values["transparentcolor"]].compactMapValues(\.self)
            children.append(image)
        }
        if json["data"] != nil || json["chunks"] != nil {
            var data = TiledNode("data")
            data.setTiles(json["data"])
            data.values = values.filter { ["encoding", "compression"].contains($0.key) }
            for piece in (json["chunks"] as? [Any] ?? []).compactMap({ $0 as? [String: Any] }) {
                var chunk = TiledNode("chunk", piece.filter { $0.key != "data" }, depth: depth + 1)
                chunk.setTiles(piece["data"])
                data.children.append(chunk)
            }
            children.append(data)
        }
    }

    private mutating func setTiles(_ value: Any?) {
        if let packed = value as? String { text = Array(packed.utf8) }
        numbers = (value as? [Any])?.map { (($0 as? NSNumber)?.doubleValue).flatMap(UInt32.init(exactly:)) ?? 0 }
    }
}

// MARK: XML

private nonisolated final class TiledXML: NSObject, XMLParserDelegate {
    private var open: [TiledNode] = []
    private var root: TiledNode?

    static func read(_ data: Data) -> TiledNode? {
        let reader = TiledXML(), parser = XMLParser(data: data)
        parser.delegate = reader
        return parser.parse() ? reader.root : nil
    }

    /// Whether an element is one of thousands of tiles in a layer, which would only take up room.
    private func isPlainTile(_ name: String) -> Bool { name == "tile" && ["data", "chunk"].contains(open.last?.name) }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
        if isPlainTile(name) {
            let last = open.count - 1
            if open[last].numbers == nil { open[last].numbers = [] }
            open[last].numbers!.append(attributes["gid"].flatMap(UInt32.init) ?? 0)
            return
        }
        guard open.count < TiledNode.deepest * 2 else { return parser.abortParsing() }
        var node = TiledNode(name)
        node.values = attributes
        open.append(node)
    }

    func parser(_ parser: XMLParser, foundCharacters text: String) {
        guard let last = open.indices.last, ["data", "chunk", "property"].contains(open[last].name) else { return }
        open[last].text += text.utf8
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        guard !isPlainTile(name), let node = open.popLast() else { return }
        if open.isEmpty { root = node } else { open[open.count - 1].children.append(node) }
    }
}

// MARK: Tiles

nonisolated extension TiledNode {
    /// The numbers of the tiles in a layer or in a piece of one, row by row. There may be too few of them.
    func tiles(_ count: Int, encoding: String?, compression: String?) throws -> [UInt32] {
        if let numbers { return numbers }
        switch encoding {
        case nil: return []
        case "csv": return listedTiles
        case "base64":
            guard [nil, "", "zlib", "gzip"].contains(compression) else { throw ImportError.packedMap }
            guard var bytes = Data(base64Encoded: Data(text), options: .ignoreUnknownCharacters) else { throw ImportError.unreadable }
            if compression == "zlib" { bytes = try Self.unpack(bytes, from: Self.zlibStart(of: bytes), size: count * 4) }
            if compression == "gzip" { bytes = try Self.unpack(bytes, from: Self.gzipStart(of: bytes), size: count * 4) }
            return bytes.withUnsafeBytes { bytes in (0..<min(bytes.count / 4, count)).map { UInt32(littleEndian: bytes.loadUnaligned(fromByteOffset: $0 * 4, as: UInt32.self)) } }
        default: throw ImportError.unreadable
        }
    }

    private var listedTiles: [UInt32] {
        var result: [UInt32] = [], value: UInt64 = 0, hasDigits = false
        for byte in text {
            if byte >= 48, byte <= 57 {
                (value, hasDigits) = (min(value * 10 + UInt64(byte - 48), 1 << 40), true)
            } else if byte == UInt8(ascii: ",") {
                result.append(UInt32(exactly: value) ?? 0)
                (value, hasDigits) = (0, false)
            }
        }
        if hasDigits { result.append(UInt32(exactly: value) ?? 0) }
        return result
    }

    private static func zlibStart(of data: Data) throws -> Int {
        guard data.count > 2, data[data.startIndex] & 15 == 8, data[data.startIndex + 1] & 32 == 0 else { throw ImportError.unreadable }
        return 2
    }

    /// Skips the date, the name and whatever else may come first.
    private static func gzipStart(of data: Data) throws -> Int {
        var bytes = ByteReader(data)
        guard try bytes.next(UInt16.self) == 0x8B1F, try bytes.next(UInt8.self) == 8 else { throw ImportError.unreadable }
        let flags = try bytes.next(UInt8.self)
        bytes.position += 6
        if flags & 4 != 0 { bytes.position += Int(try bytes.next(UInt16.self)) }
        for flag in [8, 16] as [UInt8] where flags & flag != 0 { while try bytes.next(UInt8.self) != 0 {} }
        if flags & 2 != 0 { bytes.position += 2 }
        return bytes.position
    }

    /// Never gives back more than was asked for, whatever the data says.
    private static func unpack(_ data: Data, from start: Int, size: Int) throws -> Data {
        guard start < data.count, size > 0 else { throw ImportError.unreadable }
        var result = Data(count: size)
        let length = result.withUnsafeMutableBytes { target in
            data.withUnsafeBytes { source in
                compression_decode_buffer(
                    target.bindMemory(to: UInt8.self).baseAddress!, size, source.bindMemory(to: UInt8.self).baseAddress! + start, data.count - start, nil, COMPRESSION_ZLIB)
            }
        }
        guard length > 0 else { throw ImportError.unreadable }
        return result.prefix(length)
    }
}
