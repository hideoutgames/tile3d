import CoreGraphics
import Testing
@testable import Tile3D

struct LaunchTests {
    /// Areas that the system gives for the name and the buttons, measured on an 11 inch iPad.
    private let landscape = LaunchLayout(title: CGRect(x: 230, y: 26, width: 750, height: 361), in: CGSize(width: 1210, height: 834))
    private let portrait = LaunchLayout(title: CGRect(x: 42, y: 26, width: 750, height: 540), in: CGSize(width: 834, height: 1210))

    private func frames(_ layout: LaunchLayout) -> [CGRect] {
        layout.islands.map { CGRect(x: $0.center.x - $0.size / 2, y: $0.center.y - $0.size / 2, width: $0.size, height: $0.size) }
    }

    @Test func islandsStayApartAndOnScreen() {
        for (layout, size) in [(landscape, CGSize(width: 1210, height: 834)), (portrait, CGSize(width: 834, height: 1210))] {
            let frames = frames(layout)
            #expect(frames.count > 1)
            for (index, frame) in frames.enumerated() {
                #expect(CGRect(origin: .zero, size: size).contains(frame))
                for other in frames.dropFirst(index + 1) { #expect(!frame.intersects(other)) }
            }
        }
    }

    @Test func nothingCoversTheName() {
        for (layout, name) in [(landscape, CGRect(x: 250, y: 127, width: 230, height: 95)), (portrait, CGRect(x: 62, y: 215, width: 230, height: 90))] {
            for frame in frames(layout) { #expect(!frame.intersects(name)) }
        }
    }

    @Test func smallWindowsShowOneIslandOrNone() {
        #expect(LaunchLayout(title: .zero, in: .zero).islands.isEmpty)
        #expect(LaunchLayout(title: CGRect(x: 0, y: 26, width: 375, height: 200), in: CGSize(width: 375, height: 500)).islands.isEmpty)
        #expect(LaunchLayout(title: CGRect(x: 0, y: 26, width: 375, height: 460), in: CGSize(width: 375, height: 900)).islands.map(\.scene) == [.cottage])
    }
}
