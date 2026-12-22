import SwiftUI

/// What the canvas shows and how touches move it.
struct ViewOptions: View {
    let editor: Editor
    let hideTools: () -> Void
    @Bindable private var settings = CanvasSettings.shared
    @Environment(\.dismiss) private var dismiss

    init(editor: Editor, hideTools: @escaping () -> Void) {
        self.editor = editor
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
                if editor.mode == .model {
                    row { Toggle("Mirror", isOn: Bindable(editor.modeling).isMirrored) }
                    row { Toggle("Place on Whole Tiles", isOn: $settings.placesOnCells) }
                }
                row { Toggle("Vertical Grid", isOn: $settings.showsVerticalGrid) }
                row { Toggle("Shadows", isOn: $settings.showsShadows) }
                row { Toggle("Draw with Finger", isOn: $settings.drawsWithFinger) }
                row(isLast: true) { Toggle("Joystick", isOn: $settings.showsJoystick) }
            }
            HStack(spacing: 10) {
                action("Show All", symbol: "arrow.up.left.and.down.right.magnifyingglass") { editor.focus() }
                action("Hide Tools", symbol: "eye.slash") {
                    dismiss()
                    hideTools()
                }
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

/// A large switch with a symbol, like the ones in Control Center.
private struct SwitchTile: View {
    let title: LocalizedStringKey
    let symbol: String
    @Binding var isOn: Bool

    var body: some View {
        Button { withAnimation(.snappy(duration: 0.2)) { isOn.toggle() } } label: {
            VStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.system(size: 20, weight: .medium))
                    .symbolVariant(isOn ? .fill : .none)
                    .foregroundStyle(isOn ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .background(isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary.opacity(0.7)), in: .rect(cornerRadius: 16))
                Text(title).font(.caption).foregroundStyle(.secondary)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .accessibilityAddTraits(isOn ? [.isToggle, .isSelected] : .isToggle)
    }
}
