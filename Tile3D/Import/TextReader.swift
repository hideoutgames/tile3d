import Foundation

/// Reads text word by word and line by line, without making a string of every number.
nonisolated struct TextReader {
    private let bytes: UnsafeBufferPointer<UInt8>
    private(set) var position = 0

    /// The text only exists while the closure runs.
    static func read<Result>(_ data: Data, _ body: (inout TextReader) throws -> Result) rethrows -> Result {
        try data.withUnsafeBytes { raw in
            var reader = TextReader(bytes: raw.bindMemory(to: UInt8.self))
            return try body(&reader)
        }
    }

    private init(bytes: UnsafeBufferPointer<UInt8>) { self.bytes = bytes }

    var isAtEnd: Bool { position >= bytes.count }

    private static let newline = UInt8(ascii: "\n"), backslash = UInt8(ascii: "\\")

    /// Moves to the beginning of the next line.
    mutating func skipLine() {
        while position < bytes.count {
            position += 1
            guard bytes[position - 1] == Self.newline else { continue }
            // A line may go on in the next one.
            var last = position - 2
            while last >= 0, bytes[last] == 13 || bytes[last] == 32 { last -= 1 }
            if last < 0 || bytes[last] != Self.backslash { return }
        }
    }

    /// Skips spaces, and says whether there is something left in the line.
    @discardableResult
    mutating func skipSpaces() -> Bool {
        while position < bytes.count {
            let byte = bytes[position]
            if byte == 32 || byte == 9 || byte == 13 {
                position += 1
            } else if byte == Self.backslash, position + 1 < bytes.count, bytes[position + 1] == Self.newline || bytes[position + 1] == 13 {
                position += bytes[position + 1] == 13 && position + 2 < bytes.count ? 3 : 2
            } else {
                return byte != Self.newline
            }
        }
        return false
    }

    /// The next word of the line, or nil at its end.
    mutating func word() -> Substring? {
        guard skipSpaces() else { return nil }
        let start = position
        while position < bytes.count, bytes[position] > 32 { position += 1 }
        return Substring(decoding: bytes[start..<position], as: UTF8.self)
    }

    /// Moves past a word if it comes next.
    mutating func skip(_ word: StaticString) -> Bool {
        guard skipSpaces() else { return false }
        let count = word.utf8CodeUnitCount
        guard position + count <= bytes.count, position + count == bytes.count || bytes[position + count] <= 32 else { return false }
        for index in 0..<count where bytes[position + index] != word.utf8Start[index] { return false }
        position += count
        return true
    }

    /// Moves past a single character if it comes next.
    mutating func skip(byte: UInt8) -> Bool {
        guard position < bytes.count, bytes[position] == byte else { return false }
        position += 1
        return true
    }

    /// Everything up to the end of the line.
    mutating func rest() -> String {
        guard skipSpaces() else { return "" }
        let start = position
        while position < bytes.count, bytes[position] != Self.newline { position += 1 }
        return String(decoding: bytes[start..<position], as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The next whole number of the line. What follows it stays.
    mutating func integer() -> Int? {
        guard skipSpaces() else { return nil }
        let start = position, isNegative = bytes[position] == UInt8(ascii: "-")
        if isNegative || bytes[position] == UInt8(ascii: "+") { position += 1 }
        var value = 0, digits = 0
        while position < bytes.count, case let digit = Int(bytes[position]) - 48, digit >= 0, digit <= 9 {
            // Nothing in a model needs more digits.
            if digits < 18 { value = value * 10 + digit }
            digits += 1
            position += 1
        }
        guard digits > 0 else {
            position = start
            return nil
        }
        return isNegative ? -value : value
    }

    /// The next number of the line. Nil when there is none, and zero for words such as "nan".
    mutating func number() -> Float? {
        guard skipSpaces() else { return nil }
        let start = position, isNegative = bytes[position] == UInt8(ascii: "-")
        if isNegative || bytes[position] == UInt8(ascii: "+") { position += 1 }
        var value = 0.0, exponent = 0, digits = 0
        func digit() -> Double? { position < bytes.count && bytes[position] >= 48 && bytes[position] <= 57 ? Double(bytes[position] - 48) : nil }
        while let next = digit() { (value, digits, position) = (value * 10 + next, digits + 1, position + 1) }
        if position < bytes.count, bytes[position] == UInt8(ascii: ".") {
            position += 1
            while let next = digit() { (value, digits, exponent, position) = (value * 10 + next, digits + 1, exponent - 1, position + 1) }
        }
        guard digits > 0 else {
            while position < bytes.count, bytes[position] > 32 { position += 1 }
            let word = String(decoding: bytes[start..<position], as: UTF8.self).lowercased()
            if word.contains("nan") || word.contains("inf") { return 0 }
            position = start
            return nil
        }
        if position < bytes.count, bytes[position] | 32 == UInt8(ascii: "e") {
            let before = position
            position += 1
            if let power = integer() { exponent += min(max(power, -400), 400) } else { position = before }
        }
        if exponent != 0 { value *= pow(10, Double(exponent)) }
        let result = Float(isNegative ? -value : value)
        return result.isFinite ? result : 0
    }
}
