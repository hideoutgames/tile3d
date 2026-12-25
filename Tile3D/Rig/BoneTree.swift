import SwiftUI

/// All bones, with everything a finger can do to them: tapping one takes it in hand, holding it shows what else there is, and dragging it
/// hangs it somewhere else.
struct BoneTree: UIViewRepresentable {
    struct Row: Equatable {
        var id: Int
        var name: String
        var depth: Int
        /// Where the bone is in the skeleton, which gives it its color.
        var number: Int
        /// Nothing follows this bone.
        var isIdle: Bool
    }

    /// Room below the last row, where a bone hangs from nothing.
    static let end: CGFloat = 10

    let rigging: RigController
    let rows: [Row]
    let selected: Int?
    @Binding var isAtEnd: Bool

    func makeCoordinator() -> Coordinator { Coordinator(rigging: rigging) { isAtEnd = $0 } }
    func makeUIView(context: Context) -> UICollectionView { context.coordinator.makeView() }
    func updateUIView(_ view: UICollectionView, context: Context) { context.coordinator.show(rows, selected: selected, in: view) }

    /// What a drag carries. Nothing else in the app knows what to do with it.
    private struct Dragged { var bone: Int }

    /// Where a bone that is dragged would go.
    enum Drop: Equatable {
        /// Becomes a child of the row with this number.
        case onto(Int)
        /// Above the row with this number or below all of them, with a parent and above one of its children.
        case between(Int, parent: Int?, sibling: Int?, depth: Int)
    }

    /// Finds the place for a bone. `position` counts in rows from the upper edge.
    static func drop(_ id: Int, at position: CGFloat, in rows: [Row], parent: (Int) -> Int?) -> Drop? {
        guard !rows.isEmpty else { return nil }
        // Below everything, a bone hangs from nothing.
        guard position <= CGFloat(rows.count) else { return .between(rows.count, parent: nil, sibling: nil, depth: 0) }
        /// The rows of a bone and of everything that hangs from it.
        func extent(of row: Int) -> Range<Int> {
            var end = row + 1
            while end < rows.count, rows[end].depth > rows[row].depth { end += 1 }
            return row..<end
        }
        func above(_ row: Int) -> Drop? {
            rows[row].id == id ? nil : .between(row, parent: parent(rows[row].id), sibling: rows[row].id, depth: rows[row].depth)
        }
        let row = min(max(Int(position), 0), rows.count - 1), own = extent(of: row)
        // No bone can hang from itself.
        if let start = rows.firstIndex(where: { $0.id == id }), extent(of: start).contains(row) { return nil }
        switch OutlineZone(share: max(position, 0) - CGFloat(row), isFolder: false) {
        case .inside: return .onto(row)
        case .above: return above(row)
        // Right below a bone is the place of its first child.
        case .below where own.count > 1: return above(row + 1)
        case .below:
            let next = own.upperBound < rows.count && rows[own.upperBound].depth == rows[row].depth ? rows[own.upperBound].id : nil
            return .between(own.upperBound, parent: parent(rows[row].id), sibling: next, depth: rows[row].depth)
        }
    }

    final class Coordinator: NSObject, UICollectionViewDelegate, UICollectionViewDragDelegate, UICollectionViewDropDelegate {
        private let rigging: RigController
        private let reachedEnd: (Bool) -> Void
        private var rows: [Row] = []
        private var selected: Int?
        private var isAtEnd = true
        private var source: UICollectionViewDiffableDataSource<Int, Int>!
        private let mark = UIView()
        private var drop: Drop?
        private let scroller = EdgeScroller()

        init(rigging: RigController, reachedEnd: @escaping (Bool) -> Void) {
            (self.rigging, self.reachedEnd) = (rigging, reachedEnd)
            super.init()
        }

