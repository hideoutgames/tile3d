import MetalKit
import SwiftUI

/// A finger, Pencil or pointer position on the 3D canvas.
struct CanvasTouch {
    var location: CGPoint
    var size: CGSize
    var camera: OrbitCamera
    var isPencil = false
    /// From 0 to 1. Fingers always press fully.
    var pressure: Float = 1

    var ray: Ray { camera.ray(through: location, in: size) }
}

/// What a mode does with touches on the 3D canvas.
@MainActor
protocol CanvasController: AnyObject {
    func tap(_ touch: CanvasTouch)
    /// Whether a drag that starts here edits. Otherwise it turns the camera.
    func canGrab(_ touch: CanvasTouch) -> Bool
    func beginStroke(_ touch: CanvasTouch)
    func moveStroke(_ touch: CanvasTouch)
    func endStroke()
    func cancelStroke()
    func hover(_ touch: CanvasTouch?)
    /// Shown when a finger rests on the canvas without moving.
    func menu(_ touch: CanvasTouch) -> UIMenu?
    func decorate(_ frame: inout SceneFrame, size: CGSize)
    /// How far the current drag has changed something, such as "8 px".
    var dragLabel: String? { get }
    /// Whether two fingers turn the view as well as zoom, because one finger is busy with the model.
    var turnsWithTwoFingers: Bool { get }
    /// Whether two fingers move the view as well as zoom, because there is nothing else to do.
    var slidesWithTwoFingers: Bool { get }
    /// Whether the view moves up and down with the fingers. Otherwise it moves along the floor.
    var slidesUpright: Bool { get }
    /// Height of a panel along the bottom that the view compass has to stay clear of.
    var bottomInset: CGFloat { get }
    /// Width of whatever sits in the bottom trailing corner, where the view compass would be otherwise.
    var trailingInset: CGFloat { get }
    /// Fingers only edit where `canGrab` allows it, whatever the settings are and however long they rest.
    var editsOnlyWhereGrabbed: Bool { get }
    /// Called when another mode takes over.
    func finish()
    /// Called after undo and redo, when selected things may be gone.
    func validate()
}

extension CanvasController {
    var dragLabel: String? { nil }
    var turnsWithTwoFingers: Bool { false }
    var slidesWithTwoFingers: Bool { false }
    var slidesUpright: Bool { false }
    var bottomInset: CGFloat { 0 }
    var trailingInset: CGFloat { 0 }
    var editsOnlyWhereGrabbed: Bool { false }
    func finish() {}
    func validate() {}
    func tap(_ touch: CanvasTouch) {}
    func canGrab(_ touch: CanvasTouch) -> Bool { false }
    func beginStroke(_ touch: CanvasTouch) {}
    func moveStroke(_ touch: CanvasTouch) {}
    func endStroke() {}
    func cancelStroke() {}
    func hover(_ touch: CanvasTouch?) {}
    func menu(_ touch: CanvasTouch) -> UIMenu? { nil }
    func decorate(_ frame: inout SceneFrame, size: CGSize) {}
}

/// The 3D view of the model.
struct SceneCanvas: UIViewRepresentable {
    let editor: Editor

    func makeUIView(context: Context) -> SceneCanvasView { SceneCanvasView(editor: editor) }
    func updateUIView(_ view: SceneCanvasView, context: Context) {}
}

final class SceneCanvasView: MTKView, MTKViewDelegate, UIEditMenuInteractionDelegate {
    private let editor: Editor
    /// Set while the view is shown smaller than it is. It can only be turned and zoomed then.
    var previewScale: CGFloat? {
        didSet { if previewScale != oldValue { setNeedsDisplay() } }
    }
    private var isPreview: Bool { previewScale != nil }
    /// Whether fingers can only turn and zoom, because nothing here may change right now.
    private var isOnlyShown: Bool { isPreview || editor.history.isLooking }
    /// Where the canvas is. Modes with two canvases have a stage of their own.
    enum Home { case scene, pixels, level, map }
    private let home: Home
    /// Maps are seen from straight above. Fingers slide and zoom them, but never turn them.
    private var isMap: Bool { home == .map }
    private let renderer = Renderer()
    private var pace = CanvasPace()
    private var nightfall = Nightfall()
    private var restTimer: Task<Void, Never>?
    private let tileTimer = TileTimer()
    /// Whether nothing but the picture of a moving tile is different from the last image.
    private var isTick = false
    private var lastKind = CanvasPace.Kind.still
    /// Called with the time at which an image has reached the screen. Only set while the speed is measured.
    static var onPresented: (@Sendable (CFTimeInterval) -> Void)?
    private var touches = TouchTracker()
    private var glide: Glide?
    private var glideLink: CADisplayLink?
    private var pendingMenu: UIMenu?
    private lazy var editMenu = UIEditMenuInteraction(delegate: self)

