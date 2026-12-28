import MetalKit
import SwiftUI
import simd

/// The model in the middle of the studio. A sprite begins flat, the way it was drawn, and gets its depth in front of everybody.
struct StudioCanvas: UIViewRepresentable {
    let draft: StudioDraft
    /// How much of the window panels cover at its trailing edge, as a share of its width.
    let aside: Float
    let showsEdges: Bool
    @Environment(\.accessibilityReduceMotion) private var isStill

    func makeUIView(context: Context) -> StudioCanvasView { StudioCanvasView(draft: draft) }

    func updateUIView(_ view: StudioCanvasView, context: Context) {
        view.show(draft.model, selection: draft.index, opened: draft.opened, aside: aside, showsEdges: showsEdges, isStill: isStill)
    }
}

final class StudioCanvasView: MTKView, MTKViewDelegate, UIGestureRecognizerDelegate {
    private let draft: StudioDraft
    private let renderer = Renderer()
    private var model = StudioModel()
    private var selection: Int?
    private var showsEdges = true
    /// Where the model stands, so that no panel covers it.
    private var aside: Float = 0
    private var opened = 0
    private var camera = OrbitCamera(target: SIMD3(0, 0.5, 0), yaw: 0.6, pitch: 0.35, distance: 6)
    /// The outline of every part, for the one in hand.
    private var contours: [(part: Int, contour: Contour)] = []

    /// How deep everything is while a new sprite comes up, from flat to 1.
    private var growth: Float = 1
    /// Where the view is on its way to. It comes with a new sprite, or when a box takes the place of its parts.
    private var arrival: (start: CFTimeInterval, time: Double, from: OrbitCamera, to: OrbitCamera, grows: Bool)?
    /// The part in hand while somebody pulls at it: how deep it was, and where the finger came down along the way that it moves.
    private var drag: (handle: DepthHandle, depth: Int, reach: Float)?

