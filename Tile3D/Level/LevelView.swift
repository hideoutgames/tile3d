import SwiftUI

/// Tools and panels of Level mode.
struct LevelView: View {
    let editor: Editor
    @Bindable var levels: LevelController
    @State private var size = CGSize(width: 1000, height: 800)
    private let settings = CanvasSettings.shared

    init(editor: Editor) {
        self.editor = editor
        levels = editor.levels
    }

    /// Without room beside the card, the bar runs below it.
    private var isNarrow: Bool { PixelStage.isNarrow(size.width + 2 * Metrics.margin) }
    private var barSpace: CGFloat { isNarrow ? PixelStage.barHeight : 0 }

    /// How tall the sheet may get. The list of the scene and the card in the corner need room below it.
    private var sheetHeight: CGFloat {
        let rest = size.height - editor.panelInset - PixelStage.cornerSize.height - barSpace - 12 - 150
        return max(settings.showsLayers && rest > 300 ? rest - 182 : rest, 110)
    }

    /// For a connected keyboard. The menu bar has the ones that work in several modes.
    private var shortcuts: some View {
        Group {
            Button("Select All") { levels.selectAll() }.keyboardShortcut("a")
            Button("Copy") { levels.copySelected() }.keyboardShortcut("c").disabled(!levels.canCopy)
            Button("Paste") { levels.paste() }.keyboardShortcut("v")
            Button("Map") { levels.show(map: !levels.isMapInFront) }.keyboardShortcut(.tab, modifiers: [])
            ForEach(LevelTool.keys, id: \.key) { key, tool in
                Button("Tool") { levels.tool = tool }.keyboardShortcut(KeyEquivalent(key), modifiers: [])
            }
        }
        .disabled(editor.isTyping)
        .opacity(0)
        .accessibilityHidden(true)
    }

    var body: some View {
        ZStack {
            ToolColumn(below: max(levels.bottomInset - barSpace, 0)) {
                ToolPalette(
                    groups: LevelTool.groups.map { $0.map { ToolItem(value: $0, title: $0.title(at: levels.raisedHeight), symbol: $0.symbol(at: levels.raisedHeight)) } },
                    selection: $levels.tool, latest: $levels.latestTools)
            }
            .padding(.bottom, barSpace)

            VStack(alignment: .trailing, spacing: 12) {
                LevelPanel(editor: editor, levels: levels, maxHeight: sheetHeight)
                    .frame(maxHeight: .infinity, alignment: .top)
                LevelCornerTitle(levels: levels).coversCanvas()
            }
            .padding(.top, editor.panelInset)
            .padding(.bottom, barSpace)
            .frame(maxWidth: .infinity, alignment: .trailing)

            VStack(spacing: 14) {
                if levels.isMapInFront, levels.tool != .select, levels.layer != nil { MapTips(levels: levels) }
                LevelBar(editor: editor, levels: levels).makesWay(in: editor)
            }
                .padding(.leading, isNarrow ? 0 : settings.showsJoystick && !levels.isMapInFront ? ToolColumnLayout.room : Metrics.toolSize + 24)
                .padding(.trailing, isNarrow ? 0 : LevelStage.cornerSpace + (levels.isMapInFront ? 0 : 100))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        }
        .background { shortcuts }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
        .onChange(of: isNarrow, initial: true) { levels.isNarrow = isNarrow }
        .animation(.snappy(duration: 0.25), value: levels.tool)
        .sensoryFeedback(.impact(weight: .light), trigger: levels.isMapInFront)
    }
}

private extension LevelTool {
    /// The same letters as in most editors for maps.
    static let keys: [(key: Character, tool: LevelTool)] = [
        ("v", .select), ("b", .tile(.free)), ("l", .tile(.line)), ("r", .tile(.rectangle)), ("g", .fill(isEverywhere: false)), ("w", .wall(.free)), ("e", .erase), ("u", .raise(.cell)),
        ("d", .opening(isWindow: false))
    ]
}

/// The sheet that tiles are chosen from. Walls can have other tiles on their upper side.
struct LevelPanel: View {
    let editor: Editor
    @Bindable var levels: LevelController
    var maxHeight: CGFloat = 400

