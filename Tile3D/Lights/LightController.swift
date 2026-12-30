import SwiftUI
import simd

/// Lights that somebody puts into the scene for renders.
///
/// Like a picture that stands in the scene, the light in hand takes all touches. The model shows what it does, and in Export the render does.
@Observable
final class LightController: CanvasController {
    unowned let editor: Editor
    /// The light in hand.
    private(set) var selection: RenderLight.ID?
    /// How far the light has been moved.
    private(set) var dragLabel: String?
    private(set) var grip: Grip?
    /// A color that somebody is still choosing. Every step on the way there is part of the same change.
    @ObservationIgnored private var coloring: Task<Void, Never>?
    @ObservationIgnored private var surface = Surface()

    /// A light that follows a finger.
    struct Grip {
        enum Part: Equatable {
            case light(Gizmo.Handle)
            /// What its cone points at.
            case target
        }

        var part: Part
        var start: Ray
        var light: RenderLight
        /// The cone keeps pointing here while the light moves.
        var target: SIMD3<Float>
    }

    init(editor: Editor) { self.editor = editor }

    // MARK: State

    /// Files of models have no lights, and there is no place for them on a flat sheet.
    var canShow: Bool {
        switch editor.mode {
        case .export: editor.export.tab == .render
        case .pixel: editor.pixels.paintsOnModel
        case .level: !editor.levels.isMapInFront
        case .model, .rig, .animate: true
        }
    }

    /// All lights, also those that are turned off.
    var listed: [RenderLight] { canShow ? editor.project.lights : [] }
    /// The one whose controls show.
    var adjusted: RenderLight? { canShow ? editor.project.light(selection).flatMap { $0.isVisible ? $0 : nil } : nil }

    /// Only renders and the light in hand are worth it.
    var shining: [RenderLight] { adjusted == nil || editor.mode == .export ? [] : editor.project.lights.filter(\.isVisible) }

    func validate() {
        if editor.project.light(selection) == nil { selection = nil }
    }

    // MARK: Changing

    func update(_ id: RenderLight.ID, _ change: (inout RenderLight) -> Void) { editor.change(.light) { $0.updateLight(id, change) } }

    /// Puts a light beside the model, higher and closer to the viewer, where a photographer would have it. The next one comes from the other side.
    func add() {
        guard canShow else { return }
        let bounds = editor.project.sceneBounds ?? (SIMD3(-1, 0, -1), SIMD3(1, 2, 1)), camera = editor.settledCamera, count = editor.project.lights.count
        let middle = (bounds.min + bounds.max) / 2, size = max(simd_length(bounds.max - bounds.min) / 2, 0.5), side: Float = count % 2 == 0 ? 1 : -1
        let way = camera.right * side + .up + camera.back.across(.up).normalizedOrZero * 0.8
        var light = RenderLight(
            name: editor.project.nameForLight, place: (middle + way * size * 0.75).snapped(to: step), color: RenderLight.colors[count % RenderLight.colors.count])
        light.reach = min(max(simd_distance(light.place, middle) * 1.5, RenderLight.reaches.lowerBound), RenderLight.reaches.upperBound)
        light.aim(at: middle)
        editor.change(StepName("Add Light", "lightbulb")) { $0.lights.append(light) }
        select(light.id)
    }

    func duplicate(_ id: RenderLight.ID) {
        guard var copy = editor.project.light(id), let index = editor.project.lights.firstIndex(where: { $0.id == id }) else { return }
        (copy.id, copy.name) = (UUID(), editor.project.nameForLight)
        copy.place = (copy.place + editor.settledCamera.right * copy.reach * 0.25).snapped(to: step)
        editor.change(.duplicate) { $0.lights.insert(copy, at: index + 1) }
        select(copy.id)
    }

    func delete(_ id: RenderLight.ID) {
        if selection == id { selection = nil }
        editor.change(.delete) { $0.lights.removeAll { $0.id == id } }
    }

    func toggle(_ id: RenderLight.ID) {
        if selection == id { selection = nil }
        update(id) { $0.isVisible.toggle() }
    }

    /// Lets a light shine everywhere, or only where it points.
    func setCone(_ id: RenderLight.ID, _ hasCone: Bool) {
        let middle = editor.visibleProject.sceneBounds.map { ($0.min + $0.max) / 2 }
        update(id) { light in
            light.cone = hasCone ? 60 : nil
            // It may have been moved since it last pointed anywhere.
            if hasCone, let middle { light.aim(at: middle) }
        }
    }

