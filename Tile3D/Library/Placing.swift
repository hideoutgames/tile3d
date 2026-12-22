import SwiftUI
import UniformTypeIdentifiers
import simd

// MARK: Saving

extension Editor {
    /// The selected tiles, or everything visible, with only the sheets they use.
    var objectToSave: Project? {
        var object = project
        if let mesh = modeling.selectedMesh {
            var layer = ModelLayer(name: activeLayer?.name ?? "")
            layer.mesh = mesh
            object.layers = [layer]
        } else {
            object.layers.removeAll { !$0.isVisible || $0.mesh.isEmpty }
        }
        guard !object.isEmpty else { return nil }
        let used = object.usedSheets
        object.sheets.removeAll { !used.contains($0.id) }
        object.skeleton = Skeleton()
        object.clips = []
        return object
    }

    /// Saves the selection right away. The name comes from the layer when somebody chose one, and can be changed later.
    func saveToLibrary() throws {
        guard let object = objectToSave else { return }
        let layer = object.layers.count == 1 ? object.layers[0].name : ""
        let isDefault = layer.isEmpty || layer.wholeMatch(of: /.*\s\d+/) != nil
        try Shelf.objects.save(object, name: isDefault ? String(localized: "Object") : layer)
    }
}

// MARK: Placing

extension Editor {
    /// Places an object where the camera looks, selected and ready to be moved.
    func place(_ object: Project, name: String) {
        place(object, name: name, along: Ray(origin: camera.position, direction: -camera.back))
    }

    /// Places an object on whatever the ray meets first: on top of the model, in front of a wall, or on the ground.
    func place(_ object: Project, name: String, along ray: Ray) {
        guard let piece = PlacedObject(object, pixelsPerUnit: project.pixelsPerUnit) else { return }
        let tile = activeSheet.map(project.tileLength) ?? 1
        let step = CanvasSettings.shared.placesOnCells ? tile : 0
        let spot = project.landing(of: piece, along: ray) ?? SIMD3(camera.target.x, 0, camera.target.z)
        var mesh = piece.mesh
        let offset = piece.offset(to: spot, cell: step, pixel: 1 / Float(project.pixelsPerUnit))
        mesh.updateVertices(mesh.vertices.indices) { _, vertex in vertex.position += offset }

        var added: Range<Int> = 0..<0
        change { project in
            let map = project.adopt(object.sheets)
            for face in mesh.faces.indices { mesh.update(face: face) { $0.sheet = map[$0.sheet] ?? $0.sheet } }
            // Objects of the same kind share a layer, so a row of fences does not fill the list of layers.
            let index: Int
            if let known = project.layers.lastIndex(where: { $0.name == name && $0.isEditable }) {
                index = known
            } else if project.layers.count == 1, project.layers[0].mesh.isEmpty, project.layers[0].isEditable {
                index = 0
                project.layers[0].name = name
            } else {
                project.layers.append(ModelLayer(name: name))
                index = project.layers.count - 1
            }
            added = project.layers[index].mesh.faces.count..<project.layers[index].mesh.faces.count + mesh.faces.count
            project.layers[index].mesh.append(mesh)
            activeLayerID = project.layers[index].id
        }
        mode = .model
        modeling.select(faces: Set(added))
        if let bounds = modeling.selectionBounds, !isInView(bounds) { focus() }
    }

    private func isInView(_ bounds: (min: SIMD3<Float>, max: SIMD3<Float>)) -> Bool {
        let size = CGSize(width: 1000, height: 1000), middle = (bounds.min + bounds.max) / 2
        guard let place = camera.project(middle, in: size) else { return false }
        return CGRect(origin: .zero, size: size).insetBy(dx: 120, dy: 120).contains(place)
    }
}

