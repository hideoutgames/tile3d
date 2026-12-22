import SwiftUI
import UniformTypeIdentifiers
import simd

// MARK: Saving

extension Editor {
    /// Saves an object with all of its layers, bones and motions.
    func saveToLibrary(_ id: UUID) {
        guard let object = project.objects.first(where: { $0.id == id }) else { return }
        save(project.piece(id), name: object.name)
    }

    /// Saves the selected tiles as an object of their own. Its name comes from the layer when somebody chose one.
    func saveSelectionToLibrary() {
        guard let mesh = modeling.selectedMesh, let layer = activeLayer else { return }
        let isNamed = layer.name.wholeMatch(of: /.*\s\d+/) == nil
        save(project.piece(of: mesh, named: layer.name), name: isNamed ? layer.name : project.activeObject.name)
    }

    private func save(_ piece: Project?, name: String) {
        guard let piece else { return }
        do {
            // Numbers only make sense in the scene.
            try Shelf.objects.save(piece, name: name.replacing(/\s\d+$/, with: ""))
            notice = Notice(text: "Saved", symbol: "checkmark")
        } catch {
            notice = Notice(text: "Could Not Save", symbol: "exclamationmark.triangle")
        }
    }
}

nonisolated extension Project {
    /// One object alone in the middle of a scene, with only the sheets it uses. Nil for an empty one.
    func piece(_ id: UUID) -> Project? {
        guard let index = objectIndex(id), !objects[index].isEmpty else { return nil }
        var piece = self
        piece.objects[index].isVisible = true
        piece.objects[index].settleOrigin()
        piece = piece.isolating(id)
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
    /// The middle of the floor that the object covers.
    var foot: SIMD3<Float>? { bounds.map { SIMD3(($0.min.x + $0.max.x) / 2, $0.min.y, ($0.min.z + $0.max.z) / 2) } }

    /// An origin outside of the object was never chosen, so the object gets one that it stands on.
    mutating func settleOrigin() {
        guard let bounds, let foot, any(origin .< bounds.min - 0.01) || any(origin .> bounds.max + 0.01) else { return }
        origin = foot
    }
}

// MARK: Placing

extension Editor {
    /// Places a model where the camera looks.
    func place(_ model: Project, name: String) {
        place(model, name: name, along: Ray(origin: camera.position, direction: -camera.back))
    }

    /// Adds a model to the scene as an object of its own and continues with it. It stands on whatever the ray meets first:
    /// on top of something, in front of a wall, or on the ground.
    func place(_ model: Project, name: String, along ray: Ray) {
        guard let piece = PlacedObject(model, pixelsPerUnit: project.pixelsPerUnit) else { return }
        let move = simd_float4x4(translation: offset(of: piece, along: ray))
        var placed: Set<UUID> = []
        change { project in
            // The empty object that a new project starts with makes room, and leaves its name to others.
            let unused = project.isUntouched ? project.activeObjectID : nil
            if unused != nil { project.objects[0].name = "" }
            for var object in project.adoptObjects(of: model) where !object.isEmpty {
                // A model with several objects keeps their names.
                object.name = project.freeObjectName(like: model.objects.count == 1 ? name : object.name)
                object.transform(by: move)
                object.settleOrigin()
                project.add(object)
                placed.insert(object.id)
            }
            if let unused { project.removeObject(unused) }
        }
        mode = .model
        activeLayerID = project.layers.last?.id
        modeling.select(objects: placed)
        if let bounds = project.bounds, !isInView(bounds) { focus() }
    }

    /// How far a model has to move to stand where a ray leads.
    fileprivate func offset(of piece: PlacedObject, along ray: Ray) -> SIMD3<Float> {
        let tile = activeSheet.map(project.tileLength) ?? 1
        let spot = project.landing(of: piece, along: ray, within: camera.distance * 2.5) ?? SIMD3(camera.target.x, 0, camera.target.z)
        return piece.offset(to: spot, cell: CanvasSettings.shared.placesOnCells ? tile : 0, pixel: 1 / Float(project.pixelsPerUnit))
    }

    private func isInView(_ bounds: (min: SIMD3<Float>, max: SIMD3<Float>)) -> Bool {
        let size = CGSize(width: 1000, height: 1000), middle = (bounds.min + bounds.max) / 2
        guard let place = camera.project(middle, in: size) else { return false }
        return CGRect(origin: .zero, size: size).insetBy(dx: 120, dy: 120).contains(place)
    }
}

/// Everything that is visible of a model, in the pixel density of the project it goes into.
nonisolated struct PlacedObject {
    private(set) var mesh = Mesh()
    let low: SIMD3<Float>
    let high: SIMD3<Float>

    init?(_ model: Project, pixelsPerUnit: Int) {
        for layer in model.merged().layers where layer.isVisible { mesh.append(layer.mesh) }
        let scale = Float(model.pixelsPerUnit) / Float(pixelsPerUnit)
        mesh.removeWeights()
        mesh.updateVertices(mesh.vertices.indices) { _, vertex in vertex.position *= scale }
        guard let bounds = mesh.bounds else { return nil }
        (low, high) = bounds
    }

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

    /// The first visible tile of the scene along a ray, with the side that faces the ray.
    private func surface(_ ray: Ray) -> (point: SIMD3<Float>, normal: SIMD3<Float>)? {
        var best: (distance: Float, normal: SIMD3<Float>)?
        for layer in merged().layers where layer.isVisible {
            guard let hit = layer.mesh.hit(ray), hit.distance < best?.distance ?? .infinity else { continue }
            let normal = layer.mesh.normal(of: hit.face)
            best = (hit.distance, dot(normal, ray.direction) > 0 ? -normal : normal)
        }
        return best.map { (ray.point(at: $0.distance), $0.normal) }
    }

    /// Whether this is a new project in which nothing has happened yet.
    fileprivate var isUntouched: Bool { objects.count == 1 && isSceneEmpty && objects[0].name == String(localized: "Object 1") }

    /// The objects of another project with ids of their own, sheets of this project and pixels of the same size. They still have to be added.
    mutating func adoptObjects(of other: Project) -> [SceneObject] {
        let sheets = adopt(other.sheets), scale = Float(other.pixelsPerUnit) / Float(pixelsPerUnit)
        return other.objects.map { object in
            var copy = object.copied(named: object.name)
            copy.sinceCopy = nil
            for layer in copy.layers.indices { copy.layers[layer].mesh.updateFaces { $1.sheet = sheets[$1.sheet] ?? $1.sheet } }
            if scale != 1 { copy.transform(by: simd_float4x4(scale: SIMD3(repeating: scale))) }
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
            for layer in copy.layers.indices { copy.layers[layer].id = UUID() }
            map[sheet.id] = copy.id
            sheets.append(copy)
        }
        return map
    }

    /// A sheet of this project that shows exactly the same tiles.
    func sheet(like other: Sheet) -> Sheet? {
        let pixels = other.composite.pixels
        return sheets.first { $0.width == other.width && $0.height == other.height && $0.tileSize == other.tileSize && $0.composite.pixels == pixels }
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
        camera.ray(through: CGPoint(x: point.x - canvasFrame.minX, y: point.y - canvasFrame.minY), in: canvasFrame.size)
    }
}

/// A model that is dragged over from Files.
private nonisolated struct DroppedModel: Transferable, Sendable {
    var name: String
    var project: Project

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .tile3DProject) { received in
            DroppedModel(name: received.file.deletingPathExtension().lastPathComponent, project: try ProjectPackage.read(FileWrapper(url: received.file)))
        }
    }
}

extension View {
    /// Lets objects from the library and models from Files be dropped into the scene below.
    func placesDroppedObjects(_ editor: Editor) -> some View {
        onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { editor.canvasFrame = $0 }
            .dropDestination(for: DroppedModel.self) { models, session in
                let ray = editor.camera.ray(through: session.location, in: editor.canvasFrame.size)
                for model in models { editor.place(model.project, name: model.name, along: ray) }
            }
    }
}
