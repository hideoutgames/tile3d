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

    @Test func otherwiseTheRowIsInTheMiddle() {
        #expect(SteadyBar.start(of: [100, 100], steady: nil, in: 412) == 100)
    }
}