    /// The color picker reports every place that a finger passes.
    func recolor(_ id: RenderLight.ID, _ color: RGBA) {
        guard editor.project.light(id)?.color != color else { return }
        if coloring == nil { editor.beginChange(.color) }
        coloring?.cancel()
        update(id) { $0.color = color }
        coloring = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(700))
            if !Task.isCancelled { self?.finishColoring() }
        }
    }

    private func finishColoring() {
        guard let coloring else { return }
        coloring.cancel()
        self.coloring = nil
        editor.endChange()
    }

    // MARK: Going in and out

    func select(_ id: RenderLight.ID?) {
        finishColoring()
        selection = id
        if id != nil { _ = (editor.references.putAway(), editor.pictureCamera.putAway()) }
        guard let light = editor.project.light(id), !isInSight(light.place) else { return }
        // Nobody could move a light that is out of sight.
        editor.withCameraAnimation { camera in
            for _ in 0..<12 where !isInSight(light.place, camera) { camera.distance *= 1.12 }
        }
    }

    /// Takes a light in hand, and turns it on.
    func adjust(_ id: RenderLight.ID) {
        if editor.project.light(id)?.isVisible == false { update(id) { $0.isVisible = true } }
        select(id)
    }

    /// Whether a light was in hand until now.
    func putAway() -> Bool {
        guard selection != nil else { return false }
        cancelStroke()
        finishColoring()
        selection = nil
        return true
    }

    func focus(on id: RenderLight.ID) {
        guard let light = editor.project.light(id) else { return }
        editor.withCameraAnimation { $0.target = light.place }
    }

    private func isInSight(_ place: SIMD3<Float>, _ camera: OrbitCamera? = nil) -> Bool {
        let size = editor.canvasFrame.size, cover = editor.panels.map(\.minX).min() ?? size.width
        guard size.width > 0 else { return true }
        let area = CGRect(x: 0, y: 0, width: max(cover, size.width / 2), height: size.height).insetBy(dx: 70, dy: 90)
        return (camera ?? editor.settledCamera).project(place, in: size).map(area.contains) ?? false
    }

    // MARK: Places

    private var step: Float { 1 / Float(editor.project.pixelsPerUnit) }

    private func gizmo(of light: RenderLight) -> Gizmo { Gizmo(mode: .move, center: light.place, showsPlanes: false) }

    /// The first thing that a ray meets, or the floor.
    private func place(on ray: Ray) -> SIMD3<Float>? {
        let project = editor.visibleProject, ground = min(project.sceneBounds?.min.y ?? 0, 0)
        surface.update(project)
        if let place = surface.place(ray, in: project) { return place }
        return ray.direction.y < -1e-3 ? ray.point(at: (ground - ray.origin.y) / ray.direction.y) : nil
    }

    /// Where the middle of a cone ends. In the open, that is as far away as things look bright.
    func target(of light: RenderLight) -> SIMD3<Float> {
        guard let place = place(on: Ray(origin: light.place, direction: light.direction)), simd_distance(place, light.place) < light.reach * 4 else {
            return light.place + light.direction * light.reach
        }
        return place
    }

    /// The light whose mark is under a finger.
    private func pick(_ touch: CanvasTouch) -> RenderLight? {
        let gaps = listed.map { $0.isVisible ? gap(to: $0.place, touch) : .infinity }
        guard let closest = gaps.indices.min(by: { gaps[$0] < gaps[$1] }), gaps[closest] < 24 else { return nil }
        return listed[closest]
    }

    private func gap(to place: SIMD3<Float>, _ touch: CanvasTouch) -> CGFloat {
        touch.camera.project(place, in: touch.size).map { hypot($0.x - touch.location.x, $0.y - touch.location.y) } ?? .infinity
    }

    // MARK: Touches

    var editsOnlyWhereGrabbed: Bool { true }
    /// In Export, fingers beside the light move the picture as they always do there.
    var slidesWithTwoFingers: Bool { editor.mode == .export }
    var slidesUpright: Bool { editor.mode == .export }

    /// Whether a tap was meant for a light. Their marks only show where models are built.
    func takes(_ touch: CanvasTouch) -> Bool {
        guard editor.mode == .model, !editor.hidesTools, let light = pick(touch) else { return false }
        select(light.id)
        return true
    }

    /// Whoever taps something else is done with the light.
    func tap(_ touch: CanvasTouch) { if let light = pick(touch) { select(light.id) } else { _ = putAway() } }

    func canGrab(_ touch: CanvasTouch) -> Bool { part(at: touch) != nil }

    private func part(at touch: CanvasTouch) -> Grip.Part? {
        guard let light = adjusted else { return nil }
        if light.cone != nil, gap(to: target(of: light), touch) < 26 { return .target }
        return gizmo(of: light).handle(at: touch.location, camera: touch.camera, size: touch.size).map(Grip.Part.light)
    }

    func beginStroke(_ touch: CanvasTouch) {
        guard let light = adjusted, let part = part(at: touch) else { return }
        grip = Grip(part: part, start: touch.ray, light: light, target: target(of: light))
        finishColoring()
        editor.beginChange(.light)
    }

    func moveStroke(_ touch: CanvasTouch) {
        guard let grip else { return }
        var light = grip.light
        switch grip.part {
        case .target:
            // Beside the model, the cone points at a place that is as far away as the last one.
            guard let place = place(on: touch.ray) ?? touch.ray.distance(toPlaneAt: grip.target, normal: touch.camera.back).map(touch.ray.point) else { return }
            light.aim(at: place)
        case .light(let handle):
            let way = gizmo(of: light).change(handle, from: grip.start, to: touch.ray, camera: touch.camera, step: 0).translation
            light.place = (light.place + way).snapped(to: step)
            if light.cone != nil { light.aim(at: grip.target) }
            let tiles = simd_distance(light.place, grip.light.place) / step
            dragLabel = "\(Double(tiles).formatted(.number.precision(.fractionLength(0)))) px"
        }
        update(light.id) { $0 = light }
    }

    func endStroke() {
        guard let grip else { return }
        (self.grip, dragLabel) = (nil, nil)
        if editor.project.light(grip.light.id) == grip.light { editor.cancelChange() } else { editor.endChange() }
    }

    func cancelStroke() {
        guard grip != nil else { return }
        (grip, dragLabel) = (nil, nil)
        editor.cancelChange()
    }

    // MARK: Drawing

    /// Adds marks for all lights, and the handles of the one in hand. A render only shows what is in hand.
    func show(in frame: inout SceneFrame, size: CGSize) {
        guard editor.mode == .model || adjusted != nil, !editor.hidesTools else { return }
        if adjusted != nil {
            // Nothing of the mode would react now, and it would only hide what the light does.
            let showsGrid = frame.overlay.showsGrid
            frame.overlay = SceneOverlay()
            (frame.overlay.showsGrid, frame.edgeOpacity, frame.focusedLayer) = (showsGrid, 0, nil)
        }
        for light in listed where light.isVisible && light.id != selection { drawMark(of: light, into: &frame, size: size) }
        guard let light = adjusted else { return }
        if light.cone != nil { drawCone(of: light, into: &frame) }
        // A line down to the floor tells how high it is.
        let foot = SIMD3(light.place.x, min(frame.project.sceneBounds?.min.y ?? 0, 0), light.place.z), label = frame.colors.label
        frame.overlay.line(light.place, foot, label.opacity(0.3), width: 1.5, onTop: true)
        frame.overlay.point(foot, label.opacity(0.5), size: 6, onTop: true)
        let active: Gizmo.Handle? = if case .light(let handle) = grip?.part { handle } else { nil }
        if grip?.part != .target { gizmo(of: light).draw(into: &frame.overlay, camera: frame.camera, size: size, colors: frame.colors, active: active) }
        drawMark(of: light, into: &frame, size: size)
        if light.cone != nil { frame.overlay.knob(target(of: light), light.color.vector, size: 15, halo: frame.colors.halo) }
    }

    /// A small sun in the color of the light.
    private func drawMark(of light: RenderLight, into frame: inout SceneFrame, size: CGSize) {
        let camera = frame.camera, unit = camera.unitsPerPoint(at: light.place, in: size), color = light.color.vector
        for ray in 0..<8 {
            let angle = Float(ray) / 4 * .pi, way = camera.right * cos(angle) + camera.up * sin(angle)
            frame.overlay.path([light.place + way * 14 * unit, light.place + way * 19 * unit], color, width: 2.5, halo: frame.colors.halo)
        }
        frame.overlay.knob(light.place, color, size: 15, halo: frame.colors.halo)
    }

    private func drawCone(of light: RenderLight, into frame: inout SceneFrame) {
        guard let cone = light.cone else { return }
        let way = light.direction, length = simd_distance(target(of: light), light.place), radius = tan(min(cone, 150) / 360 * .pi) * length
        let across = cross(way, abs(way.y) < 0.9 ? .up : .right).normalizedOrZero, up = cross(across, way), color = light.color.vector
        let rim = (0..<48).map { step in
            let angle = Float(step) / 24 * .pi
            return light.place + way * length + (across * cos(angle) + up * sin(angle)) * radius
        }
        frame.overlay.outline(rim, color.opacity(0.8), width: 2, onTop: true)
        for index in stride(from: 0, to: rim.count, by: 12) { frame.overlay.line(light.place, rim[index], color.opacity(0.45), width: 1.5, onTop: true) }
    }
}
