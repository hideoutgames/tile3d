import UIKit
import UniformTypeIdentifiers

/// The fingers on the flat canvas and what they are doing.
struct PixelTouch {
    enum Action: Equatable {
        case idle, waiting, draw, pick, navigate
        /// Moves the line of the mirror that belongs to an axis.
        case mirror(Int)
    }

    var action = Action.idle
    var movesMirror: Bool { if case .mirror = action { true } else { false } }
    var active: [UITouch] = []
    var mostFingers = 0
    var hasMoved = false
    var start = CGPoint.zero
    var startTime: TimeInterval = 0
    var lastMiddle = CGPoint.zero
    var lastSpread: CGFloat = 0
    var holdTimer: Task<Void, Never>?
    /// The corner to scale from, and how far the finger is away from it.
    var handleOffset: CGPoint?
    var modifiers: UIKeyModifierFlags = []
    /// A dot that is only kept when no second tap follows.
    var pendingTap: Task<Void, Never>?
    var tapLocation = CGPoint.zero
}

extension PixelCanvasView {
    private static let holdDelay = Duration.milliseconds(380)
    /// A second finger that lands this soon was meant to land together with the first.
    private static let gatherTime: TimeInterval = 0.15
    private static let doubleTapDelay = Duration.milliseconds(260)

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        let isPencilDown = touch.active.contains { $0.type == .pencil }
        for new in touches {
            // A resting hand never disturbs the Pencil.
            if isPencilDown, new.type != .pencil { continue }
            if new.type == .pencil {
                controller.hasPencil = true
                if !touch.active.isEmpty { reset(cancelling: true) }
            }
            touch.active.append(new)
        }
        // A palm that lands during a Pencil stroke changes nothing, and must not start the stroke again.
        guard touches.contains(where: touch.active.contains), let first = touch.active.first else { return }
        if cornerScale == nil {
            editor.lastTouch = first.location(in: self)
            becomeFirstResponder()
        }
        // Several fingers can land in the same event, so this must not wait for a first one on its own.
        if touch.startTime == 0 { touch.startTime = first.timestamp }
        touch.mostFingers = max(touch.mostFingers, touch.active.count)
        overlay.hideHover()
        if touch.active.count == 1 {
            touch.start = first.preciseLocation(in: self)
            touch.lastMiddle = touch.start
            if finishDoubleTap() { return }
            touch.action = .waiting
            guard canEdit else { return }
            if let axis = overlay.mirrorHandle(at: touch.start) {
                touch.action = .mirror(axis)
            } else if controller.isPicking {
                touch.action = .pick
                pick(at: touch.start)
            } else if first.type == .pencil, !isElsewhere(touch.start) {
                startDrawing(pressure: pressure(of: first))
            } else if first.type != .pencil {
                startHoldTimer()
            }
        } else if touch.action == .pick || touch.movesMirror {
            return
        } else if touch.action != .draw || first.type != .pencil && (event?.timestamp ?? 0) - touch.startTime < Self.gatherTime {
            // A second finger that arrives later makes shapes regular instead.
            if touch.action == .draw {
                controller.cancel()
                touch.hasMoved = false
            }
            touch.holdTimer?.cancel()
            touch.action = .navigate
            touch.lastMiddle = middle
            touch.lastSpread = spread
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let first = touch.active.first else { return }
        touch.modifiers = event?.modifierFlags ?? []
        switch touch.action {
        case .idle: break
        case .waiting:
            let place = first.location(in: self)
            guard hypot(place.x - touch.start.x, place.y - touch.start.y) > 6 / (cornerScale ?? 1) else { return }
            touch.holdTimer?.cancel()
            touch.hasMoved = true
            if !canEdit || isElsewhere(touch.start) || first.type != .pencil && movesWithOneFinger && !canGrabSelection(at: touch.start) {
                touch.action = .navigate
                touch.lastMiddle = place
            } else {
                startDrawing(pressure: 1)
                draw(to: place, pressure: 1)
            }
        case .draw:
            touch.hasMoved = true
            for new in event?.coalescedTouches(for: first) ?? [first] { draw(to: new.preciseLocation(in: self), pressure: pressure(of: new)) }
        case .pick:
            pick(at: first.location(in: self))
        case .mirror(let axis):
            let place = first.preciseLocation(in: self)
            guard touch.hasMoved || hypot(place.x - touch.start.x, place.y - touch.start.y) > 4 else { return }
            touch.hasMoved = true
            controller.moveMirror(axis, to: axis == 0 ? (place.x - offset.x) / scale : (place.y - offset.y) / scale, reach: 8 / scale)
        case .navigate:
            navigate()
        }
    }

