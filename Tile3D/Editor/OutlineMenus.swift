import SwiftUI

/// Everything that can be done with an object as a whole.
struct OutlineObjectMenu: View {
    let editor: Editor
    let list: OutlineState
    let id: UUID

    /// The object, together with all others when it is one of those that are selected.
    private var chosen: Set<UUID> { editor.modeling.selection.objects.contains(id) ? editor.modeling.selection.objects : [id] }

    var body: some View {
        FocusButton(editor: editor, item: .object(id))
        Button("Rename", systemImage: "pencil") { list.renaming = id }
        Button("Duplicate", systemImage: "plus.square.on.square") { editor.duplicateObject(id) }
        LinkMenu(editor: editor, objects: [id])
        SheetChoice(editor: editor, layers: editor.project.layerIDs(ofObjects: chosen))
        Button("Group in Folder", systemImage: "folder.badge.plus") {
            let folder = editor.addFolder(with: chosen)
            (list.folder, list.renaming) = (folder, folder)
        }
        let object = editor.project.objects.first { $0.id == id }, isEmpty = object?.isEmpty != false
        MergeOverlappingButton(needs: isEmpty ? "The Object Is Empty" : object?.layers.contains { $0.isEditable && !$0.mesh.isEmpty } == true ? nil : "The Object Is Locked") {
            editor.mergeOverlapping(in: .object(id))
        }
        Section {
            MenuItem(title: "Add Collision", symbol: "cube.transparent", needs: isEmpty ? "The Object Is Empty" : nil) { editor.addCollision(to: id) }
            Button("Add Empty Collision", systemImage: "square.dashed") { editor.addCollision(nil, to: id) }
        }
        Section {
            Button("Copy", systemImage: "document.on.document") { editor.copyObject(id) }
            if list.canPaste { Button("Paste", systemImage: "document.on.clipboard") { editor.pasteObjects() } }
        }
        Button("Save to Library", systemImage: "shippingbox") { editor.saveToLibrary(id) }
        if editor.mode == .model, !editor.project.activeObject.isEmpty {
            Button("Paint with It", systemImage: "tree") { editor.modeling.paint(with: .object(id)) }
        }
        Section { Button("Delete", systemImage: "trash", role: .destructive) { editor.deleteObject(id) } }
    }
}

/// Making linked copies, and what can be done with those that are there.
struct LinkMenu: View {
    let editor: Editor
    let objects: Set<UUID>

    var body: some View {
        Button { editor.modeling.select(objects: editor.duplicateObjects(objects, linked: true)) } label: {
            Text("Linked Copy")
            Text("Changes together with the original")
            Image(systemName: "link.badge.plus")
        }
        if objects.contains(where: editor.hasLinkedCopies) {
            Section {
                Button("Select Linked Copies", systemImage: "link") {
                    editor.modeling.select(objects: Set(objects.flatMap(editor.project.linkedCopies)))
                }
                Button("Make Independent", systemImage: "personalhotspot.slash") { editor.unlinkObjects(objects) }
            }
        }
    }
}

/// Everything that can be done with a layer. Holding a row is for dragging it, so this opens from a button.
struct OutlineLayerMenu: View {
    let editor: Editor
    let list: OutlineState
    let id: UUID

    /// The layer, together with all others when it is one of those that are selected.
    private var chosen: Set<UUID> { editor.modeling.selection.layers.contains(id) ? editor.modeling.selection.layers : [id] }

    var body: some View {
        let project = editor.project
        if let index = project.layerIndex(id) {
            let layer = project.layers[index]
            FocusButton(editor: editor, item: .layer(id))
            if layer.isFolder { folder(layer) } else { self.layer(layer) }
        }
    }

    @ViewBuilder private func folder(_ layer: ModelLayer) -> some View {
        let project = editor.project, inside = project.followers(ofLayer: id)
        Button("Rename", systemImage: "pencil") { list.renaming = id }
        Button("Duplicate", systemImage: "plus.square.on.square") { editor.duplicateLayer(id) }
        Section {
            Button("Ungroup", systemImage: "folder.badge.minus") { editor.dissolveLayerFolder(id) }
            let count = project.layers.count { inside.contains($0.id) && !$0.isFolder && !$0.isCollision }
            MenuItem(title: "Merge into One Layer", symbol: "arrow.triangle.merge", needs: count < 2 ? "Needs Two Layers" : nil) { editor.mergeLayerFolder(id) }
        }
        Section { lockButton(layer) }
        Section { Button("Delete", systemImage: "trash", role: .destructive) { editor.deleteLayerFolder(id) } }
    }

    private func lockButton(_ layer: ModelLayer) -> some View {
        Button(layer.isLocked ? "Unlock" : "Lock", systemImage: layer.isLocked ? "lock.open" : "lock") { editor.toggleLock(ofLayer: id) }
    }

