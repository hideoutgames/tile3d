import SwiftUI
import simd

// MARK: Saving

extension Editor {
    /// Saves an object with all of its layers, bones and motions.
    func saveToLibrary(_ id: UUID) {
        guard let object = project.objects.first(where: { $0.id == id }) else { return }
        save(project.piece(id), name: object.name)
    }

    /// Saves whatever a row stands for.
    func saveToLibrary(_ item: Project.OutlineRow.Item) {
        var copy = project
        switch item {
        case .object(let id): saveToLibrary(id)
        case .layer(let id): if let object = copy.liftLayer(id) { save(copy.piece(object), name: project.title(ofLayer: id)) }
        case .folder(let id): save(project.piece(id), name: project.folder(id)?.name ?? "")
        case .part: break
        }
    }

    /// Saves the selected tiles as an object of their own. Its name comes from the layer when somebody chose one.
    func saveSelectionToLibrary() {
        guard let mesh = modeling.selectedMesh, let layer = activeLayer else { return }
        let isNamed = layer.name.wholeMatch(of: /.*\s\d+/) == nil
        save(project.piece(of: mesh, named: layer.name), name: isNamed ? layer.name : project.activeObject.name)
    }

    private func save(_ piece: Project?, name: String) {
        guard let piece else { return }
        Task {
            // Numbers only make sense in the scene.
            do {
                try await LibraryImport.shared.save(piece, name: name.replacing(/\s\d+$/, with: ""))
                notice = Notice(text: "Saved", symbol: "checkmark")
            } catch {
                problem = Problem(title: "The model can’t be saved.", error)
            }
        }
    }
}

nonisolated extension Project {
    /// One object alone in the middle of a scene, with only the sheets it uses, or a folder as one. Nil for an empty one.
    func piece(_ id: UUID) -> Project? {
        guard let index = objectIndex(id) else { return bound(folder: id).flatMap { alone($0).piece(id) } }
        guard !objects[index].isEmpty else { return nil }
        var piece = self
        piece.objects[index].isVisible = true
        piece.objects[index].unlink()
        piece.objects[index].settleOrigin()
        // The folder that it was in stays behind.
        piece.objects[index].folder = nil
        piece = piece.isolating(id)
        piece.folders = []
        let used = piece.usedSheets
        piece.sheets.removeAll { !used.contains($0.id) }
        return piece
    }

    /// Some tiles as an object. They leave their bones behind.
    func piece(of mesh: Mesh, named name: String) -> Project? {
        var object = SceneObject(name: name, layers: [ModelLayer(name: name)])
        object.layers[0].mesh = mesh
        object.layers[0].mesh.removeWeights()
        object.origin = object.foot ?? .zero
        var project = self
        project.add(object)
        return project.piece(object.id)
    }
}

nonisolated extension SceneObject {
    /// The middle of the floor that the object covers. A level stands on its ground, and whatever is lower goes into the earth.
    var foot: SIMD3<Float>? {
        let ground = layers.compactMap { $0.level?.placement.matrix.translation.y }.min()
        return bounds.map { SIMD3(($0.min.x + $0.max.x) / 2, max(ground ?? $0.min.y, $0.min.y), ($0.min.z + $0.max.z) / 2) }
    }

    /// An origin outside of the object was never chosen, so the object gets one that it stands on.
    mutating func settleOrigin() {
        guard let bounds, let foot, any(origin .< bounds.min - 0.01) || any(origin .> bounds.max + 0.01) else { return }
        origin = foot
    }
}

// MARK: Placing

extension Editor {
    /// Places a model where people look, or as close to it as there is room.
    func place(_ model: Project, name: String) {
        guard let piece = PlacedObject(model, pixelsPerUnit: project.pixelsPerUnit) else { return }
        place(model, name: name, by: visibleProject.freeOffset(for: piece, near: frontCamera, cell: cell))
    }

