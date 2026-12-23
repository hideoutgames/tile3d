import CoreGraphics
import simd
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

    /// Export mode with nothing else open, with the scene beside or below the panel, and in portrait.
    @Test func picturesUseTheRoomBetweenThePanels() {
        let space = CGRect(x: 28, y: 100, width: 1154, height: 700), corner = CGRect(x: 1114, y: 738, width: 96, height: 96)
        let panel = CGRect(x: 886, y: 94, width: 312, height: 560)
        func place(_ aspect: CGFloat, _ others: [CGRect]) -> CGRect { PicturePlace.largest(aspect: aspect, in: space, around: others, gap: 20) }
        #expect(place(1, [panel, corner]) == CGRect(x: 97, y: 100, width: 700, height: 700))
        // The scene stands beside the panel, so a wide picture goes below it, where it is larger.
        let scene = CGRect(x: 602, y: 94, width: 272, height: 236)
        let square = place(1, [panel, corner, scene]), wide = place(16 / 9, [panel, corner, scene])
        #expect(square.maxX <= scene.minX - 20 && square.width == 554)
        #expect(wide.minY >= scene.maxY + 20 && wide.width > 554 && wide.maxX <= panel.minX - 20)
        for picture in [square, wide] {
            #expect(space.contains(picture))
            for panel in [panel, corner, scene] { #expect(!picture.intersects(panel)) }
        }
        #expect(PicturePlace.largest(aspect: 1, in: CGRect(x: 0, y: 0, width: 30, height: 30), around: [], gap: 20) == .zero)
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

    /// Panels in one column leave the model where it is. A second column would cover it.
    @Test func theModelMovesAsideForASecondColumn() {
        let size = CGSize(width: 1180, height: 820)
        let first = CGRect(x: 890, y: 94, width: 272, height: 360), below = CGRect(x: 890, y: 466, width: 272, height: 220), second = CGRect(x: 606, y: 94, width: 272, height: 460)
        #expect(PanelLayout.aside(for: [first, below], in: size) == 0)
        let aside = PanelLayout.aside(for: [first, below, second], in: size), middle = (1 + CGFloat(aside)) / 2 * size.width
        #expect(abs(middle - (90 + second.minX) / 2) < 0.5)
        #expect(PanelLayout.aside(for: [], in: size) == 0 && PanelLayout.aside(for: [second], in: .zero) == 0)
        // The whole model fits into the narrow part that is left.
        var camera = OrbitCamera()
        camera.frame((SIMD3(-3, 0, -3), SIMD3(3, 4, 3)))
        (camera.offset.x, camera.coveredWidth) = (aside, abs(aside))
        for x in [Float(-3), 3] { for y in [Float(0), 4] { for z in [Float(-3), 3] {
            let place = camera.project(SIMD3(x, y, z), in: size)!
            #expect(place.x > 60 && place.x < second.minX + 20, "\(place)")
        } } }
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
