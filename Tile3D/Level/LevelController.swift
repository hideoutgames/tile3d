import Observation
import SwiftUI
import simd

/// Builds levels out of tiles on a grid: floors, walls with openings, ramps, and what a game makes of them.
///
/// People see a level from two sides, as a map from above and as a model. All tools work on both. This file holds the state, and finds the
/// layer that tools work on.
@Observable
final class LevelController: CanvasController {
    unowned let editor: Editor

    /// The mode opens with this one in hand, so that people can look around first.
    var tool = LevelTool.select {
        didSet {
            guard tool != oldValue else { return }
            hovered = nil
            if tool != .select {
                held = nil
                clearSelection()
            }
            if oldValue.isCollision {
                heldShape = nil
                if editor.activeLayer?.isCollision == true { takeLevel() }
            }
            showChoice()
        }
    }
    /// The tools that were used last, newest first. The palette shows the first one of each group.
    var latestTools: [LevelTool] = []

    // MARK: Views

    /// Whether the map fills the window and the model waits in the corner, or the other way around.
    private(set) var isMapInFront = true
    var mapCamera = LevelController.camera(around: nil, tile: 1)
    @ObservationIgnored private var hasFramedMap = false
    @ObservationIgnored let flight = CameraFlight()

    // MARK: Tiles

    /// Tiles that were chosen on a sheet.
    struct Choice: Codable, Equatable {
        var sheet: UUID?
        var brush = TileBrush()
    }

    private(set) var floor = Choice()
    private(set) var wall = Choice()
    /// Nil when the upper side of walls looks like the ground below them.
    private(set) var roof: Choice?
    /// Whether the panel chooses tiles for the upper side of walls right now.
    var choosesRoof = false { didSet { if choosesRoof != oldValue { showChoice() } } }
    @ObservationIgnored private var hasChosen = false
    /// Tiles that were drawn with, latest first.
    private(set) var recentTiles: [RecentTile] = []

    /// In steps, which do not have to be whole ones.
    var wallHeight: Float = 3
    var raisedHeight: Float = 1
    /// Whether the ground slopes up to what is raised. Otherwise that gets walls.
    var raisesSlopes = false

    // MARK: Selecting

    /// Cells of the layer in hand.
    var selection: Set<SIMD2<Int>> = [] {
        didSet {
            guard selection != oldValue else { return }
            selectionVersion += 1
            if !isDrawing { remember() }
        }
    }
    @ObservationIgnored private(set) var selectionVersion = 0
    /// What marks the selected cells. Working that out takes a while for thousands of them.
    @ObservationIgnored var selectionMarks: (key: SelectionKey, overlay: SceneOverlay)?
    /// The next tap starts a new selection, because something was done with this one.
    @ObservationIgnored var isSelectionUsed = false
    @ObservationIgnored var knownSelections = History<Set<SIMD2<Int>>>()
    @ObservationIgnored var lastTap: (cell: SIMD2<Int>, time: Date)?
    /// Selected cells that were moved, with what was there before.
    @ObservationIgnored var lift: LevelLift?
    /// A model that stands in the level, instead of cells. The list of the scene always marks the same one.
    var held: UUID? {
        get { chosenModel == editor.project.activeObjectID ? chosenModel : nil }
        set { chosenModel = newValue }
    }
    private var chosenModel: UUID?
    /// Everything that moves along with the model in hand: the whole folder that it is in, when that was taken.
    var heldModels: Set<UUID> {
        guard let held else { return [] }
        let folder = editor.modelsInHand
        return folder.isEmpty ? [held] : folder
    }
    /// How far that has been dragged. It only really moves when the finger lifts.
    var carried: simd_float4x4?

    // MARK: Collision shapes

    /// The one in hand.
    var heldShape: HeldShape?
    @ObservationIgnored var knownShapes = History<HeldShape?>()
    /// What the next one is, and how high in steps.
    var shapeKind = SolidKind.box
    var shapeHeight: Float = 2

