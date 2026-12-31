import SwiftUI

/// The document window: a full screen canvas with floating tools.
struct EditorView: View {
    let editor: Editor
    /// The file, for sharing.
    let share: URL
    /// Tells why the project is not saved. Nil when it is.
    let warn: (() -> Void)?
    let close: () -> Void
    @State private var barRoom = TopBarRoom()
    @State private var modePanel: CGRect?
    @Bindable private var settings = CanvasSettings.shared
    @State private var isSavingTemplate = false
    @State private var templateName = ""
    @State private var showsOptions = false
    @State private var titleField = TitleField()
    /// How far the middle of the button for Focus Mode is from the trailing edge and from the top of the window.
    @State private var focusPlace = CGSize(width: 38, height: 54)
    /// Whether that button still stands on the canvas, because the bar is on its way back.
    @State private var isBarComing = false
    @Environment(\.preferredPencilDoubleTapAction) private var pencilTap

    init(editor: Editor, share: URL, warn: (() -> Void)? = nil, close: @escaping () -> Void) {
        (self.editor, self.share, self.warn, self.close) = (editor, share, warn, close)
    }

    /// Without room for everything in one row, the modes get a row of their own.
    private var isNarrow: Bool { TopBarRoom.isNarrow(width) }
    /// The system hides the switches in a menu when they do not fit. They stand beside the modes then, which fold into a menu instead.
    private var isSmall: Bool { !barRoom.fits(switches: switchCount) }
    /// In the mode that has the most of them, so that nothing changes its place with the mode.
    private var switchCount: Int { editor.project.hasCollisions ? 6 : 5 }
    /// Whether the button for Focus Mode is always there. A tiny window only has it under View.
    private var hasFocusButton: Bool { barRoom.fits(switches: isSmall ? 0 : switchCount, buttons: 1) }
    private var width: CGFloat { barRoom.width }
    /// Whoever looks back at an earlier state has nothing in hand that could change it.
    private var isLooking: Bool { editor.history.isLooking }

