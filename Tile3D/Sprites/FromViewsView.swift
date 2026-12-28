import PhotosUI
import SwiftUI

/// Makes a body out of what it looks like from the front, the side and above. One of them is enough when somebody says how deep it is.
struct FromViewsView: View {
    let editor: Editor
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @State private var draft: ViewsDraft
    @State private var sheetID: UUID?
    @State private var photo: PhotosPickerItem?
    @State private var isImportingFile = false
    @State private var failed = false

    init(editor: Editor, draft: ViewsDraft? = nil) {
        self.editor = editor
        _draft = State(initialValue: draft ?? ViewsDraft(pixelsPerUnit: editor.project.pixelsPerUnit, depth: editor.bodyDepth))
        _sheetID = State(initialValue: editor.activeSheet?.id)
    }

    private var sheet: Sheet? { editor.project.sheet(sheetID ?? UUID()) ?? editor.project.sheets.first }

    var body: some View {
        NavigationStack {
            GeometryReader { space in
                let size = space.size, isWide = size.width > max(size.height, 640), width = isWide ? min(size.width * 0.42, 440) : size.width - 32
                let isNarrow = (isWide ? size.width - width - 48 : width) < 480, layout = isWide ? AnyLayout(HStackLayout(spacing: 16)) : AnyLayout(VStackLayout(spacing: 14))
                // Only a window that has no room for everything scrolls.
                let isLow = !isWide && size.height < (isNarrow ? 800 : 760)
                ScrollView {
                    layout {
                        VStack(spacing: 14) {
                            CarvingRoom(model: draft.model, side: draft.side, pixelsPerUnit: editor.project.pixelsPerUnit)
                                .clipShape(.rect(cornerRadius: 22))
                                .frame(height: isLow ? 200 : nil)
                            if !draft.model.views.isEmpty { DepthControls(draft: draft, isNarrow: isNarrow).transition(.opacity) }
                        }
                        // Beside the preview, the tiles take all the room that is left.
                        pictures(width: width, tiles: isWide ? size.height - 220 : isLow ? 140 : size.height * (draft.single == nil ? 0.34 : 0.26))
                            .frame(maxHeight: isWide ? .infinity : nil, alignment: .top)
                    }
                    .padding([.horizontal, .bottom], 16)
                    .frame(height: isLow ? nil : size.height)
                    .animation(.snappy(duration: 0.25), value: draft.single != nil)
                }
                .scrollDisabled(!isLow)
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("From Views")
            .navigationBarTitleDisplayMode(.inline)
            .navigationBarBackButtonHidden()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(role: .cancel) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(role: .confirm) {
                        editor.place(draft.model)
                        editor.bodyDepth = draft.depth.forAnyPicture
                        dismiss()
                    }
                    .disabled(draft.model.mesh.isEmpty)
                }
            }
            .fileImporter(isPresented: $isImportingFile, allowedContentTypes: [.image]) { result in
                guard let file = try? result.get() else { return }
                let access = ScopedAccess(file)
                defer { withExtendedLifetime(access) {} }
                let data = ImportFiles.read(file)
                use { data }
            }
            .onChange(of: photo) { _, item in
                guard let item else { return }
                photo = nil
                use { try? await item.loadTransferable(type: Data.self) }
            }
            .alert("The image can’t be opened.", isPresented: $failed) {}
        }
        .presentationSizing(RoomSizing())
        // A drag on the preview is not meant for the sheet, and nobody wants to lose what is there already.
        .interactiveDismissDisabled()
    }

    /// What the body is made from. `tiles` is how high the sheet with the tiles may be.
    private func pictures(width: CGFloat, tiles: CGFloat) -> some View {
        VStack(spacing: 14) {
            HStack(alignment: .top, spacing: 10) { ForEach(ViewSide.allCases) { ViewSlot(draft: draft, side: $0) } }
            sources
            if let sheet {
                let fit = SheetFit(sheet, width: width, maxHeight: max(tiles, 120))
                TileSheet(sheet: sheet, fit: fit, area: chosenTiles(of: sheet), pick: { draft.choose(tiles: sheet.tiles(chosenBy: $0), of: sheet) }, endPicking: draft.goOn)
                    .frame(height: fit.height)
                    .background(Color(uiColor: .secondarySystemGroupedBackground), in: .rect(cornerRadius: 22))
            }
        }
        .frame(width: width)
    }

    /// Where a picture for the marked side can come from, besides the tiles below.
    private var sources: some View {
        HStack(spacing: 10) {
            if editor.project.sheets.count > 1 {
                Menu {
                    Picker("Sheets", selection: Binding { sheet?.id } set: { sheetID = $0 }) { ForEach(editor.project.sheets) { Text($0.name).tag(Optional($0.id)) } }
                } label: {
                    SourceLabel(title: "Tiles", symbol: "square.grid.3x3")
                }
            }
            PhotosPicker(selection: $photo, matching: .images, preferredItemEncoding: .current) { SourceLabel(title: "Photos", symbol: "photo.on.rectangle") }
            Button { isImportingFile = true } label: { SourceLabel(title: "Files", symbol: "folder") }
            PasteControl(look: .capsule) { providers in
                guard let picture = providers.first(where: \.isPicture)?.picture else { return failed = true }
                use { await picture.value }
            }
            .id(colorScheme)
            .frame(height: 48)
            .opacity(PasteControl.hasPicture ? 1 : 0.35)
            .allowsHitTesting(PasteControl.hasPicture)
        }
        .buttonStyle(.plain)
    }

    /// Takes a picture for the side that is marked right now. Until it is there, somebody may have gone on to another one.
    private func use(_ load: @escaping () async -> Data?) {
        let side = draft.side
        Task {
            guard let picture = await LoosePicture.read(await load()) else { return failed = true }
            draft.choose(picture, for: side)
        }
    }

    /// The tiles that the marked side shows. Nothing is outlined without any.
    private func chosenTiles(of sheet: Sheet) -> PixelRect {
        guard case .tiles(let source, let area) = draft.tiles[draft.side], source.id == sheet.id else { return PixelRect(x: 0, y: 0, width: 0, height: 0) }
        return sheet.tiles(touching: area)
    }
}

