import Observation
import SwiftUI
import simd

enum ExportTab { case model, render }

/// What is exported from a scene with several objects.
nonisolated enum ExportSubject: Hashable, Codable, Sendable {
    case scene
    /// Every object in a file of its own.
    case each
    /// Every folder in a file of its own, and so is each object outside of them.
    case folders
    /// An object, or a folder as one.
    case object(UUID)
}

/// Finished files on their way to the share sheet, usually one.
struct SharedFile: Identifiable, Equatable {
    let id = UUID()
    var urls: [URL]
    var title: String
    var thumbnail: UIImage?

    var url: URL { urls[0] }
}

/// Settings for exporting, and the canvas while they are being chosen.
@Observable
final class ExportController: CanvasController {
    unowned let editor: Editor

    /// What may be wrong with the model, and the state of it in which that was found.
    var findings: (key: [AnyHashable], list: [Finding]) = ([], [])
    /// The names of findings that somebody does not want to hear about.
    var ignoredFindings: Set<String> = []

    var kind = ExportKind.model {
        didSet {
            guard kind != oldValue else { return }
            startTime = .now
            // Whoever chooses what to make wants to see that, and not the camera from outside.
            _ = editor.pictureCamera.putAway()
            if tab == .model {
                leaveFrame()
                editor.moveAside()
            } else if isFitted {
                fitPicture()
            }
        }
    }
    var tab: ExportTab { kind == .model || kind == .sheets ? .model : .render }
    /// Whether the canvas looks through the camera. It does not while somebody has that in hand and moves it from outside.
    var isFraming: Bool { tab == .render && !editor.pictureCamera.isHeld }

    var destination = ExportController.stored("export.destination", ModelDestination.blender) { didSet { store("export.destination", destination) } }
    private var modelSettings = ExportController.stored("export.models", [ModelDestination: ModelSettings]()) {
        didSet { store("export.models", modelSettings) }
    }
    /// What the chosen app gets. Changes are remembered for every app on its own.
    var model: ModelSettings {
        get { modelSettings[destination] ?? destination.settings }
        set { modelSettings[destination] = newValue == destination.settings ? nil : newValue }
    }
    var includesCollisions: Bool {
        get { model.includesCollisions ?? true }
        set { model.includesCollisions = newValue ? nil : false }
    }
    var hasCleanEdges: Bool {
        get { model.hasCleanEdges ?? true }
        set { model.hasCleanEdges = newValue ? nil : false }
    }
    var trimsClearAreas: Bool {
        get { model.trimsClearAreas ?? false }
        set { model.trimsClearAreas = newValue ? true : nil }
    }

    var render = ExportController.stored("export.render", RenderSettings()) { didSet { if render != oldValue { store("export.render", render) } } }
    /// Whether animations are shown, or everything at rest.
    private var isMoving = false { didSet { startTime = .now } }
    /// The moment of the animation that a picture shows.
    var clipFrame = 0.0
    /// Whether a video turns the model, once for models that move and once for those that stand still.
    private var turnsClip = false
    private var turnsStill = true
    var isTurning: Bool {
        get { plan.isTurning }
        set {
            guard newValue != isTurning else { return }
            if plan.isMoving { turnsClip = newValue } else { turnsStill = newValue }
            if isFitted, tab == .render { fitPicture() }
        }
    }

    // MARK: Timelapse

    let timelapse = TimelapseController()
    /// Whether a video shows how the project came to be, instead of what moves in it.
    var showsTimelapse = false {
        didSet {
            guard showsTimelapse != oldValue else { return }
            startTime = .now
            if isFitted, tab == .render { fitPicture() }
        }
    }
    var isTimelapse: Bool { kind == .video && showsTimelapse }
    /// Without any step there is nothing to show.
    var hasSteps: Bool { editor.changeCount >= 0 && !editor.document.history.past.isEmpty }

    /// Where the camera of a timelapse is. A model that turns needs more room.
    var timelapseCamera: TimelapseSettings.Camera {
        get { render.timelapse.camera }
        set {
            guard newValue != timelapseCamera else { return }
            render.timelapse.camera = newValue
            startTime = .now
            if isFitted, tab == .render { fitPicture() }
        }
    }

    /// Shows how the project came to be, from wherever somebody asks for it.
    func openTimelapse() {
        (kind, showsTimelapse) = (.video, true)
        withAnimation(.snappy(duration: 0.22)) { editor.mode = .export }
    }

    /// Changes whenever there is something else to read. Nil as long as nobody wants a timelapse.
    var timelapseSource: TimelapseController.Source? {
        guard isTimelapse else { return nil }
        let part = if case .object(let id) = subject { TimelapseSubject.only(id) } else { TimelapseSubject.scene }
        return TimelapseController.Source(step: editor.changeCount, subject: part)
    }

