import Observation
import SwiftUI
import simd

enum EditorMode: String, CaseIterable, Identifiable {
    case model, pixel, level, rig, animate, export

    var id: Self { self }

    /// The ones that people can choose. Levels have to be turned on in the settings first.
    static var offered: [EditorMode] { allCases.filter { $0 != .level || CanvasSettings.shared.showsLevels } }

    var title: LocalizedStringResource {
        switch self {
        case .model: "Model"
        case .pixel: "Pixel"
        case .level: "Level"
        case .rig: "Rig"
        case .animate: "Animate"
        case .export: "Export"
        }
    }
}

/// The state of one open document window. All changes to the project go through here so that they can be undone.
@Observable
final class Editor {
    let document: ProjectDocument
    /// Hears about everything that has to be saved.
    @ObservationIgnored var changed: (() -> Void)?

    var mode = EditorMode.model {
        willSet {
            guard mode != newValue else { return }
            if newValue == .pixel { pixels.takeTileFromModel() }
            canvasController?.finish()
            if mode == .pixel { pixels.finish() }
        }
        didSet {
            guard mode != oldValue else { return }
            if mode == .level { levels.open() }
            if buildsWithTiles { leaveTexture() }
            // Export looks through it.
            if mode == .export || oldValue == .export { _ = pictureCamera.putAway() }
            moveAside()
        }
    }
    var camera = OrbitCamera()
    /// The camera of the canvas that fills the window. A level can be seen from above there, like a map.
    var frontCamera: OrbitCamera { mode == .level && levels.isMapInFront ? levels.mapCamera : camera }

    /// The upper edge of the keyboard in the window, or nil without one.
    var keyboardEdge: CGFloat?
    /// Focus Mode: nothing but the canvas is on the screen, and the button that brings the rest back. The tool in hand goes on working.
    var hidesTools = false {
        didSet {
            guard hidesTools, !oldValue else { return }
            // These have controls of their own, and nobody would see them now.
            _ = references.putAway()
            _ = lights.putAway()
            _ = pictureCamera.putAway()
        }
    }

    /// How the next single picture becomes a body, see `FromViewsView`.
    var bodyDepth = BodyDepth()

    /// The side of a cell of the grid, in tiles. Every project has its own, see `setGridSize`.
    var gridSize = 1.0 {
        didSet {
            guard gridSize != oldValue else { return }
            levels.gridSizeChanged()
            changed?()
        }
    }

    var activeLayerID: UUID? {
        didSet {
            guard activeLayerID != oldValue else { return }
            modeling?.scope.end()
            levels?.activeLayerChanged(isChosen: !isValidating)
            if !isValidating { modeling?.followShape() }
        }
    }
    /// What was in hand before a layer was added, so that undo goes back to that and not to any other one.
    @ObservationIgnored var layersBefore: [UUID: UUID] = [:]
    /// Whether something else takes the place of what is gone, without anybody having chosen it.
    @ObservationIgnored private var isValidating = false
    var activeSheetID: UUID? {
        didSet {
            guard activeSheetID != oldValue else { return }
            if let sheet = activeSheet, !sheet.isUnwrapped { tileSheetID = sheet.id }
            pixels?.followDetail()
        }
    }
    /// The sheet with tiles that was active last, see `leaveTexture`.
    @ObservationIgnored private(set) var tileSheetID: UUID?
    /// Linked copies that share one row in the list of the scene. All others have a row of their own.
    var sharedLinks: Set<UUID> { didSet { if sharedLinks != oldValue { changed?() } } }
    /// The folder in hand. Everything in it is an object of its own, so only the list knows that they belong together, until bones or keys need all
    /// of it to be one, see `bindHeldFolder`.
    var heldFolder: UUID?
    /// Copies that have stayed in hand ever since they were made. The next copy goes on the way that these were moved, so that steps go up a stair.
    /// Whoever lets go of them and takes them again only wants a copy, see `repeatsMovement`.
    @ObservationIgnored var freshCopies: Set<UUID> = []
    /// What is known about the textures of unwrapped faces.
    @ObservationIgnored let textureLooks = TextureLooks()
    /// A library object that is being dragged over the canvas.
    var placing: PlacingPreview?
    /// Where the canvas is in the window.
    @ObservationIgnored var canvasFrame = CGRect.zero { didSet { if canvasFrame.size != oldValue.size { moveAside() } } }
    /// What covers the canvas at its trailing edge, in the window.
    @ObservationIgnored var panels: [CGRect] = [] {
        didSet {
            guard panels != oldValue else { return }
            rigging.panels = solidPanels
            moveAside()
        }
    }
    /// The history among them, which is told first. People only glance at it while they work, so models stay where they are.
    @ObservationIgnored var historyPanel: CGRect?
    /// Those that models make room for.
    private var solidPanels: [CGRect] { panels.filter { $0 != historyPanel } }
    /// How far notes at the top move away from the middle, because panels are in their way.
    private(set) var noteShift: CGFloat = 0
    /// Whether there is no room beside the panels, so that they have to make room themselves.
    private(set) var isTight = false
    /// The room for a note with several lines.
    private(set) var longNote: (width: CGFloat, shift: CGFloat) = (480, 0)
    @ObservationIgnored private let opened = ContinuousClock.now