    var body: some View {
        if let sheet = editor.activeSheet {
            let choice = levels.choice, isHere = choice.sheet == sheet.id, target = levels.target
            FoldingPanel("Tiles") {
                SheetMenu(editor: editor)
                    .padding(.leading, 8)
                    .padding(.trailing, 44)
                let fit = SheetFit(sheet, width: Metrics.panelWidth, maxHeight: maxHeight)
                TileSheet(
                    sheet: sheet, fit: fit, area: isHere && !(target == .roof && levels.roof == nil) ? choice.brush.area : PixelRect(x: -1, y: -1, width: 0, height: 0),
                    movesTiles: CanvasSettings.shared.movesTiles, pick: { area in levels.choose { $0.area = sheet.tiles(chosenBy: area) } }, endPicking: levels.finishChoosing)
                    .frame(height: fit.height)
                if case .wall = levels.tool { sides } else if levels.recentTiles.count > 1 {
                    RecentTiles(editor: editor, tiles: levels.recentTiles, chosen: isHere ? RecentTile(sheet: sheet.id, area: choice.brush.area) : nil, use: levels.use)
                }
                BrushControls(editor: editor, sheet: editor.project.sheet(choice.sheet ?? sheet.id) ?? sheet, brush: choice.brush, canMix: target == .floor || target == nil) { change in
                    levels.choose { change(&$0) }
                }
            } swatch: {
                BrushPreview(sheet: editor.project.sheet(choice.sheet ?? sheet.id) ?? sheet, brush: choice.brush)
            }
        }
    }

    /// Which part of a wall the next tile is for.
    private var sides: some View {
        HStack(spacing: 8) {
            side("Side", levels.wall, isChosen: !levels.choosesRoof) { levels.choosesRoof = false }
            side("Top", levels.roof, isChosen: levels.choosesRoof) { levels.choosesRoof = true }
        }
        .padding(.horizontal, 12)
        .padding(.top, 6)
        .padding(.bottom, 4)
    }

