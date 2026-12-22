import SwiftUI
import UniformTypeIdentifiers

/// The parts of the model as a list that can stay open while people work. It fills the space it is given.
///
/// The last 44 points of the header belong to the button that closes the panel around it.
struct LayersView: View {
    let editor: Editor
    @State private var list = LayerListState()

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Text("Layers")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.leading, 18)
                Spacer()
                Button("Add Layer", systemImage: "plus") { editor.addLayer() }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .font(.body.weight(.medium))
                    .frame(width: 44, height: 46)
                    .contentShape(.rect)
                    .hoverEffect(.highlight)
            }
            .padding(.trailing, 44)
            .frame(height: 46)
            LayerList(editor: editor, list: list, rows: rows, active: editor.activeLayer?.id)
                .mask {
                    // Rows fade out where there is more to scroll to.
                    VStack(spacing: 0) {
                        LinearGradient(colors: [.black.opacity(list.isAtTop ? 1 : 0), .black], startPoint: .top, endPoint: .bottom).frame(height: 14)
                        Rectangle()
                        LinearGradient(colors: [.black, .black.opacity(list.isAtEnd ? 1 : 0)], startPoint: .top, endPoint: .bottom).frame(height: 20)
                    }
                }
        }
        .frame(minWidth: 220, idealWidth: Metrics.panelWidth, minHeight: 140, idealHeight: 400)
    }

    private var rows: [LayerPlace] {
        editor.project.layerTree.reduce(into: []) { result, row in
            // Whatever follows a folded layer stays hidden with it.
            guard !editor.project.ancestors(ofLayer: row.id).contains(where: list.folded.contains) else { return }
            result.append(LayerPlace(id: row.id, depth: row.depth, hasChildren: row.hasChildren))
        }
    }
}

/// What only the list has to know.
@Observable
private final class LayerListState {
    var renaming: UUID?
    var folded: Set<UUID> = []
    var isAtTop = true
    var isAtEnd = true
}

/// Where a layer is in the list.
private struct LayerPlace: Hashable {
    var id: UUID
    var depth: Int
    var hasChildren: Bool
}

// MARK: Rows

private struct LayerCell: View {
    let editor: Editor
    let list: LayerListState
    let place: LayerPlace
    /// Another layer hovers over this one and would follow it.
    let isTarget: Bool

    static let height: CGFloat = 44
    static let indent: CGFloat = 16

    static func inset(depth: Int) -> CGFloat { 10 + CGFloat(min(depth, 4)) * indent }

    var body: some View {
        if let index = editor.project.layerIndex(place.id) {
            let layer = editor.project.layers[index], isActive = layer.id == editor.activeLayer?.id
            HStack(spacing: 0) {
                LayerPicture(layer: layer, sheets: editor.project.sheets)
                    .opacity(layer.isVisible ? 1 : 0.4)
                    .overlay(alignment: .leading) { if place.hasChildren { foldButton.offset(x: -15) } }
                    .padding(.trailing, 9)
                LayerName(editor: editor, list: list, layer: layer, isActive: isActive)
                if layer.isLocked {
                    button("Unlock", "lock.fill", size: .caption, width: 26) { editor.updateLayer(layer.id) { $0.isLocked = false } }
                        .foregroundStyle(.secondary)
                }
                if isActive, list.renaming != layer.id {
                    Menu { LayerMenu(editor: editor, list: list, id: layer.id) } label: { symbol("ellipsis", .callout, width: 30) }
                        .menuOrder(.fixed)
                        .buttonStyle(.plain)
                        .accessibilityLabel("Layer Options")
                }
                button(layer.isVisible ? "Hide" : "Show", layer.isVisible ? "eye" : "eye.slash", size: .callout, width: 36) { editor.toggleLayer(layer.id) }
                    .foregroundStyle(layer.isVisible ? .secondary : .tertiary)
            }
            .padding(.leading, Self.inset(depth: place.depth) + 7)
            .padding(.trailing, 4)
            .frame(height: Self.height)
            .background {
                RoundedRectangle(cornerRadius: 14)
                    .fill(isActive ? AnyShapeStyle(.tint.opacity(0.16)) : AnyShapeStyle(.clear))
                    .strokeBorder(isTarget ? AnyShapeStyle(.tint) : AnyShapeStyle(.clear), lineWidth: 2)
                    .padding(.vertical, 1)
            }
            .padding(.horizontal, 6)
            .contentShape(.rect)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(layer.name)
            .accessibilityAddTraits(isActive ? .isSelected : [])
        }
    }