    /// The mirror for modeling and for painting on the model.
    private(set) var mirror: ModelMirror!
    /// What is hidden while people work on a part of the model.
    private(set) var isolation: Isolation!
    private(set) var modeling: ModelingController!
    private(set) var pixels: PixelController!
    private(set) var rigging: RigController!
    private(set) var animation: AnimationController!
    private(set) var export: ExportController!
    private(set) var references: ReferenceController!
    private(set) var lights: LightController!
    /// The camera for pictures, as something in the scene. The one that the canvas looks through is `camera`.
    private(set) var pictureCamera: CameraController!
    private(set) var levels: LevelController!
    private(set) var history: HistoryController!
    @ObservationIgnored private var openChange: Project?
    @ObservationIgnored private var openName: StepName?
    @ObservationIgnored private let levelMesher = LevelMesher()
    /// The project before the first change of this moment. A tap may change several things, and all of them are one step.
    @ObservationIgnored private var momentStart: Project?
    @ObservationIgnored private var momentName: StepName?

    init(document: ProjectDocument) {
        self.document = document
        activeLayerID = document.project.topLayer?.id
        activeSheetID = document.project.mostUsedSheet()
        sharedLinks = document.project.crowdedLinks
        mirror = ModelMirror(editor: self)
        isolation = Isolation(editor: self)
        modeling = ModelingController(editor: self)
        pixels = PixelController(editor: self)
        rigging = RigController(editor: self)
        animation = AnimationController(editor: self)
        export = ExportController(editor: self)
        references = ReferenceController(editor: self)
        lights = LightController(editor: self)
        pictureCamera = CameraController(editor: self)
        levels = LevelController(editor: self)
        history = HistoryController(editor: self)
        refreshUndoState()
        frameModel()
    }

    var project: Project { document.project }

    // MARK: Active layer and sheet

    var activeLayer: ModelLayer? { project.layerIndex(activeLayerID).map { project.layers[$0] } ?? project.topLayer }
    var activeSheet: Sheet? { project.sheetIndex(activeSheetID).map { project.sheets[$0] } ?? project.sheets.first }

    // MARK: Changes

    /// Makes a change in one undoable step. The body works on a copy, so it can safely read the editor. The name shows up in the list of all
    /// steps. In the middle of a drag it is the one of the drag that counts.
    func change(_ name: StepName? = nil, _ body: (inout Project) -> Void) {
        leavePast()
        if openChange == nil { modeling?.settleSelection() }
        let before = document.project
        var next = before
        next.markFolders()
        body(&next)
        next.updatePictures(since: before)
        next.updateLevels(since: before, using: levelMesher, withCollisions: openChange == nil)
        if next.dropLostShapes(since: before) { notice = .converted }
        // A finger that is still on its way may go anywhere.
        if openChange == nil, !next.followTextures(since: before) { notice = .textureIsFull }
        next.followLinks(since: before)
        // In the middle of a drag nobody turns a folder.
        if openChange == nil, next.hasLayerFolders { next.settleFolders() }
        document.project = next
        isolation.follow()
        modeling.scope.follow()
        if openChange == nil { registerUndo(before, name) }
    }

    /// Starts a change that grows while a finger moves. Finish it with `endChange` or `cancelChange`.
    func beginChange(_ name: StepName? = nil) {
        leavePast()
        if openChange == nil { modeling?.settleSelection() }
        (openChange, openName) = (openChange ?? document.project, openName ?? name)
    }

    /// A change can turn out to be another one than it seemed to be in the beginning.
    func renameChange(_ name: StepName) { if openChange != nil { openName = name } }

