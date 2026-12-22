import Testing
@testable import Tile3D

struct PixelTests {
    private let red = RGBA(r: 255, g: 0, b: 0, a: 255)

    @Test func linesHaveNoGaps() {
        let points = PixelImage.line(from: PixelPoint(x: 0, y: 0), to: PixelPoint(x: 7, y: -3))
        #expect(points.count == 8)
        for (a, b) in zip(points, points.dropFirst()) { #expect(abs(a.x - b.x) <= 1 && abs(a.y - b.y) <= 1) }
    }

    @Test func freehandCornersAreRemoved() {
        let stairs = [PixelPoint(x: 0, y: 0), PixelPoint(x: 1, y: 0), PixelPoint(x: 1, y: 1), PixelPoint(x: 2, y: 1), PixelPoint(x: 2, y: 2)]
        #expect(PixelImage.withoutCorners(stairs) == [PixelPoint(x: 0, y: 0), PixelPoint(x: 1, y: 1), PixelPoint(x: 2, y: 2)])
    }

    @Test func fillStopsAtOtherColorsAndAreaEdges() {
        var image = PixelImage(width: 8, height: 8)
        for y in 0..<8 { image[3, y] = .black }
        image.fill(from: PixelPoint(x: 0, y: 0), with: red, in: PixelRect(x: 0, y: 0, width: 8, height: 4))
        #expect(image[2, 3] == red)
        #expect(image[2, 4] == .clear)
        #expect(image[4, 0] == .clear)
        #expect(image[3, 0] == .black)
    }

    @Test func translucentStrokesDoNotBuildUp() {
        let base = PixelImage(width: 4, height: 1, fill: .white)
        var image = base
        let ink = RGBA(r: 0, g: 0, b: 0, a: 128)
        image.draw([PixelPoint(x: 1, y: 0)], size: 1, color: ink, over: base, in: base.bounds)
        let once = image[1, 0]
        image.draw([PixelPoint(x: 1, y: 0)], size: 1, color: ink, over: base, in: base.bounds)
        #expect(image[1, 0] == once)
    }

    @Test func brushesStayInsideTheArea() {
        let base = PixelImage(width: 8, height: 8)
        var image = base
        image.draw([PixelPoint(x: 0, y: 0), PixelPoint(x: 3, y: 3)], size: 5, color: red, over: base, in: PixelRect(x: 0, y: 0, width: 4, height: 4))
        #expect(image[3, 3] == red)
        #expect(image[4, 3] == .clear)
        #expect(image[3, 4] == .clear)
    }

    @Test func turningFourTimesChangesNothing() {
        var image = PixelImage(width: 3, height: 2)
        image[0, 0] = red
        #expect(image.turned[1, 0] == red)
        #expect(image.turned.turned.turned.turned.pixels == image.pixels)
    }

    @Test func ellipseIsSymmetric() {
        let points = Set(PixelImage.outline(of: .ellipse, from: PixelPoint(x: 0, y: 0), to: PixelPoint(x: 8, y: 6), filled: false))
        for point in points {
            #expect(points.contains(PixelPoint(x: 8 - point.x, y: point.y)))
            #expect(points.contains(PixelPoint(x: point.x, y: 6 - point.y)))
        }
    }

    @Test func spacingBetweenTilesIsRemoved() {
        var image = PixelImage(width: 5, height: 2, fill: .black)
        image[3, 0] = red
        let packed = image.removingSpacing(1, tileSize: 2)
        #expect(packed.width == 4 && packed.height == 2)
        #expect(packed[2, 0] == red)
    }
}