    /// In the corner, touches only move the view.
    private var canEdit: Bool { cornerScale == nil && !editor.history.isLooking }
    /// Whoever draws with the Pencil has a finger free to move the sheet.
    private var movesWithOneFinger: Bool { controller.tool == .move || controller.hasPencil && !CanvasSettings.shared.drawsWithFinger }

    private func navigate() {
        let place = middle, gap = spread, isFirst = !touch.hasMoved
        let slack = 1 / (cornerScale ?? 1)
        if isFirst, hypot(place.x - touch.lastMiddle.x, place.y - touch.lastMiddle.y) < 5 * slack, abs(gap - touch.lastSpread) < 6 * slack { return }
        touch.hasMoved = true
        if !isFirst {
            pan(by: CGPoint(x: place.x - touch.lastMiddle.x, y: place.y - touch.lastMiddle.y))
            if touch.active.count >= 2, touch.lastSpread > 1 { zoom(by: gap / touch.lastSpread, at: place) }
        }
        touch.lastMiddle = place
        touch.lastSpread = gap
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        let first = touch.active.first
        touch.active.removeAll { touches.contains($0) }
        guard touch.active.isEmpty, let first else {
            touch.lastMiddle = middle
            touch.lastSpread = spread
            // Lifting the finger that draws ends the drawing, whatever the others do.
            if let first, touches.contains(first), touch.action == .draw || touch.action == .pick { finishTouch(isTap: false) }
            return
        }
        finishTouch(isTap: !touch.hasMoved && first.timestamp - touch.startTime < 0.35)
        reset(cancelling: false)
    }