    // MARK: Drawing

    var stroke = Stroke.none
    /// What a finger would change.
    var hovered: Hover?
    var dragLabel: String?
    /// Set by the view when the bar runs below the card in the corner.
    var isNarrow = false
    var barHeight: CGFloat = 50
    var bottomInset: CGFloat { isNarrow ? barHeight + SteadyBar.spacing : 0 }
    /// Room for the card in the corner.
    var trailingInset: CGFloat { isMapInFront ? 0 : LevelStage.cornerSpace }
    @ObservationIgnored var flatPictures = LevelFlatPictures()
    @ObservationIgnored var contour = LevelContour()
    @ObservationIgnored var knownBounds: (key: [Revision], bounds: (low: SIMD2<Int>, high: SIMD2<Int>)?)?

    init(editor: Editor) { self.editor = editor }

    // MARK: The layer in hand

    /// The one that was in hand last. It is still there while a model beside it is in hand.
    @ObservationIgnored private var lastLayer: UUID?

    private var place: (object: Int, layer: Int)? {
        let project = editor.project
        if let active = editor.activeLayer, active.level != nil { return project.place(ofLayer: active.id) }
        return lastLayer.flatMap(project.place(ofLayer:)).flatMap { project.objects[$0.object].layers[$0.layer].level == nil ? nil : $0 }
    }

    /// Nil as long as there is no level.
    var layer: ModelLayer? { place.map { editor.project.objects[$0.object].layers[$0.layer] } }
    var object: SceneObject? { place.map { editor.project.objects[$0.object] } }

    /// The layers that lie on each other, and which of them is in hand. Before there is any level, it is an empty grid that fits the sheet.
    ///
    /// These are the ones that all tools work on. Their cells are small enough for the grid, even when the level still has larger ones.
    var ground: (stack: LevelStack, layer: Int) {
        var (stack, layer) = saved
        if let maps = divided(stack) { stack.maps = maps }
        return (stack, layer)
    }

    /// The same as they are in the project.
    var saved: (stack: LevelStack, layer: Int) {
        if let place, case let object = editor.project.objects[place.object], let found = object.levelStack(around: object.layers[place.layer].id) { return (found.stack, found.layer) }
        return (LevelStack(maps: [emptyMap]), 0)
    }

    /// Layers in smaller cells than they have in the project, by the versions that they were made from.
    @ObservationIgnored var knownCells: (key: [Revision], count: Int, maps: [LevelMap]?)?

    /// The grid of the layer in hand. Nil as long as there is no level.
    var map: LevelMap? {
        guard layer != nil else { return nil }
        let (stack, layer) = ground
        return stack.maps[layer]
    }

    private var emptyMap: LevelMap { LevelMap(cell: editor.activeSheet?.plainTileSize ?? editor.project.pixelsPerUnit, density: editor.project.pixelsPerUnit) }

    /// Goes on with the level that was used last, or with any other one. Returns whether there is one.
    @discardableResult
    func takeLevel() -> Bool {
        if let active = editor.activeLayer, active.level != nil {
            lastLayer = active.id
            return true
        }
        if let layer {
            editor.activateLayer(layer.id)
            return true
        }
        let project = editor.project, objects = [project.activeObject] + project.objects.filter { $0.isVisible && $0.id != project.activeObjectID }
        guard let object = objects.first(where: \.isLevel), let layer = object.layers.last(where: { $0.level != nil && $0.isMovable }) ?? object.layers.last(where: { $0.level != nil }) else { return false }
        editor.activateLayer(layer.id)
        return true
    }

