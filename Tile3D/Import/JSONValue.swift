import Foundation

/// A value from a JSON file. What is missing, or of another kind than expected, is simply not there.
nonisolated struct JSONValue {
    private let value: Any?

    init?(_ data: Data) {
        guard let value = try? JSONSerialization.jsonObject(with: data) else { return nil }
        self.value = value
    }

    private init(value: Any?) { self.value = value }

    subscript(name: String) -> JSONValue { JSONValue(value: (value as? NSDictionary)?[name]) }

    subscript(index: Int?) -> JSONValue {
        guard let index, let list = value as? NSArray, index >= 0, index < list.count else { return JSONValue(value: nil) }
        return JSONValue(value: list[index])
    }

    var exists: Bool { value != nil && !(value is NSNull) }
    var count: Int { (value as? NSArray)?.count ?? 0 }
    var list: [JSONValue] { (value as? NSArray)?.map { JSONValue(value: $0) } ?? [] }
    var text: String? { value as? String }
    var number: Double? { (value as? NSNumber)?.doubleValue }
    var int: Int? { number.flatMap(Int.init(exactly:)) }
    var isTrue: Bool { (value as? NSNumber)?.boolValue ?? false }

    /// Exactly this many numbers, or nil.
    func floats(_ count: Int) -> [Float]? {
        guard let list = value as? NSArray, list.count == count else { return nil }
        let numbers = list.compactMap { ($0 as? NSNumber)?.floatValue }
        return numbers.count == count && numbers.allSatisfy(\.isFinite) ? numbers : nil
    }
}
