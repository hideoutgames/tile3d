import SwiftUI

/// The bar along the bottom. Shows only what applies to the active tool and the selection.
struct ModelBar: View {
    let editor: Editor
    @Bindable var modeling: ModelingController
    /// Where the handles stand. Nil when they have to be in the bar, because there is no room for them in the corner.
    let handles: HandleBar.Place?
    @State private var room: CGSize
    /// How long the button of the grid is, which has the size of the grid in it.
    @State private var grid: CGFloat
    /// From where to where the bar reaches.
    @State private var reach: ClosedRange<CGFloat> = 0...0
    /// The middle of the kinds of things to select.
    @State private var kinds: CGFloat = 0

    /// Until the bar has been measured, it can be told how wide it is going to be.
    init(editor: Editor, modeling: ModelingController, handles: HandleBar.Place?, width: CGFloat = 0, grid: CGFloat = 88) {
        (self.editor, self.modeling, self.handles) = (editor, modeling, handles)
        _room = State(initialValue: CGSize(width: width, height: 0))
        _grid = State(initialValue: grid)
    }

    /// What the handles take from the bar, whether they are there right now or not, so that it does not jump when they come.
    private var leading: CGFloat { modeling.tool == .select && handles?.lift == 0 ? HandleBar.room : 0 }
    private var barRoom: BarRoom { BarRoom(width: room.width, leading: leading, grid: grid, holdsHandles: handles == nil) }