    /// Something else was taken in hand, in the list or by one of the tools. `isChosen` is false when there was nothing else left.
    func activeLayerChanged(isChosen: Bool) {
        guard editor.mode == .level else { return }
        if editor.activeLayer?.level != nil {
            let isOther = lastLayer != editor.activeLayer?.id
            lastLayer = editor.activeLayer?.id
            if isOther, !isDrawing { clearSelection() }
        } else if isChosen, let active = editor.activeLayer, active.isCollision, editor.project.activeObject.isLevel {
            // Shapes were chosen in the list, and only their tool shows them.
            if object?.id != editor.project.activeObjectID { lastLayer = editor.project.activeObject.layers.last { $0.level != nil }?.id }
            if !isDrawing { tool = .collision }
        } else if isChosen, !editor.project.activeObject.isLevel, !editor.project.activeObject.isEmpty, lastLayer != nil, !isDrawing {
            // A model that was chosen in the list can be moved right away.
            clearSelection()
            if tool != .objects { tool = .select }
            held = editor.project.activeObjectID
        }
    }

    /// Called when the mode begins.
    func open() {
        if !hasChosen { chooseFirstTiles() }
        let hasLevel = takeLevel()
        if !hasFramedMap {
            hasFramedMap = true
            tool = .select
            if !hasLevel { cornerCamera = editor.settledCamera }
            let aside = mapCamera.offset.x
            mapCamera = Self.camera(around: layer?.mesh.bounds, tile: saved.stack.tileLength)
            mapCamera.stand(aside: aside)
        }
        showChoice()
    }

    /// Adds a level to the scene and goes on with it. The cube that new projects begin with makes way for it.
    func addLevel() {
        let project = editor.project, name = project.freeObjectName(like: String(localized: "Level"))
        var ground = ModelLayer(name: name)
        (ground.level, ground.ignoresBones) = (emptyMap, true)
        var object = SceneObject(name: name, layers: [ground])
        // It is the ground itself, and no part of a thing that stands on it.
        object.folder = project.activeObject.isLevel ? project.activeObject.folder : nil
        editor.change(StepName("Add Level", "map")) { project in
            if project.firstCubeTile != nil || project.isUntouched {
                (project.objects, project.activeObjectID) = ([object], object.id)
            } else {
                project.add(object)
            }
        }
        editor.activateLayer(ground.id)
    }

    /// Another layer of the level in hand. It lies on top of the others.
    func addLayer() {
        guard takeLevel(), let layer, let map = layer.level, let index = editor.project.layerIndex(layer.id) else { return addLevel() }
        var next = ModelLayer(name: editor.project.freeLayerName(like: String(localized: "Layer \(editor.project.layers.count + 1)")))
        var level = LevelMap(cell: map.cell, tile: map.tile, step: map.step, density: map.density)
        (level.placement, level.hasShades) = (map.placement, map.hasShades)
        (next.level, next.ignoresBones) = (level, layer.ignoresBones)
        // The first floor is the level itself, and all others hang on it.
        next.parent = layer.parent ?? (editor.project.activeObject.onlyLayer?.id == layer.id ? layer.id : nil)
        editor.change(.addLayer) { $0.layers.insert(next, at: index + 1) }
        clearSelection()
        editor.activeLayerID = next.id
    }

    /// Changes the grid of the layer in hand.
    func change(_ name: StepName = .level, _ body: (inout LevelMap) -> Void) {
        guard let place, let stack = editor.project.objects[place.object].levelStack(around: editor.project.objects[place.object].layers[place.layer].id) else { return }
        let smaller = divided(stack.stack).map { Dictionary(uniqueKeysWithValues: zip(stack.ids, $0)) }
        editor.change(name) { project in
            if let smaller { for index in project.objects[place.object].layers.indices { if let map = smaller[project.objects[place.object].layers[index].id] { project.objects[place.object].layers[index].level = map } } }
            // Taken out for the moment, so that nothing has to be copied.
            guard var map = project.objects[place.object].layers[place.layer].level.take() else { return }
            body(&map)
            project.objects[place.object].layers[place.layer].level = map
        }
    }

    // MARK: Collision