    private var foldButton: some View {
        let isFolded = list.folded.contains(place.id)
        return Button {
            withAnimation(.snappy(duration: 0.2)) { if isFolded { list.folded.remove(place.id) } else { list.folded.insert(place.id) } }
        } label: {
            Image(systemName: "chevron.right")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(.secondary)
                .rotationEffect(.degrees(isFolded ? 0 : 90))
                .frame(width: 22, height: LayerCell.height)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .offset(x: -5)
        .accessibilityLabel(isFolded ? "Unfold" : "Fold")
    }

    private func button(_ title: LocalizedStringKey, _ name: String, size: Font, width: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) { symbol(name, size, width: width) }
            .buttonStyle(.plain)
            .accessibilityLabel(title)
    }

    private func symbol(_ name: String, _ size: Font, width: CGFloat) -> some View {
        Image(systemName: name)
            .font(size)
            .contentTransition(.symbolEffect(.replace))
            .frame(width: width, height: LayerCell.height)
            .contentShape(.rect)
    }
}

/// The name, which turns into a text field in place.
private struct LayerName: View {
    let editor: Editor
    let list: LayerListState
    let layer: ModelLayer
    let isActive: Bool
    @State private var text = ""
    @State private var selection: TextSelection?
    @FocusState private var isFocused: Bool

    var body: some View {
        Group {
            if list.renaming == layer.id {
                TextField("Name", text: $text, selection: $selection)
                    .focused($isFocused)
                    .submitLabel(.done)
                    .onSubmit(finish)
                    .onAppear {
                        text = layer.name
                        selection = TextSelection(range: text.startIndex..<text.endIndex)
                        isFocused = true
                    }
                    .onChange(of: isFocused) { if !isFocused { finish() } }
            } else {
                Text(layer.name)
                    .fontWeight(isActive ? .semibold : .regular)
                    .foregroundStyle(layer.isVisible ? .primary : .secondary)
                    .lineLimit(1)
            }
        }
        .font(.callout)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func finish() {
        guard list.renaming == layer.id else { return }
        list.renaming = nil
        let name = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty, name != layer.name { editor.updateLayer(layer.id) { $0.name = name } }
    }
}

/// A small picture of what is in a layer. Waits until nobody is drawing before it is made again.
private struct LayerPicture: View {
    let layer: ModelLayer
    let sheets: [Sheet]
    @State private var image: Image?

    var body: some View {
        RoundedRectangle(cornerRadius: 9)
            .fill(.fill.tertiary)
            .overlay { image?.resizable().scaledToFit().padding(1) }
            .frame(width: 32, height: 32)
            .task(id: [layer.mesh.revision] + sheets.flatMap(\.contentKey)) {
                if image != nil { try? await Task.sleep(for: .milliseconds(400)) }
                guard !Task.isCancelled else { return }
                image = Self.picture(of: layer, sheets: sheets)
            }
            .accessibilityHidden(true)
    }

    private static func picture(of layer: ModelLayer, sheets: [Sheet]) -> Image? {
        guard !layer.mesh.isEmpty else { return nil }
        var shown = layer
        shown.isVisible = true
        return Renderer.thumbnail(of: Project(layers: [shown], sheets: sheets, palette: []), size: 80).map { Image(decorative: $0.cgImage, scale: 2) }
    }
}


/// Everything that can be done with a layer. Holding a row is for dragging it, so this opens from a button.
private struct LayerMenu: View {
    let editor: Editor
    let list: LayerListState
    let id: UUID