    func endChange() {
        guard let before = openChange else { return }
        let name = openName
        (openChange, openName) = (nil, nil)
        document.project.updateLevels(since: before, using: levelMesher)
        if document.project.hasLayerFolders { document.project.settleFolders() }
        followTextures(since: before)
        registerUndo(before, name)
    }

    /// Does what `change` leaves out in the middle of a drag. The same faces are selected afterwards, they only show another place of a sheet.
    private func followTextures(since before: Project) {
        guard document.project.sheets.contains(where: \.isUnwrapped) else { return }
        var next = document.project
        if !next.followTextures(since: before) { notice = .textureIsFull }
        next.followLinks(since: before)
        document.project = next
        isolation.follow()
        modeling.scope.follow()
        modeling.remember()
    }

    func cancelChange() {
        guard let before = openChange else { return }
        (openChange, openName) = (nil, nil)
        document.project = before
        validate()
    }

    /// Nothing on the screen changes the project while somebody looks back. Something else may, such as a picture that another app has saved. Then
    /// the project as it is now has to be there again.
    private func leavePast() { if history?.isLooking == true { history.stopLooking() } }

    /// The project as it was when the open change began.
    var projectBeforeChange: Project { openChange ?? document.project }
    /// Whether a change is still growing.
    var isInsideChange: Bool { openChange != nil }

    /// Counts up with every step, also when one is taken back.
    private(set) var changeCount = 0

    /// The history that belongs to the project as it is right now, even in the middle of a drag.
    var currentHistory: ProjectHistory {
        guard let openChange else { return document.history }
        var history = document.history
        history.add(ProjectMemory(openChange, comparedTo: document.project), openName)
        return history
    }

    /// Takes the last step back without a word, to make it again in another way.
    func takeBackLastChange() {
        guard openChange == nil else { return }
        travel { $0.stepBackToReplace(from: $1) }
    }

    private func registerUndo(_ before: Project, _ name: StepName?) {
        changeCount += 1
        rigging?.forgetStart()
        let start = momentStart ?? before
        // Whatever a shape was converted for says more.
        momentName = momentName == .convert ? name ?? momentName : momentName ?? name
        let step = ProjectMemory(start, comparedTo: document.project), called = momentName ?? StepName(from: start, to: document.project)
        if momentStart != nil {
            document.history.replaceLast(with: step, called, from: stepView)
        } else {
            momentStart = before
            document.history.add(step, called, from: stepView)
            Task { endMoment() }
        }
        refreshUndoState()
        modeling?.noteChange()
        changed?()
    }

    /// From where somebody looks at the model right now. In Export that is the camera of a picture, which has nothing to do with the work.
    private var stepView: StepView? { mode == .export ? nil : StepView(settledCamera) }

    /// Keeps where pictures are taken from. Looking around is nothing that anybody would want to take back, so it is no step.
    func remember(_ camera: PictureCamera) {
        guard openChange == nil, project.camera?.isClose(to: camera) != true else { return }
        endMoment()
        document.project.camera = camera
        changed?()
    }

    /// Whatever changes from now on is another step.
    func endMoment() {
        (momentStart, momentName) = (nil, nil)
        modeling?.settleSelection()
    }

    /// Goes to another state of the project. Returns whether there was one.
    @discardableResult
    private func travel(_ step: (inout ProjectHistory, Project) -> Project?) -> Bool {
        finishTyping?()
        endMoment()
        let project = step(&document.history, document.project)
        refreshUndoState()
        guard let project else { return false }
        arrive(at: project)
        modeling.arrive()
        changed?()
        return true
    }

    private func arrive(at project: Project) {
        // Bones and keys make one object out of a folder. Without them it is a folder again, and stays in hand.
        let before = document.project, inHand = before.activeObjectID
        document.project = project
        if project.folder(inHand) != nil { heldFolder = inHand }
        changeCount += 1
        pixels.followMirror(since: before)
        validate()
    }

