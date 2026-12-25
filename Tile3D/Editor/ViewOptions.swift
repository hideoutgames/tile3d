import SwiftUI

/// What the canvas shows and how touches move it.
struct ViewOptions: View {
    let editor: Editor
    let offersHistory: Bool
    let hideTools: () -> Void
    @Bindable private var settings = CanvasSettings.shared
    @Environment(\.dismiss) private var dismiss

    init(editor: Editor, offersHistory: Bool, hideTools: @escaping () -> Void) {
        self.editor = editor
        self.offersHistory = offersHistory
        self.hideTools = hideTools
    }

    var body: some View {
        VStack(spacing: 18) {
            HStack(spacing: 10) {
                SwitchTile(title: "Grid", symbol: "grid", isOn: $settings.showsGrid)
                SwitchTile(title: "Edges", symbol: "square.split.2x2", isOn: $settings.showsEdges)
                SwitchTile(title: "Light", symbol: "sun.max", isOn: $settings.isLit)
                SwitchTile(title: "Depth", symbol: "perspective", isOn: Binding { !editor.camera.isOrthographic } set: { editor.camera.isOrthographic = !$0 })
            }
            VStack(spacing: 0) {
                row { Toggle("Vertical Grid", isOn: $settings.showsVerticalGrid) }
                row { Toggle("Shadows", isOn: $settings.showsShadows) }
                row { Toggle("Night", isOn: editor.needsNight ? .constant(true) : $settings.showsNight).needs(editor.needsNight ? "Stays on while you edit lights" : nil) }
                if editor.project.sheets.contains(where: { !$0.moving.isEmpty }) { row { Toggle("Moving Tiles", isOn: $settings.movesTiles) } }
                if editor.project.hasCollisions { row { Toggle("Collisions", isOn: $settings.showsCollisions) } }
                if offersHistory { row { Toggle("History", isOn: $settings.showsHistory) } }
                row { Toggle("Draw with Finger", isOn: $settings.drawsWithFinger) }
                row(isLast: true) { Toggle("Joystick", isOn: $settings.showsJoystick) }
            }
            VStack(spacing: 10) {
                HStack(spacing: 10) {
                    action("Zoom to Fit", symbol: "arrow.up.left.and.down.right.magnifyingglass") { editor.focus() }
                    action("Hide Tools", symbol: "eye.slash") {
                        dismiss()
                        hideTools()
                    }
                }
                action("Reset Camera Focus", symbol: "scope") { editor.resetFocus() }
            }
        }
        .padding(20)
        .frame(width: 340)
    }

    private func row(isLast: Bool = false, @ViewBuilder content: () -> some View) -> some View {
        VStack(spacing: 0) {
            content().frame(minHeight: 48)
            if !isLast { Divider() }
        }
    }

    private func action(_ title: LocalizedStringKey, symbol: String, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Label(title, systemImage: symbol)
                .font(.callout.weight(.medium))
                .frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.plain)
        .background(.quaternary.opacity(0.7), in: .capsule)
        .hoverEffect(.highlight)
    }
}