    /// Places a model on whatever the ray meets first: on top of something, in front of a wall, or on the ground.
    func place(_ model: Project, name: String, along ray: Ray) {
        guard let piece = PlacedObject(model, pixelsPerUnit: project.pixelsPerUnit) else { return }
        place(model, name: name, by: offset(of: piece, along: ray))
    }

    /// Places 3D files right in the scene, in one step. The first one goes to where the ray leads, or to where people look, and the others
    /// next to it. Whole kits go into the library, where people can take what they need.
    func place(_ files: [URL], in folder: TemporaryFolder? = nil, along ray: Ray? = nil) {
        if files.allSatisfy(\.isPicture) { return placePictures(files) }
        Task {
            let patience = Task {
                try await Task.sleep(for: .milliseconds(400))
                notice = Notice(text: "Importing", symbol: "square.and.arrow.down")
            }
            let models = await LibraryImport.shared.models(in: files, limit: 12)
            patience.cancel()
            guard let models else {
                CanvasSettings.shared.showsLibrary = true
                return LibraryImport.shared.add(files, in: folder)
            }
            withExtendedLifetime(folder) {}
            guard !models.isEmpty else { return }
            await waitForFingers()
            place(models, along: ray)
            tellAbout(models.lazy.compactMap(\.note).first)
        }
    }

    /// Nothing gets mixed up with what somebody is drawing right now.
    func waitForFingers() async { while canvasFingers > 0 { try? await Task.sleep(for: .milliseconds(100)) } }

    /// Places models next to each other, in one step.
    func place(_ models: [ImportedModel], along ray: Ray? = nil) {
        beginChange(StepName("Add Model", "shippingbox"))
        var view = frontCamera, placed: Set<UUID> = []
        let isFirst = project.isSceneEmpty || project.firstCubeTile != nil
        for (index, model) in models.enumerated() {
            guard let piece = PlacedObject(model.project, pixelsPerUnit: project.pixelsPerUnit) else { continue }
            let offset = if let ray, index == 0 { offset(of: piece, along: ray) } else { project.freeOffset(for: piece, near: view, cell: cell) }
            if index == 0 { view.target = (piece.low + piece.high) / 2 + offset }
            placed.formUnion(place(model.project, name: model.name, by: offset))
        }
        endChange()
        guard !placed.isEmpty else { return }
        modeling.select(objects: placed)
        // Whoever starts with a model from elsewhere wants to see it up close, and its texture instead of the sheet of an empty project.
        if isFirst {
            focus()
            showSheet(project.mostUsedSheet(ofLayers: project.layerIDs(ofObjects: placed)))
        }
    }

    /// Tells what is missing from a model that came in.
    func tellAbout(_ note: String?) {
        if let note { notice = Notice(text: "\(note)", symbol: "photo.badge.exclamationmark", seconds: LibraryImport.noteTime) }
    }

