import PhotosUI
import SwiftUI

/// Makes a model out of a single sprite, part by part. It is a place of its own: whatever happens here stays here until somebody is done.
struct ImportStudioView: View {
    /// Sheets whose tiles can be used as well, and the one to begin with.
    let sheets: [Sheet]
    let sheetID: UUID?
    /// Takes the finished model and its name.
    let done: (Project, String) -> Void
    @State private var draft: StudioDraft
    @State private var isLeaving = false
    @State private var isDone = false
    @Environment(\.dismiss) private var dismiss

    init(sheets: [Sheet] = [], sheetID: UUID? = nil, pixelsPerUnit: Int = 16, draft: StudioDraft? = nil, done: @escaping (Project, String) -> Void) {
        (self.sheets, self.sheetID, self.done) = (sheets, sheetID, done)
        _draft = State(initialValue: draft ?? StudioDraft(pixelsPerUnit: pixelsPerUnit))
    }

    private var hasSprite: Bool { draft.sprite != nil }
    private func bar(isNarrow: Bool) -> some View {
        VStack(spacing: 12) {
            if draft.box != nil { IsometricSwitch(draft: draft).transition(.scale(scale: 0.9).combined(with: .opacity)) }
            if !isNarrow { Spacer(minLength: 0) }
            if !draft.isIsometric { PartBar(draft: draft) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
    }

    var body: some View {
        NavigationStack {
            GeometryReader { space in
                let panel = min(300, space.size.width * 0.42), isNarrow = space.size.width < 800
                ZStack {
                    // There is no width yet when the window opens.
                    StudioCanvas(draft: draft, aside: hasSprite && space.size.width > 0 ? -Float((panel + Metrics.margin) / space.size.width) : 0, showsEdges: CanvasSettings.shared.showsEdges).ignoresSafeArea()
                    if hasSprite {
                        // In a narrow window, the bar needs all of the width for itself.
                        let layout = isNarrow ? AnyLayout(VStackLayout(alignment: .trailing, spacing: Metrics.margin)) : AnyLayout(HStackLayout(alignment: .top, spacing: Metrics.margin))
                        layout {
                            if !isNarrow { bar(isNarrow: false) }
                            VStack(spacing: 12) {
                                SpritePanel(draft: draft)
                                if !draft.isIsometric { PartsPanel(draft: draft, room: space.size.height - (isNarrow ? 450 : 330)).fixedSize(horizontal: false, vertical: true).layoutPriority(1).transition(.opacity) }
                            }
                            .frame(width: panel)
                            .frame(maxHeight: .infinity, alignment: .top)
                            if isNarrow { bar(isNarrow: true).fixedSize(horizontal: false, vertical: true) }
                        }
                        .padding(.horizontal, Metrics.margin)
                        .padding(.top, 8)
                        .padding(.bottom, Metrics.margin)
                        .transition(.opacity)
                    } else {
                        SpriteChooser(sheets: sheets, width: min(488, space.size.width - Metrics.margin * 2), sheetID: sheetID) { image, sheet, name in withAnimation(.smooth(duration: 0.35)) { _ = draft.open(image, on: sheet, name: name) } }
                            .transition(.scale(scale: 0.96).combined(with: .opacity))
                    }
                }
                .frame(width: space.size.width, height: space.size.height)
            }
            // The keyboard only comes up for a name, and that has a window of its own.
            .ignoresSafeArea(.keyboard)
            .navigationTitle("Import Studio")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackgroundVisibility(.hidden, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(role: .cancel) { if draft.canUndo { isLeaving = true } else { dismiss() } }
                        // Parts that somebody has made by hand are nowhere else.
                        .confirmationDialog("Discard Changes", isPresented: $isLeaving, titleVisibility: .hidden) { Button("Discard Changes", role: .destructive) { dismiss() } }
                }
                if hasSprite {
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        Button("Undo", systemImage: "arrow.uturn.backward") { draft.undo() }.disabled(!draft.canUndo).keyboardShortcut("z")
                        Button("Redo", systemImage: "arrow.uturn.forward") { draft.redo() }.disabled(!draft.canRedo).keyboardShortcut("z", modifiers: [.command, .shift])
                    }
                    ToolbarSpacer(.fixed, placement: .topBarTrailing)
                    ToolbarItem(placement: .confirmationAction) { Button(role: .confirm, action: finish) }
                }
            }
        }
    }

