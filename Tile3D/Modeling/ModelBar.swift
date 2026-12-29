import SwiftUI

/// The bar along the bottom. Shows only what applies to the active tool and the selection.
struct ModelBar: View {
    let editor: Editor
    @Bindable var modeling: ModelingController
    /// Whether the choice of handles has to be in the bar, because there is no room for it in the corner.
    let showsHandles: Bool
    /// Tells how far the bar reaches from left to right.
    let measure: (ClosedRange<CGFloat>) -> Void
    @State private var room: CGSize
    @State private var reach: ClosedRange<CGFloat> = 0...0

    /// Until the bar has been measured, it can be told how wide it is going to be.
    init(editor: Editor, modeling: ModelingController, showsHandles: Bool, width: CGFloat = 0, measure: @escaping (ClosedRange<CGFloat>) -> Void) {
        (self.editor, self.modeling, self.showsHandles, self.measure) = (editor, modeling, showsHandles, measure)
        _room = State(initialValue: CGSize(width: width, height: 0))
    }

    var body: some View {
        GlassEffectContainer(spacing: SteadyBar.spacing) {
            SteadyBar {
                Group(subviews: content) { subviews in
                    ForEach(subviews) { part in
                        part.background {
                            GeometryReader {
                                let frame = $0.frame(in: .named("bar"))
                                Color.clear.preference(key: BarReach.self, value: frame.minX...frame.maxX)
                            }
                        }
                        .layoutValue(key: IsSteady.self, value: part.containerValues.isSteady)
                    }
                }
            }
            .onPreferenceChange(BarReach.self) { next in
                reach = next ?? 0...0
                measure(reach)
            }
        }
        .coordinateSpace(.named("bar"))
        .onGeometryChange(for: CGSize.self) { $0.size } action: { (room, modeling.barHeight) = ($0, $0.height) }
        .onChange(of: compassInset, initial: true) {
            withAnimation(.snappy(duration: 0.25)) { modeling.bottomInset = compassInset }
        }
    }

    @ViewBuilder private var content: some View {
        switch modeling.tool {
        case .select: SelectionBar(editor: editor, modeling: modeling, room: BarRoom(width: room.width), showsHandles: showsHandles && modeling.canChooseHandles)
        case .draw:
            HStack(spacing: 0) { SnapButton(editor: editor); ModelMirrorButton(editor: editor) }.glassBar()
            DirectionPicker(modeling: modeling)
            HeightStepper(modeling: modeling)
        case .block:
            ModelMirrorButton(editor: editor).glassBar()
            ShapeButton(editor: editor, modeling: modeling)
        case .solid(let kind):
            HStack(spacing: 0) { SnapButton(editor: editor); ModelMirrorButton(editor: editor) }.glassBar()
            ShapeButton(editor: editor, modeling: modeling)
            if kind == .plane || kind == .wall { DirectionPicker(modeling: modeling) }
            SolidBar(kind: kind, modeling: modeling)
        case .cut: HStack(spacing: 0) { SnapButton(editor: editor); ModelMirrorButton(editor: editor) }.glassBar()
        case .shade(.glow): GlowSlider(pixels: editor.pixels)
        case .shade(let style):
            ModelMirrorButton(editor: editor).glassBar()
            ShadeBar(style: style, modeling: modeling)
        case .fill, .clear: ModelMirrorButton(editor: editor).glassBar()
        case .stamp: StampBar(editor: editor, modeling: modeling)
        }
    }

    /// The compass sits in the corner and moves up when the bar needs the space.
    private var compassInset: CGFloat { reach.upperBound > room.width - 96 ? room.height + 10 : 0 }
}

/// What the bar has room for. That only depends on the window, so nothing looks different as soon as something is selected.
private struct BarRoom {
    let width: CGFloat