/// Enough room for the preview beside the pictures, where the screen has it.
private struct RoomSizing: PresentationSizing {
    func proposedSize(for root: PresentationSizingRoot, context: PresentationSizingContext) -> ProposedViewSize { ProposedViewSize(width: 1000, height: 1000) }
}

/// How a body gets its depth that has only one picture. With more of them, it only can be smooth or not.
private struct DepthControls: View {
    @Bindable var draft: ViewsDraft
    let isNarrow: Bool

    var body: some View {
        let layout = isNarrow ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout(alignment: .top, spacing: 32))
        VStack(spacing: 14) {
            if draft.single == nil {
                Toggle("Smooth", isOn: $draft.depth.isSmooth)
            } else {
                Picker("Shape", selection: $draft.depth.kind) { ForEach(BodyDepth.Kind.allCases, id: \.self) { Text($0.title).tag($0) } }.pickerStyle(.segmented)
                layout {
                    sliders
                    switches
                }
            }
        }
        .font(.callout)
        .padding(16)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: .rect(cornerRadius: 22))
    }

    private var switches: some View {
        let layout = isNarrow ? AnyLayout(HStackLayout(spacing: 32)) : AnyLayout(VStackLayout(spacing: 12))
        return layout {
            Toggle("Smooth", isOn: $draft.depth.isSmooth).frame(height: 34)
            Toggle("Flat Back", isOn: $draft.depth.isFlatBehind).frame(height: 34)
        }
        .fixedSize(horizontal: !isNarrow, vertical: false)
    }

    private var sliders: some View {
        let size = draft.single ?? PixelSize(width: 16, height: 16), depth = draft.depth.depth ?? draft.model.depth ?? 1, reach = max(Int(draft.depth.reach(ofDepth: depth)), 1)
        return VStack(spacing: 12) {
            if let pixels = draft.pixels, let choices = draft.pixelChoices {
                AmountSlider(title: "Pixels", value: Binding { pixels } set: { draft.draw(with: $0) }, range: choices.lowerBound...min(max(pixels, 128), choices.upperBound), most: choices.upperBound)
            }
            AmountSlider(title: "Depth", value: Binding { depth } set: { draft.depth.depth = $0 }, range: 1...max(size.width, size.height, 8), most: BodyDepth.deepest)
            AmountSlider(title: "Relief", value: $draft.depth.relief, range: 0...reach)
            if draft.depth.kind == .extrude {
                AmountSlider(title: "Bevel", value: $draft.depth.bevel, range: 0...reach)
            } else {
                AmountSlider(title: "Roundness", value: $draft.depth.roundness, range: 0...100)
            }
        }
    }
}

