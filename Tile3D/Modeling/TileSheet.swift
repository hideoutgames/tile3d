import SwiftUI
import UIKit
import simd

/// Shows a tile sheet to choose tiles from. When tiles are selected on the model, their place on the sheet is outlined
/// and can be dragged.
struct TileSheet: UIViewRepresentable {
    let sheet: Sheet
    let area: PixelRect
    /// What the selected tiles of the model show. Nil while drawing.
    var texture: TextureArea?
    var outlines: [[SIMD2<Float>]] = []
    let pick: (PixelRect) -> Void
    var endPicking: () -> Void = {}
    var beginDrag: () -> Void = {}
    var drag: (TextureArea, TextureArea) -> Void = { _, _ in }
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
    private let gridLayer = CAShapeLayer()
    private let shadowLayer = CAShapeLayer()
    private let lineLayer = CAShapeLayer()
    private let knobLayer = CAShapeLayer()
    private let tapGesture = UITapGestureRecognizer()
    private let holdGesture = UILongPressGestureRecognizer()
    private let dragGesture = UIPanGestureRecognizer()
    private var shownSheet: UUID?
    private var shownSize = CGSize.zero
    private var imageKey: [AnyHashable] = []
    private var fittedSize = CGSize.zero
    private var shownLines: Lines?
    private var start = CGPoint.zero
    private var grip: Grip?
    /// Keeps the outline of tiles at the rim in view.
    static let margin: CGFloat = 8

    /// Everything that the lines over the sheet depend on.
    private struct Lines: Equatable {
        var tileSize: Int
        var size: CGSize
        var zoom: CGFloat
        var area: PixelRect
        var texture: TextureArea?
        var outlines: [[SIMD2<Float>]]
    }

    private enum Grip {
        case area(TextureArea)
        /// A corner of the area: -1 or 1 in each direction.
        case corner(TextureArea, SIMD2<Float>)
    }

    init() {
        super.init(frame: .zero)
        delegate = self
        addSubview(content)
        content.backgroundColor = UIColor(patternImage: Checkerboard.image)
        imageLayer.magnificationFilter = .nearest
        imageLayer.minificationFilter = .nearest
        let still = Dictionary(uniqueKeysWithValues: ["contents", "bounds", "position", "path", "lineWidth", "hidden"].map { ($0, NSNull() as CAAction) })
        for layer in [imageLayer, gridLayer, shadowLayer, lineLayer, knobLayer] {
            layer.actions = still
            content.layer.addSublayer(layer)
        }
        for layer in [gridLayer, shadowLayer, lineLayer] {
            layer.fillColor = nil
            layer.lineJoin = .round
        }
        knobLayer.fillColor = UIColor.white.cgColor
        knobLayer.strokeColor = UIColor.black.withAlphaComponent(0.45).cgColor
        gridLayer.strokeColor = UIColor.black.withAlphaComponent(0.28).cgColor
        shadowLayer.strokeColor = UIColor.black.withAlphaComponent(0.5).cgColor
        lineLayer.strokeColor = UIColor.white.cgColor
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
        let sheet = source.sheet, size = CGSize(width: sheet.width, height: sheet.height)
        if sheet.contentKey != imageKey {
            imageKey = sheet.contentKey
            imageLayer.contents = sheet.composite.cgImage
        }
        if shownSheet != sheet.id || shownSize != size {
            (shownSheet, shownSize, fittedSize) = (sheet.id, size, .zero)
            setNeedsLayout()
        }
        updateLines()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let sheet = source?.sheet, bounds.width > 0, fittedSize != bounds.size else { return }
        fittedSize = bounds.size
        // Lift the old limits first, or the zoom would not really return to 1.
        minimumZoomScale = 0.01
        maximumZoomScale = 100
        zoomScale = 1
        content.frame = CGRect(origin: .zero, size: shownSize)
        for layer in [imageLayer, gridLayer, shadowLayer, lineLayer, knobLayer] { layer.frame = content.bounds }
        contentSize = shownSize
        let fit = min((bounds.width - Self.margin * 2) / shownSize.width, (bounds.height - Self.margin * 2) / shownSize.height)
        // Large sheets open close enough for tiles to be easy to hit.
        let comfortable = 30 / CGFloat(sheet.tileSize)
        minimumZoomScale = fit
        maximumZoomScale = max(fit * 1.5, 12, comfortable)
        zoomScale = fit * CGFloat(sheet.tileSize) < 22 ? comfortable : fit
        center()
        updateLines()
        reveal(animated: false)
    }