    /// The kinds of things to select have words and not only symbols.
    var showsWords: Bool { width >= 980 }
    /// What has no button is in the menu instead. That is where hiding everything else goes first.
    var showsIsolate: Bool { width >= 840 }
    /// More ways to select, and pulling out, which one of the handles does as well.
    var showsSelecting: Bool { width >= 796 }
    /// Words need the room of one more button in the smallest windows that have them.
    var showsNumbers: Bool { width >= (showsWords ? 1022 : 882) }
    var showsLinks: Bool { width >= (showsWords ? 1070 : 930) }
    var showsModifiers: Bool { width >= (showsWords ? 1118 : 978) }
}

private extension ContainerValues {
    /// Whether this part of the bar stays where it is while others come and go.
    @Entry var isSteady = false
}

/// Which plane new things are drawn on. Auto follows the view.
private struct DirectionPicker: View {
    let modeling: ModelingController

    var body: some View {
        GlassPicker(
            title: "Direction",
            items: [
                ToolItem(value: DrawingPlane.Direction.automatic, title: "Auto", symbol: ""),
                ToolItem(value: .floor, title: "Floor", symbol: ""),
                ToolItem(value: .front, title: "Front", symbol: ""),
                ToolItem(value: .side, title: "Side", symbol: "")
            ],
            selection: Binding { modeling.drawingPlane.direction } set: { modeling.choose($0) })
    }
}

/// How far the plane is from the middle of the world.
private struct HeightStepper: View {
    let modeling: ModelingController

    private var height: Double { Double(modeling.plane.height / modeling.tileLength) }

    private var symbol: String {
        switch modeling.plane.orientation {
        case .front: "arrow.down.left.and.arrow.up.right"
        case .side: "arrow.left.and.right"
        default: "arrow.up.and.down"
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            BarButton(title: "Move Back", symbol: "minus") { move(-1) }
            HStack(spacing: 5) {
                Image(systemName: symbol).foregroundStyle(.secondary)
                Text(height, format: .number.precision(.fractionLength(0...2))).monospacedDigit()
            }
            .font(.callout.weight(.medium))
            .frame(minWidth: 48)
            .accessibilityElement()
            .accessibilityLabel("Grid Height")
            .accessibilityValue(Text(height, format: .number.precision(.fractionLength(0...2))))
            BarButton(title: "Move Forward", symbol: "plus") { move(1) }
        }
        .buttonRepeatBehavior(.enabled)
        .glassBar()
    }

    private func move(_ steps: Float) {
        modeling.drawingPlane.move(by: steps * (modeling.placingStep > 0 ? modeling.placingStep : modeling.tileLength))
    }
}

/// Turns the shape that was just placed, and sets how round it is.
private struct SolidBar: View {
    let kind: SolidKind
    let modeling: ModelingController

    var body: some View {
        if kind.hasDirection || kind.detail != nil {
            HStack(spacing: 2) {
                if kind.hasDirection {
                    BarButton(title: "Turn", symbol: "rotate.right") { modeling.turnSolid(kind) }
                }
                if let range = kind.detail {
                    let detail = modeling.options(for: kind).detail, isSprite = kind == .sprite
                    BarButton(title: isSprite ? "Thinner" : "Fewer", symbol: "minus") { modeling.setDetail(detail - 1, of: kind) }
                        .disabled(detail <= range.lowerBound)
                    Text(isSprite ? "\(detail) px" : "\(modeling.detailCount(of: kind)) \(Text(kind.detailTitle))")
                        .font(.callout.weight(.medium).monospacedDigit())
                        .frame(minWidth: 70)
                        .contentTransition(.numericText())
                    BarButton(title: isSprite ? "Thicker" : "More", symbol: "plus") { modeling.setDetail(detail + 1, of: kind) }
                        .disabled(detail >= range.upperBound)
                }
            }
            .buttonRepeatBehavior(.enabled)
            .glassBar()
        }
    }
}

/// How strongly corners are shaded, and shading for the whole model.
private struct ShadeBar: View {
    let style: ShadeStyle
    @Bindable var modeling: ModelingController

    private var color: Binding<Color> {
        Binding { Color(cgColor: modeling.shadeColor.cgColor) } set: { modeling.shadeColor = RGBA(UIColor($0).cgColor) }
    }