    /// Adds a model to the scene as an object of its own and continues with it.
    @discardableResult
    private func place(_ model: Project, name: String, by offset: SIMD3<Float>) -> Set<UUID> {
        let isFirst = project.isSceneEmpty, isLevel = model.objects.allSatisfy(\.isLevel)
        var offset = offset
        if isLevel, let piece = PlacedObject(model, pixelsPerUnit: project.pixelsPerUnit) {
            // A level is the ground itself, so it never lies on top of something. The first one belongs in the middle.
            if project.isUntouched || project.firstCubeTile != nil { offset = piece.offset(to: .zero, cell: cell, pixel: 1 / Float(project.pixelsPerUnit)) }
            offset.y = -piece.low.y
        }
        let move = simd_float4x4(translation: offset)
        var placed: Set<UUID> = []
        change { project in
            // The empty object that a new project starts with makes room, and leaves its name to others. A cube has no place in a level.
            let unused = project.isUntouched || isLevel && project.firstCubeTile != nil ? project.activeObjectID : nil
            if unused != nil { project.objects[0].name = "" }
            // A single thing needs none, although some of them were saved together with theirs.
            let folders = model.objects.count == 1 ? [:] : project.adoptFolders(of: model)
            for var object in project.adoptObjects(of: model) where !object.isEmpty {
                object.folder = object.folder.flatMap { folders[$0] }
                // A model with several objects keeps their names.
                object.rename(project.freeObjectName(like: model.objects.count == 1 ? name : object.name, inside: Set(folders.values)))
                object.transform(by: move)
                object.settleOrigin()
                project.add(object)
                placed.insert(object.id)
            }
            if let unused { project.removeObject(unused) }
            project.moveFolders(with: placed, by: move)
            // What comes from one file stays together, unless it is in a single folder already.
            let items = project.wholeItems(placed)
            if items.count > 1 { _ = project.addFolder(with: items, named: project.freeFolderName(like: name, around: placed.union(folders.values))) }
        }
        // In a level, the models stand there and the level stays in hand. Whole levels are built on where they belong.
        if isLevel, CanvasSettings.shared.showsLevels { mode = .level }
        if mode == .level { return levels.take(placed) }
        mode = .model
        activeLayerID = project.topLayer?.id
        modeling.select(objects: placed)
        // Models of other apps come in all sizes. The first one is seen as a whole, and later ones leave the view alone where they can.
        if let bounds = project.bounds, !isInView(bounds, whole: isFirst) { focus() }
        return placed
    }

    /// The size of the cells that things from the library stand on, or 0 for anywhere.
    private var cell: Float { mode == .level || CanvasSettings.shared.placesOnCells ? gridLength : 0 }

    /// How far a model has to move to stand where a ray leads.
    fileprivate func offset(of piece: PlacedObject, along ray: Ray) -> SIMD3<Float> {
        let camera = frontCamera, spot = visibleProject.landing(of: piece, along: ray, within: max(camera.distance * 2.5, camera.isOrthographic ? .infinity : 0)) ?? SIMD3(camera.target.x, 0, camera.target.z)
        if mode == .level { return levels.offset(of: piece, to: spot) }
        return piece.offset(to: spot, cell: cell, pixel: 1 / Float(project.pixelsPerUnit))
    }

    /// Whether people see the middle of something, or all of it.
    private func isInView(_ bounds: (min: SIMD3<Float>, max: SIMD3<Float>), whole: Bool) -> Bool {
        let size = CGSize(width: 1000, height: 1000), edge: CGFloat = whole ? 0 : 120
        let corners = (0..<8).map { SIMD3($0 & 1 == 0 ? bounds.min.x : bounds.max.x, $0 & 2 == 0 ? bounds.min.y : bounds.max.y, $0 & 4 == 0 ? bounds.min.z : bounds.max.z) }
        return (whole ? corners : [(bounds.min + bounds.max) / 2]).allSatisfy { point in
            camera.project(point, in: size).map(CGRect(origin: .zero, size: size).insetBy(dx: edge, dy: edge).contains) ?? false
        }
    }
}

/// Everything that is visible of a model, in the pixel density of the project it goes into.
nonisolated struct PlacedObject {
    private(set) var mesh = Mesh()
    private(set) var low: SIMD3<Float>
    let high: SIMD3<Float>

    init?(_ model: Project, pixelsPerUnit: Int) {
        for layer in model.merged().finished().layers where layer.isVisible { mesh.append(layer.mesh) }
        let scale = Float(model.pixelsPerUnit) / Float(pixelsPerUnit)
        mesh.removeWeights()
        mesh.updateVertices(mesh.vertices.indices) { _, vertex in vertex.position *= scale }
        guard let bounds = mesh.bounds else { return nil }
        (low, high) = bounds
        if model.objects.allSatisfy(\.isLevel), let ground = model.objects.compactMap(\.foot?.y).min() { low.y = ground * scale }
    }

    /// Only the room that something takes up.
    init(low: SIMD3<Float>, high: SIMD3<Float>) { (self.low, self.high) = (low, high) }

    var size: SIMD3<Float> { high - low }

    /// Moves the object so that it stands on a place. Its footprint is centered on as many whole cells as it needs, so
    /// a crate fills its cell and a barrel stands in the middle of one.
    func offset(to spot: SIMD3<Float>, cell: Float, pixel: Float) -> SIMD3<Float> {
        var corner = spot - size / 2
        for axis in [0, 2] {
            if cell > 0 {
                let cells = max(((size[axis] - pixel / 2) / cell).rounded(.up), 1)
                let start = ((spot[axis] - cells * cell / 2) / cell).rounded(.toNearestOrAwayFromZero) * cell
                corner[axis] = start + (cells * cell - size[axis]) / 2
            }
            // Never between two pixels.
            corner[axis] = (corner[axis] / pixel).rounded(.toNearestOrAwayFromZero) * pixel
        }
        corner.y = spot.y
        return corner - low
    }
}