    func readTimelapse() async {
        guard let timelapseSource else { return }
        await timelapse.read(editor.document.history, of: editor.project, timelapseSource)
        if !Task.isCancelled { startTime = .now }
    }

    /// The picture of the finished model, which a timelapse leads to.
    private var timelapseFrame: TimelapseCut.Frame {
        guard isFraming, pictureArea.width > 1 else { return TimelapseCut.Frame(camera: camera, aspect: Float(aspect)) }
        var camera = PictureCamera(editor.camera, area: pictureArea, in: canvasSize)
        camera.isFitted = isFitted
        return TimelapseCut.Frame(camera: camera, aspect: Float(aspect))
    }

    /// There is nothing to edit, so fingers only move the view, and two of them do everything but turn it.
    var editsOnlyWhereGrabbed: Bool { true }
    var slidesWithTwoFingers: Bool { true }
    /// Whoever moves a picture wants the model higher or lower in it, and not farther away on the floor.
    var slidesUpright: Bool { isFraming }

    // MARK: Objects

    /// Everything that can be exported by itself.
    var objects: [SceneObject] { editor.project.objects.filter(isExported) }

    /// Things that are only there to bump into are a part of models, and of no picture.
    private func isExported(_ object: SceneObject) -> Bool { object.hasVisibleTiles || kind == .model && includesCollisions && object.hasVisibleCollisions }
    /// With a single object there is nothing to choose.
    var hasChoice: Bool { objects.count > 1 }

    /// What people can choose from: everything in the scene the way the list shows it, and folders as one thing.
    struct Choice: Identifiable {
        var id: UUID
        var name: String
        var isFolder = false
    }

    var choices: [Choice] {
        let project = editor.project, known = Dictionary(objects.map { ($0.id, $0) }) { first, _ in first }
        func visit(_ items: [Project.SceneItem]) -> [Choice] {
            items.flatMap { item -> [Choice] in
                guard let children = item.children else { return known[item.id].map { [Choice(id: $0.id, name: $0.name, isFolder: $0.onlyLayer?.isFolder ?? true)] } ?? [] }
                let isWhole = item.objects.count { known[$0] != nil } > 1 && project.canJoin([.folder(item.id)])
                return (isWhole ? [Choice(id: item.id, name: project.folder(item.id)?.name ?? "", isFolder: true)] : []) + visit(children)
            }
        }
        return visit(project.sceneTree)
    }

    /// Whether some of these are folders that can be taken as one. All others are one thing anyway.
    func hasFolders(_ choices: [Choice]) -> Bool { choices.contains { editor.project.folder($0.id) != nil } }

    /// Folders that are joined for their files, for as long as nothing has changed.
    @ObservationIgnored private var bound: (step: Int, subject: ExportSubject, project: Project?)?

    private func binding(_ subject: ExportSubject) -> Project? {
        if let bound, bound.step == editor.changeCount, bound.subject == subject { return bound.project }
        let scene = editor.project, project = if case .object(let id) = subject { scene.bound(folder: id).map(scene.alone) } else { scene.bindingFolders() }
        bound = (editor.changeCount, subject, project)
        return project
    }

    private var chosenSubject = ExportSubject.scene
    var subject: ExportSubject {
        get {
            switch chosenSubject {
            case .object(let id) where !hasChoice || !objects.contains { $0.id == id } && !(editor.project.folder(id) != nil && editor.project.canJoin([.folder(id)])): .scene
            // Pictures show a single object or everything.
            case .each where !hasChoice || tab == .render, .folders where !hasChoice || tab == .render: .scene
            case .folders where editor.project.folders.isEmpty: .each
            default: chosenSubject
            }
        }
        set {
            guard newValue != subject else { return }
            chosenSubject = newValue
            startTime = .now
            if isFitted, tab == .render { fitPicture() }
        }
    }

    /// The part of the scene that is exported, right where it is. The animation of its active object decides about time.
    var project: Project {
        let subject = subject, project = (subject == .folders ? binding(subject) : nil) ?? editor.project
        if case .object(let id) = subject { return project.folder(id) == nil ? project.focusing(on: id).solo : binding(subject) ?? project }
        if project.activeObject.hasVisibleTiles, !project.clips.isEmpty { return project }
        return objects.first { !$0.clips.isEmpty }.map { project.focusing(on: $0.id) } ?? project
    }

    var exportedObjects: [SceneObject] { project.objects.filter(isExported) }

