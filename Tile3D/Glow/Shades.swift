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
        self.init(connectedTo: [place], inside: region, of: image.bounds) { x, y in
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

    /// Everything that belongs together in any way and is connected with one of the first pixels. Nil when none of them belongs to it.
    init?(connectedTo starts: [PixelPoint], inside region: PixelRegion, of bounds: PixelRect, where belongs: (Int, Int) -> Bool) {
        let area = region.area.intersection(bounds)
        var bits = [Bool](repeating: false, count: area.width * area.height), queue: [PixelPoint] = []
        func add(_ x: Int, _ y: Int) {
            guard let place = region.place(x, y), area.contains(place.x, place.y) else { return }
            let index = (place.y - area.y) * area.width + place.x - area.x
            guard !bits[index], belongs(place.x, place.y) else { return }
            bits[index] = true
            queue.append(place)
        }
        for start in starts { add(start.x, start.y) }
        while let next = queue.popLast() {
            for (x, y) in [(next.x + 1, next.y), (next.x - 1, next.y), (next.x, next.y + 1), (next.x, next.y - 1)] { add(x, y) }
        }
        self.init(area, bits: bits)
    }
}