    var body: some View {
        ZStack {
            ZStack {
                // Without the priority, VoiceOver would find these below every finger instead of the buttons on top of them.
                if editor.mode == .pixel {
                    // It is there at once, below the model that fades out, because views that fade in take no touches yet.
                    PixelStage(editor: editor).ignoresSafeArea().accessibilitySortPriority(1).transition(.asymmetric(insertion: .identity, removal: .opacity))
                } else if editor.mode == .level {
                    LevelStage(editor: editor).placesDroppedObjects(editor).ignoresSafeArea().accessibilitySortPriority(1).transition(.asymmetric(insertion: .identity, removal: .opacity))
                } else {
                    SceneCanvas(editor: editor).placesDroppedObjects(editor).ignoresSafeArea().accessibilitySortPriority(1).zIndex(1)
                }
            }
            if editor.mode == .export, editor.export.isFraming { PictureFrame(export: editor.export).goesAway(while: isLooking) }
            ReferenceCards(editor: editor).goesAway(while: isLooking)
            if !editor.hidesTools {
                Group {
                    modeView
                        .padding(.horizontal, Metrics.margin)
                        .padding(.bottom, Metrics.margin)
                        .padding(.top, isNarrow ? 66 : 8)
                        .backgroundPreferenceValue(ModePanelFrame.self) { frame in ValueWatch(value: frame) { modePanel = $0 } }
                        .goesAway(while: isLooking)
                        .overlayPreferenceValue(JoystickPlace.self) { CanvasJoystick(editor: editor, place: $0) }
                    if !showsFlatSheet { CanvasNavigator(editor: editor, panel: editor.hasModePanel ? modePanel : nil).padding(Metrics.margin) }
                    SidePanels(editor: editor, modePanel: editor.hasModePanel ? modePanel : nil)
                        .padding(.horizontal, Metrics.margin)
                        .padding(.top, (isNarrow ? 66 : 8) + editor.panelInset)
                        .padding(.bottom, panelsBottom)
                    TopBars(editor: editor)
                        .padding(.top, isNarrow ? 66 : 8)
                        .offset(x: editor.noteShift)
                        .frame(maxHeight: .infinity, alignment: .top)
                        .goesAway(while: isLooking)
                    if editor.mode == .model { CanvasTips(editor: editor).padding(.bottom, tipsBottom).frame(maxHeight: .infinity, alignment: .bottom).goesAway(while: isLooking) }
                    LookBar(history: editor.history).padding(Metrics.margin).frame(maxHeight: .infinity, alignment: .bottom)
                }
                .animation(.snappy(duration: 0.25), value: editor.panelInset)
                .transition(.opacity)
            }
            ReferenceControls(editor: editor)
            LightControls(editor: editor)
            CameraControls(editor: editor)
        }
        .backgroundPreferenceValue(CanvasCover.self) { cover in
            ValueWatch(value: cover) { (editor.references.layout.covers, editor.references.bars) = ($0.panels, $0.bars) }
        }
        .overlay(alignment: .top) {
            Group {
                if isSmall, !editor.hidesTools {
                    HStack {
                        modeMenu
                        Spacer()
                        panelSwitches(height: 50)
                    }
                    .padding([.top, .horizontal], 8)
                } else if isNarrow, !editor.hidesTools {
                    modePicker.padding(.top, 8)
                }
            }
            .goesAway(while: isLooking)
        }
        .onGeometryChange(for: TopBarRoom.self) { TopBarRoom(width: $0.size.width, controls: $0.containerCornerInsets.topLeading.width) } action: { barRoom = $0 }
        .background { KeyboardGuard { editor.keyboardEdge = $0 } }
        .background { TypingDetector(inWindow: true) { editor.typesText = $0 } }
        .background { TitleField.Finder(field: titleField) }
        .background { NightLook(isDark: editor.isInTheDark) }
        .overlay(alignment: .top) { CanvasLabel(editor: editor).padding(.top, (isNarrow ? 70 : 12) + editor.topInset) }
        .overlay { loneFocusButton }
        .task(id: editor.hidesTools) {
            guard !editor.hidesTools else { return isBarComing = true }
            try? await Task.sleep(for: .milliseconds(450))
            if !Task.isCancelled { isBarComing = false }
        }
        .toolbar { toolbar }
        // Without the status bar above it, the bar would move up, and with it the button that somebody has just tapped.
        .toolbarVisibility(editor.hidesTools ? .hidden : .automatic, for: .navigationBar)
        .toolbarRole(.editor)
        .toolbarBackgroundVisibility(.hidden, for: .navigationBar)
        .toolbar(removing: editor.hidesTools ? .title : nil)
        // The one that the system adds cannot be hidden together with the tools.
        .navigationBarBackButtonHidden()
        .persistentSystemOverlays(editor.hidesTools ? .hidden : .automatic)
        .statusBarHidden(editor.hidesTools)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarTitleMenu {
            // The button of the system has no icon in this menu.
            Button("Rename", systemImage: "pencil", action: titleField.open)
            ShareLink(item: share)
            if let place = repeatablePlace {
                Button { editor.exportAgain(name) } label: {
                    Text("Export Again")
                    Text(place)
                    Image(systemName: ExportAgainButton.symbol)
                }
            }
            Button("Save as Template", systemImage: "doc.badge.plus") { isSavingTemplate = true }
        }
        .sheet(item: Binding { editor.convertQuestion } set: { editor.convertQuestion = $0 }) { ConvertQuestionView(editor: editor, question: $0).id($0.id) }
        .alert("Save as Template", isPresented: $isSavingTemplate) {
            TextField("Name", text: $templateName)
            Button("Cancel", role: .cancel) {}
            Button("Save") { saveTemplate() }
        }
        .showsLibraryReports { editor.canvasFingers > 0 }
        .modifier(FileFollowing(editor: editor))
        .environment(\.explain, Explanation(editor: editor))
        .tells(Bindable(editor).problem)
        .asksToReplace(editor.repeatedExport)
        .asksToReplace(editor.export)
        .pencilPalette(editor: editor)
        .onPencilDoubleTap { _ in
            guard !isLooking, pencilTap != .ignore, pencilTap != .runSystemShortcut else { return }
            editor.switchEraser()
        }
    }

    private var name: String { share.deletingPathExtension().lastPathComponent }
    /// The folder that one tap exports into again.
    private var repeatablePlace: String? { editor.lastExport(of: name) == nil ? nil : ExportPlaces.shared.place(editor.exportPlace)?.name }

    private func setToolsHidden(_ isHidden: Bool) { withAnimation(.snappy(duration: 0.3)) { editor.hidesTools = isHidden } }

    /// Whether the button for Focus Mode stands on the canvas, and not in the bar.
    private var standsAlone: Bool { editor.hidesTools || isBarComing }

    /// All that is left in Focus Mode. It takes the place of the button in the bar, so a second tap at the same place brings everything back.
    private var loneFocusButton: some View {
        GeometryReader { geometry in
            FocusModeButton(isOn: editor.hidesTools) { setToolsHidden(!editor.hidesTools) }.position(x: geometry.size.width - focusPlace.width, y: focusPlace.height)
        }
        .ignoresSafeArea()
        // It is always there, because glass takes a moment to appear.
        .opacity(standsAlone ? 1 : 0)
        .animation(nil, value: standsAlone)
        .allowsHitTesting(standsAlone)
        .accessibilityHidden(!standsAlone)
    }