    var clips: [Clip] { project.clips }
    var isEmpty: Bool { kind == .sheets ? exportedSheets.isEmpty : objects.isEmpty }
    /// Why there is nothing to export. Nil when there is something.
    var needs: LocalizedStringResource? {
        guard isEmpty else { return isTimelapse && timelapse.reel?.isEmpty == true ? "No steps yet" : nil }
        if kind == .sheets { return "No sheet selected" }
        return editor.project.objects.allSatisfy(\.isEmpty) ? "The scene is empty" : "Everything is hidden"
    }

    /// Those that somebody has left out.
    private var skippedSheets: Set<UUID> = []
    /// Every sheet of the project, no matter whether a model shows it.
    var sheets: [Sheet] { editor.project.sheets }
    /// With a single sheet there is nothing to choose.
    var exportedSheets: [Sheet] { sheets.count == 1 ? sheets : sheets.filter { !skippedSheets.contains($0.id) } }

    func toggle(_ sheet: Sheet) { skippedSheets.formSymmetricDifference([sheet.id]) }

    /// Every exported object with animations. In a scene they all move together.
    var movingObjects: [SceneObject] { exportedObjects.filter { !$0.clips.isEmpty } }

    /// The animation that decides about time, or nil for everything at rest. Animate mode shows the same one.
    var clipID: UUID? {
        get { isMoving ? editor.animation.clip(of: project.activeObject)?.id : nil }
        set {
            if let newValue { editor.animation.show(newValue, of: project.activeObjectID) }
            isMoving = newValue != nil
        }
    }

    @ObservationIgnored private let tileFinder = ShownTileFinder()
    @ObservationIgnored private let stillScene = StillScene()

    /// What a picture draws. It looks the same as the project, and takes much less time with many objects.
    private func scene(_ project: Project, _ plan: RenderPlan) -> Project { stillScene.joined(project.finished(), moving: Set(plan.clips.keys)) }

    var plan: RenderPlan {
        var plan = plainPlan
        if plan.isTimelapse { plan.cut = timelapse.cut(render.timelapse, framesPerSecond: plan.framesPerSecond, frame: timelapseFrame) }
        return plan
    }

    /// Without the images of a timelapse. Those depend on the camera, and where that is depends on everything else. Views ask for this one, or all of
    /// them would be made again while somebody turns the picture.
    var plainPlan: RenderPlan {
        let project = project
        // Nothing moves by itself while the model is being built.
        var plan = RenderPlan(
            kind: kind, settings: render, leader: project.activeObjectID, clipFrame: clipFrame, tiles: isTimelapse ? ShownTiles() : tileFinder.tiles(of: project), turnsClip: turnsClip,
            turnsStill: turnsStill, isTimelapse: isTimelapse)
        // By day nobody sees how a lamp on a tile gets darker, but what somebody has put into the scene shines all the same.
        if !isTimelapse { plan.lights = (plan.isNight ? plan.tiles.lights : []).union(render.isLit ? project.lights.filter(\.isVisible).compactMap(\.motion) : []) }
        if plan.blur > 0 { plan.focus = focus.map { PictureFocus(place: $0) } ?? focusFinder.focus(of: project) }
        if plan.backgroundKind == .picture { plan.backdrop = Backdrops.shared.picture(render.backdrop) }
        guard isMoving, !isTimelapse else { return plan }
        for object in movingObjects { plan.clips[object.id] = editor.animation.clip(of: object) }
        return plan
    }

    init(editor: Editor) { self.editor = editor }

    /// Repeats an export from before, while the panel may show something else.
    init(editor: Editor, order: ExportOrder) {
        (self.editor, isRepeating) = (editor, true)
        (kind, destination, modelSettings) = (order.kind, order.destination, [order.destination: order.settings])
        (chosenSubject, skippedSheets) = (order.subject, order.skippedSheets)
    }

    /// Nothing that belongs to the panel changes then.
    @ObservationIgnored private var isRepeating = false

    // MARK: Background

    /// Whoever wants a picture gets the one from the last time.
    func setBackground(_ kind: BackgroundKind) {
        render.background = kind
        let pictures = Backdrops.shared.all
        if kind == .picture, render.backdrop.map(pictures.contains) != true { render.backdrop = pictures.first }
    }

    /// Puts a picture behind the model. A small drawing is most likely meant to repeat.
    func addBackdrop(_ data: Data?) async {
        guard let data, let picture = await Backdrops.shared.add(data, inUse: render.backdrop) else {
            return editor.problem = Editor.Problem(title: "The image can’t be opened.", CocoaError(data == nil ? .fileReadUnknown : .fileReadCorruptFile))
        }
        var next = render
        next.keepBackdrops(Backdrops.shared.all)
        next.backdrop = picture.id
        next.tilesBackdrop = picture.isSmall
        render = next
    }