    /// Whether games know where the floors and walls of the level are.
    var hasCollision: Bool {
        get { object?.layers.contains { $0.collision?.followsLevel == true } ?? false }
        set {
            guard newValue != hasCollision, let object = object?.id else { return }
            editor.change(StepName("Collisions", "cube.transparent")) { project in
                guard newValue else { return project.updateObject(object) { $0.layers.removeAll { $0.collision?.followsLevel == true } } }
                guard let id = project.addCollision(nil, to: object), let place = project.place(ofLayer: id) else { return }
                project.objects[place.object].layers[place.layer].collision?.followsLevel = true
            }
        }
    }

    // MARK: Choosing tiles

    /// What the panel chooses tiles for.
    var target: LevelTarget? { if case .wall = tool, choosesRoof { .roof } else { tool.target } }

    var choice: Choice {
        switch target {
        case .wall: wall
        case .roof: roof ?? wall
        case .floor, nil: floor
        }
    }

    func choose(_ change: (inout TileBrush) -> Void) {
        var next = choice
        next.sheet = editor.activeSheet?.id
        change(&next.brush)
        switch target {
        case .wall: wall = next
        case .roof: roof = next
        case .floor, nil: floor = next
        }
    }

    /// The upper side of walls looks like the ground again.
    func clearRoof() { roof = nil }

    /// Shows the sheet that the tiles for this tool are on.
    private func showChoice() {
        guard editor.mode == .level, let sheet = choice.sheet, editor.project.sheet(sheet) != nil, sheet != editor.activeSheet?.id else { return }
        editor.showSheet(sheet)
    }

    /// A tile that is easy to see for the ground, and another one for walls.
    private func chooseFirstTiles() {
        hasChosen = true
        guard let sheet = editor.activeSheet else { return }
        // Out of plain colors, grass and stone are a good start.
        let first = sheet.tile(like: RGBA(r: 124, g: 190, b: 104, a: 255)) ?? sheet.tileForCube
        let other = sheet.tile(like: RGBA(r: 150, g: 146, b: 158, a: 255)) ?? PixelPoint(x: first.x, y: min(first.y + 2, sheet.rows - 1))
        floor = Choice(sheet: sheet.id, brush: TileBrush(area: PixelRect(x: first.x, y: first.y, width: 1, height: 1)))
        wall = Choice(sheet: sheet.id, brush: TileBrush(area: PixelRect(x: other.x, y: other.y, width: 1, height: 1)))
    }

    func use(_ tile: RecentTile) {
        guard editor.project.sheet(tile.sheet) != nil else { return }
        editor.showSheet(tile.sheet)
        choose { $0.area = tile.area }
        finishChoosing()
    }

    func noteTile(_ choice: Choice) {
        floor.brush.seed &+= 1
        guard let sheet = choice.sheet else { return }
        let tile = RecentTile(sheet: sheet, area: choice.brush.area)
        guard recentTiles.first != tile else { return }
        recentTiles = Array(([tile] + recentTiles.filter { $0 != tile }).prefix(6))
    }

    /// What was chosen, cut into cells of the level in hand.
    func brush(_ choice: Choice) -> LevelBrush? {
        guard let sheet = editor.project.sheet(choice.sheet ?? UUID()) ?? editor.activeSheet else { return nil }
        // The sheet may have got other tiles since then.
        let area = choice.brush.area, isThere = area.x >= 0 && area.y >= 0 && area.maxX <= sheet.columns && area.maxY <= sheet.rows
        return LevelBrush(isThere ? choice.brush : TileBrush(), of: sheet, cell: ground.stack.cell)
    }

    /// Whoever picks a tile with a tool that has no use for it wants to draw with it.
    func finishChoosing() {
        guard tool == .select || tool.target == nil else { return }
        if tool != .select || selection.isEmpty {
            tool = latestTools.first { if case .tile = $0 { true } else { false } } ?? .tile(.free)
        } else {
            paintSelection()
        }
    }

