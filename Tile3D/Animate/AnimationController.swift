import Observation
import SwiftUI
import simd

enum PoseTool: String, CaseIterable, Identifiable, Codable {
    case rotate, move, scale
    /// Moves the point that a layer turns around.
    case pivot

    var id: Self { self }

    var title: LocalizedStringResource {
        switch self {
        case .rotate: "Rotate"
        case .move: "Move"
        case .scale: "Scale"
        case .pivot: "Pivot"
        }
    }

    var symbol: String {
        switch self {
        case .rotate: "rotate.3d"
        case .move: "move.3d"
        case .scale: "scale.3d"
        case .pivot: "scope"
        }
    }

    var gizmoMode: Gizmo.Mode {
        switch self {
        case .rotate: .rotate
        case .move, .pivot: .move
        case .scale: .scale
        }
    }
}

/// Posing and playback of animation clips.
///
/// Playback, poses, keys, touches and drawing each have a file of their own.
@Observable
final class AnimationController: CanvasController {
    unowned let editor: Editor

    var tool = PoseTool.rotate
    /// The bone or layer that is being posed.
    var selection: TrackTarget?
    var selectedKeys: Set<KeyID> = []
    /// The playhead, in frames.
    var time = 0.0
    /// Seconds since the scene began to play. Other objects find the place in their own clips with it.
    var sceneTime = 0.0
    /// When objects began with their clips, for those whose speed has changed on the way.
    @ObservationIgnored var starts: [UUID: Double] = [:]
    var isPlaying = false
    var dragLabel: String?
    var isExpanded = false { didSet { fitScene() } }
    /// Whether the controls of the timeline take up two rows, because the window is small.
    var stacksControls = false { didSet { if stacksControls != oldValue { fitScene() } } }
    /// What the window leaves above the timeline, which is where the gallery opens.
    var freeArea = CGSize(width: 1000, height: 1000)

    /// Writes a key whenever a pose changes.
    var isAutoKeyOn = stored("autoKey", true) { didSet { Self.store("autoKey", isAutoKeyOn) } }
    /// Plays one image per frame of the clip instead of moving smoothly.
    var isStepped = stored("stepped", false) { didSet { Self.store("stepped", isStepped) } }
    /// Shows faintly where the model was at the key before and will be at the next one.
    var showsGhosts = stored("ghosts", false) { didSet { Self.store("ghosts", showsGhosts) } }
    /// Shows the way that the selected part takes through the clip.
    var showsPath = stored("path", true) { didSet { Self.store("path", showsPath) } }
    /// Whether keys spread out with the clip when it gets longer.
    var keysFollowLength = stored("keysFollow", true) { didSet { Self.store("keysFollow", keysFollowLength) } }

    /// The clip that each object shows. Objects that are not listed show their first one.
    private var clipIDs: [UUID: UUID] = [:]
    /// Poses without a key, made while automatic keys are off.
    var loose: [TrackTarget: Pose] = [:]
    var copiedPose: CopiedPose?
    /// Limbs of each object whose ends stay where they are while the body moves, by the last bone of each. Objects are
    /// not listed until someone decides, which means the feet.
    var chosenPins: [UUID: Set<Int>] = [:]
    /// The last key that was made, so that the timeline can point it out.
    var newestKeys: (frame: Int, count: Int) = (0, 0)

    var stroke = Stroke.none
    @ObservationIgnored var looseBeforeStroke: [TrackTarget: Pose] = [:]
    @ObservationIgnored var canvasHeight: CGFloat = 0
    @ObservationIgnored var keyDrag: TimelineState?
    /// How long something is while one of its ends is dragged.
    var stretch: StretchLabel?
    @ObservationIgnored var speedBefore = 1.0
    @ObservationIgnored let clock = PlaybackClock()
    @ObservationIgnored var cachedBounds: [Int: (key: [Revision], box: ModelShape.Box?)] = [:]
    /// The bones that layers follow, for as long as their tiles stay the same.
    @ObservationIgnored var knownCarriers: [UUID: (revision: Revision, carrier: (bone: Int, isAlone: Bool)?)] = [:]
    @ObservationIgnored let ghosts = GhostMeshes()
    /// The object that everything here is about.
    @ObservationIgnored private var object: UUID