    private func finish() {
        // A second tap can still arrive while the screen goes away.
        guard !isDone else { return }
        isDone = true
        Task {
            guard let project = await draft.finished() else { return isDone = false }
            done(project, draft.name)
            dismiss()
        }
    }
}

// MARK: Choosing

/// Where a sprite can come from.
private struct SpriteChooser: View {
    let sheets: [Sheet]
    let width: CGFloat
    /// Takes a picture, the sheet around it when it is a tile, and a name.
    let open: (PixelImage, PixelImage?, String) -> Void
    @State private var photo: PhotosPickerItem?
    @State private var isImportingFile = false
    @State private var failed = false
    @State private var sheetID: UUID?
    @State private var area = PixelRect(x: 0, y: 0, width: 0, height: 0)
    @Environment(\.colorScheme) private var colorScheme

    init(sheets: [Sheet], width: CGFloat, sheetID: UUID?, open: @escaping (PixelImage, PixelImage?, String) -> Void) {
        (self.sheets, self.width, self.open) = (sheets, width, open)
        _sheetID = State(initialValue: sheetID)
    }

    private var sheet: Sheet? { sheets.first { $0.id == sheetID } ?? sheets.first }

    var body: some View {
        VStack(spacing: 20) {
            Text("Choose a Sprite").font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
            HStack(spacing: 10) {
                PhotosPicker(selection: $photo, matching: .images, preferredItemEncoding: .current) { SourceLabel(title: "Photos", symbol: "photo.on.rectangle") }
                Button { isImportingFile = true } label: { SourceLabel(title: "Files", symbol: "folder") }
                PasteControl(look: .capsule) { providers in
                    guard let picture = providers.first(where: \.isPicture)?.picture else { return failed = true }
                    use(String(localized: "Sprite")) { await picture.value }
                }
                .id(colorScheme)
                .frame(height: 48)
                .opacity(ClipboardWatch.shared.hasPicture ? 1 : 0.35)
                .allowsHitTesting(ClipboardWatch.shared.hasPicture)
            }
            .buttonStyle(.plain)
            if let sheet {
                let fit = SheetFit(sheet, width: width - 48, maxHeight: 330)
                VStack(spacing: 6) {
                    if sheets.count > 1 {
                        Menu {
                            Picker("Sheets", selection: Binding { sheet.id } set: { sheetID = $0 }) { ForEach(sheets) { Text($0.name).tag($0.id) } }
                        } label: {
                            HStack(spacing: 5) {
                                Text(sheet.name)
                                Image(systemName: "chevron.up.chevron.down").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            }
                            .font(.callout.weight(.medium))
                            .frame(height: 36)
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                    TileSheet(sheet: sheet, fit: fit, area: area, pick: { area = $0 }, endPicking: {
                        let pixels = sheet.area(ofTiles: area)
                        open(sheet.composite.cropped(to: pixels), pixels == sheet.bounds ? nil : sheet.composite, sheet.name)
                    })
                    .frame(height: fit.height)
                }
            }
        }
        .padding(24)
        .frame(width: max(width, 0))
        .background(Color(uiColor: .systemGroupedBackground), in: .rect(cornerRadius: 34))
        .shadow(color: .black.opacity(0.12), radius: 30, y: 12)
        .fileImporter(isPresented: $isImportingFile, allowedContentTypes: [.image]) { result in
            guard let file = try? result.get() else { return }
            let access = ScopedAccess(file)
            defer { withExtendedLifetime(access) {} }
            let data = ImportFiles.read(file)
            use(file.deletingPathExtension().lastPathComponent) { data }
        }
        .onChange(of: photo) { _, item in
            guard let item else { return }
            photo = nil
            use(String(localized: "Sprite")) { try? await item.loadTransferable(type: Data.self) }
        }
        .alert("The image can’t be opened.", isPresented: $failed) {}
    }

    private func use(_ name: String, _ load: @escaping () async -> Data?) {
        Task {
            guard let image = await ViewsDraft.picture(in: await load()) else { return failed = true }
            open(image, nil, name)
        }
    }
}

// MARK: Panels

/// The sprite, and what a finger does on it.
private struct SpritePanel: View {
    @Bindable var draft: StudioDraft
    private var canKeepOutline: Bool { draft.sprite.map { $0.hasOutline && !(draft.isIsometric && $0.isOutlineLikely) } == true }
    private var hasOptions: Bool { !draft.isIsometric || draft.hasBackground || canKeepOutline }

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 0) {
                Text("Sprite").font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                Menu {
                    if draft.hasBackground { Toggle("Keep Background", systemImage: "circle.rectangle.filled.pattern.diagonalline", isOn: $draft.keepsBackground) }
                    if canKeepOutline { Toggle("Keep Outline", systemImage: "circle.dashed", isOn: $draft.keepsOutline) }
                    if !draft.isIsometric {
                        Section {
                            Button("Divide Again", systemImage: "puzzlepiece.extension", action: draft.divideAgain)
                            Button("Join All Parts", systemImage: "square.on.square", action: draft.joinAll).disabled(draft.recipe.parts.count < 2)
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis").font(.body.weight(.medium)).frame(width: 44, height: 46).contentShape(.rect)
                }
                .buttonStyle(.plain)
                .menuOrder(.fixed)
                .accessibilityLabel("Sprite Options")
                // A box may have nothing in there.
                .opacity(hasOptions ? 1 : 0)
                .allowsHitTesting(hasOptions)
                .accessibilityHidden(!hasOptions)
            }
            .padding(.leading, 18)
            .padding(.trailing, 4)
            .frame(height: 46)
            // Many parts leave it less room.
            PartCanvas(draft: draft).frame(maxWidth: .infinity, minHeight: 120, maxHeight: 300).padding(.horizontal, 14)
            if !draft.isIsometric {
                Picker("Tool", selection: $draft.tool) {
                    Text("Select").tag(StudioDraft.Tool.select)
                    Text("Draw").tag(StudioDraft.Tool.draw)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 14)
            }
            Color.clear.frame(height: 4)
        }
        .glassPanel()
        // Without a part in hand, there is nothing to draw.
        .onChange(of: draft.tool) { if draft.tool == .draw, draft.part == nil { draft.selection = draft.recipe.parts.first?.id } }
    }
}

/// All parts by their names.
private struct PartsPanel: View {
    let draft: StudioDraft
    /// How high all rows together may be.
    let room: CGFloat
    @State private var renaming: UUID?
    @State private var name = ""

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Text("Parts").font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                Button { withAnimation(.snappy(duration: 0.25)) { draft.addPart() } } label: {
                    Image(systemName: "plus").font(.body.weight(.medium)).frame(width: 44, height: 46).contentShape(.rect)
                }
                .buttonStyle(.plain)
                .hoverEffect(.highlight)
                .accessibilityLabel("Add Part")
            }
            .padding(.leading, 18)
            .padding(.trailing, 4)
            .frame(height: 46)
            // Few sprites have more parts than fit.
            if draft.recipe.parts.count > most {
                ScrollViewReader { scroller in
                    ScrollView { rows }
                        .frame(height: CGFloat(most) * Self.rowHeight)
                        .onChange(of: draft.selection, initial: true) { if let part = draft.selection { withAnimation(.snappy(duration: 0.25)) { scroller.scrollTo(part) } } }
                }
            } else {
                rows
            }
        }
        .glassPanel()
        .alert("Rename", isPresented: Binding { renaming != nil } set: { if !$0 { renaming = nil } }) {
            TextField("Name", text: $name)
            Button("Cancel", role: .cancel) {}
            Button("Rename") { if let renaming { draft.rename(renaming, name.trimmingCharacters(in: .whitespacesAndNewlines)) } }
        }
    }

    private static let rowHeight: CGFloat = 42
    private var most: Int { min(max(Int(room / Self.rowHeight), 2), 7) }

    private var rows: some View {
        VStack(spacing: 0) { ForEach(Array(draft.recipe.parts.enumerated()), id: \.element.id) { row($0, $1) } }.padding(.horizontal, 6).padding(.bottom, 8)
    }

    private func row(_ index: Int, _ part: StudioPart) -> some View {
        let isActive = draft.selection == part.id
        return HStack(spacing: 11) {
            Circle().fill(Color(uiColor: StudioDraft.hue(index))).frame(width: 13, height: 13)
            Text(part.name).font(.callout.weight(isActive ? .semibold : .regular)).lineLimit(1)
            Spacer(minLength: 0)
            if isActive {
                Menu {
                    Button("Rename", systemImage: "pencil") { (name, renaming) = (part.name, part.id) }
                    if draft.recipe.parts.count > 1 {
                        Menu("Join With", systemImage: "square.on.square") {
                            ForEach(draft.recipe.parts.filter { $0.id != part.id }) { other in Button(other.name) { withAnimation(.snappy(duration: 0.25)) { draft.join(part.id, with: other.id) } } }
                        }
                        Button("Delete", systemImage: "trash", role: .destructive) { withAnimation(.snappy(duration: 0.25)) { draft.remove(part.id) } }
                    }
                } label: {
                    Image(systemName: "ellipsis").font(.callout).frame(width: 40, height: 42).contentShape(.rect)
                }
                .buttonStyle(.plain)
                .menuOrder(.fixed)
                .accessibilityLabel("Part Options")
            } else {
                Text(part.shape.title).font(.footnote).foregroundStyle(.secondary).padding(.trailing, 12)
            }
        }
        .padding(.leading, 13)
        .frame(height: Self.rowHeight)
        .background { if isActive { RoundedRectangle(cornerRadius: 14).fill(.tint.opacity(0.16)) } }
        .contentShape(.rect)
        .onTapGesture { withAnimation(.snappy(duration: 0.25)) { draft.selection = isActive ? nil : part.id } }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isActive ? [.isButton, .isSelected] : .isButton)
    }
}