    init(draft: StudioDraft) {
        self.draft = draft
        super.init(frame: .zero, device: renderer?.device)
        delegate = self
        colorPixelFormat = Renderer.colorFormat
        (layer as? CAMetalLayer)?.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        (isPaused, enableSetNeedsDisplay) = (true, true)
        isMultipleTouchEnabled = true
        isAccessibilityElement = true
        accessibilityLabel = String(localized: "Model")
        accessibilityIdentifier = "studio canvas"
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: StudioCanvasView, _) in view.setNeedsDisplay() }

        let turn = UIPanGestureRecognizer(target: self, action: #selector(turn)), slide = UIPanGestureRecognizer(target: self, action: #selector(slide))
        turn.maximumNumberOfTouches = 1
        (slide.minimumNumberOfTouches, slide.maximumNumberOfTouches) = (2, 3)
        for recognizer in [turn, slide, UIPinchGestureRecognizer(target: self, action: #selector(zoom)), UITapGestureRecognizer(target: self, action: #selector(tap))] as [UIGestureRecognizer] {
            recognizer.delegate = self
            addGestureRecognizer(recognizer)
        }
        // The same as on the canvas of the modes.
        for (fingers, action) in [(2, #selector(stepBack)), (3, #selector(stepForward))] {
            let recognizer = UITapGestureRecognizer(target: self, action: action)
            recognizer.numberOfTouchesRequired = fingers
            addGestureRecognizer(recognizer)
        }
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    func show(_ model: StudioModel, selection: Int?, opened: Int, aside: Float, showsEdges: Bool, isStill: Bool) {
        if model.revision != self.model.revision {
            let isNew = opened != self.opened, isSwitched = !isNew && model.isIsometric != self.model.isIsometric
            self.model = model
            contours = (model.project?.layers ?? []).compactMap { layer in model.parts[layer.id].map { ($0, Contour(layer.mesh)) } }
            // The first model of a new sprite. Until it is there, the old one stays.
            if isNew, let project = model.project, let bounds = project.bounds {
                self.opened = opened
                var goal = OrbitCamera(yaw: 0.6, pitch: 0.3)
                goal.frame(bounds, space: 1.5, closest: 1)
                // From there, a box looks just like its sprite.
                var start = goal
                (start.yaw, start.pitch) = model.isIsometric ? (.pi / 4, .pi / 6) : (0, 0.02)
                (growth, arrival) = isStill ? (1, nil) : (model.isIsometric ? 1 : 0, (CACurrentMediaTime() + 0.35, 1.1, start, goal, !model.isIsometric))
                camera = isStill ? goal : start
                isPaused = arrival == nil
            } else if isSwitched, let bounds = model.project?.bounds {
                // A box is a lot smaller than its picture. Whoever has turned the view keeps it that way.
                var goal = camera
                goal.frame(bounds, space: 1.5, closest: 1)
                (growth, arrival) = (1, isStill ? nil : (CACurrentMediaTime(), 0.45, camera, goal, false))
                if isStill { camera = goal }
                isPaused = arrival == nil
            }
        }
        (self.selection, self.showsEdges, self.aside) = (selection, showsEdges, aside)
        setNeedsDisplay()
    }

    // MARK: Drawing

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) { setNeedsDisplay() }

    func draw(in view: MTKView) {
        guard bounds.width > 0 else { return }
        if let arrival {
            let time = Float(min(max((CACurrentMediaTime() - arrival.start) / arrival.time, 0), 1)), eased = 1 - pow(1 - time, 3), (from, to) = (arrival.from, arrival.to)
            // A little too much at first, so that it looks like something that pops up.
            growth = time < 1 && arrival.grows ? eased * (1 + 0.35 * sin(time * .pi) * (1 - time)) : 1
            (camera.yaw, camera.pitch) = (from.yaw + (to.yaw - from.yaw) * eased, from.pitch + (to.pitch - from.pitch) * eased)
            (camera.target, camera.distance) = (from.target + (to.target - from.target) * eased, from.distance + (to.distance - from.distance) * eased)
            if time >= 1 { (self.arrival, isPaused) = (nil, true) }
        }
        camera.stand(aside: aside)
        renderer?.draw(sceneFrame, in: self)
    }

    /// Flattens everything toward the picture.
    private var flattening: simd_float4x4 { simd_float4x4(scale: SIMD3(1, 1, max(growth, 0.01))) }

    private var sceneFrame: SceneFrame {
        let settings = CanvasSettings.shared
        var frame = SceneFrame(project: model.project ?? .starter(), camera: camera, plane: WorkPlane(), isLit: settings.isLit, colors: CanvasColors(traitCollection))
        frame.light.castsShadows = settings.showsShadows
        frame.overlay.showsGrid = settings.showsGrid
        frame.edgeOpacity = showsEdges ? 0.14 : 0
        if growth < 1 { for layer in frame.project.layers { frame.layerTransforms[layer.id] = flattening } }
        guard let selection else { return frame }
        let color = StudioDraft.hue(selection).components(traitCollection), halo = SIMD4<Float>(1, 1, 1, 0.75)
        let lines = contours.filter { $0.part == selection }.flatMap { $0.contour.lines(camera, moved: growth < 1 ? flattening : .identity) }
        for (start, end) in lines { frame.overlay.line(start, end, halo, width: 6) }
        for (start, end) in lines {
            frame.overlay.line(start, end, color, width: 3.5)
            // Hidden parts shine through a little.
            frame.overlay.line(start, end, color.opacity(0.35), width: 2, onTop: true)
        }
        if arrival == nil, let handle { handle.draw(into: &frame.overlay, camera: camera, size: bounds.size, color: color, isActive: drag != nil) }
        return frame
    }

    // MARK: Touches

    private var handle: DepthHandle? { selection.flatMap { model.bounds[$0] }.map { DepthHandle(bounds: $0) } }

    private func ray(at point: CGPoint) -> Ray { camera.ray(through: point, in: bounds.size) }

    @objc private func tap(_ gesture: UITapGestureRecognizer) {
        let ray = ray(at: gesture.location(in: self))
        var best: (distance: Float, part: Int)?
        for layer in model.project?.layers ?? [] {
            guard let hit = layer.mesh.hit(ray), hit.distance < best?.distance ?? .infinity, let part = model.parts[layer.id] else { continue }
            best = (hit.distance, part)
        }
        let id = best.flatMap { draft.recipe.parts.indices.contains($0.part) ? draft.recipe.parts[$0.part].id : nil }
        withAnimation(.snappy(duration: 0.25)) { draft.selection = id }
    }

    /// One finger turns the view, or pulls the front of the part in hand when it begins there.
    @objc private func turn(_ gesture: UIPanGestureRecognizer) {
        let place = gesture.location(in: self)
        switch gesture.state {
        case .began:
            let way = gesture.translation(in: self), start = CGPoint(x: place.x - way.x, y: place.y - way.y)
            if let handle, let part = draft.part, handle.isHit(at: start, camera, bounds.size), let reach = handle.reach(ray(at: start)) {
                drag = (handle, part.depth, reach)
                draft.beginChange()
            }
            finishArrival()
        case .changed:
            if let drag {
                guard let reach = drag.handle.reach(ray(at: place)) else { return }
                // Both sides move, so the front only goes half of the way.
                let depth = min(max(Int((Float(drag.depth) + (reach - drag.reach) * 2 * Float(model.project?.pixelsPerUnit ?? 16)).rounded()), 1), StudioPart.deepest)
                draft.update { $0.depth = depth }
            } else {
                camera.orbit(by: gesture.translation(in: self))
            }
            gesture.setTranslation(.zero, in: self)
        default:
            if drag != nil { draft.endChange() }
            drag = nil
        }
        setNeedsDisplay()
    }

    private func finishArrival() {
        guard let arrival else { return }
        // The view may be turned already, but the model has to fit into it.
        (camera.target, camera.distance) = (arrival.to.target, arrival.to.distance)
        (self.arrival, growth, isPaused) = (nil, 1, true)
    }

    @objc private func slide(_ gesture: UIPanGestureRecognizer) {
        finishArrival()
        camera.pan(by: gesture.translation(in: self), in: bounds.size)
        gesture.setTranslation(.zero, in: self)
        setNeedsDisplay()
    }

    @objc private func zoom(_ gesture: UIPinchGestureRecognizer) {
        finishArrival()
        camera.zoom(by: Float(gesture.scale))
        gesture.scale = 1
        setNeedsDisplay()
    }

    @objc private func stepBack() { draft.undo() }
    @objc private func stepForward() { draft.redo() }

    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        recognizer is UIPinchGestureRecognizer || other is UIPinchGestureRecognizer
    }
}

