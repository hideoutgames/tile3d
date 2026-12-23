import CoreGraphics
import Foundation
import ImageIO
import simd

/// What the import has to know about pictures.
nonisolated extension PixelImage {
    /// Reads a picture from a file. Huge ones come in smaller, because they would fill the memory otherwise.
    init?(importing data: Data, limit: Int) {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), let notes = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = notes[kCGImagePropertyPixelWidth] as? Int, let height = notes[kCGImagePropertyPixelHeight] as? Int, width > 0, height > 0 else { return nil }
        guard max(width, height) > limit else {
            self.init(data: data)
            return
        }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: limit]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        self.init(image)
    }

    /// The size of the plain squares that the whole picture is made of, which is 1 by 1 for most.
    var plainSquare: PixelSize {
        func divisor(_ a: Int, _ b: Int) -> Int { b == 0 ? a : divisor(b, a % b) }
        var across = width, down = height
        pixels.withUnsafeBufferPointer { pixels in
            func differs(_ a: Int, _ b: Int) -> Bool { pixels[a] != pixels[b] && (pixels[a].a > 0 || pixels[b].a > 0) }
            for y in 0..<height where across > 1 || down > 1 {
                let isBorder = y % down == 0, row = y * width
                for x in 0..<width {
                    if x % across != 0, differs(row + x, row + x - 1) { across = divisor(across, x) }
                    if !isBorder, y % down != 0, differs(row + x, row + x - width) { down = divisor(down, y) }
                }
            }
        }
        return PixelSize(width: across, height: down)
    }

    /// Every plain square becomes one pixel, as long as there is enough left for a tile. Smaller pictures were drawn that way.
    func shrunk(by side: Int) -> PixelImage {
        guard let side = (2...max(side, 2)).reversed().first(where: { side % $0 == 0 && min(width, height) / $0 >= 16 }) else { return self }
        let columns = width / side, rows = height / side
        return PixelImage(width: columns, height: rows, pixels: (0..<columns * rows).map { pixels[$0 / columns * side * width + $0 % columns * side] })
    }

    /// Small pictures and those with few colors were drawn pixel by pixel.
    var isPixelArt: Bool {
        if max(width, height) <= 128 { return true }
        var seen: Set<RGBA> = [], last = RGBA.clear
        for pixel in pixels where pixel != last {
            last = pixel
            if seen.insert(pixel).inserted, seen.count > 256 { return false }
        }
        return true
    }

    /// Makes a picture smaller whose longer side is above a limit.
    func fitted(into limit: Int) -> PixelImage {
        let longest = max(width, height)
        guard longest > limit else { return self }
        let size = CGSize(width: max(width * limit / longest, 1), height: max(height * limit / longest, 1))
        guard let context = CGContext(
            data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return self }
        context.interpolationQuality = .high
        context.draw(cgImage, in: CGRect(origin: .zero, size: size))
        return context.makeImage().map(PixelImage.init) ?? self
    }

    /// The pixel at a place from 0 to 1. The picture repeats beyond that.
    func pixel(at uv: SIMD2<Float>) -> RGBA {
        let place = (uv - uv.rounded(.down)) * SIMD2(Float(width), Float(height))
        return self[min(Int(place.x), width - 1), min(Int(place.y), height - 1)]
    }

    /// Colors that stand for all others, for pictures with thousands of them. The most frequent come first.
    func typicalColors(limit: Int) -> [RGBA] {
        var counts: [UInt32: (count: Int, sum: SIMD3<Int>)] = [:]
        for pixel in pixels where pixel.a > 127 {
            let key = UInt32(pixel.r >> 4) << 8 | UInt32(pixel.g >> 4) << 4 | UInt32(pixel.b >> 4)
            let old = counts[key] ?? (0, .zero)
            counts[key] = (old.count + 1, old.sum &+ SIMD3(Int(pixel.r), Int(pixel.g), Int(pixel.b)))
        }
        var result: [(color: RGBA, lab: SIMD3<Float>)] = []
        for (_, found) in counts.sorted(by: { ($1.value.count, $0.key) < ($0.value.count, $1.key) }) {
            let color = RGBA(r: UInt8(found.sum.x / found.count), g: UInt8(found.sum.y / found.count), b: UInt8(found.sum.z / found.count), a: 255), lab = color.lab
            if result.allSatisfy({ simd_distance($0.lab, lab) > 0.05 }) { result.append((color, lab)) }
            if result.count == limit { break }
        }
        return result.map(\.color)
    }
}

