import SwiftUI

/// The bar along the bottom. Shows only what applies to the active tool and the selection.
struct ModelBar: View {
    let editor: Editor
    @Bindable var modeling: ModelingController
    @State private var room: CGFloat = 0
    @State private var width: CGFloat = 0

    var body: some View {
        GlassEffectContainer(spacing: 12) {
            HStack(spacing: 12) {
                switch modeling.tool {
                case .select: SelectionBar(editor: editor, modeling: modeling)
                case .tile:
                    DirectionPicker(modeling: modeling)
                    SnapMenu(editor: editor)
                case .solid(let kind): SolidBar(kind: kind, modeling: modeling)
                case .cut: SnapMenu(editor: editor)
                case .shade(let style): ShadeBar(style: style, modeling: modeling)
                case .block, .paint, .erase: EmptyView()
                }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        }
        .frame(maxWidth: .infinity)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { room = $0 }
        .onChange(of: reachesCompass, initial: true) {
            withAnimation(.snappy(duration: 0.25)) { modeling.bottomInset = reachesCompass ? 60 : 0 }
        }
    }

    /// The compass sits in the corner and moves up when the bar needs the space.
    private var reachesCompass: Bool { (room + width) / 2 > room - 96 }
}

/// Which way new tiles face.
private struct DirectionPicker: View {
    let modeling: ModelingController

    var body: some View {
        Picker("Direction", selection: Binding { modeling.plane.orientation } set: { modeling.setPlane($0) }) {
            Text("Auto").tag(WorkPlane.Orientation.automatic)
            Text("Floor").tag(WorkPlane.Orientation.floor)
            Text("Front").tag(WorkPlane.Orientation.front)
            Text("Side").tag(WorkPlane.Orientation.side)
        }
        .pickerStyle(.segmented)
        .frame(width: 280)
        .glassBar()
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
                    let detail = modeling.draft?.solid.detail ?? modeling.options(for: kind).detail
                    let count = (modeling.draft?.solid ?? modeling.solid(kind, at: .zero)).count
                    BarButton(title: "Fewer", symbol: "minus") { modeling.setDetail(detail - 1, of: kind) }
                        .disabled(detail <= range.lowerBound)
                    Text("\(count) \(Text(kind.detailTitle))")
                        .font(.callout.weight(.medium).monospacedDigit())
                        .frame(minWidth: 70)
                        .contentTransition(.numericText())
                    BarButton(title: "More", symbol: "plus") { modeling.setDetail(detail + 1, of: kind) }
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
                .disabled(!modeling.isShaded)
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

/// What to select and what to do with it.
private struct SelectionBar: View {
    let editor: Editor
    @Bindable var modeling: ModelingController

    var body: some View {
        HStack(spacing: 4) {
            Picker("Select", selection: $modeling.elementKind) {
                ForEach(ElementKind.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .frame(width: 210)
            selectMenu
        }
        .glassBar()

        if !modeling.selection.isEmpty {
            HStack(spacing: 2) {
                if modeling.gizmo?.normal != nil {
                    BarButton(title: "Extrude", symbol: "arrow.up.square", isOn: modeling.pullsBuildSides) { modeling.pullsBuildSides.toggle() }
                }
                switch modeling.elementKind {
                case .face:
                    BarButton(title: "Duplicate", symbol: "plus.square.on.square") { modeling.duplicateSelection() }
                    if modeling.canRepeat {
                        BarButton(title: "Repeat", symbol: "repeat") { modeling.repeatCopy() }
                    }
                case .edge:
                    if modeling.canBridge { BarTextButton("Bridge") { modeling.bridgeSelection() } }
                    if modeling.canFill { BarTextButton("Fill") { modeling.fillSelection() } }
                    if modeling.canBevel { BarTextButton("Bevel") { modeling.bevelSelection() } }
                case .point:
                    if modeling.selection.points.count > 1 { BarTextButton("Merge") { modeling.mergeSelection() } }
                }
                BarButton(title: "Delete", symbol: "trash") { modeling.deleteSelection() }
                moreMenu
            }
            .glassBar()
        }
        SnapMenu(editor: editor)
    }

    private var selectMenu: some View {
        Menu {
            if !modeling.selection.isEmpty {
                Section {
                    Button("Connected", systemImage: "point.3.connected.trianglepath.dotted") { modeling.selectConnected() }
                    if modeling.elementKind != .point {
                        Button("Loop", systemImage: "circle.dashed") { modeling.selectLoop() }
                    }
                    if modeling.elementKind == .face {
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
            Toggle("Select Through", systemImage: "square.3.layers.3d", isOn: $modeling.selectsThrough)
        } label: {
            BarSymbol(symbol: "square.dashed", isOn: modeling.selectsThrough)
        }
        .menuOrder(.fixed)
        .buttonStyle(.plain)
        .accessibilityLabel("Extend Selection")
    }

    private var moreMenu: some View {
        Menu {
            if modeling.elementKind == .face {
                Menu("Mirror", systemImage: "arrow.left.and.right.righttriangle.left.righttriangle.right") {
                    Button("Left to Right") { modeling.mirrorSelection(axis: 0) }
                    Button("Top to Bottom") { modeling.mirrorSelection(axis: 1) }
                    Button("Front to Back") { modeling.mirrorSelection(axis: 2) }
                }
                Button("Flip Direction", systemImage: "arrow.up.arrow.down") { modeling.flipSelection() }
            } else {
                Button("Merge", systemImage: "arrow.triangle.merge") { modeling.mergeSelection() }
            }
            Button("Flatten", systemImage: "arrow.down.to.line") { modeling.flattenSelection() }
            Button("Snap to Grid", systemImage: "grid") { modeling.snapSelection() }
            if modeling.elementKind == .face {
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

/// How finely things line up with the pixels of the sheet.
struct SnapMenu: View {
    let editor: Editor
    @Bindable private var settings = CanvasSettings.shared

    init(editor: Editor) { self.editor = editor }

    /// Halves of a tile, down to single pixels.
    private var steps: [Int] {
        let tile = editor.activeSheet?.tileSize ?? editor.project.pixelsPerUnit
        let halves = sequence(first: tile) { $0 % 2 == 0 ? $0 / 2 : nil }.filter { $0 > 1 }
        return Set([1] + halves + (settings.snapPixels > 0 ? [settings.snapPixels] : [])).sorted()
    }

    var body: some View {
        Menu {
            Picker("Snap", selection: $settings.snapPixels) {
                Text("Off").tag(0)
                ForEach(steps, id: \.self) { Text("\($0) px").tag($0) }
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "grid")
                Text(settings.snapPixels > 0 ? "\(settings.snapPixels) px" : "Off").monospacedDigit()
            }
            .font(.callout.weight(.medium))
            .foregroundStyle(settings.snapPixels > 0 ? .primary : .secondary)
            .padding(.horizontal, 12)
            .frame(height: 50)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .capsule)
        .accessibilityLabel("Snap")
    }
}