/// A number that can be dragged or typed.
private struct AmountSlider: View {
    let title: LocalizedStringResource
    @Binding var value: Int
    let range: ClosedRange<Int>
    /// Numbers that are typed can go beyond the end of the slider. Nil when they can not.
    var most: Int?

    var body: some View {
        let limit = most ?? range.upperBound, shown = min(value, limit)
        HStack(spacing: 12) {
            Text(title).frame(width: 82, alignment: .leading)
            Slider(value: Binding { Double(min(shown, range.upperBound)) } set: { value = Int($0.rounded()) }, in: Double(range.lowerBound)...Double(range.upperBound)) { Text(title) }
                .sensoryFeedback(.selection, trigger: shown)
            NumberField(title, written: String(shown), box: CGSize(width: 54, height: 34)) { if let typed = Int($0) { value = min(max(typed, range.lowerBound), limit) } }
        }
    }
}

extension BodyDepth.Kind {
    var title: LocalizedStringResource {
        switch self {
        case .extrude: "Extrude"
        case .inflate: "Inflate"
        case .revolve: "Revolve"
        }
    }
}

/// The place for a picture from one side.
private struct ViewSlot: View {
    let draft: ViewsDraft
    let side: ViewSide

    private static let shape = RoundedRectangle(cornerRadius: 18)
    private static let paint = Color(uiColor: .secondarySystemGroupedBackground)

    var body: some View {
        let isNext = draft.side == side, picture = draft.model.picture(of: side), isCutOut = draft.model.backgrounds[side]
        Button { draft.side = side } label: {
            VStack(spacing: 6) {
                ZStack {
                    Self.shape.fill(Self.paint)
                    if let picture {
                        Image(decorative: picture.cgImage, scale: 1).interpolation(.none).resizable().scaledToFit().padding(12)
                    } else {
                        SideCube(side: side).frame(width: 38, height: 42)
                    }
                    if isNext { Self.shape.strokeBorder(.tint, lineWidth: 2.5) }
                }
                .frame(height: 96)
                HStack(spacing: 5) {
                    if picture != nil { SideCube(side: side).frame(width: 13, height: 14) }
                    Text(side.title).font(.footnote.weight(.medium))
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .accessibilityLabel(Text(side.title))
        .accessibilityAddTraits(isNext ? .isSelected : [])
        .overlay(alignment: .topTrailing) {
            if picture != nil {
                VStack(spacing: 8) {
                    knob("Remove", "xmark") { draft.remove(side) }
                    if let isCutOut {
                        knob(isCutOut ? "Keep Background" : "Remove Background", isCutOut ? "circle.rectangle.filled.pattern.diagonalline" : "circle.rectangle.dashed") { draft.switchBackground(side) }
                    }
                }
            }
        }
        .overlay(alignment: .topLeading) { if picture != nil, side != .front { knob("Turn Around", side == .side ? Symbols.flipHorizontally : "arrow.trianglehead.2.clockwise.rotate.90") { draft.turn(side) } } }
    }

    private func knob(_ title: LocalizedStringKey, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(width: 24, height: 24)
                // In a narrow window, it covers a part of the picture, which can have any color.
                .background(Self.paint.opacity(0.85), in: .circle)
                .frame(width: 44, height: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }
}

/// A cube on which one side is filled.
private struct SideCube: View {
    let side: ViewSide

    var body: some View {
        Canvas { context, size in
            func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: size.width * x, y: size.height * y) }
            let middle = point(0.5, 0.5), top = point(0.5, 0.03), right = point(0.97, 0.26), below = point(0.97, 0.74), bottom = point(0.5, 0.97), left = point(0.03, 0.26), under = point(0.03, 0.74)
            let sides: [ViewSide: [CGPoint]] = [.front: [left, middle, bottom, under], .side: [middle, right, below, bottom], .top: [top, right, middle, left]]
            for (other, corners) in sides {
                let path = Path { path in
                    path.addLines(corners)
                    path.closeSubpath()
                }
                if other == side { context.fill(path, with: .style(.tint)) }
                context.stroke(path, with: .style(.secondary), style: StrokeStyle(lineWidth: max(size.width / 26, 0.8), lineJoin: .round))
            }
        }
        .accessibilityHidden(true)
    }
}

extension ViewSide {
    var title: LocalizedStringResource {
        switch self {
        case .front: "Front"
        case .side: "Side"
        case .top: "Top"
        }
    }
}
