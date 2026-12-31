import Observation
import SwiftUI
import simd

/// Modeling tools: drawing tiles and shapes, and editing what they make.
///
/// This file holds the state and hands touches to the right tool. Each group of tools has a file of its own.
@Observable
final class ModelingController: CanvasController {
    unowned let editor: Editor
    var settings: CanvasSettings { .shared }

    /// Every project opens with this one in hand, so that the first tap never changes anything.
    var tool = ModelTool.select {
        didSet {
            guard tool != oldValue else { return }
            if tool.isShape { shape = tool }
            preview = nil
            (placedShape, restingShape) = (nil, nil)
            if tool != .select {
                extrudes = false
                scope.end()
                clearSelection()
                // Only sheets have tiles to build with.
                editor.leaveTexture()
            } else if oldValue == .cut(.point) {
                selectAddedPoints()
                // Nobody has selected these by hand, so undo goes right on with the points themselves.
                if !selection.isEmpty { isNewState = true }
            }
            addedPoints = nil
        }
    }
    /// The shape that was used last, which is what the palette goes back to.
    private(set) var shape = ModelTool.solid(.box)
    /// The tools that were used last, newest first. The palette shows the first one of each group.
    var latestTools: [ModelTool] = []
    var showsShapes = false
    var brush = TileBrush()
    /// Whether a drag on the sheet moves single corners of the selected tiles.
    var movesCorners = false

    // Selecting and shaping
    /// Every project opens with whole objects, and with none of them selected.
    var elementKind = ElementKind.object {
        didSet {
            guard elementKind != oldValue else { return }
            movesOrigin = false
            // Even with nothing selected, there is something else to see now.
            selectionVersion &+= 1
            // Whoever goes on with the points of a part wants those of this part.
            let part = oldValue == .object && !editsCollision ? selection.faces : []
            if elementKind == .object { scope.end() }
            convertSelection(from: oldValue)
            if !part.isEmpty, let layer = editor.activeLayer, layer.isEditable { scope.hold(part, of: layer) }
        }
    }
    /// The part of the layer in hand that points, edges and tiles are taken from, when it is not the whole layer. Everything else can still be seen.
    @ObservationIgnored private(set) var scope: Isolation!
    var selection = ModelSelection() {
        didSet {
            selectionVersion &+= 1
            if lastTransformation != nil { lastTransformation = nil }
            if lastMerge != nil { lastMerge = nil }
            // Otherwise the numbers would come back with the next selection, without anybody asking.
            if showsNumbers, selection.isEmpty { showsNumbers = false }
            if extrudes, selection.isEmpty || selection.isWhole { extrudes = false }
            if showsModifiers, modifiedLayers.isEmpty { showsModifiers = false }
            if paintsWhole, selection.isEmpty { paintsWhole = false }
            if !editor.freshCopies.isEmpty, selection.objects.union(selection.layers) != editor.freshCopies { editor.freshCopies = [] }
            // Whoever selects a part of a layer goes on with that and not with a folder, and nothing can be selected in an empty one.
            if editor.heldFolder != nil, !selection.isEmpty, !selection.isWhole || editor.emptyFolderInHand != nil { editor.heldFolder = nil }
            // What is selected in the middle of a drag is of no use later.
            if !isDrawing { remember() }
            noteSelection()
        }
    }
    /// What undo and redo go back to while the model stays the same.
    @ObservationIgnored var selectionSteps = SelectionSteps()
    /// What was selected when somebody last looked, see `settleSelection`.
    @ObservationIgnored var lastSelectionStep: SelectionSteps.Step?
    @ObservationIgnored var isNotingSelection = false
    @ObservationIgnored var isNewState = false
    /// The second tap on something takes more of it, and is one step with the first.
    @ObservationIgnored var joinsSelections = false
    var hasEarlierSelection = false
    var hasLaterSelection = false
    /// Whether fingers reach what is hidden behind the model. Points and edges shine through then, and boxes take them as well. For tiles, only a box
    /// can do that, and it has a switch of its own, because a box around a face would take the back of the model along.
    var selectsThrough: Bool {
        get { takesLines ? reachesHiddenLines : reachesHiddenTiles }
        set { if takesLines { reachesHiddenLines = newValue } else { reachesHiddenTiles = newValue } }
    }
    private var takesLines: Bool { elementKind == .point || elementKind == .edge }
    var reachesHiddenTiles = false
    var reachesHiddenLines = true { didSet { selectionVersion &+= 1 } }
    /// Which handles a selection gets. Whoever chooses some is done with extruding.
    var handleMode = TransformGizmo.Mode.all { didSet { if extrudes { extrudes = false } } }
    /// Whether the handles are arrows that build something new, one for every way that it can go.
    var extrudes = false
    /// How the last copy of some tiles was moved, so that the next one can go on the same way.
    var repeatableMove: simd_float4x4?
    /// What a handle did last. Its numbers can be typed until something else changes.
    var lastTransformation: Transformation?
    /// The same for joining what overlaps.
    var lastMerge: OverlapMerge?
    /// The panel with the numbers of the selection is open.
    var showsNumbers = false
    var showsModifiers = false
    /// Whether the tiles are open for whole layers and parts, so that all of their tiles can get another picture or color at once.
    var paintsWhole = false
    /// What somebody types there, see `numbers`.
    var typedNumbers: TypedNumbers?
    /// The next tap starts a new selection, because something was done with this one.
    @ObservationIgnored var isSelectionUsed = false
    /// Whether the box that is being drawn takes parts of a layer, and not whole objects.
    @ObservationIgnored var boxTakesParts = false
    @ObservationIgnored var selectionVersion = 0
    @ObservationIgnored var knownSelections = History<ModelSelection>()
    @ObservationIgnored var lastTap: (element: AnyHashable, time: Date)?
    /// Points that the tool for that has added since it was taken in hand.
    @ObservationIgnored var addedPoints: (revision: Revision, points: Set<Int>)?

