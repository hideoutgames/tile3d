import SwiftUI

/// All bones as a tree, and how the model follows them.
struct BonePanel: View {
    let editor: Editor
    let rigging: RigController

    var body: some View {
        let rows = editor.project.skeleton.tree, idle = rigging.idleBones
        FoldingPanel("Bones") {
            HStack {
                SkeletonMenu(rigging: rigging)
                Spacer(minLength: 44)
            }
            .frame(height: 46)
            BoneList(rigging: rigging, rows: rows, idle: idle)
            WeightPicker(editor: editor, rigging: rigging)
                .padding(10)
        } swatch: {
            BoneGlyph().stroke(style: StrokeStyle(lineWidth: 1.8, lineJoin: .round)).padding(7)
        }
    }
}

/// The name of the panel, which opens everything about the skeleton as a whole.
private struct SkeletonMenu: View {
    let rigging: RigController

    var body: some View {
        Menu {
            Section("New Skeleton") {
                ForEach(SkeletonKind.allCases) { kind in
                    Button { withAnimation(.snappy(duration: 0.3)) { rigging.fit(kind) } } label: {
                        Label { Text(kind.title) } icon: { Image(systemName: kind.symbol) }
                    }
                }
            }
            Section {
                if rigging.canTurn {
                    Button("Turn Skeleton", systemImage: "arrow.trianglehead.clockwise.rotate.90") { rigging.turn() }
                }
                AutoWeightsButton(rigging: rigging)
                Menu("Mirror Weights", systemImage: "arrow.left.and.right.righttriangle.left.righttriangle.right") {
                    Button("Left to Right") { rigging.mirrorWeights(from: .left) }
                    Button("Right to Left") { rigging.mirrorWeights(from: .right) }
                }
                Button("Remove Skeleton", systemImage: "trash", role: .destructive) {
                    withAnimation(.snappy(duration: 0.3)) { rigging.removeSkeleton() }
                }
            }
        } label: {
            HStack(spacing: 5) {
                Text("Bones").font(.headline)
                Image(systemName: "chevron.down").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
            }
            .padding(.leading, 18)
            .frame(maxHeight: .infinity)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .menuOrder(.fixed)
    }
}

/// Shows whole rows only, and fades out where there is more to scroll to.
private struct BoneList: View {
    let rigging: RigController
    let rows: [(bone: Bone, depth: Int)]
    let idle: Set<Int>
    @State private var isAtEnd = true

    private static let rowHeight: CGFloat = 38

    var body: some View {
        let shown = min(rows.count, 11)
        ScrollViewReader { scroll in
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.element.bone.id) { index, row in
                        BoneRow(rigging: rigging, bone: row.bone, depth: row.depth, index: index, isIdle: idle.contains(row.bone.id))
                            .frame(height: Self.rowHeight)
                    }
                }
            }
            .frame(height: CGFloat(shown) * Self.rowHeight)
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicators(.hidden)
            .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.containerSize.height >= $0.contentSize.height - 4 } action: { isAtEnd = $1 }
            .mask {
                VStack(spacing: 0) {
                    Rectangle()
                    LinearGradient(colors: [.black, .black.opacity(isAtEnd ? 1 : 0)], startPoint: .top, endPoint: .bottom).frame(height: Self.rowHeight)
                }
                .animation(.easeOut(duration: 0.15), value: isAtEnd)
            }
            .onChange(of: rigging.selection?.bone) { _, bone in withAnimation { scroll.scrollTo(bone) } }
        }
        .padding(.horizontal, 8)
        .animation(.snappy(duration: 0.25), value: rows.count)
    }
}

private struct BoneRow: View {
    let rigging: RigController
    let bone: Bone
    let depth: Int
    let index: Int
    /// Nothing follows this bone.
    let isIdle: Bool

    private var isSelected: Bool { rigging.selection?.bone == bone.id }

