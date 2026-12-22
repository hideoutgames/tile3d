import SwiftUI

/// Tools and panels of Rigging mode.
struct RigView: View {
    let editor: Editor
    @Bindable var rigging: RigController
    @State private var name = ""

    init(editor: Editor) {
        self.editor = editor
        rigging = editor.rigging
    }

    var body: some View {
        ZStack {
            ToolPalette(
                items: RigTool.allCases.map { ToolItem(value: $0, title: $0.title, symbol: $0.symbol) },
                selection: $rigging.tool)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)

            if editor.project.hasRig {
                BonePanel(editor: editor, rigging: rigging)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }

            bottomBar
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        }
        .animation(.snappy(duration: 0.25), value: rigging.tool)
        .animation(.snappy(duration: 0.25), value: editor.project.hasRig)
        .onChange(of: rigging.renaming) { _, id in name = editor.project.skeleton.bone(id)?.name ?? "" }
        .alert("Rename Bone", isPresented: Binding { rigging.renaming != nil } set: { if !$0 { rigging.renaming = nil } }) {
            TextField("Name", text: $name)
            Button("Cancel", role: .cancel) {}
            Button("Rename") {
                if let bone = rigging.renaming { rigging.rename(bone, to: name) }
            }
        }
    }

    @ViewBuilder private var bottomBar: some View {
        if let hint {
            Text(hint)
                .font(.callout)
                .padding(.horizontal, 12)
                .glassBar()
                .transition(.opacity)
        } else {
            switch rigging.tool {
            case .select:
                if let bone = rigging.selectedBone { BoneBar(rigging: rigging, bone: bone) }
            case .add:
                if rigging.isInChain {
                    Button("Start Elsewhere") { rigging.endChain() }
                        .buttonStyle(.plain)
                        .fontWeight(.medium)
                        .padding(.horizontal, 12)
                        .glassBar()
                }
            case .paint: BrushBar(rigging: rigging)
            case .test: EmptyView()
            }
        }
    }

    private var hint: LocalizedStringResource? {
        if rigging.isStartingBone { return "Tap where the bone ends" }
        if !editor.project.hasRig { return rigging.tool == .add ? "Tap the model to place a joint" : "Add a bone first" }
        if rigging.tool == .test {
            if !rigging.hasWeights { return "Tap Auto Weights first" }
            if !rigging.hasTested { return "Drag a part of the model" }
        }
        return nil
    }
}

/// All bones as a tree, and the button that lets the model follow them.
private struct BonePanel: View {
    let editor: Editor
    let rigging: RigController
    private let rowHeight: CGFloat = 44

    var body: some View {
        let rows = editor.project.skeleton.tree
        VStack(spacing: 6) {
            ScrollViewReader { scroll in
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(rows, id: \.bone.id) { row in
                            BoneRow(rigging: rigging, bone: row.bone, depth: row.depth)
                                .frame(height: rowHeight)
                        }
                    }
                }
                .frame(height: min(CGFloat(rows.count), 7.5) * rowHeight)
                .scrollBounceBehavior(.basedOnSize)
                .scrollIndicators(.hidden)
                .clipShape(.rect(cornerRadius: 20))
                .onChange(of: rigging.selection?.bone) { _, bone in withAnimation { scroll.scrollTo(bone) } }
            }
            WeightsButton(rigging: rigging)
        }
        .padding(8)
        .frame(width: Metrics.panelWidth)
        .glassPanel()
        .animation(.snappy(duration: 0.25), value: rows.count)
    }
}

private struct BoneRow: View {
    let rigging: RigController
    let bone: Bone
    let depth: Int

    private var isSelected: Bool { rigging.selection?.bone == bone.id }

    var body: some View {
        Button { rigging.select(bone.id) } label: {
            Text(bone.name)
                .fontWeight(isSelected ? .semibold : .regular)
                .lineLimit(1)
                .padding(.leading, 12 + CGFloat(min(depth, 7)) * 14)
                .padding(.trailing, 12)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .background(isSelected ? AnyShapeStyle(.orange.opacity(0.22)) : AnyShapeStyle(.clear), in: .capsule)
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .contextMenu { BoneActions(rigging: rigging, bone: bone) }
    }
}

/// Everything that can be done with a bone.
private struct BoneActions: View {
    let rigging: RigController
    let bone: Bone

