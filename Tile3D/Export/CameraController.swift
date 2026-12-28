import SwiftUI
import simd

/// The camera that takes the pictures of a project, as something in the scene.
///
/// It is always there, and shows until somebody hides it. While it is in hand, it takes all touches, like a light does, and a small picture shows
/// what it sees. In Export people look through it, and step out of it by taking it in hand.
@Observable
final class CameraController: CanvasController {
    unowned let editor: Editor
    private(set) var isHeld = false
    private(set) var dragLabel: String?
    private(set) var grip: Grip?
    @ObservationIgnored private var surface = Surface()
    /// The view before it went to where the camera can be seen, and the one that it went to.
    @ObservationIgnored private var detour: (start: OrbitCamera, end: OrbitCamera)?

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

    /// There is no place for it on a flat sheet.
    var canShow: Bool {
        switch editor.mode {
        case .pixel: editor.pixels.paintsOnModel
        case .level: !editor.levels.isMapInFront
        case .model, .rig, .animate, .export: true
        }
    }
    /// Its mark only shows where models are built, so there is nothing to hide anywhere else.
    var showsMark: Bool { editor.mode == .model && canShow && isVisible && !editor.hidesTools }

    private var camera: PictureCamera { editor.export.camera }
    /// The one whose handles show.
    var adjusted: PictureCamera? { canShow && isHeld ? camera : nil }
    var isVisible: Bool { editor.project.camera?.isVisible ?? true }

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
        let cover = CGFloat(abs(view.offset.x)) * size.width, free = CGSize(width: max(size.width - cover, 1), height: size.height), aspect = editor.export.aspect
        let middle = CGPoint(x: size.width * CGFloat(1 + view.offset.x) / 2, y: size.height / 2)
        let width = min(free.width, free.height * aspect), area = CGRect(x: middle.x - width / 2, y: middle.y - width / aspect / 2, width: width, height: width / aspect)
        move { camera in
            camera = PictureCamera(view, area: area, in: size)
            (camera.isFitted, camera.isVisible) = (false, isVisible)
        }
        // This is the view that somebody wants, and in Export the picture shows it already.
        detour = nil
        if editor.mode == .export { _ = putAway() }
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

    /// Takes the camera in hand. In Export people step out of the picture for that. When something covers the camera, or it is right where the viewer
    /// is, the view moves until both the camera and everything in its picture can be seen.
    func adjust() {
        guard canShow, !isHeld else { return }
        _ = editor.references.putAway()
        _ = editor.lights.putAway()
        let looksThrough = editor.mode == .export && editor.export.isFraming
        isHeld = true
        if looksThrough {
            editor.export.leaveFrame()
            editor.moveAside()
        }
        // From now on it stays where it is, whatever the view does.
        editor.remember(camera)
        bringIntoSight()
    }

    @ObservationIgnored private var panelWatch: Task<Void, Never>?

    /// Panels may move several times until they have found their place.
    func panelsMoved() {
        panelWatch?.cancel()
        guard isHeld else { return }
        panelWatch = Task {
            try? await Task.sleep(for: .milliseconds(350))
            if !Task.isCancelled, isHeld, grip == nil { bringIntoSight(share: 0.5) }
        }
    }

    /// Moves the view when somebody could not work with the camera otherwise. A `share` of the usual room around it is enough.
    private func bringIntoSight(share: CGFloat = 1) {
        let camera = camera, start = editor.settledCamera
        guard !isInSight(camera, start, share: share) else { return }
        // It only turns when everything would be small otherwise.
        let same = overview(of: camera, from: start.yaw), turned = [-0.7, 0.7, -1.2, 1.2].map { overview(of: camera, from: camera.yaw + $0) }.filter { isInSight(camera, $0) }.min { $0.distance < $1.distance }
        let next = turned.map { isInSight(camera, same) && same.distance < $0.distance * 1.3 ? same : $0 } ?? same
        editor.withCameraAnimation { $0 = next }
        detour = (detour?.start ?? start, next)
    }

    /// As close as possible to the camera and everything in its picture.
    private func overview(of camera: PictureCamera, from yaw: Float) -> OrbitCamera {
        var view = editor.settledCamera
        view.yaw = yaw
        view.pitch = min(max(view.pitch, 0.2), 1)
        view.target = (camera.place + camera.target) / 2
        view.distance = max(camera.distance, 1)
        for _ in 0..<24 where !isInSight(camera, view) { view.distance = min(view.distance * 1.08, OrbitCamera.distanceRange.upperBound) }
        return view
    }

    /// Whether it was in hand until now. The view goes back to where it was, unless somebody has moved it since.
    func putAway() -> Bool {
        guard isHeld else { return false }
        cancelStroke()
        isHeld = false
        if let detour, editor.settledCamera.hasSamePlace(as: detour.end) {
            editor.withCameraAnimation { ($0.target, $0.yaw, $0.pitch, $0.distance) = (detour.start.target, detour.start.yaw, detour.start.pitch, detour.start.distance) }
        }
        detour = nil
        return true
    }

