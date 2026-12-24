import Testing
@testable import Tile3D

struct NarrowestCutTests {
    /// What a division costs: everything that is cut, and everything that ends up where it does not belong.
    private func cost(_ side: [Bool], _ pull: [Float], _ links: [(a: Int, b: Int, strength: Float)]) -> Float {
        let cut = links.filter { side[$0.a] != side[$0.b] }.reduce(0) { $0 + $1.strength }
        return zip(side, pull).reduce(cut) { $1.0 == ($1.1 > 0) ? $0 : $0 + abs($1.1) }
    }

    @Test func aChainBreaksAtItsWeakestLink() {
        var cut = NarrowestCut(pull: [9, 0, 0, 0, -9], links: [(0, 1, 3), (1, 2, 1), (2, 3, 2), (3, 4, 3)])
        #expect(cut.solve() == [true, true, false, false, false])
    }

    @Test func whatHangsOnNothingStaysWithTheOthers() {
        var cut = NarrowestCut(pull: [1, 0, 0], links: [(0, 1, 1)])
        #expect(cut.solve() == [true, true, false])
        var nothing = NarrowestCut(pull: [], links: [])
        #expect(nothing.solve().isEmpty)
    }

    @Test func noOtherDivisionCostsLess() {
        var dice = Dice(7)
        for _ in 0..<300 {
            let count = dice.roll(3...9)
            var pull = (0..<count).map { _ in dice.roll(0...1) == 0 ? 0 : Float(dice.roll(-50...50)) / 10 }, links: [(a: Int, b: Int, strength: Float)] = []
            (pull[0], pull[1]) = (100, -100)
            for a in 0..<count { for b in a + 1..<count where dice.roll(0...2) == 0 { links.append((a, b, Float(dice.roll(0...60)) / 10)) } }
            var cut = NarrowestCut(pull: pull, links: links)
            let least = (0..<1 << count).map { bits in cost((0..<count).map { bits >> $0 & 1 == 1 }, pull, links) }.min()!
            #expect(cost(cut.solve(), pull, links) < least + 0.02)
        }
    }
}