    init(editor: Editor) {
        self.editor = editor
        object = editor.project.activeObjectID
    }

    private static func stored(_ key: String, _ standard: Bool) -> Bool { UserDefaults.standard.object(forKey: "animate.\(key)") as? Bool ?? standard }
    private static func store(_ key: String, _ value: Bool) { UserDefaults.standard.set(value, forKey: "animate.\(key)") }

    // MARK: Clips

    var clips: [Clip] { editor.project.clips }

    /// Everything that can be animated. The object in hand is always there, even when it is still empty.
    var objects: [SceneObject] { editor.project.objects.filter { !$0.isEmpty || $0.id == editor.project.activeObjectID } }
    /// The same, but those that move already come first. In a scene with many things, these are the ones that people look for.
    var objectGroups: [[SceneObject]] { [objects.filter { !$0.clips.isEmpty }, objects.filter(\.clips.isEmpty)].filter { !$0.isEmpty } }

    /// What the timeline is about.
    var title: String { editor.folderToBind.flatMap { editor.project.folder($0)?.name } ?? editor.project.activeObject.name }

    var clipID: UUID? {
        get { clipIDs[editor.project.activeObjectID] }
        set { clipIDs[editor.project.activeObjectID] = newValue }
    }

    var clip: Clip? { clip(of: editor.project.activeObject) }

    /// The clip that an object showed last.
    func clip(of object: SceneObject) -> Clip? { object.clips.first { $0.id == clipIDs[object.id] } ?? object.clips.first }

    /// What the timeline shows. Before the first pose this is the clip that will be made.
    var shownClip: Clip { clip ?? Clip(name: freeName(String(localized: "Animation"), isNumbered: true)) }

    /// A clip name that is not taken yet.
    private func freeName(_ base: String, isNumbered: Bool = false) -> String {
        let used = Set(clips.map(\.name))
        if !isNumbered, !used.contains(base) { return base }
        var number = isNumbered ? clips.count + 1 : 2
        while used.contains("\(base) \(number)") { number += 1 }
        return "\(base) \(number)"
    }

    /// Lets an object show another clip from now on.
    func show(_ id: UUID, of object: UUID) {
        if object == editor.project.activeObjectID { showClip(id) } else { clipIDs[object] = id }
    }

    /// Changes the current clip, and makes one if there is none.
    func changeClip(_ name: StepName = .animation, _ body: (inout Clip) -> Void) {
        let current = shownClip
        editor.change(name) { project in
            if project.clipIndex(current.id) == nil { project.clips.append(current) }
            body(&project.clips[project.clipIndex(current.id)!])
        }
        clipID = current.id
    }

    /// While something plays, another clip plays from its beginning, and everything else in the scene goes on.
    func showClip(_ id: UUID) {
        let isAnother = id != clip?.id, playsOn = isPlaying && isAnother
        clipID = id
        guard isAnother else { return }
        pause()
        selectedKeys = []
        loose = [:]
        time = playsOn ? 0 : min(time, Double(shownClip.frameCount))
        guard playsOn else { return }
        keepRound()
        play()
    }

    private func add(_ clip: Clip) {
        let index = editor.project.clipIndex(self.clip?.id).map { $0 + 1 } ?? clips.count
        editor.change(StepName("Add Animation", "play.rectangle")) { $0.clips.insert(clip, at: index) }
        showClip(clip.id)
        setTime(0)
    }

    func addClip() {
        takeFolder()
        add(Clip(name: freeName(String(localized: "Animation"), isNumbered: true)))
    }

