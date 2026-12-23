import Foundation

/// Reads binary data from front to back, and never beyond its end.
nonisolated struct ByteReader {
    private let data: Data
    var position = 0

    init(_ data: Data) { self.data = data }

    var isAtEnd: Bool { position >= data.count }

    /// The next number, stored with its smallest byte first unless the file says otherwise.
    mutating func next<Number: FixedWidthInteger>(_ type: Number.Type, isBigEndian: Bool = false) throws -> Number {
        let size = MemoryLayout<Number>.size
        guard position >= 0, position <= data.count - size else { throw ImportError.unreadable }
        defer { position += size }
        let value = data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: position, as: type) }
        return isBigEndian ? Number(bigEndian: value) : Number(littleEndian: value)
    }

    mutating func next(_ type: Float.Type, isBigEndian: Bool = false) throws -> Float { Float(bitPattern: try next(UInt32.self, isBigEndian: isBigEndian)) }
    mutating func next(_ type: Double.Type, isBigEndian: Bool = false) throws -> Double { Double(bitPattern: try next(UInt64.self, isBigEndian: isBigEndian)) }

    mutating func bytes(_ count: Int) throws -> Data {
        guard count >= 0, position >= 0, count <= data.count - position else { throw ImportError.unreadable }
        defer { position += count }
        return data.dropFirst(position).prefix(count)
    }

    /// As many bytes as there are, but no more than this.
    mutating func bytes(upTo count: Int) -> Data { (try? bytes(min(max(count, 0), max(data.count - position, 0)))) ?? Data() }
}