    /// Makes a state from the list the present one. Undo leads right back, because that is a step like any other, and everything that came later
    /// stays in the list. Steps that were only taken back are made again.
    func goBack(to look: HistoryController.Look) {
        guard openChange == nil else { return }
        if look.state.place == .ahead, let number = document.history.number(ofAhead: look.state.id) {
            travel { $0.go(to: number, from: $1) }
        } else {
            finishTyping?()
            endMoment()
            rigging.forgetStart()
            document.history.add(ProjectMemory(document.project, comparedTo: look.project), .goBack, from: stepView)
            refreshUndoState()
            arrive(at: look.project)
            modeling.noteChange()
            changed?()
        }
        notice = look.state.time.map { Notice(text: "Went back to \($0.formatted(date: .omitted, time: .shortened))", symbol: StepName.goBack.symbol, seconds: 1.8) }
            ?? Notice(text: "Went back", symbol: StepName.goBack.symbol)
    }

    /// A short message that shows up over the canvas and goes away by itself.
    struct Notice: Identifiable {
        let id = UUID()
        var text: LocalizedStringResource
        var symbol: String
        /// How long people need to read it.
        var seconds = 1.1

        static var upToDate: Notice { Notice(text: "Already up to date", symbol: "checkmark", seconds: 1.6) }
    }

    var notice: Notice?
    /// While somebody types, shortcuts like the one for Copy belong to the text or the number.
    var isTyping: Bool { typesText || NumberKeys.shared.areOpen }
    var typesText = false
    /// Takes over a name that somebody is typing in a list. It is a step of its own, so it has to be there before any step is taken back.
    @ObservationIgnored var finishTyping: (() -> Void)?

    /// Something that did not work out. It stays until people have read it, because they count on it.
    struct Problem: Identifiable {
        let id = UUID()
        var title: LocalizedStringResource
        var message: String

        init(title: LocalizedStringResource, _ error: any Error) {
            (self.title, message) = (title, error.localizedDescription)
        }
    }

    var problem: Problem?
    /// How many fingers are on the canvas right now.
    @ObservationIgnored var canvasFingers = 0
    /// Whether somebody is in the middle of something.
    var isBusy: Bool { canvasFingers > 0 || openChange != nil || pixels.live != nil || pixels.adjustment != nil }
    /// Asks whether shapes may become ordinary tiles, see `canEditTiles`.
    var convertQuestion: ConvertQuestion?
    /// The folder that this project is exported into, see `ExportPlaces`.
    var exportPlace: UUID? { didSet { if exportPlace != oldValue { changed?() } } }
    /// The one that repeats an export from before.
    var repeatedExport: ExportController?
    /// Which version of its file each sheet knows, see `SheetFiles`.
    @ObservationIgnored var sheetVersions: [UUID: String] = [:]
    /// Where the canvas was touched last.
    @ObservationIgnored var lastTouch = CGPoint(x: 400, y: 400)

    private var hasPast = false
    private var hasFuture = false
    var canUndo: Bool { !history.isLooking && (hasPast || mode == .rig && rigging.isStartingBone || modeling.canTakeBackSelection) }
    var canRedo: Bool { !history.isLooking && (hasFuture || mode == .rig && rigging.canBringBackStart || modeling.canBringBackSelection) }

    func refreshUndoState() {
        let history = document.history
        if hasPast == history.past.isEmpty { hasPast.toggle() }
        if hasFuture == history.future.isEmpty { hasFuture.toggle() }
    }

    func undo() {
        guard openChange == nil, !history.isLooking, mode == .rig && rigging.takeBackStart() || modeling.takeBackSelection() || travel({ $0.stepBack(from: $1) }) else { return }
        notice = Notice(text: "Undo", symbol: "arrow.uturn.backward")
    }

    func redo() {
        guard openChange == nil, !history.isLooking, mode == .rig && rigging.bringBackStart() || modeling.bringBackSelection() || travel({ $0.stepForward(from: $1) }) else { return }
        notice = Notice(text: "Redo", symbol: "arrow.uturn.forward")
    }

    /// Another device or app has changed the file, and the project came in anew.
    func projectWasReplaced() {
        (openChange, openName) = (nil, nil)
        endMoment()
        history.reset()
        changeCount += 1
        canvasController?.cancelStroke()
        modeling.knownObject = project.activeObjectID
        modeling.selectionSteps.removeAll()
        validate()
        modeling.arrive()
        refreshUndoState()
        notice = Notice(text: "Updated from another device", symbol: "arrow.trianglehead.2.clockwise")
    }