    /// Adds ready made motion as a clip like any other, and plays it. The gallery knows the clip already.
    func add(_ motion: Motion, ready: Clip? = nil) {
        // What the gallery knows is for the layer in hand alone.
        let ready = takeFolder() ? nil : ready, project = editor.project
        guard var clip = ready ?? motion.clip(named: "", skeleton: project.skeleton, meshes: project.activeObject.pictureLayers.map(\.mesh)) else { return }
        (clip.id, clip.name) = (UUID(), freeName(String(localized: motion.title)))
        select(nil)
        add(clip)
        play()
    }

    func duplicateClip() {
        guard var copy = clip else { return }
        copy.id = UUID()
        copy.name = freeName(copy.name)
        add(copy)
    }

    func reverseClip() { changeClip(StepName("Reverse", "arrow.uturn.backward")) { $0 = $0.reversed } }

    /// Swaps what the left and right side do.
    func mirrorClip() {
        let project = editor.project
        changeClip(.mirror) { $0 = project.mirrored($0) }
    }

    var canMirrorClip: Bool { clip?.tracks.contains { editor.project.counterpart(of: $0.target) != nil } ?? false }

    func deleteClip() {
        guard let id = clip?.id, let index = editor.project.clipIndex(id) else { return }
        pause()
        editor.change(StepName("Delete Animation", "trash")) { $0.clips.remove(at: index) }
        clipID = clips.isEmpty ? nil : clips[min(index, clips.count - 1)].id
        validate()
    }

    func renameClip(_ name: String) { changeClip(.rename) { $0.name = name } }
    func setFrameRate(_ framesPerSecond: Int) { changeClip(.speed) { $0.framesPerSecond = framesPerSecond } }

    // MARK: Selection

    var bottomInset: CGFloat { TimelinePanel.height(isExpanded: isExpanded, isStacked: stacksControls) + 12 }

    /// Keeps the model in the free part of the canvas above the timeline.
    func fitScene() {
        let covered = canvasHeight > 0 ? min(Float(bottomInset / canvasHeight), 0.6) : 0
        if editor.camera.coveredHeight != covered { editor.withCameraAnimation { $0.coveredHeight = covered } }
    }

    func select(_ target: TrackTarget?) {
        selection = target
        if case .layer(let id) = target { editor.activeLayerID = id } else if tool == .pivot { tool = .rotate }
    }

    var tools: [PoseTool] {
        if case .layer = selection { return PoseTool.allCases }
        return [.rotate, .move, .scale]
    }

    var hasModel: Bool { !editor.project.isEmpty }

    /// A short hint for the first steps.
    var hint: LocalizedStringResource? {
        guard clips.isEmpty, selection == nil else { return nil }
        guard hasModel else { return "Build a model to animate it" }
        return editor.project.hasRig ? "Pull a hand, a foot or the body to pose it" : "Tap a part to pose it"
    }

    /// Called when Animate mode opens. Tiles may have been added in the meantime.
    func prepare() { editor.rigging.updateWeights(onlyMissing: true) }

    func finish() {
        pause()
        cancelStroke()
        cancelKeyDrag()
        loose = [:]
        canvasHeight = 0
        fitScene()
    }

    /// Goes on with another object, right in the pose that it has now.
    private func continueWithActiveObject() {
        object = editor.project.activeObjectID
        (selectedKeys, loose) = ([], [:])
        select(nil)
        time = shownClip.frame(after: sceneTime - starts[object, default: 0])
        if !isPlaying { time.round() }
        if editor.mode == .animate { prepare() }
    }

    func validate() {
        let project = editor.project
        if project.activeObjectID != object { continueWithActiveObject() }
        if project.clipIndex(clipID) == nil { clipID = nil }
        let clip = shownClip
        selectedKeys = selectedKeys.filter { clip.key($0) != nil }
        if time > Double(clip.frameCount) { time = Double(clip.frameCount) }
        let parts = Set(project.animatedParts.map(\.target))
        loose = loose.filter { parts.contains($0.key) }
        if let selection, !parts.contains(selection) { select(nil) }
        if !canPlay { pause() }
    }
}