    // MARK: Life cycle

    /// Whether a finger or the Pencil is changing something right now.
    var isDrawing: Bool { if case .none = stroke { false } else { true } }

    func finish() {
        cancelStroke()
        hovered = nil
        heldShape = nil
        if editor.activeLayer?.isCollision == true { takeLevel() }
    }

    func validate() {
        hovered = nil
        lift = nil
        if !editor.project.objects.contains(where: { $0.id == held }) { held = nil }
        restoreShape()
        let known = map.flatMap { knownSelections[$0.revision] } ?? []
        if known != selection { selection = known }
        for sheet in [floor.sheet, wall.sheet, roof?.sheet].compactMap(\.self) where editor.project.sheet(sheet) == nil {
            let other = editor.activeSheet?.id
            if floor.sheet == sheet { floor = Choice(sheet: other) }
            if wall.sheet == sheet { wall = Choice(sheet: other) }
            if roof?.sheet == sheet { roof = nil }
        }
    }

    func clearSelection() {
        isSelectionUsed = false
        lift = nil
        if !selection.isEmpty { selection = [] }
    }

    /// Notes what belongs to the current version of the level.
    func remember() { if let revision = map?.revision { knownSelections.set(selection, for: revision) } }

    // MARK: Views

    /// Brings the map or the model forward. The other one goes to the corner.
    func show(map: Bool) {
        guard map != isMapInFront else { return }
        cancelStroke()
        hovered = nil
        withAnimation(.snappy) { isMapInFront = map }
        editor.moveAside()
    }

    @ObservationIgnored private var toolBeforeEraser = LevelTool.tile(.free)

    func switchEraser() {
        let next = tool == .erase ? toolBeforeEraser : .erase
        toolBeforeEraser = tool
        tool = next
    }

    /// Looks straight down, with north at the top. A large level starts with a part of it that is close enough to build on.
    static func camera(around bounds: BoundingBox?, tile: Float, showsAll: Bool = false) -> OrbitCamera {
        var camera = OrbitCamera(target: .zero, yaw: 0, pitch: .pi / 2 - 0.001, isOrthographic: true)
        let half = tan(OrbitCamera.fieldOfView / 2) * 2, size = bounds.map { $0.max - $0.min } ?? .zero
        camera.target = bounds.map { ($0.min + $0.max) / 2 } ?? .zero
        // Something around the level stays free, because that is where it grows.
        camera.distance = min(max(max(size.x * 0.75, size.z) * 1.35, 14 * tile), showsAll ? .infinity : 64 * tile) / half
        return camera
    }

    /// The view of the model as long as nobody has turned it.
    @ObservationIgnored private var cornerCamera: OrbitCamera?

    /// Keeps a growing level in sight in the corner. As soon as somebody has chosen a view, it stays that way.
    func followInCorner() {
        let camera = editor.settledCamera, size = editor.canvasFrame.size
        guard isMapInFront, let own = cornerCamera, size.width > 0, let bounds = object?.bounds else { return }
        guard camera.target == own.target, camera.distance == own.distance, camera.yaw == own.yaw, camera.pitch == own.pitch else { return cornerCamera = nil }
        let area = CGRect(origin: .zero, size: size).insetBy(dx: size.width * 0.05, dy: size.height * 0.05)
        func isInSight(_ camera: OrbitCamera) -> Bool {
            (0..<8).allSatisfy { corner in
                let place = SIMD3(corner & 1 == 0 ? bounds.min.x : bounds.max.x, corner & 2 == 0 ? bounds.min.y : bounds.max.y, corner & 4 == 0 ? bounds.min.z : bounds.max.z)
                return camera.project(place, in: size).map(area.contains) ?? false
            }
        }
        guard !isInSight(camera) else { return }
        editor.withCameraAnimation { camera in
            camera.frame(bounds)
            // Levels are flat, so they can be much closer than a ball around them.
            for _ in 0..<40 {
                var next = camera
                next.distance *= 0.96
                guard isInSight(next) else { break }
                camera = next
            }
        }
        cornerCamera = editor.settledCamera
    }