nonisolated extension RGBA {
    /// The same hue, as bright as it can be.
    var full: RGBA {
        let most = Float(max(brightest, 1))
        return RGBA(shown: SIMD4(Float(r) / most, Float(g) / most, Float(b) / most, 1))
    }
}

nonisolated extension Sheet {
    /// One tile for every color, row by row.
    static func plain(_ colors: [RGBA], columns: Int, name: String) -> Sheet {
        let tile = 16, rows = max((colors.count + columns - 1) / columns, 1), width = columns * tile
        let pixels = (0..<width * rows * tile).map { place in
            let number = place / width / tile * columns + place % width / tile
            return number < colors.count ? colors[number] : .clear
        }
        return Sheet(name: name, image: PixelImage(width: width, height: rows * tile, pixels: pixels), tileSize: tile)
    }
}

nonisolated extension Face {
    /// Visits every pixel of the sheet that the face shows, and those that touch its sides.
    func forEachPixel(in bounds: PixelRect, _ body: (Int, Int) -> Void) {
        let area = pixelArea.intersection(bounds), corners = (0..<count).map { uv(at: $0) }
        let turn = corners.indices.reduce(Float.zero) { $0 + cross(corners[$1], corners[($1 + 1) % count]).z }
        let sides = corners.indices.compactMap { index -> (at: SIMD2<Float>, inward: SIMD2<Float>)? in
            let way = corners[(index + 1) % count] - corners[index], length = simd_length(way)
            return length > 1e-4 && abs(turn) > 1e-3 ? (corners[index], SIMD2(-way.y, way.x) / length * (turn > 0 ? 1 : -1)) : nil
        }
        for y in area.y..<max(area.maxY, area.y) {
            for x in area.x..<max(area.maxX, area.x) {
                let middle = SIMD2(Float(x) + 0.5, Float(y) + 0.5)
                if sides.allSatisfy({ dot(middle - $0.at, $0.inward) > -0.75 }) { body(x, y) }
            }
        }
    }
}

nonisolated extension ImportScene.Part {
    /// The points that some polygon has as a corner, in order.
    var usedPoints: [Int] {
        var isUsed = [Bool](repeating: false, count: points.count)
        for polygon in polygons { for corner in corners[Int(polygon.start)..<Int(polygon.start + polygon.count)] { isUsed[Int(corner.point)] = true } }
        return points.indices.filter { isUsed[$0] }
    }

    /// The space on the picture that a polygon shows.
    func area(of polygon: ImportScene.Polygon) -> (low: SIMD2<Float>, high: SIMD2<Float>) {
        var low = SIMD2<Float>(repeating: .infinity), high = -low
        for corner in corners[Int(polygon.start)..<Int(polygon.start + polygon.count)] { (low, high) = (simd_min(low, corner.uv), simd_max(high, corner.uv)) }
        return (low, high)
    }

    /// Whether all corners of a polygon have the same color.
    func isEven(_ polygon: ImportScene.Polygon) -> Bool {
        let first = corners[Int(polygon.start)].color
        return corners[Int(polygon.start)..<Int(polygon.start + polygon.count)].allSatisfy { corner in
            corner.color == first || abs(Int(corner.color.r) - Int(first.r)) + abs(Int(corner.color.g) - Int(first.g)) + abs(Int(corner.color.b) - Int(first.b)) < 6
        }
    }
}