        func makeView() -> UICollectionView {
            var layout = UICollectionLayoutListConfiguration(appearance: .plain)
            layout.showsSeparators = false
            layout.backgroundColor = .clear
            let view = UICollectionView(frame: .zero, collectionViewLayout: UICollectionViewCompositionalLayout.list(using: layout))
            view.backgroundColor = .clear
            view.contentInset.bottom = BoneTree.end
            view.contentInsetAdjustmentBehavior = .never
            view.showsVerticalScrollIndicator = false
            view.delegate = self
            view.dragDelegate = self
            view.dropDelegate = self
            view.dragInteractionEnabled = true
            view.accessibilityIdentifier = "bones"
            let cells = UICollectionView.CellRegistration<UICollectionViewListCell, Int> { [weak self] cell, _, id in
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

        private func configure(_ cell: UICollectionViewCell, _ id: Int) {
            guard let index = rows.firstIndex(where: { $0.id == id }) else { return }
            cell.contentConfiguration = UIHostingConfiguration { BoneRow(rigging: rigging, row: rows[index], isTarget: drop == .onto(index)) }
                .margins(.all, 0)
                .minSize(width: 0, height: 0)
        }

        func show(_ next: [Row], selected: Int?, in view: UICollectionView) {
            let isNew = rows.isEmpty
            if next != rows {
                let old = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0) })
                rows = next
                var snapshot = NSDiffableDataSourceSnapshot<Int, Int>()
                snapshot.appendSections([0])
                snapshot.appendItems(next.map(\.id))
                snapshot.reconfigureItems(next.filter { row in old[row.id].map { $0 != row } ?? false }.map(\.id))
                source.apply(snapshot, animatingDifferences: !isNew && view.window != nil)
                // How many rows fit is only known after they have been laid out.
                DispatchQueue.main.async { [weak self, weak view] in view.map { self?.scrollViewDidScroll($0) } }
            }
            guard selected != self.selected else { return }
            self.selected = selected
            guard let index = rows.firstIndex(where: { $0.id == selected }) else { return }
            DispatchQueue.main.async { [weak view] in
                view?.scrollRectToVisible(CGRect(x: 0, y: CGFloat(index) * BoneRow.height, width: 1, height: BoneRow.height), animated: !isNew)
            }
        }

        func scrollViewDidScroll(_ view: UIScrollView) {
            let isNow = view.contentOffset.y + view.bounds.height >= view.contentSize.height - 4
            guard isNow != isAtEnd else { return }
            isAtEnd = isNow
            Task { reachedEnd(isNow) }
        }

        func collectionView(_ view: UICollectionView, didSelectItemAt path: IndexPath) {
            view.deselectItem(at: path, animated: false)
            rigging.select(rows[path.item].id)
        }

        // MARK: Holding

        func collectionView(_ view: UICollectionView, contextMenuConfigurationForItemsAt paths: [IndexPath], point: CGPoint) -> UIContextMenuConfiguration? {
            guard let path = paths.first else { return nil }
            let id = rows[path.item].id
            return UIContextMenuConfiguration(identifier: id as NSNumber, actionProvider: { [rigging] _ in rigging.menu(for: id) })
        }

        func collectionView(_ view: UICollectionView, contextMenuConfiguration: UIContextMenuConfiguration, highlightPreviewForItemAt path: IndexPath) -> UITargetedPreview? {
            view.cellForItem(at: path).map { UITargetedPreview(view: $0, parameters: shape(of: $0)) }
        }

        func collectionView(_ view: UICollectionView, dragPreviewParametersForItemAt path: IndexPath) -> UIDragPreviewParameters? {
            let parameters = UIDragPreviewParameters()
            guard let cell = view.cellForItem(at: path) else { return parameters }
            (parameters.backgroundColor, parameters.visiblePath) = (.clear, shape(of: cell).visiblePath)
            return parameters
        }

        private func shape(of cell: UICollectionViewCell) -> UIPreviewParameters {
            let parameters = UIPreviewParameters(), area = cell.bounds.insetBy(dx: 0, dy: 1)
            parameters.backgroundColor = .clear
            parameters.visiblePath = UIBezierPath(roundedRect: area, cornerRadius: area.height / 2)
            return parameters
        }

        // MARK: Dragging

        func collectionView(_ view: UICollectionView, itemsForBeginning session: UIDragSession, at path: IndexPath) -> [UIDragItem] {
            let item = UIDragItem(itemProvider: NSItemProvider())
            item.localObject = Dragged(bone: rows[path.item].id)
            return [item]
        }

        private func bone(_ session: UIDropSession) -> Int? { (session.localDragSession?.items.first?.localObject as? Dragged)?.bone }