    // Whole objects
    /// How far the selected objects have been dragged. They only really move when the finger lifts.
    var objectMove: simd_float4x4?
    /// The handles move the origin of the selected objects instead of the objects.
    var movesOrigin = false
    /// Where the origin is while it is being dragged.
    var movedOrigin: SIMD3<Float>?
    @ObservationIgnored var objectSpots: [UUID: [CGPoint]] = [:]
    @ObservationIgnored var knownObject: UUID?
    /// The layers that the selected copies were made from.
    @ObservationIgnored var copiedLayers: Set<UUID> = []

    // Drawing
    let drawingPlane = DrawingPlane()
    var plane: WorkPlane { drawingPlane.plane }
    var solidOptions: [SolidKind: SolidOptions] = [:]
    /// The shape in a collision that was placed last and can still be adjusted. Everywhere else, it is a layer, see `draft`.
    var placedShape: SolidDraft?
    @ObservationIgnored var knownShapes = History<SolidDraft>()
    /// The layer whose footprint was drawn for the one place where it is.
    @ObservationIgnored var drawnShape: UUID?
    /// A layer that nobody has chosen, because another one was deleted. It shows no handles.
    var restingShape: UUID?
    /// Tiles that were drawn with, latest first.
    var recentTiles: [RecentTile] = []

    // Painting with objects
    /// What the object brush paints with. In a level everything stands in cells, so that has settings of its own.
    var stamp: ObjectStamp {
        get { editor.mode == .level ? levelStamp : freeStamp }
        set {
            if newValue.turn != stamp.turn || newValue.variation != stamp.variation { plannedStamp = nil }
            if editor.mode == .level { levelStamp = newValue } else { freeStamp = newValue }
        }
    }
    var freeStamp = ObjectStamp()
    var levelStamp = ObjectStamp(turn: .none, variation: 0)
    var isErasingStamps = false
    var showsStampSources = false
    /// The next copy, chosen in advance.
    @ObservationIgnored var plannedStamp: StampPlan?
    /// Copies that were painted since the project was opened.
    @ObservationIgnored var stampedCopies: Set<UUID> = []
    @ObservationIgnored var stampFiles: [String: Project] = [:]

    // Shading
    var shadeStrength: Float = 0.5
    var shadeColor = RGBA(r: 255, g: 176, b: 92, a: 255)

    /// How far the current drag has moved things, or how large it made them.
    var dragLabel: String?
    /// Set by the view when the bottom bar reaches the corner of the compass.
    var bottomInset: CGFloat = 0
    /// How tall the bar at the bottom is. Small windows give it several rows.
    var barHeight: CGFloat = 50

