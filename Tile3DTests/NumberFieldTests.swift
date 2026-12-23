import Testing
@testable import Tile3D

struct NumberFieldTests {
    private func typed(_ keys: [NumberEntry.Key], after text: String = "1.25") -> String {
        var entry = NumberEntry(text: text)
        keys.forEach { entry.type($0) }
        return entry.text
    }

    @Test func theFirstKeyReplacesTheNumber() {
        let point = NumberEntry.separator
        #expect(typed([.digit(4)]) == "4" && typed([.digit(4), .digit(2)]) == "42" && typed([]) == "1.25")
        #expect(typed([.delete]) == "" && typed([.delete, .delete, .digit(7)]) == "7")
        #expect(typed([.digit(0), .separator, .digit(0), .digit(5)]) == "0\(point)05")
        // A number that begins with a point gets its zero, and never a second point.
        #expect(typed([.separator, .digit(5), .separator, .digit(2)]) == "0\(point)52")
        #expect(typed([.digit(0), .digit(0), .digit(3)]) == "3")
        #expect(typed(Array(repeating: .digit(9), count: 20)).count == 8)
        #expect(typed([.done]) == "1.25")
    }
}
