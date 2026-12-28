import SwiftUI
import simd

/// The camera that takes the pictures of a project, as something in the scene.
///
/// It is always there, but only shows when somebody wants to see it. While it is in hand, it takes all touches, like a light does, and a small
/// picture shows what it sees.
@Observable
final class CameraController: CanvasController {
    unowned let editor: Editor
    private(set) var isHeld = false
    private(set) var dragLabel: String?
    private(set) var grip: Grip?
    @ObservationIgnored private var surface = Surface()

    /// The camera on its way after a finger.
    struct Grip {
        enum Part: Equatable {
            case camera(Gizmo.Handle)
            /// What it looks at.
            case target
        }

        var part: Part
        var start: Ray
        var camera: PictureCamera
    }

    init(editor: Editor) { self.editor = editor }

    // MARK: State

    /// In Export people look through it, and there is no place for it on a flat sheet.
    var canShow: Bool {
        switch editor.mode {
        case .export: false
        case .pixel: editor.pixels.paintsOnModel
        case .level: !editor.levels.isMapInFront
        case .model, .rig, .animate: true
        }
    }

    private var camera: PictureCamera { editor.export.camera }
    /// The one whose handles show.
    var adjusted: PictureCamera? { canShow && isHeld ? camera : nil }
    var isVisible: Bool { editor.project.camera?.isVisible ?? false }

    func validate() {}

    // MARK: Changing

    /// Shows or hides its mark in the scene.
    func toggle() {
        var next = camera
        next.isVisible.toggle()
        if !next.isVisible { _ = putAway() }
        editor.remember(next)
    }

    private func move(_ change: (inout PictureCamera) -> Void) {
        var next = camera
        change(&next)
        editor.change(.camera) { $0.camera = next }
    }

    /// Takes pictures of what the canvas shows right now.
    func takeView() {
        let size = editor.canvasFrame.size, view = editor.settledCamera, isVisible = isVisible
        guard size.width > 1 else { return }
        // The free part of the canvas is what people look at.
        let cover = CGFloat(abs(view.offset.x)) * size.width, free = CGSize(width: max(size.width - cover, 1), height: size.height), aspect = editor.export.plan.aspect
        let middle = CGPoint(x: size.width * CGFloat(1 + view.offset.x) / 2, y: size.height / 2)
        let width = min(free.width, free.height * aspect), area = CGRect(x: middle.x - width / 2, y: middle.y - width / aspect / 2, width: width, height: width / aspect)
        move { camera in
            camera = PictureCamera(view, area: area, in: size)
            (camera.isFitted, camera.isVisible) = (false, isVisible)
        }
    }

    /// Leaves it to the app again how close it is.
    func fit() { move { $0.isFitted = true; $0 = editor.export.fitted($0) } }

    /// Goes on where people look through it.
    func lookThrough() {
        _ = putAway()
        if editor.export.tab != .render { editor.export.kind = .picture }
        editor.mode = .export
    }

    // MARK: Going in and out

    /// Takes the camera in hand. Usually it is right where the viewer is, or behind, so the view moves back and to the side until both the camera
    /// and everything in its picture can be seen. The camera comes to stand on the right, because its preview is on the left.
    func adjust() {
        guard canShow else { return }
        _ = editor.references.putAway()
        _ = editor.lights.putAway()
        // From now on it stays where it is, whatever the view does.
        editor.remember(camera)
        isHeld = true
        let camera = camera
        guard !isInSight(camera) else { return }
        // The view only turns when everything would be small otherwise.
        let same = overview(of: camera, from: editor.settledCamera.yaw), turned = overview(of: camera, from: camera.yaw - 0.7)
        let next = isInSight(camera, same) && same.distance < turned.distance * 1.3 ? same : turned
        editor.withCameraAnimation { $0 = next }
    }

    /// As close as possible to the camera and everything in its picture.
    private func overview(of camera: PictureCamera, from yaw: Float) -> OrbitCamera {
        var view = editor.settledCamera
        view.yaw = yaw
        view.pitch = min(max(view.pitch, 0.2), 1)
        view.target = (camera.place + camera.target) / 2
        view.distance = max(camera.distance, 1)
        for _ in 0..<16 where !isInSight(camera, view) { view.distance = min(view.distance * 1.12, OrbitCamera.distanceRange.upperBound) }
        return view
    }