    enum Stroke {
        case none
        case tiles(TileStroke)
        case blocks(BlockStroke)
        case footprint(Footing, MeshBuilder)
        case resize(SolidHandle, start: SIMD3<Float>, ray: Ray, draft: SolidDraft, MeshBuilder)
        /// Faces that were painted or erased so far, by layer.
        case faces([UUID: Set<Int>])
        case cut
        case shade(ShadeStroke)
        case light(LightingStroke)
        case marquee(from: CGPoint, to: CGPoint, kept: ModelSelection, map: ScreenMap?)
        case transform(Transformation, from: Ray)
        case origin(OriginStroke)
        case stamp(StampStroke)
        case eraseStamps
        /// The mirror itself is being moved.
        case mirror
    }

    var stroke = Stroke.none
    var preview: Preview?
    @ObservationIgnored var cache = ModelingCache()
    /// The size of the canvas in the last frame.
    @ObservationIgnored var canvasSize = CGSize(width: 1, height: 1)

    enum Preview {
        case tiles(Mesh)
        case face(UUID, Int)
        /// The next copy of an object, with sheets that may not be a part of the project yet.
        case stamp(Mesh, [Sheet])
        /// Where a cut would begin, and what it looks like on every side of the mirror.
        case cut(UUID, Mesh.CutStart, [Mesh.Cut])
        /// A point, with everything that would come with it: the same point on every side of the mirror, and new edges.
        case point(UUID, Mesh.NewPoint, [SIMD3<Float>], [(SIMD3<Float>, SIMD3<Float>)])
    }

    init(editor: Editor) {
        self.editor = editor
        scope = Isolation(editor: editor)
        knownObject = editor.project.activeObjectID
    }

    /// Whether a finger or the Pencil is changing something right now.
    var isDrawing: Bool {
        if case .none = stroke { return false }
        return true
    }

    /// Whether the tiles of levels count as something that a finger can find.
    var reachesLevels: Bool { editor.mode != .model || selectsObjects || tool.places || tool == .stamp }

    // MARK: Measures

    var tileLength: Float { editor.activeSheet.map(editor.project.tileLength) ?? 1 }
    /// The grid that new things land on, in tiles.
    var grid: BuildGrid { BuildGrid(size: editor.gridLength / tileLength) }
    /// Snapping distance in space, or 0 when snapping is off. Everything that snaps while building asks here.
    var snapStep: Float { settings.snapPixels > 0 && settings.snapsToTile ? editor.gridLength : pixelStep }
    /// The same for work inside of a tile, where whole tiles would be too coarse.
    var pixelStep: Float { Float(settings.snapPixels) / Float(editor.project.pixelsPerUnit) }
    /// The step for the size of new things: cells of the grid, or else the snapping distance.
    var placingStep: Float { settings.placesOnCells ? editor.gridLength : snapStep }

    func pixels(_ distance: Float) -> String {
        let value = Double(distance) * Double(editor.project.pixelsPerUnit)
        return "\(value.formatted(.number.precision(.fractionLength(0...1)))) px"
    }

    // MARK: Life cycle

    func finish() {
        cancelStroke()
        extrudes = false
        scope.end()
        preview = nil
        placedShape = nil
        plannedStamp = nil
    }

    /// Undo and redo bring back what was selected at that time.
    func validate() {
        preview = nil
        let revision = editor.activeLayer?.mesh.revision
        placedShape = tool.solid != nil && editsCollision ? knownShapes[revision] : nil
        if takesWhole { return validateObjects() }
        knownObject = editor.project.activeObjectID
        let known = obstacle == nil ? seen(knownSelections[revision] ?? ModelSelection()) : ModelSelection()
        if known != selection { selection = known }
    }

    // MARK: Touches

    func tap(_ touch: CanvasTouch) {
        preview = nil
        if mirror != nil, editor.mirror.grabbed(touch, isTap: true) != nil { return editor.mirror.showsPanel = true }
        // The arrows are on top of everything else.
        if showsWays, let gizmo = handles(touch.camera, touch.size), case .pull(let index) = gizmo.handle(at: touch.location, camera: touch.camera, size: touch.size, isTap: true) {
            return extrude(along: gizmo.pulls[index])
        }
        if meetsLevel(touch) || meetsLocked(touch) { return }
        if tool == .select { return selectsObjects ? tapObject(touch) : select(touch) }
        beginStroke(touch)
        endStroke()
    }

