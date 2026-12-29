import SwiftUI

/// Everything that can be done with an object as a whole.
struct OutlineObjectMenu: View {
    let editor: Editor
    let list: OutlineState
    let row: Project.OutlineRow

    private var id: UUID { row.item.id }
    /// Everything that the row stands for, together with all others when it is one of those that are selected.
    private var chosen: Set<UUID> { editor.selectsRows && editor.modeling.selection.objects.contains(id) ? editor.modeling.selection.objects : Set(row.members) }

    var body: some View {
        let chosen = chosen
        FocusButton(editor: editor, item: .object(id))
        Button("Rename", systemImage: "pencil") { list.renaming = id }
        DuplicateButtons { linked in
            let copies = editor.duplicateObjects(chosen, linked: linked)
            // They are where the originals are, so somebody has to take them somewhere else.
            if editor.selectsRows { editor.modeling.select(objects: copies) }
        }
        Section { LinkItems(editor: editor, objects: chosen) }
        ModifierItem(editor: editor) { editor.modeling.select(objects: chosen) }
        SheetChoice(editor: editor, layers: editor.project.layerIDs(ofObjects: chosen))
        Button("Group in Folder", systemImage: "folder.badge.plus") {
            let folder = editor.addFolder(with: chosen)
            (list.folder, list.renaming) = (folder, folder)
        }
        MergeLayersButton(editor: editor, layers: editor.project.layerIDs(ofObjects: chosen))
        let object = editor.project.objects.first { $0.id == id }, isEmpty = object?.isEmpty != false
        MergeOverlappingButton(needs: object?.editNeeds) {
            editor.mergeOverlapping(in: .object(id))
        }
        Section {
            MenuItem(title: "Add Collision", symbol: "cube.transparent", needs: isEmpty ? .objectIsEmpty : nil) { editor.addCollision(to: id) }
            Button("Add Empty Collision", systemImage: "square.dashed") { editor.addCollision(nil, to: id) }
        }
        Section {
            Button("Copy", systemImage: "document.on.document") { editor.copyObjects(chosen) }
            if list.canPaste { Button("Paste", systemImage: "document.on.clipboard") { editor.pasteObjects() } }
        }
        Button("Save to Library", systemImage: "shippingbox") { editor.saveToLibrary(id) }
        if editor.mode == .model, !editor.project.activeObject.isEmpty {
            Button("Paint with It", systemImage: "tree") { editor.modeling.paint(with: .object(id)) }
        }
        Section { Button(chosen.count > 1 ? "Delete \(chosen.count) Objects" : "Delete", systemImage: "trash", role: .destructive) { editor.deleteObjects(chosen) } }
    }
}

/// Makes copies that always look the same, or some that go their own way.
struct DuplicateButtons: View {
    let duplicate: (_ linked: Bool) -> Void

    var body: some View {
        Button("Duplicate", systemImage: "plus.square.on.square") { duplicate(true) }
        UnlinkedCopyButton { duplicate(false) }
    }
}

struct UnlinkedCopyButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text("Unlinked Copy")
            Text("Does not change with the original")
            Image(systemName: "square.on.square.dashed")
        }
    }
}

/// What can be done with linked copies. Empty for objects that have none.
struct LinkItems: View {
    let editor: Editor
    let objects: Set<UUID>

    var body: some View {
        let all = editor.project.linkedCopies(of: objects)
        if !all.isEmpty, editor.selectsRows { Button("Select Linked Copies", systemImage: "link") { editor.modeling.select(objects: all) } }
        ForEach(editor.waysToUnlink(objects), id: \.objects) { way in
            Button { editor.unlinkObjects(way.objects) } label: { Label { Text(way.title) } icon: { Image(systemName: "personalhotspot.slash") } }
        }
    }
}

/// Shows that whatever changes here changes in other places as well.
struct LinkButton: View {
    let editor: Editor
    let objects: Set<UUID>

    var body: some View {
        Menu { LinkItems(editor: editor, objects: objects) } label: { BarSymbol(symbol: "link", isOn: true) }
            .menuOrder(.fixed)
            .buttonStyle(.plain)
            .accessibilityLabel("Linked Copies")
    }
}

/// Everything that can be done with a layer. Holding a row is for dragging it, so this opens from a button.
struct OutlineLayerMenu: View {
    let editor: Editor
    let list: OutlineState
    let id: UUID

    /// The layer, together with all others when it is one of those that are selected.
    private var chosen: Set<UUID> { editor.selectsRows && editor.modeling.selection.layers.contains(id) ? editor.modeling.selection.layers : [id] }

    var body: some View {
        let project = editor.project
        if let index = project.layerIndex(id) {
            let layer = project.layers[index]
            FocusButton(editor: editor, item: .layer(id))
            if layer.isFolder { folder(layer) } else { self.layer(layer) }
        }
    }

