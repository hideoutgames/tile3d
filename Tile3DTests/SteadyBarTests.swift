import CoreGraphics
import Testing
@testable import Tile3D

/// The picker stays where it is while actions come and go beside it.
struct SteadyBarTests {
    @Test func theSteadyPartStaysInTheMiddle() {
        let before = SteadyBar.start(of: [94, 350, 57], steady: 1, in: 1162), after = SteadyBar.start(of: [94, 350, 57, 194], steady: 1, in: 1162)
        #expect(before == after)
        #expect(before + 94 + SteadyBar.spacing + 175 == 581)
    }

    @Test func itOnlyGivesWayAsFarAsItMust() {
        let widths: [CGFloat] = [94, 350, 57, 194], total = 695 + SteadyBar.spacing * 3
        #expect(SteadyBar.start(of: widths, steady: 1, in: 802) == 802 - total)
        #expect(SteadyBar.start(of: widths, steady: 1, in: 500) == 0)
    }

    /// The handles stand at the beginning, and nothing goes there.
    @Test func itKeepsOutOfTheWayOfOthers() {
        func start(_ widths: [CGFloat], in width: CGFloat) -> CGFloat { SteadyBar.start(of: widths, steady: 1, in: width, leading: 222, before: 180) }
        // With enough room, nothing is different.
        #expect(start([100, 322, 52], in: 1162) == SteadyBar.start(of: [100, 322, 52], steady: 1, in: 1162))
        // Without it, the steady part is in the same place, however much comes before it.
        #expect(start([100, 191, 52], in: 802) + 100 == start([180, 191, 52], in: 802) + 180 && start([180, 191, 52], in: 802) == 222)
        #expect(SteadyBar.place(of: 191, in: 802, leading: 222, before: 180) == 414 && SteadyBar.place(of: 322, in: 1162, leading: 222, before: 180) == 420)
        #expect(start([180, 191, 94, 52], in: 802) == 222 && start([180, 191, 194, 52], in: 802) == 222)
    }

    @Test func otherwiseTheRowIsInTheMiddle() {
        #expect(SteadyBar.start(of: [100, 100], steady: nil, in: 412) == 100)
    }

    /// Small windows get more rows. The steady part stays at the bottom, and what stood before it goes above.
    @Test func rowsBreakWhereTheWindowEnds() {
        let widths: [CGFloat] = [180, 192, 52, 200]
        #expect(SteadyBar.rows(of: widths, steady: 1, in: 660) == [[0, 1, 2, 3]])
        #expect(SteadyBar.rows(of: widths, steady: 1, in: 480) == [[1, 2, 3], [0]])
        #expect(SteadyBar.rows(of: widths, steady: 1, in: 400) == [[1, 2], [0, 3]])
        #expect(SteadyBar.rows(of: widths, steady: 1, in: 350) == [[1, 2], [3], [0]])
        #expect(SteadyBar.rows(of: widths, steady: nil, in: 400) == [[0, 1], [2, 3]])
        #expect(SteadyBar.rows(of: [500], steady: nil, in: 400) == [[0]] && SteadyBar.rows(of: [], steady: nil, in: 400) == [[]])
    }
}