    /// Whether it was in hand until now.
    func putAway() -> Bool {
        guard isHeld else { return false }
        cancelStroke()
        isHeld = false
        return true
    }

    /// Where the small picture is: in the shape that pictures have, and small enough to leave the model in sight.
    var previewFrame: CGRect {
        let layout = editor.references.layout, area = layout.area, aspect = editor.export.plan.aspect
        let width = max(min(area.width * 0.45, 300, min(area.height * 0.3, 210) * aspect), 60)
        return layout.free(CGRect(origin: area.origin, size: CGSize(width: width, height: width / aspect)))
    }

    private func isInSight(_ camera: PictureCamera, _ view: OrbitCamera? = nil) -> Bool {
        let size = editor.canvasFrame.size, cover = editor.panels.map(\.minX).min() ?? size.width, view = view ?? editor.settledCamera
        guard size.width > 0 else { return true }
        // The tools are at the leading edge.
        let area = CGRect(x: 90, y: 96, width: max(cover, size.width / 2) - 130, height: size.height - 180)
        // Right behind the camera nobody could tell which way it looks.
        guard dot((view.position - camera.place).normalizedOrZero, (camera.place - camera.target).normalizedOrZero) < 0.9 else { return false }
        // Its arrows need some room as well.
        guard let place = view.project(camera.place, in: size), area.insetBy(dx: 75, dy: 75).contains(place) else { return false }
        let picture = previewFrame
        guard !CGRect(x: picture.minX - 75, y: picture.minY, width: picture.width + 150, height: picture.height + 105).contains(place) else { return false }
        return corners(of: camera, at: camera.distance).allSatisfy { view.project($0, in: size).map(area.contains) ?? false }
    }

    // MARK: Touches

    var editsOnlyWhereGrabbed: Bool { true }

    private func gizmo(of camera: PictureCamera) -> Gizmo { Gizmo(mode: .move, center: camera.place, showsPlanes: false) }

    private func gap(to place: SIMD3<Float>, _ touch: CanvasTouch) -> CGFloat {
        touch.camera.project(place, in: touch.size).map { hypot($0.x - touch.location.x, $0.y - touch.location.y) } ?? .infinity
    }

    /// Whether a tap was meant for the camera. Its mark only shows where models are built.
    func takes(_ touch: CanvasTouch) -> Bool {
        guard editor.mode == .model, canShow, isVisible, !isHeld, gap(to: camera.place, touch) < 26 else { return false }
        adjust()
        return true
    }

    /// Whoever taps something else is done with the camera.
    func tap(_ touch: CanvasTouch) { if gap(to: camera.place, touch) > 26 { _ = putAway() } }

    func canGrab(_ touch: CanvasTouch) -> Bool { part(at: touch) != nil }

    private func part(at touch: CanvasTouch) -> Grip.Part? {
        guard let camera = adjusted else { return nil }
        if gap(to: camera.target, touch) < 26 { return .target }
        return gizmo(of: camera).handle(at: touch.location, camera: touch.camera, size: touch.size).map(Grip.Part.camera)
    }

    func beginStroke(_ touch: CanvasTouch) {
        guard let camera = adjusted, let part = part(at: touch) else { return }
        grip = Grip(part: part, start: touch.ray, camera: camera)
        editor.beginChange(.camera)
    }

    func moveStroke(_ touch: CanvasTouch) {
        guard let grip else { return }
        let old = grip.camera
        switch grip.part {
        case .target:
            let project = editor.visibleProject
            surface.update(project)
            // Beside the model, it looks at a place that is as far away as the last one.
            guard let place = surface.place(touch.ray, in: project) ?? touch.ray.distance(toPlaneAt: old.target, normal: touch.camera.back).map(touch.ray.point) else { return }
            move { camera in
                camera = old
                camera.look(at: place, from: old.place)
            }
        case .camera(let handle):
            let way = gizmo(of: old).change(handle, from: grip.start, to: touch.ray, camera: touch.camera, step: 0).translation
            move { camera in
                camera = old
                camera.look(at: old.target, from: old.place + way)
            }
            dragLabel = "\(Double(simd_length(way) * Float(editor.project.pixelsPerUnit)).formatted(.number.precision(.fractionLength(0)))) px"
        }
    }

