import MetalKit
import SwiftUI

/// The flat sheet. One finger or the Pencil draws, two fingers move and zoom. With the move tool, or once a Pencil has been
/// used, one finger moves the sheet too.
///
/// It watches the editor on its own, so drawing does not update any other view.
final class PixelCanvasView: MTKView, MTKViewDelegate {
    let editor: Editor
    var controller: PixelController { editor.pixels }
    private let renderer = SheetRenderer()
    let overlay = PixelOverlay()

    /// Set while the view sits in the corner: how much smaller than it is it looks there. It can only be moved and zoomed then.
    var cornerScale: CGFloat? {
        didSet { if cornerScale != oldValue { setNeedsDisplay() } }
    }
    /// What the bars of the system cover.
    var barInsets = UIEdgeInsets.zero {
        didSet { if barInsets != oldValue { setNeedsDisplay() } }
    }
    /// The tile in focus. The corner always shows more of the sheet than that.
    var focus: PixelPoint? {
        guard cornerScale == nil, let focus = controller.focus else { return nil }
        // An earlier state of the sheet may have been smaller.
        if editor.history.isLooking, let sheet = controller.shownSheet, focus.x >= sheet.columns || focus.y >= sheet.rows { return nil }
        return focus
    }
    /// Whether this is only there to be looked at, without anything of what people are working with.
    var isOnlyShown: Bool { cornerScale != nil || editor.history.isLooking }

    // MARK: Place of the sheet

    private(set) var scale: CGFloat = 1
    private(set) var offset = CGPoint.zero
    /// The way from the picture in focus to the tile that it belongs to. The sheet around it is the one around that tile.
    private(set) var wayHome = PixelPoint.zero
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
    private var nightfall = Nightfall()
    private let tileTimer = TileTimer()
    /// Whether nothing but the picture of a moving tile is different from the last image.
    private var isTick = false

    /// What the view was last arranged for. Anything else needs a new place.
    private struct Fitted: Equatable {
        var sheet: UUID
        var width: Int
        var height: Int
        var focus: PixelPoint?
        /// The tile itself while one of its pictures is in focus.
        var home: PixelPoint?
        var isRepeating: Bool
        var showAllCount: Int
        /// In the corner, the view follows this tile.
        var marked: PixelPoint?
        var isInCorner: Bool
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

    override func setNeedsDisplay() {
        isTick = false
        super.setNeedsDisplay()
    }

    func draw(in view: MTKView) {
        guard bounds.width > 0 else { return }
        // Everything is watched already as long as nothing has changed. Watching it again for every picture of a tile would pile up.
        if isTick { return drawSheet() }
        isTick = true
        withObservationTracking(drawSheet) { [weak self] in
            Task { @MainActor [weak self] in self?.setNeedsDisplay() }
        }
    }

    private func drawSheet() {
        guard let sheet = controller.shownSheet else { return }
        turnPage(to: focus.map(sheet.wayHome(fromTile:)) ?? .zero)
        arrange(sheet)
        if let focus { brightArea = sheet.workArea(ofTile: focus) } else if dimming == 0 { brightArea = nil }
        let isClean = cornerScale != nil, time = CACurrentMediaTime(), night = nightfall.amount(isNight: editor.needsNight, at: time)
        // Light can only be seen at night here, and whoever paints with it wants to see all of it.
        let movesLights = editor.movesLights && night > 0 && !controller.isDrawing
        renderer?.draw(SheetScene(
            sheet: sheet, offset: offset, scale: scale, focus: brightArea, dimming: dimming, repeating: repeating,
            barHeight: isClean || editor.hidesTools ? 0 : barInsets.top, showsGrid: CanvasSettings.shared.showsGrid && !isClean,
            showsFrame: !isClean, shownScale: cornerScale ?? 1, night: night, levels: movesLights ? LightLevels(at: time) : .full, picture: focus == nil ? ShownPicture() : controller.shownPicture(at: time),
            traits: dayTraits), in: self)
        let tile = controller.playsPictures ? controller.focusedPicture?.tile.nextChange(after: time) : nil
        let light = movesLights ? renderer.flatMap { LightLevels.nextChange(after: time, of: $0.lightMotions) } : nil
        tileTimer.wake(at: [tile, light].compactMap(\.self).min()) { [weak self] in self?.tick() }
        if nightfall.isMoving { Task { [weak self] in self?.tick() } }
        overlay.update(for: self, sheet: sheet)
        let area = clearArea, middle = sheet.tile(at: pixel(at: CGPoint(x: area.midX, y: area.midY)))
        controller.visibleTile = PixelPoint(x: min(max(middle.x, 0), sheet.columns - 1), y: min(max(middle.y, 0), sheet.rows - 1))
        if let focus { controller.seesFocus = restingRect(sheet.workArea(ofTile: focus)).intersects(area) }
    }

    private func tick() { super.setNeedsDisplay() }

    // MARK: Moving the view

