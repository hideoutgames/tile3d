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
                Spacer(minLength: 0)
                AddBoneMenu(rigging: rigging)
            }
            .padding(.trailing, 44)
            .frame(height: 46)
            BoneList(rigging: rigging, rows: rows, idle: idle)
            WeightPicker(editor: editor, rigging: rigging)
                .padding([.horizontal, .bottom], 10)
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

    var body: some View {
        let skeleton = rigging.skeleton
        BoneTree(
            rigging: rigging,
            rows: rows.enumerated().map { index, row in
                BoneTree.Row(id: row.bone.id, name: row.bone.name, depth: row.depth, number: skeleton.index(of: row.bone.id) ?? index, isIdle: idle.contains(row.bone.id))
            },
            selected: rigging.selection?.bone, isAtEnd: $isAtEnd)
            .frame(height: CGFloat(min(rows.count, 11)) * BoneRow.height + BoneTree.end)
            .mask {
                VStack(spacing: 0) {
                    Rectangle()
                    LinearGradient(colors: [.black, .black.opacity(isAtEnd ? 1 : 0)], startPoint: .top, endPoint: .bottom).frame(height: BoneRow.height)
                }
                .animation(.easeOut(duration: 0.15), value: isAtEnd)
            }
            .padding(.horizontal, 8)
            .animation(.snappy(duration: 0.25), value: rows.count)
    }
}

/// Adds a bone below the one in hand, or one that hangs from nothing.
private struct AddBoneMenu: View {
    let rigging: RigController

    var body: some View {
        Menu {
            if let bone = rigging.selectedBone { Button("Child of \(bone.name)", systemImage: "arrow.turn.down.right") { rigging.addChild(to: bone.id) } }
            Button("Root Bone", systemImage: "plus") { rigging.addRoot() }
        } label: {
            Image(systemName: "plus")
                .font(.body.weight(.medium))
                .frame(width: 44, height: 46)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .menuOrder(.fixed)
        .hoverEffect(.highlight)
        .accessibilityLabel("Add Bone")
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
        MenuItem(title: "Mirror", symbol: "arrow.left.and.right.righttriangle.left.righttriangle.right", needs: rigging.canMirror(bone.id) ? nil : "This bone is in the middle") {
            rigging.mirror(bone.id)
        }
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