    // MARK: Focus

    /// The place that somebody wants to be sharp in pictures of this project. Nil leaves the choice to the app.
    var focus: SIMD3<Float>?
    @ObservationIgnored private let focusFinder = FocusFinder()
    /// Shows for a moment what is sharp. It is a new one every time.
    private(set) var focusMark: UUID?
    @ObservationIgnored private var markTask: Task<Void, Never>?

    /// Like in a camera, the place that somebody taps is sharp from then on. A tap beside the model leaves the choice to the app again.
    func tap(_ touch: CanvasTouch) {
        let plan = plan
        guard tab == .render, !isWorking, plan.blur > 0, pictureArea.contains(touch.location) else { return }
        var frame = SceneFrame(project: project.finished(), camera: touch.camera, plane: WorkPlane(), colors: CanvasColors(.current))
        plan.apply(plan.shot(step), to: &frame)
        focus = frame.place(at: touch.location, in: touch.size)
        showFocus()
    }

    /// Shows what is sharp until `hideFocus`, or only for a moment.
    func showFocus(stays: Bool = false) {
        markTask?.cancel()
        focusMark = UUID()
        if !stays { hideFocus() }
    }

    func hideFocus() {
        markTask?.cancel()
        markTask = Task {
            try? await Task.sleep(for: .seconds(1.1))
            if !Task.isCancelled { focusMark = nil }
        }
    }

    /// Where the sharp place is on the canvas right now.
    var focusPoint: CGPoint? {
        let plan = plan
        guard let sharp = plan.focus else { return nil }
        var camera = editor.camera
        if let cut = plan.cut, let image = plan.shot(step).image { cut.aim(&camera, at: image) } else if let bounds = project.sceneBounds { camera.turn(by: plan.shot(step).turn, around: (bounds.min + bounds.max) / 2) }
        return camera.project(sharp.place + camera.back * sharp.front, in: canvasSize)
    }

    func decorate(_ frame: inout SceneFrame, size: CGSize) {
        frame.project = project.finished()
        guard isFraming else { return }
        frame.overlay = SceneOverlay()
        let plan = plan, shot = plan.shot(step), state = plan.cut.flatMap { cut in shot.image.map { cut.images[$0].state } }
        frame.project = state.flatMap(timelapse.scene) ?? scene(frame.project, plan)
        plan.apply(shot, to: &frame)
        guard pictureArea.width > 1 else { return }
        let hasOwnPixels = render.isPixelated || kind == .sprites
        frame.picture = FramedPicture(area: pictureArea, style: plan.style, pixelSize: hasOwnPixels ? (plan.drawnSize.width, plan.drawnSize.height) : nil)
    }

    /// Starts with the pose that was last shown while animating.
    func prepare() {
        let animation = editor.animation!, leader = project.activeObject, clip = animation.clip(of: leader)
        guard clip?.id != lastClipID || animation.time != lastClipFrame else { return }
        (lastClipID, lastClipFrame) = (clip?.id, animation.time)
        isMoving = clip != nil
        clipFrame = leader.id == editor.project.activeObjectID ? animation.time : animation.frame(of: leader)
    }

    @ObservationIgnored private var lastClipID: UUID?
    @ObservationIgnored private var lastClipFrame = 0.0

    /// Whatever is being written goes on in the other modes.
    func finish() {
        if tab == .render { leaveFrame() }
        timelapse.forget()
    }

    /// The panel goes away. A file that has not been shared yet waits until it is back.
    func leavePanel() { if sharedFile != nil { editor.notice = .readyToShare } }

    // MARK: Framing

    /// The part of the canvas that ends up in the picture.
    private(set) var pictureArea = CGRect.zero
    private var canvasSize = CGSize.zero
    /// The place of the panel on the canvas.
    var panelArea = CGRect.zero
    /// The places of the other open panels.
    var sidePanels: [CGRect] = []

    /// The view while a picture is composed is separate from the one for modeling, which waits until that is over. The other one is saved
    /// with the project.
    @ObservationIgnored private var modelingCamera: OrbitCamera?
    @ObservationIgnored private var fittedCamera: OrbitCamera?
    @ObservationIgnored private var fitEnd = Date.distantPast

    /// Whether the size and place of the model are still the ones that were chosen automatically.
    var isFitted: Bool {
        let camera = editor.camera
        guard let fittedCamera, fitEnd < .now else { return fittedCamera != nil }
        return max(simd_distance(camera.target, fittedCamera.target), abs(camera.distance - fittedCamera.distance)) < camera.distance * 0.001
    }

