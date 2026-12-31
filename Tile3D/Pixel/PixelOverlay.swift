import SwiftUI
import UIKit

/// Everything that floats on the flat sheet: selections with their handles, the brush below a pointer,
/// marks on used tiles, and buttons for the neighbors of a tile.
final class PixelOverlay {
    var onStep: ((Int, Int) -> Void)?

    /// Holds all of the following, so that they can be hidden together.
    private let layers = CALayer()
    private let markBack = CAShapeLayer()
    private let markFront = CAShapeLayer()
    /// The pieces of a texture, and the edges between their faces.
    private let bordersBack = CAShapeLayer()
    private let borders = CAShapeLayer()
    private let folds = CAShapeLayer()
    private let used = CAShapeLayer()
    private let moving = CAShapeLayer()
    private let swapLayer = CAShapeLayer()
    private let selectionBack = CAShapeLayer()
    private let selectionFront = CAShapeLayer()
    private let lasso = CAShapeLayer()
    private let handles = CAShapeLayer()
    private let hover = CAShapeLayer()
    private let mirrorBack = CAShapeLayer()
    private let mirrorFront = CAShapeLayer()
    private let mirrorKnobs = CAShapeLayer()
    private let mirrorArrows = CAShapeLayer()
    /// Where the lines of the mirror can be taken.
    private var mirrorPlaces: [(axis: Int, place: CGPoint)] = []
    private var steps: [(x: Int, y: Int, button: UIButton)] = []

    /// Where the handles are on screen, with the corner of the selection that each one moves.
    private var handlePlaces: [(handle: SelectionHandle, place: CGPoint, corner: CGPoint)] = []
    private var wasSizing = false
    private var outline: (mask: PixelMask, path: CGPath)?
    private var usedTiles: (key: [AnyHashable], tiles: Set<PixelPoint>)?