    private func side(_ title: LocalizedStringResource, _ choice: LevelController.Choice?, isChosen: Bool, action: @escaping () -> Void) -> some View {
        Button { withAnimation(.snappy(duration: 0.2)) { action() } } label: {
            HStack(spacing: 8) {
                Group {
                    if let choice, let sheet = editor.project.sheet(choice.sheet ?? UUID()) {
                        BrushPreview(sheet: sheet, brush: choice.brush)
                    } else {
                        // Looks like the ground.
                        RoundedRectangle(cornerRadius: 7).strokeBorder(.secondary, style: StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
                    }
                }
                .frame(width: 28, height: 28)
                Text(title).font(.callout.weight(.medium)).foregroundStyle(isChosen ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                Spacer(minLength: 0)
                if isChosen, choice != nil, levels.choosesRoof {
                    Button("Same as the Ground", systemImage: "xmark.circle.fill") { withAnimation(.snappy(duration: 0.2)) { levels.clearRoof() } }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 40)
            .background { RoundedRectangle(cornerRadius: 12).fill(.primary.opacity(isChosen ? 0.09 : 0)) }
            .contentShape(.rect(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}

/// The bar along the bottom. Shows only what applies to the active tool and the selection.
struct LevelBar: View {
    let editor: Editor
    @Bindable var levels: LevelController

    var body: some View {
        GlassEffectContainer(spacing: SteadyBar.spacing) {
            SteadyBar {
                LevelMenu(editor: editor, levels: levels).needsLevel(in: levels).glassBar()
                options
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { levels.barHeight = $0 }
    }

    @ViewBuilder private var options: some View {
        switch levels.tool {
        case .wall: HeightStepper(title: "Wall Height", height: levels.wallHeight, range: HeightStepper.walls, step: levels.heightStep) { levels.wallHeight = $0 }
        case .raise:
            HeightStepper(title: "Height", height: levels.raisedHeight, range: HeightStepper.all, step: levels.heightStep, slopes: $levels.raisesSlopes) { levels.raisedHeight = $0 }
        case .objects: StampBar(editor: editor, modeling: editor.modeling)
        case .collision: ShapeBar(levels: levels)
        case .select:
            EditButtons(
                hasSelection: levels.canCopy, pasteNeeds: levels.pasteNeeds, copy: levels.copySelected, paste: levels.paste,
                duplicate: levels.duplicateSelected, delete: levels.deleteSelection)
            if levels.held != nil {
                HStack(spacing: 2) { BarButton(title: "Turn", symbol: "rotate.right") { levels.turnModel() } }.glassBar()
            } else if !levels.selection.isEmpty {
                HeightStepper(title: "Height", height: levels.selectedHeight, range: HeightStepper.all, step: levels.heightStep, slopes: $levels.raisesSlopes, typing: levels.typeHeight, move: levels.raiseSelection) { levels.setHeightOfSelection($0) }
                HStack(spacing: 2) {
                    BarButton(title: "Turn", symbol: "rotate.right") { levels.turnSelection() }
                    Menu {
                        Button("Connected", systemImage: "point.3.connected.trianglepath.dotted") { levels.selectConnected() }
                        Button("Same Tile", systemImage: "square.on.square") { levels.selectSameTile() }
                        Button("All", systemImage: "checkmark.circle") { levels.selectAll() }
                    } label: {
                        BarSymbol(symbol: "square.dashed")
                    }
                    .menuOrder(.fixed)
                    .buttonStyle(.plain)
                    .accessibilityLabel("Extend Selection")
                }
                .glassBar()
            }
        default: EmptyView()
        }
    }
}

private extension View {
    /// Nothing about a level can be set before there is one.
    func needsLevel(in levels: LevelController) -> some View { needs(levels.layer == nil ? "No level yet" : nil).opacity(levels.layer == nil ? 0.45 : 1) }
}

/// Everything about collisions: the ones that follow the level, which shape comes next, or what to do with the one in hand.
private struct ShapeBar: View {
    @Bindable var levels: LevelController

    var body: some View {
        WordSwitch(title: "Auto Collision", symbol: "cube.transparent", isOn: levels.hasCollision) { levels.hasCollision.toggle() }.needsLevel(in: levels).glassBar()
        if levels.heldShape == nil {
            GlassPicker(title: "Shape", items: LevelController.shapeKinds.map { ToolItem(value: $0, title: $0.title, symbol: $0.symbol) }, selection: $levels.shapeKind, usesSymbols: true)
        }
        HeightStepper(title: "Height", height: levels.heightOfShape, range: HeightStepper.walls, step: levels.heightStep, typing: { if levels.heldShape != nil { levels.typeHeight($0) } }) { levels.heightOfShape = $0 }
        if levels.heldShape != nil {
            HStack(spacing: 2) {
                BarButton(title: "Turn", symbol: "rotate.right") { levels.turnShape() }
                BarButton(title: "Duplicate", symbol: "plus.square.on.square") { levels.duplicateShape() }
                BarButton(title: "Delete", symbol: "trash") { levels.deleteShape() }
            }
            .glassBar()
        } else if levels.hasCollision {
            BarTextButton("Edit Shapes") { levels.editCollision() }.glassBar()
        } else if !levels.hasShapes {
            Hint("Drag to draw a shape")
        }
    }
}

/// How high something is, in steps. The buttons follow the grid, and any other number can be typed.
private struct HeightStepper: View {
    let title: LocalizedStringResource
    /// Nil for cells of different heights, which can still go up and down together.
    let height: Float?
    let range: ClosedRange<Float>
    let step: Float
    /// Whether the ground around it slopes up to that. Without this, it only has walls.
    var slopes: Binding<Bool>?
    /// Hears when somebody begins to type a height for something that is there already, and when that is done.
    var typing: ((Bool) -> Void)?
    /// Goes up or down from where everything is. Nil when that is the same as another height.
    var move: ((Float) -> Void)?
    let change: (Float) -> Void

    static let walls = LevelController.lowestWall...Float(LevelCell.highest)
    static let all = Float(-LevelCell.deepest)...Float(LevelCell.highest)

    private func go(by way: Float) { if let move { move(way) } else { change(min(max((height ?? 0) + way, range.lowerBound), range.upperBound)) } }

    var body: some View {
        HStack(spacing: 0) {
            Image(systemName: "arrow.up.and.down").font(.callout.weight(.medium)).foregroundStyle(.secondary).padding(.leading, 12).accessibilityHidden(true)
            BarButton(title: "Lower", symbol: "minus") { go(by: -step) }.disabled(height.map { $0 - step < range.lowerBound - 1e-4 } ?? false)
            NumberField(title, written: height.map { Fraction.write(Double($0)) } ?? String(localized: "Mixed"), allowsFraction: true, allowsMinus: range.lowerBound < 0, box: CGSize(width: 68, height: 34), typing: typing) {
                if let typed = Fraction.read($0).map(Float.init), range.contains(typed) { change(typed) }
            }
            BarButton(title: "Higher", symbol: "plus") { go(by: step) }.disabled(height.map { $0 + step > range.upperBound + 1e-4 } ?? false)
            if let slopes { WordSwitch(title: "Slopes", symbol: "mountain.2", isOn: slopes.wrappedValue) { slopes.wrappedValue.toggle() }.buttonRepeatBehavior(.disabled) }
        }
        .buttonRepeatBehavior(.enabled)
        .glassBar()
    }
}

/// Settings of the level, and of the layer in hand.
struct LevelMenu: View {
    let editor: Editor
    let levels: LevelController

    var body: some View {
        Menu {
            if let layer = levels.layer { LevelLayerItems(editor: editor, layer: layer) }
        } label: {
            BarSymbol(symbol: "ellipsis")
        }
        .menuOrder(.fixed)
        .buttonStyle(.plain)
        .accessibilityLabel("Level Options")
    }
}

/// What can be set for a layer of a level, also in the list of the scene.
struct LevelLayerItems: View {
    let editor: Editor
    let layer: ModelLayer

    private func update(_ change: @escaping (inout LevelMap) -> Void) { editor.updateLayer(layer.id) { if $0.level != nil { change(&$0.level!) } } }

    var body: some View {
        if let map = layer.level {
            Section {
                Picker(selection: Binding { map.elevation } set: { elevation in update { $0.elevation = elevation } }) {
                    Text("On What Is Below").tag(Int?.none)
                    ForEach(0..<13) { Text($0, format: .number).tag(Int?.some($0)) }
                } label: {
                    Label("Layer Height", systemImage: "square.3.layers.3d")
                }
                .pickerStyle(.menu)
                // Heights between two steps can be typed, so only levels that have other steps already need this.
                if map.step != map.tile {
                    Picker(selection: Binding { map.step } set: { step in editor.setLevelStep(step, ofLayer: layer.id) }) {
                        ForEach(LevelMap.steps(for: map.tile), id: \.self) { Text("\($0) px").tag($0) }
                        if !LevelMap.steps(for: map.tile).contains(map.step) { Text("\(map.step) px").tag(map.step) }
                    } label: {
                        Label("Step", systemImage: "stairs")
                    }
                    .pickerStyle(.menu)
                }
            }
            Section {
                Toggle("Corner Shadows", systemImage: "circle.lefthalf.filled", isOn: Binding { map.hasShades } set: { isOn in update { $0.hasShades = isOn } })
                Toggle("Solid", systemImage: "cube.transparent", isOn: Binding { map.isSolid } set: { isOn in update { $0.isSolid = isOn } })
            }
            Section {
                Button("Turn into Model", systemImage: "cube") { editor.turnIntoModel(layer.id) }
            }
        }
    }
}

nonisolated extension LevelMap {
    /// Heights that a step can have: a quarter of a tile, half of it, all of it, and more.
    static func steps(for tile: Int) -> [Int] { [tile / 4, tile / 2, tile, tile * 2].filter { $0 > 0 } }
}

extension Editor {
    /// All layers that lie on each other have to agree about this.
    func setLevelStep(_ step: Int, ofLayer id: UUID) {
        guard let object = project.object(ofLayer: id), let ids = object.levelStack(around: id)?.ids else { return }
        change(.level) { $0.updateObject(object.id) { object in for index in object.layers.indices where ids.contains(object.layers[index].id) { object.layers[index].level?.step = step } } }
    }

    /// Keeps the tiles the way they are, so that they can be changed like all others.
    func turnIntoModel(_ id: UUID) {
        guard let object = project.object(ofLayer: id) else { return }
        change(StepName("Turn into Model", "cube")) { $0.updateObject(object.id) { object in for index in object.layers.indices where object.layers[index].id == id { object.layers[index].level = nil } } }
        mode = .model
        activateLayer(id)
    }
}
