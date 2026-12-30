import SwiftUI

extension FocusedValues {
    /// The editor of the window in front.
    @Entry var editor: Editor?
    @Entry var projectName: String?
}

/// The menu bar and the shortcuts for a connected keyboard.
struct EditorCommands: Commands {
    @FocusedValue(\.editor) private var editor
    @FocusedValue(\.projectName) private var name
    @Bindable private var settings = CanvasSettings.shared
    private var isTyping: Bool { editor?.isTyping == true }
    /// Nobody could see what a command does while an earlier state is on the canvas.
    private var isLooking: Bool { editor?.history.isLooking == true }

    var body: some Commands {
        CommandGroup(replacing: .undoRedo) {
            Button("Undo", systemImage: "arrow.uturn.backward") { editor?.undo() }
                .keyboardShortcut("z")
                .disabled(editor?.canUndo != true || isTyping)
            Button("Redo", systemImage: "arrow.uturn.forward") { editor?.redo() }
                .keyboardShortcut("z", modifiers: [.command, .shift])
                .disabled(editor?.canRedo != true || isTyping)
        }
        CommandGroup(after: .importExport) {
            Button("Export Again", systemImage: ExportAgainButton.symbol) { if let name { editor?.exportAgain(name) } }
                .keyboardShortcut("e", modifiers: [.command, .shift])
                .disabled(name.flatMap { editor?.lastExport(of: $0) } == nil)
        }
        CommandGroup(after: .pasteboard) {
            Section {
                Button("Duplicate", systemImage: "plus.square.on.square") { editor?.duplicateSelection() }
                    .keyboardShortcut("d")
                    .disabled(editor?.mode != .model && editor?.mode != .level || isTyping || isLooking)
                // The menu may still be the one from before the keys of a number opened.
                Button("Delete", systemImage: "trash") { if !isTyping, !isLooking { editor?.deleteSelection() } }
                    .keyboardShortcut(.delete, modifiers: [])
                    .disabled(editor?.mode != .model && editor?.mode != .pixel && editor?.mode != .level || isTyping || isLooking)
                Toggle("Mirror", systemImage: Symbols.flipHorizontally, isOn: Binding { editor?.isMirrored ?? false } set: { editor?.isMirrored = $0 })
                    .keyboardShortcut("m", modifiers: [.command, .shift])
                    .disabled(editor?.mode != .model && editor?.mode != .pixel || isLooking)
            }
        }
        CommandGroup(before: .toolbar) {
            Section {
                ForEach(Array(EditorMode.offered.enumerated()), id: \.element) { index, mode in
                    Toggle(isOn: Binding { editor?.mode == mode } set: { if $0 { editor?.mode = mode } }) { Text(mode.title) }
                        .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")))
                }
            }
            .disabled(editor == nil || isLooking)
            Section {
                Button("Zoom to Fit", systemImage: "arrow.up.left.and.down.right.magnifyingglass") { editor?.focus() }
                    .keyboardShortcut("f", modifiers: [])
                Button("Reset Camera Focus", systemImage: "scope") { editor?.resetFocus() }
                Toggle("Focus Mode", isOn: Binding { editor?.hidesTools ?? false } set: { editor?.hidesTools = $0 })
                    .keyboardShortcut("\\")
                    .disabled(isLooking)
            }
            .disabled(editor == nil)
            Section {
                Toggle("Grid", isOn: $settings.showsGrid).keyboardShortcut("'")
                Toggle("Vertical Grid", isOn: $settings.showsVerticalGrid)
                Toggle("Edges", isOn: $settings.showsEdges)
                Toggle("Light", isOn: $settings.isLit)
                Toggle("Draw with Finger", isOn: $settings.drawsWithFinger)
                Toggle("Joystick", isOn: $settings.showsJoystick)
            }
        }
    }
}

extension Editor {
    /// Whether changes are repeated on the other side of the model, or of the flat sheet while that is in front.
    var isMirrored: Bool {
        get { mode == .pixel && !pixels.paintsOnModel ? pixels.sheetMirror.isOn : mirror.isOn }
        set { if mode == .pixel, !pixels.paintsOnModel { pixels.sheetMirror.isOn = newValue } else { mirror.isOn = newValue } }
    }

    /// Deletes whatever is selected in the current mode.
    func deleteSelection() {
        if references.selection != nil { return references.question = .removal }
        if let light = lights.adjusted { return lights.delete(light.id) }
        // Pictures have to come from somewhere, so the camera always stays.
        if pictureCamera.adjusted != nil { return }
        switch mode {
        case .model: modeling.deleteSelection()
        case .pixel: pixels.deleteSelection()
        case .level: levels.deleteSelection()
        case .rig, .animate, .export: break
        }
    }

    func duplicateSelection() { if mode == .level { levels.duplicateSelected() } else { modeling.duplicateSelection() } }
}
