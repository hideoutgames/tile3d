import Foundation
import simd

/// Reads PLY files, as text and in both binary forms. The header lists what comes in which order.
nonisolated struct PLYReader {
    private enum Format { case text, littleEndian, bigEndian }

    private enum Number: String {
        case int8, uint8, int16, uint16, int32, uint32, float32, float64

        init?(_ name: String) {
            let old = ["char": Number.int8, "uchar": .uint8, "short": .int16, "ushort": .uint16, "int": .int32, "uint": .uint32, "float": .float32, "double": .float64]
            guard let known = old[name] ?? Number(rawValue: name) else { return nil }
            self = known
        }

        /// Colors are written as bytes, or from 0 to 1.
        var isWhole: Bool { self != .float32 && self != .float64 }
    }

    /// What a number is good for.
    private enum Role: Int, CaseIterable {
        case x, y, z, red, green, blue, u, v
        case corners, cornerUVs, unknown

        init(_ name: String) {
            self = switch name {
            case "x": .x
            case "y": .y
            case "z": .z
            case "red", "diffuse_red", "r": .red
            case "green", "diffuse_green", "g": .green
            case "blue", "diffuse_blue", "b": .blue
            case "s", "u", "texture_u": .u
            case "t", "v", "texture_v": .v
            case "vertex_indices", "vertex_index": .corners
            case "texcoord": .cornerUVs
            default: .unknown
            }
        }
    }

    private struct Property {
        var role: Role
        var type: Number
        /// How the length of a list is written. Nil for a single number.
        var count: Number?
    }

    /// All numbers of one point or face, by role.
    private struct Entry {
        var numbers = [Double](repeating: .nan, count: 8)
        var corners: [Double] = []
        var cornerUVs: [Double] = []

        var color: RGBA? {
            let color = SIMD4(Float(numbers[Role.red.rawValue]), Float(numbers[Role.green.rawValue]), Float(numbers[Role.blue.rawValue]), 1)
            return color.isFinite ? RGBA(shown: color) : nil
        }
    }

    private struct Element {
        var name: String
        var count: Int
        var properties: [Property] = []
    }

    private var format = Format.text
    private var elements: [Element] = []
    private var pictures: [String] = []
    private var part = ImportScene.Part()
    private var colors: [RGBA] = []
    private var uvs: [SIMD2<Float>] = []

    static func read(_ data: Data, files: ImportFiles) throws -> ImportScene {
        var reader = PLYReader(), scene = ImportScene()
        // Most of these files come from apps where z is up.
        scene.space = .zUp
        scene.sizes = 0.1...20
        try reader.read(data)
        if let path = reader.pictures.first {
            let name = ImportFiles.name(of: path)
            scene.pictures = [ImportScene.Picture(name: (name as NSString).deletingPathExtension, data: files.data(path) ?? Data(), file: name)]
            scene.materials = [ImportScene.Material(picture: 0, alpha: .unknown)]
        }
        for index in reader.part.polygons.indices { reader.part.polygons[index].material = scene.materials.isEmpty ? -1 : 0 }
        try scene.add(reader.part)
        return scene
    }

    // MARK: Header

    private mutating func read(_ data: Data) throws {
        try TextReader.read(data) { text in
            guard text.skip("ply") else { throw ImportError.unreadable }
            text.skipLine()
            try readHeader(&text)
            if format == .text {
                try readElements { _ in text.isAtEnd ? nil : Self.number(in: &text) }
            } else {
                let isBig = format == .bigEndian
                var bytes = ByteReader(data)
                bytes.position = text.position
                try readElements { type in try Self.number(type, in: &bytes, isBig) }
            }
        }
    }

    private mutating func readHeader(_ text: inout TextReader) throws {
        while !text.skip("end_header") {
            guard !text.isAtEnd else { throw ImportError.unreadable }
            if text.skip("format") {
                format = switch text.word() {
                case "ascii": .text
                case "binary_little_endian": .littleEndian
                case "binary_big_endian": .bigEndian
                default: throw ImportError.unreadable
                }
            } else if text.skip("element") {
                guard let name = text.word(), let count = text.integer(), count >= 0 else { throw ImportError.unreadable }
                elements.append(Element(name: String(name), count: count))
            } else if text.skip("property"), !elements.isEmpty {
                let isList = text.skip("list"), count = isList ? text.word().flatMap { Number(String($0)) } : nil
                guard let type = text.word().flatMap({ Number(String($0)) }), let name = text.word(), !isList || count != nil else { throw ImportError.unreadable }
                elements[elements.count - 1].properties.append(Property(role: Role(String(name)), type: type, count: count))
            } else if text.skip("comment"), text.skip("TextureFile") {
                pictures.append(text.rest())
            }
            text.skipLine()
        }
        text.skipLine()
    }

    // MARK: Content

    private static func number(in text: inout TextReader) -> Double? {
        while !text.skipSpaces(), !text.isAtEnd { text.skipLine() }
        return text.number().map(Double.init)
    }

    private static func number(_ type: Number, in bytes: inout ByteReader, _ isBig: Bool) throws -> Double {
        switch type {
        case .int8: Double(try bytes.next(Int8.self))
        case .uint8: Double(try bytes.next(UInt8.self))
        case .int16: Double(try bytes.next(Int16.self, isBigEndian: isBig))
        case .uint16: Double(try bytes.next(UInt16.self, isBigEndian: isBig))
        case .int32: Double(try bytes.next(Int32.self, isBigEndian: isBig))
        case .uint32: Double(try bytes.next(UInt32.self, isBigEndian: isBig))
        case .float32: Double(try bytes.next(Float.self, isBigEndian: isBig))
        case .float64: try bytes.next(Double.self, isBigEndian: isBig)
        }
    }

    private mutating func readElements(_ next: (Number) throws -> Double?) throws {
        for element in elements {
            let isPoint = element.name == "vertex", isFace = element.name == "face"
            if isFace, element.count > ImportScene.largestModel { throw ImportError.tooLarge }
            var entry = Entry()
            for _ in 0..<element.count {
                for property in element.properties {
                    guard let count = property.count else {
                        guard let value = try next(property.type) else { throw ImportError.unreadable }
                        let isColor = [.red, .green, .blue].contains(property.role)
                        if property.role.rawValue < 8 { entry.numbers[property.role.rawValue] = isColor && property.type.isWhole ? value / 255 : value }
                        continue
                    }
                    guard let length = try next(count), length >= 0, length < 100_000 else { throw ImportError.unreadable }
                    let list = try (0..<Int(length)).map { _ in
                        guard let value = try next(property.type) else { throw ImportError.unreadable }
                        return value
                    }
                    if property.role == .corners { entry.corners = list }
                    if property.role == .cornerUVs { entry.cornerUVs = list }
                }
                if isPoint { addPoint(entry) }
                if isFace { addFace(entry) }
            }
        }
    }

    private mutating func addPoint(_ entry: Entry) {
        func number(_ role: Role) -> Float { Float(entry.numbers[role.rawValue]) }
        part.points.append(SIMD3(number(.x), number(.y), number(.z)))
        if let color = entry.color { colors.append(color) }
        if number(.u).isFinite, number(.v).isFinite { uvs.append(SIMD2(number(.u), 1 - number(.v))) }
    }

    private mutating func addFace(_ entry: Entry) {
        let points = entry.corners, color = entry.color
        let corners = points.enumerated().compactMap { index, point -> ImportScene.Corner? in
            guard point >= 0, point < Double(part.points.count) else { return nil }
            let number = Int(point)
            var corner = ImportScene.Corner(point: Int32(number))
            if entry.cornerUVs.count >= points.count * 2 {
                corner.uv = SIMD2(Float(entry.cornerUVs[index * 2]), 1 - Float(entry.cornerUVs[index * 2 + 1]))
            } else if number < uvs.count {
                corner.uv = uvs[number]
            }
            if let color { corner.color = color } else if number < colors.count { corner.color = colors[number] }
            return corner
        }
        if corners.count == points.count { part.add(corners, material: -1) }
    }
}