    /// Drops references to things that no longer exist.
    func validate() {
        isValidating = true
        defer { isValidating = false }
        isolation.validate()
        modeling.scope.follow()
        if let folder = heldFolder, project.folder(folder) == nil { heldFolder = nil }
        if project.layerIndex(activeLayerID) == nil {
            let before = activeLayerID.flatMap { layersBefore[$0] }
            activeLayerID = project.layerIndex(before) == nil ? project.topLayer?.id : before
        }
        if project.sheetIndex(activeSheetID) == nil { activeSheetID = project.sheets.first { $0.id == tileSheetID }?.id ?? project.sheets.first?.id }
        modeling.validate()
        pixels.validate()
        rigging.validate()
        animation.validate()
        references.validate()
        lights.validate()
        levels.validate()
    }

    /// Changes the mesh of the active layer.
    func changeMesh(_ name: StepName? = nil, _ body: (inout Mesh) -> Void) {
        guard let index = project.layerIndex(activeLayer?.id), project.layers[index].isEditable else { return }
        change(name) { body(&$0.layers[index].mesh) }
    }

    /// Goes to the eraser, or back from it to the tool used before.
    func switchEraser() {
        switch mode {
        case .model:
            let next = modeling.tool == .erase ? modelToolBeforeEraser : .erase
            modelToolBeforeEraser = modeling.tool
            modeling.tool = next
        case .pixel: pixels.switchEraser()
        case .level: levels.switchEraser()
        case .rig, .animate, .export: break
        }
    }

    /// What collisions look like, by layer.
    @ObservationIgnored var collisionPictures: [UUID: CollisionPicture] = [:]
    @ObservationIgnored var knownParts: [UUID: (revision: Revision, parts: [[Int]])] = [:]

    @ObservationIgnored private var modelToolBeforeEraser = ModelTool.tile

    // MARK: Canvas

    /// Whether the mode has a panel of its own at the trailing edge, as far as the current tool needs one.
    var hasModePanel: Bool {
        switch mode {
        case .model: modeling.showsTiles
        case .level, .pixel, .rig, .export: true
        case .animate: false
        }
    }

    var canvasController: (any CanvasController)? {
        switch mode {
        case .model: modeling
        case .level: levels
        case .rig: rigging
        case .animate: animation
        case .pixel: pixels.paintsOnModel ? pixels : nil
        case .export: export
        }
    }

    /// Whether a layer shows without what its modifiers do to its shape. Nobody could hit a point or a pixel that is somewhere else than it seems,
    /// and with some tiles hidden, nobody knows what the others would look like.
    private func isBare(_ layer: UUID) -> Bool {
        switch mode {
        case .model: !selectsWhole && modeling.tool != .stamp && layer == activeLayer?.id || !isolation.showsAll(ofLayer: layer)
        case .pixel: pixels.paintsOnModel || !isolation.showsAll(ofLayer: layer)
        case .rig: true
        case .level, .animate, .export: false
        }
    }

    /// Without a time of day, it is the one that people want to see.
    func sceneFrame(camera: OrbitCamera, colors: CanvasColors, size: CGSize, isPreview: Bool, isMap: Bool = false, night: Float? = nil) -> SceneFrame {
        let settings = CanvasSettings.shared, night = night ?? (isNight ? 1 : 0), past = history.look?.project
        var frame = SceneFrame(
            project: past?.finished() ?? isolation.visible(mode == .pixel ? pixels.shownProject : project).finished(keepingShapeOf: isBare), camera: camera,
            plane: mode == .model ? modeling.plane : WorkPlane(), isLit: !isMap && (settings.isLit || night > 0), night: night, colors: colors.at(night: night))
        frame.light.castsShadows = settings.showsShadows
        if isMap { levels.flatPictures.add(to: &frame.project) }
        frame.gridLength = gridLength
        frame.overlay.showsGrid = settings.showsGrid && !isPreview
        frame.showsVerticalGrid = settings.showsVerticalGrid
        // Whoever looks back only sees the model, without anything of what they are working with.
        if past == nil { decorate(&frame, size: size, isPreview: isPreview) }
        // Whatever is being placed has brought its own sheets by now.
        if movesTiles { frame.showPictures(at: CACurrentMediaTime()) }
        if movesLights { frame.levels = LightLevels(at: CACurrentMediaTime()) }
        if movesOrbitPoint, !isPreview { addOrbitPoint(to: &frame, size: size) }
        return frame
    }