    @ViewBuilder private func layer(_ layer: ModelLayer) -> some View {
        let project = editor.project
        Group {
            Button("Rename", systemImage: "pencil") { list.renaming = id }
            if !layer.mesh.isEmpty, !layer.isMade {
                Button("Select Contents", systemImage: "checkmark.square") { editor.selectContents(ofLayer: id) }
            }
            Button("Duplicate", systemImage: "plus.square.on.square") { editor.duplicateLayer(id) }
            SheetChoice(editor: editor, layers: chosen)
            Button("Group in Folder", systemImage: "folder.badge.plus") { list.renaming = editor.addLayerFolder(with: chosen) }
            if layer.isCollision {
                if !layer.isMade { CollisionShapeMenu(editor: editor, layer: layer) }
                CollisionColorMenu(editor: editor, layer: layer)
            }
            LevelLayerItems(editor: editor, layer: layer)
            Section {
                lockButton(layer)
                if project.hasRig {
                    Toggle("Follow Bones", systemImage: "figure.stand", isOn: Binding { layer.ignoresBones != true } set: { editor.setIgnoresBones(!$0, ofLayer: id) })
                }
                if let parent = project.layerIndex(layer.parent).map({ project.layers[$0] }) {
                    Button("Detach from \(parent.name)", systemImage: "arrow.up.left") { editor.moveLayer(id, under: parent.parent, above: parent.id) }
                }
                if let target = project.mergeTarget(ofLayer: id), let below = project.layerIndex(target) {
                    Button("Merge into \(project.layers[below].name)", systemImage: "arrow.down.to.line") { editor.mergeLayer(id, into: target) }
                }
                if layer.isEditable, !layer.mesh.isEmpty { MergeOverlappingButton { editor.mergeOverlapping(in: .layer(id)) } }
            }
            if project.layers.count > 1 {
                Section { Button("Delete", systemImage: "trash", role: .destructive) { editor.deleteLayer(id) } }
            }
        }
    }
}

/// Lets the camera circle an object or a layer.
struct FocusButton: View {
    let editor: Editor
    let item: Project.OutlineRow.Item

    var body: some View {
        if editor.project.part(item) != nil {
            Button("Focus", systemImage: "camera") { editor.focus(on: item) }
        }
    }
}

/// Everything that can be done with a folder for objects.
struct OutlineFolderMenu: View {
    let editor: Editor
    let list: OutlineState
    let id: UUID

    var body: some View {
        let inside = editor.project.objects(inFolder: id)
        FocusButton(editor: editor, item: .folder(id))
        Button("Rename", systemImage: "pencil") { list.renaming = id }
        Button("Duplicate", systemImage: "plus.square.on.square") { if let copy = editor.duplicateFolder(id) { list.folder = copy } }
        SheetChoice(editor: editor, layers: editor.project.layerIDs(ofObjects: Set(inside)))
        Section {
            Button("Ungroup", systemImage: "folder.badge.minus") { editor.dissolveFolder(id) }
            MenuItem(title: "Join into One Object", symbol: "arrow.triangle.merge", needs: inside.count < 2 ? "Needs Two Objects" : nil) { editor.joinFolder(id) }
        }
        Section {
            MenuItem(title: "Copy", symbol: "document.on.document", needs: inside.isEmpty ? "The Folder Is Empty" : nil) { editor.copyObjects(Set(inside)) }
            if list.canPaste { Button("Paste", systemImage: "document.on.clipboard") { editor.pasteObjects() } }
        }
        Section { Button("Delete", systemImage: "trash", role: .destructive) { editor.deleteFolder(id) } }
    }
}

/// Everything that can be done with one of several parts of a layer.
struct OutlinePartMenu: View {
    let editor: Editor
    let layer: ModelLayer
    let number: Int

    var body: some View {
        FocusButton(editor: editor, item: .part(layer.id, number))
        if layer.isEditable {
            Button("Duplicate", systemImage: "plus.square.on.square") { take { $0.duplicateSelection() } }
            Section {
                Button("Move to New Layer", systemImage: "square.3.layers.3d.top.filled") { take { $0.moveSelectionToNewLayer() } }
                if !layer.isCollision { Button("Move to New Object", systemImage: "cube") { take { $0.moveSelectionToNewObject() } } }
            }
            Section { Button("Delete", systemImage: "trash", role: .destructive) { take { $0.deleteSelection() } } }
        }
    }

    /// Does something with the part, which is in hand from then on.
    private func take(_ action: (ModelingController) -> Void) {
        editor.mode = .model
        editor.selectPart(number, of: layer.id)
        action(editor.modeling)
    }
}
