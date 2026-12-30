import SwiftUI
import simd

/// Pictures that stand in the scene, for tracing.
///
/// Touches go through them to whatever is being built. Only while the controls of one show, it takes over from the mode: fingers
/// on the canvas move and scale it then.
extension ReferenceController {
    /// Export has nothing to do with pictures in the scene.
    var canStand: Bool { editor.mode != .export }

    /// All pictures in the scene, also those that are hidden.
    var listed: [Reference] { canStand ? all.filter { $0.stand != nil } : [] }

    /// Those that show. The flat sheet has no place for them.
    var standing: [(reference: Reference, stand: PictureStand)] {
        guard !isHidden, canStand, editor.mode != .pixel || editor.pixels.paintsOnModel else { return [] }
        return all.compactMap { reference in
            guard reference.isVisible, let stand = reference.stand else { return nil }
            return (reference, reference.id == selection ? dragged ?? stand : stand)
        }
    }

    /// The one whose controls show.
    var adjusted: (reference: Reference, stand: PictureStand)? { selection.flatMap { id in standing.first { $0.reference.id == id } } }

    /// The space that they take up.
    var bounds: (min: SIMD3<Float>, max: SIMD3<Float>)? {
        let all = standing.map(\.stand.bounds)
        return all.first.map { all.reduce($0) { (simd_min($0.min, $1.min), simd_max($0.max, $1.max)) } }
    }

    /// The closest one that a touch meets.
    func hit(_ touch: CanvasTouch) -> (reference: Reference, stand: PictureStand, share: SIMD2<Float>, distance: Float)? {
        standing.compactMap { reference, stand in
            reference.isTwoSided || stand.faces(touch.camera) ? stand.hit(touch.ray).map { (reference, stand, $0.share, $0.distance) } : nil
        }.min { $0.distance < $1.distance }
    }

    // MARK: Going in and out

    /// Puts a card into the scene, facing the way people look right now, and turns the camera to it.
    func placeInScene(_ id: Reference.ID) {
        guard canStand, let reference = self[id] else { return }
        let project = editor.project, model = project.sceneBounds
        var stand = PictureStand(facing: editor.settledCamera)
        stand.size = size(of: reference, behind: model, seenBy: stand)
        settle(&stand, of: reference)
        withAnimation(.snappy(duration: 0.3)) {
            // Only the model shows pictures in the scene, not the flat sheet.
            if editor.mode == .pixel { editor.pixels.paintsOnModel = true }
            update(id) { $0.stand = stand }
            selection = id
        }
        look(at: stand)
    }

    /// Lets a picture in the scene show another side of the model, and turns the camera along with it.
    func turn(_ id: Reference.ID, to direction: PictureStand.Direction) {
        guard let reference = self[id], let old = reference.stand, old.direction != direction else { return }
        var stand = PictureStand(direction, facing: editor.settledCamera)
        stand.size = old.size
        settle(&stand, of: reference)
        update(id) { $0.stand = stand }
        look(at: stand)
    }

    private func settle(_ stand: inout PictureStand, of reference: Reference) {
        stand.settle(behind: editor.project.sceneBounds, gap: editor.modeling.tileLength)
        if exactWidth(of: reference) != nil { stand.align(to: 1 / Float(editor.project.pixelsPerUnit)) }
    }

    /// Turns a picture in the scene back into a card, where it was before.
    func takeOut(_ id: Reference.ID) {
        withAnimation(.snappy(duration: 0.3)) { update(id) { $0.stand = nil } }
    }

    /// Shows or hides a single picture in the scene.
    func toggle(_ id: Reference.ID) {
        let isShown = !isHidden && self[id]?.isVisible == true
        if isShown, selection == id { selection = nil }
        if !isShown { isHidden = false }
        update(id) { $0.isVisible = !isShown }
    }