// MARK: Bar

extension PartShape {
    var title: LocalizedStringResource {
        switch self {
        case .block: "Block"
        case .round: "Round"
        case .soft: "Soft"
        case .flat: "Flat"
        }
    }
}

/// Comes up when a sprite looks like a box that was drawn from above at an angle, and says whether it is one.
private struct IsometricSwitch: View {
    let draft: StudioDraft

    var body: some View {
        Toggle(isOn: Binding { draft.isIsometric } set: { isOn in withAnimation(.smooth(duration: 0.3)) { draft.isIsometric = isOn } }) { Label("Isometric", systemImage: "cube") }
            .font(.callout.weight(.medium))
            .fixedSize()
            .padding(.leading, 12)
            .padding(.trailing, 4)
            .glassBar()
            .sensoryFeedback(.selection, trigger: draft.isIsometric)
    }
}

/// What the part in hand is like.
private struct PartBar: View {
    let draft: StudioDraft

    var body: some View {
        if let part = draft.part {
            GlassEffectContainer(spacing: 10) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) {
                        shapes
                        amounts(part)
                        options(part)
                    }
                    VStack(spacing: 10) {
                        HStack(spacing: 10) {
                            shapes
                            options(part)
                        }
                        amounts(part)
                    }
                    VStack(spacing: 10) {
                        shapes
                        depth(part).font(.callout.weight(.medium)).padding(.leading, 14).glassBar()
                        HStack(spacing: 10) {
                            position(part).font(.callout.weight(.medium)).padding(.leading, 14).glassBar()
                            options(part)
                        }
                    }
                }
            }
            .transition(.opacity.combined(with: .offset(y: 12)))
        } else {
            Text("Tap a part to change it")
                .font(.callout.weight(.medium))
                .padding(.horizontal, 18)
                .frame(height: 44)
                .glassEffect(.regular, in: .capsule)
                .transition(.opacity)
        }
    }

    private var shapes: some View {
        GlassPicker(
            title: "Shape", items: PartShape.allCases.map { ToolItem(value: $0, title: $0.title, symbol: "") },
            selection: Binding { draft.part?.shape ?? .block } set: { shape in draft.update { $0.shape = shape } })
    }

    private func amounts(_ part: StudioPart) -> some View {
        HStack(spacing: 14) {
            depth(part)
            Divider().frame(height: 24)
            position(part)
        }
        .font(.callout.weight(.medium))
        .padding(.leading, 14)
        .glassBar()
    }

    private func depth(_ part: StudioPart) -> some View {
        amount("Depth", part.depth, 1...max(draft.sprite.map { max($0.width, $0.height) } ?? 16, part.depth), StudioPart.deepest) { depth in draft.update { $0.depth = depth } }
    }

    private func position(_ part: StudioPart) -> some View {
        HStack(spacing: 0) {
            Text("Position").fixedSize().padding(.trailing, 4)
            BarButton(title: "Move Back", symbol: "minus") { draft.update { $0.forward -= 1 } }
            Text(part.forward, format: .number).monospacedDigit().frame(minWidth: 26).contentTransition(.numericText())
            BarButton(title: "Move Forward", symbol: "plus") { draft.update { $0.forward += 1 } }
        }
        .buttonRepeatBehavior(.enabled)
    }

    private func amount(_ title: LocalizedStringResource, _ value: Int, _ range: ClosedRange<Int>, _ most: Int, _ set: @escaping (Int) -> Void) -> some View {
        HStack(spacing: 10) {
            Text(title).fixedSize()
            Slider(value: Binding { Double(min(value, range.upperBound)) } set: { set(Int($0.rounded())) }, in: Double(range.lowerBound)...Double(max(range.upperBound, range.lowerBound + 1))) { Text(title) } onEditingChanged: { wholePull($0) { $0 ? draft.beginChange() : draft.endChange() } }
                .frame(width: 130)
                .sensoryFeedback(.selection, trigger: value)
            NumberField(title, written: String(value), box: CGSize(width: 48, height: 34), typing: { $0 ? draft.beginChange() : draft.endChange() }) { if let typed = Int($0) { set(min(max(typed, range.lowerBound), most)) } }
        }
    }

    private func options(_ part: StudioPart) -> some View {
        Menu {
            Picker("Back", selection: Binding { part.back } set: { back in draft.update { $0.back = back } }) {
                Text("Plain Back").tag(PartBack.plain)
                Text("Same as Front").tag(PartBack.same)
            }
            .pickerStyle(.inline)
            Section {
                Toggle("On Both Sides", systemImage: "square.split.2x1", isOn: Binding { part.isPaired } set: { isPaired in draft.update { $0.isPaired = isPaired } })
                if part.shape == .block || part.shape == .round { Toggle("Horizontal", systemImage: "arrow.left.and.right", isOn: Binding { part.isLying } set: { isLying in draft.update { $0.isLying = isLying } }) }
            }
        } label: {
            BarSymbol(symbol: "ellipsis")
        }
        .menuOrder(.fixed)
        .buttonStyle(.plain)
        .accessibilityLabel("More")
        .glassBar()
    }
}