    var body: some View {
        HStack(spacing: 12) {
            if style == .color {
                ColorPicker("Color", selection: color, supportsOpacity: false).labelsHidden()
            }
            Slider(value: $modeling.shadeStrength, in: 0.05...1) {
                Text("Strength")
            } minimumValueLabel: {
                Image(systemName: "circle.dotted")
            } maximumValueLabel: {
                Image(systemName: "circle.fill")
            }
            .foregroundStyle(.secondary)
            .frame(width: 200)
        }
        .padding(.horizontal, 10)
        .glassBar()

        HStack(spacing: 0) {
            BarTextButton("Bake") { modeling.bakeShading() }
            BarTextButton("Clear") { modeling.clearShading() }
                .needs(modeling.isShaded ? nil : "No shading to clear")
        }
        .glassBar()
    }
}

/// A short word that does something.
struct BarTextButton: View {
    let title: LocalizedStringResource
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    init(_ title: LocalizedStringResource, action: @escaping () -> Void) {
        self.title = title
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.callout.weight(.medium))
                .opacity(isEnabled ? 1 : 0.35)
                .padding(.horizontal, 12)
                .frame(height: 40)
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
    }
}

/// What happens to the picture of a tile when its points move.
private struct TextureMenu: View {
    @Bindable var settings: CanvasSettings

    var body: some View {
        Menu {
            Section("Texture") {
                Toggle(isOn: Binding { !settings.clipsTexture } set: { settings.clipsTexture = !$0 }) {
                    Text("Stretch")
                    Text("The picture grows with the tile")
                    Image(systemName: Self.stretch)
                }
                Toggle(isOn: Binding { settings.clipsTexture } set: { settings.clipsTexture = $0 }) {
                    Text("Clip")
                    Text("The tile shows less or more of it")
                    Image(systemName: Self.clip)
                }
            }
        } label: {
            BarSymbol(symbol: settings.clipsTexture ? Self.clip : Self.stretch, isOn: settings.clipsTexture)
        }
        .menuOrder(.fixed)
        .buttonStyle(.plain)
        .accessibilityLabel("Texture")
        .accessibilityValue(settings.clipsTexture ? "Clip" : "Stretch")
    }

    private static let stretch = "arrow.up.left.and.down.right.and.arrow.up.right.and.down.left", clip = "crop"
}

/// What to select and what to do with it.
private struct SelectionBar: View {
    let editor: Editor
    @Bindable var modeling: ModelingController
    let room: BarRoom
    let showsHandles: Bool