    /// Shows the controls of a picture in the scene, and brings it into view when nobody could see it.
    func adjust(_ id: Reference.ID) {
        isHidden = false
        update(id) { $0.isVisible = true }
        select(id)
        guard let reference = self[id], let stand = reference.stand else { return }
        let view = CGRect(origin: .zero, size: editor.canvasFrame.size).insetBy(dx: 40, dy: 40)
        let isSeen = editor.camera.canSee(stand, of: reference) && editor.camera.project(stand.middle, in: editor.canvasFrame.size).map(view.contains) ?? false
        if !isSeen { look(at: stand) }
    }

    /// Moves the camera to a picture, and circles its middle from then on. It stays as close as it was.
    func focus(on id: Reference.ID) {
        guard let reference = self[id], let stand = reference.stand else { return }
        editor.withCameraAnimation { camera in
            camera.target = stand.middle
            if !camera.canSee(stand, of: reference) { camera.face(stand) }
        }
    }

    /// Pictures with few pixels keep the size of pixels on tiles, so that they can be traced one by one. Others are about as large as
    /// the model, or a few tiles without one.
    private func size(of reference: Reference, behind model: (min: SIMD3<Float>, max: SIMD3<Float>)?, seenBy stand: PictureStand) -> SIMD2<Float> {
        let shape = SIMD2(Float(reference.width), Float(reference.height)), room = model.map(stand.covering) ?? .zero
        if let exact = exactWidth(of: reference), max(reference.width, reference.height) <= 256 { return shape * exact / shape.x }
        let covering = (room * 1.1 / shape).max(), usual = editor.modeling.tileLength * 4 / shape.max()
        return shape * max(covering, usual)
    }

    private func exactWidth(of reference: Reference) -> Float? {
        picture(of: reference)?.hasHardPixels == true ? Float(reference.width) / Float(editor.project.pixelsPerUnit) : nil
    }

    /// Looks at a picture exactly from the front, together with the model.
    private func look(at stand: PictureStand) {
        var (low, high) = stand.bounds
        if let model = editor.project.sceneBounds { (low, high) = (simd_min(low, model.min), simd_max(high, model.max)) }
        editor.withCameraAnimation { camera in
            camera.face(stand)
            camera.frame((low, high), space: 1.1)
        }
    }

    /// Resting a finger on a picture offers to take it in hand, after everything else that the mode offers there.
    func menu(_ touch: CanvasTouch, after menu: UIMenu?) -> UIMenu? {
        guard editor.mode != .pixel, !editor.hidesTools, adjusted == nil, let hit = hit(touch), (editor.modeling.sceneHit(touch)?.distance ?? .infinity) > hit.distance else { return menu }
        let action = UIAction(title: String(localized: "Adjust Picture"), image: UIImage(systemName: "photo")) { [weak self] _ in self?.adjust(hit.reference.id) }
        return UIMenu(children: (menu?.children ?? []) + [action])
    }

    // MARK: Drawing

    /// Adds all pictures to an image of the scene, and the handles of the one in hand.
    func show(in frame: inout SceneFrame, size: CGSize) {
        let camera = frame.camera, colors = frame.colors
        // Nothing of the mode would react now.
        if adjusted != nil { (frame.overlay.topSolids, frame.overlay.topLines, frame.overlay.topPoints, frame.overlay.preview) = ([], [], [], nil) }
        for (reference, stand) in standing.sorted(by: { simd_distance($0.stand.middle, camera.position) > simd_distance($1.stand.middle, camera.position) }) {
            if reference.isTwoSided || stand.faces(camera), let texture = texture(of: reference) {
                frame.references.append(StandingPicture(
                    stand: stand, texture: texture, opacity: Float(reference.opacity), hasHardPixels: picture(of: reference)?.hasHardPixels ?? false))
            } else if !editor.hidesTools {
                // Tells where it is without covering anything.
                frame.overlay.outline(stand.corners, colors.label.opacity(0.2), width: 1.5)
            }
            if reference.id == selection { drawHandles(of: stand, into: &frame, size: size) }
        }
    }

