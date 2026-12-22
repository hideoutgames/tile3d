import Foundation

nonisolated enum PixelShape: String, CaseIterable, Sendable { case line, rectangle, ellipse }

/// Drawing operations on a bitmap. Every one of them stays inside `area`.
nonisolated extension PixelImage {
    /// All pixels on a straight line, both ends included.
    static func line(from a: PixelPoint, to b: PixelPoint) -> [PixelPoint] {
        var points: [PixelPoint] = []
        var x = a.x, y = a.y
        let dx = abs(b.x - a.x), dy = -abs(b.y - a.y)
        let sx = a.x < b.x ? 1 : -1, sy = a.y < b.y ? 1 : -1
        var error = dx + dy
        while true {
            points.append(PixelPoint(x: x, y: y))
            if x == b.x && y == b.y { return points }
            let double = 2 * error
            if double >= dy { error += dy; x += sx }
            if double <= dx { error += dx; y += sy }
        }
    }

    /// Removes the corner pixels that make a thin freehand line look thick.
    static func withoutCorners(_ points: [PixelPoint]) -> [PixelPoint] {
        var result: [PixelPoint] = []
        for point in points where result.last != point {
            if result.count >= 2 {
                let before = result[result.count - 2], corner = result[result.count - 1]
                let isCorner = (before.x == corner.x || before.y == corner.y) && (point.x == corner.x || point.y == corner.y)
                    && before.x != point.x && before.y != point.y
                if isCorner { result.removeLast() }
            }
            result.append(point)
        }
        return result
    }

    static func outline(of shape: PixelShape, from a: PixelPoint, to b: PixelPoint, filled: Bool) -> [PixelPoint] {
        let rect = PixelRect(from: a, to: b)
        switch shape {
        case .line:
            return line(from: a, to: b)
        case .rectangle:
            return points(in: rect) { x, y in filled || x == rect.x || y == rect.y || x == rect.maxX - 1 || y == rect.maxY - 1 }
        case .ellipse:
            let rx = Double(rect.width) / 2, ry = Double(rect.height) / 2
            func isInside(_ x: Int, _ y: Int) -> Bool {
                let dx = (Double(x - rect.x) + 0.5 - rx) / rx, dy = (Double(y - rect.y) + 0.5 - ry) / ry
                return dx * dx + dy * dy <= 1
            }
            return points(in: rect) { x, y in
                guard isInside(x, y) else { return false }
                return filled || !isInside(x - 1, y) || !isInside(x + 1, y) || !isInside(x, y - 1) || !isInside(x, y + 1)
            }
        }
    }

    private static func points(in rect: PixelRect, where isIncluded: (Int, Int) -> Bool) -> [PixelPoint] {
        (rect.y..<rect.maxY).flatMap { y in (rect.x..<rect.maxX).compactMap { isIncluded($0, y) ? PixelPoint(x: $0, y: y) : nil } }
    }

    /// Draws square dots over what `base` shows, so that crossing a translucent stroke does not make it darker.
    mutating func draw(_ points: [PixelPoint], size: Int, color: RGBA?, over base: PixelImage, in area: PixelRect) {
        let area = area.intersection(bounds), width = width
        guard !area.isEmpty else { return }
        edit { out in
            for point in points {
                let left = point.x - (size - 1) / 2, top = point.y - (size - 1) / 2
                for y in max(top, area.y)..<max(min(top + size, area.maxY), max(top, area.y)) {
                    for x in max(left, area.x)..<max(min(left + size, area.maxX), max(left, area.x)) {
                        let index = y * width + x
                        out[index] = color.map { $0.over(base.pixels[index]) } ?? .clear
                    }
                }
            }
        }
    }

    /// Recolors the connected pixels that look the same as the one at the start.
    mutating func fill(from start: PixelPoint, with color: RGBA, in area: PixelRect) {
        let area = area.intersection(bounds), width = width
        guard area.contains(start.x, start.y) else { return }
        let old = self[start.x, start.y], new = color.over(old)
        guard old != new else { return }
        edit { out in
            var stack = [start]
            while let point = stack.popLast() {
                guard area.contains(point.x, point.y), out[point.y * width + point.x] == old else { continue }
                out[point.y * width + point.x] = new
                stack.append(PixelPoint(x: point.x + 1, y: point.y))
                stack.append(PixelPoint(x: point.x - 1, y: point.y))
                stack.append(PixelPoint(x: point.x, y: point.y + 1))
                stack.append(PixelPoint(x: point.x, y: point.y - 1))
            }
        }
    }

    func flipped(horizontally: Bool) -> PixelImage {
        var out = pixels
        for y in 0..<height {
            for x in 0..<width { out[y * width + x] = self[horizontally ? width - 1 - x : x, horizontally ? y : height - 1 - y] }
        }
        return PixelImage(width: width, height: height, pixels: out)
    }

    /// Turned a quarter clockwise.
    var turned: PixelImage {
        var out = [RGBA](repeating: .clear, count: pixels.count)
        for y in 0..<width {
            for x in 0..<height { out[y * height + x] = self[y, height - 1 - x] }
        }
        return PixelImage(width: height, height: width, pixels: out)
    }

    /// The most used colors, most frequent first.
    func dominantColors(limit: Int) -> [RGBA] {
        var counts: [RGBA: Int] = [:]
        for pixel in pixels where pixel.a > 0 { counts[pixel, default: 0] += 1 }
        return counts.sorted { ($0.value, $1.key.r) > ($1.value, $0.key.r) }.prefix(limit).map(\.key)
    }
}