    func canGrab(_ touch: CanvasTouch) -> Bool {
        if mirror != nil, editor.mirror.grabbed(touch) != nil { return true }
        if tool == .select { return handles(touch.camera, touch.size)?.handle(at: touch.location, camera: touch.camera, size: touch.size) != nil }
        return solidHandle(at: touch) != nil
    }

    func beginStroke(_ touch: CanvasTouch) {
        settleSelection()
        preview = nil
        if mirror != nil, let axis = editor.mirror.grabbed(touch) {
            stroke = .mirror
            return editor.mirror.begin(axis, touch)
        }
        if editsCollision, tool.needsPicture { return editor.notice = Editor.Notice(text: "Collisions can’t be painted", symbol: "cube.transparent") }
        if tool.places {
            // A layer that has to be added for this is a part of the same step.
            editor.beginChange(tool.stepName)
            if !makesShapeLayers {
                editor.makeRoomForTiles()
                editor.isolation.makeRoom()
            }
        }
        if tool != .select, meetsLevel(touch) || meetsLocked(touch) { return }
        // Whatever changes a surface goes on with the object that it belongs to.
        if !tool.places, tool != .select, tool != .stamp, let hit = sceneHit(touch) {
            enter(hit)
            drawingPlane.lastPlace = hit.point
            if tool.changesTiles, !editor.canEditTiles(of: [hit.layer]) { return }
        }
        switch tool {
        case .select: beginSelecting(touch)
        case .draw(let style): beginTiles(style, touch)
        case .block: beginBlocks(touch)
        case .solid(let kind): beginSolid(kind, touch)
        case .cut:
            stroke = .cut
            planCut(touch)
        case .fill, .clear:
            editor.beginChange(tool.stepName)
            stroke = .faces([:])
            if tool.usesBrush { noteTile() }
            applyToFaces(touch)
        case .shade(.glow): beginLighting(touch)
        case .shade: beginShading(touch)
        case .stamp: beginStamping(touch)
        }
        if tool.places, !isDrawing { editor.cancelChange() }
    }

    func moveStroke(_ touch: CanvasTouch) {
        switch stroke {
        case .faces, .cut, .shade, .light: if lockedLayer(touch) != nil { return }
        default: break
        }
        switch stroke {
        case .none: break
        case .tiles(let tiles): moveTiles(tiles, touch)
        case .blocks(let blocks): moveBlocks(blocks, touch)
        case .footprint(let footing, let builder): moveFootprint(from: footing, over: builder, touch)
        case .resize(let handle, let start, let ray, let draft, let builder): resize(handle, from: start, ray: ray, draft: draft, over: builder, touch)
        case .faces: applyToFaces(touch)
        case .cut: planCut(touch)
        case .shade(let shading): moveShading(shading, touch)
        case .light(let lighting): moveLighting(lighting, touch)
        case .marquee(let from, _, let kept, let map): moveMarquee(from: from, kept: kept, map: map, touch)
        case .transform(let transformation, let start): moveTransforming(transformation, from: start, touch)
        case .origin(let moving): moveOrigin(moving, touch)
        case .stamp(let painting): moveStamping(painting, touch)
        case .eraseStamps: eraseStamps(touch)
        case .mirror: dragLabel = editor.mirror.move(touch) ?? dragLabel
        }
    }

    func endStroke() {
        switch stroke {
        case .none: break
        case .marquee: followSelection()
        case .cut: applyCut()
        case .transform(let transformation, _): finishTransforming(transformation)
        case .origin: finishOrigin()
        case .mirror: editor.mirror.end()
        case .tiles(let tiles):
            drawingPlane.settle(on: tiles.plane)
            settleOrigin()
            endChange()
        case .blocks, .footprint, .resize:
            settleOrigin()
            endChange()
        case .faces, .shade: endChange()
        case .light(let lighting): endLighting(lighting)
        case .stamp, .eraseStamps: endStamping()
        }
        stroke = .none
        dragLabel = nil
        remember()
        noteSelection()
    }