    var body: some View {
        Button("Rename", systemImage: "pencil") { rigging.renaming = bone.id }
        ParentPicker(rigging: rigging, bone: bone)
        Button("Mirror", systemImage: "arrow.left.and.right.righttriangle.left.righttriangle.right") { rigging.mirror(bone.id) }
            .disabled(!rigging.canMirror(bone.id))
        Divider()
        Button("Delete", systemImage: "trash", role: .destructive) { rigging.delete(bone.id) }
    }
}

private struct ParentPicker: View {
    let rigging: RigController
    let bone: Bone

    var body: some View {
        Menu("Parent", systemImage: "arrow.turn.left.up") {
            Picker("Parent", selection: Binding { bone.parent } set: { rigging.setParent(of: bone.id, to: $0) }) {
                Text("None").tag(Int?.none)
                ForEach(rigging.possibleParents(of: bone.id)) { Text($0.name).tag(Optional($0.id)) }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        }
    }
}

private struct WeightsButton: View {
    let rigging: RigController
    @State private var isDone = false

    var body: some View {
        let needsWeights = rigging.needsWeights
        Menu {
            Button { rigging.addWeights(.rigid) } label: {
                Text("Rigid")
                Text("Blocks follow one bone")
            }
            Button { rigging.addWeights(.smooth) } label: {
                Text("Smooth")
                Text("Joints bend softly")
            }
        } label: {
            Label("Auto Weights", systemImage: isDone ? "checkmark" : "wand.and.sparkles")
                .contentTransition(.symbolEffect(.replace))
                .fontWeight(.medium)
                .foregroundStyle(needsWeights ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                .frame(maxWidth: .infinity)
                .frame(height: 44)
                .background(needsWeights ? AnyShapeStyle(.tint) : AnyShapeStyle(.fill.tertiary), in: .capsule)
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .disabled(rigging.isWeighting)
        .onChange(of: rigging.weightRuns) {
            withAnimation { isDone = true }
            Task {
                try? await Task.sleep(for: .seconds(1.2))
                withAnimation { isDone = false }
            }
        }
    }
}

/// What to do with the selected bone.
private struct BoneBar: View {
    let rigging: RigController
    let bone: Bone

    var body: some View {
        HStack(spacing: 2) {
            BarButton(title: "Add Child", symbol: "plus") { rigging.extend(bone.id) }
            BarButton(title: "Mirror", symbol: "arrow.left.and.right.righttriangle.left.righttriangle.right") { rigging.mirror(bone.id) }
                .disabled(!rigging.canMirror(bone.id))
            BarButton(title: "Delete", symbol: "trash") { rigging.delete(bone.id) }
            Menu {
                Button("Rename", systemImage: "pencil") { rigging.renaming = bone.id }
                ParentPicker(rigging: rigging, bone: bone)
            } label: {
                BarSymbol(symbol: "ellipsis")
            }
            .buttonStyle(.plain)
            .accessibilityLabel("More")
        }
        .glassBar()
    }
}

/// How the brush changes weights.
private struct BrushBar: View {
    @Bindable var rigging: RigController
    @State private var showsOptions = false

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 14) {
                modes
                sizeSlider.frame(width: 150)
                strengthSlider.frame(width: 150).padding(.trailing, 10)
            }
            .glassBar()
            HStack(spacing: 4) {
                modes
                BarButton(title: "Brush", symbol: "slider.horizontal.3", isOn: showsOptions) { showsOptions.toggle() }
                    .popover(isPresented: $showsOptions) {
                        VStack(spacing: 20) {
                            sizeSlider
                            strengthSlider
                        }
                        .padding(20)
                        .frame(width: 280)
                        .presentationCompactAdaptation(.popover)
                    }
            }
            .glassBar()
        }
        // Keeps clear of the compass.
        .padding(.horizontal, 96)
    }

    private var modes: some View {
        Picker("Brush", selection: $rigging.brushMode) {
            Text("Add").tag(WeightBrush.Mode.add)
            Text("Subtract").tag(WeightBrush.Mode.subtract)
            Text("Smooth").tag(WeightBrush.Mode.smooth)
        }
        .pickerStyle(.segmented)
        .frame(width: 240)
        .padding(.leading, 6)
    }

    private var sizeSlider: some View {
        HStack(spacing: 10) {
            Image(systemName: "circle.dotted").foregroundStyle(.secondary)
            Slider(value: $rigging.brushSize, in: 14...130) { rigging.isSizingBrush = $0 }
                .accessibilityLabel("Size")
        }
    }

    private var strengthSlider: some View {
        HStack(spacing: 10) {
            Image(systemName: "drop.halffull").foregroundStyle(.secondary)
            Slider(value: $rigging.brushStrength, in: 0.05...1)
                .accessibilityLabel("Strength")
        }
    }
}
