import SwiftUI

/// Saved 3D objects that can be placed into any model.
struct LibraryView: View {
    let editor: Editor
    let close: () -> Void
    @State private var shelf = Shelf.objects
    @State private var isNaming = false
    @State private var name = ""
    @State private var failed = false

    var body: some View {
        PopoverPanel(title: "Library") {
            Button("Save to Library", systemImage: "plus") {
                name = editor.activeLayer?.name ?? ""
                isNaming = true
            }
            .disabled(editor.objectToSave == nil)
        } content: {
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14), count: 3), spacing: 16) {
                    ForEach(shelf.items) { item in
                        ShelfTile(name: item.name, image: shelf.preview(of: item)) { place(item) }
                            .shelfMenu(item, in: shelf)
                    }
                }
                .padding(16)
            }
            .overlay {
                if shelf.items.isEmpty {
                    ContentUnavailableView("No Objects", systemImage: "shippingbox", description: Text("Save models here to use them again."))
                }
            }
        }
        .frame(width: 400, height: 440)
        .onAppear { shelf.reload() }
        .alert(editor.modeling.selection.faces.isEmpty ? "Save Model" : "Save Selection", isPresented: $isNaming) {
            TextField("Name", text: $name)
            Button("Cancel", role: .cancel) {}
            Button("Save") {
                guard let object = editor.objectToSave else { return }
                do { try shelf.save(object, name: name) } catch { failed = true }
            }
        }
        .alert("The object can’t be saved.", isPresented: $failed) {}
    }

    private func place(_ item: ShelfItem) {
        guard let object = try? shelf.open(item) else { return }
        editor.place(object, name: item.name)
        close()
    }
}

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

    /// Adds a saved object as a new layer, selected and ready to be moved.
    func place(_ object: Project, name: String) {
        var mesh = Mesh()
        for layer in object.layers { mesh.append(layer.mesh) }
        guard let bounds = mesh.bounds else { return }
        let tile = activeSheet.map(project.tileLength) ?? 1
        // Keep the same pixel density, even when the object was made for another tile size.
        let scale = Float(object.pixelsPerUnit) / Float(project.pixelsPerUnit)
        let middle = SIMD3((bounds.min.x + bounds.max.x) / 2, bounds.min.y, (bounds.min.z + bounds.max.z) / 2) * scale
        var place = SIMD3(camera.target.x, 0, camera.target.z)
        // Stand next to the model instead of inside it.
        if let model = project.bounds { place.x = model.max.x + (bounds.max.x - bounds.min.x) * scale / 2 + tile }
        let offset = (place - middle).snapped(to: tile)
        mesh.updateVertices(mesh.vertices.indices) { _, vertex in
            vertex = Vertex(position: vertex.position * scale + offset)
        }
        change { project in
            let map = project.adopt(object.sheets)
            for face in mesh.faces.indices {
                mesh.update(face: face) { $0.sheet = map[$0.sheet] ?? $0.sheet }
            }
            var layer = ModelLayer(name: name)
            layer.mesh = mesh
            project.layers.append(layer)
            activeLayerID = layer.id
        }
        mode = .model
        modeling.tool = .select
        modeling.elementKind = .face
        modeling.selectAll()
        focus()
    }
}

nonisolated extension Project {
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