/// The knob in front of a part that pulls it deeper.
struct DepthHandle {
    let bounds: (min: SIMD3<Float>, max: SIMD3<Float>)

    private var foot: SIMD3<Float> { SIMD3((bounds.min.x + bounds.max.x) / 2, (bounds.min.y + bounds.max.y) / 2, bounds.max.z) }

    /// It stands in front of the part, as far on the screen from every distance.
    private func tip(_ camera: OrbitCamera, _ size: CGSize) -> SIMD3<Float> { foot + .forward * 34 * camera.unitsPerPoint(at: foot, in: size) }

    func isHit(at point: CGPoint, _ camera: OrbitCamera, _ size: CGSize) -> Bool {
        guard let place = camera.project(tip(camera, size), in: size) else { return false }
        return hypot(place.x - point.x, place.y - point.y) < 30
    }

    /// How far forward somebody has pulled, or nil when they look right at it.
    func reach(_ ray: Ray) -> Float? { ray.parameter(alongAxis: .forward, through: SIMD3(foot.x, foot.y, 0)) }

    func draw(into overlay: inout SceneOverlay, camera: OrbitCamera, size: CGSize, color: SIMD4<Float>, isActive: Bool) {
        // From the front there is nothing to pull at.
        guard abs(dot(camera.back, .forward)) < 0.97 else { return }
        let tip = tip(camera, size)
        overlay.line(foot, tip, SIMD4(1, 1, 1, 0.8), width: 6, onTop: true)
        overlay.line(foot, tip, color, width: 3, onTop: true)
        overlay.point(tip, isActive ? color : .white, size: isActive ? 26 : 22, border: isActive ? .white : color, borderWidth: 3.5, onTop: true)
    }
}