    /// Room that floating controls leave for the drawing.
    var clearArea: CGRect {
        if let cornerScale {
            // The part that can be seen in the corner, which is the middle of the view.
            let size = PixelStage.pictureSize, margin: CGFloat = 16
            let seen = CGSize(width: (size.width - margin) / cornerScale, height: (size.height - margin) / cornerScale)
            return CGRect(x: bounds.midX - seen.width / 2, y: bounds.midY - seen.height / 2, width: seen.width, height: seen.height)
        }
        if editor.hidesTools { return bounds.insetBy(dx: 40, dy: 40) }
        let isNarrow = PixelStage.isNarrow(bounds.width)
        var right = CanvasSettings.shared.foldsPanels ? 90 : Metrics.panelWidth + 40
        // Panels in a second column push the sheet aside, as long as enough of it stays in sight.
        let panel = controller.sidePanel
        if let panel, panel.minX > 460 { right = max(right, bounds.width - panel.minX + 24) }
        // The size of the brush keeps its place even while it is not shown, so that the sheet stays where it is.
        var insets = UIEdgeInsets(top: isNarrow ? 128 : 66, left: 132, bottom: 86, right: right)
        if controller.focusedPicture != nil { insets.bottom += PictureStrip.height + PictureStrip.gap + 8 }
        var area = bounds.inset(by: barInsets).inset(by: insets)
        // In a narrow window the second column stands right above the sheet, which goes below it as long as there is room.
        if let panel, isNarrow, panel.minX < area.maxX, area.maxY - panel.maxY > 250 { (area.origin.y, area.size.height) = (panel.maxY + 8, area.maxY - panel.maxY - 8) }
        return area
    }

    /// Pictures of a moving tile can be anywhere on the sheet, but on screen each one takes the place of the one before.
    private func turnPage(to way: PixelPoint) {
        guard way != wayHome else { return }
        let step = wayHome.way(to: way)
        func moved(_ center: CGPoint) -> CGPoint { CGPoint(x: center.x - CGFloat(step.x), y: center.y - CGFloat(step.y)) }
        offset = CGPoint(x: offset.x + CGFloat(step.x) * scale, y: offset.y + CGFloat(step.y) * scale)
        if var flight {
            (flight.from.center, flight.to.center) = (moved(flight.from.center), moved(flight.to.center))
            self.flight = flight
        }
        brightArea = brightArea?.moved(x: -step.x, y: -step.y)
        wayHome = way
    }

    /// Shows a new sheet at once and flies to a new tile.
    private func arrange(_ sheet: Sheet) {
        let wanted = Fitted(
            sheet: sheet.id, width: sheet.width, height: sheet.height, focus: focus, home: focus.map(sheet.home(ofTile:)),
            isRepeating: controller.isRepeating && focus != nil, showAllCount: controller.showAllCount, marked: cornerScale == nil ? nil : controller.markedTile, isInCorner: cornerScale != nil)
        let area = clearArea
        guard wanted != fitted || area != fittedArea else { return }
        if area == fittedArea, isInSight(wanted, in: sheet) { return fitted = wanted }
        // Turning the iPad needs a new place at once, while folding a panel or choosing a tile leaves time to follow.
        let isCalm = fittedSize == bounds.size && fittedInsets == barInsets, isSameSheet = fitted?.sheet == wanted.sheet && fitted?.width == wanted.width
        // A tile stays where it is when its sheet gets a few more rows, and when another picture of it comes into focus.
        var known = fitted ?? wanted
        if wanted.home != nil, known.home == wanted.home { (known.focus, known.height) = (wanted.focus, wanted.height) }
        let isSame = fitted != nil && known == wanted, isStill = isSame && area == fittedArea
        let shift = CGPoint(x: area.midX - fittedArea.midX, y: area.midY - fittedArea.midY)
        (fitted, fittedArea, fittedInsets, fittedSize) = (wanted, area, barInsets, bounds.size)
        if isStill { return remember(resting, in: sheet) }
        var place = place(for: wanted, in: sheet)
        if isSame, isMovedByHand {
            // Keeps the same pixels in the middle of the free area.
            place = (CGPoint(x: resting.center.x - shift.x / resting.scale, y: resting.center.y - shift.y / resting.scale), resting.scale)
        } else if !wanted.isInCorner, let known = controller.views[sheet.id, wanted.focus] {
            // Comes back to where it was before the model, another sheet or another mode.
            place = (CGPoint(x: known.center.x - (area.midX - bounds.midX) / known.scale, y: known.center.y - (area.midY - bounds.midY) / known.scale), known.scale)
            isMovedByHand = true
        } else {
            isMovedByHand = false
        }
        remember(place, in: sheet)
        let end = (center: place.center, scale: place.scale, dimming: wanted.focus == nil ? CGFloat(0) : 1, repeating: wanted.isRepeating ? CGFloat(1) : 0)
        if isSameSheet, isCalm, !UIAccessibility.isReduceMotionEnabled, window != nil {
            flight = Flight(from: (centerPixel, scale, dimming, repeating), to: end)
            startLink()
        } else {
            stopFlight()
            show(end)
        }
    }

