import SwiftUI
import UniformTypeIdentifiers

/// The scene as an outline that can stay open while people work: objects, and below each one its layers.
/// It fills the space it is given.
///
/// The last 44 points of the header belong to the button that closes the panel around it.
struct LayersView: View {
    let editor: Editor
    @State private var list: OutlineState

    init(editor: Editor) {
        self.editor = editor
        _list = State(initialValue: OutlineState(editor.project))
    }

    var body: some View {
        VStack(spacing: 0) {
            OutlineHeader(editor: editor, canPaste: list.canPaste)
            OutlineList(editor: editor, list: list, rows: editor.project.outline(folded: list.folded(in: editor.project), openLinks: list.openLinks), active: editor.markedRow)
                .mask {
                    // Rows fade out where there is more to scroll to.
                    VStack(spacing: 0) {
                        LinearGradient(colors: [.black.opacity(list.isAtTop ? 1 : 0), .black], startPoint: .top, endPoint: .bottom).frame(height: 14)
                        Rectangle()
                        LinearGradient(colors: [.black, .black.opacity(list.isAtEnd ? 1 : 0)], startPoint: .top, endPoint: .bottom).frame(height: 20)
                    }
                }
            ReferenceRows(references: editor.references)
        }
        .frame(minWidth: 220, idealWidth: Metrics.panelWidth, minHeight: 140, idealHeight: 400)
        .onChange(of: editor.project.activeObjectID) { list.open(editor.project.activeObjectID) }
        .onAppear { list.canPaste = editor.canPasteObjects }
        // The clipboard may also have changed in another app.
        .onReceive(NotificationCenter.default.publisher(for: UIPasteboard.changedNotification)) { _ in list.canPaste = editor.canPasteObjects }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in list.canPaste = editor.canPasteObjects }
    }
}

/// What only the list has to know.
@Observable
private final class OutlineState {
    /// The layer or object whose name is being edited.
    var renaming: UUID?
    /// Objects whose layers somebody wants to see.
    private var unfoldedObjects: Set<UUID> = []
    private var foldedLayers: Set<UUID> = []
    /// Linked copies that each have a row of their own.
    var openLinks: Set<UUID> = []
    /// The object that only shows its layers because it is in hand. The next one takes its place, which keeps big scenes short.
    private var opened: UUID?
    var canPaste = false
    var isAtTop = true
    var isAtEnd = true

    init(_ project: Project) { opened = project.activeObjectID }

    /// Everything that hides what is inside of it.
    func folded(in project: Project) -> Set<UUID> {
        foldedLayers.union(project.objects.map(\.id).filter { !isUnfolded($0) })
    }

    private func isUnfolded(_ object: UUID) -> Bool { object == opened || unfoldedObjects.contains(object) }

    func isFolded(_ item: Project.OutlineRow.Item) -> Bool {
        switch item {
        case .object(let id): !isUnfolded(id)
        case .layer(let id): foldedLayers.contains(id)
        }
    }

    func open(_ object: UUID) { opened = object }

    func setFolded(_ isFolded: Bool, _ item: Project.OutlineRow.Item) {
        switch item {
        case .object(let id):
            if id == opened { opened = nil }
            if isFolded { unfoldedObjects.remove(id) } else { unfoldedObjects.insert(id) }
        case .layer(let id):
            if isFolded { foldedLayers.insert(id) } else { foldedLayers.remove(id) }
        }
    }
}

private struct OutlineHeader: View {
    let editor: Editor
    let canPaste: Bool

    var body: some View {
        HStack(spacing: 0) {
            Text("Scene")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
                .padding(.leading, 18)
            Spacer()
            Menu {
                Button("New Layer", systemImage: "square.3.layers.3d") { editor.addLayer() }
                Button("New Object", systemImage: "cube") { editor.addObject() }
                Section {
                    Button("Collision", systemImage: "cube.transparent") { editor.addCollision(to: editor.project.activeObjectID) }
                        .disabled(editor.project.activeObject.isEmpty)
                    Button("Empty Collision", systemImage: "square.dashed") { editor.addCollision(nil, to: editor.project.activeObjectID) }
                }
                if canPaste { Button("Paste Object", systemImage: "document.on.clipboard") { editor.pasteObjects() } }
            } label: {
                Image(systemName: "plus")
                    .font(.body.weight(.medium))
                    .frame(width: 44, height: 46)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .menuOrder(.fixed)
            .hoverEffect(.highlight)
            .accessibilityLabel("Add")
        }
        .padding(.trailing, 44)
        .frame(height: 46)
    }
}

// MARK: Rows

private struct OutlineCell: View {
    let editor: Editor
    let list: OutlineState
    let row: Project.OutlineRow
    /// A layer hovers over this one and would go inside.
    let isTarget: Bool

