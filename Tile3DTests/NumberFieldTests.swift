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

    @Test func numbersCanGoBelowZero() {
        let point = NumberEntry.separator
        // The one that was there turns around, and one that is typed after that stays below zero.
        #expect(typed([.sign], after: "3") == "-3" && typed([.sign, .sign], after: "3") == "3" && typed([.sign], after: "-3") == "3")
        #expect(typed([.sign, .digit(5)], after: "3") == "-5" && typed([.digit(5), .sign], after: "3") == "-5" && typed([.sign, .separator, .digit(5)], after: "3") == "-0\(point)5")
        #expect(typed([.digit(5)], after: "-3") == "5" && typed([.sign, .digit(0), .digit(7)], after: "3") == "-7")
        #expect(typed([.sign, .delete], after: "3") == "" && Fraction.read("-") == nil && Fraction.read("-0\(point)5") == -0.5)
        #expect(typed([.sign, .digit(2)], after: "Mixed") == "-2" && typed([.digit(2)], after: "Mixed") == "2" && typed([.delete], after: "Mixed") == "")
    }
}