    private func saveTemplate() {
        let project = editor.project, name = templateName
        Task {
            do {
                try await Shelf.templates.save(project, name: name)
                editor.notice = Editor.Notice(text: "Saved", symbol: "checkmark")
            } catch {
                editor.problem = Editor.Problem(title: "The template can’t be saved.", error)
            }
        }
    }

    /// Side panels end above the view compass, or above the small picture in Pixel mode. In a narrow window that one makes room for a bar.
    private var panelsBottom: CGFloat {
        guard editor.mode == .pixel || editor.mode == .level else { return 116 + (editor.canvasController?.bottomInset ?? 0) }
        return PixelStage.cornerSize.height + (PixelStage.isNarrow(width) ? PixelStage.barHeight : 0) + Metrics.margin + 12
    }

    /// Tips stay above the bar, and above the compass and the joystick as well when the window is so small that they would reach them.
    private var tipsBottom: CGFloat {
        let count = editor.modeling.selectionCount == nil ? 0 : SelectionCount.height
        let bottom = editor.modeling.barHeight + 34 + count + (editor.modeling.bottomInset > 0 && width < 500 ? 96 : 0)
        return settings.showsJoystick && width < 640 ? max(bottom, Metrics.margin + 2 * ToolColumnLayout.row + ToolColumnLayout.room) : bottom
    }

    /// The compass has nothing to turn there.
    private var showsFlatSheet: Bool { editor.mode == .pixel && !editor.pixels.paintsOnModel || editor.mode == .level && editor.levels.isMapInFront }

    @ViewBuilder private var modeView: some View {
        switch editor.mode {
        case .model: ModelingView(editor: editor)
        case .level: LevelView(editor: editor)
        case .pixel: PixelView(editor: editor)
        case .rig: RigView(editor: editor)
        case .animate: AnimateView(editor: editor)
        case .export: ExportView(editor: editor, name: name)
        }
    }

    private var modePicker: some View {
        GlassPicker(
            title: "Mode", items: EditorMode.offered.map { ToolItem(value: $0, title: $0.title, symbol: "") },
            selection: Bindable(editor).mode, height: isNarrow ? 50 : 44)
    }

    private var modeMenu: some View {
        Menu {
            Picker("Mode", selection: Bindable(editor).mode) {
                ForEach(EditorMode.offered, id: \.self) { Text($0.title).tag($0) }
            }
        } label: {
            HStack(spacing: 6) {
                Text(editor.mode.title).foregroundStyle(.tint)
                Image(systemName: "chevron.up.chevron.down").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            }
            .font(.callout.weight(.medium))
            .padding(.leading, 18)
            .padding(.trailing, 14)
            .frame(height: 50)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .capsule)
        .coversCanvas()
        .accessibilityLabel("Mode")
        .accessibilityValue(Text(editor.mode.title))
    }

    /// The system fills the switches in its own bar with solid circles. These look like the mode picker beside them.
    private func panelSwitches(height: CGFloat = 44) -> some View {
        HStack(spacing: 2) {
            Toggle(editor.mode == .pixel ? "Layers" : "Scene", systemImage: "square.3.layers.3d", isOn: $settings.showsLayers)
            if editor.mode == .model || editor.mode == .level {
                Toggle("Library", systemImage: "shippingbox", isOn: $settings.showsLibrary)
            }
            // The bar of a small window has no room for it.
            if !isSmall { Toggle("History", systemImage: "clock.arrow.trianglehead.counterclockwise.rotate.90", isOn: $settings.showsHistory) }
            if editor.mode == .rig || editor.mode == .animate, editor.project.hasRig {
                Toggle("Bones", systemImage: "point.3.connected.trianglepath.dotted", isOn: $settings.showsBones)
            }
            if editor.offersCollisions {
                Toggle("Collisions", systemImage: "cube.transparent", isOn: $settings.showsCollisions)
                    .onChange(of: settings.showsCollisions) { if !settings.showsCollisions { editor.leaveCollision() } }
            }
            if editor.references.isAllowed { ReferenceSwitch(references: editor.references) }
            Toggle("View", systemImage: "slider.horizontal.3", isOn: $showsOptions)
                .popover(isPresented: $showsOptions, arrowEdge: .top) {
                    ViewOptions(editor: editor, offersHistory: isSmall, hideTools: hasFocusButton ? nil : { setToolsHidden(true) }).presentationCompactAdaptation(.popover)
                }
        }
        .toggleStyle(BarToggleStyle(height: height))
        .padding(.horizontal, 5)
        .glassEffect(.regular.interactive(), in: .capsule)
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button("Projects", systemImage: "chevron.backward", action: close)
        }
        if let warn {
            ToolbarItem(placement: .topBarLeading) {
                Button("Not Saved", systemImage: "exclamationmark.triangle.fill", action: warn).tint(.orange)
            }
        }
        tools
        if hasFocusButton {
            ToolbarSpacer(.fixed, placement: .topBarTrailing)
            ToolbarItem(placement: .topBarTrailing) {
                FocusModeButton(isOn: false) { setToolsHidden(true) }
                    .disabled(isLooking)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { place in
                        if !standsAlone { focusPlace = CGSize(width: width - place.midX, height: place.midY) }
                    }
                    // Nobody should see two of them while the bar moves.
                    .opacity(standsAlone ? 0 : 1)
                    .animation(nil, value: standsAlone)
                    .accessibilityHidden(standsAlone)
            }
            .sharedBackgroundVisibility(.hidden)
        }
    }

    @ToolbarContentBuilder private var tools: some ToolbarContent {
        if !isNarrow {
            // The principal place belongs to the document title and its menu.
            ToolbarItem(placement: .secondaryAction) { modePicker.disabled(isLooking) }
                .sharedBackgroundVisibility(.hidden)
        }
        // The Export mode has a larger one. In a narrow window it is only in the menu beside the name.
        if repeatablePlace != nil, barRoom.fits(switches: switchCount, buttons: 2), editor.mode != .export {
            ToolbarItem(placement: .topBarTrailing) { ExportAgainButton(editor: editor, name: name).disabled(isLooking) }
            ToolbarSpacer(.fixed, placement: .topBarTrailing)
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
            UndoButtons(editor: editor)
        }
        if !isSmall {
            ToolbarSpacer(.fixed, placement: .topBarTrailing)
            ToolbarItem(placement: .topBarTrailing) { panelSwitches().disabled(isLooking) }
                .sharedBackgroundVisibility(.hidden)
        }
    }
}

