import SwiftUI
import UIKit
import simd

/// Shows a tile sheet to choose tiles from. When tiles are selected on the model, their place on the sheet is outlined
/// and can be dragged.
struct TileSheet: UIViewRepresentable {
    let sheet: Sheet
    let fit: SheetFit
    let area: PixelRect
    /// What the selected tiles of the model show. Nil while drawing.
    var texture: TextureArea?
    var outlines: [[SIMD2<Float>]] = []
    /// Set for a texture. It has pieces instead of tiles, and is only there to be looked at.
    var pieces: TextureLines?
    /// Whether single corners of the outlines can be dragged, instead of those of the area that they take up together.
    var movesCorners = false
    var movesTiles = false
    let pick: (PixelRect) -> Void
    var endPicking: () -> Void = {}
    var beginDrag: () -> Void = {}
    var drag: (TextureArea, TextureArea) -> Void = { _, _ in }
    var dragCorner: (SIMD2<Float>, SIMD2<Float>) -> Void = { _, _ in }
    var endDrag: () -> Void = {}

    func makeUIView(context: Context) -> TileSheetView { TileSheetView() }

    func updateUIView(_ view: TileSheetView, context: Context) {
        view.source = self
        view.update()
    }
}

final class TileSheetView: UIScrollView, UIScrollViewDelegate, UIGestureRecognizerDelegate {
    fileprivate var source: TileSheet?

    private let content = UIView()
    private let imageLayer = CALayer()
    private let movingLayer = MovingTileLayer()
    private let markLayer = CAShapeLayer()
    private let gridLayer = CAShapeLayer()
    private let shadowLayer = CAShapeLayer()
    private let lineLayer = CAShapeLayer()
    private let knobLayer = CAShapeLayer()
    private let fade = CAGradientLayer()
    private let tapGesture = UITapGestureRecognizer()
    private let holdGesture = UILongPressGestureRecognizer()
    private let dragGesture = UIPanGestureRecognizer()
    private var shownSheet: UUID?
    private var shownFit: SheetFit?
    private var imageKey: [AnyHashable] = []
    private var image: CGImage?
    private var fittedSize = CGSize.zero
    private var shownLines: Lines?
    /// Where the finger came down. A drag only begins some points later, and by then it may be over another tile.
    private var landing = CGPoint.zero
    private var start = CGPoint.zero
    private var grip: Grip?

    /// Everything that the lines over the sheet depend on.
    private struct Lines: Equatable {
        var tileSize: Int
        var fit: SheetFit
        var zoom: CGFloat
        var area: PixelRect
        var texture: TextureArea?
        var outlines: [[SIMD2<Float>]]
        var movesCorners: Bool
        var moving: [PixelRect]
        /// Paths can only be told apart by who they are.
        var pieces: ObjectIdentifier?
    }

    private enum Grip {
        case area(TextureArea)
        /// A corner of the area: -1 or 1 in each direction.
        case corner(TextureArea, SIMD2<Float>)
        /// A corner of the tiles, by its place on the sheet.
        case point(SIMD2<Float>)
    }

