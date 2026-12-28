import Foundation
import simd

/// Where a sheet shines, and how much light every part of it gives off.
nonisolated struct SheetLight: Sendable {
    /// The light of whatever one tile of the model shows.
    struct Part: Equatable {
        /// Linear, added up over all pixels.
        var color: SIMD3<Float>
        /// The place on the sheet that most of it comes from.
        var middle: SIMD2<Float>
        /// How many pixels shine.
        var count: Float
        /// How most of it moves.
        var motion: LightMotion?
    }

    private let colors: PixelImage
    private let glow: PixelImage
    private let tileSize: Int
    private let columns: Int
    /// Which tiles shine at all, row by row.
    private let shines: [Bool]
    private let moving: [MovingTile]

    init?(_ sheet: Sheet) {
        guard let glow = sheet.glow?.image else { return nil }
        (colors, self.glow, moving) = (sheet.composite, glow, sheet.moving)
        let size = max(sheet.tileSize, 1), columns = (glow.width + size - 1) / size, width = glow.width
        var shines = [Bool](repeating: false, count: columns * ((glow.height + size - 1) / size))
        glow.pixels.withUnsafeBufferPointer { pixels in
            for index in pixels.indices where pixels[index].a > 0 { shines[index / width / size * columns + index % width / size] = true }
        }
        // Something that moves shines as soon as one of its pictures does, even when the first one is dark.
        for tile in sheet.moving {
            let places = tile.areas.map { sheet.tiles(in: $0).map { $0.y * columns + $0.x }.filter(shines.indices.contains) }
            if places.contains(where: { $0.contains { shines[$0] } }) { for place in places[0] { shines[place] = true } }
        }
        (tileSize, self.columns, self.shines) = (size, columns, shines)
    }

    /// Whether a face shows a tile that shines. This is asked for every face, so it does not look at single pixels.
    func isClose(to face: Face) -> Bool {
        var x = face.uv.evenHalf, y = face.uv.oddHalf
        if face.corners.w < 0 { (x.w, y.w) = (x.z, y.z) }
        let size = Float(tileSize), rows = shines.count / columns
        func tile(_ place: Float, _ count: Int) -> Int { min(max(Int((place / size).rounded(.down)), 0), count - 1) }
        let left = tile(x.min() + 0.01, columns), right = max(tile(x.max() - 0.01, columns), left)
        let top = tile(y.min() + 0.01, rows), bottom = max(tile(y.max() - 0.01, rows), top)
        for row in top...bottom { for column in left...right where shines[row * columns + column] { return true } }
        return false
    }

    /// Nil when nothing in an area shines.
    ///
    /// Something that moves gets the average of all its pictures, so that a fire lights the room without flickering.
    func part(_ area: PixelRect) -> Part? {
        var result = Part(color: .zero, middle: .zero, count: 0), total: Float = 0, shares = [Float](repeating: 0, count: LightMotion.all.count + 1)
        let motion = moving.first { $0.area.intersection(area) == area }, frames = motion?.frames.count ?? 1
        for frame in 0..<frames {
            let offset = motion?.offset(to: frame) ?? .zero, inside = area.moved(x: Int(offset.x), y: Int(offset.y)).intersection(glow.bounds)
            for y in inside.y..<max(inside.maxY, inside.y) {
                for x in inside.x..<max(inside.maxX, inside.x) {
                    let glow = glow.pixels[y * glow.width + x]
                    guard glow.a > 0 else { continue }
                    let light = colors.pixels[y * self.glow.width + x].glowing(glow.a).light, weight = light.sum()
                    shares[glow.lightMotion?.number ?? 0] += weight
                    result.color += light
                    result.middle += (SIMD2(Float(x), Float(y)) + 0.5 - offset) * weight
                    result.count += 1
                    total += weight
                }
            }
        }
        guard total > 0 else { return nil }
        let most = shares.indices.max { shares[$0] < shares[$1] }!
        return Part(color: result.color / Float(frames), middle: result.middle / total, count: result.count / Float(frames), motion: LightMotion(number: most))
    }
}
