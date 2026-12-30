import SwiftUI

extension ModelingController {
    /// How much is selected, in the words of the bar below. Nil when nothing is.
    var selectionCount: LocalizedStringResource? {
        guard tool == .select, !selection.isEmpty else { return nil }
        switch elementKind {
        case .point: return selection.points.count == 1 ? "1 Point" : "\(selection.points.count) Points"
        case .edge: return selection.edges.count == 1 ? "1 Edge" : "\(selection.edges.count) Edges"
        case .face: return selection.faces.count == 1 ? "1 Face" : "\(selection.faces.count) Faces"
        case .object:
            guard takesParts else {
                let layers = selectedLayerCount
                return layers == 1 ? "1 Layer" : "\(layers) Layers"
            }
            let parts = editor.activeLayer.map(editor.parts(of:))?.count { $0.first.map(selection.faces.contains) ?? false } ?? 0
            if editsCollision { return parts == 1 ? "1 Shape" : "\(parts) Shapes" }
            return parts == 1 ? "1 Part" : "\(parts) Parts"
        }
    }

    /// Everything in a folder counts, but not the folder, and no collision that comes along with the layer it belongs to.
    private var selectedLayerCount: Int {
        let project = editor.project, ids = project.layers(of: selection), layers = project.allLayers.filter { ids.contains($0.id) && !$0.isFolder }
        return max(layers.count { !$0.isCollision }, layers.isEmpty ? 0 : 1)
    }
}

/// Tells how much is selected. It takes no touches, so that nothing below it is out of reach.
struct SelectionCount: View {
    let text: LocalizedStringResource

    static let height: CGFloat = 30
    /// From the bar below it.
    static let gap: CGFloat = 8

    var body: some View {
        Text(text)
            .font(.subheadline.weight(.semibold).monospacedDigit())
            .contentTransition(.numericText())
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 13)
            .frame(height: Self.height)
            .glassEffect(in: .capsule)
            .allowsHitTesting(false)
    }
}