    /// Changes whenever the view turns.
    var turning: [Float] { [editor.camera.yaw, editor.camera.pitch] }

    /// After a turn, another side of the model needs a little more or less room. This waits until the view rests and no
    /// finger holds it anymore. Whoever zooms or moves the view decides for themselves.
    func keepFitted() async {
        repeat { try? await Task.sleep(for: .milliseconds(180)) } while !Task.isCancelled && editor.canvasFingers > 0
        guard !Task.isCancelled, tab == .render, isFitted, let fittedCamera else { return }
        let camera = editor.camera
        if abs(camera.yaw - fittedCamera.yaw) + abs(camera.pitch - fittedCamera.pitch) > 1e-3 { fitPicture() }
    }

    /// Called when the frame on the canvas gets a new place or shape. On its way out it may still do so, which means nothing anymore.
    func place(_ area: CGRect, in size: CGSize) {
        guard editor.mode == .export, isFraming, area != pictureArea || size != canvasSize else { return }
        let isFirst = modelingCamera == nil, wasFitted = isFitted
        if !isFirst { rememberCamera() }
        (pictureArea, canvasSize) = (area, size)
        if isFirst { modelingCamera = editor.settledCamera }
        // Somebody who has chosen a view gets exactly that one, wherever the frame is.
        if let camera = editor.project.camera, isFirst ? !camera.isFitted : !wasFitted {
            fittedCamera = nil
            return editor.withCameraAnimation { $0 = camera.view(in: area, of: size) }
        }
        let known = editor.project.camera ?? .first
        fitPicture { view in if isFirst { (view.yaw, view.pitch, view.isOrthographic) = (known.yaw, known.pitch, known.isOrthographic) } }
    }

    /// Keeps the view with the project, for the next time and for the camera in the scene.
    private func rememberCamera() {
        guard modelingCamera != nil, pictureArea.width > 1 else { return }
        var camera = PictureCamera(editor.settledCamera, area: pictureArea, in: canvasSize)
        (camera.isFitted, camera.isVisible) = (isFitted, editor.pictureCamera.isVisible)
        editor.remember(camera)
    }

    /// Does that as soon as the view rests and no finger holds it anymore.
    func keepCamera() async {
        repeat { try? await Task.sleep(for: .milliseconds(400)) } while !Task.isCancelled && editor.canvasFingers > 0
        if !Task.isCancelled, tab == .render { rememberCamera() }
    }

    /// Goes back to the view of the scene.
    func leaveFrame() {
        guard let camera = modelingCamera else { return }
        rememberCamera()
        modelingCamera = nil
        pictureArea = .zero
        editor.withCameraAnimation { $0 = camera }
    }

    /// The view that 2D games would call the current one, or nil for any other. Choosing one moves the camera there.
    var spriteView: SpriteView? {
        get { SpriteView.allCases.first { $0.matches(editor.camera) } }
        set { if let newValue { fitPicture { newValue.apply(to: &$0) } } }
    }

    /// Puts the whole model in the middle of the picture, with room for everything it does.
    func fitPicture(from turn: (inout OrbitCamera) -> Void = { _ in }) {
        guard pictureArea.width > 1, project.sceneBounds != nil else { return }
        editor.withCameraAnimation { view in
            turn(&view)
            view = fitted(PictureCamera(view, area: pictureArea, in: canvasSize)).view(in: pictureArea, of: canvasSize)
            fittedCamera = view
        }
        fitEnd = .now + 0.35
    }

    // MARK: The camera in the scene

    /// Where pictures are taken from, also before anybody has looked at one. As long as nobody has chosen how close it is, it follows the model.
    var camera: PictureCamera {
        let known = editor.project.camera ?? .first
        return known.isFitted ? fitted(known) : known
    }

    /// The width of a picture divided by its height.
    var aspect: CGFloat { render.aspect(of: kind) }

    /// Everything that decides how much room the model needs. The canvas shows the camera in every image, so this has to be quick. While a finger
    /// changes something, that is no step yet, and the camera stands still until it is one.
    private struct FitKey: Equatable {
        var step: Int, subject: ExportSubject, kind: ExportKind
        var looks: [Bool]
        var clips: [UUID?]
        var frame: Double
        var direction: SIMD2<Float>
        var aspect: CGFloat
    }

    @ObservationIgnored private var knownFit: (key: FitKey, camera: PictureCamera)?
    @ObservationIgnored private let outerPoints = OuterPointFinder()