    static let height: CGFloat = 44
    static let indent: CGFloat = 16

    static func inset(depth: Int) -> CGFloat { 10 + CGFloat(min(depth, 5)) * indent }

    var body: some View {
        switch row.item {
        case .object(let id):
            if let index = editor.project.objectIndex(id) { objectRow(editor.project.objects[index]) }
        case .layer(let id):
            if let layer = editor.project.object(ofLayer: id)?.layers.first(where: { $0.id == id }) { layerRow(layer) }
        }
    }

    private func objectRow(_ object: SceneObject) -> some View {
        let isActive = object.id == editor.project.activeObjectID
        return content(isVisible: object.isVisible, isActive: editor.isMarked(object.id)) {
            OutlinePicture(layers: object.layers.filter(\.isShown), sheets: editor.project.sheets, isActive: isActive)
        } name: {
            OutlineName(list: list, id: object.id, name: object.name, isStrong: true, isVisible: object.isVisible) { name in
                editor.updateObject(object.id) { $0.name = name }
            }
        } options: {
            if row.copies > 1, let group = object.link?.group { linkButton(group) }
            if isActive, list.renaming != object.id { options("Object Options") { ObjectMenu(editor: editor, list: list, id: object.id) } }
        } toggle: {
            editor.updateObject(object.id) { $0.isVisible.toggle() }
        }
        .accessibilityLabel(object.name)
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }

    private func layerRow(_ layer: ModelLayer) -> some View {
        let isActive = editor.isMarked(layer.id)
        return content(isVisible: layer.isVisible, isActive: isActive) {
            if let collision = layer.collision {
                Image(systemName: "cube.transparent")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(Color(uiColor: collision.hue.uiColor))
                    .frame(width: 32, height: 32)
                    .background(Color(uiColor: collision.hue.uiColor).opacity(0.14), in: .rect(cornerRadius: 9))
            } else {
                OutlinePicture(layers: [layer], sheets: editor.project.sheets)
            }
        } name: {
            OutlineName(list: list, id: layer.id, name: layer.name, isStrong: isActive, isVisible: layer.isVisible) { name in
                editor.updateLayer(layer.id) { $0.name = name }
            }
        } options: {
            if layer.isLocked {
                button("Unlock", "lock.fill", size: .caption, width: 26) { editor.updateLayer(layer.id) { $0.isLocked = false } }
                    .foregroundStyle(.secondary)
            }
            if isActive, list.renaming != layer.id { options("Layer Options") { LayerMenu(editor: editor, list: list, id: layer.id) } }
        } toggle: {
            editor.toggleLayer(layer.id)
        }
        .accessibilityLabel(layer.name)
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }

    private func content(
        isVisible: Bool, isActive: Bool, @ViewBuilder picture: () -> some View, @ViewBuilder name: () -> some View, @ViewBuilder options: () -> some View,
        toggle: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 0) {
            picture()
                .opacity(isVisible ? 1 : 0.4)
                .overlay(alignment: .leading) { if row.hasChildren { foldButton.offset(x: -20) } }
                .padding(.trailing, 9)
            name()
            options()
            button(isVisible ? "Hide" : "Show", isVisible ? "eye" : "eye.slash", size: .callout, width: 36, action: toggle)
                .foregroundStyle(isVisible ? .secondary : .tertiary)
        }
        .padding(.leading, Self.inset(depth: row.depth) + 7)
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
    }

