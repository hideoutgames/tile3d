import CoreGraphics
import Testing
@testable import Tile3D

struct PanelTests {
    private let area = CGRect(x: 0, y: 0, width: 1100, height: 600)
    private let small = PanelLayout.Height(least: 170, ideal: 260), tall = PanelLayout.Height(least: 230, ideal: 460)

    private func frames(_ heights: [PanelLayout.Height], below panel: CGRect? = nil) -> [CGRect] {
        PanelLayout.frames(for: heights, width: 272, in: area, below: panel)
    }

    @Test func aPanelTakesTheCornerWhenItIsFree() {
        #expect(frames([small]) == [CGRect(x: 828, y: 0, width: 272, height: 260)])
    }

    @Test func panelsStandBelowEachOtherWhileThereIsRoom() {
        let result = frames([small], below: CGRect(x: 828, y: 0, width: 272, height: 300))
        #expect(result == [CGRect(x: 828, y: 312, width: 272, height: 260)])
        // The upper one gives way a little to fit into one column.
        let both = frames([tall, small])
        #expect(both[0] == CGRect(x: 828, y: 0, width: 272, height: 328))
        #expect(both[1] == CGRect(x: 828, y: 340, width: 272, height: 260))
    }

    /// Things in the library must not move away while the list of the scene below it grows.
    @Test func aGrowingPanelLeavesTheOneAboveInPlace() {
        for ideal in stride(from: CGFloat(170), through: 420, by: 50) {
            let both = frames([tall, PanelLayout.Height(least: 170, ideal: ideal)])
            #expect(both[0].minY == 0 && both[0].height >= 230 && both[1].height == min(ideal, 600 - 12 - 230))
        }
    }

    @Test func aPanelUsesTheRoomBelowTheMode() {
        let result = frames([tall, small], below: CGRect(x: 828, y: 0, width: 272, height: 400))
        #expect(result == [CGRect(x: 544, y: 0, width: 272, height: 460), CGRect(x: 828, y: 412, width: 272, height: 188)])
    }

    @Test func onlyAKeyboardAtTheBottomCounts() {
        let window = CGRect(x: 0, y: 0, width: 1180, height: 820)
        #expect(KeyboardGuardView.edge(of: CGRect(x: 0, y: 420, width: 1180, height: 400), in: window) == 420)
        #expect(KeyboardGuardView.edge(of: CGRect(x: -20, y: 420, width: 1366, height: 400), in: window) == 420)
        #expect(KeyboardGuardView.edge(of: CGRect(x: 0, y: 820, width: 1180, height: 400), in: window) == nil)
        #expect(KeyboardGuardView.edge(of: CGRect(x: 700, y: 300, width: 320, height: 260), in: window) == nil)
    }

    @Test func theKeyboardOnlyLiftsWhatItCovers() {
        let frame = CGRect(x: 800, y: 400, width: 272, height: 200)
        #expect(PanelLayout.lifted(frame, above: nil) == frame)
        #expect(PanelLayout.lifted(frame, above: 620) == frame)
        #expect(PanelLayout.lifted(frame, above: 340) == CGRect(x: 800, y: 140, width: 272, height: 200))
        #expect(PanelLayout.lifted(frame, above: 150) == CGRect(x: 800, y: 0, width: 272, height: 150))
    }

    @Test func aFullColumnStartsANewOne() {
        let result = frames([small, tall], below: CGRect(x: 828, y: 0, width: 272, height: 480))
        #expect(result.map(\.minX) == [544, 544])
        #expect(result[0].minY == 0 && result[1].maxY == 600)
    }

    @Test(arguments: [320.0, 420, 520, 700, 900]) func panelsNeverOverlapOrLeaveTheArea(height: Double) {
        let area = CGRect(x: 0, y: 0, width: 1000, height: height)
        let mode = CGRect(x: 728, y: 0, width: 272, height: 240)
        let result = PanelLayout.frames(for: [tall, small], width: 272, in: area, below: mode)
        #expect(result.allSatisfy { area.contains($0) && !$0.intersects(mode) })
        #expect(!result[0].intersects(result[1]))
    }
}
