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
    var rate = usualRate
    /// Goes back the way it came instead of starting over.
    var swings = false
    /// The ready made motion that the pictures come from. They follow when the first one changes. Nil once somebody has drawn them.
    var motion: TileMotion?
    /// Where a flow goes.
    var way: TileWay?
    /// Places that were free before they got a picture. They are free again when the tile stops moving.
    var added: [PixelPoint] = []

    static let rates = 1.0...24.0
    /// For pictures that somebody drew.
    static let usualRate = 8.0

    /// What the model shows at rest.
    var area: PixelRect { area(of: 0) }
    var areas: [PixelRect] { frames.indices.map(area) }

    func area(of frame: Int) -> PixelRect { PixelRect(x: frames[frame].x, y: frames[frame].y, width: width, height: height) }

    /// How many pictures are shown before the first one comes again.
    var count: Int { swings ? max(frames.count * 2 - 2, 1) : frames.count }
    var duration: Double { Double(count) / rate }

    /// The picture that shows after some time.
    func frame(at seconds: Double) -> Int { frame(atStep: Int((seconds * rate).rounded(.down))) }

    /// The picture that shows after so many changes.
    func frame(atStep step: Int) -> Int {
        let rest = step % count, forward = rest < 0 ? rest + count : rest
        return forward < frames.count ? forward : count - forward
    }

    /// When the next picture takes over.
    func nextChange(after seconds: Double) -> Double { ((seconds * rate).rounded(.down) + 1) / rate }

    /// Whether two of them look the same, no matter what they are called in their projects.
    func isSame(as other: MovingTile) -> Bool {
        var other = other
        other.id = id
        return self == other
    }

    /// How far all other pictures are away from the first one.
    var ways: [PixelPoint] { frames.dropFirst().map(frames[0].way) }

    /// How far the texture of the model has to move to show a picture, in pixels.
    func offset(to frame: Int) -> SIMD2<Float> { SIMD2(Float(frames[frame].x - frames[0].x), Float(frames[frame].y - frames[0].y)) }

    /// What is left of it on a smaller sheet. Pictures that are cut off have nothing to show, and a single one does not move.
    func cut(toWidth sheetWidth: Int, height sheetHeight: Int) -> MovingTile? {
        var tile = self
        func isInside(_ place: PixelPoint) -> Bool { place.x + width <= sheetWidth && place.y + height <= sheetHeight }
        tile.frames = frames.filter(isInside)
        tile.added = added.filter(isInside)
        if tile.frames.count < frames.count { tile.motion = nil }
        return tile.frames.count > 1 ? tile : nil
    }
}

nonisolated extension MovingTile {
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        width = try container.decode(Int.self, forKey: .width)
        height = try container.decode(Int.self, forKey: .height)
        frames = try container.decode([PixelPoint].self, forKey: .frames)
        guard !frames.isEmpty, width > 0, height > 0 else { throw CocoaError(.fileReadCorruptFile) }
        let rate = try container.decode(Double.self, forKey: .rate)
        self.rate = rate.isFinite ? min(max(rate, Self.rates.lowerBound), Self.rates.upperBound) : Self.usualRate
        swings = try container.decode(Bool.self, forKey: .swings)
        // A motion that this version does not know leaves its pictures behind.
        motion = try? container.decodeIfPresent(TileMotion.self, forKey: .motion)
        way = try? container.decodeIfPresent(TileWay.self, forKey: .way)
        added = try container.decodeIfPresent([PixelPoint].self, forKey: .added) ?? []
    }
}
