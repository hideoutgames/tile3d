import SwiftUI

/// The document window: a full screen canvas with floating tools.
struct EditorView: View {
    @State private var editor: Editor
    @State private var showsLayers = false
    @Environment(\.undoManager) private var undoManager

    init(document: ProjectDocument) {
        _editor = State(initialValue: Editor(document: document))
    }

    var body: some View {
        ZStack {
            SceneCanvas(editor: editor)
                .ignoresSafeArea()
            modeView
                .padding(.horizontal, Metrics.margin)
                .padding(.bottom, Metrics.margin)
                .padding(.top, 8)
            CanvasNavigator(editor: editor)
                .padding(Metrics.margin)
        }
        .overlay(alignment: .top) { DragLabel(text: editor.canvasController?.dragLabel) }
        .toolbar { toolbar }
        .toolbarBackgroundVisibility(.hidden, for: .navigationBar)
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: undoManager, initial: true) { editor.undoManager = undoManager }
        .background { KeyboardShortcuts(editor: editor) }
    }

    @ViewBuilder private var modeView: some View {
        switch editor.mode {
        case .model: ModelingView(editor: editor)
        case .pixel: EmptyView()
        case .rig: RigView(editor: editor)
        case .animate: AnimateView(editor: editor)
        case .export: ExportView(editor: editor)
        }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            Picker("Mode", selection: Bindable(editor).mode.animation(.snappy(duration: 0.25))) {
                ForEach(EditorMode.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .frame(width: 400)
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
            UndoButtons(editor: editor)
        }
        ToolbarSpacer(.fixed, placement: .topBarTrailing)
        ToolbarItemGroup(placement: .topBarTrailing) {
            Button("Layers", systemImage: "square.3.layers.3d") { showsLayers.toggle() }
                .popover(isPresented: $showsLayers) { LayersView(editor: editor) }
            CanvasMenu(editor: editor)
        }
    }
}

private struct UndoButtons: View {
    let editor: Editor

    var body: some View {
        Button("Undo", systemImage: "arrow.uturn.backward") { editor.undo() }
            .disabled(!editor.canUndo)
        Button("Redo", systemImage: "arrow.uturn.forward") { editor.redo() }
            .disabled(!editor.canRedo)
    }
}

/// Grid, light and camera options.
private struct CanvasMenu: View {
    let editor: Editor
    @Bindable private var settings = CanvasSettings.shared
    @State private var isShown = false

    var body: some View {
        Button("View", systemImage: "slider.horizontal.3") { isShown.toggle() }
            .popover(isPresented: $isShown) {
                Form {
                    Section("Grid") {
                        Toggle("Show Grid", isOn: $settings.showsGrid)
                        SnapPicker(settings: settings, tileSize: editor.activeSheet?.tileSize ?? editor.project.pixelsPerUnit)
                        Toggle("Place on Whole Tiles", isOn: $settings.placesOnCells)
                        Toggle("Mirror", isOn: Bindable(editor.modeling).isMirrored)
                    }
                    Section("View") {
                        Toggle("Shading", isOn: $settings.isLit)
                        Toggle("Tile Edges", isOn: $settings.showsEdges)
                        Toggle("Perspective", isOn: Binding { !editor.camera.isOrthographic } set: { editor.camera.isOrthographic = !$0 })
                        Toggle("Joystick", isOn: $settings.showsJoystick)
                    }
                }
                .frame(width: 330, height: 484)
                .scrollBounceBehavior(.basedOnSize)
            }
    }
}

private struct SnapPicker: View {
    @Bindable var settings: CanvasSettings
    let tileSize: Int

    var body: some View {
        Toggle("Snap", isOn: Binding { settings.snapPixels > 0 } set: { settings.snapPixels = $0 ? 1 : 0 })
        if settings.snapPixels > 0 {
            Stepper(value: $settings.snapPixels, in: 1...max(tileSize, settings.snapPixels)) {
                LabeledContent("Step", value: "\(settings.snapPixels) px")
            }
        }
    }
}

/// Shows how far a drag has moved something.
private struct DragLabel: View {
    let text: String?

    var body: some View {
        ZStack {
            if let text {
                Text(text)
                    .font(.callout.weight(.medium).monospacedDigit())
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .glassEffect()
                    .transition(.opacity)
            }
        }
        .padding(.top, 12)
        .animation(.easeOut(duration: 0.15), value: text == nil)
        .allowsHitTesting(false)
    }
}

/// Shortcuts for a connected keyboard.
private struct KeyboardShortcuts: View {
    let editor: Editor

    var body: some View {
        Group {
            ForEach(Array(EditorMode.allCases.enumerated()), id: \.element) { index, mode in
                shortcut(mode.title, KeyEquivalent(Character("\(index + 1)"))) { editor.mode = mode }
            }
            if editor.mode == .model {
                Button("Delete") { editor.modeling.deleteSelection() }.keyboardShortcut(.delete, modifiers: [])
                shortcut("Duplicate", "d") { editor.modeling.duplicateSelection() }
                shortcut("Select All", "a") { editor.modeling.selectAll() }
            }
            Button("Focus") { editor.focus() }.keyboardShortcut("f", modifiers: [])
        }
        .opacity(0)
        .accessibilityHidden(true)
    }

    private func shortcut(_ title: LocalizedStringResource, _ key: KeyEquivalent, action: @escaping () -> Void) -> some View {
        Button(title, action: action).keyboardShortcut(key, modifiers: .command)
    }
}