    var body: some View {
        Button { rigging.select(bone.id) } label: {
            HStack(spacing: 8) {
                if rigging.tool == .paint {
                    Circle()
                        .fill(BoneColors.color(rigging.skeleton.index(of: bone.id) ?? index, isSelected: isSelected))
                        .frame(width: 11, height: 11)
                }
                Text(bone.name)
                    .fontWeight(isSelected ? .semibold : .regular)
                    .foregroundStyle(isIdle && !isSelected ? .secondary : .primary)
                    .lineLimit(1)
                Spacer(minLength: 0)
                if isIdle, !rigging.isWeighting {
                    Image(systemName: "circle.dashed").font(.footnote).foregroundStyle(.tertiary).accessibilityLabel("Moves nothing")
                }
            }
            .font(.callout)
            .padding(.leading, 12 + CGFloat(min(depth, 6)) * 13)
            .padding(.trailing, 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background(isSelected ? AnyShapeStyle(.orange.opacity(0.22)) : AnyShapeStyle(.clear), in: .capsule)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .contentShape(.hoverEffect, .capsule)
        .hoverEffect(.highlight)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .contextMenu { BoneActions(rigging: rigging, bone: bone) }
    }
}

/// Everything that can be done with a bone.
struct BoneActions: View {
    let rigging: RigController
    let bone: Bone

    var body: some View {
        Button("Rename", systemImage: "pencil") { rigging.renaming = bone.id }
        Menu("Parent", systemImage: "arrow.turn.left.up") {
            Picker("Parent", selection: Binding { bone.parent } set: { rigging.setParent(of: bone.id, to: $0) }) {
                Text("None").tag(Int?.none)
                ForEach(rigging.possibleParents(of: bone.id)) { Text($0.name).tag(Optional($0.id)) }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        }
        Button("Mirror", systemImage: "arrow.left.and.right.righttriangle.left.righttriangle.right") { rigging.mirror(bone.id) }
            .disabled(!rigging.canMirror(bone.id))
        Divider()
        Button("Delete", systemImage: "trash", role: .destructive) { rigging.delete(bone.id) }
    }
}

/// Blocks that keep their shape, or a surface that bends. Everything else about weights happens by itself.
private struct WeightPicker: View {
    let editor: Editor
    let rigging: RigController

    private var isPainted: Bool { editor.project.keepsWeights }

    var body: some View {
        VStack(spacing: 8) {
            if isPainted {
                Button { rigging.paintAutomatically() } label: {
                    HStack {
                        Text("Painted by hand").foregroundStyle(.secondary)
                        Spacer()
                        Image(systemName: AutoWeightsButton.symbol).foregroundStyle(.tint).accessibilityLabel("Auto Weights")
                    }
                    .font(.footnote.weight(.medium))
                    .padding(.horizontal, 8)
                    .frame(height: 26)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .transition(.opacity)
            }
            Picker("Weights", selection: Binding { editor.project.weightStyle } set: { rigging.setWeightStyle($0) }) {
                Text("Rigid").tag(WeightStyle.rigid)
                Text("Smooth").tag(WeightStyle.smooth)
            }
            .pickerStyle(.segmented)
        }
        .animation(.snappy(duration: 0.2), value: isPainted)
    }
}

/// Lets the app decide again what every bone moves.
struct AutoWeightsButton: View {
    static let symbol = "wand.and.sparkles"
    let rigging: RigController

    var body: some View { Button("Auto Weights", systemImage: Self.symbol) { rigging.paintAutomatically() } }
}

/// The outline of a bone the way the canvas draws it.
private nonisolated struct BoneGlyph: Shape {
    func path(in rect: CGRect) -> Path {
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + rect.width * x, y: rect.minY + rect.height * y) }
        return Path { path in
            path.move(to: point(0.92, 0.08))
            path.addLines([point(0.92, 0.08), point(0.42, 0.86), point(0.08, 0.92), point(0.14, 0.58)])
            path.closeSubpath()
            path.move(to: point(0.92, 0.08))
            path.addLine(to: point(0.08, 0.92))
        }
    }
}
