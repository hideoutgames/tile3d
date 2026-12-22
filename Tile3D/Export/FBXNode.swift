import Foundation

/// A record of a binary FBX file: a name, some values and records inside it.
nonisolated struct FBXNode: Sendable {
    nonisolated enum Value: Sendable {
        case bool(Bool), int32(Int32), int64(Int64), double(Double), string(String), raw(Data)
        case int32s([Int32]), int64s([Int64]), floats([Float]), doubles([Double])
    }

    var name: String
    var values: [Value]
    var children: [FBXNode]

    init(_ name: String, _ values: Value..., children: [FBXNode] = []) {
        (self.name, self.values, self.children) = (name, values, children)
    }

    // MARK: Properties

    /// An entry of a `Properties70` list.
    static func property(_ name: String, _ type: String, _ label: String = "", _ flags: String = "", _ values: Value...) -> FBXNode {
        var node = FBXNode("P", .string(name), .string(type), .string(label), .string(flags))
        node.values += values
        return node
    }

    static func integer(_ name: String, _ value: Int32) -> FBXNode { property(name, "int", "Integer", "", .int32(value)) }
    static func number(_ name: String, _ value: Double) -> FBXNode { property(name, "double", "Number", "", .double(value)) }
    static func choice(_ name: String, _ value: Int32) -> FBXNode { property(name, "enum", "", "", .int32(value)) }
    static func text(_ name: String, _ value: String) -> FBXNode { property(name, "KString", "", "", .string(value)) }
    static func time(_ name: String, _ value: Int64) -> FBXNode { property(name, "KTime", "Time", "", .int64(value)) }
    /// A number that materials and curves use, marked as something that can be animated.
    static func animatable(_ name: String, _ value: Double) -> FBXNode { property(name, "Number", "", "A", .double(value)) }

    static func properties(_ list: [FBXNode]) -> FBXNode { FBXNode("Properties70", children: list) }

    // MARK: Writing

    /// Marks the end of a list of records.
    private static let terminator = Data(count: 13)
    /// Readers expect a list inside these even when it is empty.
    private static let alwaysLists: Set<String> = ["AnimationStack", "AnimationLayer"]

    /// Writes a whole file. Version 7400 is the newest one that every common reader accepts.
    static func file(_ records: [FBXNode], version: UInt32 = 7400) -> Data {
        var data = Data("Kaydara FBX Binary  \0\u{1A}\0".utf8)
        data.append(littleEndian: version)
        for record in records { record.write(to: &data) }
        data.append(terminator)
        data.append(contentsOf: [0xFA, 0xBC, 0xAB, 0x09, 0xD0, 0xC8, 0xD4, 0x66, 0xB1, 0x76, 0xFB, 0x83, 0x1C, 0xF7, 0x26, 0x7E])
        data.append(Data(count: 4))
        // There is always some padding here, even when the position is a multiple of 16 already.
        data.append(Data(count: 16 - data.count % 16))
        data.append(littleEndian: version)
        data.append(Data(count: 120))
        data.append(contentsOf: [0xF8, 0x5A, 0x8C, 0x6A, 0xDE, 0xF5, 0xD9, 0x7E, 0xEC, 0xE9, 0x0C, 0xE3, 0x75, 0x8F, 0x29, 0x0B])
        return data
    }

    private func write(to data: inout Data) {
        let start = data.count
        data.append(Data(count: 12))
        data.append(UInt8(name.utf8.count))
        data.append(contentsOf: name.utf8)
        let valuesStart = data.count
        for value in values { value.write(to: &data) }
        let valuesLength = data.count - valuesStart
        if !children.isEmpty || values.isEmpty || Self.alwaysLists.contains(name) {
            for child in children { child.write(to: &data) }
            data.append(Self.terminator)
        }

        var header = Data()
        header.append(littleEndian: UInt32(data.count))
        header.append(littleEndian: UInt32(values.count))
        header.append(littleEndian: UInt32(valuesLength))
        data.replaceSubrange(start..<start + 12, with: header)
    }
}

private nonisolated extension FBXNode.Value {
    func write(to data: inout Data) {
        func block(_ type: String, _ bytes: Data) {
            data.append(contentsOf: type.utf8)
            data.append(littleEndian: UInt32(bytes.count))
            data.append(bytes)
        }
        // Lists are stored without compression, which is what the zero stands for.
        func list<Element>(_ type: String, _ elements: [Element]) {
            let bytes = elements.bytes
            data.append(contentsOf: type.utf8)
            data.append(littleEndian: UInt32(elements.count))
            data.append(littleEndian: UInt32(0))
            data.append(littleEndian: UInt32(bytes.count))
            data.append(bytes)
        }
        switch self {
        case .bool(let value): data.append(contentsOf: [UInt8(ascii: "C"), value ? 1 : 0])
        case .int32(let value):
            data.append(UInt8(ascii: "I"))
            data.append(littleEndian: value)
        case .int64(let value):
            data.append(UInt8(ascii: "L"))
            data.append(littleEndian: value)
        case .double(let value):
            data.append(UInt8(ascii: "D"))
            data.append(littleEndian: value.bitPattern)
        case .string(let value): block("S", Data(value.utf8))
        case .raw(let value): block("R", value)
        case .int32s(let values): list("i", values)
        case .int64s(let values): list("l", values)
        case .floats(let values): list("f", values)
        case .doubles(let values): list("d", values)
        }
    }
}
