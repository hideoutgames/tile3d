import CoreGraphics
import Foundation

/// Remembers how people look at each sheet, so that nothing resets on the way to the model, to another sheet or to another mode and back.
struct SheetViews {
    /// The pixel in the middle of the area that no controls cover, and the size of pixels on screen.
    struct View: Equatable {
        var center: CGPoint
        var scale: CGFloat

        /// Shows one place where the other one was.
        mutating func follow(from old: PixelRect, to new: PixelRect) {
            center.x += CGFloat(new.x + new.maxX - old.x - old.maxX) / 2
            center.y += CGFloat(new.y + new.maxY - old.y - old.maxY) / 2
        }
    }

    private var sheets: [UUID: View] = [:]
    /// The view of the one tile that is being worked on.
    private var tile: (sheet: UUID, tile: PixelPoint, view: View)?

    subscript(sheet: UUID, focus: PixelPoint?) -> View? {
        get {
            guard let focus else { return sheets[sheet] }
            return tile.flatMap { $0.sheet == sheet && $0.tile == focus ? $0.view : nil }
        }
        set {
            if let focus { tile = newValue.map { (sheet, focus, $0) } } else { sheets[sheet] = newValue }
        }
    }

    mutating func forgetTile() { tile = nil }
}
