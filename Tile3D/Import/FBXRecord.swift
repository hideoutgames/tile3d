import Foundation

/// A record of an FBX file: a name, some values, and records inside of it. Reads the binary form from version 7 on, and the text form.
nonisolated struct FBXRecord: Sendable {
    enum Value: Sendable {
        case integer(Int64), number(Double), text(String), data(Data), numbers([Double])
    }

    var name: String
    var values: [Value] = []
    var children: [FBXRecord] = []

    subscript(name: String) -> FBXRecord? { children.first { $0.name == name } }

    func integer(_ index: Int) -> Int64? {
        guard values.indices.contains(index) else { return nil }
        switch values[index] {
        case .integer(let value): return value
        case .number(let value): return Int64(exactly: value.rounded())
        default: return nil
        }
    }

    func number(_ index: Int) -> Double? {
        guard values.indices.contains(index) else { return nil }
        switch values[index] {
        case .integer(let value): return Double(value)
        case .number(let value): return value.isFinite ? value : 0
        default: return nil
        }
    }

    func text(_ index: Int) -> String? {
        guard values.indices.contains(index), case .text(let value) = values[index] else { return nil }
        return value
    }

    func data(_ index: Int) -> Data? {
        guard values.indices.contains(index), case .data(let value) = values[index] else { return nil }
        return value
    }

    /// All numbers of a list, whichever way it is written.
    var numbers: [Double] {
        if let first = values.first, case .numbers(let list) = first { return list }
        if let inner = self["a"] { return inner.numbers }
        return values.indices.compactMap(number)
    }

    // MARK: Reading

    static func read(_ data: Data) throws -> FBXRecord {
        let start = Data("Kaydara FBX Binary  \0".utf8)
        guard data.starts(with: start) else { return try readText(data) }
        var bytes = ByteReader(data)
        bytes.position = 23
        let version = try bytes.next(UInt32.self)
        guard version >= 7000 else { throw ImportError.unreadable }
        var root = FBXRecord(name: "")
        while !bytes.isAtEnd, let record = try record(in: &bytes, isWide: version >= 7500, depth: 0) { root.children.append(record) }
        return root
    }

    /// Nil at the empty record that ends a list.
    private static func record(in bytes: inout ByteReader, isWide: Bool, depth: Int) throws -> FBXRecord? {
        func length() throws -> Int { isWide ? Int(clamping: try bytes.next(UInt64.self)) : Int(try bytes.next(UInt32.self)) }
        let start = bytes.position, end = try length(), count = try length(), size = try length(), nameLength = Int(try bytes.next(UInt8.self))
        guard end != 0 else { return nil }
        guard depth < 64, end > start else { throw ImportError.unreadable }
        var record = FBXRecord(name: String(decoding: try bytes.bytes(nameLength), as: UTF8.self))
        var content = ByteReader(try bytes.bytes(size))
        for _ in 0..<count { record.values.append(try value(in: &content)) }
        while bytes.position < end, let child = try self.record(in: &bytes, isWide: isWide, depth: depth + 1) { record.children.append(child) }
        guard end >= bytes.position else { throw ImportError.unreadable }
        bytes.position = end
        return record
    }

    private static func value(in bytes: inout ByteReader) throws -> Value {
        func block() throws -> Data {
            let length = Int(try bytes.next(UInt32.self))
            return try bytes.bytes(length)
        }
        /// Long lists are usually compressed.
        func list<Number>(_ type: Number.Type, _ convert: (Number) -> Double) throws -> Value {
            let count = Int(try bytes.next(UInt32.self)), isCompressed = try bytes.next(UInt32.self) == 1, size = MemoryLayout<Number>.size
            var content = try block()
            if isCompressed {
                guard content.count > 6, let whole = try? (content.dropFirst(2).dropLast(4) as NSData).decompressed(using: .zlib) as Data else { throw ImportError.unreadable }
                content = whole
            }
            guard count <= content.count / size else { throw ImportError.unreadable }
            return .numbers(content.withUnsafeBytes { bytes in (0..<count).map { convert(bytes.loadUnaligned(fromByteOffset: $0 * size, as: type)) } })
        }
        switch Character(Unicode.Scalar(try bytes.next(UInt8.self))) {
        case "Y": return .integer(Int64(try bytes.next(Int16.self)))
        case "C", "B": return .integer(Int64(try bytes.next(UInt8.self) & 1))
        case "I": return .integer(Int64(try bytes.next(Int32.self)))
        case "L": return .integer(try bytes.next(Int64.self))
        case "F": return .number(Double(try bytes.next(Float.self)))
        case "D": return .number(try bytes.next(Double.self))
        case "S": return .text(String(decoding: try block(), as: UTF8.self))
        case "R": return .data(try block())
        case "f": return try list(Float.self) { Double($0) }
        case "d": return try list(Double.self) { $0 }
        case "i": return try list(Int32.self) { Double($0) }
        case "l": return try list(Int64.self) { Double($0) }
        case "b", "c": return try list(UInt8.self) { Double($0) }
        default: throw ImportError.unreadable
        }
    }

    // MARK: Text

    /// The text form has the same records: `Name: value, value { records }`.
    private static func readText(_ data: Data) throws -> FBXRecord {
        guard data.prefix(4096).range(of: Data("FBX".utf8)) != nil else { throw ImportError.unreadable }
        return try data.withUnsafeBytes { raw in
            let bytes = raw.bindMemory(to: UInt8.self)
            var place = 0, open = [FBXRecord(name: "")]
            func byte(_ character: Unicode.Scalar) -> UInt8 { UInt8(ascii: character) }
            func isSpace(_ value: UInt8) -> Bool { value <= 32 }
            /// Goes on to the next thing that is neither empty nor a comment, on the same line if asked to.
            func skip(inLine: Bool = false) {
                while place < bytes.count {
                    if bytes[place] == byte(";") {
                        while place < bytes.count, bytes[place] != 10 { place += 1 }
                    } else if isSpace(bytes[place]), !inLine || bytes[place] != 10 {
                        place += 1
                    } else {
                        return
                    }
                }
            }
            func word(until ends: [UInt8]) -> String {
                let start = place
                while place < bytes.count, !isSpace(bytes[place]), !ends.contains(bytes[place]) { place += 1 }
                return String(decoding: bytes[start..<place], as: UTF8.self)
            }
            while true {
                skip()
                guard place < bytes.count else { break }
                if bytes[place] == byte("}") {
                    place += 1
                    guard open.count > 1 else { throw ImportError.unreadable }
                    let done = open.removeLast()
                    open[open.count - 1].children.append(done)
                    continue
                }
                let name = word(until: [byte(":"), byte("{"), byte("}")])
                skip(inLine: true)
                guard place < bytes.count, bytes[place] == byte(":") else { throw ImportError.unreadable }
                place += 1
                var record = FBXRecord(name: name), list: [Double] = [], isOpen = false
                values: while true {
                    skip(inLine: true)
                    guard place < bytes.count else { break }
                    switch bytes[place] {
                    case 10: break values
                    case byte("{"):
                        (isOpen, place) = (true, place + 1)
                        break values
                    case byte("}"): break values
                    case byte("\""):
                        let start = place + 1
                        place = start
                        while place < bytes.count, bytes[place] != byte("\"") { place += 1 }
                        record.values.append(.text(String(decoding: bytes[start..<place], as: UTF8.self)))
                        place += 1
                    case byte(","):
                        place += 1
                        // Lists go on in the next line after a comma.
                        skip()
                    default:
                        let text = word(until: [byte(","), byte("{"), byte("}"), byte(";")])
                        guard !text.isEmpty else { throw ImportError.unreadable }
                        // The length of the list that follows, which it tells by itself.
                        if text.hasPrefix("*") { continue }
                        if name == "a" { list.append(Double(text) ?? 0) } else if let whole = Int64(text) { record.values.append(.integer(whole)) } else if let number = Double(text) { record.values.append(.number(number)) } else { record.values.append(.text(text)) }
                    }
                }
                if name == "a" { record.values = [.numbers(list)] }
                if isOpen {
                    guard open.count < 64 else { throw ImportError.unreadable }
                    open.append(record)
                } else {
                    open[open.count - 1].children.append(record)
                }
            }
            while open.count > 1 {
                let done = open.removeLast()
                open[open.count - 1].children.append(done)
            }
            return open[0]
        }
    }
}