    private func finishTouch(isTap: Bool) {
        switch touch.action {
        case .waiting: if canEdit { tap(at: touch.start) }
        case .draw: controller.end()
        case .pick: controller.endPicking(keeping: true)
        case .mirror:
            controller.dragLabel = nil
            controller.settleMirror()
            if isTap { controller.showsMirrorPanel = true }
        case .navigate where isTap && cornerScale == nil && touch.mostFingers == 2: editor.undo()
        case .navigate where isTap && cornerScale == nil && touch.mostFingers >= 3: editor.redo()
        case .navigate: leaveFocusIfSmall()
        case .idle: break
        }
        touch.action = .idle
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { reset(cancelling: true) }

    private func reset(cancelling: Bool) {
        touch.holdTimer?.cancel()
        if cancelling, touch.action == .draw { controller.cancel() }
        if cancelling, touch.action == .pick { controller.endPicking(keeping: false) }
        if cancelling, touch.movesMirror {
            controller.cancelMirror()
            controller.dragLabel = nil
        }
        let (pending, place) = (touch.pendingTap, touch.tapLocation)
        touch = PixelTouch()
        (touch.pendingTap, touch.tapLocation) = (pending, place)
        setNeedsDisplay()
    }

    // MARK: Drawing

    private func startDrawing(pressure: Float) {
        touch.action = .draw
        if controller.drawingTool.selects, let (handle, corner) = overlay.handle(at: touch.start) {
            touch.handleOffset = CGPoint(x: corner.x - touch.start.x, y: corner.y - touch.start.y)
            controller.beginScaling(handle)
        } else {
            controller.begin(at: pixel(at: touch.start), pressure: pressure)
        }
    }

    private func draw(to place: CGPoint, pressure: Float) {
        let isRegular = touch.active.count > 1 || touch.modifiers.contains(.shift)
        if let offset = touch.handleOffset {
            controller.move(to: pixelCorner(at: CGPoint(x: place.x + offset.x, y: place.y + offset.y)), isRegular: isRegular)
        } else {
            controller.move(to: pixel(at: place), pressure: pressure, isRegular: isRegular)
        }
    }

    private func pressure(of touch: UITouch) -> Float {
        guard touch.type == .pencil, touch.maximumPossibleForce > 0 else { return 1 }
        return min(Float(touch.force / touch.maximumPossibleForce) * 1.8, 1)
    }

    private func canGrabSelection(at point: CGPoint) -> Bool {
        guard controller.tool.selects, let selection = controller.selection else { return false }
        return overlay.handle(at: point) != nil || rect(selection.bounds).contains(point)
    }

    /// Whether a place is dimmed, so that touching it cannot draw.
    private func isElsewhere(_ point: CGPoint) -> Bool {
        guard let sheet = controller.sheet, let focus, !controller.isRepeating, !canGrabSelection(at: point) else { return false }
        let pixel = pixel(at: point)
        return !sheet.workArea(ofTile: focus).contains(pixel.x, pixel.y)
    }

    /// The pixel that people see somewhere. Around a picture of a moving tile, that is not the one next to it on the sheet.
    private func shownPixel(at point: CGPoint) -> PixelPoint { isElsewhere(point) ? pixel(at: point).moved(by: wayHome) : pixel(at: point) }

    // MARK: Taps

    private func tap(at place: CGPoint) {
        guard !editor.references.putAway(), let sheet = controller.sheet else { return }
        let point = pixel(at: place), tile = sheet.tile(at: point)
        if controller.swapSource != nil { return controller.swap(with: tile) }
        // Tapping another tile goes there.
        if isElsewhere(place) { return controller.go(to: sheet.tile(at: shownPixel(at: place))) }
        if controller.tool == .move {
            guard sheet.contains(tile: tile) else { return }
            if sheet.isUnwrapped { return controller.note(point, on: sheet) }
            controller.pick(tile)
        } else {
            controller.begin(at: point, isTap: true)
            guard isTileSmall(sheet), sheet.contains(tile: tile) else { return controller.end() }
        }
        touch.tapLocation = place
        touch.pendingTap = Task { [weak self] in
            try? await Task.sleep(for: Self.doubleTapDelay)
            guard !Task.isCancelled, let self else { return }
            touch.pendingTap = nil
            controller.end()
        }
    }

    /// Only a sheet that is zoomed out has tiles to zoom into. Close up, two quick taps are two dots.
    private func isTileSmall(_ sheet: Sheet) -> Bool {
        focus == nil && !sheet.isUnwrapped && CGFloat(sheet.tileSize) * scale < min(clearArea.width, clearArea.height) * 0.5
    }

    /// Takes back the dot of a first tap and opens the tile when a second tap follows in the same place.
    private func finishDoubleTap() -> Bool {
        guard let pending = touch.pendingTap, let sheet = controller.sheet else { return false }
        pending.cancel()
        touch.pendingTap = nil
        guard hypot(touch.start.x - touch.tapLocation.x, touch.start.y - touch.tapLocation.y) < 24 else {
            controller.end()
            return false
        }
        controller.cancel()
        // The move tool can also go back this way, because its taps have nothing else to do.
        if focus == nil { controller.focus(on: sheet.tile(at: pixel(at: touch.tapLocation))) } else { controller.leaveFocus() }
        touch.action = .idle
        return true
    }

    // MARK: Picking

    /// Resting a finger picks the color below it.
    private func startHoldTimer() {
        guard controller.tool != .move, controller.tool != .glow, !controller.tool.selects, controller.swapSource == nil else { return }
        touch.holdTimer = Task { [weak self] in
            try? await Task.sleep(for: Self.holdDelay)
            guard !Task.isCancelled, let self, touch.action == .waiting else { return }
            touch.action = .pick
            controller.isPicking = true
            pick(at: touch.start)
        }
    }

    private func pick(at place: CGPoint) {
        guard let sheet = controller.sheet else { return }
        let found = shownPixel(at: place)
        // Repeated tiles show pixels of the one in focus.
        let point = controller.isRepeating ? controller.region(from: found).place(found.x, found.y) ?? found : found
        controller.pick(at: point, sheet: sheet.id, location: convert(place, to: nil))
    }

    private var middle: CGPoint {
        let points = touch.active.map { $0.location(in: self) }, count = CGFloat(max(points.count, 1))
        return CGPoint(x: points.reduce(0) { $0 + $1.x } / count, y: points.reduce(0) { $0 + $1.y } / count)
    }

    private var spread: CGFloat {
        guard touch.active.count >= 2 else { return 0 }
        let a = touch.active[0].location(in: self), b = touch.active[1].location(in: self)
        return hypot(a.x - b.x, a.y - b.y)
    }

    // MARK: Pointer

    func addGestures() {
        addGestureRecognizer(UIHoverGestureRecognizer(target: self, action: #selector(hover)))
        let scroll = UIPanGestureRecognizer(target: self, action: #selector(scroll))
        scroll.allowedScrollTypesMask = .all
        scroll.allowedTouchTypes = []
        addGestureRecognizer(scroll)
        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(pinch))
        pinch.allowedTouchTypes = [UITouch.TouchType.indirectPointer.rawValue as NSNumber]
        addGestureRecognizer(pinch)
        addInteraction(UIDropInteraction(delegate: self))
    }

    @objc private func hover(_ recognizer: UIHoverGestureRecognizer) {
        guard recognizer.state == .began || recognizer.state == .changed, touch.action == .idle, canEdit else { return overlay.hideHover() }
        overlay.showHover(at: pixel(at: recognizer.location(in: self)), in: self)
    }

    @objc private func scroll(_ recognizer: UIPanGestureRecognizer) {
        pan(by: recognizer.translation(in: self))
        recognizer.setTranslation(.zero, in: self)
    }

    @objc private func pinch(_ recognizer: UIPinchGestureRecognizer) {
        zoom(by: recognizer.scale, at: recognizer.location(in: self))
        recognizer.scale = 1
        if recognizer.state == .ended { leaveFocusIfSmall() }
    }
}

// MARK: Edit menu

/// Answers the commands that every app has in its Edit menu and on a keyboard.
extension PixelCanvasView {
    override var canBecomeFirstResponder: Bool { true }

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        switch action {
        case #selector(copy(_:)), #selector(selectAll(_:)): true
        case #selector(cut(_:)): controller.selection != nil
        case #selector(paste(_:)): UIPasteboard.general.hasImages
        default: super.canPerformAction(action, withSender: sender)
        }
    }

    override func copy(_ sender: Any?) { controller.copySelection() }
    override func cut(_ sender: Any?) { controller.cutSelection() }
    override func paste(_ sender: Any?) { controller.paste() }
    override func selectAll(_ sender: Any?) { controller.selectAll() }
}

// MARK: Dropping pictures

/// Pictures dragged in from other apps land on the sheet where they are dropped, ready to be moved. Beside the sheet, or when they
/// are larger than all of it, they are something to look at while drawing.
extension PixelCanvasView: UIDropInteractionDelegate {
    func dropInteraction(_ interaction: UIDropInteraction, canHandle session: any UIDropSession) -> Bool {
        cornerScale == nil && session.hasItemsConforming(toTypeIdentifiers: [UTType.image.identifier])
    }

    private func isOnSheet(_ session: any UIDropSession) -> Bool {
        let pixel = shownPixel(at: session.location(in: self))
        return controller.sheet?.bounds.contains(pixel.x, pixel.y) ?? false
    }

    func dropInteraction(_ interaction: UIDropInteraction, sessionDidUpdate session: any UIDropSession) -> UIDropProposal {
        UIDropProposal(operation: isOnSheet(session) && !(controller.isDrawable && canEdit) ? .forbidden : .copy)
    }

    func dropInteraction(_ interaction: UIDropInteraction, performDrop session: any UIDropSession) {
        let place = session.location(in: self), window = convert(place, to: nil)
        guard isOnSheet(session), let provider = session.items.first?.itemProvider, let sheet = controller.sheet else {
            return editor.references.add(session.items.map(\.itemProvider), at: window)
        }
        let tile = sheet.tile(at: shownPixel(at: place)), size = PixelSize(width: sheet.width, height: sheet.height)
        _ = provider.loadDataRepresentation(for: .image) { [weak editor] data, _ in
            let fits = data.flatMap(Reference.size).map { $0.width <= size.width && $0.height <= size.height } ?? false, image = fits ? data.flatMap(PixelImage.init(data:)) : nil
            Task { @MainActor [weak editor] in
                guard let editor else { return }
                guard let image else { return editor.references.add([{ data }], at: window) }
                guard let sheet = editor.pixels.sheet else { return }
                editor.pixels.place(image, on: sheet.contains(tile: tile) ? tile : nil)
            }
        }
    }
}
