import Foundation

/// Selected pixels that float above their layer. They can be moved, turned and scaled again and again
/// without losing detail and without harming what is below them.
nonisolated struct Lift: Sendable {
    /// The layer without the floating pixels.
    var base: PixelImage
    /// The pixels at their own size.
    var image: PixelImage
    /// Which of these pixels are selected, counted from their top left corner.
    var mask: PixelMask
    /// Where they are on the sheet, and how large.
    var frame: PixelRect

    init(base: PixelImage, image: PixelImage, mask: PixelMask, frame: PixelRect) {
        (self.base, self.image, self.mask, self.frame) = (base, image, mask, frame)
    }

    /// Cuts the selected pixels out of a layer.
    init(_ selection: PixelMask, from layer: PixelImage) {
        image = layer.cut(selection)
        base = layer
        base.clear(selection)
        mask = selection.moved(x: -selection.bounds.x, y: -selection.bounds.y)
        frame = selection.bounds
    }

    /// The selection at the place and size that the pixels have now.
    var selection: PixelMask { mask.scaled(width: frame.width, height: frame.height).moved(x: frame.x, y: frame.y) }

    mutating func flip(horizontally: Bool) {
        image = image.flipped(horizontally: horizontally)
        mask = mask.flipped(horizontally: horizontally)
    }

    /// Turns everything a quarter clockwise around its middle.
    mutating func turn() {
        image = image.turned
        mask = mask.turned
        let shift = frame.width - frame.height
        frame = PixelRect(x: frame.x + shift / 2, y: frame.y - shift / 2, width: frame.height, height: frame.width)
    }

    /// The layer with the pixels put down on it.
    func result(in region: PixelRegion) -> PixelImage {
        var result = base
        let scaled = image.scaled(width: frame.width, height: frame.height)
        if !region.wraps, region.area.intersection(frame) == frame || region.area == base.bounds {
            result.stamp(scaled, x: frame.x, y: frame.y)
            return result
        }
        let width = base.width
        result.edit(in: region.area) { out in
            for y in 0..<scaled.height {
                for x in 0..<scaled.width {
                    let color = scaled.pixels[y * scaled.width + x]
                    guard color.a > 0, let place = region.place(frame.x + x, frame.y + y), base.contains(place.x, place.y) else { continue }
                    out[place.y * width + place.x] = color.over(out[place.y * width + place.x])
                }
            }
        }
        return result
    }
}

/// Remembers which pixels were floating when a layer looked a certain way, so that undo brings them back too.
nonisolated struct LiftHistory {
    private var entries: [(revision: Revision, lift: Lift)] = []
    private static let limit = 12

    subscript(revision: Revision) -> Lift? {
        get { entries.last { $0.revision == revision }?.lift }
        set {
            entries.removeAll { $0.revision == revision }
            guard let newValue else { return }
            if entries.count == Self.limit { entries.removeFirst() }
            entries.append((revision, newValue))
        }
    }
}

/// One of the eight places around a selection that scale it. Each direction is -1, 0 or 1.
nonisolated struct SelectionHandle: Hashable, Sendable {
    var x: Int
    var y: Int

    static let all: [SelectionHandle] = [-1, 0, 1].flatMap { y in [-1, 0, 1].compactMap { x in x == 0 && y == 0 ? nil : SelectionHandle(x: x, y: y) } }

    /// The frame when this handle is dragged to a pixel. The opposite side stays where it is.
    func frame(_ old: PixelRect, draggedTo point: PixelPoint, isRegular: Bool) -> PixelRect {
        var width = old.width, height = old.height
        if x > 0 { width = point.x - old.x } else if x < 0 { width = old.maxX - point.x }
        if y > 0 { height = point.y - old.y } else if y < 0 { height = old.maxY - point.y }
        (width, height) = (max(width, 1), max(height, 1))
        if isRegular, x != 0, y != 0 {
            // Keeps the proportions, led by the side that grew more.
            let factor = max(Double(width) / Double(old.width), Double(height) / Double(old.height))
            width = max(1, Int((Double(old.width) * factor).rounded()))
            height = max(1, Int((Double(old.height) * factor).rounded()))
        }
        return PixelRect(x: x < 0 ? old.maxX - width : old.x, y: y < 0 ? old.maxY - height : old.y, width: width, height: height)
    }
}
