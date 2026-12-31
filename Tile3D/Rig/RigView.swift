import SwiftUI

/// Tools and panels of Rigging mode.
struct RigView: View {
    let editor: Editor
    @Bindable var rigging: RigController
    @State private var name = ""
    @State private var bar = CGRect.zero
    @State private var room = CGRect.zero

    init(editor: Editor) {
        self.editor = editor
        rigging = editor.rigging
    }

    /// The compass moves up when the bar reaches its corner, which only happens in small windows.
    private var compassInset: CGFloat { bar.height > 0 && bar.maxX > room.maxX - 96 ? bar.height + 10 : 0 }
    /// So does the joystick in the other corner.
    private var joystickInset: CGFloat { bar.height > 0 && bar.minX < room.minX + ToolColumnLayout.room ? bar.height + ToolColumnLayout.gap : 0 }

    var body: some View {
        ZStack {
            ToolColumn(below: joystickInset) {
                if editor.project.hasRig {
                    ToolPalette(
                        items: RigTool.allCases.map { ToolItem(value: $0, title: $0.title, symbol: $0.symbol) },
                        selection: $rigging.tool)
                        .transition(.move(edge: .leading).combined(with: .opacity))
                }
            }
            if editor.project.hasRig {
                BonePanel(editor: editor, rigging: rigging)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }
            GlassEffectContainer { bottomBar }
                .makesWay(in: editor)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { bar = $0 }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { room = $0 }
        .onChange(of: compassInset, initial: true) { withAnimation(.snappy(duration: 0.25)) { rigging.bottomInset = compassInset } }
        .animation(.snappy(duration: 0.25), value: rigging.tool)
        .animation(.snappy(duration: 0.3), value: editor.project.hasRig)
        .animation(.snappy(duration: 0.25), value: rigging.selection == nil)
        .sensoryFeedback(.success, trigger: editor.project.hasRig) { $1 }
        .onAppear { rigging.prepare() }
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
        if rigging.isStartingBone {
            AddBar(rigging: rigging)
        } else if editor.project.isEmpty, !editor.project.hasRig {
            Hint("Build a model to give it bones")
        } else if !editor.project.hasRig {
            SkeletonGallery(caption: "Pick a skeleton, or tap the model to place joints") { kind in
                withAnimation(.snappy(duration: 0.35)) { rigging.fit(kind) }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { rigging.galleryHeight = $0 + 24 }
            .onDisappear { rigging.galleryHeight = 0 }
        } else {
            switch rigging.tool {
            case .select: BoneBar(rigging: rigging)
            case .add: AddBar(rigging: rigging)
            case .paint: BrushBar(rigging: rigging)
            case .test: if !rigging.hasTested { Hint("Drag a part of the model") }
            }
        }
    }
}

/// A short line about what to do next.
struct Hint: View {
    let text: LocalizedStringResource

    init(_ text: LocalizedStringResource) { self.text = text }

    var body: some View {
        Text(text)
            .font(.callout)
            .padding(.horizontal, 12)
            .glassBar()
            .transition(.opacity)
    }
}

/// The ready made skeletons side by side.
struct SkeletonGallery: View {
    let caption: LocalizedStringResource
    let pick: (SkeletonKind) -> Void

    var body: some View {
        VStack(spacing: 2) {
            HStack(spacing: 2) {
                ForEach(SkeletonKind.allCases) { SkeletonButton(kind: $0, pick: pick) }
            }
            Text(caption)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.bottom, 6)
        }
        .padding(8)
        .glassPanel()
        .transition(.opacity.combined(with: .scale(0.96, anchor: .bottom)))
    }
}

struct SkeletonButton: View {
    let kind: SkeletonKind
    let pick: (SkeletonKind) -> Void