    @ViewBuilder private func folder(_ layer: ModelLayer) -> some View {
        Button("Rename", systemImage: "pencil") { list.renaming = id }
        Button("Duplicate", systemImage: "plus.square.on.square") { editor.duplicateLayer(id) }
        Section {
            Button("Ungroup", systemImage: "folder.badge.minus") { editor.dissolveLayerFolder(id) }
            MergeLayersButton(editor: editor, layers: chosen, target: id)
        }
        Section { lockButton(layer) }
        Section { Button("Delete", systemImage: "trash", role: .destructive) { editor.deleteLayerFolder(id) } }
    }

    private func lockButton(_ layer: ModelLayer) -> some View {
        Button(layer.isLocked ? "Unlock" : "Lock", systemImage: layer.isLocked ? "lock.open" : "lock") { editor.toggleLock(ofLayer: id) }
    }

    private func duplicate() {
        if chosen.count > 1 { editor.modeling.select(layers: editor.duplicateLayers(chosen)) } else { editor.duplicateLayer(id) }
    }

    @ViewBuilder private func layer(_ layer: ModelLayer) -> some View {
        let project = editor.project, chosen = chosen
        Group {
            Button("Rename", systemImage: "pencil") { list.renaming = id }
            if !layer.mesh.isEmpty, !layer.isMade {
                Button("Select Contents", systemImage: "checkmark.square") { editor.selectContents(ofLayer: id) }
            }
            Button("Duplicate", systemImage: "plus.square.on.square", action: duplicate)
            if layer.canBeModified { ModifierItem(editor: editor) { editor.modeling.select(layers: chosen) } }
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
                    Button("Detach from \(parent.name)", systemImage: "arrow.up.left") { editor.moveLayers([id], under: parent.parent, above: parent.id) }
                }
                if chosen.count > 1 {
                    MergeLayersButton(editor: editor, layers: chosen, target: id)
                } else if let target = project.mergeTarget(ofLayer: id), let below = project.layerIndex(target) {
                    Button("Merge into \(project.layers[below].name)", systemImage: "arrow.down.to.line") { editor.mergeLayer(id, into: target) }
                }
                if layer.isEditable, !layer.mesh.isEmpty { MergeOverlappingButton { editor.mergeOverlapping(in: .layer(id)) } }
            }
            if project.layers.count > 1 {
                Section {
                    Button(chosen.count > 1 ? "Delete \(chosen.count) Layers" : "Delete", systemImage: "trash", role: .destructive) {
                        if chosen.count > 1 { editor.deleteLayers(chosen) } else { editor.deleteLayer(id) }
                    }
                }
            }
        }
    }
}

/// Makes one layer out of several, and out of everything in objects and folders.
struct MergeLayersButton: View {
    let editor: Editor
    let layers: Set<UUID>
    /// The one that takes in all others, or a folder with one that does. Nil for the one in hand.
    var target: UUID?
    /// The folder for objects that they are in, when all of it becomes one.
    var folder: UUID?

    var body: some View {
        let count = editor.project.mergeable(layers).count
        MenuItem(title: count > 1 ? "Merge \(count) Layers" : "Merge Layers", symbol: "arrow.triangle.merge", needs: count > 1 ? nil : "Needs at least two layers") {
            editor.mergeLayers(layers, into: target, inFolder: folder)
        }
    }
}

/// Selects something and opens its modifiers. They show next to the model, so that people see what they do.
struct ModifierItem: View {
    let editor: Editor
    let select: () -> Void

    var body: some View {
        if editor.selectsRows {
            Button("Modifiers", systemImage: "wrench.adjustable") {
                select()
                // The bar has to be there first.
                Task {
                    try? await Task.sleep(for: .milliseconds(350))
                    editor.modeling.showsModifiers = true
                }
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
        DuplicateButtons { linked in
            guard let copy = editor.duplicateFolder(id, linked: linked) else { return }
            let objects = Set(editor.project.objects(inFolder: copy))
            if editor.selectsRows, !objects.isEmpty { editor.modeling.select(objects: objects) }
            // The selection moves the mark in the list, and only then the copy is the one in hand.
            Task { list.folder = copy }
        }
        Section { LinkItems(editor: editor, objects: Set(inside)) }
        SheetChoice(editor: editor, layers: editor.project.layerIDs(ofObjects: Set(inside)))
        Section {
            Button("Ungroup", systemImage: "folder.badge.minus") { editor.dissolveFolder(id) }
            MenuItem(title: "Join into One Object", symbol: "arrow.triangle.merge", needs: inside.count < 2 ? "Needs at least two objects" : nil) { editor.joinFolder(id) }
            MergeLayersButton(editor: editor, layers: editor.project.layerIDs(ofObjects: Set(inside)), folder: id)
        }
        Section {
            MenuItem(title: "Copy", symbol: "document.on.document", needs: inside.isEmpty ? "This folder is empty" : nil) { editor.copyObjects(Set(inside)) }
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

    /// Does something with the part, which is in hand from then on. Others that are selected as well come along.
    private func take(_ action: (ModelingController) -> Void) {
        editor.mode = .model
        if !editor.modeling.takesParts || !editor.isPartMarked(number, of: layer) { editor.selectPart(number, of: layer.id) }
        action(editor.modeling)
    }
}