    private func decorate(_ frame: inout SceneFrame, size: CGSize, isPreview: Bool) {
        if isPreview { pixels.decoratePreview(&frame, size: size) } else { canvasController?.decorate(&frame, size: size) }
        // Somebody who draws shapes on the map wants to see in the corner how high they are.
        if !isPreview || mode == .level { addCollisions(to: &frame) }
        if !isPreview {
            frame.lights += lights.shining
            lights.show(in: &frame, size: size)
            pictureCamera.show(in: &frame, size: size)
            references.show(in: &frame, size: size)
        }
        placing?.add(to: &frame)
    }

    func frameModel() {
        let bounds = project.sceneBounds ?? (SIMD3(-2, 0, -2), SIMD3(2, 1, 2))
        // A new project is there to be built in, so the cube that it begins with has a lot of room around it.
        camera.frame(bounds, space: project.firstCubeTile == nil ? 1.25 : 2.2)
    }

    /// Fits the camera to the selection, or to the whole model.
    func focus() {
        if mode == .pixel, !pixels.paintsOnModel { return pixels.showAll() }
        if mode == .level, levels.isMapInFront { return levels.frameMap() }
        if mode == .export, export.isFraming { return export.fitPicture() }
        withCameraAnimation { $0.frame((mode == .level ? levels.selectionBounds : modeling.selectionBounds) ?? visibleProject.sceneBounds ?? references.bounds ?? (SIMD3(-2, 0, -2), SIMD3(2, 1, 2))) }
    }

    /// Moves the camera to an object, or to a layer with everything attached to it, and circles that from then on. How close it is and where
    /// it looks from stays the same.
    func focus(on item: Project.OutlineRow.Item) {
        guard let part = project.part(item) else { return }
        if mode == .export, export.isFraming { return export.focus(on: part) }
        // Things that move are looked for where they are right now.
        let active = project.activeObjectID, pose = animation.currentPose, others = animation.otherPoses, isAnimating = mode == .animate
        let points = part.outerPoints(at: [{ object in
            guard isAnimating else { return { _ in .rest } }
            return object.id == active ? pose : others[object.id] ?? { _ in .rest }
        }])
        guard let first = points.first else { return }
        if mode == .level { levels.centerMap(on: (points.reduce(first, simd_min) + points.reduce(first, simd_max)) / 2) }
        withCameraAnimation { $0.target = (points.reduce(first, simd_min) + points.reduce(first, simd_max)) / 2 }
    }

    /// Lets the camera circle the middle of the world again. How close it is and where it looks from stays the same.
    func resetFocus() {
        if mode == .level { levels.centerMap(on: .zero) }
        withCameraAnimation { $0.target = .zero }
    }

    /// Moves the model into the free part of the canvas when panels reach its middle, or the map of a level. Rig does that on its own, because
    /// its gallery covers the canvas from below as well, and Export has a frame for its pictures.
    func moveAside() {
        guard canvasFrame.width > 0 else { return }
        let size = canvasFrame.size, beside = PanelLayout.aside(for: solidPanels, in: size)
        isTight = !PanelLayout.hasRoom(beside: panels, moved: panelInset)
        noteShift = isTight ? 0 : PanelLayout.noteShift(for: panels, aside: beside, in: size)
        longNote = PanelLayout.longNote(for: panels, in: size)
        // Export is the only mode without a palette.
        let room = mode == .export ? PanelLayout.aside(for: solidPanels, in: size, tools: 0) : beside
        let isMap = mode == .level && levels.isMapInFront, aside = mode == .pixel || isMap ? 0 : room
        // Nothing should move yet when a project has just been opened, unless something moves already.
        let isNew = opened.duration(to: .now) < .seconds(1)
        if mode == .level { levels.moveMap(aside: isMap ? room : 0, isAnimated: !isNew) }
        guard mode != .rig, mode != .export || !export.isFraming, settledCamera.offset != SIMD2(aside, 0) else { return }
        if cameraGoal == nil, isNew { camera.stand(aside: aside) } else { withCameraAnimation { $0.stand(aside: aside) } }
    }

    /// Shows the point that the camera circles, for as long as it is being moved.
    var movesOrbitPoint = false

    private func addOrbitPoint(to frame: inout SceneFrame, size: CGSize) {
        let point = frame.camera.target, unit = frame.camera.unitsPerPoint(at: point, in: size)
        let ring = (0..<32).map { step -> SIMD3<Float> in
            let angle = Float(step) / 32 * 2 * .pi
            return point + SIMD3(cos(angle), 0, sin(angle)) * 26 * unit
        }
        frame.overlay.outline(ring, frame.colors.accent, width: 2, onTop: true)
        frame.overlay.point(point, frame.colors.accent, size: 11, border: .white, borderWidth: 2, onTop: true)
    }