    var body: some View {
        let showsSelecting = room.showsSelecting || modeling.selection.isEmpty
        HStack(spacing: 0) {
            SnapButton(editor: editor)
            if modeling.elementKind != .object || modeling.editsCollision { ModelMirrorButton(editor: editor) }
            if modeling.elementKind != .object, !modeling.editsCollision { TextureMenu(settings: .shared) }
        }
        .glassBar()
        GlassPicker(
            title: "Select", items: ElementKind.allCases.map { ToolItem(value: $0, title: $0 == .object && modeling.editsCollision ? "Shapes" : $0.title, symbol: $0.symbol) },
            selection: $modeling.elementKind, usesSymbols: !room.showsWords)
            .containerValue(\.isSteady, true)
        if showsSelecting || showsHandles {
            HStack(spacing: 0) {
                if showsSelecting { selectMenu }
                if showsHandles { HandleMenu(modeling: modeling) }
            }
            .glassBar()
        }

        EditButtons(
            hasSelection: !modeling.selection.isEmpty, canCopy: modeling.canCopy, canDuplicate: modeling.canDuplicate, pasteNeeds: modeling.pasteNeeds,
            copy: modeling.copySelection, paste: modeling.paste, duplicate: modeling.duplicateSelection, delete: modeling.deleteSelection)
        if !modeling.selection.isEmpty {
            HStack(spacing: 2) {
                if room.showsSelecting, canExtrude { BarButton(title: "Extrude", symbol: "arrow.up.square") { modeling.extrude() } }
                if room.showsNumbers, modeling.numbers != nil { NumbersButton(modeling: modeling) }
                switch modeling.elementKind {
                case .face: EmptyView()
                case .object:
                    if room.showsModifiers, !modeling.takesParts { ModifierButton(modeling: modeling) }
                    if room.showsLinks, !editor.project.linkedCopies(of: linkable).isEmpty { LinkButton(editor: editor, objects: linkable) }
                    if !modeling.takesParts { BarButton(title: "Move Origin", symbol: "scope", isOn: modeling.movesOrigin) { modeling.movesOrigin.toggle() } }
                case .edge:
                    if modeling.canBridge { BarTextButton("Bridge") { modeling.bridgeSelection() } }
                    if modeling.canFill { BarTextButton("Fill") { modeling.fillSelection() } }
                    if modeling.canBevel { BarTextButton("Bevel") { modeling.bevelSelection() } }
                case .point:
                    if modeling.selection.points.count > 1 { BarTextButton("Merge") { modeling.mergeSelection() } }
                }
                if room.showsIsolate { IsolateButton(isolation: editor.isolation) }
                Group { if modeling.takesWhole { objectMenu } else { moreMenu } }
                    .showsNumbers(of: modeling, isHere: !room.showsNumbers)
                    .showsModifiers(of: modeling, isHere: !room.showsModifiers)
            }
            .glassBar()
        }
    }

    private var canExtrude: Bool { modeling.gizmo?.pulls.isEmpty == false }
    /// Layers have no links of their own, but those of their object follow everything that is done with them.
    private var linkable: Set<UUID> { modeling.selection.objects.isEmpty ? [editor.project.activeObjectID] : modeling.selection.objects }

    private var selectMenu: some View {
        Menu { waysToSelect } label: { BarSymbol(symbol: "square.dashed", isOn: modeling.selectsThrough && modeling.elementKind == .face) }
            .menuOrder(.fixed)
            .buttonStyle(.plain)
            .accessibilityLabel("Extend Selection")
    }

    @ViewBuilder private var waysToSelect: some View {
        if !modeling.selection.isEmpty, modeling.elementKind != .object {
            Section {
                Button("Connected", systemImage: "point.3.connected.trianglepath.dotted") { modeling.selectConnected() }
                if modeling.elementKind != .point {
                    Button("Loop", systemImage: "circle.dashed") { modeling.selectLoop() }
                }
                if modeling.elementKind == .face, !modeling.editsCollision {
                    Button("Flat Area", systemImage: "square.dashed.inset.filled") { modeling.selectFlatArea() }
                    Button("Same Tile", systemImage: "square.on.square") { modeling.selectSameTile() }
                    Button("Same Direction", systemImage: "arrow.up.forward") { modeling.selectSameFacing() }
                }
            }
        }
        Section {
            Button("All", systemImage: "checkmark.circle") { modeling.selectAll() }
            Button("Invert", systemImage: "circle.lefthalf.filled") { modeling.invertSelection() }
        }
        if !modeling.takesWhole, !modeling.takesParts {
            Toggle("Select Through", systemImage: "square.3.layers.3d", isOn: $modeling.selectsThrough)
        }
    }

    /// Whatever has no room for a button of its own.
    @ViewBuilder private var hiddenButtons: some View {
        Section {
            if !room.showsSelecting {
                Menu("Extend Selection", systemImage: "square.dashed") { waysToSelect }
                if canExtrude { Button("Extrude", systemImage: "arrow.up.square") { modeling.extrude() } }
            }
            if !room.showsNumbers, modeling.numbers != nil {
                Button { modeling.showsNumbers = true } label: { Label { Text(NumbersButton.title) } icon: { Image(systemName: NumbersButton.symbol) } }
            }
            if !room.showsIsolate {
                Toggle(isOn: Binding { editor.isolation.isOn } set: { _ in editor.isolation.toggle() }) { MenuItemLabel(title: "Isolate", symbol: "eye.square", needs: editor.isolation.needs) }
                    .disabled(editor.isolation.needs != nil)
            }
        }
    }

