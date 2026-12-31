import SwiftUI

/// Layers that are shapes: where new ones go, and how they become ordinary tiles.
extension Editor {
    // MARK: New ones

    /// Makes room for a new shape, which always has a layer of its own. An empty layer in hand becomes that, and otherwise a new one comes beside it.
    func addShapeLayer(named name: String) {
        if let layer = activeLayer, layer.isEditable, !layer.isCollision, layer.mesh.isEmpty, project.activeObject.isVisible, emptyFolderInHand == nil {
            guard Self.isAutomatic(layer.name) else { return }
            // Nobody has chosen a name like Layer 2, and this one says more.
            let isAlone = project.activeObject.onlyLayer?.id == layer.id, name = isAlone ? project.freeObjectName(like: name) : project.freeLayerName(like: name)
            return change { project in
                if isAlone { project.updateObject(project.activeObjectID) { $0.rename(name) } } else if let index = project.layerIndex(layer.id) { project.layers[index].name = name }
            }
        }
        addNeighbor(named: name)
    }

    /// Whether new tiles get a layer of their own, because the one in hand stays as it is: a shape, or something locked.
    var needsNeighbor: Bool {
        guard let layer = activeLayer, !layer.isCollision else { return false }
        return layer.shape != nil || layer.isLocked && layer.isVisible && project.activeObject.isVisible
    }

    /// Goes on with a layer that can take new tiles.
    func makeRoomForTiles() {
        goIntoFolder()
        guard needsNeighbor, let old = activeLayer else { return }
        addNeighbor()
        if old.isLocked, let name = activeLayer?.name { notice = Notice(text: LocalizedStringResource(stringLiteral: name), symbol: "square.3.layers.3d") }
    }

    /// Adds a layer beside the one in hand or in the folder in hand, which goes on with the same mirror.
    func addNeighbor(named name: String? = nil) {
        let old = project.activeObject
        addLayer(inFolder: heldFolder, named: name)
        if mirror.isOn, project.activeObjectID != old.id { mirror.pass(from: old, to: project.activeObject) }
    }

    private static func isAutomatic(_ name: String) -> Bool { name.split(separator: " ").last.flatMap { Int($0) }.map { name == String(localized: "Layer \($0)") } ?? false }

    // MARK: Ordinary tiles

    /// Somebody wants to change single points, edges or faces of shapes, which only ordinary tiles have.
    struct ConvertQuestion: Identifiable {
        let id = UUID()
        var layers: Set<UUID>
        /// The name of the only one.
        var name: String?
        /// What was meant to happen.
        var action: () -> Void
    }

    /// Whether the tiles of some layers can be changed one by one. For shapes, somebody has to agree first, unless they never want to be asked. The
    /// action goes on after that. Without a question, a shape becomes ordinary tiles with the first change.
    func canEditTiles(of ids: Set<UUID>, then action: @escaping () -> Void = {}) -> Bool {
        guard CanvasSettings.shared.asksToConvert, case let shapes = project.allLayers.filter({ ids.contains($0.id) && $0.shape != nil }), !shapes.isEmpty else { return true }
        // In the middle of a drag, it would come again and again.
        guard convertQuestion == nil else { return false }
        convertQuestion = ConvertQuestion(layers: Set(shapes.map(\.id)), name: shapes.count == 1 ? shapes[0].name : nil, action: action)
        return false
    }

    /// Makes ordinary tiles out of shapes, and goes on with whatever that was for.
    func convertShapes(_ ids: Set<UUID>, then action: () -> Void = {}) {
        guard project.allLayers.contains(where: { ids.contains($0.id) && $0.shape != nil }) else { return action() }
        change(.convert) { $0.convertShapes(ids) }
        notice = .converted
        action()
    }

    /// The shapes among some layers.
    func shapes(among ids: Set<UUID>) -> Set<UUID> { Set(project.allLayers.filter { ids.contains($0.id) && $0.shape != nil }.map(\.id)) }
}

extension Editor.Notice {
    static var converted: Editor.Notice { Editor.Notice(text: "Converted to tiles", symbol: StepName.convert.symbol, seconds: 1.8) }
}

/// Asks whether shapes may become ordinary tiles. It looks like any other question of the system, and has a box for never asking again.
struct ConvertQuestionView: View {
    let editor: Editor
    let question: Editor.ConvertQuestion
    @State private var neverAsks = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline)
            Text(question.layers.count == 1 ? "Then you can edit its points, edges and faces, but no longer resize it as a shape." : "Then you can edit their points, edges and faces, but no longer resize them as shapes.")
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
            Button { neverAsks.toggle() } label: {
                Label {
                    Text("Never ask again").foregroundStyle(.primary)
                } icon: {
                    Image(systemName: neverAsks ? "checkmark.square.fill" : "square").foregroundStyle(neverAsks ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary)).contentTransition(.symbolEffect(.replace))
                }
                .font(.subheadline)
                .frame(height: 44)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(neverAsks ? .isSelected : [])
            HStack(spacing: 10) {
                Button { dismiss() } label: { Text("Cancel").frame(maxWidth: .infinity) }
                    .buttonStyle(.bordered)
                    .keyboardShortcut(.cancelAction)
                Button(action: convert) { Text("Convert").frame(maxWidth: .infinity) }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            }
            .controlSize(.large)
            .buttonBorderShape(.capsule)
        }
        .padding(22)
        .frame(width: 320)
        .presentationSizing(.fitted)
    }

    private var title: LocalizedStringResource {
        if let name = question.name { "Convert “\(name)” to Tiles?" } else { "Convert \(question.layers.count) Shapes to Tiles?" }
    }

    private func convert() {
        // Only whoever agrees has decided how it should be from now on.
        if neverAsks { CanvasSettings.shared.asksToConvert = false }
        dismiss()
        editor.convertShapes(question.layers, then: question.action)
    }
}