    var body: some View {
        let project = editor.project
        if let index = project.layerIndex(id) {
            let layer = project.layers[index]
            Button("Rename", systemImage: "pencil") { list.renaming = id }
            if !layer.mesh.isEmpty {
                Button("Select Contents", systemImage: "checkmark.square") { editor.selectContents(ofLayer: id) }
            }
            Button("Duplicate", systemImage: "plus.square.on.square") { editor.duplicateLayer(id) }
            Section {
                Button(layer.isLocked ? "Unlock" : "Lock", systemImage: layer.isLocked ? "lock.open" : "lock") {
                    editor.updateLayer(id) { $0.isLocked.toggle() }
                }
                if project.hasRig {
                    Toggle("Follow Bones", systemImage: "figure.stand", isOn: Binding { layer.ignoresBones != true } set: { editor.setIgnoresBones(!$0, ofLayer: id) })
                }
                if let parent = project.layerIndex(layer.parent).map({ project.layers[$0] }) {
                    Button("Detach from \(parent.name)", systemImage: "arrow.up.left") { editor.moveLayer(id, under: parent.parent, above: parent.id) }
                }
                if let target = project.mergeTarget(ofLayer: id), let below = project.layerIndex(target) {
                    Button("Merge into \(project.layers[below].name)", systemImage: "arrow.down.to.line") { editor.mergeLayer(id, into: target) }
                }
            }
            if project.layers.count > 1 {
                Section { Button("Delete", systemImage: "trash", role: .destructive) { editor.deleteLayer(id) } }
            }
        }
    }
}

// MARK: List

/// The rows with everything a finger can do to them: tapping, scrolling, and dropping one between or onto others.
private struct LayerList: UIViewRepresentable {
    let editor: Editor
    let list: LayerListState
    let rows: [LayerPlace]
    let active: UUID?

    func makeCoordinator() -> Coordinator { Coordinator(editor: editor, list: list) }
    func makeUIView(context: Context) -> UICollectionView { context.coordinator.makeView() }
    func updateUIView(_ view: UICollectionView, context: Context) { context.coordinator.show(rows, active: active, in: view) }

    final class Coordinator: NSObject, UICollectionViewDelegate, UICollectionViewDragDelegate, UICollectionViewDropDelegate {
        private let editor: Editor
        private let list: LayerListState
        private var rows: [LayerPlace] = []
        private var active: UUID?
        private var source: UICollectionViewDiffableDataSource<Int, UUID>!
        private let mark = UIView()
        private var lastTap: (id: UUID, time: Date)?

        /// Where a dragged layer would go.
        private enum Drop: Equatable {
            case onto(Int)
            /// Above the row with this number, or below all rows.
            case between(Int)
        }
        private var drop: Drop?

        init(editor: Editor, list: LayerListState) {
            (self.editor, self.list) = (editor, list)
            super.init()
        }

        func makeView() -> UICollectionView {
            var layout = UICollectionLayoutListConfiguration(appearance: .plain)
            layout.showsSeparators = false
            layout.backgroundColor = .clear
            let view = UICollectionView(frame: .zero, collectionViewLayout: UICollectionViewCompositionalLayout.list(using: layout))
            view.backgroundColor = .clear
            view.contentInset = UIEdgeInsets(top: 0, left: 0, bottom: 8, right: 0)
            view.showsVerticalScrollIndicator = false
            view.delegate = self
            view.dragDelegate = self
            view.dropDelegate = self
            view.dragInteractionEnabled = true
            view.accessibilityIdentifier = "layers"

            let cells = UICollectionView.CellRegistration<UICollectionViewListCell, UUID> { [weak self] cell, _, id in
                cell.backgroundConfiguration = .clear()
                cell.configurationUpdateHandler = { [weak self] cell, _ in self?.configure(cell, id) }
            }
            source = UICollectionViewDiffableDataSource(collectionView: view) { view, path, id in
                view.dequeueConfiguredReusableCell(using: cells, for: path, item: id)
            }
            mark.layer.cornerRadius = 1.5
            mark.isHidden = true
            mark.isUserInteractionEnabled = false
            view.addSubview(mark)
            return view
        }

