import MetalKit
import SwiftUI

/// The flat sheet, ready to be drawn on. It watches the editor on its own, so drawing does not update any other view.
struct PixelCanvasHost: UIViewRepresentable {
    let editor: Editor

    func makeUIView(context: Context) -> PixelCanvasView { PixelCanvasView(editor: editor) }
    func updateUIView(_ view: PixelCanvasView, context: Context) {}
}

/// One finger or the Pencil draws, two fingers move and zoom. Once a Pencil has been used, one finger moves the canvas too.
final class PixelCanvasView: MTKView, MTKViewDelegate {
    let editor: Editor
    var controller: PixelController { editor.pixels }
    private let renderer = SheetRenderer()
    let overlay = PixelOverlay()

    // MARK: Place of the sheet

    private(set) var scale: CGFloat = 1
    private(set) var offset = CGPoint.zero
    private var dimming: CGFloat = 0
    private var repeating: CGFloat = 0
    /// The tile that is not dimmed. Stays known while it fades back into the sheet.
    private var brightArea: PixelRect?
    private var fitted: Fitted?
    private var fittedArea = CGRect.zero
    private var fittedInsets = UIEdgeInsets.zero
    private var fittedSize = CGSize.zero
    /// The view has been moved since it was arranged, so it must not jump back on its own.
    private var isMovedByHand = false
    private var flight: Flight?
    private var link: CADisplayLink?

    /// What the view was last arranged for. Anything else needs a new place.
    private struct Fitted: Equatable {
        var sheet: UUID
        var width: Int
        var height: Int
        var focus: PixelPoint?
        var isRepeating: Bool
        var showAllCount: Int
    }

    /// A move of the view in progress, described by the sheet pixel in its middle.
    private struct Flight {
        var from: (center: CGPoint, scale: CGFloat, dimming: CGFloat, repeating: CGFloat)
        var to: (center: CGPoint, scale: CGFloat, dimming: CGFloat, repeating: CGFloat)
        var start = CACurrentMediaTime()
        static let duration = 0.36
    }

    var touch = PixelTouch()