    /// The same camera at a distance from which everything can be seen.
    func fitted(_ camera: PictureCamera) -> PictureCamera {
        let key = FitKey(
            step: editor.changeCount, subject: chosenSubject, kind: tab == .render ? kind : .picture,
            looks: [isMoving, turnsClip, turnsStill, render.isLit, render.isNight, camera.isOrthographic, isTimelapse, render.timelapse.camera == .turntable],
            clips: isMoving ? editor.project.objects.map { editor.animation.clip(of: $0)?.id } : [], frame: isMoving && kind == .picture ? clipFrame : 0,
            direction: SIMD2(camera.yaw, camera.pitch), aspect: aspect)
        var result = camera
        if let knownFit, knownFit.key == key {
            (result.target, result.distance, result.width, result.isFitted) = (knownFit.camera.target, knownFit.camera.distance, knownFit.camera.width, true)
            return result
        }
        let project = project, plan = picturePlan
        guard let bounds = project.sceneBounds else { return camera }
        let middle = (bounds.min + bounds.max) / 2
        var points = outerPoints.points(of: project, at: plan.moments)
        if plan.isTurning { points = (0..<16).flatMap { step in points.map { middle + ($0 - middle).turned(by: Float(step) / 16 * 2 * .pi) } } }
        result.fit(points, around: middle, aspect: aspect)
        knownFit = (key, result)
        return result
    }

    /// What would be made in Export. The one for models shows a picture as well, because the camera has nothing else to show.
    private var picturePlan: RenderPlan {
        var plan = plainPlan
        if tab != .render { plan.kind = .picture }
        return plan
    }

    /// The picture that the camera takes, for a view of this size.
    func preview(in size: CGSize) -> SceneFrame {
        let plan = picturePlan, project = project, area = CGRect(origin: .zero, size: size)
        var frame = SceneFrame(project: scene(project, plan), camera: camera.view(in: area, of: size), plane: WorkPlane(), colors: CanvasColors(.current))
        frame.night = plan.isNight ? 1 : 0
        plan.apply(plan.still, to: &frame)
        let hasOwnPixels = plan.settings.isPixelated || plan.kind == .sprites
        frame.picture = FramedPicture(area: area, style: plan.style, pixelSize: hasOwnPixels ? (plan.drawnSize.width, plan.drawnSize.height) : nil)
        return frame
    }

    /// The picture without a border around it.
    private var roomyArea: CGRect { pictureArea.insetBy(dx: pictureArea.width * 0.1, dy: pictureArea.height * 0.1) }

    /// Puts only a part of the scene in the middle of the picture. It stays there until somebody moves the view.
    func focus(on part: Project) {
        let points = part.outerPoints(at: plan.moments)
        guard let first = points.first, pictureArea.width > 1 else { return }
        let middle = (points.reduce(first, simd_min) + points.reduce(first, simd_max)) / 2
        // The middle of the picture may be beside the middle of the canvas.
        let area = roomyArea, size = canvasSize
        editor.withCameraAnimation { camera in
            camera.target = middle
            camera.offset = SIMD2(Float(area.midX / size.width) * 2 - 1, 1 - Float(area.midY / size.height) * 2)
        }
    }

    // MARK: Playing

    @ObservationIgnored private var startTime = Date.now
    private var step = 0

    /// Videos and sprites always move. A picture only does while someone looks for the right moment.
    var isPlaying: Bool {
        guard !isWorking, !isEmpty else { return false }
        return kind == .video || kind == .sprites || kind == .picture && playsClip
    }
    /// Images per second of what is moving.
    var playbackRate: Double { kind == .picture ? 30 : plan.framesPerSecond }

    func play(at time: Date) {
        let plan = plan, seconds = max(time.timeIntervalSince(startTime), 0)
        if kind == .picture, let clip = plan.clip {
            clipFrame = (seconds * clip.rate).truncatingRemainder(dividingBy: Double(max(clip.frameCount, 1)))
        } else {
            let next = Int(seconds * plan.framesPerSecond) % max(plan.count, 1)
            if next != step { step = next }
        }
    }

    /// Plays the animation of a picture from the moment that it shows. It stops where the picture should be.
    var playsClip = false {
        didSet { if playsClip, let clip = plan.clip { startTime = .now - clipFrame / clip.rate } }
    }

    /// Shows what an animation looks like as soon as it is chosen. Without an object it is one of the active object.
    func choose(clip id: UUID?, of object: UUID? = nil) {
        if let id, let object { editor.animation.show(id, of: object) } else { clipID = id }
        isMoving = id != nil
        clipFrame = 0
        playsClip = id != nil && !UIAccessibility.isReduceMotionEnabled
        if isFitted, tab == .render { fitPicture() }
    }

    // MARK: Files

    enum Work: Equatable {
        case none
        /// The share that is done, if it is known.
        case running(Double?)
    }

