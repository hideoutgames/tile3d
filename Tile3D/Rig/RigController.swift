import Observation
import SwiftUI
import simd

enum RigTool: String, CaseIterable, Identifiable, Codable {
    case select, add, paint, test

    var id: Self { self }

    var title: LocalizedStringResource {
        switch self {
        case .select: "Select"
        case .add: "Add Bones"
        case .paint: "Paint Weights"
        case .test: "Test"
        }
    }

    var symbol: String {
        switch self {
        case .select: "cursorarrow"
        case .add: "point.bottomleft.forward.to.point.topright.scurvepath"
        case .paint: "paintbrush"
        case .test: "hand.draw"
        }
    }
}

/// Rigging tools: building a skeleton and deciding how much each bone moves the model.
///
/// Bones, weights, testing and drawing each have a file of their own.
@Observable
final class RigController: CanvasController {
    unowned let editor: Editor

    var tool: RigTool {
        didSet { if tool != oldValue { toolChanged() } }
    }
    var selection: BoneSelection?
    /// The bone whose name is being edited.
    var renaming: Int?
    var dragLabel: String?
    /// Set by the view when the bar at the bottom reaches the corner of the compass.
    var bottomInset: CGFloat = 0

    /// What covers the canvas at its trailing edge, and along the bottom.
    @ObservationIgnored var panels: [CGRect] = [] { didSet { if canvasSize != .zero { fitScene() } } }
    @ObservationIgnored var galleryHeight: CGFloat = 0 { didSet { if canvasSize != .zero { fitScene() } } }
    /// Empty while another mode is open.
    @ObservationIgnored var canvasSize = CGSize.zero { didSet { if canvasSize != oldValue { fitScene() } } }

    /// The left and right side of the body change together.
    var editsBothSides = UserDefaults.standard.object(forKey: "rig.bothSides") as? Bool ?? true {
        didSet { UserDefaults.standard.set(editsBothSides, forKey: "rig.bothSides") }
    }
    /// Whether someone has moved a joint since the skeleton was made.
    var hasNudged = false

    // Painting
    var brushMode = WeightBrush.Mode.add
    var tileScope = TileScope.tiles
    /// Radius in points on screen.
    var brushSize = 32.0
    var brushStrength = 0.6
    /// Shows the brush in the middle of the view while its size changes.
    var isSizingBrush = false

    var isWeighting = false
    var hasTested = false

    /// Where the next bone begins.
    enum ChainStart: Equatable {
        case joint(Joint)
        case place(SIMD3<Float>)
    }

    enum Stroke {
        case none
        case place(before: ChainStart?, selected: BoneSelection?)
        case move(JointMove)
        case paint(StrokePath, WeightStroke)
        case test(TestGrab)
    }

    var stroke = Stroke.none
    var chainStart: ChainStart? { didSet { if chainStart != nil, takenStart != nil { takenStart = nil } } }
    /// A first joint that undo has taken back, and the place in the history where that was.
    private var takenStart: (place: SIMD3<Float>, position: Int)?
    /// Earlier starts of the same chain, so that undo steps back along it.
    @ObservationIgnored var trail: [ChainStart] = []
    /// Where the joint under a finger, Pencil or pointer would go.
    var ghost: SIMD3<Float>?
    var ring: BrushRing?
    var testPose: [Int: Pose] = [:]
    @ObservationIgnored var springTask: Task<Void, Never>?
    @ObservationIgnored var weightRun = 0
    /// The bones that the weights of each object were worked out for.
    @ObservationIgnored var solvedFor: [UUID: SolvedWeights] = [:]
    @ObservationIgnored var knownBones: Set<Int> = []
    /// The object that everything here is about.
    @ObservationIgnored private var object: UUID
    @ObservationIgnored var cachedPieces: [UUID: (revision: Revision, pieces: [[Int]])] = [:]
    /// The object that waits for bones, see `drawOutline`.
    @ObservationIgnored var outlined: ObjectShape?
    @ObservationIgnored var cachedColors: [UUID: (key: [AnyHashable], mesh: Mesh)] = [:]