    /// Ends the change of a stroke. One that left everything as it was is no step, or undo would seem to do nothing.
    func endChange() {
        let start = editor.projectBeforeChange, before = start.layers, after = editor.project.layers
        let isSame = before.count == after.count && zip(before, after).allSatisfy { old, new in
            old.mesh.revision == new.mesh.revision || old.mesh.faces == new.mesh.faces && old.mesh.vertices == new.mesh.vertices
        }
        // A new layer may show the same as the one that was in hand before.
        let isNew = start.activeObjectID != editor.project.activeObjectID && after.contains { !$0.mesh.isEmpty }
        guard isSame, !isNew else { return editor.endChange() }
        // Somebody may have drawn a hidden tile once more just the way it was. Then nothing is new, but it can be seen from now on.
        let isHidden = editor.activeLayer.map { editor.isolation.hiddenTiles(of: $0.id, $0.mesh) } ?? []
        editor.cancelChange()
        if tool.places { editor.isolation.keep(isHidden) }
    }

    func cancelStroke() {
        switch stroke {
        case .none: break
        case .marquee(_, _, let kept, _): selection = kept
        case .cut: preview = nil
        case .tiles:
            drawingPlane.settle()
            editor.cancelChange()
        case .origin: movedOrigin = nil
        case .mirror: editor.mirror.cancel()
        // Going back to the old model also brings back the selection.
        default: editor.cancelChange()
        }
        (objectMove, cache.grownShapes) = (nil, nil)
        stroke = .none
        dragLabel = nil
    }

    func hover(_ touch: CanvasTouch?) {
        // Nothing is promised where nothing can go.
        guard let touch, case .none = stroke, !tool.places || obstacle == nil || getsLayer else { return preview = nil }
        switch tool {
        case .select, .shade: preview = nil
        case .draw: preview = tilePreview(touch).map { .tiles($0) }
        case .block, .solid: preview = solidHandle(at: touch) == nil ? shapePreview(touch).map { .tiles($0) } : nil
        case .fill, .clear: preview = lockedLayer(touch) == nil ? sceneHit(touch).map { .face($0.layer, $0.face) } : nil
        case .stamp: preview = stampPreview(touch).map { .stamp($0.mesh, $0.sheets) }
        case .cut: if lockedLayer(touch) == nil { planCut(touch) } else { preview = nil }
        }
    }

    /// Whether what is placed next gets a layer of its own, so that it does not matter how things are with the one in hand.
    private var getsLayer: Bool { makesShapeLayers || editor.activeLayer?.isMade == true || editor.emptyFolderInHand != nil || editor.needsNeighbor }

    // MARK: Menu

    func menu(_ touch: CanvasTouch) -> UIMenu? {
        if selectsObjects { return objectMenu(touch) }
        guard let hit = sceneHit(touch) else {
            guard tool.places, drawingPlane.direction != .automatic || !plane.isFloor else { return nil }
            return UIMenu(children: [
                UIAction(title: String(localized: "Reset Grid"), image: UIImage(systemName: "arrow.counterclockwise")) { [weak self] _ in self?.drawingPlane.reset() }
            ])
        }
        let mesh = hit.mesh, layer = editor.project.allLayers.first { $0.id == hit.layer }
        let look = [
            UIAction(title: String(localized: "Pick Tile"), image: UIImage(systemName: "eyedropper")) { [weak self] _ in self?.pickTile(mesh.faces[hit.face]) },
            UIAction(title: String(localized: "Draw Here"), image: UIImage(systemName: "grid")) { [weak self] _ in self?.alignPlane(to: hit.face, in: mesh) }
        ]
        // Of what cannot be changed, people can still take the tile and the plane.
        guard layer?.isEditable == true, !editsCollision || layer?.isCollision == true else { return UIMenu(children: editsCollision ? [look[1]] : look) }
        if editsCollision {
            func take() { if !selection.faces.contains(hit.face) { select(parts: hit.seen.connected(to: hit.face), of: hit.layer) } }
            return UIMenu(children: [
                look[1],
                UIAction(title: String(localized: "Duplicate"), image: UIImage(systemName: "plus.square.on.square")) { [weak self] _ in
                    take()
                    self?.duplicateSelection()
                },
                UIAction(title: String(localized: "Delete"), image: UIImage(systemName: "trash"), attributes: .destructive) { [weak self] _ in
                    take()
                    self?.deleteSelection()
                }
            ])
        }
        return UIMenu(children: look + [
            UIAction(title: String(localized: "Select Connected"), image: UIImage(systemName: "point.3.connected.trianglepath.dotted")) { [weak self] _ in
                guard let self else { return }
                enter(hit)
                editor.activeLayerID = hit.layer
                select(faces: hit.seen.connected(to: hit.face))
            }
        ])
    }