    /// Shows all of the level.
    func frameMap() {
        var end = Self.camera(around: selectionBounds ?? layer?.mesh.bounds, tile: saved.stack.tileLength, showsAll: true)
        end.stand(aside: settledMap.offset.x)
        fly(to: end)
    }

    /// The map after everything that is still moving it.
    private var settledMap: OrbitCamera { flight.goal ?? mapCamera }

    private func fly(to end: OrbitCamera) { flight.fly(from: mapCamera, to: end) { [weak self] in self?.mapCamera = $0 } }

    /// Keeps the map out of the way of panels, as a share of half the width.
    func moveMap(aside: Float, isAnimated: Bool) {
        var end = settledMap
        guard end.offset.x != aside else { return }
        end.stand(aside: aside)
        if isAnimated || flight.goal != nil { fly(to: end) } else { mapCamera.stand(aside: aside) }
    }

    /// A finger takes over. The map does not go on to where it was on its way, but it stays clear of the panels.
    func stopFlight() {
        if let goal = flight.goal { mapCamera.stand(aside: goal.offset.x) }
        flight.stop()
    }

    /// Moves the map to a place in the scene, and keeps its size.
    func centerMap(on place: SIMD3<Float>) {
        var end = settledMap
        end.target = place
        fly(to: end)
    }

    /// Where the selected cells are.
    var selectionBounds: BoundingBox? {
        let (stack, layer) = ground, matrix = stack.fromGrid
        var result: BoundingBox?
        for place in selection {
            let top = stack.top(of: layer, at: place).corners.corners, base = stack.base(of: layer, at: place).corners.corners, parts = Float(LevelCell.parts)
            // What was only moved up has nothing below it.
            let low = stack.maps[layer][place].solid == 0 ? Float(top.min()) / parts : Float(min(base.min(), top.min())) / parts
            for corner in [SIMD3(Float(place.x), low, Float(place.y)), SIMD3(Float(place.x + 1), Float(top.max()) / parts, Float(place.y + 1))] {
                let point = matrix.transform(point: corner)
                result = (simd_min(result?.min ?? point, point), simd_max(result?.max ?? point, point))
            }
        }
        return result
    }

    // MARK: Memory

    /// Whether anybody has been in this mode since the project was made.
    var isUsed: Bool { hasFramedMap }

    var memory: ToolMemory.Levels {
        get {
            ToolMemory.Levels(
                tool: SavedLevelTool(tool), latest: latestTools.map(SavedLevelTool.init), floor: floor, wall: wall, roof: roof, recentTiles: recentTiles, wallHeight: wallHeight, raisedHeight: raisedHeight, isMapInFront: isMapInFront, stamp: editor.modeling.levelStamp,
                target: mapCamera.target, distance: mapCamera.distance, isOpen: editor.mode == .level && layer != nil ? true : nil,
                shape: shapeKind, shapeHeight: shapeHeight, raisesSlopes: raisesSlopes ? true : nil)
        }
        set {
            func known(_ choice: Choice) -> Choice {
                guard let id = choice.sheet, let sheet = editor.project.sheet(id), choice.brush.area.maxX <= sheet.columns, choice.brush.area.maxY <= sheet.rows else { return Choice(sheet: editor.activeSheet?.id) }
                return choice
            }
            (latestTools, floor, wall, roof) = (newValue.latest.map(\.tool), known(newValue.floor), known(newValue.wall), newValue.roof.map(known))
            recentTiles = newValue.recentTiles.filter { editor.project.sheet($0.sheet) != nil }
            (wallHeight, raisedHeight, isMapInFront) = (min(max(newValue.wallHeight, Self.lowestWall), 32), min(max(newValue.raisedHeight, -15), 32), newValue.isMapInFront)
            raisesSlopes = newValue.raisesSlopes ?? false
            (mapCamera.target, mapCamera.distance) = (newValue.target, min(max(newValue.distance, OrbitCamera.distanceRange.lowerBound), OrbitCamera.distanceRange.upperBound))
            editor.modeling.levelStamp = newValue.stamp
            if let shape = newValue.shape, Self.shapeKinds.contains(shape) { shapeKind = shape }
            if let height = newValue.shapeHeight, height > 0 { shapeHeight = min(height, Float(LevelCell.highest)) }
            (hasChosen, hasFramedMap) = (true, true)
            // Like in all other modes, the first tap after opening a project never changes anything.
            tool = .select
        }
    }
}

