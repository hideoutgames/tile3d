import SwiftUI
import UIKit

/// The flat sheet, ready to be drawn on.
struct PixelCanvas: UIViewRepresentable {
    let editor: Editor
    let sheet: Sheet
    let selection: PixelRect?
    let picked: PixelPoint?
    let color: RGBA

    func makeUIView(context: Context) -> PixelCanvasView { PixelCanvasView(editor: editor) }

    func updateUIView(_ view: PixelCanvasView, context: Context) {
        view.show(sheet, selection: selection, picked: picked, color: color)
    }
}

/// One finger or the Pencil draws, two fingers move and zoom. Once a Pencil has been used, one finger moves the canvas too.
final class PixelCanvasView: UIView {
    private let editor: Editor
    private var controller: PixelController { editor.pixels }

    private let backdrop = CALayer()
    private let imageLayer = CALayer()
    private let pixelGrid = CAShapeLayer()
    private let tileGrid = CAShapeLayer()
    private let frameLayer = CAShapeLayer()
    private let selectionBack = CAShapeLayer()
    private let selectionFront = CAShapeLayer()
    private let hoverLayer = CAShapeLayer()
    private let loupe = CAShapeLayer()

    private var sheet: Sheet?
    private var imageKey: [AnyHashable] = []
    private var scale: CGFloat = 1
    private var offset = CGPoint.zero
    private var fittedSheet: (id: UUID, width: Int, height: Int)?
    private var selection: PixelRect?

    private enum Action { case idle, waiting, draw, navigate }
    private var action = Action.idle
    private var active: [UITouch] = []
    private var mostFingers = 0
    private var hasMoved = false
    private var start = CGPoint.zero
    private var startTime: TimeInterval = 0
    private var lastMiddle = CGPoint.zero
    private var lastSpread: CGFloat = 0
    private var holdTimer: Task<Void, Never>?
    private var toolBeforeHold: PixelTool?
    private static var hasUsedPencil = false