/// What fits into the bar of the system at the top.
nonisolated struct TopBarRoom: Equatable {
    var width: CGFloat = 1200
    /// The part that belongs to the controls of a window. There are none in full screen.
    var controls: CGFloat = 0

    /// Whether the modes need a row of their own.
    static func isNarrow(_ width: CGFloat) -> Bool { width < 1060 }

    /// Whether all of that fits beside the way back, Undo, Redo and a name that can still be read, and the modes when they are in the same row.
    func fits(switches: Int, buttons: Int = 0) -> Bool {
        width >= controls + 362 + 48 * CGFloat(switches) + 60 * CGFloat(buttons) + (Self.isNarrow(width) ? 0 : 357)
    }
}

/// Hides everything but the canvas and itself, and brings it back.
struct FocusModeButton: View {
    let isOn: Bool
    let action: () -> Void

    static func symbol(isOn: Bool) -> String { isOn ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right" }

    var body: some View {
        Button(action: action) {
            Image(systemName: Self.symbol(isOn: isOn))
                .font(.system(size: 17, weight: .medium))
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 44, height: 44)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .circle)
        .hoverEffect(.highlight)
        .accessibilityLabel("Focus Mode")
        .accessibilityAddTraits(isOn ? .isSelected : [])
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

    private var dragLabel: String? { editor.references.dragLabel ?? editor.lights.dragLabel ?? editor.pictureCamera.dragLabel ?? (editor.mode == .pixel ? editor.pixels.dragLabel : editor.canvasController?.dragLabel) }
    private var isShown: Bool { dragLabel != nil || editor.notice != nil }

    var body: some View {
        ZStack {
            if let dragLabel {
                label { Text(dragLabel).monospacedDigit() }.offset(x: editor.noteShift)
            } else if let notice = editor.notice {
                let text = Label { Text(notice.text) } icon: { Image(systemName: notice.symbol) }
                // A long one gets a second line.
                ViewThatFits(in: .horizontal) {
                    label { text.fixedSize() }.offset(x: editor.noteShift)
                    label { text }.offset(x: editor.longNote.shift)
                }
                .frame(maxWidth: editor.longNote.width)
                .padding(.top, editor.noteInset)
            }
        }
        .animation(.easeOut(duration: 0.18), value: isShown)
        .allowsHitTesting(false)
        .task(id: editor.notice?.id) {
            guard let notice = editor.notice else { return }
            AccessibilityNotification.Announcement(String(localized: notice.text)).post()
            try? await Task.sleep(for: .seconds(notice.seconds))
            if editor.notice?.id == notice.id { editor.notice = nil }
        }
    }

    private func label(@ViewBuilder content: () -> some View) -> some View {
        content()
            .font(.callout.weight(.medium))
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .frame(minHeight: 38)
            .glassEffect(in: .rect(cornerRadius: 19))
            .transition(.opacity)
    }
}