    func endStroke() {
        guard let grip else { return }
        (self.grip, dragLabel) = (nil, nil)
        if editor.project.camera == grip.camera { editor.cancelChange() } else { editor.endChange() }
    }

    func cancelStroke() {
        guard grip != nil else { return }
        (grip, dragLabel) = (nil, nil)
        editor.cancelChange()
    }

    // MARK: Drawing

    /// Adds the mark of the camera, and its handles while it is in hand.
    func show(in frame: inout SceneFrame, size: CGSize) {
        guard !editor.hidesTools, adjusted != nil || canShow && isVisible && editor.mode == .model else { return }
        let camera = camera
        guard isHeld else { return drawMark(of: camera, into: &frame, size: size) }
        let showsGrid = frame.overlay.showsGrid
        frame.overlay = SceneOverlay()
        (frame.overlay.showsGrid, frame.edgeOpacity, frame.focusedLayer) = (showsGrid, 0, nil)
        // What will be in the picture, at the place that it looks at.
        let corners = corners(of: camera, at: camera.distance), color = frame.colors.accent
        for corner in corners { frame.overlay.line(camera.isOrthographic ? corner + camera.place - camera.target : camera.place, corner, color.opacity(0.35), width: 1.5, onTop: true) }
        frame.overlay.outline(corners, color.opacity(0.8), width: 2, onTop: true)
        let active: Gizmo.Handle? = if case .camera(let handle) = grip?.part { handle } else { nil }
        if grip?.part != .target { gizmo(of: camera).draw(into: &frame.overlay, camera: frame.camera, size: size, colors: frame.colors, active: active) }
        drawMark(of: camera, into: &frame, size: size)
        frame.overlay.knob(camera.target, color, size: 15, halo: frame.colors.halo)
    }

    /// The corners of the picture at a distance, clockwise from the top left.
    private func corners(of camera: PictureCamera, at distance: Float) -> [SIMD3<Float>] {
        let view = OrbitCamera(target: camera.target, yaw: camera.yaw, pitch: camera.pitch, distance: camera.distance), aspect = Float(editor.export.plan.aspect)
        let short = camera.width * (camera.isOrthographic ? camera.distance : distance) / 2, half = SIMD2(aspect > 1 ? short * aspect : short, aspect > 1 ? short : short / aspect)
        let middle = camera.place - view.back * distance
        return [SIMD2(-1, 1), SIMD2(1, 1), SIMD2(1, -1), SIMD2(-1, -1)].map { middle + view.right * half.x * $0.x + view.up * half.y * $0.y }
    }

    /// The shape that cameras have in other apps as well: it opens toward what it sees, and a small roof tells where up is.
    private func drawMark(of camera: PictureCamera, into frame: inout SceneFrame, size: CGSize) {
        let view = OrbitCamera(yaw: camera.yaw, pitch: camera.pitch), unit = frame.camera.unitsPerPoint(at: camera.place, in: size), aspect = min(max(Float(editor.export.plan.aspect), 0.6), 1.6)
        let color = isHeld ? frame.colors.accent : frame.colors.label, halo = frame.colors.halo, front = camera.place - view.back * 26 * unit
        let half = SIMD2(aspect > 1 ? 15 * aspect : 15, aspect > 1 ? 15 : 15 / aspect) * unit
        let corners = [SIMD2<Float>(-1, 1), SIMD2(1, 1), SIMD2(1, -1), SIMD2(-1, -1)].map { front + view.right * half.x * $0.x + view.up * half.y * $0.y }
        for corner in corners { frame.overlay.path([camera.place, corner], color, width: 2, halo: halo) }
        frame.overlay.path(corners + [corners[0]], color, width: 2.5, halo: halo)
        let roof = front + view.up * (half.y + 4 * unit), wide = view.right * 7 * unit
        frame.overlay.path([roof - wide, roof + view.up * 9 * unit, roof + wide, roof - wide], color, width: 2, halo: halo)
        if !isHeld { frame.overlay.knob(camera.place, color, size: 9, halo: halo) }
    }
}
