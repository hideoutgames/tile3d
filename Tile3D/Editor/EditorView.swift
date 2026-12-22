import SwiftUI

/// The document window: a full screen canvas with floating tools.
struct EditorView: View {
    @State private var editor: Editor
    @State private var width: CGFloat = 1200
    @State private var showsLayers = false
    @State private var showsLibrary = false
    @State private var isSavingTemplate = false
    @State private var templateName = ""
    @State private var showsOptions = false
    @Environment(\.undoManager) private var undoManager
    @Environment(\.preferredPencilDoubleTapAction) private var pencilTap

    init(document: ProjectDocument) {
        _editor = State(initialValue: Editor(document: document))
    }

    /// Without room for everything in one row, the modes get a row of their own.
    private var isNarrow: Bool { width < 1000 }

    var body: some View {
        ZStack {
            if editor.mode == .pixel {
                PixelStage(editor: editor).ignoresSafeArea()
            } else {
                SceneCanvas(editor: editor).placesDroppedObjects(editor).ignoresSafeArea()
            }
            if editor.mode == .export, editor.export.tab == .render { PictureFrame(export: editor.export) }
            if !editor.hidesTools {
                Group {
                    modeView
                        .padding(.horizontal, Metrics.margin)
                        .padding(.bottom, Metrics.margin)
                        .padding(.top, isNarrow ? 66 : 8)
                    if !showsFlatSheet { CanvasNavigator(editor: editor).padding(Metrics.margin) }
                    if editor.mode == .model { CanvasTips(editor: editor).padding(.bottom, 84).frame(maxHeight: .infinity, alignment: .bottom) }
                }
                .transition(.opacity)
            }
        }
        // Naming something must not push the tools around.
        .ignoresSafeArea(.keyboard)
        .overlay(alignment: .top) {
            if isNarrow, !editor.hidesTools { modePicker.padding(.horizontal, 6).glassBar().padding(.top, 8) }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .overlay(alignment: .top) { CanvasLabel(editor: editor).padding(.top, isNarrow ? 70 : 12) }
        .toolbar { toolbar }
        .toolbarRole(.editor)
        .toolbarBackgroundVisibility(.hidden, for: .navigationBar)
        // A document window keeps its bar no matter what, so hiding the tools empties it.
        .navigationBarBackButtonHidden(editor.hidesTools)
        .toolbar(removing: editor.hidesTools ? .title : nil)
        .persistentSystemOverlays(editor.hidesTools ? .hidden : .automatic)
        .statusBarHidden(editor.hidesTools)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarTitleMenu {
            RenameButton()
            Button("Save as Template", systemImage: "doc.badge.plus") { isSavingTemplate = true }
        }
        .alert("Save as Template", isPresented: $isSavingTemplate) {
            TextField("Name", text: $templateName)
            Button("Cancel", role: .cancel) {}
            Button("Save") { saveTemplate() }
        }
        .onChange(of: undoManager, initial: true) { editor.undoManager = undoManager }
        .pencilPalette(editor: editor)
        .focusedSceneValue(\.editor, editor)
        .onPencilDoubleTap { _ in
            guard pencilTap != .ignore, pencilTap != .runSystemShortcut else { return }
            editor.switchEraser()
        }
    }

    private func setToolsHidden(_ isHidden: Bool) { withAnimation(.snappy(duration: 0.3)) { editor.hidesTools = isHidden } }

    private func saveTemplate() {
        do {
            try Shelf.templates.save(editor.project, name: templateName)
            editor.notice = Editor.Notice(text: "Saved", symbol: "checkmark")
        } catch {
            editor.notice = Editor.Notice(text: "Could Not Save", symbol: "exclamationmark.triangle")
        }
    }

    private var showsFlatSheet: Bool { editor.mode == .pixel && !editor.pixels.paintsOnModel }

    @ViewBuilder private var modeView: some View {
        switch editor.mode {
        case .model: ModelingView(editor: editor)
        case .pixel: PixelView(editor: editor)
        case .rig: RigView(editor: editor)
        case .animate: AnimateView(editor: editor)
        case .export: ExportView(editor: editor)
        }
    }

    private var modePicker: some View {
        Picker("Mode", selection: Bindable(editor).mode.animation(.snappy(duration: 0.25))) {
            ForEach(EditorMode.allCases) { Text($0.title).tag($0) }
        }
        .pickerStyle(.segmented)
        .frame(width: 400)
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        if editor.hidesTools {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Show Tools", systemImage: "eye") { setToolsHidden(false) }
            }
        } else {
            tools
        }
    }

    @ToolbarContentBuilder private var tools: some ToolbarContent {
        if !isNarrow {
            // The principal place belongs to the document title and its menu.
            ToolbarItem(placement: .secondaryAction) { modePicker }
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
            UndoButtons(editor: editor)
        }
        ToolbarSpacer(.fixed, placement: .topBarTrailing)
        ToolbarItemGroup(placement: .topBarTrailing) {
            Button("Layers", systemImage: "square.3.layers.3d") { showsLayers.toggle() }
                .popover(isPresented: $showsLayers) {
                    if editor.mode == .pixel { PixelLayersView(editor: editor) } else { LayersView(editor: editor) }
                }
            if editor.mode == .model {
                Button("Library", systemImage: "shippingbox") { showsLibrary.toggle() }
                    .popover(isPresented: $showsLibrary) { LibraryView(editor: editor) { showsLibrary = false } }
            }
            Button("View", systemImage: "slider.horizontal.3") { showsOptions.toggle() }
                .popover(isPresented: $showsOptions) { ViewOptions(editor: editor) { setToolsHidden(true) } }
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

/// Shows how far a drag has moved something, or what just happened.
private struct CanvasLabel: View {
    let editor: Editor

    private var dragLabel: String? { editor.mode == .pixel ? editor.pixels.dragLabel : editor.canvasController?.dragLabel }
    private var isShown: Bool { dragLabel != nil || editor.notice != nil }

    var body: some View {
        ZStack {
            if let dragLabel {
                label { Text(dragLabel).monospacedDigit() }
            } else if let notice = editor.notice {
                label { Label { Text(notice.text) } icon: { Image(systemName: notice.symbol) } }
            }
        }
        .animation(.easeOut(duration: 0.18), value: isShown)
        .allowsHitTesting(false)
        .task(id: editor.notice?.id) {
            guard let notice = editor.notice else { return }
            AccessibilityNotification.Announcement(String(localized: notice.text)).post()
            try? await Task.sleep(for: .seconds(1.1))
            if editor.notice?.id == notice.id { editor.notice = nil }
        }
    }

    private func label(@ViewBuilder content: () -> some View) -> some View {
        content()
            .font(.callout.weight(.medium))
            .padding(.horizontal, 16)
            .frame(height: 38)
            .glassEffect()
            .transition(.opacity)
    }
}