    /// Scrolls to what matters: the outline while editing, or else the chosen tile.
    private func reveal(animated: Bool) {
        guard let source, overflows else { return }
        let tile = CGFloat(source.sheet.tileSize)
        let place = source.texture.map(frame) ?? CGRect(
            x: CGFloat(source.area.x) * tile, y: CGFloat(source.area.y) * tile, width: CGFloat(source.area.width) * tile, height: CGFloat(source.area.height) * tile)
        let target = place.insetBy(dx: -tile, dy: -tile).applying(CGAffineTransform(scaleX: zoomScale, y: zoomScale))
        if !bounds.intersects(target.insetBy(dx: tile * zoomScale, dy: tile * zoomScale)) { scrollRectToVisible(target, animated: animated) }
    }

    private var overflows: Bool {
        contentSize.width > bounds.width - Self.margin * 2 + 1 || contentSize.height > bounds.height - Self.margin * 2 + 1
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { content }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        center()
        updateLines()
    }

    private func center() {
        let x = max(Self.margin, (bounds.width - contentSize.width) / 2), y = max(Self.margin, (bounds.height - contentSize.height) / 2)
        contentInset = UIEdgeInsets(top: y, left: x, bottom: y, right: x)
    }

    private func frame(_ area: TextureArea) -> CGRect {
        CGRect(x: CGFloat(area.min.x), y: CGFloat(area.min.y), width: CGFloat(area.size.x), height: CGFloat(area.size.y))
    }

    private func updateLines() {
        guard let source else { return }
        // This is asked for after every change of the model, and most of those change nothing here.
        let next = Lines(
            tileSize: source.sheet.tileSize, size: shownSize, zoom: zoomScale, area: source.area, texture: source.texture, outlines: source.outlines)
        guard next != shownLines else { return }
        shownLines = next
        let sheet = source.sheet, point = 1 / max(zoomScale, 0.001), tile = CGFloat(sheet.tileSize)
        let grid = UIBezierPath()
        for column in 0..<sheet.columns where column > 0 {
            grid.move(to: CGPoint(x: CGFloat(column) * tile, y: 0))
            grid.addLine(to: CGPoint(x: CGFloat(column) * tile, y: CGFloat(sheet.height)))
        }
        for row in 0..<sheet.rows where row > 0 {
            grid.move(to: CGPoint(x: 0, y: CGFloat(row) * tile))
            grid.addLine(to: CGPoint(x: CGFloat(sheet.width), y: CGFloat(row) * tile))
        }
        gridLayer.path = grid.cgPath
        gridLayer.lineWidth = 0.5 * point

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
            for x in [frame.minX, frame.maxX] {
                for y in [frame.minY, frame.maxY] {
                    knobs.append(UIBezierPath(arcCenter: CGPoint(x: x, y: y), radius: 5 * point, startAngle: 0, endAngle: 2 * .pi, clockwise: true))
                }
            }
        } else {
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
            y: min(max(Int((place.y / tile).rounded(.down)), 0), sheet.rows - 1))
    }

    private func pick(from start: CGPoint, to end: CGPoint) {
        guard let source, let first = cell(at: start), let last = cell(at: end) else { return }
        let area = PixelRect(from: first, to: last)
        if area != source.area { source.pick(area) }
    }

    @objc private func tap() {
        guard let source, let cell = cell(at: tapGesture.location(in: content)) else { return }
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
            let moved = dragGesture.translation(in: content)
            start = CGPoint(x: place.x - moved.x, y: place.y - moved.y)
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
        case nil: pick(from: start, to: place)
        }
    }

    /// The part of the outline under a finger. Corners reach outward, so that small outlines can still be moved.
    private func grip(at place: CGPoint) -> Grip? {
        guard let texture = source?.texture else { return nil }
        let frame = frame(texture), point = 1 / zoomScale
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
        guard recognizer === dragGesture else { return super.gestureRecognizerShouldBegin(recognizer) }
        let moved = dragGesture.translation(in: content), place = dragGesture.location(in: content)
        // On a sheet that scrolls, only the outline can be dragged right away.
        return !overflows || grip(at: CGPoint(x: place.x - moved.x, y: place.y - moved.y)) != nil
    }

    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        recognizer === holdGesture && other === panGestureRecognizer || recognizer === panGestureRecognizer && other === holdGesture
    }
}