    init(editor: Editor, home: Home = .scene) {
        (self.editor, self.home) = (editor, home)
        super.init(frame: .zero, device: renderer?.device)
        delegate = self
        isPaused = true
        enableSetNeedsDisplay = true
        colorPixelFormat = Renderer.colorFormat
        (layer as? CAMetalLayer)?.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        isMultipleTouchEnabled = true
        isAccessibilityElement = true
        accessibilityLabel = home == .map ? String(localized: "Map") : String(localized: "Model")
        accessibilityIdentifier = "canvas"
        accessibilityTraits = .allowsDirectInteraction
        addInteraction(editMenu)
        addInteraction(UIDropInteraction(delegate: editor.references.drop))
        addPointerGestures()
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: SceneCanvasView, _) in view.setNeedsDisplay() }
        // Moving tiles stand still while another app is in front.
        NotificationCenter.default.addObserver(self, selector: #selector(comeBack), name: UIScene.willEnterForegroundNotification, object: nil)
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    /// Three finger drags move the camera, so the system editing gestures stay off here.
    override var editingInteractionConfiguration: UIEditingInteractionConfiguration { .none }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { stopGlide() }
        setNeedsDisplay()
    }

    private var camera: OrbitCamera {
        get { isMap ? editor.levels.mapCamera : editor.camera }
        set { if isMap { editor.levels.mapCamera = newValue } else { editor.camera = newValue } }
    }

    private var controller: (any CanvasController)? {
        // A picture, a light or the camera in the scene has all touches for itself while it is being adjusted.
        if isOnlyShown { return nil }
        if editor.references.adjusted != nil { return editor.references }
        return editor.lights.adjusted != nil ? editor.lights : editor.pictureCamera.adjusted != nil ? editor.pictureCamera : editor.canvasController
    }

    // MARK: Drawing

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) { setNeedsDisplay() }

    override func setNeedsDisplay() {
        isTick = false
        super.setNeedsDisplay()
    }

    private var lag: Task<Void, Never>?

    /// The small side of a level may lag behind a little while somebody draws on the large one, because nobody looks at both at once.
    private func sceneChanged() {
        guard isPreview, home == .level || home == .map, editor.canvasFingers > 0 else { return setNeedsDisplay() }
        guard lag == nil else { return }
        lag = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(80))
            self?.lag = nil
            self?.setNeedsDisplay()
        }
    }

    func draw(in view: MTKView) {
        guard bounds.width > 0 else { return }
        let isTick = isTick, time = CACurrentMediaTime()
        self.isTick = true
        func next() -> SceneFrame {
            editor.sceneFrame(
                camera: camera, colors: CanvasColors(dayTraits), size: bounds.size, isPreview: isPreview, isMap: isMap, night: nightfall.amount(isNight: editor.isNight && !isMap, at: time))
        }
        // Everything is watched already as long as nothing has changed. Watching it again for every picture of a tile would pile up.
        let frame = isTick ? next() : withObservationTracking(next) { [weak self] in
            Task { @MainActor [weak self] in self?.sceneChanged() }
        }
        let start = CACurrentMediaTime(), isHeld = !touches.active.isEmpty
        // The next picture of a tile is no movement. It gets the same detail as the image before, or the canvas would keep changing between
        // sharp and soft.
        let kind = isTick ? lastKind : pace.next(frame.camera, at: start, isHeld: isHeld), detail = pace.detail(for: kind), onPresented = Self.onPresented
        lastKind = kind
        renderer?.draw(frame, detail: detail, in: self) { [weak self] time, duration in
            onPresented?(time)
            // Images that never made it to the screen have no time.
            guard kind != .still, !isTick, time > start else { return }
            Task { @MainActor [weak self] in self?.pace.add(delay: time - start, duration: duration, of: kind) }
        }
        waitForNextPicture(after: time)
        // Night falls by itself as well, and nothing else changes with it.
        if nightfall.isMoving { Task { [weak self] in self?.tick() } }

        guard !isTick else { return }
        restTimer?.cancel()
        guard detail != .full else { return }
        restTimer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(CanvasPace.pause(isHeld: isHeld) + 0.01))
            if !Task.isCancelled { self?.setNeedsDisplay() }
        }
    }

    /// Draws again as soon as a tile in sight shows its next picture or a light gets darker or brighter, and not before.
    private func waitForNextPicture(after time: Double) {
        let tiles = editor.movesTiles ? renderer?.movingTiles.map { $0.nextChange(after: time) }.min() : nil
        let lights = editor.movesLights ? renderer.flatMap { LightLevels.nextChange(after: time, of: $0.lightMotions) } : nil
        tileTimer.wake(at: [tiles, lights].compactMap(\.self).min()) { [weak self] in self?.tick() }
    }

    @objc private func comeBack() { setNeedsDisplay() }

    private func tick() {
        if let scene = window?.windowScene, scene.activationState != .background { super.setNeedsDisplay() }
    }

    // MARK: Touches

    /// While one canvas fades into the other, the touches already belong to the new one.
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let isCurrent = switch editor.mode {
        case .pixel: home == .pixels
        case .level: home == .level || home == .map
        case .model, .rig, .animate, .export: home == .scene
        }
        return isCurrent ? super.hitTest(point, with: event) : nil
    }

    /// `turn` is what two fingers do while one finger draws: they turn and zoom at once. With `slide`, they move the view and zoom.
    private enum Action { case idle, waiting, orbit, zoom, turn, slide, pan, stroke }

    private struct TouchTracker {
        var action = Action.idle
        var active: [UITouch] = []
        var mostFingers = 0
        var start = CGPoint.zero
        var last = CGPoint.zero
        var lastSpread: CGFloat = 0
        var startTime: TimeInterval = 0
        var hasMoved = false
        var holdTimer: Task<Void, Never>?
        var isHolding = false
        var velocity = CGPoint.zero
        var lastTime: TimeInterval = 0
    }

    private static let moveThreshold: CGFloat = 8
    private static let holdDelay = Duration.milliseconds(280)
    private static let previewDelay = Duration.milliseconds(90)
    /// A second finger that lands this soon was meant to land together with the first.
    private static let gatherTime: TimeInterval = 0.15

    private var drawsWithFinger: Bool { controller?.editsOnlyWhereGrabbed == false && CanvasSettings.shared.drawsWithFinger }
    private var turnsWithTwoFingers: Bool { isMap || drawsWithFinger || controller?.turnsWithTwoFingers == true }
    /// Felt in an Apple Pencil Pro or a trackpad when a drag snaps to the next step.
    private lazy var feedback = UICanvasFeedbackGenerator(view: self)

    private func canvasTouch(_ touch: UITouch) -> CanvasTouch {
        let isPencil = touch.type == .pencil
        let force = touch.maximumPossibleForce > 0 ? Float(touch.force / touch.maximumPossibleForce) : 1
        return CanvasTouch(
            location: touch.preciseLocation(in: self), size: bounds.size, camera: camera, isPencil: isPencil,
            pressure: isPencil ? min(force * 1.6, 1) : 1)
    }

    private func canvasTouch(at point: CGPoint) -> CanvasTouch { CanvasTouch(location: point, size: bounds.size, camera: camera) }

    /// The compass, when a finger came down there. On its own, it only turns the view.
    private func compass(of touch: UITouch) -> CompassTouchView? { touch.view as? CompassTouchView }

    override func touchesBegan(_ new: Set<UITouch>, with event: UIEvent?) {
        stopGlide()
        let isDrawingWithPencil = touches.active.contains { $0.type == .pencil }
        for touch in new {
            // A resting hand never disturbs the Pencil.
            if isDrawingWithPencil, touch.type != .pencil { continue }
            if touch.type == .pencil, !touches.active.isEmpty { resetTouches(cancelling: true) }
            touches.active.append(touch)
        }
        // A palm that lands during a Pencil stroke changes nothing, and must not start the stroke again.
        guard new.contains(where: touches.active.contains), let first = touches.active.first else { return }
        if !isPreview { editor.canvasFingers = touches.active.count }
        editor.lastTouch = first.location(in: self)
        // Several fingers can land in the same event, so this must not wait for a first one on its own.
        if touches.startTime == 0 { touches.startTime = first.timestamp }
        touches.mostFingers = max(touches.mostFingers, touches.active.count)
        switch touches.active.count {
        case 1:
            touches.start = first.location(in: self)
            touches.last = touches.start
            touches.lastTime = first.timestamp
            touches.action = .waiting
            if first.type != .pencil, !isOnlyShown, compass(of: first) == nil, canRest(first) { startHoldTimer(first) }
        case 2:
            let isGathering = turnsWithTwoFingers && first.type != .pencil && (event?.timestamp ?? 0) - touches.startTime < Self.gatherTime
            guard touches.action != .stroke || touches.isHolding && !touches.hasMoved || isGathering else { return }
            if touches.action == .stroke {
                controller?.cancelStroke()
                touches.hasMoved = false
            }
            touches.holdTimer?.cancel()
            controller?.hover(nil)
            touches.action = turnsWithTwoFingers ? .turn : controller?.slidesWithTwoFingers == true ? .slide : .zoom
            touches.lastSpread = spread
            touches.last = middle
        case 3:
            guard touches.action != .stroke else { return }
            touches.action = .pan
            touches.last = middle
        default:
            break
        }
    }

    override func touchesMoved(_ moved: Set<UITouch>, with event: UIEvent?) {
        guard let first = touches.active.first else { return }
        switch touches.action {
        case .idle: break
        case .waiting:
            let location = first.location(in: self)
            let threshold = (first.type == .pencil ? 3 : Self.moveThreshold) / (previewScale ?? 1)
            guard hypot(location.x - touches.start.x, location.y - touches.start.y) > threshold else { return }
            touches.holdTimer?.cancel()
            touches.hasMoved = true
            touches.last = location
            var start = canvasTouch(first)
            start.location = touches.start
            let isTurning = event?.buttonMask.contains(.secondary) ?? false
            if let controller, !isTurning, compass(of: first) == nil, first.type == .pencil || drawsWithFinger || controller.canGrab(start) {
                touches.action = .stroke
                controller.beginStroke(start)
                controller.moveStroke(canvasTouch(first))
            } else {
                touches.action = .orbit
                controller?.hover(nil)
            }
        case .orbit:
            let location = first.location(in: self)
            let speed: CGFloat = compass(of: first) == nil ? 1 : 2, delta = CGPoint(x: (location.x - touches.last.x) * speed, y: (location.y - touches.last.y) * speed)
            turn(by: delta)
            let elapsed = max(first.timestamp - touches.lastTime, 0.001)
            let current = CGPoint(x: delta.x / elapsed, y: delta.y / elapsed)
            touches.velocity = CGPoint(x: touches.velocity.x * 0.6 + current.x * 0.4, y: touches.velocity.y * 0.6 + current.y * 0.4)
            touches.last = location
            touches.lastTime = first.timestamp
        case .zoom:
            let newSpread = spread
            if abs(newSpread - touches.lastSpread) > (touches.hasMoved ? 0 : 6) {
                touches.hasMoved = true
                if touches.lastSpread > 1 { camera.zoom(by: Float(newSpread / touches.lastSpread)) }
                touches.lastSpread = newSpread
            }
        case .turn, .slide:
            let location = middle, newSpread = spread
            let delta = CGPoint(x: location.x - touches.last.x, y: location.y - touches.last.y)
            guard touches.hasMoved || hypot(delta.x, delta.y) > 6 || abs(newSpread - touches.lastSpread) > 10 else { return }
            touches.hasMoved = true
            if touches.action == .turn { turn(by: delta) } else { slide(by: delta) }
            if touches.lastSpread > 1 { zoom(by: Float(newSpread / touches.lastSpread), around: location) }
            touches.last = location
            touches.lastSpread = newSpread
        case .pan:
            let location = middle
            let delta = CGPoint(x: location.x - touches.last.x, y: location.y - touches.last.y)
            if touches.hasMoved || hypot(delta.x, delta.y) > 6 {
                touches.hasMoved = true
                editor.movesOrbitPoint = !isPreview && !isMap
                slide(by: delta)
                touches.last = location
            }
        case .stroke:
            touches.hasMoved = touches.hasMoved || hypot(first.location(in: self).x - touches.start.x, first.location(in: self).y - touches.start.y) > 6
            if touches.isHolding, !touches.hasMoved { return }
            let label = controller?.dragLabel
            for touch in event?.coalescedTouches(for: first) ?? [first] { controller?.moveStroke(canvasTouch(touch)) }
            if let label, let next = controller?.dragLabel, next != label { feedback.alignmentOccurred(at: first.location(in: self)) }
        }
    }

    override func touchesEnded(_ ended: Set<UITouch>, with event: UIEvent?) {
        let first = touches.active.first
        touches.active.removeAll { ended.contains($0) }
        if !isPreview { editor.canvasFingers = touches.active.count }
        guard touches.active.isEmpty, let first else {
            // Lifting one of several fingers ends the gesture calmly instead of turning it into another one.
            if [.zoom, .turn, .slide, .pan].contains(touches.action), touches.active.count < 2 { touches.action = .idle }
            return
        }
        let elapsed = first.timestamp - touches.startTime
        let wasTap = !touches.hasMoved && elapsed < 0.35
        switch (touches.action, touches.mostFingers) {
        case (.waiting, 1):
            if let compass = compass(of: first) {
                compass.wasTapped(at: first.location(in: compass))
                break
            }
            var touch = canvasTouch(first)
            touch.location = touches.start
            let isTaken = !isOnlyShown && (editor.references.putAway() || editor.lights.takes(touch) || editor.pictureCamera.takes(touch))
            if isTaken { controller?.hover(nil) } else { controller?.tap(touch) }
        case (.stroke, _):
            if touches.isHolding, !touches.hasMoved {
                controller?.cancelStroke()
                showMenu(at: touches.start)
            } else {
                controller?.endStroke()
                if touches.hasMoved { CanvasTips.noteDrag(on: editor, draws: true) }
            }
        case (.orbit, 1):
            if first.type == .direct, !isOnlyShown { CanvasTips.noteDrag(on: editor, draws: false) }
            if first.timestamp - touches.lastTime < 0.05 { startGlide(touches.velocity) }
        case (_, 2) where wasTap && !isPreview: editor.undo()
        case (_, 3) where wasTap && !isPreview: editor.redo()
        default: break
        }
        resetTouches(cancelling: false)
    }

    override func touchesCancelled(_ cancelled: Set<UITouch>, with event: UIEvent?) { resetTouches(cancelling: true) }

    private func resetTouches(cancelling: Bool) {
        touches.holdTimer?.cancel()
        if cancelling, touches.action == .stroke { controller?.cancelStroke() }
        if touches.action == .pan || editor.movesOrbitPoint { editor.movesOrbitPoint = false }
        touches = TouchTracker()
        if !isPreview { editor.canvasFingers = 0 }
    }

    /// Whether a drag after resting a finger here edits.
    private func canRest(_ touch: UITouch) -> Bool {
        guard let controller, controller.editsOnlyWhereGrabbed else { return true }
        return controller.canGrab(canvasTouch(touch)) || editor.references.canPick(canvasTouch(touch))
    }

    private func startHoldTimer(_ touch: UITouch) {
        touches.holdTimer = Task { [weak self] in
            // Shows first where something will land. Fingers that start to turn the view have moved on by then.
            try? await Task.sleep(for: Self.previewDelay)
            guard !Task.isCancelled, let self, touches.action == .waiting, touches.active.count == 1 else { return }
            controller?.hover(canvasTouch(at: touches.start))
            try? await Task.sleep(for: Self.holdDelay - Self.previewDelay)
            guard !Task.isCancelled, touches.action == .waiting, touches.active.count == 1 else { return }
            touches.action = .stroke
            touches.isHolding = true
            var start = canvasTouch(touch)
            start.location = touches.start
            controller?.beginStroke(start)
        }
    }

    /// Maps slide along with the finger instead.
    private func turn(by delta: CGPoint) {
        if isMap { return camera.pan(by: delta, in: bounds.size) }
        let speed = CanvasSettings.shared.turningSpeed
        camera.orbit(by: CGPoint(x: delta.x * speed, y: delta.y * speed))
    }

    private func slide(by delta: CGPoint) {
        if controller?.slidesUpright == true { camera.slide(by: delta, in: bounds.size) } else { camera.pan(by: delta, in: bounds.size) }
    }

    /// On a map and in Export, the place between the fingers stays there. Whoever turns the view as well keeps the middle.
    private func zoom(by factor: Float, around point: CGPoint) {
        if isMap || controller?.slidesWithTwoFingers == true { camera.zoom(by: factor, around: point, in: bounds.size) } else { camera.zoom(by: factor) }
    }

    private var middle: CGPoint {
        let points = touches.active.map { $0.location(in: self) }
        let count = CGFloat(max(points.count, 1))
        return CGPoint(x: points.reduce(0) { $0 + $1.x } / count, y: points.reduce(0) { $0 + $1.y } / count)
    }

    private var spread: CGFloat {
        guard touches.active.count >= 2 else { return 0 }
        let a = touches.active[0].location(in: self), b = touches.active[1].location(in: self)
        return hypot(a.x - b.x, a.y - b.y)
    }

    // MARK: Glide

    private struct Glide { var velocity: CGPoint }

    private func startGlide(_ velocity: CGPoint) {
        guard hypot(velocity.x, velocity.y) > 120, !UIAccessibility.isReduceMotionEnabled else { return }
        glide = Glide(velocity: velocity)
        let link = CADisplayLink(target: self, selector: #selector(stepGlide))
        link.add(to: .main, forMode: .common)
        glideLink = link
    }

    @objc private func stepGlide(_ link: CADisplayLink) {
        guard var current = glide else { return stopGlide() }
        let time = link.targetTimestamp - link.timestamp
        turn(by: CGPoint(x: current.velocity.x * time, y: current.velocity.y * time))
        let decay = pow(0.004, time)
        current.velocity = CGPoint(x: current.velocity.x * decay, y: current.velocity.y * decay)
        glide = current
        if hypot(current.velocity.x, current.velocity.y) < 12 { stopGlide() }
    }

    private func stopGlide() {
        glideLink?.invalidate()
        glideLink = nil
        glide = nil
    }

    // MARK: Menu

    private func showMenu(at point: CGPoint) {
        let touch = canvasTouch(at: point)
        guard let menu = editor.references.menu(touch, after: controller?.menu(touch)) else { return }
        pendingMenu = menu
        editMenu.presentEditMenu(with: UIEditMenuConfiguration(identifier: nil, sourcePoint: point))
    }

    func editMenuInteraction(_ interaction: UIEditMenuInteraction, menuFor configuration: UIEditMenuConfiguration, suggestedActions: [UIMenuElement]) -> UIMenu? {
        pendingMenu
    }

    // MARK: Pointer and Pencil hover

    private func addPointerGestures() {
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
        switch recognizer.state {
        case .began, .changed: controller?.hover(canvasTouch(at: recognizer.location(in: self)))
        default: controller?.hover(nil)
        }
    }

    @objc private func scroll(_ recognizer: UIPanGestureRecognizer) {
        slide(by: recognizer.translation(in: self))
        recognizer.setTranslation(.zero, in: self)
    }

    @objc private func pinch(_ recognizer: UIPinchGestureRecognizer) {
        zoom(by: Float(recognizer.scale), around: recognizer.location(in: self))
        recognizer.scale = 1
    }
}