    /// How many linked copies there are. A tap gives each of them a row, or puts them together again.
    private func linkButton(_ group: UUID) -> some View {
        let isOpen = list.openLinks.contains(group)
        return Button {
            withAnimation(.snappy(duration: 0.2)) { list.openLinks.formSymmetricDifference([group]) }
        } label: {
            HStack(spacing: 3) {
                Image(systemName: "link").font(.system(size: 9, weight: .bold))
                Text(row.copies, format: .number).font(.caption.weight(.semibold).monospacedDigit())
            }
            .foregroundStyle(isOpen ? AnyShapeStyle(.white) : AnyShapeStyle(.tint))
            .padding(.horizontal, 7)
            .frame(height: 20)
            .background(isOpen ? AnyShapeStyle(.tint) : AnyShapeStyle(.tint.opacity(0.16)), in: .capsule)
            .padding(.horizontal, 3)
            .frame(height: Self.height)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Linked Copies")
        .accessibilityValue(Text(row.copies, format: .number))
    }

    private var foldButton: some View {
        let isFolded = list.isFolded(row.item)
        return Button {
            withAnimation(.snappy(duration: 0.2)) { list.setFolded(!isFolded, row.item) }
        } label: {
            Image(systemName: "chevron.right")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(.secondary)
                .rotationEffect(.degrees(isFolded ? 0 : 90))
                .frame(width: 22, height: Self.height)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isFolded ? "Unfold" : "Fold")
    }

    private func options(_ title: LocalizedStringKey, @ViewBuilder menu: () -> some View) -> some View {
        Menu(content: menu) { symbol("ellipsis", .callout, width: 30) }
            .menuOrder(.fixed)
            .buttonStyle(.plain)
            .accessibilityLabel(title)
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
            .frame(width: width, height: Self.height)
            .contentShape(.rect)
    }
}

/// The name, which turns into a text field in place.
private struct OutlineName: View {
    let list: OutlineState
    let id: UUID
    let name: String
    let isStrong: Bool
    let isVisible: Bool
    let rename: (String) -> Void
    @State private var text = ""
    @State private var selection: TextSelection?
    @FocusState private var isFocused: Bool

    var body: some View {
        Group {
            if list.renaming == id {
                TextField("Name", text: $text, selection: $selection)
                    .focused($isFocused)
                    .submitLabel(.done)
                    .onSubmit(finish)
                    .onAppear {
                        text = name
                        selection = TextSelection(range: text.startIndex..<text.endIndex)
                        isFocused = true
                    }
                    .onChange(of: isFocused) { if !isFocused { finish() } }
            } else {
                Text(name)
                    .fontWeight(isStrong ? .semibold : .regular)
                    .foregroundStyle(isVisible ? .primary : .secondary)
                    .lineLimit(1)
            }
        }
        .font(.callout)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func finish() {
        guard list.renaming == id else { return }
        list.renaming = nil
        let next = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !next.isEmpty, next != name { rename(next) }
    }
}

/// A small picture of some layers. Waits until nobody is drawing before it is made again.
private struct OutlinePicture: View {
    let layers: [ModelLayer]
    let sheets: [Sheet]
    /// Marks the object in hand.
    var isActive = false
    @State private var image: Image?

    var body: some View {
        RoundedRectangle(cornerRadius: 9)
            .fill(.fill.tertiary)
            .strokeBorder(isActive ? AnyShapeStyle(.tint) : AnyShapeStyle(.clear), lineWidth: 1.5)
            .overlay { image?.resizable().scaledToFit().padding(1.5) }
            .frame(width: 32, height: 32)
            .task(id: layers.map(\.mesh.revision) as [AnyHashable] + sheets.flatMap(\.contentKey)) {
                if image != nil { try? await Task.sleep(for: .milliseconds(400)) }
                guard !Task.isCancelled else { return }
                image = Self.picture(of: layers, sheets: sheets)
            }
            .accessibilityHidden(true)
    }

    private static func picture(of layers: [ModelLayer], sheets: [Sheet]) -> Image? {
        guard layers.contains(where: { !$0.mesh.isEmpty }) else { return nil }
        let shown = layers.map { layer in
            var layer = layer
            layer.isVisible = true
            return layer
        }
        return Renderer.thumbnail(of: Project(layers: shown, sheets: sheets, palette: []), size: 80).map { Image(decorative: $0.cgImage, scale: 2) }
    }
}

/// Everything that can be done with an object as a whole.
private struct ObjectMenu: View {
    let editor: Editor
    let list: OutlineState
    let id: UUID

    var body: some View {
        FocusButton(editor: editor, item: .object(id))
        Button("Rename", systemImage: "pencil") { list.renaming = id }
        Button("Duplicate", systemImage: "plus.square.on.square") { editor.duplicateObject(id) }
        LinkMenu(editor: editor, objects: [id])
        Section {
            Button("Add Collision", systemImage: "cube.transparent") { editor.addCollision(to: id) }
                .disabled(editor.project.objects.first { $0.id == id }?.isEmpty != false)
            Button("Add Empty Collision", systemImage: "square.dashed") { editor.addCollision(nil, to: id) }
        }
        Section {
            Button("Copy", systemImage: "document.on.document") { editor.copyObject(id) }
            if list.canPaste { Button("Paste", systemImage: "document.on.clipboard") { editor.pasteObjects() } }
        }
        Button("Save to Library", systemImage: "shippingbox") { editor.saveToLibrary(id) }
        if editor.mode == .model, !editor.project.activeObject.isEmpty {
            Button("Paint with It", systemImage: "tree") { editor.modeling.paint(with: .object(id)) }
        }
        Section { Button("Delete", systemImage: "trash", role: .destructive) { editor.deleteObject(id) } }
    }
}

/// Making linked copies, and what can be done with those that are there.
struct LinkMenu: View {
    let editor: Editor
    let objects: Set<UUID>