    init(editor: Editor) {
        self.editor = editor
        object = editor.project.activeObjectID
        tool = editor.project.hasRig ? .select : .add
        knownBones = Set(editor.project.skeleton.bones.map(\.id))
    }

    // MARK: State

    var skeleton: Skeleton { editor.project.skeleton }
    /// Joints sit between tiles, so they always snap by pixels.
    var snapStep: Float { Float(CanvasSettings.shared.snapPixels) / Float(editor.project.pixelsPerUnit) }

    var selectedBone: Bone? { skeleton.bone(selection?.bone) }
    /// Whether a first joint is waiting for the other end of its bone.
    var isStartingBone: Bool { if case .place = chainStart { true } else { false } }
    var isInChain: Bool { chainStart != nil }

    // The first joint of a bone is no part of the model before the second one is there, so the history knows nothing about it.

    /// Takes a waiting first joint away. Returns whether there was one.
    func takeBackStart() -> Bool {
        guard case .place(let place) = chainStart else { return false }
        cancelStroke()
        (chainStart, trail, ghost) = (nil, [], nil)
        takenStart = (place, editor.document.history.position)
        return true
    }

    var canBringBackStart: Bool { takenStart?.position == editor.document.history.position }

    func bringBackStart() -> Bool {
        guard canBringBackStart, let takenStart else { return false }
        chainStart = .place(takenStart.place)
        return true
    }

    /// Something new was done instead.
    func forgetStart() { if takenStart != nil { takenStart = nil } }

    private func toolChanged() {
        cancelStroke()
        forgetStart()
        stopTest()
        ghost = nil
        ring = nil
        selection?.part = .whole
        chainStart = nil
        trail = []
        // Nobody can add to something that cannot be seen.
        if tool == .add { CanvasSettings.shared.showsBones = true }
        if tool == .add, let selection { chainStart = .joint(Joint(bone: selection.bone, end: .tail)) }
        if tool == .paint, selection == nil { selectFirst() }
    }

    /// Called when Rig mode opens. Tiles may have been added in the meantime.
    func prepare() { updateWeights(onlyMissing: true) }

    func finish() {
        cancelStroke()
        stopTest()
        if isStartingBone { chainStart = nil }
        forgetStart()
        ghost = nil
        ring = nil
        canvasSize = .zero
    }

    // MARK: Room for the model

    /// Moves the model into the free part of the canvas when panels reach its middle, and above a gallery that would cover its feet.
    private func fitScene() {
        let size = canvasSize, offset = SIMD2(PanelLayout.aside(for: panels, in: size), 0)
        let covered = size.height > 0 ? min(Float(galleryHeight / size.height), 0.5) : 0
        guard editor.settledCamera.offset != offset || editor.settledCamera.coveredHeight != covered else { return }
        editor.withCameraAnimation { ($0.offset, $0.coveredWidth, $0.coveredHeight) = (offset, abs(offset.x), covered) }
    }

    private func continueWithActiveObject() {
        object = editor.project.activeObjectID
        stopTest()
        (selection, renaming, ghost, ring) = (nil, nil, nil, nil)
        (chainStart, trail) = (nil, [])
        forgetStart()
        knownBones = Set(skeleton.bones.map(\.id))
        if skeleton.isEmpty { tool = .add } else if tool == .add { tool = .select }
        if editor.mode == .rig { prepare() }
    }