    private func drawHandles(of stand: PictureStand, into frame: inout SceneFrame, size: CGSize) {
        let camera = frame.camera, accent = frame.colors.accent, halo = frame.colors.halo
        frame.overlay.path(stand.corners + stand.corners.prefix(1), accent, width: 2, halo: halo)
        for corner in stand.corners { frame.overlay.knob(corner, .white, size: 13, halo: halo) }
        guard let place = depthHandle(of: stand, camera) else { return }
        let unit = camera.unitsPerPoint(at: place, in: size)
        for way in [stand.normal, -stand.normal] {
            frame.overlay.arrow(from: place + way * 8 * unit, to: place + way * 17 * unit, unit: unit, camera: camera, accent, width: 5, head: 14, halo: halo)
        }
        frame.overlay.knob(place, .white, size: 13, halo: halo)
    }

    /// Seen from the front, nobody can tell how far away a picture is, so there is nothing to take hold of.
    private func depthHandle(of stand: PictureStand, _ camera: OrbitCamera) -> SIMD3<Float>? {
        abs(dot(stand.normal, camera.directionToViewer(from: stand.handle))) < 0.97 ? stand.handle : nil
    }
}

private extension OrbitCamera {
    /// From the side, a picture is not more than a line.
    func canSee(_ stand: PictureStand, of reference: Reference) -> Bool {
        let angle = dot(stand.normal, directionToViewer(from: stand.middle))
        return (reference.isTwoSided ? abs(angle) : angle) > 0.25
    }

    /// Looks at a picture exactly from the front.
    mutating func face(_ stand: PictureStand) {
        let normal = stand.normal
        (pitch, yaw) = stand.isFlat ? (normal.y * (.pi / 2 - 0.001), atan2(-stand.right.z, stand.right.x)) : (0, atan2(normal.x, normal.z))
    }
}

// MARK: Touches

extension ReferenceController: CanvasController {
    var editsOnlyWhereGrabbed: Bool { true }

    /// Whoever taps the canvas is done with the picture.
    func tap(_ touch: CanvasTouch) { _ = putAway() }

    func canGrab(_ touch: CanvasTouch) -> Bool { handle(at: touch) != nil }

    private func handle(at touch: CanvasTouch) -> PictureGrip.Handle? {
        guard let stand = adjusted?.stand else { return nil }
        func gap(_ place: SIMD3<Float>) -> CGFloat {
            touch.camera.project(place, in: touch.size).map { hypot($0.x - touch.location.x, $0.y - touch.location.y) } ?? .infinity
        }
        var handles = stand.corners.enumerated().map { (handle: PictureGrip.Handle.corner($0.offset), gap: gap($0.element)) }
        if let place = depthHandle(of: stand, touch.camera) {
            let way = stand.normal * 22 * touch.camera.unitsPerPoint(at: place, in: touch.size)
            handles.append((.depth, min(gap(place), gap(place + way), gap(place - way))))
        }
        if let closest = handles.min(by: { $0.gap < $1.gap }), closest.gap < 26 { return closest.handle }
        return stand.hit(touch.ray) == nil ? nil : .picture
    }

    func beginStroke(_ touch: CanvasTouch) {
        guard let (reference, stand) = adjusted, let handle = handle(at: touch) else { return }
        let project = editor.project
        grip = PictureGrip(
            handle: handle, start: touch.ray, stand: stand, pixel: 1 / Float(project.pixelsPerUnit), tile: editor.modeling.tileLength,
            exactWidth: exactWidth(of: reference), model: project.sceneBounds)
    }

    func moveStroke(_ touch: CanvasTouch) {
        guard let grip else { return }
        let stand = grip.moved(to: touch.ray, reach: 8 * touch.camera.unitsPerPoint(at: grip.stand.middle, in: touch.size))
        dragged = stand
        guard case .corner = grip.handle else { return }
        let size = stand.size / grip.pixel, style = FloatingPointFormatStyle<Float>.number.precision(.fractionLength(0...1))
        dragLabel = "\(size.x.formatted(style)) × \(size.y.formatted(style)) px"
    }

    func endStroke() {
        if let dragged, let selection { update(selection) { $0.stand = dragged } }
        cancelStroke()
    }

    func cancelStroke() { (grip, dragged, dragLabel) = (nil, nil, nil) }
}