    init() {
        super.init(frame: .zero)
        delegate = self
        addSubview(content)
        content.backgroundColor = UIColor(patternImage: Checkerboard.image)
        imageLayer.magnificationFilter = .nearest
        imageLayer.minificationFilter = .linear
        let still = Dictionary(uniqueKeysWithValues: ["contents", "bounds", "position", "path", "lineWidth", "hidden", "colors", "locations"].map {
            ($0, NSNull() as CAAction)
        })
        for layer in [imageLayer, movingLayer, gridLayer, markLayer, shadowLayer, lineLayer, knobLayer] {
            layer.actions = still
            content.layer.addSublayer(layer)
        }
        movingLayer.masksToBounds = true
        MovingTileMark.style(markLayer)
        for layer in [gridLayer, shadowLayer, lineLayer] {
            layer.fillColor = nil
            layer.lineJoin = .round
        }
        knobLayer.fillColor = UIColor.white.cgColor
        knobLayer.strokeColor = UIColor.black.withAlphaComponent(0.45).cgColor
        gridLayer.strokeColor = UIColor.black.withAlphaComponent(0.28).cgColor
        shadowLayer.strokeColor = UIColor.black.withAlphaComponent(0.5).cgColor
        lineLayer.strokeColor = UIColor.white.cgColor
        fade.actions = still
        layer.mask = fade
        bouncesZoom = true
        contentInsetAdjustmentBehavior = .never
        panGestureRecognizer.allowedScrollTypesMask = .all

        tapGesture.addTarget(self, action: #selector(tap))
        holdGesture.addTarget(self, action: #selector(hold))
        holdGesture.minimumPressDuration = 0.18
        dragGesture.addTarget(self, action: #selector(dragTile))
        dragGesture.maximumNumberOfTouches = 1
        dragGesture.allowedScrollTypesMask = []
        for recognizer in [tapGesture, holdGesture, dragGesture] {
            recognizer.delegate = self
            addGestureRecognizer(recognizer)
        }
        // Dragging the outline wins over scrolling.
        panGestureRecognizer.require(toFail: dragGesture)

        isAccessibilityElement = true
        accessibilityLabel = String(localized: "Tile Sheet")
        accessibilityIdentifier = "sheet"
        accessibilityTraits = .allowsDirectInteraction
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    // MARK: Showing

    fileprivate func update() {
        guard let source else { return }
        let sheet = source.sheet
        if sheet.contentKey != imageKey {
            imageKey = sheet.contentKey
            image = sheet.composite.cgImage
            imageLayer.contents = image
        }
        if let image, movingLayer.show(sheet, picture: image, isPlaying: source.movesTiles) {
            imageLayer.mask = movingLayer.mask(CGSize(width: sheet.width, height: sheet.height))
        }
        if shownSheet != sheet.id || shownFit != source.fit {
            (shownSheet, shownFit, fittedSize) = (sheet.id, source.fit, .zero)
            setNeedsLayout()
        }
        updateLines()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        updateFade()
        guard let sheet = source?.sheet, let fit = shownFit, bounds.width > 0, fittedSize != bounds.size else { return }
        fittedSize = bounds.size
        // Lift the old limits first, or the zoom would not really return to 1.
        minimumZoomScale = 0.01
        maximumZoomScale = 100
        zoomScale = 1
        content.frame = CGRect(origin: .zero, size: fit.pixels)
        for layer in [imageLayer, movingLayer, gridLayer, markLayer, shadowLayer, lineLayer, knobLayer] { layer.frame = content.bounds }
        // Pixels that do not make up a whole tile stay out.
        imageLayer.contentsRect = CGRect(
            x: 0, y: 0, width: fit.pixels.width / CGFloat(sheet.width), height: fit.pixels.height / CGFloat(sheet.height))
        contentSize = fit.pixels
        minimumZoomScale = fit.scale
        maximumZoomScale = max(fit.scale * 1.5, 12, comfortable)
        zoomScale = fit.scale
        center()
        contentOffset = CGPoint(x: -contentInset.left, y: -contentInset.top)
        updateLines()
        reveal()
        updateFade()
        if overflows.vertical { flashScrollIndicators() }
    }

    /// The zoom at which a tile is easy to hit.
    private var comfortable: CGFloat { 32 / CGFloat(max(source?.sheet.tileSize ?? 16, 1)) }

    private var overflows: (horizontal: Bool, vertical: Bool) {
        (contentSize.width > bounds.width - SheetFit.margin * 2 + 1, contentSize.height > bounds.height - SheetFit.margin * 2 + 1)
    }

    /// Scrolls to what matters: the outline while editing, or else the chosen tile. Always ends on whole rows.
    private func reveal() {
        guard let source, overflows.vertical else { return }
        let tile = CGFloat(source.sheet.tileSize), row = tile * zoomScale
        let middle = source.texture.map { CGFloat($0.center.y) } ?? (CGFloat(source.area.y) + CGFloat(source.area.height) / 2) * tile
        let shown = bounds.height - SheetFit.margin * 2
        guard middle * zoomScale > shown - row / 2 else { return }
        let top = ((middle * zoomScale - shown / 2) / row).rounded() * row
        contentOffset.y = min(top, contentSize.height - shown) - contentInset.top
    }

    /// Rows that go on above or below fade out.
    private func updateFade() {
        fade.frame = bounds
        let length = NSNumber(value: min(28 / max(bounds.height, 1), 0.4)), rest = NSNumber(value: 1 - min(28 / max(bounds.height, 1), 0.4))
        let hasMoreAbove = contentOffset.y > -contentInset.top + 2
        let hasMoreBelow = contentOffset.y + bounds.height < contentSize.height + contentInset.bottom - 2
        let solid = UIColor.black.cgColor, faint = UIColor.black.withAlphaComponent(0.1).cgColor
        fade.colors = [hasMoreAbove ? faint : solid, solid, solid, hasMoreBelow ? faint : solid]
        fade.locations = [0, length, rest, 1]
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { content }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        center()
        updateLines()
    }

    /// Close to the size where everything fits, that is what was meant.
    func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
        guard let fit = shownFit, scale > fit.scale, scale < fit.scale * 1.2 else { return }
        setZoomScale(fit.scale, animated: true)
    }

    private func center() {
        let margin = SheetFit.margin
        let x = max(margin, (bounds.width - contentSize.width) / 2), y = max(margin, (bounds.height - contentSize.height) / 2)
        contentInset = UIEdgeInsets(top: y, left: x, bottom: y, right: x)
    }

    private func frame(_ area: TextureArea) -> CGRect {
        CGRect(x: CGFloat(area.min.x), y: CGFloat(area.min.y), width: CGFloat(area.size.x), height: CGFloat(area.size.y))
    }

    private func updateLines() {
        guard let source, let fit = shownFit else { return }
        // This is asked for after every change of the model, and most of those change nothing here.
        let next = Lines(
            tileSize: source.sheet.tileSize, fit: fit, zoom: zoomScale, area: source.area, texture: source.texture, outlines: source.outlines,
            movesCorners: source.movesCorners, moving: source.sheet.moving.map(\.area), pieces: source.pieces.map { ObjectIdentifier($0.borders) })
        guard next != shownLines else { return }
        shownLines = next
        let sheet = source.sheet, point = 1 / max(zoomScale, 0.001), tile = CGFloat(sheet.tileSize)
        let grid = UIBezierPath()
        // Between very small tiles, lines would be all there is to see.
        if let pieces = source.pieces {
            grid.append(UIBezierPath(cgPath: pieces.borders))
        } else if tile * zoomScale > 10 {
            for column in 0..<sheet.columns where column > 0 {
                grid.move(to: CGPoint(x: CGFloat(column) * tile, y: 0))
                grid.addLine(to: CGPoint(x: CGFloat(column) * tile, y: fit.pixels.height))
            }
            for row in 0..<rows where row > 0 {
                grid.move(to: CGPoint(x: 0, y: CGFloat(row) * tile))
                grid.addLine(to: CGPoint(x: fit.pixels.width, y: CGFloat(row) * tile))
            }
        }
        gridLayer.path = grid.cgPath
        gridLayer.lineWidth = 0.5 * point
        markLayer.path = MovingTileMark.path(next.moving.map(\.cgRect), unit: point)
        markLayer.shadowRadius = 1.2 * point

        let lines = UIBezierPath(), knobs = UIBezierPath()
        if let texture = source.texture {
            for outline in source.outlines {
                for (index, corner) in outline.enumerated() {
                    let place = CGPoint(x: CGFloat(corner.x), y: CGFloat(corner.y))
                    if index == 0 { lines.move(to: place) } else { lines.addLine(to: place) }
                }
                lines.close()
            }
            let frame = frame(texture)
            let places = source.movesCorners
                ? corners.map { CGPoint(x: CGFloat($0.x), y: CGFloat($0.y)) }
                : [frame.minX, frame.maxX].flatMap { x in [frame.minY, frame.maxY].map { CGPoint(x: x, y: $0) } }
            for place in source.pieces == nil ? places : [] { knobs.append(UIBezierPath(arcCenter: place, radius: 5 * point, startAngle: 0, endAngle: 2 * .pi, clockwise: true)) }
        } else if source.pieces == nil {
            let area = source.area
            lines.append(UIBezierPath(roundedRect: CGRect(
                x: CGFloat(area.x) * tile, y: CGFloat(area.y) * tile, width: CGFloat(area.width) * tile, height: CGFloat(area.height) * tile), cornerRadius: 2 * point))
        }
        shadowLayer.path = lines.cgPath
        shadowLayer.lineWidth = 5 * point
        lineLayer.path = lines.cgPath
        lineLayer.lineWidth = 2.5 * point
        knobLayer.path = knobs.cgPath
        knobLayer.lineWidth = point
    }

    // MARK: Choosing

    private func cell(at place: CGPoint) -> PixelPoint? {
        guard let sheet = source?.sheet else { return nil }
        let tile = CGFloat(sheet.tileSize)
        return PixelPoint(
            x: min(max(Int((place.x / tile).rounded(.down)), 0), sheet.columns - 1),
            y: min(max(Int((place.y / tile).rounded(.down)), 0), rows - 1))
    }

    /// Only those that are shown.
    private var rows: Int { shownFit.map { Int($0.pixels.height) / max(source?.sheet.tileSize ?? 1, 1) } ?? 1 }

    private func pick(from start: CGPoint, to end: CGPoint) {
        guard let source, let first = cell(at: start), let last = cell(at: end) else { return }
        let area = PixelRect(from: first, to: last)
        if area != source.area { source.pick(area) }
    }

    @objc private func tap() {
        let place = tapGesture.location(in: content)
        guard let source, source.pieces == nil, let cell = cell(at: place) else { return }
        // Nobody can hit tiles that are this small, so the first tap comes closer.
        if CGFloat(source.sheet.tileSize) * zoomScale < 13 {
            let size = CGSize(width: bounds.width / comfortable, height: bounds.height / comfortable)
            return zoom(to: CGRect(x: place.x - size.width / 2, y: place.y - size.height / 2, width: size.width, height: size.height), animated: true)
        }
        source.pick(PixelRect(from: cell, to: cell))
        source.endPicking()
    }

    /// Holding a moment and then dragging chooses several tiles, also on sheets that scroll.
    @objc private func hold() {
        let place = holdGesture.location(in: content)
        switch holdGesture.state {
        case .began:
            // Ends a scroll that may have begun.
            panGestureRecognizer.isEnabled = false
            panGestureRecognizer.isEnabled = true
            start = place
            pick(from: start, to: place)
        case .changed: pick(from: start, to: place)
        case .ended: source?.endPicking()
        default: break
        }
    }

    @objc private func dragTile() {
        let place = dragGesture.location(in: content)
        guard let source else { return }
        switch dragGesture.state {
        case .began:
            start = landing
            grip = grip(at: start)
            if grip != nil { source.beginDrag() }
            continueDrag(to: place)
        case .changed: continueDrag(to: place)
        default:
            if grip != nil { source.endDrag() } else { source.endPicking() }
            grip = nil
        }
    }

    private func continueDrag(to place: CGPoint) {
        guard let source else { return }
        let way = SIMD2(Float(place.x - start.x), Float(place.y - start.y)).rounded(.toNearestOrAwayFromZero)
        let limit = SIMD2(Float(source.sheet.width), Float(source.sheet.height))
        switch grip {
        case .area(let area):
            let low = simd_max(simd_min(area.min + way, limit - area.size), .zero)
            source.drag(area, TextureArea(min: low, max: low + area.size))
        case .corner(let area, let corner):
            // The opposite corner stays. The area never turns inside out.
            var low = area.min, high = area.max
            for axis in 0..<2 {
                if corner[axis] < 0 {
                    low[axis] = max(min((area.min[axis] + way[axis]).rounded(), high[axis] - 1), 0)
                } else {
                    high[axis] = min(max((area.max[axis] + way[axis]).rounded(), low[axis] + 1), limit[axis])
                }
            }
            source.drag(area, TextureArea(min: low, max: high))
        case .point(let corner): source.dragCorner(corner, simd_clamp((corner + way).rounded(.toNearestOrAwayFromZero), .zero, limit))
        case nil: pick(from: start, to: place)
        }
    }

    /// Every place on the sheet where a selected tile has a corner.
    private var corners: Set<SIMD2<Float>> { Set((source?.outlines ?? []).joined()) }

    /// The part of the outline under a finger. Corners reach outward, so that small outlines can still be moved.
    private func grip(at place: CGPoint) -> Grip? {
        guard let source, let texture = source.texture else { return nil }
        let frame = frame(texture), point = 1 / zoomScale
        if source.movesCorners {
            func distance(_ corner: SIMD2<Float>) -> CGFloat { hypot(CGFloat(corner.x) - place.x, CGFloat(corner.y) - place.y) }
            if let nearest = corners.min(by: { distance($0) < distance($1) }), distance(nearest) < 24 * point { return .point(nearest) }
            return frame.contains(place) ? .area(texture) : nil
        }
        let inside = frame.insetBy(dx: min(12 * point, frame.width * 0.25), dy: min(12 * point, frame.height * 0.25))
        if inside.contains(place) { return .area(texture) }
        for x in [Float(-1), 1] {
            for y in [Float(-1), 1] {
                let corner = CGPoint(x: x < 0 ? frame.minX : frame.maxX, y: y < 0 ? frame.minY : frame.maxY)
                if hypot(corner.x - place.x, corner.y - place.y) < 24 * point { return .corner(texture, SIMD2(x, y)) }
            }
        }
        return frame.contains(place) ? .area(texture) : nil
    }

    // MARK: Gestures

    override func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
        if source?.pieces != nil, recognizer === holdGesture || recognizer === dragGesture { return false }
        // Whoever rests on the outline for a moment still wants to drag it.
        if recognizer === holdGesture { return grip(at: holdGesture.location(in: content)) == nil }
        guard recognizer === dragGesture else { return super.gestureRecognizerShouldBegin(recognizer) }
        let place = dragGesture.location(in: content), moved = CGPoint(x: place.x - landing.x, y: place.y - landing.y)
        if grip(at: landing) != nil { return true }
        // Where the sheet can scroll, a drag scrolls. In all other directions it chooses several tiles.
        return abs(moved.x) > abs(moved.y) ? !overflows.horizontal : !overflows.vertical
    }

    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        if recognizer === dragGesture, dragGesture.numberOfTouches == 0 { landing = touch.location(in: content) }
        return true
    }

    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        recognizer === holdGesture && other === panGestureRecognizer || recognizer === panGestureRecognizer && other === holdGesture
    }
}
