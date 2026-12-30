import SwiftUI

/// Everything that can be done with a layer, or with a folder whose layers belong together. Holding a row is for dragging it, so this opens from
/// a button.
struct OutlineMenu: View {
    let editor: Editor
    let list: OutlineState
    let row: Project.OutlineRow

    /// What the row stands for, together with everything else when it is one of the rows that are selected.
    private var chosen: ModelSelection { editor.isMarked(row) && editor.selectsWhole && editor.modeling.selection.isWhole ? editor.modeling.selection : editor.things(of: row) }

    var body: some View {
        if let object = editor.project.objects.first(where: { $0.id == row.object }) {
            let id = row.layer ?? row.item.id, layer = object.layers.first { $0.id == id }, chosen = chosen, layers = editor.project.layers(of: chosen)
            CopyRow(editor: editor, list: list, things: chosen) { editor.duplicate(chosen, linked: !chosen.objects.isEmpty) }
            Button("Rename", systemImage: "pencil") { list.renaming = row.item.id }
            Button("Group in Folder", systemImage: "folder.badge.plus") { list.renaming = editor.group(chosen) }
            if layer?.isFolder != false { MenuItem(title: "Ungroup", symbol: "folder.badge.minus", needs: editor.ungroupNeeds(row.item)) { editor.ungroup(row.item) } }
            merge(layer, chosen, layers)
            if let way = editor.wayOut(of: row.item) { WayOutButton(way: way) }
            Section {
                if let layer, !layer.mesh.isEmpty, !layer.isMade {
                    Button("Select Contents", systemImage: "checkmark.square") { editor.selectContents(ofLayer: id) }
                }
                ConvertButton(editor: editor, layers: layers)
                FocusButton(editor: editor, item: row.item)
                LockButton(editor: editor, things: chosen, isLocked: layer?.isLocked ?? object.isLocked)
                if let layer, !layer.isFolder, object.hasRig {
                    Toggle("Follow Bones", systemImage: "figure.stand", isOn: Binding { layer.ignoresBones != true } set: { editor.setIgnoresBones(!$0, ofLayer: id) })
                }
            }
            if let layer, layer.isCollision {
                if !layer.isMade { CollisionShapeMenu(editor: editor, layer: layer) }
                CollisionColorMenu(editor: editor, layer: layer)
            }
            if let layer { LevelLayerItems(editor: editor, layer: layer) }
            Section {
                if !chosen.objects.isEmpty { UnlinkedCopyButton { editor.duplicate(chosen, linked: false) } }
                LinkMenu(editor: editor, objects: chosen.objects)
                if !editor.modifiable(layers).isEmpty { ModifierItem(editor: editor) { editor.modeling.select(chosen) } }
                SheetChoice(editor: editor, layers: layers)
                MergeOverlappingButton(needs: layer.map { $0.isFolder ? object.editNeeds : $0.mesh.isEmpty ? .layerIsEmpty : $0.editNeeds } ?? object.editNeeds) { editor.mergeOverlapping(in: chosen) }
                if layer?.isCollision != true {
                    Menu("Collision", systemImage: "cube.transparent") {
                        MenuItem(title: "Add Collision", symbol: "cube.transparent", needs: object.isEmpty ? .layerIsEmpty : nil) { editor.addCollision(to: object.id) }
                        Button("Add Empty Collision", systemImage: "square.dashed") { editor.addCollision(nil, to: object.id) }
                    }
                }
            }
            Section {
                Button("Save to Library", systemImage: "shippingbox") { editor.saveToLibrary(row.item) }
                if case .object(let id) = row.item, editor.mode == .model, !object.isEmpty {
                    Button("Paint with It", systemImage: "tree") { editor.modeling.paint(with: .object(id)) }
                }
            }
            DeleteButton(editor: editor, things: chosen)
        }
    }

    /// One layer goes into the one below it, and several become a single one.
    @ViewBuilder private func merge(_ layer: ModelLayer?, _ chosen: ModelSelection, _ layers: Set<UUID>) -> some View {
        let id = row.layer ?? row.item.id
        if let layer, !layer.isFolder, chosen.objects.count + chosen.layers.count < 2 {
            if let below = editor.project.mergeTarget(below: id).flatMap({ target in editor.project.allLayers.first { $0.id == target } }) {
                Button("Merge into \(editor.project.title(ofLayer: below.id))", systemImage: "arrow.down.to.line") { editor.mergeLayers([id, below.id], into: below.id) }
            }
        } else {
            MergeLayersButton(editor: editor, layers: layers, target: layer?.id ?? editor.activeLayer?.id, folder: layer == nil ? row.item.id : nil)
        }
    }
}

/// Everything that can be done with a folder that keeps things together which stand on their own.
struct OutlineFolderMenu: View {
    let editor: Editor
    let list: OutlineState
    let row: Project.OutlineRow

