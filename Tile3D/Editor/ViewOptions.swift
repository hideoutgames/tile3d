import SwiftUI

/// What the canvas shows and how touches move it.
struct ViewOptions: View {
    let editor: Editor
    let offersHistory: Bool
    /// Where the bar has no room for that button. Nil when it has one.
    let hideTools: (() -> Void)?
    @Bindable private var settings = CanvasSettings.shared
    @State private var showsGestures = false
    @Environment(\.dismiss) private var dismiss

    init(editor: Editor, offersHistory: Bool, hideTools: (() -> Void)?) {
        self.editor = editor
        self.offersHistory = offersHistory
        self.hideTools = hideTools
    }

    var body: some View {
        // Only a small iPad on its side has no room for all of it.
        FittingHeight { ScrollView { content }.scrollBounceBehavior(.basedOnSize) }
            .frame(width: 340)
            .animation(.snappy(duration: 0.25), value: settings.showsJoystick)
            .sheet(isPresented: $showsGestures) {
                NavigationStack {
                    GesturesView()
                        .navigationTitle("Gestures")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar { ToolbarItem(placement: .cancellationAction) { Button(role: .close) { showsGestures = false } } }
                }
            }
    }

    private var content: some View {
        VStack(spacing: 18) {
            HStack(spacing: 10) {
                SwitchTile(title: "Grid", symbol: "grid", isOn: $settings.showsGrid)
                SwitchTile(title: "Edges", symbol: "square.split.2x2", isOn: $settings.showsEdges)
                SwitchTile(title: "Light", symbol: "sun.max", isOn: $settings.isLit)
                SwitchTile(title: "Depth", symbol: "perspective", isOn: Binding { !editor.camera.isOrthographic } set: { editor.camera.isOrthographic = !$0 })
            }
            VStack(spacing: 0) {
                row { GridSizeControl(editor: editor) }
                row { Toggle("Vertical Grid", isOn: $settings.showsVerticalGrid) }
                row { Toggle("Shadows", isOn: $settings.showsShadows) }
                row { Toggle("Night", isOn: editor.needsNight ? .constant(true) : $settings.showsNight).needs(editor.needsNight ? "Stays on while you edit lights" : nil) }
                if editor.project.sheets.contains(where: { !$0.moving.isEmpty }) { row { Toggle("Moving Tiles", isOn: $settings.movesTiles) } }
                if editor.offersCollisions { row { Toggle("Collisions", isOn: $settings.showsCollisions) } }
                if offersHistory { row { Toggle("History", isOn: $settings.showsHistory) } }
                row { Toggle("Draw with Finger", isOn: $settings.drawsWithFinger) }
                row {
                    VStack(spacing: 0) {
                        Toggle("Joystick", isOn: $settings.showsJoystick).frame(minHeight: 48)
                        // Export always has one.
                        if settings.showsJoystick || editor.mode == .export { JoystickSpeed().frame(minHeight: 44).padding(.bottom, 6) }
                    }
                }
                row(isLast: true) {
                    Button { showsGestures = true } label: {
                        HStack {
                            Text("Gestures")
                            Spacer()
                            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                        }
                        .frame(minHeight: 48)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .hoverEffect(.highlight)
                }
            }
            VStack(spacing: 10) {
                HStack(spacing: 10) {
                    action("Zoom to Fit", symbol: "arrow.up.left.and.down.right.magnifyingglass") { editor.focus() }
                    if let hideTools {
                        action("Focus Mode", symbol: FocusModeButton.symbol(isOn: false)) {
                            dismiss()
                            hideTools()
                        }
                    }
                }
                action("Reset Camera Focus", symbol: "scope") { editor.resetFocus() }
            }
        }
        .padding(20)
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

/// How large the cells of the grid are, in tiles. The buttons go to the next size that fits, and any other number can be typed.
private struct GridSizeControl: View {
    let editor: Editor

    var body: some View {
        let size = editor.exactGridSize, smaller = editor.nextGridSize(isLarger: false), larger = editor.nextGridSize(isLarger: true)
        HStack(spacing: 0) {
            Text("Grid Size")
            Spacer(minLength: 8)
            Text("\(editor.gridPixels) px").font(.callout.monospacedDigit()).foregroundStyle(.secondary).padding(.trailing, 2)
            BarButton(title: "Smaller", symbol: "minus") { if let smaller { editor.setGridSize(smaller) } }.disabled(smaller == nil)
            NumberField("Grid Size", written: Fraction.write(size), allowsFraction: true, box: CGSize(width: 76, height: 34)) {
                if let typed = Fraction.read($0) { editor.setGridSize(typed) }
            }
            BarButton(title: "Larger", symbol: "plus") { if let larger { editor.setGridSize(larger) } }.disabled(larger == nil)
        }
        .padding(.trailing, -8)
    }
}