        func collectionView(_ view: UICollectionView, canHandle session: UIDropSession) -> Bool { bone(session) != nil }

        func collectionView(_ view: UICollectionView, dropSessionDidEnter session: UIDropSession) { view.isScrollEnabled = false }

        func collectionView(_ view: UICollectionView, dropSessionDidUpdate session: UIDropSession, withDestinationIndexPath path: IndexPath?) -> UICollectionViewDropProposal {
            follow(session, in: view)
            scroller.hold(at: session.location(in: view).y - view.bounds.minY, in: view) { [weak self, weak view] in if let view { self?.follow(session, in: view) } }
            return UICollectionViewDropProposal(operation: drop == nil ? .cancel : .move, intent: .unspecified)
        }

        private func follow(_ session: UIDropSession, in view: UICollectionView) {
            show(bone(session).flatMap { id in
                BoneTree.drop(id, at: session.location(in: view).y / BoneRow.height, in: rows) { rigging.skeleton.bone($0)?.parent }
            }, in: view)
        }

        private func show(_ next: Drop?, in view: UICollectionView) {
            guard next != drop else { return }
            let old = drop
            drop = next
            for case .onto(let row) in [old, next].compactMap(\.self) { view.cellForItem(at: IndexPath(item: row, section: 0))?.setNeedsUpdateConfiguration() }
            guard case .between(let gap, _, _, let depth) = next else { return mark.isHidden = true }
            let left = BoneRow.inset(depth: depth)
            mark.backgroundColor = view.tintColor
            mark.frame = CGRect(x: left, y: max(CGFloat(gap) * BoneRow.height - 1.5, 0), width: view.bounds.width - left - 10, height: 3)
            mark.isHidden = false
            view.bringSubviewToFront(mark)
        }

        private func endDrop(in view: UICollectionView) {
            scroller.rest()
            view.isScrollEnabled = true
            show(nil, in: view)
        }

        func collectionView(_ view: UICollectionView, dropSessionDidExit session: UIDropSession) { endDrop(in: view) }
        func collectionView(_ view: UICollectionView, dropSessionDidEnd session: UIDropSession) { endDrop(in: view) }

        func collectionView(_ view: UICollectionView, performDropWith coordinator: UICollectionViewDropCoordinator) {
            guard let id = bone(coordinator.session), let drop else { return }
            show(nil, in: view)
            switch drop {
            case .onto(let row): rigging.hang(id, from: rows[row].id)
            case .between(_, let parent, let sibling, _): rigging.hang(id, from: parent, above: sibling)
            }
        }
    }
}

struct BoneRow: View {
    let rigging: RigController
    let row: BoneTree.Row
    /// Another bone hovers over this one and would hang from it.
    let isTarget: Bool

    static let height: CGFloat = 38
    static func inset(depth: Int) -> CGFloat { 12 + CGFloat(min(depth, 6)) * 13 }

    var body: some View {
        let isSelected = rigging.selection?.bone == row.id
        HStack(spacing: 8) {
            if rigging.tool == .paint {
                Circle().fill(BoneColors.color(row.number, isSelected: isSelected)).frame(width: 11, height: 11)
            }
            Text(row.name)
                .fontWeight(isSelected ? .semibold : .regular)
                .foregroundStyle(row.isIdle && !isSelected ? .secondary : .primary)
                .lineLimit(1)
            Spacer(minLength: 0)
            if row.isIdle, !rigging.isWeighting {
                Image(systemName: "circle.dashed").font(.footnote).foregroundStyle(.tertiary).accessibilityLabel("Moves nothing")
                    // Like the sign for linked copies, it would stay invisible if it had to fade in.
                    .transition(.identity)
            }
        }
        .font(.callout)
        .padding(.leading, Self.inset(depth: row.depth))
        .padding(.trailing, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: Self.height)
        .background(isSelected ? AnyShapeStyle(.orange.opacity(0.22)) : AnyShapeStyle(.clear), in: .capsule)
        .overlay { if isTarget { Capsule().strokeBorder(.tint, lineWidth: 2) } }
        .contentShape(.hoverEffect, .capsule)
        .hoverEffect(.highlight)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}
