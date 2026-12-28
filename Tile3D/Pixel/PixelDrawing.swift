import Foundation

nonisolated enum PixelShape: Sendable { case line, rectangle, ellipse }

/// The part of a picture that drawing may change.
nonisolated struct PixelRegion: Sendable {
    var area: PixelRect
    /// The selection, when there is one.
    var mask: PixelMask?
    /// Lines that leave the area come back in on the opposite side.
    var wraps = false

    /// Where a pixel ends up, or nil when it must not be drawn.
    func place(_ x: Int, _ y: Int) -> PixelPoint? {
        var x = x, y = y
        if wraps, !area.isEmpty {
            x = area.x + (x - area.x).wrapped(area.width)
            y = area.y + (y - area.y).wrapped(area.height)
        }
        guard area.contains(x, y), mask?.contains(x, y) ?? true else { return nil }
        return PixelPoint(x: x, y: y)
    }
}

nonisolated extension Int {
    /// The remainder that is never negative.
    func wrapped(_ size: Int) -> Int {
        let rest = self % size
        return rest < 0 ? rest + size : rest
    }
}

/// The dot that a brush leaves behind.
nonisolated struct BrushTip: Hashable, Sendable {
    var size = 1
    var isRound = false

    /// How far the dot reaches to the left of and above the pixel it is drawn at.
    var reach: Int { (size - 1) / 2 }

    func covers(_ x: Int, _ y: Int) -> Bool {
        guard x >= 0, y >= 0, x < size, y < size else { return false }
        guard isRound, size > 2 else { return true }
        let middle = Double(size) / 2, dx = Double(x) + 0.5 - middle, dy = Double(y) + 0.5 - middle
        return dx * dx + dy * dy <= middle * middle - 0.3
    }

    /// The covered pixels, relative to the pixel it is drawn at.
    var offsets: [PixelPoint] {
        (0..<size).flatMap { y in (0..<size).compactMap { x in covers(x, y) ? PixelPoint(x: x - reach, y: y - reach) : nil } }
    }
}

/// What drawing does to a pixel. The result only depends on how the pixel looked before the stroke,
/// so a stroke that crosses itself changes nothing twice.
nonisolated struct Ink {
    enum Effect {
        case color(RGBA)
        case erase
        /// Leaves gaps in a regular pattern. The level counts how many of four pixels are drawn.
        case dither(RGBA, level: Int)
        case shade(PaletteSteps, lighter: Bool)
        /// Replaces whatever was there, also with something see through.
        case set(RGBA)
        /// Lets light that is there already move in this way.
        case animate(LightMotion?)
    }

    var effect: Effect
    var locksAlpha = false

    func result(over old: RGBA, x: Int, y: Int) -> RGBA {
        if locksAlpha, old.a == 0 { return old }
        var new = switch effect {
        case .color(let color): color.over(old)
        case .erase: RGBA.clear
        case .dither(let color, let level): Self.isDithered(x, y, level: level) ? color.over(old) : old
        case .shade(let steps, let lighter): steps.step(from: old, lighter: lighter)
        case .set(let color): color
        case .animate(let motion): RGBA.glow(old.a, motion)
        }
        if locksAlpha {
            guard new.a > 0 else { return old }
            new.a = old.a
        }
        return new
    }

    static func isDithered(_ x: Int, _ y: Int, level: Int) -> Bool {
        let order = (y & 1 == 0) ? (x & 1 == 0 ? 0 : 2) : (x & 1 == 0 ? 3 : 1)
        return order < level
    }
}

/// Repeats drawing on the other side of a line, or of two lines that cross.
nonisolated struct Symmetry: Hashable, Sendable {
    var isHorizontal = false
    var isVertical = false
    var tileSize = 16
    /// Where the lines are, in half pixels from the top left. Without a place they go through the middle of every tile.
    var column: Int?
    var row: Int?

    var isActive: Bool { isHorizontal || isVertical }

    /// The point itself and its reflections.
    func copies(of point: PixelPoint, brushSize: Int = 1) -> [PixelPoint] {
        guard isActive else { return [point] }
        // Even brushes reach one pixel further right than left.
        let extra = brushSize % 2 == 0 ? 1 : 0
        func reflected(_ value: Int, _ line: Int?) -> Int { (line ?? 2 * (value - value.wrapped(tileSize)) + tileSize) - 1 - extra - value }
        var result = [point]
        if isHorizontal { result.append(PixelPoint(x: reflected(point.x, column), y: point.y)) }
        if isVertical { result += result.map { PixelPoint(x: $0.x, y: reflected($0.y, row)) } }
        return result
    }

    /// A part of the sheet together with what mirrors it, if a line touches it.
    func widened(_ area: PixelRect) -> PixelRect {
        func widened(_ start: Int, _ end: Int, _ line: Int?) -> (Int, Int) {
            guard let line, line >= 2 * start, line <= 2 * end else { return (start, end) }
            return (min(start, line - end), max(end, line - start))
        }
        let (left, right) = isHorizontal ? widened(area.x, area.maxX, column) : (area.x, area.maxX)
        let (top, bottom) = isVertical ? widened(area.y, area.maxY, row) : (area.y, area.maxY)
        return PixelRect(x: left, y: top, width: right - left, height: bottom - top)
    }
}