    @ObservationIgnored private var cameraTask: Task<Void, Never>?

    /// Where the camera is on its way to, while it moves.
    @ObservationIgnored private var cameraGoal: OrbitCamera?
    /// The camera after everything that is still moving it.
    var settledCamera: OrbitCamera { cameraGoal ?? camera }

    /// Eases the camera to a new place. A change that comes while it is still on its way adds to the one before.
    func withCameraAnimation(_ change: (inout OrbitCamera) -> Void) {
        let start = camera
        var end = settledCamera
        change(&end)
        cameraTask?.cancel()
        guard !UIAccessibility.isReduceMotionEnabled else { return (camera, cameraGoal) = (end, nil) }
        cameraGoal = end
        let turn = remainder(end.yaw - start.yaw, 2 * .pi)
        cameraTask = Task {
            let began = ContinuousClock.now
            while !Task.isCancelled {
                let t = min(Float((ContinuousClock.now - began) / .milliseconds(320)), 1)
                let eased = 1 - pow(1 - t, 3)
                var next = end
                next.yaw = start.yaw + turn * eased
                next.pitch = start.pitch + (end.pitch - start.pitch) * eased
                next.distance = start.distance + (end.distance - start.distance) * eased
                next.target = simd_mix(start.target, end.target, SIMD3(repeating: eased))
                next.coveredHeight = start.coveredHeight + (end.coveredHeight - start.coveredHeight) * eased
                next.coveredWidth = start.coveredWidth + (end.coveredWidth - start.coveredWidth) * eased
                next.offset = simd_mix(start.offset, end.offset, SIMD2(repeating: eased))
                next.wideness = start.wideness + (end.wideness - start.wideness) * eased
                camera = next
                if t >= 1 { return cameraGoal = nil }
                try? await Task.sleep(for: .milliseconds(8))
            }
        }
    }
}

/// Canvas preferences that apply to every project.
@Observable
final class CanvasSettings {
    static let shared = CanvasSettings()

    enum Appearance: String, CaseIterable, Identifiable {
        case automatic, light, dark

        var id: Self { self }

        var title: LocalizedStringResource {
            switch self {
            case .automatic: "Automatic"
            case .light: "Light"
            case .dark: "Dark"
            }
        }

        var scheme: ColorScheme? {
            switch self {
            case .automatic: nil
            case .light: .light
            case .dark: .dark
            }
        }
    }