private extension Sheet {
    /// The tile that comes closest to a color, if the sheet has nothing but plain colors. Nil for all others.
    func tile(like color: RGBA) -> PixelPoint? {
        let image = composite
        var best: (tile: PixelPoint, gap: Int)?
        for row in 0..<rows {
            for column in 0..<columns {
                let area = area(ofTile: PixelPoint(x: column, y: row)).intersection(bounds), first = image[area.x, area.y]
                guard !area.isEmpty, first.a == 255 else { continue }
                for y in area.y..<area.maxY { for x in area.x..<area.maxX where image[x, y] != first { return nil } }
                let way = [Int(first.r) - Int(color.r), Int(first.g) - Int(color.g), Int(first.b) - Int(color.b)], gap = way.reduce(0) { $0 + $1 * $1 }
                if gap < best?.gap ?? .max { best = (PixelPoint(x: column, y: row), gap) }
            }
        }
        return best?.tile
    }
}

extension ToolMemory {
    /// How the tools for levels were left.
    struct Levels: Codable, Equatable {
        var tool: SavedLevelTool
        var latest: [SavedLevelTool]
        var floor: LevelController.Choice
        var wall: LevelController.Choice
        var roof: LevelController.Choice?
        var recentTiles: [RecentTile]
        var wallHeight: Float
        var raisedHeight: Float
        var isMapInFront: Bool
        var stamp: ObjectStamp
        /// Where the map was.
        var target: SIMD3<Float>
        var distance: Float
        /// Whether somebody was building a level when the project was closed. Then that goes on, because no other mode can change one.
        var isOpen: Bool?
        /// The next shape of a collision. Nil in files from before there were any.
        var shape: SolidKind?
        var shapeHeight: Float?
        /// Nil for walls.
        var raisesSlopes: Bool?
    }
}

/// Eases a camera to a new place.
final class CameraFlight {
    private var task: Task<Void, Never>?
    /// Where the camera is going. Nil while it rests.
    private(set) var goal: OrbitCamera?

    func fly(from start: OrbitCamera, to end: OrbitCamera, _ show: @escaping (OrbitCamera) -> Void) {
        stop()
        guard !UIAccessibility.isReduceMotionEnabled else { return show(end) }
        goal = end
        task = Task {
            let began = ContinuousClock.now
            while !Task.isCancelled {
                let t = min(Float((ContinuousClock.now - began) / .milliseconds(320)), 1), eased = 1 - pow(1 - t, 3)
                var next = end
                next.target = simd_mix(start.target, end.target, SIMD3(repeating: eased))
                next.offset = simd_mix(start.offset, end.offset, SIMD2(repeating: eased))
                next.coveredWidth = start.coveredWidth + (end.coveredWidth - start.coveredWidth) * eased
                // Halfway between two sizes looks right when it is halfway between how often one fits into the other.
                next.distance = start.distance * pow(end.distance / start.distance, eased)
                show(next)
                if t >= 1 { return goal = nil }
                try? await Task.sleep(for: .milliseconds(8))
            }
        }
    }

    func stop() {
        task?.cancel()
        goal = nil
    }
}