    /// Where the small picture is: in the shape that pictures have, and small enough to leave the model in sight.
    var previewFrame: CGRect {
        let layout = editor.references.layout, area = layout.area, aspect = editor.export.aspect
        let width = max(min(area.width * 0.45, 300, min(area.height * 0.3, 210) * aspect), 60)
        return layout.free(CGRect(origin: area.origin, size: CGSize(width: width, height: width / aspect)))
    }

    /// Whether nothing covers the camera, its arrows, or the corners of its picture.
    private func isInSight(_ camera: PictureCamera, _ view: OrbitCamera, share: CGFloat = 1) -> Bool {
        let size = editor.canvasFrame.size, covers = editor.panels + [previewFrame]
        guard size.width > 0 else { return true }
        // Right behind the camera nobody could tell which way it looks.
        guard dot((view.position - camera.place).normalizedOrZero, (camera.place - camera.target).normalizedOrZero) < 0.985 else { return false }
        // The tools are at the leading edge, and there are bars at the top and at the bottom.
        let room = CGRect(x: 80, y: 90, width: size.width - 100, height: size.height - 170)
        // The longest arrow goes up.
        guard let place = view.project(camera.place, in: size) else { return false }
        let arrows = CGRect(x: place.x - 75 * share, y: place.y - 105 * share, width: 150 * share, height: 180 * share)
        guard room.contains(arrows), !covers.contains(where: arrows.intersects) else { return false }
        return share < 1 || corners(of: camera, at: camera.distance).allSatisfy { corner in
            view.project(corner, in: size).map { point in room.contains(point) && !covers.contains { $0.contains(point) } } ?? false
        }
    }

    // MARK: Touches

    var editsOnlyWhereGrabbed: Bool { true }
    var slidesWithTwoFingers: Bool { editor.mode == .export }

    private func gizmo(of camera: PictureCamera) -> Gizmo { Gizmo(mode: .move, center: camera.place, showsPlanes: false) }

    private func gap(to place: SIMD3<Float>, _ touch: CanvasTouch) -> CGFloat {
        touch.camera.project(place, in: touch.size).map { hypot($0.x - touch.location.x, $0.y - touch.location.y) } ?? .infinity
    }

    /// Whether a tap was meant for the camera, and not for something in front of it.
    func takes(_ touch: CanvasTouch) -> Bool {
        let camera = camera
        guard showsMark, !isHeld, CameraMark(camera: camera, view: touch.camera, size: touch.size).gap(to: touch.location) < 24 else { return false }
        let project = editor.visibleProject, ray = touch.camera.ray(through: touch.location, in: touch.size)
        surface.update(project)
        if let place = surface.place(ray, in: project), dot(place - camera.place, touch.camera.back) > 0 { return false }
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
        if editor.project.camera == grip.camera { return editor.cancelChange() }
        editor.endChange()
        bringIntoSight(share: 0.5)
    }

    func cancelStroke() {
        guard grip != nil else { return }
        (grip, dragLabel) = (nil, nil)
        editor.cancelChange()
    }

    // MARK: Drawing

    /// Adds the mark of the camera, and its handles while it is in hand.
    func show(in frame: inout SceneFrame, size: CGSize) {
        guard !editor.hidesTools, adjusted != nil || showsMark else { return }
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
        let view = OrbitCamera(target: camera.target, yaw: camera.yaw, pitch: camera.pitch, distance: camera.distance), aspect = Float(editor.export.aspect)
        let short = camera.width * (camera.isOrthographic ? camera.distance : distance) / 2, half = SIMD2(aspect > 1 ? short * aspect : short, aspect > 1 ? short : short / aspect)
        let middle = camera.place - view.back * distance
        return [SIMD2(-1, 1), SIMD2(1, 1), SIMD2(1, -1), SIMD2(-1, -1)].map { middle + view.right * half.x * $0.x + view.up * half.y * $0.y }
    }

    /// As long as nobody has it in hand, it is a thing like any other: the model covers it, and where it would cover the middle of the model itself, it
    /// gets faint.
    private func drawMark(of camera: PictureCamera, into frame: inout SceneFrame, size: CGSize) {
        let mark = CameraMark(camera: camera, view: frame.camera, size: size)
        mark.draw(into: &frame.overlay, tint: isHeld ? frame.colors.accent : nil, halo: frame.colors.halo, opacity: isHeld ? 1 : presence(of: camera, in: frame.camera, size), onTop: isHeld)
    }

    /// From 0 to 1. Right behind the camera, its mark is in front of whatever both look at.
    private func presence(of camera: PictureCamera, in view: OrbitCamera, _ size: CGSize) -> Float {
        guard dot(camera.place - camera.target, view.back) > 0, let place = view.project(camera.place, in: size), let target = view.project(camera.target, in: size) else { return 1 }
        let way = min(max((Float(hypot(place.x - target.x, place.y - target.y)) - 50) / 70, 0), 1)
        return 0.3 + 0.7 * way * way * (3 - 2 * way)
    }
}