    var appearance = Appearance(rawValue: CanvasSettings.stored("app.appearance", "")) ?? .automatic {
        didSet { store("app.appearance", appearance.rawValue) }
    }
    /// How far the camera turns for the same drag. 1 is normal.
    var turningSpeed = CanvasSettings.stored("canvas.turningSpeed", 1.0) { didSet { store("canvas.turningSpeed", turningSpeed) } }
    var isLit = CanvasSettings.stored("canvas.lit", true) { didSet { store("canvas.lit", isLit) } }
    var showsShadows = CanvasSettings.stored("canvas.shadows", true) { didSet { store("canvas.shadows", showsShadows) } }
    /// Shows the model at night, where everything that shines comes out.
    var isNight = CanvasSettings.stored("canvas.night", false) { didSet { store("canvas.night", isNight) } }
    var showsEdges = CanvasSettings.stored("canvas.edges", true) { didSet { store("canvas.edges", showsEdges) } }
    var showsGrid = CanvasSettings.stored("canvas.grid", true) { didSet { store("canvas.grid", showsGrid) } }
    /// Water flows and fire flickers. Whoever asks for less motion has to switch it on.
    var movesTiles: Bool {
        get { chosenTileMotion ?? !UIAccessibility.isReduceMotionEnabled }
        set { chosenTileMotion = newValue }
    }
    private var chosenTileMotion = UserDefaults.standard.object(forKey: "canvas.movingTiles") as? Bool { didSet { store("canvas.movingTiles", movesTiles) } }
    /// Grids that stand on the floor, in addition to the floor itself.
    /// In Rig and Animate. Without them nothing covers the model, and parts are chosen by a tap on the model itself.
    var showsBones = CanvasSettings.stored("canvas.bones", true) { didSet { store("canvas.bones", showsBones) } }
    /// Shapes that only matter in a game. Pictures never show them.
    var showsCollisions = CanvasSettings.stored("canvas.collisions", true) { didSet { store("canvas.collisions", showsCollisions) } }
    var showsVerticalGrid = CanvasSettings.stored("canvas.verticalGrid", false) { didSet { store("canvas.verticalGrid", showsVerticalGrid) } }
    var showsJoystick = CanvasSettings.stored("canvas.joystick", false) { didSet { store("canvas.joystick", showsJoystick) } }
    /// How fast it moves the camera. 1 is normal.
    var joystickSpeed = CanvasSettings.stored("canvas.joystickSpeed", 1.0) { didSet { store("canvas.joystickSpeed", joystickSpeed) } }
    /// One finger draws like the Pencil does, and two fingers turn the view.
    var drawsWithFinger = CanvasSettings.stored("canvas.fingerDraws", false) { didSet { store("canvas.fingerDraws", drawsWithFinger) } }
    /// Whether there is a mode for building levels.
    var showsLevels = CanvasSettings.stored("app.levels", false) { didSet { store("app.levels", showsLevels) } }
    /// Whether sprites can be turned into models part by part.
    var showsImportStudio = CanvasSettings.stored("app.importStudio", false) { didSet { store("app.importStudio", showsImportStudio) } }
    /// Snapping distance in sheet pixels. Zero turns snapping off.
    var snapPixels = CanvasSettings.stored("canvas.snap", 1) { didSet { store("canvas.snap", snapPixels) } }
    /// Building snaps by one whole tile of the active sheet, whatever its size is.
    var snapsToTile = CanvasSettings.stored("canvas.snapsToTile", true) { didSet { store("canvas.snapsToTile", snapsToTile) } }
    /// The step for turning by hand, in degrees.
    var turnDegrees = CanvasSettings.stored("canvas.turnDegrees", 15) { didSet { store("canvas.turnDegrees", turnDegrees) } }
    /// New tiles land on whole cells instead of snapping steps.
    var placesOnCells = CanvasSettings.stored("canvas.cells", true) { didSet { store("canvas.cells", placesOnCells) } }

    /// Whether a tile whose points are moved shows more or less of its picture, instead of stretching it.
    var clipsTexture = CanvasSettings.stored("modeling.clipsTexture", false) { didSet { store("modeling.clipsTexture", clipsTexture) } }
    /// Whether all sides keep their proportions when somebody types how large one of them is.
    var linksScale = CanvasSettings.stored("modeling.linksScale", false) { didSet { store("modeling.linksScale", linksScale) } }
    /// A duplicate is moved the way the object before it was moved.
    var repeatsMovement = CanvasSettings.stored("objects.repeatsMovement", true) { didSet { store("objects.repeatsMovement", repeatsMovement) } }
    /// Whether people are asked before a shape becomes ordinary tiles.
    var asksToConvert = CanvasSettings.stored("shapes.asksToConvert", true) { didSet { store("shapes.asksToConvert", asksToConvert) } }
    /// Panels that stay open next to the work.
    var showsLayers = CanvasSettings.stored("panel.layers", true) { didSet { store("panel.layers", showsLayers) } }
    var showsLibrary = CanvasSettings.stored("panel.library", false) { didSet { store("panel.library", showsLibrary) } }
    var showsHistory = CanvasSettings.stored("panel.history", false) { didSet { store("panel.history", showsHistory) } }
    /// The panel at the trailing edge is folded to a small swatch.
    var foldsPanels = CanvasSettings.stored("canvas.foldsPanels", false) { didSet { store("canvas.foldsPanels", foldsPanels) } }

    private static func stored<Value>(_ key: String, _ standard: Value) -> Value {
        UserDefaults.standard.object(forKey: key) as? Value ?? standard
    }

    private func store(_ key: String, _ value: Any) { UserDefaults.standard.set(value, forKey: key) }
}

extension Editor.Notice {
    /// Why nothing can be done with a layer.
    static func cannotChange(_ layer: ModelLayer?) -> Editor.Notice {
        layer?.isVisible == false ? Editor.Notice(text: "This layer is hidden", symbol: "eye.slash") : Editor.Notice(text: "This layer is locked", symbol: "lock")
    }

    /// Where the tiles of a level can be changed.
    static var belongsToLevel: Editor.Notice {
        Editor.Notice(text: CanvasSettings.shared.showsLevels ? "Switch to Level to edit this" : "Turn on Level Editor in Settings", symbol: "map")
    }
}