    var body: some View {
        let id = row.item.id, inside = editor.things(of: row), layers = editor.project.layerIDs(ofObjects: inside.objects), isEmpty = inside.objects.isEmpty
        CopyRow(editor: editor, list: list, things: inside) { duplicate(linked: true) }
        Button("Rename", systemImage: "pencil") { list.renaming = id }
        if !isEmpty {
            Button("Group in Folder", systemImage: "folder.badge.plus") {
                editor.heldFolder = id
                list.renaming = editor.group(inside)
            }
        }
        Button("Ungroup", systemImage: "folder.badge.minus") { editor.ungroup(row.item) }
        MergeLayersButton(editor: editor, layers: layers, folder: id)
        if let way = editor.wayOut(of: row.item) { WayOutButton(way: way) }
        if !isEmpty {
            Section {
                FocusButton(editor: editor, item: row.item)
                LockButton(editor: editor, things: inside, isLocked: editor.isFolderLocked(id))
            }
            Section {
                UnlinkedCopyButton { duplicate(linked: false) }
                LinkMenu(editor: editor, objects: inside.objects)
                if !editor.modifiable(layers).isEmpty { ModifierItem(editor: editor) { editor.modeling.select(inside) } }
                SheetChoice(editor: editor, layers: layers)
            }
            if editor.project.canJoin([row.item]) {
                Section {
                    Button("Save to Library", systemImage: "shippingbox") { editor.saveToLibrary(row.item) }
                    if editor.mode == .model { Button("Paint with It", systemImage: "tree") { editor.modeling.paint(with: .object(id)) } }
                }
            }
        }
        Section { Button("Delete", systemImage: "trash", role: .destructive) { editor.deleteFolder(id) } }
    }

    private func duplicate(linked: Bool) {
        guard let copy = editor.duplicateFolder(row.item.id, linked: linked, repeatsMovement: CanvasSettings.shared.repeatsMovement) else { return }
        let objects = Set(editor.project.objects(inFolder: copy))
        if editor.selectsRows, !objects.isEmpty { editor.modeling.select(objects: objects) }
        editor.heldFolder = copy
    }
}

/// The three things that people do most, side by side.
private struct CopyRow: View {
    let editor: Editor
    let list: OutlineState
    let things: ModelSelection
    let duplicate: () -> Void

    var body: some View {
        ControlGroup {
            Button("Duplicate", systemImage: "plus.square.on.square", action: duplicate).disabled(!things.isWhole)
            Button("Copy", systemImage: "document.on.document") { editor.copy(things) }.disabled(!things.isWhole)
            Button("Paste", systemImage: "document.on.clipboard") { editor.pasteWhole() }.disabled(!list.canPaste)
        }
        .controlGroupStyle(.compactMenu)
    }
}

private struct WayOutButton: View {
    let way: Editor.WayOut

    var body: some View { Button { way.go() } label: { Label { Text(way.title) } icon: { Image(systemName: "arrow.up.left") } } }
}

/// The same as the sign on a row that has linked copies.
private struct LinkMenu: View {
    let editor: Editor
    let objects: Set<UUID>

    var body: some View {
        if !editor.project.linkedCopies(of: objects).isEmpty { Menu("Linked Copies", systemImage: "link") { LinkItems(editor: editor, objects: objects) } }
    }
}

/// Nobody can move or change what is locked, and taps go through it.
private struct LockButton: View {
    let editor: Editor
    let things: ModelSelection
    let isLocked: Bool

    var body: some View {
        Button(isLocked ? "Unlock" : "Lock", systemImage: isLocked ? "lock.open" : "lock") { editor.setLocked(!isLocked, things) }
    }
}

private struct DeleteButton: View {
    let editor: Editor
    let things: ModelSelection

    var body: some View {
        let count = things.objects.count + things.layers.count
        Section { Button(count > 1 ? "Delete \(count) Layers" : "Delete", systemImage: "trash", role: .destructive) { editor.delete(things) } }
    }
}

/// Makes copies that go their own way, while Duplicate makes some that always look the same.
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

/// Makes one layer out of several, and out of everything in objects and folders.
struct MergeLayersButton: View {
    let editor: Editor
    let layers: Set<UUID>
    /// The one that takes in all others, or a folder with one that does. Nil for the one in hand.
    var target: UUID?
    /// The folder that they are in, when all of it becomes one.
    var folder: UUID?

    var body: some View {
        let count = editor.project.mergeable(layers).count
        MenuItem(title: count > 1 ? "Merge \(count) Layers" : "Merge Layers", symbol: "arrow.triangle.merge", needs: count > 1 ? nil : "Needs at least two layers") {
            editor.mergeLayers(layers, into: target, inFolder: folder)
        }
    }
}

/// Makes ordinary tiles out of shapes. Not there without any.
struct ConvertButton: View {
    let editor: Editor
    let layers: Set<UUID>

    var body: some View {
        let shapes = editor.shapes(among: layers)
        if !shapes.isEmpty { Button("Convert to Tiles", systemImage: StepName.convert.symbol) { editor.convertShapes(shapes) } }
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

/// Everything that can be done with one of several parts of a layer.
struct OutlinePartMenu: View {
    let editor: Editor
    let layer: ModelLayer
    let number: Int

    var body: some View {
        FocusButton(editor: editor, item: .part(layer.id, number))
        if layer.isEditable {
            Button("Duplicate", systemImage: "plus.square.on.square") { take { $0.duplicateSelection() } }
            Button("Move to New Layer", systemImage: "square.3.layers.3d.top.filled") { take { $0.moveSelectionToNewLayer() } }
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
