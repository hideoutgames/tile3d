import SwiftUI

/// Modifiers of whole objects and layers. They only change what everybody sees, and the tiles that people work on stay as they are.
extension Editor {
    /// Those of some layers that can have modifiers.
    func modifiable(_ ids: Set<UUID>) -> [ModelLayer] { project.objects.flatMap(\.layers).filter { ids.contains($0.id) && $0.canBeModified && !$0.mesh.isEmpty } }

    /// Changes the modifiers of several layers at once.
    func modify(_ ids: Set<UUID>, _ body: (inout Modifiers) -> Void) {
        let chosen = Set(modifiable(ids).map(\.id))
        change(.modifiers) { project in
            for object in project.objects.indices {
                for layer in project.objects[object].layers.indices where chosen.contains(project.objects[object].layers[layer].id) {
                    var modifiers = project.objects[object].layers[layer].modifiers ?? Modifiers()
                    body(&modifiers)
                    project.objects[object].layers[layer].modifiers = modifiers.isEmpty ? nil : modifiers
                }
            }
        }
    }

    /// Makes ordinary tiles out of what the modifiers have done to the shape.
    func applyModifiers(_ ids: Set<UUID>) {
        let chosen = modifiable(ids).filter { $0.modifiers?.changesShape == true }
        guard !chosen.isEmpty else { return }
        change(StepName("Apply Modifiers", "wrench.adjustable")) { project in for layer in chosen { project.applyModifiers(ofLayer: layer.id) } }
    }
}

extension ModelingController {
    /// The layers that belong to what is selected as a whole, with everything that follows them.
    var modifiedLayers: Set<UUID> {
        let project = editor.project
        if !selection.objects.isEmpty { return project.layerIDs(ofObjects: selection.objects) }
        return selection.layers.reduce(into: selection.layers) { $0.formUnion(project.followers(ofLayer: $1)) }
    }
}

/// Shows whether the selection has modifiers, and opens the panel for them.
struct ModifierButton: View {
    let modeling: ModelingController

    static let title: LocalizedStringResource = "Modifiers", symbol = "wrench.adjustable"

    var body: some View {
        let isOn = modeling.editor.modifiable(modeling.modifiedLayers).contains(where: \.isModified)
        BarButton(title: Self.title, symbol: Self.symbol, isOn: isOn) { modeling.showsModifiers = true }.showsModifiers(of: modeling)
    }
}

extension View {
    /// Opens the panel with the modifiers here when somebody asks for it. There is only one such place at a time.
    func showsModifiers(of modeling: ModelingController, isHere: Bool = true) -> some View {
        popover(isPresented: Binding { isHere && modeling.showsModifiers } set: { if isHere { modeling.showsModifiers = $0 } }) {
            ModifierPanel(editor: modeling.editor, layers: modeling.modifiedLayers).presentationCompactAdaptation(.popover)
        }
    }
}

/// How smooth and how round something looks. Every change shows on the model at once.
struct ModifierPanel: View {
    let editor: Editor
    let layers: Set<UUID>

    private var modifiers: Modifiers { editor.modifiable(layers).lazy.compactMap(\.modifiers).first ?? Modifiers() }

    private func value(_ path: WritableKeyPath<Modifiers, Int>) -> Binding<Int> {
        Binding { modifiers[keyPath: path] } set: { next in if next != modifiers[keyPath: path] { editor.modify(layers) { $0[keyPath: path] = next } } }
    }

    /// The whole way of a finger is one step.
    private func edit(_ isEditing: Bool) { if isEditing { editor.beginChange(.modifiers) } else { editor.endChange() } }

    var body: some View {
        let modifiers = modifiers
        VStack(spacing: 10) {
            AmountSlider(title: "Smooth", value: value(\.smooth), range: Modifiers.angles, editing: edit)
            AmountSlider(title: "Bevel", value: value(\.bevel), range: Modifiers.bevels, editing: edit)
            // It always keeps its place, or everything would move away from the finger that pulls the bevel.
            AmountSlider(title: "Segments", value: value(\.segments), range: Modifiers.segmentCounts, editing: edit)
                .disabled(modifiers.bevel == 0)
                .opacity(modifiers.bevel == 0 ? 0.4 : 1)
            AmountSlider(title: "Round", value: value(\.rounds), range: Modifiers.roundCounts, editing: edit)
            Button { editor.applyModifiers(layers) } label: { Text("Apply").fontWeight(.medium).frame(maxWidth: .infinity) }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .controlSize(.large)
                .disabled(!modifiers.changesShape)
                .accessibilityHint("Makes ordinary tiles out of the shape")
                .padding(.top, 6)
        }
        .padding(20)
        .frame(width: 380)
    }
}