/// A freehand stroke that grows while a finger moves. Only the new part is drawn each time.
nonisolated struct PixelStroke {
    let base: PixelImage
    let region: PixelRegion
    let ink: Ink
    var tip: BrushTip
    /// Lines of single pixels lose the corners that make them look thick.
    let isThin: Bool
    let symmetry: Symmetry

    /// The last two pixels of a thin line, to notice the corner that a turn leaves behind.
    private var trail: [PixelPoint] = []
    /// How often a thin line covers a pixel.
    private var visits: [PixelPoint: Int] = [:]

    init(base: PixelImage, region: PixelRegion, ink: Ink, tip: BrushTip = BrushTip(), isThin: Bool = true, symmetry: Symmetry = Symmetry()) {
        (self.base, self.region, self.ink, self.tip, self.isThin, self.symmetry) = (base, region, ink, tip, isThin, symmetry)
    }

    var last: PixelPoint? { trail.last }

    /// Continues the stroke with a straight line to a pixel.
    mutating func add(_ point: PixelPoint, to image: inout PixelImage) {
        let line = trail.last.map { Array(PixelImage.line(from: $0, to: point).dropFirst()) } ?? [point]
        guard !line.isEmpty else { return }
        if isThin {
            let changed = line.flatMap { addThin($0) }
            image.redraw(changed, over: base) { visits[$0] == nil ? nil : ink }
        } else {
            image.stamp(line, tip: tip, ink: ink, symmetry: symmetry, over: base, in: region)
            trail = [point]
        }
    }

    /// Returns the pixels that a line of single pixels now covers, or no longer does.
    private mutating func addThin(_ point: PixelPoint) -> [PixelPoint] {
        var changed: [PixelPoint] = []
        if trail.count == 2, Self.isCorner(trail[0], trail[1], point) {
            for copy in symmetry.copies(of: trail[1]) {
                guard let place = region.place(copy.x, copy.y), let count = visits[place] else { continue }
                visits[place] = count > 1 ? count - 1 : nil
                changed.append(place)
            }
            trail.removeLast()
        }
        for copy in symmetry.copies(of: point) {
            guard let place = region.place(copy.x, copy.y) else { continue }
            visits[place, default: 0] += 1
            changed.append(place)
        }
        trail = trail.suffix(1) + [point]
        return changed
    }

    /// Whether the middle pixel only fills the corner of a diagonal step.
    static func isCorner(_ before: PixelPoint, _ middle: PixelPoint, _ after: PixelPoint) -> Bool {
        (before.x == middle.x || before.y == middle.y) && (after.x == middle.x || after.y == middle.y)
            && before.x != after.x && before.y != after.y
    }
}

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

    /// The end of a line or shape when it should look regular: even steps for lines, equal sides for the others.
    static func regularEnd(of shape: PixelShape, from a: PixelPoint, to b: PixelPoint) -> PixelPoint {
        let dx = b.x - a.x, dy = b.y - a.y, long = max(abs(dx), abs(dy))
        guard long > 0 else { return b }
        if shape != .line { return PixelPoint(x: a.x + (dx < 0 ? -long : long), y: a.y + (dy < 0 ? -long : long)) }
        // Slopes of 0, a half and 1 are made of steps that all have the same length.
        let slope = Double(min(abs(dx), abs(dy))) / Double(long)
        let short = slope < 0.25 ? 0 : slope < 0.75 ? (long + 1) / 2 - 1 : long
        let width = abs(dx) >= abs(dy) ? long : short, height = abs(dx) >= abs(dy) ? short : long
        return PixelPoint(x: a.x + (dx < 0 ? -width : width), y: a.y + (dy < 0 ? -height : height))
    }

    private static func points(in rect: PixelRect, where isIncluded: (Int, Int) -> Bool) -> [PixelPoint] {
        (rect.y..<rect.maxY).flatMap { y in (rect.x..<rect.maxX).compactMap { isIncluded($0, y) ? PixelPoint(x: $0, y: y) : nil } }
    }

    /// Draws a dot at every point, always over what `base` shows. Returns the part that may have changed.
    @discardableResult
    mutating func stamp(_ points: [PixelPoint], tip: BrushTip, ink: Ink, symmetry: Symmetry = Symmetry(), over base: PixelImage, in region: PixelRegion) -> PixelRect {
        let points = symmetry.isActive ? points.flatMap { symmetry.copies(of: $0, brushSize: tip.size) } : points
        guard let touched = PixelRect(around: points)?.expanded(by: tip.size / 2) else { return PixelRect(x: 0, y: 0, width: 0, height: 0) }
        let area = (region.wraps ? region.area : touched.intersection(region.area)).intersection(bounds)
        let offsets = tip.offsets, width = width, isInside = !region.wraps && region.mask == nil && touched.intersection(area) == touched
        edit(in: area) { out in
            base.pixels.withUnsafeBufferPointer { source in
                for point in points {
                    for offset in offsets {
                        var x = point.x + offset.x, y = point.y + offset.y
                        if !isInside {
                            guard let place = region.place(x, y), area.contains(place.x, place.y) else { continue }
                            (x, y) = (place.x, place.y)
                        }
                        let index = y * width + x
                        out[index] = ink.result(over: source[index], x: x, y: y)
                    }
                }
            }
        }
        return area
    }

    /// Draws single pixels over what `base` shows, or just that where there is no ink.
    mutating func redraw(_ points: [PixelPoint], over base: PixelImage, ink: (PixelPoint) -> Ink?) {
        guard let area = PixelRect(around: points), base.width == width, base.height == height else { return }
        let width = width, bounds = bounds
        edit(in: area) { out in
            base.pixels.withUnsafeBufferPointer { source in
                for point in points where bounds.contains(point.x, point.y) {
                    let index = point.y * width + point.x
                    out[index] = ink(point)?.result(over: source[index], x: point.x, y: point.y) ?? source[index]
                }
            }
        }
    }

    // MARK: Turning and scaling

    func flipped(horizontally: Bool) -> PixelImage {
        let size = PixelSize(width: width, height: height)
        return PixelImage(width: width, height: height, pixels: pixels.rearranged(size, to: size) {
            PixelPoint(x: horizontally ? width - 1 - $0 : $0, y: horizontally ? $1 : height - 1 - $1)
        })
    }

    /// Turned a quarter clockwise.
    var turned: PixelImage {
        PixelImage(width: height, height: width, pixels: pixels.rearranged(PixelSize(width: width, height: height), to: PixelSize(width: height, height: width)) {
            PixelPoint(x: $1, y: height - 1 - $0)
        })
    }

    /// Scaled without any smoothing.
    func scaled(width newWidth: Int, height newHeight: Int) -> PixelImage {
        guard newWidth != width || newHeight != height else { return self }
        return PixelImage(width: newWidth, height: newHeight, pixels: pixels.rearranged(PixelSize(width: width, height: height), to: PixelSize(width: newWidth, height: newHeight)) {
            PixelPoint(x: ($0 * 2 + 1) * width / (newWidth * 2), y: ($1 * 2 + 1) * height / (newHeight * 2))
        })
    }

    /// A smaller copy whose longer side has at most this many pixels.
    func thumbnail(size: Int) -> PixelImage {
        let longer = max(width, height)
        guard longer > size else { return self }
        return scaled(width: max(1, width * size / longer), height: max(1, height * size / longer))
    }

    /// Moves everything inside of an area. What leaves on one side comes back on the other.
    mutating func shift(_ area: PixelRect, x dx: Int, y dy: Int) {
        let area = area.intersection(bounds)
        guard !area.isEmpty else { return }
        let old = cropped(to: area), width = width
        edit(in: area) { out in
            for y in 0..<area.height {
                for x in 0..<area.width {
                    out[(area.y + (y + dy).wrapped(area.height)) * width + area.x + (x + dx).wrapped(area.width)] = old.pixels[y * area.width + x]
                }
            }
        }
    }
}

nonisolated extension Array {
    /// Builds a grid from another one. `source` tells which old place a new place shows.
    func rearranged(_ old: PixelSize, to new: PixelSize, source: (Int, Int) -> PixelPoint) -> [Element] {
        var out: [Element] = []
        out.reserveCapacity(new.width * new.height)
        for y in 0..<new.height {
            for x in 0..<new.width {
                let place = source(x, y)
                out.append(self[place.y * old.width + place.x])
            }
        }
        return out
    }
}
