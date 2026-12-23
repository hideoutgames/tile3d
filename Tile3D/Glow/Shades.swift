import Foundation
import simd

nonisolated extension PixelMask {
    /// How different two colors may be and still be shades of the same thing, such as the rings of light in the glass of a lamp.
    /// The wood around a window or the stone around a crystal is farther away.
    private static let likeness: Float = 0.12

    /// The connected pixels that look like one thing: the color at the start, and everything close to it that is a shade of it.
    init?(connectedShadesOf start: PixelPoint, in image: PixelImage, region: PixelRegion) {
        guard let place = region.place(start.x, start.y), image[place.x, place.y].a > 0 else { return nil }
        let color = image[place.x, place.y], lab = color.lab
        // Pixel art repeats few colors many times.
        var known: [RGBA: Bool] = [color: true]
        self.init(connectedTo: place, inside: region, of: image.bounds) { x, y in
            let other = image[x, y]
            if let answer = known[other] { return answer }
            let answer = other.a > 0 && simd_distance(other.lab, lab) <= Self.likeness
            known[other] = answer
            return answer
        }
    }

    /// The same thing in another picture of something that moves: everything with the colors of these pixels, and every shade of the first one.
    func found(in area: PixelRect, of image: PixelImage, like first: RGBA) -> PixelMask? {
        let area = area.intersection(image.bounds), lab = first.lab
        guard !area.isEmpty else { return nil }
        var known: [RGBA: Bool] = [:]
        for point in points { known[image[point.x, point.y]] = true }
        var bits: [Bool] = []
        for y in area.y..<area.maxY {
            for x in area.x..<area.maxX {
                let color = image[x, y], answer = known[color] ?? (color.a > 0 && simd_distance(color.lab, lab) <= Self.likeness)
                known[color] = answer
                bits.append(answer)
            }
        }
        return PixelMask(area, bits: bits)
    }

    /// The connected pixels that belong together in any way.
    init?(connectedTo start: PixelPoint, inside region: PixelRegion, of bounds: PixelRect, where belongs: (Int, Int) -> Bool) {
        let area = region.area.intersection(bounds)
        guard let start = region.place(start.x, start.y), area.contains(start.x, start.y), belongs(start.x, start.y) else { return nil }
        var bits = [Bool](repeating: false, count: area.width * area.height), queue = [start]
        bits[(start.y - area.y) * area.width + start.x - area.x] = true
        while let next = queue.popLast() {
            for (x, y) in [(next.x + 1, next.y), (next.x - 1, next.y), (next.x, next.y + 1), (next.x, next.y - 1)] {
                guard let place = region.place(x, y), area.contains(place.x, place.y) else { continue }
                let index = (place.y - area.y) * area.width + place.x - area.x
                guard !bits[index], belongs(place.x, place.y) else { continue }
                bits[index] = true
                queue.append(place)
            }
        }
        self.init(area, bits: bits)
    }
}