    var body: some View {
        Button { editor.modeling.select(objects: editor.duplicateObjects(objects, linked: true)) } label: {
            Text("Linked Copy")
            Text("Changes together with the original")
            Image(systemName: "link.badge.plus")
        }
        if objects.contains(where: editor.hasLinkedCopies) {
            Section {
                Button("Select Linked Copies", systemImage: "link") {
                    editor.modeling.select(objects: Set(objects.flatMap(editor.project.linkedCopies)))
                }
                Button("Make Independent", systemImage: "personalhotspot.slash") { editor.unlinkObjects(objects) }
            }
        }
    }
}

/// Everything that can be done with a layer. Holding a row is for dragging it, so this opens from a button.
private struct LayerMenu: View {
    let editor: Editor
    let list: OutlineState
    let id: UUID

    var body: some View {
        let project = editor.project
        if let index = project.layerIndex(id) {
            let layer = project.layers[index]
            FocusButton(editor: editor, item: .layer(id))
            Button("Rename", systemImage: "pencil") { list.renaming = id }
            if !layer.mesh.isEmpty {
                Button("Select Contents", systemImage: "checkmark.square") { editor.selectContents(ofLayer: id) }
            }
            Button("Duplicate", systemImage: "plus.square.on.square") { editor.duplicateLayer(id) }
            if layer.isCollision {
                CollisionShapeMenu(editor: editor, layer: layer)
                CollisionColorMenu(editor: editor, layer: layer)
            }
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

/// Lets the camera circle an object or a layer.
private struct FocusButton: View {
    let editor: Editor
    let item: Project.OutlineRow.Item

    var body: some View {
        if editor.project.part(item) != nil {
            Button("Focus", systemImage: "camera") { editor.focus(on: item) }
        }
    }
}

// MARK: List

/// The rows with everything a finger can do to them: tapping, scrolling, and dropping one between or onto others.
private struct OutlineList: UIViewRepresentable {
    let editor: Editor
    let list: OutlineState
    let rows: [Project.OutlineRow]
    /// The layer in hand.
    let active: UUID?

    func makeCoordinator() -> Coordinator { Coordinator(editor: editor, list: list) }
    func makeUIView(context: Context) -> UICollectionView { context.coordinator.makeView() }
    func updateUIView(_ view: UICollectionView, context: Context) { context.coordinator.show(rows, active: active, in: view) }

    final class Coordinator: NSObject, UICollectionViewDelegate, UICollectionViewDragDelegate, UICollectionViewDropDelegate {
        private let editor: Editor
        private let list: OutlineState
        private var rows: [Project.OutlineRow] = []
        private var active: UUID?
        /// The layer in hand has changed, but its row has not been on screen since.
        private var isBehind = false
        private var source: UICollectionViewDiffableDataSource<Int, Project.OutlineRow.Item>!
        private let mark = UIView()
        private var lastTap: (id: UUID, time: Date)?

        /// Where something that is dragged would go.
        private enum Drop: Equatable {
            /// Into the row with this number.
            case onto(Int)
            /// Above the row with this number, or below all rows.
            case between(Int)
        }
        private var drop: Drop?

        init(editor: Editor, list: OutlineState) {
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

            let cells = UICollectionView.CellRegistration<UICollectionViewListCell, Project.OutlineRow.Item> { [weak self] cell, _, item in
                cell.backgroundConfiguration = .clear()
                cell.configurationUpdateHandler = { [weak self] cell, _ in self?.configure(cell, item) }
            }
            source = UICollectionViewDiffableDataSource(collectionView: view) { view, path, item in
                view.dequeueConfiguredReusableCell(using: cells, for: path, item: item)
            }
            mark.layer.cornerRadius = 1.5
            mark.isHidden = true
            mark.isUserInteractionEnabled = false
            view.addSubview(mark)
            return view
        }

        private func configure(_ cell: UICollectionViewCell, _ item: Project.OutlineRow.Item) {
            guard let index = rows.firstIndex(where: { $0.item == item }) else { return }
            cell.contentConfiguration = UIHostingConfiguration {
                OutlineCell(editor: editor, list: list, row: rows[index], isTarget: drop == .onto(index))
            }
            .margins(.all, 0)
            .minSize(width: 0, height: 0)
        }

        func show(_ next: [Project.OutlineRow], active: UUID?, in view: UICollectionView) {
            if next != rows {
                let old = Dictionary(uniqueKeysWithValues: rows.map { ($0.item, $0) })
                let isFirst = rows.isEmpty
                rows = next
                var snapshot = NSDiffableDataSourceSnapshot<Int, Project.OutlineRow.Item>()
                snapshot.appendSections([0])
                snapshot.appendItems(next.map(\.item))
                snapshot.reconfigureItems(next.filter { row in old[row.item].map { $0 != row } ?? false }.map(\.item))
                source.apply(snapshot, animatingDifferences: !isFirst && view.window != nil) { [weak self, weak view] in view.map { self?.scrollViewDidScroll($0) } }
            }
            if active != self.active { (self.active, isBehind) = (active, true) }
            // An object that has just been taken in hand unfolds a moment later, and only then its layers have rows.
            guard isBehind, rows.contains(where: { $0.item.id == active }) else { return }
            isBehind = false
            let isNew = view.bounds.isEmpty
            DispatchQueue.main.async { [weak self] in self?.reveal(active, in: view, animated: !isNew) }
        }

        /// Scrolls to a layer, together with the name of its object if there is room for both.
        private func reveal(_ id: UUID?, in view: UICollectionView, animated: Bool) {
            guard let index = rows.firstIndex(where: { $0.item.id == id }), !view.bounds.isEmpty else { return }
            let first = rows.firstIndex { $0.object == rows[index].object }!
            func area(_ rows: ClosedRange<Int>) -> CGRect {
                CGRect(x: 0, y: CGFloat(rows.lowerBound) * OutlineCell.height, width: 1, height: CGFloat(rows.count) * OutlineCell.height)
            }
            let both = area(first...index)
            view.scrollRectToVisible((both.height <= view.bounds.height ? both : area(index...index)).insetBy(dx: 0, dy: -8), animated: animated)
        }

        func scrollViewDidScroll(_ view: UIScrollView) {
            let isAtTop = view.contentOffset.y <= 2, isAtEnd = view.contentOffset.y + view.bounds.height >= view.contentSize.height - 2
            if list.isAtTop != isAtTop { list.isAtTop = isAtTop }
            if list.isAtEnd != isAtEnd { list.isAtEnd = isAtEnd }
        }

        // MARK: Tapping

        func collectionView(_ view: UICollectionView, didSelectItemAt path: IndexPath) {
            view.deselectItem(at: path, animated: false)
            let item = rows[path.item].item
            if let lastTap, lastTap.id == item.id, lastTap.time.timeIntervalSinceNow > -0.4 {
                self.lastTap = nil
                list.renaming = item.id
                return
            }
            lastTap = (item.id, .now)
            switch item {
            case .object(let id): if editor.selectsWhole { editor.modeling.select(objects: [id]) } else { editor.activate(id) }
            case .layer(let id): if editor.selectsWhole { editor.modeling.select(layers: [id]) } else { editor.activateLayer(id) }
            }
        }

        // MARK: Dragging

        func collectionView(_ view: UICollectionView, itemsForBeginning session: UIDragSession, at path: IndexPath) -> [UIDragItem] {
            guard list.renaming == nil else { return [] }
            let item = UIDragItem(itemProvider: NSItemProvider())
            item.localObject = rows[path.item].item
            return [item]
        }

        func collectionView(_ view: UICollectionView, dragPreviewParametersForItemAt path: IndexPath) -> UIDragPreviewParameters? {
            let parameters = UIDragPreviewParameters()
            parameters.backgroundColor = .clear
            if let cell = view.cellForItem(at: path) { parameters.visiblePath = UIBezierPath(roundedRect: cell.bounds.insetBy(dx: 6, dy: 1), cornerRadius: 14) }
            return parameters
        }

        private func dragged(_ session: UIDropSession) -> Project.OutlineRow.Item? { session.localDragSession?.items.first?.localObject as? Project.OutlineRow.Item }

        func collectionView(_ view: UICollectionView, canHandle session: UIDropSession) -> Bool { dragged(session) != nil }

        func collectionView(_ view: UICollectionView, dropSessionDidUpdate session: UIDropSession, withDestinationIndexPath path: IndexPath?) -> UICollectionViewDropProposal {
            let next = dragged(session).flatMap { item in
                switch item {
                case .object(let id): place(at: session.location(in: view), forObject: id)
                case .layer(let id): place(at: session.location(in: view), forLayer: id)
                }
            }
            show(next, in: view)
            return UICollectionViewDropProposal(operation: next == nil ? .cancel : .move, intent: .unspecified)
        }

        private func position(of point: CGPoint) -> (row: Int, share: CGFloat) {
            let position = max(point.y / OutlineCell.height, 0), row = min(Int(position), rows.count - 1)
            return (row, position - CGFloat(row))
        }

        /// The middle of a row takes the layer in. Close to its edges the layer goes above or below it.
        private func place(at point: CGPoint, forLayer id: UUID) -> Drop? {
            guard !rows.isEmpty, let object = editor.project.object(ofLayer: id)?.id else { return nil }
            let family = editor.project.focusing(on: object).followers(ofLayer: id).union([id]), (row, share) = position(of: point)
            let isObject = rows[row].depth == 0
            // Nothing goes above the first object, so its whole row takes layers in.
            if isObject && share < 0.7 && (row == 0 || share > 0.3) || !isObject && share > 0.3 && share < 0.7 {
                return family.contains(rows[row].item.id) ? nil : .onto(row)
            }
            let gap = share < 0.5 ? row : row + 1
            if gap < rows.count, rows[gap].item.id != id, family.contains(rows[gap].item.id) { return nil }
            return .between(gap)
        }

        /// Objects only go between other objects.
        private func place(at point: CGPoint, forObject id: UUID) -> Drop? {
            guard !rows.isEmpty else { return nil }
            let row = position(of: point).row, object = rows[row].object
            let first = rows.firstIndex { $0.object == object }!, end = rows.lastIndex { $0.object == object }! + 1
            return .between(point.y / OutlineCell.height < CGFloat(first + end) / 2 ? first : end)
        }

        private func show(_ next: Drop?, in view: UICollectionView) {
            guard next != drop else { return }
            let old = drop
            drop = next
            for case .onto(let row) in [old, next].compactMap(\.self) { view.cellForItem(at: IndexPath(item: row, section: 0))?.setNeedsUpdateConfiguration() }
            guard case .between(let gap) = next else { return mark.isHidden = true }
            let left = OutlineCell.inset(depth: gap < rows.count ? rows[gap].depth : 0) + 8
            mark.backgroundColor = view.tintColor
            mark.frame = CGRect(x: left, y: CGFloat(gap) * OutlineCell.height - 1.5, width: view.bounds.width - left - 14, height: 3)
            mark.isHidden = false
            view.bringSubviewToFront(mark)
        }

        func collectionView(_ view: UICollectionView, dropSessionDidExit session: UIDropSession) { show(nil, in: view) }
        func collectionView(_ view: UICollectionView, dropSessionDidEnd session: UIDropSession) { show(nil, in: view) }

        func collectionView(_ view: UICollectionView, performDropWith coordinator: UICollectionViewDropCoordinator) {
            guard let item = dragged(coordinator.session), let drop else { return }
            show(nil, in: view)
            switch (item, drop) {
            case (.object(let id), .between(let gap)):
                let other = gap < rows.count ? rows[gap].object : nil
                if other != id { editor.moveObject(id, above: other) }
            case (.object, .onto): break
            case (.layer(let id), .onto(let row)):
                let target = rows[row], tree = editor.project.focusing(on: target.object).layerTree
                // An object unfolds by itself, because it is the one in hand from now on.
                if target.depth > 0 { list.setFolded(false, target.item) }
                let parent: UUID? = target.depth == 0 ? nil : target.item.id
                editor.moveLayer(id, toObject: target.object, under: parent, above: tree.first { $0.layer.parent == parent && $0.id != id }?.id)
            case (.layer(let id), .between(let gap)):
                if gap < rows.count, case .layer(let below) = rows[gap].item {
                    // Next to the row below, unless that is the layer itself.
                    guard below != id else { return }
                    let parent = editor.project.object(ofLayer: below)?.layers.first { $0.id == below }?.parent
                    editor.moveLayer(id, toObject: rows[gap].object, under: parent, above: below)
                } else if gap > 0 {
                    // The end of the object above.
                    editor.moveLayer(id, toObject: rows[gap - 1].object, under: nil, above: nil)
                }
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