    func validate() {
        if editor.project.activeObjectID != object { continueWithActiveObject() }
        let ids = Set(skeleton.bones.map(\.id))
        let added = ids.subtracting(knownBones).max()
        knownBones = ids
        if let bone = selection?.bone, !ids.contains(bone) { selection = nil }
        if !ids.isSuperset(of: testPose.keys) { stopTest() }
        if let renaming, !ids.contains(renaming) { self.renaming = nil }
        if ids.isEmpty, tool != .add { tool = .add }
        if tool == .paint, selection == nil { selectFirst() }
        // Weights that were worked out after a change are not part of the history, so they do not come back with undo.
        if let solved = solvedFor[editor.project.activeObjectID], !solved.fit(skeleton) { updateWeights() }
        guard tool == .add else { return }
        // Nobody has started another bone by going back and forth.
        let taken = takenStart
        defer { takenStart = taken }
        if let added {
            if let chainStart { trail.append(chainStart) }
            continueChain(from: added)
        } else if case .joint(let joint) = chainStart, !ids.contains(joint.bone) {
            chainStart = nil
            while chainStart == nil, let previous = trail.popLast() {
                if case .joint(let joint) = previous {
                    guard ids.contains(joint.bone) else { continue }
                    selection = BoneSelection(bone: joint.bone)
                }
                chainStart = previous
            }
        }
    }

    func select(_ id: Int) {
        selection = BoneSelection(bone: id)
        guard tool == .add else { return }
        trail = []
        chainStart = .joint(Joint(bone: id, end: .tail))
    }

    private func selectFirst() { selection = skeleton.tree.first.map { BoneSelection(bone: $0.bone.id) } }

    // MARK: Touches

    func pieces(of layer: ModelLayer) -> [[Int]] {
        if let cached = cachedPieces[layer.id], cached.revision == layer.mesh.revision { return cached.pieces }
        let pieces = layer.mesh.pieces
        cachedPieces[layer.id] = (layer.mesh.revision, pieces)
        return pieces
    }

    /// The bone under a finger. Nobody can mean one that is hidden.
    func pick(_ touch: CanvasTouch) -> BoneSelection? {
        CanvasSettings.shared.showsBones ? skeleton.pick(at: touch.location, camera: touch.camera, size: touch.size) : nil
    }

    func volume(_ touch: CanvasTouch) -> VolumeHit? { VolumeHit(touch.ray, layers: editor.project.layers, pieces: pieces) }

    /// Bones for a folder are for everything in it. Before the first one is there, a finger that comes to something else means that instead.
    func takeFolder(_ touch: CanvasTouch? = nil) {
        guard skeleton.isEmpty, let folder = editor.heldFolder else { return }
        if let other = touch.flatMap({ editor.object(inFrontOfActive: $0.ray) }), !editor.project.objects(inFolder: folder).contains(other) { return }
        editor.bindHeldFolder(.addBone)
    }

    func tap(_ touch: CanvasTouch) {
        ghost = nil
        if tool == .add { takeFolder(touch) }
        if let other = otherObject(touch) { return editor.continueWith(other) }
        switch tool {
        // Without bones to tap on, the tile under the finger tells which bone is meant.
        case .select: selection = pick(touch) ?? (CanvasSettings.shared.showsBones ? nil : bones(under: touch).first.map { BoneSelection(bone: $0.id) })
        case .add: placeJoint(touch)
        // Bones run through the middle of what they move, so picking one here would get in the way of painting.
        case .paint: paintOnce(touch)
        case .test: selection = testGrab(touch).map { BoneSelection(bone: $0.bone) }
        }
    }

    /// Another object under a finger, unless there is something of this one that the finger can mean.
    private func otherObject(_ touch: CanvasTouch) -> UUID? {
        let isTaken = switch tool {
        case .select: pick(touch) != nil
        case .add: isInChain || skeleton.pickJoint(at: touch.location, camera: touch.camera, size: touch.size) != nil
        case .paint: false
        case .test: testGrab(touch) != nil
        }
        return isTaken ? nil : editor.object(inFrontOfActive: touch.ray)
    }

    func canGrab(_ touch: CanvasTouch) -> Bool {
        switch tool {
        case .select: canMoveJoint(touch)
        case .add: skeleton.pickJoint(at: touch.location, camera: touch.camera, size: touch.size) != nil
        case .paint: selection != nil && volume(touch) != nil
        case .test: testGrab(touch) != nil
        }
    }