    /// Whether nothing changed except for the marked tile, and that tile can be seen already.
    private func isInSight(_ wanted: Fitted, in sheet: Sheet) -> Bool {
        guard var known = fitted, let marked = wanted.marked else { return false }
        known.marked = marked
        return known == wanted && clearArea.contains(rect(sheet.area(ofTile: marked)))
    }

    private func place(for wanted: Fitted, in sheet: Sheet) -> (center: CGPoint, scale: CGFloat) {
        let area = clearArea
        if let cornerScale { return cornerPlace(for: wanted.marked, in: sheet, area: area, tileSize: 18 / cornerScale) }
        var target = CGRect(x: 0, y: 0, width: sheet.width, height: sheet.height)
        if let focus = wanted.focus {
            target = sheet.workArea(ofTile: focus).cgRect
            // Some of the surroundings stay visible: the neighbors to tap on, or the repeats to compare with.
            target = target.insetBy(dx: -target.width * (wanted.isRepeating ? 0.42 : 0.14), dy: -target.height * (wanted.isRepeating ? 0.42 : 0.14))
        }
        let scale = max(min(area.width / target.width, area.height / target.height), 0.05)
        // The middle of the free area is not the middle of the view.
        let shift = CGPoint(x: (area.midX - bounds.midX) / scale, y: (area.midY - bounds.midY) / scale)
        return (CGPoint(x: target.midX - shift.x, y: target.midY - shift.y), scale)
    }

    /// The whole sheet. If that makes its tiles too small to be made out, the surroundings of the tile that is being worked on.
    private func cornerPlace(for tile: PixelPoint?, in sheet: Sheet, area: CGRect, tileSize: CGFloat) -> (center: CGPoint, scale: CGFloat) {
        let width = CGFloat(sheet.width), height = CGFloat(sheet.height), whole = min(area.width / width, area.height / height)
        guard let tile, whole * CGFloat(sheet.tileSize) < tileSize * 0.7 else { return (CGPoint(x: width / 2, y: height / 2), whole) }
        let scale = tileSize / CGFloat(sheet.tileSize), target = sheet.area(ofTile: tile).cgRect
        /// Stays inside of the sheet as long as the sheet is larger than the area.
        func middle(_ wanted: CGFloat, of length: CGFloat, seen: CGFloat) -> CGFloat {
            length <= seen ? length / 2 : min(max(wanted, seen / 2), length - seen / 2)
        }
        return (CGPoint(x: middle(target.midX, of: width, seen: area.width / scale), y: middle(target.midY, of: height, seen: area.height / scale)), scale)
    }

    /// Where the view is, or where it will be as soon as it has arrived.
    private var resting: (center: CGPoint, scale: CGFloat) { flight.map { ($0.to.center, $0.to.scale) } ?? (centerPixel, scale) }

    /// Keeps a place that somebody has moved the view to.
    private func remember(_ place: (center: CGPoint, scale: CGFloat), in sheet: Sheet) {
        guard isMovedByHand, cornerScale == nil else { return }
        let area = clearArea, shift = CGPoint(x: (area.midX - bounds.midX) / place.scale, y: (area.midY - bounds.midY) / place.scale)
        controller.views[sheet.id, focus] = SheetViews.View(center: CGPoint(x: place.center.x + shift.x, y: place.center.y + shift.y), scale: place.scale)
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
        let away = CGPoint(x: CGFloat(wayHome.x) * scale, y: CGFloat(wayHome.y) * scale)
        offset.x = min(max(offset.x - away.x, margin - width), bounds.width - margin) + away.x
        offset.y = min(max(offset.y - away.y, margin - height), bounds.height - margin) + away.y
        remember((centerPixel, scale), in: sheet)
        setNeedsDisplay()
    }

    /// Zooming far out from a tile goes back to the whole sheet.
    func leaveFocusIfSmall() {
        guard focus != nil, let sheet = controller.sheet else { return }
        let area = clearArea
        guard CGFloat(sheet.tileSize) * scale < min(area.width, area.height) * 0.3 else { return }
        // Whoever zooms out wants to see everything, not the place from before.
        controller.views[sheet.id, nil] = nil
        controller.leaveFocus()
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

    /// Where an area will be as soon as the view has arrived.
    func restingRect(_ area: PixelRect) -> CGRect {
        let (center, scale) = resting
        return CGRect(
            x: bounds.midX + (CGFloat(area.x) - center.x) * scale, y: bounds.midY + (CGFloat(area.y) - center.y) * scale,
            width: CGFloat(area.width) * scale, height: CGFloat(area.height) * scale)
    }

    var pixelTransform: CGAffineTransform { CGAffineTransform(a: scale, b: 0, c: 0, d: scale, tx: offset.x, ty: offset.y) }
}