    init(editor: Editor) {
        self.editor = editor
        super.init(frame: .zero, device: renderer?.device)
        delegate = self
        isPaused = true
        enableSetNeedsDisplay = true
        presentsWithTransaction = true
        colorPixelFormat = SheetRenderer.colorFormat
        (layer as? CAMetalLayer)?.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        isMultipleTouchEnabled = true
        clipsToBounds = true
        overlay.install(in: self)
        overlay.onStep = { [weak self] x, y in self?.controller.step(x: x, y: y) }
        addGestures()
        accessibilityIdentifier = "pixels"
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: PixelCanvasView, _) in view.setNeedsDisplay() }
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    override var editingInteractionConfiguration: UIEditingInteractionConfiguration { .none }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { stopFlight() }
        setNeedsDisplay()
    }

    // MARK: Drawing

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) { setNeedsDisplay() }

    func draw(in view: MTKView) {
        guard bounds.width > 0 else { return }
        withObservationTracking {
            guard let sheet = controller.shownSheet else { return }
            arrange(sheet)
            if let focus = controller.focus { brightArea = sheet.area(ofTile: focus) } else if dimming == 0 { brightArea = nil }
            renderer?.draw(SheetScene(
                sheet: sheet, offset: offset, scale: scale, focus: brightArea, dimming: dimming, repeating: repeating,
                barHeight: editor.hidesTools ? 0 : safeAreaInsets.top, showsGrid: CanvasSettings.shared.showsGrid && !editor.hidesTools,
                showsFrame: !editor.hidesTools, traits: traitCollection), in: self)
            overlay.update(for: self, sheet: sheet)
            let area = clearArea, middle = sheet.tile(at: pixel(at: CGPoint(x: area.midX, y: area.midY)))
            controller.visibleTile = PixelPoint(x: min(max(middle.x, 0), sheet.columns - 1), y: min(max(middle.y, 0), sheet.rows - 1))
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in self?.setNeedsDisplay() }
        }
    }

    // MARK: Moving the view

    /// Room that floating controls leave for the drawing.
    var clearArea: CGRect {
        if editor.hidesTools { return bounds.insetBy(dx: 40, dy: 40) }
        let isNarrow = bounds.width < 1000
        let right = CanvasSettings.shared.foldsPanels ? 90 : Metrics.panelWidth + 40
        return bounds.inset(by: safeAreaInsets).inset(by: UIEdgeInsets(top: isNarrow ? 128 : 66, left: 92, bottom: 86, right: right))
    }

    /// Shows a new sheet at once and flies to a new tile.
    private func arrange(_ sheet: Sheet) {
        let wanted = Fitted(sheet: sheet.id, width: sheet.width, height: sheet.height, focus: controller.focus, isRepeating: controller.isRepeating && controller.focus != nil,
            showAllCount: controller.showAllCount)
        let area = clearArea
        guard wanted != fitted || area != fittedArea else { return }
        // Turning the iPad needs a new place at once, while folding a panel or choosing a tile leaves time to follow.
        let isCalm = fittedSize == bounds.size && fittedInsets == safeAreaInsets, isSame = wanted == fitted
        let isSameSheet = fitted?.sheet == wanted.sheet && fitted?.width == wanted.width
        let isGrown = isSameSheet && fitted?.height != wanted.height && fitted?.focus == wanted.focus
        let shift = CGPoint(x: area.midX - fittedArea.midX, y: area.midY - fittedArea.midY)
        (fitted, fittedArea, fittedInsets, fittedSize) = (wanted, area, safeAreaInsets, bounds.size)
        // A sheet that got a few more rows stays where it is.
        if isGrown, wanted.focus != nil { return }
        var place = place(for: wanted, in: sheet)
        if isSame, isMovedByHand {
            // Keeps the same pixels in the middle of the free area.
            place = (CGPoint(x: centerPixel.x - shift.x / scale, y: centerPixel.y - shift.y / scale), scale)
        }
        isMovedByHand = isSame && isMovedByHand
        let end = (center: place.center, scale: place.scale, dimming: wanted.focus == nil ? CGFloat(0) : 1, repeating: wanted.isRepeating ? CGFloat(1) : 0)
        if isSameSheet, isCalm, !UIAccessibility.isReduceMotionEnabled, window != nil {
            flight = Flight(from: (centerPixel, scale, dimming, repeating), to: end)
            startLink()
        } else {
            stopFlight()
            show(end)
        }
    }

    private func place(for wanted: Fitted, in sheet: Sheet) -> (center: CGPoint, scale: CGFloat) {
        let area = clearArea
        var target = CGRect(x: 0, y: 0, width: sheet.width, height: sheet.height)
        if let focus = wanted.focus {
            target = sheet.area(ofTile: focus).cgRect
            // Some of the surroundings stay visible: the neighbors to tap on, or the repeats to compare with.
            target = target.insetBy(dx: -target.width * (wanted.isRepeating ? 0.42 : 0.14), dy: -target.height * (wanted.isRepeating ? 0.42 : 0.14))
        }
        let scale = max(min(area.width / target.width, area.height / target.height), 0.05)
        // The middle of the free area is not the middle of the view.
        let shift = CGPoint(x: (area.midX - bounds.midX) / scale, y: (area.midY - bounds.midY) / scale)
        return (CGPoint(x: target.midX - shift.x, y: target.midY - shift.y), scale)
    }

    /// The sheet pixel in the middle of the view.
    private var centerPixel: CGPoint { CGPoint(x: (bounds.midX - offset.x) / scale, y: (bounds.midY - offset.y) / scale) }

    private func show(_ state: (center: CGPoint, scale: CGFloat, dimming: CGFloat, repeating: CGFloat)) {
        scale = state.scale
        offset = CGPoint(x: bounds.midX - state.center.x * scale, y: bounds.midY - state.center.y * scale)
        (dimming, repeating) = (state.dimming, state.repeating)
    }

    private func startLink() {
        guard link == nil else { return }
        let link = CADisplayLink(target: self, selector: #selector(stepFlight))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    private func stopFlight() {
        link?.invalidate()
        link = nil
        flight = nil
    }

    /// Ends a flight early when a finger takes over. Whatever fades keeps its final look.
    private func landFlight() {
        guard let flight else { return }
        (dimming, repeating) = (flight.to.dimming, flight.to.repeating)
        stopFlight()
    }

    @objc private func stepFlight() {
        guard let flight else { return stopFlight() }
        let time = min((CACurrentMediaTime() - flight.start) / Flight.duration, 1), t = CGFloat(1 - pow(1 - time, 3))
        let scale = flight.from.scale * pow(flight.to.scale / flight.from.scale, t)
        // Zooming in, the target has to arrive in the middle at the same pace as it grows.
        let way = abs(flight.to.scale - flight.from.scale) < 0.001 ? t : (1 / flight.from.scale - 1 / scale) / (1 / flight.from.scale - 1 / flight.to.scale)
        func mix(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat) -> CGFloat { a + (b - a) * t }
        show((
            center: CGPoint(x: mix(flight.from.center.x, flight.to.center.x, way), y: mix(flight.from.center.y, flight.to.center.y, way)), scale: scale,
            dimming: mix(flight.from.dimming, flight.to.dimming, t), repeating: mix(flight.from.repeating, flight.to.repeating, t)))
        if time >= 1 { stopFlight() }
        setNeedsDisplay()
    }

    func zoom(by factor: CGFloat, at point: CGPoint) {
        guard let sheet = controller.sheet else { return }
        landFlight()
        let smallest = min(24 / CGFloat(max(sheet.width, sheet.height)), 1)
        let next = min(max(scale * factor, max(smallest, 0.05)), 120)
        offset = CGPoint(x: point.x - (point.x - offset.x) * next / scale, y: point.y - (point.y - offset.y) * next / scale)
        scale = next
        keepInReach()
    }

    func pan(by move: CGPoint) {
        landFlight()
        offset.x += move.x
        offset.y += move.y
        keepInReach()
    }

    /// Stops the sheet from getting lost outside of the view.
    private func keepInReach() {
        guard let sheet = controller.sheet else { return }
        isMovedByHand = true
        let width = CGFloat(sheet.width) * scale, height = CGFloat(sheet.height) * scale, margin: CGFloat = 80
        offset.x = min(max(offset.x, margin - width), bounds.width - margin)
        offset.y = min(max(offset.y, margin - height), bounds.height - margin)
        setNeedsDisplay()
    }

    /// Zooming far out from a tile goes back to the whole sheet.
    func leaveFocusIfSmall() {
        guard controller.focus != nil, let sheet = controller.sheet else { return }
        let area = clearArea
        if CGFloat(sheet.tileSize) * scale < min(area.width, area.height) * 0.3 { controller.leaveFocus() }
    }

    // MARK: Converting

    func pixel(at point: CGPoint) -> PixelPoint {
        PixelPoint(x: Int(((point.x - offset.x) / scale).rounded(.down)), y: Int(((point.y - offset.y) / scale).rounded(.down)))
    }

    /// The nearest corner between pixels, for dragging the edge of a selection.
    func pixelCorner(at point: CGPoint) -> PixelPoint {
        PixelPoint(x: Int(((point.x - offset.x) / scale).rounded()), y: Int(((point.y - offset.y) / scale).rounded()))
    }

    func rect(_ area: PixelRect) -> CGRect {
        CGRect(x: offset.x + CGFloat(area.x) * scale, y: offset.y + CGFloat(area.y) * scale, width: CGFloat(area.width) * scale, height: CGFloat(area.height) * scale)
    }

    var pixelTransform: CGAffineTransform { CGAffineTransform(a: scale, b: 0, c: 0, d: scale, tx: offset.x, ty: offset.y) }
}