    func beginStroke(_ touch: CanvasTouch) {
        ghost = nil
        if tool == .add { takeFolder(touch) }
        switch tool {
        case .select: beginMove(touch)
        case .add: beginPlacing(touch)
        case .paint: beginPainting()
        case .test: beginTest(touch)
        }
    }

    func moveStroke(_ touch: CanvasTouch) {
        switch stroke {
        case .none: break
        case .place: ghost = place(for: touch)
        case .move(let move): continueMove(move, touch)
        case .paint(let path, let weights): continuePainting(path, weights, touch)
        case .test(let grab): continueTest(grab, touch)
        }
    }

    func endStroke() {
        let ended = stroke
        stroke = .none
        dragLabel = nil
        switch ended {
        case .none: break
        case .place:
            if let ghost { addJoint(at: ghost) }
            ghost = nil
        case .move(let move): endMove(move)
        case .paint(_, let weights):
            if weights.hasChanged { editor.endChange() } else { editor.cancelChange() }
            ring = nil
        case .test:
            if !testPose.isEmpty { hasTested = true }
            releaseTest()
        }
    }

    func cancelStroke() {
        let cancelled = stroke
        stroke = .none
        dragLabel = nil
        switch cancelled {
        case .none: break
        case .place(let before, let selected):
            (chainStart, selection, ghost) = (before, selected, nil)
        case .move, .paint:
            editor.cancelChange()
            ring = nil
        case .test: releaseTest()
        }
    }

    func hover(_ touch: CanvasTouch?) {
        guard case .none = stroke else { return }
        ghost = nil
        ring = nil
        guard let touch else { return }
        switch tool {
        case .add:
            if skeleton.pickJoint(at: touch.location, camera: touch.camera, size: touch.size) == nil { ghost = place(for: touch) }
        case .paint: showRing(touch)
        case .select, .test: break
        }
    }

    // MARK: Menu

    func menu(_ touch: CanvasTouch) -> UIMenu? {
        if tool == .paint {
            // Holding a place lists the bones that move it.
            let bones = bones(under: touch)
            guard !bones.isEmpty else { return nil }
            return UIMenu(children: bones.map { bone in
                UIAction(title: bone.name, state: bone.id == selection?.bone ? .on : .off) { [weak self] _ in self?.select(bone.id) }
            })
        }
        guard let id = pick(touch)?.bone else { return nil }
        select(id)
        return menu(for: id)
    }

    /// Everything that can be done with a bone, on the canvas and in the list.
    func menu(for id: Int) -> UIMenu {
        let parent = skeleton.bone(id)?.parent
        let parents = [UIAction(title: String(localized: "None"), state: parent == nil ? .on : .off) { [weak self] _ in self?.setParent(of: id, to: nil) }]
            + possibleParents(of: id).map { bone in
                UIAction(title: bone.name, state: bone.id == parent ? .on : .off) { [weak self] _ in self?.setParent(of: id, to: bone.id) }
            }
        var actions: [UIMenuElement] = [
            UIAction(title: String(localized: "Rename"), image: UIImage(systemName: "pencil")) { [weak self] _ in self?.renaming = id },
            UIAction(title: String(localized: "Add Child"), image: UIImage(systemName: "plus")) { [weak self] _ in self?.addChild(to: id) },
            UIMenu(title: String(localized: "Parent"), image: UIImage(systemName: "arrow.turn.left.up"), children: parents)
        ]
        if canMirror(id) {
            let image = UIImage(systemName: "arrow.left.and.right.righttriangle.left.righttriangle.right")
            actions.append(UIAction(title: String(localized: "Mirror"), image: image) { [weak self] _ in self?.mirror(id) })
        }
        actions.append(UIAction(title: String(localized: "Delete"), image: UIImage(systemName: "trash"), attributes: .destructive) { [weak self] _ in self?.delete(id) })
        return UIMenu(children: actions)
    }
}