    private var objectMenu: some View {
        Menu {
            hiddenButtons
            if !modeling.selection.objects.isEmpty { UnlinkedCopyButton { modeling.duplicateWhole() } }
            if !room.showsLinks { Section { LinkItems(editor: editor, objects: linkable) } }
            if !room.showsModifiers {
                Button { modeling.showsModifiers = true } label: { Label { Text(ModifierButton.title) } icon: { Image(systemName: ModifierButton.symbol) } }
            }
            Button("Group in Folder", systemImage: "folder.badge.plus") {
                if modeling.selection.layers.isEmpty { editor.addFolder(with: modeling.selection.objects) } else { editor.addLayerFolder(with: modeling.selection.layers) }
            }
            Section {
                flipMenu { modeling.flipWhole(axis: $0) }
                MergeOverlappingButton { modeling.mergeOverlapping() }
                let layers = modeling.selection.layers.isEmpty ? editor.project.layerIDs(ofObjects: modeling.selection.objects) : modeling.selection.layers
                if editor.project.mergeable(layers).count > 1 { MergeLayersButton(editor: editor, layers: layers) }
                if modeling.selection.objects.count > 1 {
                    Button("Join", systemImage: "arrow.triangle.merge") { modeling.joinObjects() }
                }
                if !modeling.selection.layers.isEmpty {
                    Button("Move to New Object", systemImage: "cube") { modeling.moveLayerToNewObject() }
                }
            }
            Section("Origin") {
                Button("To Middle", systemImage: "dot.square") { modeling.moveOriginToMiddle() }
                Button("To Bottom", systemImage: "arrow.down.to.line") { modeling.moveOriginToBottom() }
            }
        } label: {
            BarSymbol(symbol: "ellipsis")
        }
        .menuOrder(.fixed)
        .buttonStyle(.plain)
        .accessibilityLabel("More")
    }

    private func flipMenu(_ flip: @escaping (Int) -> Void) -> some View {
        Menu("Flip", systemImage: "arrow.left.arrow.right") {
            Button("Left to Right") { flip(0) }
            Button("Top to Bottom") { flip(1) }
            Button("Front to Back") { flip(2) }
        }
    }

    private var moreMenu: some View {
        Menu {
            hiddenButtons
            if modeling.takesParts {
                flipMenu { modeling.flipSelection(axis: $0) }
            } else if modeling.elementKind == .face {
                flipMenu { modeling.flipSelection(axis: $0) }
                Button("Turn Over", systemImage: "arrow.up.arrow.down") { modeling.turnOverSelection() }
            } else {
                Button("Merge", systemImage: "arrow.triangle.merge") { modeling.mergeSelection() }
            }
            MergeOverlappingButton { modeling.mergeOverlapping() }
            if !modeling.takesParts { Button("Flatten", systemImage: "arrow.down.to.line") { modeling.flattenSelection() } }
            Button("Snap to Grid", systemImage: "grid") { modeling.snapSelection() }
            if !modeling.selection.faces.isEmpty, !modeling.editsCollision {
                Section {
                    Button("Make Solid", systemImage: Symbols.makeSolid) { modeling.makeSolid() }
                    if modeling.canTrim { Button("Trim to Shape", systemImage: "scissors") { modeling.trimToShape() } }
                }
            }
            if !modeling.selection.faces.isEmpty {
                Button("Move to New Layer", systemImage: "square.3.layers.3d.top.filled") { modeling.moveSelectionToNewLayer() }
                if !modeling.editsCollision { Button("Move to New Object", systemImage: "cube") { modeling.moveSelectionToNewObject() } }
            }
        } label: {
            BarSymbol(symbol: "ellipsis")
        }
        .menuOrder(.fixed)
        .buttonStyle(.plain)
        .accessibilityLabel("More")
    }
}