    private func objectMenu(_ touch: CanvasTouch) -> UIMenu? {
        guard let hit = sceneHit(touch) else {
            guard canPaste else { return nil }
            return UIMenu(children: [UIAction(title: String(localized: "Paste"), image: UIImage(systemName: "doc.on.clipboard")) { [weak self] _ in self?.paste() }])
        }
        if !selection.objects.contains(hit.object), !movedLayers.contains(hit.layer) { goInside(hit) }
        let duplicate = UIAction(title: String(localized: "Duplicate"), image: UIImage(systemName: "plus.square.on.square")) { [weak self] _ in self?.duplicateSelection() }
        let copy = UIAction(title: String(localized: "Copy"), image: UIImage(systemName: "doc.on.doc")) { [weak self] _ in self?.copySelection() }
        let delete = UIAction(title: String(localized: "Delete"), image: UIImage(systemName: "trash"), attributes: .destructive) { [weak self] _ in self?.deleteSelection() }
        return UIMenu(children: [copy, duplicate] + unlinking + [delete])
    }

    private var unlinking: [UIAction] {
        editor.waysToUnlink(selection.objects).map { way in
            UIAction(title: String(localized: way.title), image: UIImage(systemName: "personalhotspot.slash")) { [weak self] _ in self?.editor.unlinkObjects(way.objects) }
        }
    }
}

/// Remembers what belonged to a version of the model, so that undo can bring it back.
struct History<Value> {
    private var values: [Revision: Value] = [:]
    private var order: [Revision] = []

    subscript(revision: Revision?) -> Value? { revision.flatMap { values[$0] } }

    mutating func set(_ value: Value, for revision: Revision) {
        if values.updateValue(value, forKey: revision) == nil { order.append(revision) }
        if order.count > 400 { values[order.removeFirst()] = nil }
    }
}

/// Things that take a while to work out and only change with the model.
struct ModelingCache {
    private var edgeTable: (revision: Revision, table: EdgeTable)?
    private var edges: (revision: Revision, edges: [Edge])?

    mutating func edgeTable(of mesh: Mesh) -> EdgeTable {
        if let edgeTable, edgeTable.revision == mesh.revision { return edgeTable.table }
        let table = EdgeTable(mesh)
        edgeTable = (mesh.revision, table)
        return table
    }

    /// Every edge that can be seen.
    mutating func edges(of seen: SeenMesh) -> [Edge] {
        if let edges, edges.revision == seen.mesh.revision { return edges.edges }
        let edges = seen.edges
        self.edges = (seen.mesh.revision, edges)
        return edges
    }

    struct TwinKey: Equatable {
        var version: Int
        var revision: Revision
        var mirror: Mirror?
    }

    var borderEdges: [Edge] = []
    /// Edges between selected points.
    var linkedEdges: (version: Int, revision: Revision, edges: Set<Edge>)?
    var objectShape: ObjectShape?
    var parts: (version: Int, revision: Revision, contours: [Contour])?
    var selectionOverlay: (key: TwinKey, dark: Bool, overlay: SceneOverlay)?
    /// What is left of a layer when something is hidden and only a part of it counts.
    var narrowed: (revision: Revision, isHidden: [Bool], seen: SeenMesh)?
    /// What mirrors the selection.
    var twins: (key: TwinKey, selection: ModelSelection)?
    var symmetry: (revision: Revision, mirror: Mirror, isSymmetric: Bool)?
    private var twinTable: (revision: Revision, table: Twins)?

    mutating func twinTable(of mesh: Mesh, _ mirror: Mirror) -> Twins {
        if let twinTable, twinTable.revision == mesh.revision, twinTable.table.mirror == mirror { return twinTable.table }
        let table = Twins(mesh, mirror)
        twinTable = (mesh.revision, table)
        return table
    }
    var growths: (version: Int, revision: Revision, growths: Growths)?
    var gizmo: (version: Int, revision: Revision, isCopy: Bool, gizmo: TransformGizmo?)?
    /// What shapes look like at the size that they are being dragged to.
    var grownShapes: (move: simd_float4x4, meshes: [UUID: Mesh])?
}