/// The mesh of a library object in the pixel density of the project it goes into.
nonisolated struct PlacedObject {
    private(set) var mesh = Mesh()
    let low: SIMD3<Float>
    let high: SIMD3<Float>

    init?(_ object: Project, pixelsPerUnit: Int) {
        for layer in object.layers where layer.isVisible { mesh.append(layer.mesh) }
        let scale = Float(object.pixelsPerUnit) / Float(pixelsPerUnit)
        // Bones belong to the project the object comes from.
        mesh.updateVertices(mesh.vertices.indices) { _, vertex in vertex = Vertex(position: vertex.position * scale) }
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
    /// Where an object comes to stand when it is dropped along a ray.
    func landing(of object: PlacedObject, along ray: Ray) -> SIMD3<Float>? {
        guard let hit = surface(ray) else {
            guard ray.direction.y < -0.05, let distance = ray.distance(toPlaneAt: .zero, normal: .up) else { return nil }
            return ray.point(at: distance)
        }
        if hit.normal.y > 0.5 { return hit.point }
        // A wall: stand in front of it, on whatever is below.
        let out = SIMD3(hit.normal.x, 0, hit.normal.z).normalizedOrZero
        let reach = (abs(out.x) * object.size.x + abs(out.z) * object.size.z) / 2
        let above = hit.point + out * (reach + 0.01)
        let floor = surface(Ray(origin: above, direction: -.up)).map(\.point.y) ?? 0
        return SIMD3(above.x, min(floor, above.y), above.z)
    }

    /// The first visible tile along a ray, with the side that faces the ray.
    private func surface(_ ray: Ray) -> (point: SIMD3<Float>, normal: SIMD3<Float>)? {
        var best: (distance: Float, normal: SIMD3<Float>)?
        for layer in layers where layer.isVisible {
            guard let hit = layer.mesh.hit(ray), hit.distance < best?.distance ?? .infinity else { continue }
            let normal = layer.mesh.normal(of: hit.face)
            best = (hit.distance, dot(normal, ray.direction) > 0 ? -normal : normal)
        }
        return best.map { (ray.point(at: $0.distance), $0.normal) }
    }

    /// Brings in sheets from another project. A sheet that is already here with the same content is used again.
    mutating func adopt(_ incoming: [Sheet]) -> [UUID: UUID] {
        var map: [UUID: UUID] = [:]
        for sheet in incoming {
            let pixels = sheet.composite.pixels
            if let known = sheets.first(where: { $0.width == sheet.width && $0.height == sheet.height && $0.tileSize == sheet.tileSize && $0.composite.pixels == pixels }) {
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
}

// MARK: Dragging

/// The object that is being dragged out of the library. It stays inside the app, so nothing has to be written for it.
@MainActor
enum LibraryDrag {
    fileprivate static var item: LibraryItem?

    static func begin(_ item: LibraryItem) -> NSItemProvider {
        self.item = item
        let provider = NSItemProvider()
        provider.registerDataRepresentation(for: .tile3DProject, visibility: .ownProcess) { done in
            done(Data(), nil)
            return nil
        }
        return provider
    }
}

extension View {
    /// Lets objects from the library and models from Files be dropped into the scene below.
    func placesDroppedObjects(_ editor: Editor) -> some View { modifier(ObjectDrop(editor: editor)) }
}

private struct ObjectDrop: ViewModifier {
    let editor: Editor
    @State private var size = CGSize.zero

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
            .onDrop(of: [.tile3DProject], isTargeted: nil) { providers, location in
                let ray = editor.camera.ray(through: location, in: size)
                if let item = LibraryDrag.item {
                    LibraryDrag.item = nil
                    guard let object = item.open() else { return false }
                    editor.place(object, name: item.name, along: ray)
                    return true
                }
                guard let provider = providers.first else { return false }
                _ = provider.loadFileRepresentation(for: .tile3DProject) { url, _, _ in
                    // The file is gone when this block ends.
                    guard let url, let object = try? ProjectPackage.read(FileWrapper(url: url)) else { return }
                    let name = url.deletingPathExtension().lastPathComponent
                    Task { @MainActor in editor.place(object, name: name, along: ray) }
                }
                return true
            }
    }
}