nonisolated extension Project {
    /// Where an object comes to stand when it is dropped along a ray. Without a limit it could end up at the horizon.
    func landing(of object: PlacedObject, along ray: Ray, within reach: Float = .infinity) -> SIMD3<Float>? {
        guard let hit = surface(ray) else {
            guard let distance = ray.distance(toPlaneAt: .zero, normal: .up) else { return nil }
            let point = ray.point(at: min(distance, reach))
            return SIMD3(point.x, 0, point.z)
        }
        if hit.normal.y > 0.5 { return hit.point }
        // A wall: stand in front of it, on whatever is below.
        let out = SIMD3(hit.normal.x, 0, hit.normal.z).normalizedOrZero
        let reach = (abs(out.x) * object.size.x + abs(out.z) * object.size.z) / 2
        let above = hit.point + out * (reach + 0.01)
        let floor = surface(Ray(origin: above, direction: -.up)).map(\.point.y) ?? 0
        return SIMD3(above.x, min(floor, above.y), above.z)
    }

    /// How far an object has to move to stand on the closest free place to the point that a camera looks at.
    /// Beside and in front of other things come before places behind them, where nobody would see it, and level ground
    /// comes before the top of something small.
    func freeOffset(for object: PlacedObject, near camera: OrbitCamera, cell: Float) -> SIMD3<Float> {
        let pixel = 1 / Float(pixelsPerUnit), layers = merged().layers.filter(\.isVisible)
        let tiles = layers.flatMap { layer in
            layer.mesh.faces.indices.map { face in
                let points = layer.mesh.positions(of: face)
                return (low: points.reduce(points[0], simd_min), high: points.reduce(points[0], simd_max))
            }
        }
        // Rows along the axes, the way the camera sees them.
        let alongX = abs(camera.right.x) >= abs(camera.right.z)
        let right: SIMD3<Float> = alongX ? SIMD3(camera.right.x < 0 ? -1 : 1, 0, 0) : SIMD3(0, 0, camera.right.z < 0 ? -1 : 1)
        let front = SIMD3(-right.z, 0, right.x)
        func step(_ length: Float) -> Float { cell > 0 ? max(((length - pixel / 2) / cell).rounded(.up), 1) * cell : length + 2 * pixel }
        let across = step(alongX ? object.size.x : object.size.z), deep = step(alongX ? object.size.z : object.size.x)

        func height(_ x: Float, _ z: Float) -> Float { surface(Ray(origin: SIMD3(x, camera.target.y + 1, z), direction: -.up), of: layers)?.point.y ?? 0 }
        func offset(_ column: Int, _ row: Int) -> SIMD3<Float> {
            var spot = camera.target + right * (Float(column) * across) + front * (Float(row) * deep)
            spot.y = height(spot.x, spot.z)
            return object.offset(to: spot, cell: cell, pixel: pixel)
        }
        // Uneven ground may touch the lowest pixels.
        let margin = SIMD3(repeating: pixel * 1.5), foot = SIMD3(0, pixel * 3, 0)
        func isFree(_ offset: SIMD3<Float>) -> Bool {
            let low = object.low + offset + margin + foot, high = object.high + offset - margin
            // Blocks are hollow, so nothing in there gets in the way.
            return !tiles.contains { all($0.low .< high) && all($0.high .> low) } && !isInside((low + high) / 2, of: layers)
        }
        /// A crate does not go on top of another one, but there is room for a cup on a table.
        func isLevel(_ offset: SIMD3<Float>) -> Bool {
            let border = object.size / 4, low = object.low + offset - border, high = object.high + offset + border, floor = object.low.y + offset.y - pixel * 5
            return [(low.x, low.z), (high.x, low.z), (high.x, high.z), (low.x, high.z)].allSatisfy { height($0, $1) > floor }
        }
        var places: [(column: Int, row: Int)] = []
        for row in -3...3 { for column in -4...4 { places.append((column, row)) } }
        func effort(_ place: (column: Int, row: Int)) -> Double {
            Double(abs(place.column)) + Double(abs(place.row)) * 1.1 + (place.row < 0 ? 0.6 : 0) + (place.column < 0 ? 0.05 : 0)
        }
        let free = places.sorted { effort($0) < effort($1) }.lazy.map { offset($0.column, $0.row) }.filter(isFree)
        return free.first(where: isLevel) ?? free.first ?? offset(0, 0)
    }

    /// Whether a point is inside of something closed, which shows its walls from behind there.
    private func isInside(_ point: SIMD3<Float>, of layers: [ModelLayer]) -> Bool {
        // A little to the side, because tiles often meet right above the middle.
        let ray = Ray(origin: point + SIMD3(0.011, 0, 0.007), direction: .up)
        var best: (distance: Float, isBehind: Bool)?
        for layer in layers {
            guard let hit = layer.mesh.hit(ray), hit.distance < best?.distance ?? .infinity else { continue }
            best = (hit.distance, layer.mesh.normal(of: hit.face).y > 0)
        }
        return best?.isBehind ?? false
    }

    /// The first visible tile of the scene along a ray, with the side that faces the ray.
    private func surface(_ ray: Ray) -> (point: SIMD3<Float>, normal: SIMD3<Float>)? { surface(ray, of: merged().layers.filter(\.isVisible)) }

    private func surface(_ ray: Ray, of layers: [ModelLayer]) -> (point: SIMD3<Float>, normal: SIMD3<Float>)? {
        var best: (distance: Float, normal: SIMD3<Float>)?
        for layer in layers {
            guard let hit = layer.mesh.hit(ray), hit.distance < best?.distance ?? .infinity else { continue }
            let normal = layer.mesh.normal(of: hit.face)
            best = (hit.distance, dot(normal, ray.direction) > 0 ? -normal : normal)
        }
        return best.map { (ray.point(at: $0.distance), $0.normal) }
    }

    /// Whether this is a new project in which nothing has happened yet.
    var isUntouched: Bool { objects.count == 1 && isSceneEmpty && !hasCollisions && [String(localized: "Layer 1"), "Object 1"].contains(objects[0].name) }

    /// Adds the folders of another project that something to see is in. Returns what has become of each.
    mutating func adoptFolders(of other: Project) -> [UUID: UUID] {
        let used = other.folders.filter { folder in other.objects(inFolder: folder.id).contains { id in other.objects.contains { $0.id == id && !$0.isEmpty } } }
        let ids = Dictionary(uniqueKeysWithValues: used.map { ($0.id, UUID()) })
        let scale = Float(other.pixelsPerUnit) / Float(pixelsPerUnit)
        for folder in used {
            folders.append(SceneFolder(id: ids[folder.id]!, name: freeFolderName(like: folder.name), parent: folder.parent.flatMap { ids[$0] }, origin: folder.origin.map { $0 * scale }))
        }
        return ids
    }

    /// The objects of another project with ids of their own, sheets of this project and pixels of the same size. They still have to be added.
    mutating func adoptObjects(of other: Project) -> [SceneObject] {
        let sheets = adopt(other.sheets), scale = Float(other.pixelsPerUnit) / Float(pixelsPerUnit)
        return separatingLinks(of: other.objects).map { object in
            var copy = object.copied(named: object.name)
            copy.sinceCopy = nil
            for layer in copy.layers.indices {
                copy.layers[layer].mesh.updateFaces { $1.sheet = sheets[$1.sheet] ?? $1.sheet }
                copy.layers[layer].level?.updatePaints { $0.sheet = sheets[$0.sheet] ?? $0.sheet }
                if let sheet = copy.layers[layer].shape.flatMap({ sheets[$0.sheet] }) { copy.layers[layer].shape?.sheet = sheet }
                copy.layers[layer].texture = copy.layers[layer].texture.flatMap { sheets[$0] }
            }
            if scale != 1 { copy.transform(by: simd_float4x4(scale: SIMD3(repeating: scale)), .stretches) }
            return copy
        }
    }

    /// Brings in sheets from another project. A sheet that is already here with the same content is used again.
    mutating func adopt(_ incoming: [Sheet]) -> [UUID: UUID] {
        var map: [UUID: UUID] = [:]
        for sheet in incoming {
            if let known = self.sheet(like: sheet) {
                map[sheet.id] = known.id
                continue
            }
            var copy = sheet
            if self.sheet(copy.id) != nil { copy.id = UUID() }
            copy.updateBitmaps { $0.id = UUID() }
            map[sheet.id] = copy.id
            sheets.append(copy)
        }
        return map
    }

    /// A sheet of this project that shows exactly the same pixels, with the same light and motion. The size of its tiles is only a grid, so
    /// it may be another one.
    func sheet(like other: Sheet) -> Sheet? {
        let pixels = other.composite.pixels
        let same = sheets.filter {
            $0.width == other.width && $0.height == other.height && $0.unwrapping == other.unwrapping && $0.composite.pixels == pixels
                && $0.glow?.image.pixels == other.glow?.image.pixels && $0.moving.elementsEqual(other.moving) { $0.isSame(as: $1) }
        }
        return same.first { $0.tileSize == other.tileSize } ?? same.first
    }
}