    var body: some View {
        GlassEffectContainer(spacing: SteadyBar.spacing) {
            SteadyBar(leading: leading, before: modeling.tool == .select ? barRoom.before : 0) {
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
            .onPreferenceChange(BarReach.self) { reach = $0 ?? 0...0 }
        }
        .coordinateSpace(.named("bar"))
        .overlay {
            if let count = modeling.selectionCount {
                SelectionCount(text: count).position(x: kinds, y: -SelectionCount.gap - SelectionCount.height / 2).transition(.opacity)
            }
        }
        .animation(.snappy(duration: 0.2), value: modeling.selectionCount.map { String(localized: $0) })
        .onGeometryChange(for: CGSize.self) { $0.size } action: { (room, modeling.barHeight) = ($0, $0.height) }
        .onChange(of: compassInset, initial: true) {
            withAnimation(.snappy(duration: 0.25)) { modeling.bottomInset = compassInset }
        }
    }

    @ViewBuilder private var content: some View {
        switch modeling.tool {
        case .select:
            SelectionBar(editor: editor, modeling: modeling, room: barRoom, showsHandles: handles == nil && modeling.numbers != nil, grid: $grid, middle: $kinds)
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
            if modeling.makesShapeLayers, modeling.draft != nil, let layer = editor.activeLayer?.id { BarTextButton("Convert to Tiles") { editor.convertShapes([layer]) }.glassBar() }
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

/// What the bar has room for beside the handles. First comes what people need all the time, and the more room there is, the more gets a place of its
/// own. Everything else is in the menu at the end. This only depends on the window, so nothing looks different and the kinds of things to select
/// stand still when something is selected. All sizes are measured.
nonisolated struct BarRoom {
    /// The most important first.
    enum Part: CaseIterable {
        /// What happens to the picture of a tile.
        case texture
        /// Copy and Paste.
        case clipboard
        /// More ways to select.
        case selecting
        /// The kinds of things to select have words and not only symbols.
        case words
    }

    private(set) var parts: Set<Part> = []
    /// The longest that stands before the kinds of things to select: the grid, the mirror and the texture.
    let before: CGFloat
    /// What is left for buttons before the menu.
    let tools: CGFloat

    /// The shortest bar with the longest usual name for a grid: that, the mirror, the kinds of things as symbols, Duplicate, Delete and the menu.
    static let least: CGFloat = 124 + 52 + 12 + 191 + 12 + 94 + 12 + 52

    init(width: CGFloat, leading: CGFloat = 0, grid: CGFloat, holdsHandles: Bool = false) {
        func before(_ parts: Set<Part>) -> CGFloat { grid + (parts.contains(.texture) ? 92 : 52) }
        func rest(_ parts: Set<Part>) -> CGFloat {
            let picker: CGFloat = parts.contains(.words) ? 322 : 191, place = SteadyBar.place(of: picker, in: width, leading: leading, before: before(parts))
            let actions: CGFloat = (parts.contains(.clipboard) ? 178 : 94) + (parts.contains(.selecting) ? 64 : 0) + (holdsHandles ? 64 : 0)
            return width - place - picker - actions - 52 - 2 * SteadyBar.spacing
        }
        // Nothing comes before something more important.
        for part in Part.allCases {
            guard rest(parts.union([part])) >= 0 else { break }
            parts.insert(part)
        }
        (self.before, tools) = (before(parts), rest(parts))
    }
}

/// What can be done with a selection, in the order of the bar.
private enum BarTool: CaseIterable {
    case extrude, divide, bridge, fill, bevel, merge, paint, modifiers, links, origin, isolate

    /// Extrude has a word instead of its symbol where there is room for it.
    static let extrudeWord: CGFloat = 84

    /// With the space to the next one.
    var width: CGFloat {
        switch self {
        case .divide: 73
        case .bridge: 75
        case .fill: 47
        case .bevel: 67
        case .merge: 74
        case .extrude, .paint, .modifiers, .links, .origin, .isolate: 42
        }
    }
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
    let isOn: Bool
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    init(_ title: LocalizedStringResource, isOn: Bool = false, action: @escaping () -> Void) {
        (self.title, self.isOn, self.action) = (title, isOn, action)
    }

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.callout.weight(.medium))
                .foregroundStyle(isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                .opacity(isEnabled ? 1 : 0.35)
                .padding(.horizontal, 12)
                .frame(height: 40)
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// What happens to the picture of a tile when its points move.
private struct TextureMenu: View {
    let settings: CanvasSettings

    var body: some View {
        Menu { Section("Texture") { TextureChoices(settings: settings) } } label: { BarSymbol(symbol: TextureChoices.symbol(settings), isOn: settings.clipsTexture) }
            .menuOrder(.fixed)
            .buttonStyle(.plain)
            .accessibilityLabel("Texture")
            .accessibilityValue(settings.clipsTexture ? "Clip" : "Stretch")
    }
}

private struct TextureChoices: View {
    let settings: CanvasSettings
    private static let stretch = "arrow.up.left.and.down.right.and.arrow.up.right.and.down.left", clip = "crop"

    static func symbol(_ settings: CanvasSettings) -> String { settings.clipsTexture ? clip : stretch }

    var body: some View {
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
}

/// What to select and what to do with it.
private struct SelectionBar: View {
    let editor: Editor
    @Bindable var modeling: ModelingController
    let room: BarRoom
    let showsHandles: Bool
    @Binding var grid: CGFloat
    /// Where the kinds of things to select are.
    @Binding var middle: CGFloat

    var body: some View {
        let hasSelection = !modeling.selection.isEmpty, showsSelecting = room.parts.contains(.selecting) || !hasSelection, (shown, hasWord) = hasSelection ? shownTools : ([], false)
        HStack(spacing: 0) {
            SnapButton(editor: editor).onGeometryChange(for: CGFloat.self) { $0.size.width } action: { grid = $0 }
            if hasMirror { ModelMirrorButton(editor: editor) }
            if hasTexture, room.parts.contains(.texture) || !hasSelection { TextureMenu(settings: .shared) }
        }
        .glassBar()
        GlassPicker(
            title: "Select", items: ElementKind.allCases.map { ToolItem(value: $0, title: $0 == .object && modeling.editsCollision ? "Shapes" : $0.title, symbol: $0.symbol) },
            selection: $modeling.elementKind, usesSymbols: !room.parts.contains(.words))
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named("bar")).midX } action: { middle = $0 }
            .containerValue(\.isSteady, true)
        if showsSelecting || showsHandles {
            HStack(spacing: 0) {
                if showsSelecting { selectMenu }
                if showsHandles { HandleMenu(modeling: modeling) }
            }
            .glassBar()
        }

        EditButtons(
            hasSelection: hasSelection, canCopy: modeling.canCopy, canDuplicate: modeling.canDuplicate, showsClipboard: room.parts.contains(.clipboard), pasteNeeds: modeling.pasteNeeds,
            copy: modeling.copySelection, paste: modeling.paste, duplicate: modeling.duplicateSelection, delete: modeling.deleteSelection)
        if hasSelection {
            HStack(spacing: 2) {
                ForEach(BarTool.allCases.filter(shown.contains), id: \.self) { button($0, hasWord: hasWord) }
                Group { if modeling.takesWhole { objectMenu(shown) } else { moreMenu(shown) } }
                    .showsModifiers(of: modeling, isHere: !shown.contains(.modifiers))
            }
            .glassBar()
        }
    }

    private var hasMirror: Bool { modeling.elementKind != .object || modeling.editsCollision }
    private var hasTexture: Bool { modeling.elementKind != .object && !modeling.editsCollision }

    // MARK: Tools

    /// Everything that can be done with the selection, the most important first.
    private var tools: [BarTool] {
        var tools: [BarTool] = []
        switch modeling.elementKind {
        case .face: return [.extrude, .isolate, .fill, .divide]
        case .edge:
            tools.append(.extrude)
            if modeling.canBridge { tools.append(.bridge) }
            if modeling.canFill { tools.append(.fill) }
            if modeling.canBevel { tools.append(.bevel) }
            tools.append(.divide)
        case .point:
            tools.append(.extrude)
            if modeling.selection.points.count > 1 { tools.append(.merge) }
            tools += [.fill, .divide]
        case .object:
            guard !modeling.takesParts else {
                if modeling.canExtrude { tools.append(.extrude) }
                if !modeling.editsCollision { tools.append(.paint) }
                break
            }
            if !editor.project.linkedCopies(of: linkable).isEmpty { tools.append(.links) }
            tools += [.paint, .modifiers, .origin]
        }
        return tools + [.isolate]
    }

    /// Those that get a button of their own, and whether there is room left to write Extrude out.
    private var shownTools: (tools: Set<BarTool>, hasWord: Bool) {
        // Points and edges cannot be copied, which leaves room for others.
        let missing = (modeling.canDuplicate ? 0 : 1) + (modeling.canCopy || !room.parts.contains(.clipboard) ? 0 : modeling.pasteNeeds == nil ? 1 : 2)
        // Shapes is a longer word than Layers.
        var left = room.tools + CGFloat(missing) * 42 - (modeling.editsCollision ? 7 : 0)
        // Nothing on the canvas says that points and edges can grow, so the word comes before anything else there. Faces have a large arrow.
        var hasWord = modeling.elementKind != .face && left >= BarTool.extrudeWord
        let shown = tools.reduce(into: Set<BarTool>()) { shown, tool in
            let width = tool == .extrude && hasWord ? BarTool.extrudeWord : tool.width
            // While the origin moves, there has to be a way to turn that off. Beside whole layers there is always room for it.
            guard left >= width || tool == .origin && modeling.movesOrigin else { return }
            left -= width
            shown.insert(tool)
        }
        if left >= BarTool.extrudeWord - BarTool.extrude.width { hasWord = true }
        return (shown, hasWord)
    }

    @ViewBuilder private func button(_ tool: BarTool, hasWord: Bool) -> some View {
        switch tool {
        case .extrude:
            Group {
                if hasWord {
                    BarTextButton("Extrude", isOn: modeling.showsWays) { modeling.toggleExtruding() }
                } else {
                    BarButton(title: "Extrude", symbol: ModelingController.extrudeSymbol, isOn: modeling.showsWays) { modeling.toggleExtruding() }
                }
            }
            .needs(modeling.extrudeNeeds)
        case .divide: BarTextButton("Divide") { modeling.divideSelection() }.needs(modeling.divideNeeds)
        case .bridge: BarTextButton("Bridge") { modeling.bridgeSelection() }
        case .fill: BarTextButton("Fill") { modeling.fillSelection() }.needs(modeling.fillNeeds)
        case .bevel: BarTextButton("Bevel") { modeling.bevelSelection() }
        case .merge: BarTextButton("Merge") { modeling.mergeSelection() }
        case .paint: BarButton(title: "Paint", symbol: ModelingController.paintSymbol, isOn: modeling.editsTexture) { modeling.togglePainting() }.needs(modeling.paintNeeds)
        case .modifiers: ModifierButton(modeling: modeling)
        case .links: LinkButton(editor: editor, objects: linkable)
        case .origin: BarButton(title: "Move Origin", symbol: "scope", isOn: modeling.movesOrigin) { modeling.movesOrigin.toggle() }
        case .isolate: IsolateButton(isolation: editor.isolation)
        }
    }

    /// The same in the menu. Merge and Move Origin have their place among others there.
    @ViewBuilder private func item(_ tool: BarTool) -> some View {
        switch tool {
        case .extrude:
            Toggle(isOn: Binding { modeling.showsWays } set: { _ in modeling.toggleExtruding() }) { MenuItemLabel(title: "Extrude", symbol: ModelingController.extrudeSymbol, needs: modeling.extrudeNeeds) }
                .disabled(modeling.extrudeNeeds != nil)
        case .divide: Button { modeling.divideSelection() } label: { MenuItemLabel(title: "Divide", symbol: ModelingController.divide.symbol, needs: modeling.divideNeeds) }.disabled(modeling.divideNeeds != nil)
        case .bridge: Button("Bridge", systemImage: "point.topleft.down.to.point.bottomright.curvepath") { modeling.bridgeSelection() }
        case .fill: Button { modeling.fillSelection() } label: { MenuItemLabel(title: "Fill", symbol: ModelingController.fill.symbol, needs: modeling.fillNeeds) }.disabled(modeling.fillNeeds != nil)
        case .bevel: Button("Bevel", systemImage: "skew") { modeling.bevelSelection() }
        case .merge, .origin: EmptyView()
        case .paint:
            Toggle(isOn: Binding { modeling.editsTexture } set: { _ in modeling.togglePainting() }) { MenuItemLabel(title: "Paint", symbol: ModelingController.paintSymbol, needs: modeling.paintNeeds) }
                .disabled(modeling.paintNeeds != nil)
        case .modifiers: Button { modeling.showsModifiers = true } label: { Label { Text(ModifierButton.title) } icon: { Image(systemName: ModifierButton.symbol) } }
        case .links: LinkItems(editor: editor, objects: linkable)
        case .isolate:
            Toggle(isOn: Binding { editor.isolation.isOn } set: { _ in editor.isolation.toggle() }) { MenuItemLabel(title: "Isolate", symbol: "eye.square", needs: editor.isolation.needs) }
                .disabled(editor.isolation.needs != nil)
        }
    }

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
    @ViewBuilder private func hiddenButtons(_ shown: Set<BarTool>) -> some View {
        if !room.parts.contains(.clipboard), modeling.canCopy || modeling.pasteNeeds == nil {
            ControlGroup {
                Button("Copy", systemImage: "doc.on.doc") { modeling.copySelection() }.disabled(!modeling.canCopy)
                Button("Paste", systemImage: "doc.on.clipboard") { modeling.paste() }.disabled(modeling.pasteNeeds != nil)
            }
            .controlGroupStyle(.compactMenu)
        }
        Section {
            ForEach(tools.filter { !shown.contains($0) }, id: \.self, content: item)
            if !room.parts.contains(.selecting) { Menu("Extend Selection", systemImage: "square.dashed") { waysToSelect } }
            if hasTexture, !room.parts.contains(.texture) { Menu("Texture", systemImage: TextureChoices.symbol(.shared)) { TextureChoices(settings: .shared) } }
        }
    }

    private func objectMenu(_ shown: Set<BarTool>) -> some View {
        Menu {
            hiddenButtons(shown)
            if shown.contains(.links) { UnlinkItems(editor: editor, objects: linkable) }
            Button("Group in Folder", systemImage: "folder.badge.plus") { editor.group(modeling.selection) }
            Section {
                flipMenu { modeling.flipWhole(axis: $0) }
                MergeOverlappingButton { modeling.mergeOverlapping() }
                let layers = editor.project.layers(of: modeling.selection)
                if editor.project.mergeable(layers).count > 1 { MergeLayersButton(editor: editor, layers: layers) }
                ConvertButton(editor: editor, layers: layers)
                if !modeling.editsCollision { UnwrapMenu(editor: editor, layers: layers) }
            }
            Section("Origin") {
                if !shown.contains(.origin) { Toggle("Move Origin", systemImage: "scope", isOn: $modeling.movesOrigin) }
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

    private func moreMenu(_ shown: Set<BarTool>) -> some View {
        Menu {
            hiddenButtons(shown)
            if modeling.ways.hasSides { Button("Extrude Outward", systemImage: "arrow.up.left.and.arrow.down.right") { modeling.extrude() } }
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
                    if let subject = modeling.unwrapSubject { UnwrapMenu(editor: editor, subject: subject) }
                    Button("Make Solid", systemImage: Symbols.makeSolid) { modeling.makeSolid() }
                    if modeling.canTrim { Button("Trim to Shape", systemImage: "scissors") { modeling.trimToShape() } }
                }
            }
            if !modeling.selection.faces.isEmpty {
                Button("Move to New Layer", systemImage: "square.3.layers.3d.top.filled") { modeling.moveSelectionToNewLayer() }
            }
        } label: {
            BarSymbol(symbol: "ellipsis")
        }
        .menuOrder(.fixed)
        .buttonStyle(.plain)
        .accessibilityLabel("More")
    }
}
