import Foundation
import simd

/// A piece of a sheet that moves, such as water or fire. It shows several pictures of the same size one after another.
///
/// All of them are ordinary tiles on the sheet, so they are drawn like any other. The model shows the first one at rest,
/// and moving its texture to the place of another picture is all it takes to show that one instead.
nonisolated struct MovingTile: Codable, Identifiable, Equatable, Sendable {
    var id = UUID()
    /// The size of every picture in pixels, which is one whole tile or several.
    var width: Int
    var height: Int
    /// The top left pixel of every picture, in the order they are shown. Never empty.
    var frames: [PixelPoint]
    /// Pictures in a second.
    var rate = 8.0
    /// Goes back the way it came instead of starting over.
    var swings = false

    /// What the model shows at rest.
    var area: PixelRect { area(of: 0) }

    func area(of frame: Int) -> PixelRect { PixelRect(x: frames[frame].x, y: frames[frame].y, width: width, height: height) }

    /// How many pictures are shown before the first one comes again.
    var count: Int { swings ? max(frames.count * 2 - 2, 1) : frames.count }
    var duration: Double { Double(count) / rate }

    /// The picture that shows after some time.
    func frame(at seconds: Double) -> Int {
        let step = Int((seconds * rate).rounded(.down)) % count, forward = step < 0 ? step + count : step
        return forward < frames.count ? forward : count - forward
    }

    /// Whether two of them look the same, no matter what they are called in their projects.
    func isSame(as other: MovingTile) -> Bool {
        var other = other
        other.id = id
        return self == other
    }

    /// How far the texture of the model has to move to show a picture, in pixels.
    func offset(to frame: Int) -> SIMD2<Float> { SIMD2(Float(frames[frame].x - frames[0].x), Float(frames[frame].y - frames[0].y)) }
}
