import SwiftUI
import UIKit

/// Shows a tile sheet and lets a finger pick one tile or a block of tiles. Two fingers scroll and zoom.
struct SheetCanvas: UIViewRepresentable {
    let sheet: Sheet
    @Binding var area: PixelRect

    func makeUIView(context: Context) -> SheetCanvasView { SheetCanvasView() }

    func updateUIView(_ view: SheetCanvasView, context: Context) {
        view.onPick = { area = $0 }
        view.show(sheet, area: area)
    }
}

final class SheetCanvasView: UIScrollView, UIScrollViewDelegate {
    var onPick: ((PixelRect) -> Void)?

    private let content = UIView()
    /// The pattern below empty pixels. It belongs to the sheet, so it moves and grows with it.
    private let squaresLayer = CALayer()
    private var squares: [Int] = []
    private let imageLayer = CALayer()
    private let gridLayer = CAShapeLayer()
    private let selectionLayer = CAShapeLayer()
    private let selectionShadow = CAShapeLayer()
    private var sheet: Sheet?
    private var imageKey: [AnyHashable] = []
    private var area = PixelRect(x: 0, y: 0, width: 1, height: 1)
    private var anchor: PixelPoint?
    private var fittedSize = CGSize.zero

    init() {
        super.init(frame: .zero)
        delegate = self
        addSubview(content)
        content.clipsToBounds = true
        squaresLayer.magnificationFilter = .nearest
        imageLayer.magnificationFilter = .nearest
        imageLayer.minificationFilter = .nearest
        imageLayer.contentsGravity = .resize
        for layer in [squaresLayer, imageLayer, gridLayer, selectionShadow, selectionLayer] {
            layer.actions = ["contents": NSNull(), "bounds": NSNull(), "position": NSNull(), "path": NSNull(), "lineWidth": NSNull(), "hidden": NSNull()]
            content.layer.addSublayer(layer)
        }
        for layer in [gridLayer, selectionShadow, selectionLayer] { layer.fillColor = nil }
        selectionLayer.lineJoin = .round
        selectionShadow.lineJoin = .round
        showsVerticalScrollIndicator = false
        showsHorizontalScrollIndicator = false
        bouncesZoom = true
        contentInsetAdjustmentBehavior = .never
        panGestureRecognizer.minimumNumberOfTouches = 2
        panGestureRecognizer.allowedScrollTypesMask = .all
        let pick = UILongPressGestureRecognizer(target: self, action: #selector(pick))
        pick.minimumPressDuration = 0
        pick.allowableMovement = .infinity
        addGestureRecognizer(pick)
        pinchGestureRecognizer?.delegate = self
        pick.delegate = self
        isAccessibilityElement = true
        accessibilityLabel = String(localized: "Tile Sheet")
        accessibilityIdentifier = "sheet"
        accessibilityTraits = .allowsDirectInteraction
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: SheetCanvasView, _) in view.updateLines() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show(_ sheet: Sheet, area: PixelRect) {
        let sizeChanged = self.sheet?.id != sheet.id || self.sheet?.width != sheet.width || self.sheet?.height != sheet.height
        self.sheet = sheet
        self.area = area
        let key = sheet.contentKey
        if key != imageKey {
            imageKey = key
            imageLayer.contents = sheet.composite.cgImage
        }
        if sizeChanged {
            fittedSize = .zero
            setNeedsLayout()
        }
        updateLines()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let sheet, bounds.width > 0, fittedSize != bounds.size else { return }
        fittedSize = bounds.size
        // Lift the old limits first, or the zoom would not really return to 1.
        minimumZoomScale = 0.01
        maximumZoomScale = 100
        zoomScale = 1
        let size = CGSize(width: sheet.width, height: sheet.height)
        content.frame = CGRect(origin: .zero, size: size)
        imageLayer.frame = content.bounds
        for layer in [gridLayer, selectionShadow, selectionLayer] { layer.frame = content.bounds }
        contentSize = size
        let fit = min(bounds.width / size.width, bounds.height / size.height)
        // Big sheets open zoomed in far enough for tiles to be easy to hit.
        let comfortable = 20 / CGFloat(sheet.tileSize)
        minimumZoomScale = fit
        maximumZoomScale = max(fit, 64 / CGFloat(sheet.tileSize), comfortable) * 2
        zoomScale = max(fit, min(max(comfortable, bounds.width / size.width), maximumZoomScale))
        center()
        contentOffset = CGPoint(x: -contentInset.left, y: -contentInset.top)
        updateLines()
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { content }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        center()
        updateLines()
    }

    private func center() {
        let x = max(0, (bounds.width - contentSize.width) / 2), y = max(0, (bounds.height - contentSize.height) / 2)
        contentInset = UIEdgeInsets(top: y, left: x, bottom: y, right: x)
    }

    private func updateLines() {
        guard let sheet else { return }
        updateSquares(below: sheet)
        let point = 1 / max(zoomScale, 0.001), tile = CGFloat(sheet.tileSize)
        let grid = UIBezierPath()
        for column in 1..<max(sheet.columns, 2) where column < sheet.columns {
            grid.move(to: CGPoint(x: CGFloat(column) * tile, y: 0))
            grid.addLine(to: CGPoint(x: CGFloat(column) * tile, y: CGFloat(sheet.height)))
        }
        for row in 1..<max(sheet.rows, 2) where row < sheet.rows {
            grid.move(to: CGPoint(x: 0, y: CGFloat(row) * tile))
            grid.addLine(to: CGPoint(x: CGFloat(sheet.width), y: CGFloat(row) * tile))
        }
        gridLayer.path = grid.cgPath
        gridLayer.lineWidth = 0.5 * point
        gridLayer.strokeColor = UIColor.black.withAlphaComponent(0.28).cgColor

        let frame = CGRect(x: CGFloat(area.x) * tile, y: CGFloat(area.y) * tile, width: CGFloat(area.width) * tile, height: CGFloat(area.height) * tile)
        let path = UIBezierPath(roundedRect: frame, cornerRadius: 2 * point).cgPath
        selectionShadow.path = path
        selectionShadow.lineWidth = 5 * point
        selectionShadow.strokeColor = UIColor.black.withAlphaComponent(0.45).cgColor
        selectionLayer.path = path
        selectionLayer.lineWidth = 2.5 * point
        selectionLayer.strokeColor = UIColor.white.cgColor
    }

    private func updateSquares(below sheet: Sheet) {
        let isDark = traitCollection.userInterfaceStyle == .dark
        let side = Checkerboard.side(forTile: sheet.tileSize, pointsPerPixel: zoomScale)
        let wanted = [side, sheet.width, sheet.height, isDark ? 1 : 0]
        guard wanted != squares else { return }
        squares = wanted
        let columns = (sheet.width + side - 1) / side, rows = (sheet.height + side - 1) / side
        squaresLayer.contents = Checkerboard.picture(columns: columns, rows: rows, isDark: isDark)
        squaresLayer.frame = CGRect(x: 0, y: 0, width: columns * side, height: rows * side)
    }

    @objc private func pick(_ recognizer: UILongPressGestureRecognizer) {
        guard let sheet else { return }
        if recognizer.numberOfTouches > 1 {
            recognizer.isEnabled = false
            recognizer.isEnabled = true
            return
        }
        let place = recognizer.location(in: content), tile = CGFloat(sheet.tileSize)
        let cell = PixelPoint(
            x: min(max(Int((place.x / tile).rounded(.down)), 0), sheet.columns - 1),
            y: min(max(Int((place.y / tile).rounded(.down)), 0), sheet.rows - 1))
        switch recognizer.state {
        case .began:
            anchor = cell
            onPick?(PixelRect(x: cell.x, y: cell.y, width: 1, height: 1))
        case .changed:
            guard let anchor else { return }
            let next = PixelRect(from: anchor, to: cell)
            if next != area { onPick?(next) }
        default:
            anchor = nil
        }
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool { true }
}

extension SheetCanvasView: UIGestureRecognizerDelegate {
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
}

/// The pattern that stands for transparent pixels.
enum Checkerboard {
    /// No square may look smaller than this many points, or it would flicker while zooming.
    nonisolated static let smallestSide: CGFloat = 6

    nonisolated static func shades(isDark: Bool) -> (light: CGFloat, dark: CGFloat) { isDark ? (0.34, 0.29) : (0.96, 0.89) }

    /// How many sheet pixels a square covers. The squares fit evenly into a tile, so all tiles look alike,
    /// and they double in size until they are large enough on screen.
    nonisolated static func side(forTile tileSize: Int, pointsPerPixel: CGFloat) -> Int {
        var side = (1...max(tileSize / 4, 1)).last { tileSize % ($0 * 2) == 0 } ?? 1
        while CGFloat(side) * pointsPerPixel < smallestSide, side < 1 << 20 { side *= 2 }
        return side
    }

    /// One pixel per square, to be enlarged without smoothing.
    static func picture(columns: Int, rows: Int, isDark: Bool) -> CGImage {
        let shades = shades(isDark: isDark)
        func color(_ white: CGFloat) -> RGBA {
            let value = UInt8((white * 255).rounded())
            return RGBA(r: value, g: value, b: value, a: 255)
        }
        let light = color(shades.light), dark = color(shades.dark)
        return PixelImage(width: columns, height: rows, pixels: (0..<columns * rows).map { ($0 % columns + $0 / columns) % 2 == 0 ? light : dark }).cgImage
    }

    /// For small pictures that never move or zoom.
    static let image: UIImage = {
        let side: CGFloat = 8
        let dynamic = UIImageAsset()
        for style in [UIUserInterfaceStyle.light, .dark] {
            let shades = shades(isDark: style == .dark)
            let renderer = UIGraphicsImageRenderer(size: CGSize(width: side * 2, height: side * 2))
            let image = renderer.image { context in
                UIColor(white: shades.light, alpha: 1).setFill()
                context.fill(CGRect(x: 0, y: 0, width: side * 2, height: side * 2))
                UIColor(white: shades.dark, alpha: 1).setFill()
                context.fill(CGRect(x: 0, y: 0, width: side, height: side))
                context.fill(CGRect(x: side, y: side, width: side, height: side))
            }
            dynamic.register(image, with: UITraitCollection(userInterfaceStyle: style))
        }
        return dynamic.image(with: .current)
    }()
}