// MARK: Dragging

/// A model that follows the finger before it becomes a part of the scene.
struct PlacingPreview {
    var mesh: Mesh
    var sheets: [Sheet]

    func add(to frame: inout SceneFrame) {
        frame.project.sheets += sheets.filter { frame.project.sheet($0.id) == nil }
        frame.overlay.preview = mesh
        frame.overlay.previewOpacity = 1
    }
}

extension Editor {
    /// A model the way it would be placed right now.
    func preview(of model: Project, along ray: Ray) -> PlacingPreview? {
        guard let piece = PlacedObject(model, pixelsPerUnit: project.pixelsPerUnit) else { return nil }
        let offset = offset(of: piece, along: ray)
        var mesh = piece.mesh
        mesh.updateVertices(mesh.vertices.indices) { _, vertex in vertex.position += offset }
        return PlacingPreview(mesh: mesh, sheets: model.sheets)
    }

    /// The ray through a point of the window. The canvas fills all of it.
    func ray(throughWindow point: CGPoint) -> Ray {
        frontCamera.ray(through: CGPoint(x: point.x - canvasFrame.minX, y: point.y - canvasFrame.minY), in: canvasFrame.size)
    }
}

extension View {
    /// Lets objects from the library and 3D files from other apps be dropped into the scene below.
    func placesDroppedObjects(_ editor: Editor) -> some View {
        onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { editor.canvasFrame = $0 }
            .onDrop(of: ModelDrop.types, delegate: ModelDrop { point in
                let ray = editor.frontCamera.ray(through: point, in: editor.canvasFrame.size)
                return { files, folder in editor.place(files, in: folder, along: ray) }
            })
    }
}