    init(editor: Editor) {
        self.editor = editor
        super.init(frame: .zero)
        isMultipleTouchEnabled = true
        clipsToBounds = true
        imageLayer.magnificationFilter = .nearest
        imageLayer.minificationFilter = .linear
        for layer in [backdrop, imageLayer, pixelGrid, tileGrid, frameLayer, selectionBack, selectionFront, hoverLayer, loupe] {
            // Everything follows the fingers directly, so nothing may animate on its own.
            layer.actions = Dictionary(uniqueKeysWithValues: ["contents", "bounds", "position", "path", "hidden", "lineWidth", "fillColor", "strokeColor", "backgroundColor"].map { ($0, NSNull()) })
            self.layer.addSublayer(layer)
        }
        for layer in [pixelGrid, tileGrid, frameLayer, selectionBack, selectionFront, hoverLayer] { layer.fillColor = nil }
        addGestures()
        isAccessibilityElement = true
        accessibilityLabel = String(localized: "Tile Sheet")
        accessibilityIdentifier = "pixels"
        accessibilityTraits = .allowsDirectInteraction
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: PixelCanvasView, _) in view.updateColors() }
        updateColors()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var editingInteractionConfiguration: UIEditingInteractionConfiguration { .none }

    // MARK: Showing

    func show(_ sheet: Sheet, selection: PixelRect?, picked: PixelPoint?, color: RGBA) {
        self.sheet = sheet
        self.selection = selection
        let key = sheet.contentKey
        if key != imageKey {
            imageKey = key
            imageLayer.contents = sheet.composite.cgImage
        }
        if fittedSheet == nil || fittedSheet! != (sheet.id, sheet.width, sheet.height) { fit() } else { updateLayers() }
        loupe.isHidden = picked == nil
        if let picked {
            let place = CGPoint(x: offset.x + (CGFloat(picked.x) + 0.5) * scale, y: offset.y + (CGFloat(picked.y) + 0.5) * scale - 64)
            loupe.path = UIBezierPath(ovalIn: CGRect(x: place.x - 24, y: place.y - 24, width: 48, height: 48)).cgPath
            loupe.fillColor = color.cgColor
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if fittedSheet == nil { fit() } else { updateLayers() }
    }

    private func updateColors() {
        let traits = traitCollection
        backgroundColor = UIColor(dynamicProvider: { UIColor(white: $0.userInterfaceStyle == .dark ? 0.11 : 0.93, alpha: 1) })
        backdrop.backgroundColor = UIColor(patternImage: Checkerboard.image).resolvedColor(with: traits).cgColor
        let line = UIColor.black.resolvedColor(with: traits)
        pixelGrid.strokeColor = line.withAlphaComponent(0.13).cgColor
        tileGrid.strokeColor = line.withAlphaComponent(0.42).cgColor
        frameLayer.strokeColor = UIColor.separator.resolvedColor(with: traits).cgColor
        pixelGrid.lineWidth = 0.5
        tileGrid.lineWidth = 1
        frameLayer.lineWidth = 1
        selectionBack.strokeColor = UIColor.black.cgColor
        selectionFront.strokeColor = UIColor.white.cgColor
        selectionBack.lineWidth = 2
        selectionFront.lineWidth = 2
        selectionFront.lineDashPattern = [6, 6]
        hoverLayer.strokeColor = UIColor.white.cgColor
        hoverLayer.lineWidth = 1.5
        hoverLayer.shadowOpacity = 0.6
        hoverLayer.shadowRadius = 1
        hoverLayer.shadowOffset = .zero
        loupe.strokeColor = UIColor.white.cgColor
        loupe.lineWidth = 4
        loupe.shadowOpacity = 0.3
        loupe.shadowRadius = 6
        loupe.shadowOffset = CGSize(width: 0, height: 2)
    }

    /// Room that floating controls take up around the drawing.
    private var clearArea: CGRect { bounds.inset(by: safeAreaInsets).inset(by: UIEdgeInsets(top: 16, left: 92, bottom: 86, right: Metrics.panelWidth + 40)) }

    private func fit() {
        guard let sheet, bounds.width > 0 else { return }
        fittedSheet = (sheet.id, sheet.width, sheet.height)
        let area = clearArea
        scale = max(min(area.width / CGFloat(sheet.width), area.height / CGFloat(sheet.height)), 0.1)
        offset = CGPoint(x: area.midX - CGFloat(sheet.width) * scale / 2, y: area.midY - CGFloat(sheet.height) * scale / 2)
        updateLayers()
    }

    private func updateLayers() {
        guard let sheet else { return }
        let frame = CGRect(x: offset.x, y: offset.y, width: CGFloat(sheet.width) * scale, height: CGFloat(sheet.height) * scale)
        backdrop.frame = frame
        imageLayer.frame = frame
        frameLayer.path = CGPath(rect: frame, transform: nil)

        let visible = frame.intersection(bounds)
        pixelGrid.isHidden = scale < 10
        if !pixelGrid.isHidden { pixelGrid.path = lines(every: 1, in: frame, visible: visible) }
        tileGrid.isHidden = CGFloat(sheet.tileSize) * scale < 6
        if !tileGrid.isHidden { tileGrid.path = lines(every: sheet.tileSize, in: frame, visible: visible) }

        for layer in [selectionBack, selectionFront] {
            layer.isHidden = selection == nil
            if let selection { layer.path = CGPath(rect: rect(selection), transform: nil) }
        }
        updateMarching()
    }

    private func updateMarching() {
        guard selection != nil, !UIAccessibility.isReduceMotionEnabled else { return selectionFront.removeAllAnimations() }
        guard selectionFront.animation(forKey: "march") == nil else { return }
        let march = CABasicAnimation(keyPath: "lineDashPhase")
        march.fromValue = 0
        march.toValue = -12
        march.duration = 0.7
        march.repeatCount = .infinity
        selectionFront.add(march, forKey: "march")
    }

    private func lines(every step: Int, in frame: CGRect, visible: CGRect) -> CGPath {
        let path = CGMutablePath(), size = CGFloat(step) * scale
        guard !visible.isNull, size > 0 else { return path }
        var x = frame.minX + max(1, ((visible.minX - frame.minX) / size).rounded(.up)) * size
        while x < min(visible.maxX, frame.maxX - 0.5) {
            path.move(to: CGPoint(x: x, y: visible.minY))
            path.addLine(to: CGPoint(x: x, y: visible.maxY))
            x += size
        }
        var y = frame.minY + max(1, ((visible.minY - frame.minY) / size).rounded(.up)) * size
        while y < min(visible.maxY, frame.maxY - 0.5) {
            path.move(to: CGPoint(x: visible.minX, y: y))
            path.addLine(to: CGPoint(x: visible.maxX, y: y))
            y += size
        }
        return path
    }

    private func rect(_ area: PixelRect) -> CGRect {
        CGRect(x: offset.x + CGFloat(area.x) * scale, y: offset.y + CGFloat(area.y) * scale, width: CGFloat(area.width) * scale, height: CGFloat(area.height) * scale)
    }

    private func pixel(at point: CGPoint) -> PixelPoint {
        PixelPoint(x: Int(((point.x - offset.x) / scale).rounded(.down)), y: Int(((point.y - offset.y) / scale).rounded(.down)))
    }

    private func zoom(by factor: CGFloat, at point: CGPoint) {
        guard let sheet else { return }
        let smallest = min(24 / CGFloat(max(sheet.width, sheet.height)), 1)
        let next = min(max(scale * factor, max(smallest, 0.05)), 120)
        offset = CGPoint(x: point.x - (point.x - offset.x) * next / scale, y: point.y - (point.y - offset.y) * next / scale)
        scale = next
        keepInReach()
    }

    /// Stops the sheet from getting lost outside of the view.
    private func keepInReach() {
        guard let sheet else { return }
        let width = CGFloat(sheet.width) * scale, height = CGFloat(sheet.height) * scale, margin: CGFloat = 80
        offset.x = min(max(offset.x, margin - width), bounds.width - margin)
        offset.y = min(max(offset.y, margin - height), bounds.height - margin)
        updateLayers()
    }

    // MARK: Touches

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        let isPencilDown = active.contains { $0.type == .pencil }
        for touch in touches {
            if isPencilDown, touch.type != .pencil { continue }
            if touch.type == .pencil {
                Self.hasUsedPencil = true
                if !active.isEmpty { reset(cancelling: true) }
            }
            active.append(touch)
        }
        guard let first = active.first else { return }
        mostFingers = max(mostFingers, active.count)
        hoverLayer.isHidden = true
        if active.count == 1 {
            start = first.location(in: self)
            startTime = first.timestamp
            lastMiddle = start
            action = .waiting
            if first.type == .pencil {
                action = .draw
                controller.begin(at: pixel(at: first.preciseLocation(in: self)))
            } else {
                startHoldTimer()
            }
        } else if action != .draw || first.timestamp - startTime < 0.2 && !hasMoved {
            if action == .draw { controller.cancel() }
            holdTimer?.cancel()
            action = .navigate
            lastMiddle = middle
            lastSpread = spread
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let first = active.first else { return }
        switch action {
        case .idle: break
        case .waiting:
            let place = first.location(in: self)
            guard hypot(place.x - start.x, place.y - start.y) > 6 else { return }
            holdTimer?.cancel()
            hasMoved = true
            if Self.hasUsedPencil {
                action = .navigate
                lastMiddle = place
            } else {
                action = .draw
                controller.begin(at: pixel(at: start))
                controller.move(to: pixel(at: place))
            }
        case .draw:
            hasMoved = true
            for touch in event?.coalescedTouches(for: first) ?? [first] { controller.move(to: pixel(at: touch.preciseLocation(in: self))) }
        case .navigate:
            let place = middle, gap = spread
            if !hasMoved, hypot(place.x - lastMiddle.x, place.y - lastMiddle.y) < 5, abs(gap - lastSpread) < 6 { return }
            if !hasMoved {
                hasMoved = true
                lastMiddle = place
                lastSpread = gap
                return
            }
            offset.x += place.x - lastMiddle.x
            offset.y += place.y - lastMiddle.y
            if active.count >= 2, lastSpread > 1 { zoom(by: gap / lastSpread, at: place) } else { keepInReach() }
            lastMiddle = place
            lastSpread = gap
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        let first = active.first
        active.removeAll { touches.contains($0) }
        guard active.isEmpty, let first else {
            lastMiddle = middle
            lastSpread = spread
            return
        }
        let isTap = !hasMoved && first.timestamp - startTime < 0.35
        switch action {
        case .waiting:
            controller.begin(at: pixel(at: start))
            controller.end()
        case .draw: controller.end()
        case .navigate where isTap && mostFingers == 2: editor.undo()
        case .navigate where isTap && mostFingers >= 3: editor.redo()
        default: break
        }
        reset(cancelling: false)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { reset(cancelling: true) }

    private func reset(cancelling: Bool) {
        holdTimer?.cancel()
        if cancelling, action == .draw { controller.cancel() }
        if let toolBeforeHold { controller.tool = toolBeforeHold }
        toolBeforeHold = nil
        active = []
        action = .idle
        mostFingers = 0
        hasMoved = false
    }

    /// Resting a finger picks the color below it.
    private func startHoldTimer() {
        holdTimer = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(420))
            guard !Task.isCancelled, let self, action == .waiting, controller.tool != .select else { return }
            toolBeforeHold = controller.tool
            controller.tool = .picker
            action = .draw
            controller.begin(at: pixel(at: start))
        }
    }

    private var middle: CGPoint {
        let points = active.map { $0.location(in: self) }, count = CGFloat(max(points.count, 1))
        return CGPoint(x: points.reduce(0) { $0 + $1.x } / count, y: points.reduce(0) { $0 + $1.y } / count)
    }

    private var spread: CGFloat {
        guard active.count >= 2 else { return 0 }
        let a = active[0].location(in: self), b = active[1].location(in: self)
        return hypot(a.x - b.x, a.y - b.y)
    }

    // MARK: Pointer and Pencil hover

    private func addGestures() {
        addGestureRecognizer(UIHoverGestureRecognizer(target: self, action: #selector(hover)))
        let scroll = UIPanGestureRecognizer(target: self, action: #selector(scroll))
        scroll.allowedScrollTypesMask = .all
        scroll.allowedTouchTypes = []
        addGestureRecognizer(scroll)
        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(pinch))
        pinch.allowedTouchTypes = [UITouch.TouchType.indirectPointer.rawValue as NSNumber]
        addGestureRecognizer(pinch)
    }

    @objc private func hover(_ recognizer: UIHoverGestureRecognizer) {
        let isActive = recognizer.state == .began || recognizer.state == .changed
        hoverLayer.isHidden = !isActive
        guard isActive else { return }
        let point = pixel(at: recognizer.location(in: self))
        let size = controller.tool == .pencil || controller.tool == .eraser ? controller.brushSize : 1
        let area = PixelRect(x: point.x - (size - 1) / 2, y: point.y - (size - 1) / 2, width: size, height: size)
        hoverLayer.path = CGPath(rect: rect(area), transform: nil)
    }

    @objc private func scroll(_ recognizer: UIPanGestureRecognizer) {
        let move = recognizer.translation(in: self)
        offset.x += move.x
        offset.y += move.y
        recognizer.setTranslation(.zero, in: self)
        keepInReach()
    }

    @objc private func pinch(_ recognizer: UIPinchGestureRecognizer) {
        zoom(by: recognizer.scale, at: recognizer.location(in: self))
        recognizer.scale = 1
    }
}
