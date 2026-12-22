import SwiftUI

/// The parts of the model, with the topmost layer first.
struct LayersView: View {
    let editor: Editor
    @State private var renaming: UUID?
    @State private var name = ""

    var body: some View {
        PopoverPanel(title: "Layers") {
            Button("Add Layer", systemImage: "plus") { editor.addLayer() }
        } content: {
            List {
                ForEach(editor.project.layers.reversed()) { layer in
                    LayerRow(
                        name: layer.name, isActive: layer.id == editor.activeLayer?.id, isVisible: layer.isVisible, isLocked: layer.isLocked,
                        toggleVisibility: { editor.updateLayer(layer.id) { $0.isVisible.toggle() } })
                    .contentShape(.rect)
                    .onTapGesture {
                        editor.modeling.clearSelection()
                        editor.activeLayerID = layer.id
                    }
                    .contextMenu {
                        Button("Rename", systemImage: "pencil") {
                            name = layer.name
                            renaming = layer.id
                        }
                        Button("Duplicate", systemImage: "plus.square.on.square") { editor.duplicateLayer(layer.id) }
                        Button(layer.isLocked ? "Unlock" : "Lock", systemImage: layer.isLocked ? "lock.open" : "lock") {
                            editor.updateLayer(layer.id) { $0.isLocked.toggle() }
                        }
                        if editor.project.layers.count > 1 {
                            Button("Merge Down", systemImage: "arrow.down.to.line") { editor.mergeLayerDown(layer.id) }
                                .disabled(layer.id == editor.project.layers.first?.id)
                            Button("Delete", systemImage: "trash", role: .destructive) { editor.deleteLayer(layer.id) }
                        }
                    }
                    .swipeActions {
                        if editor.project.layers.count > 1 {
                            Button("Delete", systemImage: "trash", role: .destructive) { editor.deleteLayer(layer.id) }
                        }
                    }
                }
                .onMove { source, destination in editor.moveLayers(from: source, to: destination) }
            }
            .listStyle(.plain)
            .environment(\.defaultMinListRowHeight, LayerRow.height)
            .scrollBounceBehavior(.basedOnSize)
        }
        .frame(width: 300, height: min(CGFloat(editor.project.layers.count) * (LayerRow.height + 1) + 70, 460))
        .alert("Rename Layer", isPresented: Binding { renaming != nil } set: { if !$0 { renaming = nil } }) {
            TextField("Name", text: $name)
            Button("Cancel", role: .cancel) {}
            Button("Rename") {
                let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
                if let renaming, !name.isEmpty { editor.updateLayer(renaming) { $0.name = name } }
            }
        }
    }
}

/// One layer in a list, used for model layers and pixel layers.
struct LayerRow: View {
    static let height: CGFloat = 46

    let name: String
    let isActive: Bool
    let isVisible: Bool
    let isLocked: Bool
    let toggleVisibility: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Text(name)
                .fontWeight(isActive ? .semibold : .regular)
                .foregroundStyle(isActive ? AnyShapeStyle(.tint) : isVisible ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                .lineLimit(1)
            Spacer()
            if isLocked {
                Image(systemName: "lock.fill").font(.footnote).foregroundStyle(.secondary).accessibilityLabel("Locked")
            }
            Button(action: toggleVisibility) {
                Image(systemName: isVisible ? "eye" : "eye.slash")
                    .foregroundStyle(isVisible ? .secondary : .tertiary)
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 36, height: 36)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isVisible ? "Hide" : "Show")
        }
        .frame(height: LayerRow.height)
        .listRowInsets(EdgeInsets(top: 0, leading: 20, bottom: 0, trailing: 14))
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }
}

extension Editor {
    func updateLayer(_ id: UUID, _ body: (inout ModelLayer) -> Void) {
        guard let index = project.layerIndex(id) else { return }
        change { body(&$0.layers[index]) }
        modeling.clearSelection()
    }

    func addLayer() {
        let layer = ModelLayer(name: String(localized: "Layer \(project.layers.count + 1)"))
        let index = project.layerIndex(activeLayer?.id).map { $0 + 1 } ?? project.layers.count
        change { $0.layers.insert(layer, at: index) }
        modeling.clearSelection()
        activeLayerID = layer.id
    }

    func duplicateLayer(_ id: UUID) {
        guard let index = project.layerIndex(id) else { return }
        var copy = project.layers[index]
        copy.id = UUID()
        copy.name = String(localized: "\(copy.name) copy")
        change { $0.layers.insert(copy, at: index + 1) }
        modeling.clearSelection()
        activeLayerID = copy.id
    }

    func deleteLayer(_ id: UUID) {
        guard project.layers.count > 1, let index = project.layerIndex(id) else { return }
        change { project in
            project.layers.remove(at: index)
            for clip in project.clips.indices { project.clips[clip].tracks.removeAll { $0.target == .layer(id) } }
        }
        modeling.clearSelection()
        validate()
    }

    func mergeLayerDown(_ id: UUID) {
        guard let index = project.layerIndex(id), index > 0 else { return }
        let below = project.layers[index - 1].id
        change { project in
            project.layers[index - 1].mesh.append(project.layers[index].mesh)
            project.layers[index - 1].mesh.weld()
            project.layers.remove(at: index)
        }
        modeling.clearSelection()
        activeLayerID = below
    }

    /// Moves layers in the list, which shows them in reverse.
    func moveLayers(from source: IndexSet, to destination: Int) {
        change { project in
            var reversed = Array(project.layers.reversed())
            reversed.move(fromOffsets: source, toOffset: destination)
            project.layers = reversed.reversed()
        }
    }
}