    func install(in view: UIView) {
        // The view itself cannot be an accessibility element, because that would hide the buttons on top of it.
        let canvas = UIView(frame: view.bounds)
        canvas.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        canvas.isUserInteractionEnabled = false
        canvas.isAccessibilityElement = true
        canvas.accessibilityLabel = String(localized: "Tile Sheet")
        canvas.accessibilityTraits = .allowsDirectInteraction
        view.addSubview(canvas)
        for layer in [folds, bordersBack, borders, used, moving, swapLayer, mirrorBack, mirrorFront, selectionBack, selectionFront, lasso, hover, handles, mirrorArrows, mirrorKnobs] {
            // Everything follows the fingers directly, so nothing may animate on its own.
            layer.actions = Dictionary(uniqueKeysWithValues: ["path", "hidden", "lineWidth", "fillColor", "strokeColor", "bounds", "position"].map { ($0, NSNull()) })
            layer.fillColor = nil
            layer.lineJoin = .round
            layers.addSublayer(layer)
        }
        for layer in [markBack, markFront] {
            layer.actions = selectionBack.actions
            layer.fillColor = nil
            layer.lineJoin = .round
            view.layer.addSublayer(layer)
        }
        view.layer.addSublayer(layers)
        for (layer, color, width) in [(selectionBack, UIColor.black, 2), (selectionFront, .white, 2), (hover, .white, 1.5)] as [(CAShapeLayer, UIColor, CGFloat)] {
            layer.strokeColor = color.cgColor
            layer.lineWidth = width
        }
        selectionFront.lineDashPattern = [6, 6]
        // Dark lines with a light rim can be seen on any color.
        for (layer, color, width, opacity) in [(folds, UIColor.black, 0.5, 0.35), (bordersBack, .white, 2.5, 0.6), (borders, .black, 1, 0.8)] as [(CAShapeLayer, UIColor, CGFloat, Float)] {
            (layer.strokeColor, layer.lineWidth, layer.opacity) = (color.cgColor, width, opacity)
        }
        for (layer, color, width) in [(mirrorBack, UIColor.white, 4.5), (mirrorArrows, .white, 1.5)] as [(CAShapeLayer, UIColor, CGFloat)] {
            layer.strokeColor = color.cgColor
            layer.lineWidth = width
        }
        mirrorBack.opacity = 0.8
        mirrorFront.lineWidth = 2
        mirrorKnobs.fillColor = UIColor.white.cgColor
        for layer in [hover, handles, mirrorKnobs, mirrorArrows] {
            layer.shadowOpacity = 0.5
            layer.shadowRadius = 1.5
            layer.shadowOffset = .zero
        }
        handles.fillColor = UIColor.white.cgColor
        handles.lineWidth = 2
        lasso.lineWidth = 2
        swapLayer.lineWidth = 3
        MovingTileMark.style(moving)
        moving.shadowRadius = 1.2
        for (x, y, symbol, name) in [(-1, 0, "chevron.left", "Tile to the Left"), (1, 0, "chevron.right", "Tile to the Right"), (0, -1, "chevron.up", "Tile Above"), (0, 1, "chevron.down", "Tile Below")] as [(Int, Int, String, LocalizedStringResource)] {
            var configuration = UIButton.Configuration.glass()
            configuration.image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold))
            configuration.baseForegroundColor = .label
            configuration.cornerStyle = .capsule
            let button = UIButton(configuration: configuration, primaryAction: UIAction { [weak self] _ in self?.onStep?(x, y) })
            button.accessibilityLabel = String(localized: name)
            button.bounds = CGRect(x: 0, y: 0, width: 44, height: 44)
            button.isHidden = true
            view.addSubview(button)
            steps.append((x, y, button))
        }
    }

    // MARK: Updating

    func update(for view: PixelCanvasView, sheet: Sheet) {
        let controller = view.controller, accent = view.tintColor.cgColor
        let transform = view.pixelTransform, isOnlyShown = view.isOnlyShown
        layers.isHidden = isOnlyShown
        // Buttons go with all the others.
        for step in steps { step.button.alpha = view.editor.hidesTools || isOnlyShown ? 0 : 1 }
        let showsMark = view.cornerScale != nil || !isOnlyShown && controller.tool == .move && view.focus == nil
        showMarkedTile(showsMark ? controller.markedTile : nil, on: sheet, in: view)
        guard !isOnlyShown else { return }

        showPieces(of: sheet, in: view)
        showUsedTiles(controller.showsUsedTiles && !sheet.isUnwrapped ? sheet : nil, in: view)
        // The strip below shows the pictures of the tile in focus.
        moving.path = view.focus == nil && !sheet.moving.isEmpty ? MovingTileMark.path(sheet.moving.map { view.rect($0.area) }) : nil

        swapLayer.isHidden = controller.swapSource == nil
        if let tile = controller.swapSource {
            swapLayer.strokeColor = accent
            swapLayer.path = CGPath(rect: view.rect(sheet.area(ofTile: tile)), transform: nil)
        }

        let selection = controller.selection
        for layer in [selectionBack, selectionFront] { layer.isHidden = selection == nil }
        if let selection {
            if outline?.mask != selection { outline = (selection, selection.outline) }
            let path = outline?.path.transformed(by: transform)
            selectionBack.path = path
            selectionFront.path = path
        } else {
            outline = nil
        }
        march(selection != nil)

        lasso.isHidden = controller.lassoPath.isEmpty
        if let first = controller.lassoPath.first {
            let path = CGMutablePath()
            func middle(_ point: PixelPoint) -> CGPoint { CGPoint(x: CGFloat(point.x) + 0.5, y: CGFloat(point.y) + 0.5).applying(transform) }
            path.move(to: middle(first))
            for point in controller.lassoPath.dropFirst() { path.addLine(to: middle(point)) }
            lasso.path = path
            lasso.strokeColor = accent
        }

        // While its size changes, the brush shows in the middle of the view.
        if controller.isSizing {
            showHover(at: view.pixel(at: CGPoint(x: view.clearArea.midX, y: view.clearArea.midY)), in: view)
        } else if wasSizing {
            hideHover()
        }
        wasSizing = controller.isSizing
        placeHandles(around: controller.isSelecting && controller.isDrawable && controller.lassoPath.isEmpty ? selection : nil, in: view, accent: accent)
        placeSteps(sheet, in: view)
        showMirror(controller, in: view, accent: accent)
    }

    private func march(_ isActive: Bool) {
        guard isActive, !UIAccessibility.isReduceMotionEnabled else { return selectionFront.removeAllAnimations() }
        guard selectionFront.animation(forKey: "march") == nil else { return }
        let march = CABasicAnimation(keyPath: "lineDashPhase")
        march.fromValue = 0
        march.toValue = -12
        march.duration = 0.7
        march.repeatCount = .infinity
        selectionFront.add(march, forKey: "march")
    }

    /// The tile that a finger with the move tool picked, or that is being painted on the model.
    private func showMarkedTile(_ tile: PixelPoint?, on sheet: Sheet, in view: PixelCanvasView) {
        for layer in [markBack, markFront] { layer.isHidden = tile == nil }
        guard let tile, sheet.contains(tile: tile) else { return }
        // In the corner everything is drawn smaller, so lines have to start out wider.
        let unit = 1 / (view.cornerScale ?? 1), path = sheet.isUnwrapped ? outline(of: view.controller.markedFaces, in: view) : CGPath(rect: view.rect(sheet.area(ofTile: tile)).insetBy(dx: -unit, dy: -unit), transform: nil)
        for (layer, width) in [(markBack, 5), (markFront, 2.5)] as [(CAShapeLayer, CGFloat)] {
            layer.path = path
            layer.lineWidth = width * unit
        }
        markBack.strokeColor = UIColor.white.cgColor
        markFront.strokeColor = view.tintColor.cgColor
    }

    private func outline(of faces: [Face], in view: PixelCanvasView) -> CGPath {
        let path = CGMutablePath()
        for face in faces {
            path.addLines(between: face.outline.map { CGPoint(x: $0.x, y: $0.y).applying(view.pixelTransform) })
            path.closeSubpath()
        }
        return path
    }

    /// Shows what belongs together on a texture. From far away there would be nothing but lines.
    private func showPieces(of sheet: Sheet, in view: PixelCanvasView) {
        let lines = sheet.isUnwrapped && CanvasSettings.shared.showsGrid ? view.editor.textureLooks.lines(of: sheet, in: view.controller.shownProject) : nil, tile = CGFloat(sheet.tileSize) * view.scale
        borders.path = tile > 6 ? lines?.borders.transformed(by: view.pixelTransform) : nil
        bordersBack.path = borders.path
        folds.path = tile > 24 ? lines?.folds.transformed(by: view.pixelTransform) : nil
    }

    // MARK: Mirror

    /// The lines that everything is repeated across, each with a handle at its start.
    private func showMirror(_ controller: PixelController, in view: PixelCanvasView, accent: CGColor) {
        let lines = CGMutablePath(), knobs = CGMutablePath(), arrows = CGMutablePath(), area = view.clearArea
        mirrorPlaces = []
        for axis in 0..<2 {
            guard let line = controller.mirrorLine(axis) else { continue }
            let frame = view.rect(line.area), isUpright = axis == 0, half = CGFloat(line.place) / 2
            let at = (isUpright ? view.offset.x : view.offset.y) + half * view.scale
            let edge = isUpright ? frame.minY : frame.minX, end = isUpright ? frame.maxY : frame.maxX, low = (isUpright ? area.minY : area.minX) + 4
            // The handle stays in sight when the line reaches past the edge. A button for the next tile has to be free too.
            let hasButton = steps.contains { ($0.x, $0.y) == (isUpright ? (0, -1) : (-1, 0)) && !$0.button.isHidden && $0.button.alpha > 0 }
            var start = max(edge - (hasButton ? 72 : 16), low)
            if hasButton, start > edge - 66 { start = edge + 16 }
            start = min(start, end)
            func point(_ along: CGFloat, _ across: CGFloat = 0) -> CGPoint { isUpright ? CGPoint(x: at + across, y: along) : CGPoint(x: along, y: at + across) }
            lines.move(to: point(start))
            lines.addLine(to: point(end + 10))
            knobs.addEllipse(in: CGRect(origin: point(start), size: .zero).insetBy(dx: -7.5, dy: -7.5))
            for side in [CGFloat(-1), 1] {
                arrows.addLines(between: [point(start - 6, side * 12), point(start, side * 21), point(start + 6, side * 12)])
                arrows.closeSubpath()
            }
            mirrorPlaces.append((axis, point(start)))
        }
        for (layer, path) in [(mirrorBack, lines), (mirrorFront, lines), (mirrorKnobs, knobs), (mirrorArrows, arrows)] {
            layer.isHidden = mirrorPlaces.isEmpty
            layer.path = path
        }
        mirrorFront.strokeColor = accent
        mirrorArrows.fillColor = accent
    }

    /// The line whose handle is under a finger. It does not reach into the tile below, where the finger wants to draw.
    func mirrorHandle(at point: CGPoint) -> Int? {
        mirrorPlaces.first { axis, place in
            let across = axis == 0 ? point.x - place.x : point.y - place.y, along = axis == 0 ? point.y - place.y : point.x - place.x
            return abs(across) < 32 && along > -28 && along < 13
        }?.axis
    }

    // MARK: Used tiles

    /// A small corner on every tile that the model shows.
    private func showUsedTiles(_ sheet: Sheet?, in view: PixelCanvasView) {
        used.isHidden = sheet == nil
        guard let sheet else { return }
        let project = view.editor.project
        let key = project.allLayers.map { AnyHashable($0.mesh.revision) } + [sheet.id, sheet.tileSize, sheet.width, sheet.height] + sheet.moving.map { AnyHashable($0.areas) }
        if usedTiles?.key != key { usedTiles = (key, project.usedTiles(of: sheet)) }
        let path = CGMutablePath(), side = min(CGFloat(sheet.tileSize) * view.scale * 0.3, 14)
        for tile in usedTiles?.tiles ?? [] {
            let frame = view.rect(sheet.area(ofTile: tile).moved(x: -view.wayHome.x, y: -view.wayHome.y))
            guard frame.intersects(view.bounds) else { continue }
            path.addLines(between: [CGPoint(x: frame.minX, y: frame.minY), CGPoint(x: frame.minX + side, y: frame.minY), CGPoint(x: frame.minX, y: frame.minY + side)])
            path.closeSubpath()
        }
        used.path = path
        used.fillColor = view.tintColor.cgColor
        used.strokeColor = UIColor.white.cgColor
        used.lineWidth = side > 8 ? 1 : 0
    }

    // MARK: Handles

    private func placeHandles(around selection: PixelMask?, in view: PixelCanvasView, accent: CGColor) {
        handles.isHidden = selection == nil
        guard let selection else { return handlePlaces = [] }
        let frame = view.rect(selection.bounds)
        // They sit a little outside, so that a small selection can still be grabbed in the middle.
        let place = frame.insetBy(dx: -9, dy: -9)
        let allowed = SelectionHandle.all.filter { handle in
            let isCorner = handle.x != 0 && handle.y != 0
            if min(frame.width, frame.height) < 32 { return handle == SelectionHandle(x: 1, y: 1) }
            return isCorner || (handle.x == 0 ? frame.width : frame.height) > 90
        }
        func point(_ handle: SelectionHandle, on rect: CGRect) -> CGPoint {
            CGPoint(x: rect.midX + CGFloat(handle.x) * rect.width / 2, y: rect.midY + CGFloat(handle.y) * rect.height / 2)
        }
        handlePlaces = allowed.map { ($0, point($0, on: place), point($0, on: frame)) }
        let path = CGMutablePath()
        for (_, place, _) in handlePlaces { path.addEllipse(in: CGRect(x: place.x - 6, y: place.y - 6, width: 12, height: 12)) }
        handles.path = path
        handles.strokeColor = accent
    }

    func handle(at point: CGPoint) -> (handle: SelectionHandle, corner: CGPoint)? {
        handlePlaces.map { ($0, hypot($0.place.x - point.x, $0.place.y - point.y)) }.filter { $0.1 < 22 }
            .min { $0.1 < $1.1 }.map { ($0.0.handle, $0.0.corner) }
    }

    // MARK: Neighbors

    private func placeSteps(_ sheet: Sheet, in view: PixelCanvasView) {
        // A selection has its own handles in the same places.
        let controller = view.controller, isBusy = view.touch.action != .idle || controller.selection != nil
        // They wait where the view is going, so that they never run away from a finger that taps them again and again.
        let frame = view.focus.map { view.restingRect(sheet.workArea(ofTile: $0)) } ?? .zero, area = view.clearArea.insetBy(dx: 14, dy: 14)
        for (x, y, button) in steps {
            let place = Self.stepPlace(x: x, y: y, around: frame, in: area)
            let isCovered = controller.sidePanel?.insetBy(dx: -22, dy: -22).contains(place) ?? false
            let isShown = controller.canStep(x: x, y: y) && !isBusy && !isCovered
            if button.isHidden == isShown { button.isHidden = !isShown }
            button.center = place
        }
    }

    /// Next to a tile, or as far inside of it as a button has to be to stay in sight. Around a tile that is out of sight, all of them wait
    /// together at the edge.
    static func stepPlace(x: Int, y: Int, around tile: CGRect, in area: CGRect) -> CGPoint {
        func along(_ step: Int, _ low: CGFloat, _ high: CGFloat, _ start: CGFloat, _ end: CGFloat) -> CGFloat {
            let gap: CGFloat = 140, first = min(max(low - 34, start), end - gap), last = max(min(high + 34, end), first + gap)
            return step == 0 ? (first + last) / 2 : step < 0 ? first : last
        }
        return CGPoint(x: along(x, tile.minX, tile.maxX, area.minX, area.maxX), y: along(y, tile.minY, tile.maxY, area.minY, area.maxY))
    }

    // MARK: Hover

    /// Shows exactly the pixels that a touch would change.
    func showHover(at point: PixelPoint, in view: PixelCanvasView) {
        let controller = view.controller, region = controller.region(from: point)
        // A pointer only moves the sheet with the move tool, but a Pencil still draws.
        guard controller.tool != .move || controller.hasPencil || controller.isPicking else { return hideHover() }
        let isLine = controller.drawingTool.shape != nil
        let isBrush = controller.drawingTool.isFreehand && !controller.isPicking
        let tip = isBrush || isLine && controller.usesBrush ? BrushTip(size: controller.brushSize, isRound: controller.isRound) : BrushTip()
        var pixels = tip.offsets.map { PixelPoint(x: point.x + $0.x, y: point.y + $0.y) }
        if isBrush, controller.symmetry.isActive {
            pixels = controller.symmetry.copies(of: point, brushSize: tip.size).flatMap { copy in tip.offsets.map { PixelPoint(x: copy.x + $0.x, y: copy.y + $0.y) } }
        }
        let places = Set(pixels.compactMap { region.place($0.x, $0.y) }.filter(controller.isInked))
        guard let first = places.first else { return hideHover() }
        let area = places.reduce(PixelRect(x: first.x, y: first.y, width: 1, height: 1)) { $0.union(PixelRect(x: $1.x, y: $1.y, width: 1, height: 1)) }
        let bits = (area.y..<area.maxY).flatMap { y in (area.x..<area.maxX).map { places.contains(PixelPoint(x: $0, y: y)) } }
        hover.isHidden = false
        hover.path = PixelMask(area, bits: bits)?.outline.transformed(by: view.pixelTransform)
        hover.fillColor = isBrush && controller.drawingTool.usesColor ? controller.color.cgColor : nil
    }

    func hideHover() { hover.isHidden = true }
}

private extension CGPath {
    func transformed(by transform: CGAffineTransform) -> CGPath {
        var transform = transform
        return copy(using: &transform) ?? self
    }
}