    private(set) var work = Work.none
    private var job: UUID?
    @ObservationIgnored private var task: Task<Void, Never>?
    var isWorking: Bool { job != nil }
    /// Whether the panel is there to show what has become of it.
    private var isInFront: Bool { editor.mode == .export && !editor.hidesTools }
    /// Whether the file goes to a folder, and nobody has to take it.
    @ObservationIgnored private var goesToPlace = false
    var sharedFile: SharedFile?
    /// Files in the folder that this project would replace without having written them.
    private(set) var strangers: [String] = []
    @ObservationIgnored private var strangersOf: String?
    var asksAboutStrangers = false

    /// Writes a file in the background. Then it goes into the folder that somebody has chosen, or the share sheet asks.
    func start(named name: String, replacesStrangers: Bool = false) {
        guard job == nil else { return }
        // Everything that a file depends on stays the same while it is written.
        let order = ExportOrder(kind: kind, name: name, destination: destination, settings: model, subject: subject, skippedSheets: skippedSheets), place = kind.hasPlace ? editor.exportPlace : nil
        let id = UUID(), sheets = exportedSheets, files = files(named: name), project = project, model = model, plan = plan
        let name = plan.isTimelapse ? String(localized: "\(files[0].name) Timelapse") : files[0].name, states = plan.cut == nil ? nil : timelapse.reel.map(TimelapseStates.init)
        var options = model.options
        options.collisions = includesCollisions ? destination.collisionNaming : nil
        // From outside, nobody sees the picture on the canvas.
        let isOutside = tab == .render && !isFraming, size = isOutside ? CGSize(width: aspect * 1000, height: 1000) : canvasSize, area = isOutside ? CGRect(origin: .zero, size: size) : pictureArea
        var scene = SceneFrame(
            project: tab == .render ? self.scene(project, plan) : project, camera: isOutside ? camera.view(in: area, of: size) : editor.camera, plane: WorkPlane(), colors: CanvasColors(.current))
        scene.window = SceneWindow(area: area, in: size)
        scene.night = plan.isNight ? 1 : 0
        // The files of the last time make room for the new ones.
        (job, goesToPlace, sharedFile) = (id, place != nil, nil)
        playsClip = false
        // Whoever goes over to the app that waits for the file, or closes the project, still gets it.
        let time = place.map { _ in BackgroundTime() }
        task = Task { [editor] in
            defer { withExtendedLifetime(editor) { time?.end() } }
            // Most files are ready before anyone could read a progress bar.
            let start = ContinuousClock.now, patience = Duration.milliseconds(250)
            @MainActor func report(_ share: Double?) {
                if job == id, start.duration(to: .now) >= patience { work = .running(share) }
            }
            let waiting = Task {
                try await Task.sleep(for: patience)
                if work == .none { report(nil) }
            }
            do {
                // Right after Export has been opened, the background may still be on its way.
                var plan = plan
                if plan.backgroundKind == .picture, plan.backdrop == nil, let backdrop = plan.settings.backdrop { plan.backdrop = await Backdrops.shared.opened(backdrop) }
                let folder = try Self.emptyFolder(id, in: isRepeating ? "Export Again" : "Export")
                var urls: [URL] = []
                switch plan.kind {
                case .model:
                    for (index, file) in files.enumerated() {
                        let url = folder.appending(path: "\(file.name).\(model.format.rawValue)")
                        if files.count > 1 { report(Double(index) / Double(files.count)) }
                        try await Self.writeModel(project, alone: file.object, name: file.name, as: model.format, options, to: url)
                        try Task.checkCancellation()
                        urls.append(url)
                    }
                case .sheets:
                    for (sheet, file) in zip(sheets, files) {
                        let url = folder.appending(path: "\(file.name).png")
                        try await Self.write(sheet, to: url)
                        try Task.checkCancellation()
                        urls.append(url)
                    }
                case .picture, .video, .sprites: urls = [try await RenderWriter(plan: plan, scene: scene, states: states, report: report).write(to: folder, name: name)]
                }
                try Task.checkCancellation()
                if let place {
                    try await put(urls, of: sheets, into: place, order, replacesStrangers)
                    waiting.cancel()
                    if job == id { (job, work) = (nil, .none) }
                    return
                }
                let several: String, thumbnail: PixelImage?
                switch plan.kind {
                case .sheets: (several, thumbnail) = (String(localized: "\(files.count) Sheets"), sheets[0].thumbnail)
                case .model: (several, thumbnail) = (String(localized: "\(files.count) Models"), Renderer.thumbnail(of: project, size: 256))
                case .picture, .video, .sprites: (several, thumbnail) = (name, nil)
                }
                sharedFile = SharedFile(urls: urls, title: files.count > 1 ? several : name, thumbnail: thumbnail.map { UIImage(cgImage: $0.cgImage) })
                if !isInFront { editor.notice = .readyToShare }
            } catch {
                if !Task.isCancelled { editor.problem = Editor.Problem(title: "Could Not Export", error) }
            }
            waiting.cancel()
            if job == id { (job, work) = (nil, .none) }
        }
    }