    var body: some View {
        Button { pick(kind) } label: {
            VStack(spacing: 7) {
                Image(systemName: kind.symbol)
                    .font(.system(size: 25, weight: .medium))
                    .frame(height: 30)
                Text(kind.title)
                    .font(.footnote.weight(.medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(minWidth: 52, maxWidth: 80, minHeight: 74, maxHeight: 74)
            .contentShape(.rect(cornerRadius: 20))
        }
        .buttonStyle(.plain)
        .contentShape(.hoverEffect, .rect(cornerRadius: 20))
        .hoverEffect(.highlight)
    }
}

extension SkeletonKind {
    var title: LocalizedStringResource {
        switch self {
        case .person: "Person"
        case .animal: "Animal"
        case .bird: "Bird"
        case .chain: "Tail"
        case .object: "Object"
        }
    }

    var symbol: String {
        switch self {
        case .person: "figure.stand"
        case .animal: "dog"
        case .bird: "bird"
        case .chain: "point.bottomleft.forward.to.point.topright.scurvepath"
        case .object: "cube"
        }
    }
}

/// What to do with the selected bone, and how the two sides of a body relate.
private struct BoneBar: View {
    let rigging: RigController

    var body: some View {
        HStack(spacing: 2) {
            if let bone = rigging.selectedBone {
                BoneMirrorSwitch(rigging: rigging)
                BarButton(title: "Add Child", symbol: "plus") { rigging.extend(bone.id) }
                BarButton(title: "Delete", symbol: "trash") { rigging.delete(bone.id) }
                Menu {
                    BoneActions(rigging: rigging, bone: bone)
                } label: {
                    BarSymbol(symbol: "ellipsis")
                }
                .buttonStyle(.plain)
                .accessibilityLabel("More")
            } else {
                if !rigging.hasNudged {
                    Text("Drag any joint into place")
                        .font(.callout)
                        .padding(.leading, 12)
                        .padding(.trailing, 6)
                }
                BoneMirrorSwitch(rigging: rigging)
                if rigging.canTurn {
                    BarButton(title: "Turn Skeleton", symbol: "arrow.trianglehead.clockwise.rotate.90") {
                        withAnimation(.snappy(duration: 0.3)) { rigging.turn() }
                    }
                }
            }
        }
        .glassBar()
        .transition(.opacity)
    }
}

/// Whether new bones get a twin on the other side, and what the next tap does.
private struct AddBar: View {
    let rigging: RigController

    var body: some View {
        HStack(spacing: 6) {
            BoneMirrorSwitch(rigging: rigging, hasWord: true)
            Divider().frame(height: 22)
            if rigging.isInChain, !rigging.isStartingBone {
                Button { rigging.endChain() } label: {
                    Text("New Root Bone").fontWeight(.medium).padding(.horizontal, 10).frame(height: 40).contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .hoverEffect(.highlight)
            } else {
                Text(rigging.isStartingBone ? "Tap where the bone ends" : "Tap a joint to continue it, or anywhere for a new root")
                    .font(.callout)
                    .padding(.leading, 6)
                    .padding(.trailing, 10)
            }
        }
        .lineLimit(1)
        .glassBar()
        .transition(.opacity)
    }
}

/// Lets the left and right side change together.
private struct BoneMirrorSwitch: View {
    let rigging: RigController
    var hasWord = false

    var body: some View {
        WordSwitch(
            title: "Mirror", symbol: "arrow.left.and.right.righttriangle.left.righttriangle.right", isOn: rigging.editsBothSides, hidesWord: !hasWord) {
            rigging.editsBothSides.toggle()
        }
        .sensoryFeedback(.selection, trigger: rigging.editsBothSides)
    }
}

/// How a stroke changes what follows the selected bone.
private struct BrushBar: View {
    @Bindable var rigging: RigController
    @State private var showsOptions = false

    var body: some View {
        ViewThatFits(in: .horizontal) {
            // Both keep clear of the compass, which only has to move up in small windows.
            HStack(spacing: 12) {
                boneName
                modes
                if hasSize { sizeSlider.frame(width: 140) }
                if !rigging.isRigid { strengthSlider.frame(width: 140) }
                HStack(spacing: 2) {
                    BoneMirrorSwitch(rigging: rigging)
                    autoButton
                }
            }
            .glassBar()
            .padding(.horizontal, 96)
            short.padding(.horizontal, 96)
            short
        }
    }

    private var short: some View {
        HStack(spacing: 4) {
            boneName
            modes
            if hasSize {
                BarButton(title: "Brush", symbol: "slider.horizontal.3", isOn: showsOptions) { showsOptions.toggle() }
                    .popover(isPresented: $showsOptions) {
                        VStack(spacing: 20) {
                            sizeSlider
                            if !rigging.isRigid { strengthSlider }
                        }
                        .padding(20)
                        .frame(width: 280)
                        .presentationCompactAdaptation(.popover)
                    }
            }
            BoneMirrorSwitch(rigging: rigging)
            autoButton
        }
        .glassBar()
    }

    private var autoButton: some View {
        BarButton(title: "Auto Weights", symbol: AutoWeightsButton.symbol) { rigging.paintAutomatically() }
    }

    private var hasSize: Bool { !rigging.isRigid || rigging.tileScope == .tiles }

    /// The color on the model that stands for the bone, with its name.
    private var boneName: some View {
        HStack(spacing: 7) {
            Circle().fill(BoneColors.color(0, isSelected: true)).frame(width: 12, height: 12)
            Text(rigging.selectedBone?.name ?? "").fontWeight(.medium).lineLimit(1).fixedSize()
        }
        .padding(.leading, 10)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var modes: some View {
        if rigging.isRigid {
            Picker("Brush", selection: $rigging.tileScope) {
                Text("Tiles").tag(TileScope.tiles)
                Text("Whole Part").tag(TileScope.part)
            }
            .pickerStyle(.segmented)
            .frame(width: 190)
        } else {
            Picker("Brush", selection: $rigging.brushMode) {
                Text("Add").tag(WeightBrush.Mode.add)
                Text("Subtract").tag(WeightBrush.Mode.subtract)
                Text("Smooth").tag(WeightBrush.Mode.smooth)
            }
            .pickerStyle(.segmented)
            .frame(width: 230)
        }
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