        private func configure(_ cell: UICollectionViewCell, _ id: UUID) {
            guard let index = rows.firstIndex(where: { $0.id == id }) else { return }
            cell.contentConfiguration = UIHostingConfiguration {
                LayerCell(editor: editor, list: list, place: rows[index], isTarget: drop == .onto(index))
            }
            .margins(.all, 0)
            .minSize(width: 0, height: 0)
        }

        func show(_ next: [LayerPlace], active: UUID?, in view: UICollectionView) {
            if next != rows {
                let old = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0) })
                let isFirst = rows.isEmpty
                rows = next
                var snapshot = NSDiffableDataSourceSnapshot<Int, UUID>()
                snapshot.appendSections([0])
                snapshot.appendItems(next.map(\.id))
                snapshot.reconfigureItems(next.filter { place in old[place.id].map { $0 != place } ?? false }.map(\.id))
                source.apply(snapshot, animatingDifferences: !isFirst && view.window != nil) { [weak self, weak view] in view.map { self?.scrollViewDidScroll($0) } }
            }
            guard active != self.active else { return }
            self.active = active
            // A list that has just been made has no size yet.
            if view.bounds.isEmpty { DispatchQueue.main.async { [weak self] in self?.reveal(active, in: view, animated: false) } } else { reveal(active, in: view, animated: true) }
        }

        private func reveal(_ id: UUID?, in view: UICollectionView, animated: Bool) {
            guard let index = rows.firstIndex(where: { $0.id == id }) else { return }
            let path = IndexPath(item: index, section: 0)
            if let frame = view.layoutAttributesForItem(at: path)?.frame, !view.bounds.contains(frame) {
                view.scrollToItem(at: path, at: .centeredVertically, animated: animated)
            }
        }

        func scrollViewDidScroll(_ view: UIScrollView) {
            let isAtTop = view.contentOffset.y <= 2, isAtEnd = view.contentOffset.y + view.bounds.height >= view.contentSize.height - 2
            if list.isAtTop != isAtTop { list.isAtTop = isAtTop }
            if list.isAtEnd != isAtEnd { list.isAtEnd = isAtEnd }
        }

        // MARK: Tapping

        func collectionView(_ view: UICollectionView, didSelectItemAt path: IndexPath) {
            view.deselectItem(at: path, animated: false)
            let id = rows[path.item].id
            if let lastTap, lastTap.id == id, lastTap.time.timeIntervalSinceNow > -0.4 {
                self.lastTap = nil
                list.renaming = id
            } else {
                lastTap = (id, .now)
                editor.activateLayer(id)
            }
        }

        // MARK: Dragging

        func collectionView(_ view: UICollectionView, itemsForBeginning session: UIDragSession, at path: IndexPath) -> [UIDragItem] {
            let id = rows[path.item].id
            guard list.renaming == nil else { return [] }
            let item = UIDragItem(itemProvider: NSItemProvider())
            item.localObject = id
            return [item]
        }

        func collectionView(_ view: UICollectionView, dragPreviewParametersForItemAt path: IndexPath) -> UIDragPreviewParameters? {
            let parameters = UIDragPreviewParameters()
            parameters.backgroundColor = .clear
            if let cell = view.cellForItem(at: path) { parameters.visiblePath = UIBezierPath(roundedRect: cell.bounds.insetBy(dx: 6, dy: 1), cornerRadius: 14) }
            return parameters
        }

        private func dragged(_ session: UIDropSession) -> UUID? { session.localDragSession?.items.first?.localObject as? UUID }

        func collectionView(_ view: UICollectionView, canHandle session: UIDropSession) -> Bool { dragged(session) != nil }

        func collectionView(_ view: UICollectionView, dropSessionDidUpdate session: UIDropSession, withDestinationIndexPath path: IndexPath?) -> UICollectionViewDropProposal {
            let next = dragged(session).flatMap { place(at: session.location(in: view), for: $0) }
            show(next, in: view)
            return UICollectionViewDropProposal(operation: next == nil ? .cancel : .move, intent: .unspecified)
        }

        /// The middle of a row takes the layer in. Close to its edges the layer goes above or below it.
        private func place(at point: CGPoint, for id: UUID) -> Drop? {
            guard !rows.isEmpty else { return nil }
            let family = editor.project.followers(ofLayer: id).union([id])
            let position = max(point.y / LayerCell.height, 0), row = min(Int(position), rows.count - 1), share = position - CGFloat(row)
            if share > 0.3, share < 0.7 { return family.contains(rows[row].id) ? nil : .onto(row) }
            let gap = share < 0.5 ? row : row + 1
            // Below a layer with children, the first child is the next row, so this lands inside as well.
            if gap < rows.count, rows[gap].id != id, family.contains(rows[gap].id) { return nil }
            return .between(gap)
        }

        private func show(_ next: Drop?, in view: UICollectionView) {
            guard next != drop else { return }
            let old = drop
            drop = next
            for case .onto(let row) in [old, next].compactMap(\.self) { view.cellForItem(at: IndexPath(item: row, section: 0))?.setNeedsUpdateConfiguration() }
            guard case .between(let gap) = next else { return mark.isHidden = true }
            let depth = gap < rows.count ? rows[gap].depth : 0, left = LayerCell.inset(depth: depth) + 8
            mark.backgroundColor = view.tintColor
            mark.frame = CGRect(x: left, y: CGFloat(gap) * LayerCell.height - 1.5, width: view.bounds.width - left - 14, height: 3)
            mark.isHidden = false
            view.bringSubviewToFront(mark)
        }

        func collectionView(_ view: UICollectionView, dropSessionDidExit session: UIDropSession) { show(nil, in: view) }
        func collectionView(_ view: UICollectionView, dropSessionDidEnd session: UIDropSession) { show(nil, in: view) }

        func collectionView(_ view: UICollectionView, performDropWith coordinator: UICollectionViewDropCoordinator) {
            guard let id = dragged(coordinator.session), let drop else { return }
            show(nil, in: view)
            switch drop {
            case .onto(let row):
                list.folded.remove(rows[row].id)
                editor.moveLayer(id, under: rows[row].id, above: editor.project.layerTree.first { $0.layer.parent == rows[row].id && $0.id != id }?.id)
            case .between(let gap) where gap < rows.count:
                // Next to the row below, unless that is the layer itself.
                guard rows[gap].id != id, let below = editor.project.layerIndex(rows[gap].id) else { return }
                editor.moveLayer(id, under: editor.project.layers[below].parent, above: rows[gap].id)
            case .between:
                editor.moveLayer(id, under: nil, above: nil)
            }
        }
    }
}

/// One layer in a list of pixel layers.
struct LayerRow: View {
    static let height: CGFloat = 46

    let name: String
    let isActive: Bool
    let isVisible: Bool
    let isLocked: Bool
    let toggleVisibility: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Text(name)
                .fontWeight(isActive ? .semibold : .regular)
                .foregroundStyle(isActive ? AnyShapeStyle(.tint) : isVisible ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                .lineLimit(1)
            Spacer()
            if isLocked {
                Image(systemName: "lock.fill").font(.footnote).foregroundStyle(.secondary).accessibilityLabel("Locked")
            }
            Button(action: toggleVisibility) {
                Image(systemName: isVisible ? "eye" : "eye.slash")
                    .foregroundStyle(isVisible ? .secondary : .tertiary)
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 36, height: 36)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isVisible ? "Hide" : "Show")
        }
        .frame(height: LayerRow.height)
        .listRowInsets(EdgeInsets(top: 0, leading: 20, bottom: 0, trailing: 14))
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }
}