    private func put(_ files: [URL], of sheets: [Sheet], into place: UUID, _ order: ExportOrder, _ replacesStrangers: Bool) async throws {
        let places = ExportPlaces.shared
        strangers = replacesStrangers ? [] : try await places.strangers(among: files, in: place, for: order.name)
        (strangersOf, asksAboutStrangers) = (order.name, !strangers.isEmpty)
        guard strangers.isEmpty else { return }
        let (written, isNew) = try await places.write(files, to: place, as: order)
        if order.kind == .sheets {
            // Whoever goes on with them in a drawing app gets them back from there. A sheet that has a file already stays with that one.
            await places.open(place) {
                for (sheet, file) in zip(sheets, written) where SheetFiles.shared.name(of: sheet.id) == nil {
                    SheetFiles.shared.note(file, for: sheet.id)
                    editor.sheetVersions[sheet.id] = await SheetFiles.shared.version(of: sheet.id)
                }
            }
        }
        let name = places.place(place)?.name ?? ""
        editor.notice = isNew ? Editor.Notice(text: "Saved in “\(name)”", symbol: "checkmark", seconds: 1.6) : .upToDate
    }

    /// The files that will be written. Sheets, and objects on their own, give their names to their files.
    private func files(named name: String) -> [(name: String, object: UUID?)] {
        var names = UniqueNames()
        func file(_ name: String, _ object: UUID? = nil) -> (name: String, object: UUID?) {
            // Neither of these can be in the name of a file.
            (names.next(name.replacing("/", with: "-").replacing(":", with: "-"), fallback: String(localized: "Model")), object)
        }
        if kind == .sheets { return Project.fileNames(of: exportedSheets).map { ($0, nil) } }
        switch subject {
        case .scene: return [file(name)]
        case .each, .folders: return exportedObjects.map { file($0.name, $0.id) }
        case .object(let id): return [file(project.activeObject.name, id)]
        }
    }

    /// Exports once more, after somebody has said yes to it.
    func replaceStrangers() {
        guard let project = strangersOf else { return }
        start(named: project, replacesStrangers: true)
    }

    /// The project closes. A folder still gets its files, but nobody is left to share one.
    func leave() { if !goesToPlace { cancel() } }

    /// Whatever is still on its way is dropped when it arrives.
    func cancel() {
        task?.cancel()
        (task, job, work) = (nil, nil, .none)
    }

    /// Files stay for as long as another app may read them, which is until the next one.
    private static func emptyFolder(_ id: UUID, in name: String) throws -> URL {
        let exports = URL.temporaryDirectory.appending(path: name), folder = exports.appending(path: id.uuidString)
        try? FileManager.default.removeItem(at: exports)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    @concurrent private nonisolated static func writeModel(_ project: Project, alone object: UUID?, name: String, as format: ModelFormat, _ options: ExportOptions, to url: URL) async throws {
        let project = object.map(project.isolating) ?? project
        let data = switch format {
        case .glb: try GLBExporter.data(for: project, name: name, options: options)
        case .fbx: try FBXExporter.data(for: project, name: name, options: options)
        }
        try data.write(to: url, options: .atomic)
    }

    /// The picture that all visible layers make together, pixel by pixel.
    @concurrent private nonisolated static func write(_ sheet: Sheet, to url: URL) async throws { try sheet.composite.pngData.write(to: url, options: .atomic) }

    // MARK: Storage

    private static func stored<Value: Decodable>(_ key: String, _ standard: Value) -> Value {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(Value.self, from: $0) } ?? standard
    }

    private func store(_ key: String, _ value: some Encodable) { if !isRepeating { UserDefaults.standard.set(try? JSONEncoder().encode(value), forKey: key) } }
}

private extension Editor.Notice {
    static var readyToShare: Editor.Notice { Editor.Notice(text: "Ready to share in Export", symbol: "square.and.arrow.up", seconds: 2.5) }
}

private extension Sheet {
    /// Enlarged by whole steps, so that its pixels stay sharp where the system shows it.
    var thumbnail: PixelImage {
        let picture = composite, factor = max(256 / max(picture.width, picture.height), 1)
        return factor == 1 ? picture : picture.scaled(width: picture.width * factor, height: picture.height * factor)
    }
}
