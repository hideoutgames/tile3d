import SwiftUI

/// The rows with everything a finger can do to them: tapping, scrolling, and dropping one between or onto others.
struct OutlineList: UIViewRepresentable {
    let editor: Editor
    let list: OutlineState
    let rows: [Project.OutlineRow]
    /// What is in hand.
    let active: Project.OutlineRow.Item?

    func makeCoordinator() -> Coordinator { Coordinator(editor: editor, list: list) }
    func makeUIView(context: Context) -> UICollectionView { context.coordinator.makeView() }
    func updateUIView(_ view: UICollectionView, context: Context) { context.coordinator.show(rows, active: active, in: view) }

    final class Coordinator: NSObject, UICollectionViewDelegate, UICollectionViewDragDelegate, UICollectionViewDropDelegate {
        private let editor: Editor
        private let list: OutlineState
        private var rows: [Project.OutlineRow] = []
        private var active: Project.OutlineRow.Item?
        /// The layer in hand has changed, but its row has not been on screen since.
        private var isBehind = false
        private var source: UICollectionViewDiffableDataSource<Int, Project.OutlineRow.Item>!
        private let mark = UIView()
        private var lastTap: (item: Project.OutlineRow.Item, time: Date)?

        /// Where something that is dragged would go.
        private enum Drop: Equatable {
            /// Into the row with this number.
            case onto(Int)
            /// Above the row with this number, or below all rows.
            case between(Int, Place)
        }

        /// Above a sibling, or below everything else in the same folder, layer, object or scene.
        private struct Place: Equatable {
            var home: UUID?
            var sibling: UUID?
            var depth: Int
        }
        private var drop: Drop?
        private let scroller = EdgeScroller()

        init(editor: Editor, list: OutlineState) {
            (self.editor, self.list) = (editor, list)
            super.init()
        }

        func makeView() -> UICollectionView {
            let view = RowList()
            view.contentInset = UIEdgeInsets(top: 0, left: 0, bottom: 8, right: 0)
            view.delegate = self
            view.dragDelegate = self
            view.dropDelegate = self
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
                OutlineCell(editor: editor, list: list, row: rows[index], isTarget: drop == .onto(index)) { [weak self] in self?.tap(item) }
            }
            .margins(.all, 0)
            .minSize(width: 0, height: 0)
        }

        func show(_ next: [Project.OutlineRow], active: Project.OutlineRow.Item?, in view: UICollectionView) {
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
            guard isBehind, row(of: active) != nil else { return }
            isBehind = false
            let isNew = view.bounds.isEmpty
            DispatchQueue.main.async { [weak self] in self?.reveal(active, in: view, animated: !isNew) }
        }

        /// The row of something. A part without a row is where its layer is.
        private func row(of item: Project.OutlineRow.Item?) -> Int? {
            guard let item else { return nil }
            if let index = rows.firstIndex(where: { $0.item == item }) { return index }
            if case .part(let id, _) = item { return rows.firstIndex { $0.item == .layer(id) } }
            return nil
        }

        /// Scrolls to something, together with the name of its object if there is room for both.
        private func reveal(_ item: Project.OutlineRow.Item?, in view: UICollectionView, animated: Bool) {
            guard let index = row(of: item), !view.bounds.isEmpty else { return }
            let first = rows[index].object.flatMap { object in rows.firstIndex { $0.item == .object(object) } } ?? index
            func area(_ rows: ClosedRange<Int>) -> CGRect {
                CGRect(x: 0, y: CGFloat(rows.lowerBound) * OutlineCell.height, width: 1, height: CGFloat(rows.count) * OutlineCell.height)
            }
            let both = area(first...index), place = both.height <= view.bounds.height ? both : area(index...index)
            // A little more shows that there are other rows, but there is nothing beyond the first and the last one.
            view.scrollRectToVisible(place.insetBy(dx: 0, dy: -8).intersection(area(0...rows.count - 1)), animated: animated)
        }

        func scrollViewDidScroll(_ view: UIScrollView) {
            let isAtTop = view.contentOffset.y <= 2, isAtEnd = view.contentOffset.y + view.bounds.height >= view.contentSize.height - 2
            if list.isAtTop != isAtTop { list.isAtTop = isAtTop }
            if list.isAtEnd != isAtEnd { list.isAtEnd = isAtEnd }
        }

        // MARK: Tapping

        func collectionView(_ view: UICollectionView, didSelectItemAt path: IndexPath) {
            view.deselectItem(at: path, animated: false)
            tap(rows[path.item].item)
        }

        /// Takes something in hand. A second tap names it.
        private func tap(_ item: Project.OutlineRow.Item) {
            if let lastTap, lastTap.item == item, lastTap.time.timeIntervalSinceNow > -0.4 {
                self.lastTap = nil
                if case .part = item { return }
                list.renaming = item.id
                return
            }
            lastTap = (item, .now)
            editor.isolation.show(item)
            switch item {
            case .folder(let id):
                let inside = Set(editor.project.objects(inFolder: id))
                if editor.selectsWhole, !inside.isEmpty { editor.modeling.select(objects: inside) }
                // The selection moves the mark in the list, and only then this folder is the one in hand.
                Task { [list] in list.folder = id }
                return
            case .object(let id): if editor.selectsWhole { editor.modeling.select(objects: [id]) } else { editor.activate(id) }
            case .layer(let id): if editor.selectsWhole { editor.modeling.select(layers: [id]) } else { editor.activateLayer(id) }
            case .part(let id, let number): editor.selectPart(number, of: id)
            }
            list.folder = nil
        }

        // MARK: Dragging

        func collectionView(_ view: UICollectionView, itemsForBeginning session: UIDragSession, at path: IndexPath) -> [UIDragItem] {
            guard list.renaming == nil else { return [] }
            if case .part(let id, _) = rows[path.item].item, editor.project.object(ofLayer: id)?.layers.first(where: { $0.id == id })?.isEditable != true { return [] }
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

        func collectionView(_ view: UICollectionView, dropSessionDidEnter session: UIDropSession) { view.isScrollEnabled = false }

        func collectionView(_ view: UICollectionView, dropSessionDidUpdate session: UIDropSession, withDestinationIndexPath path: IndexPath?) -> UICollectionViewDropProposal {
            follow(session, in: view)
            scroller.hold(at: session.location(in: view).y - view.bounds.minY, in: view) { [weak self, weak view] in if let view { self?.follow(session, in: view) } }
            return UICollectionViewDropProposal(operation: drop == nil ? .cancel : .move, intent: .unspecified)
        }

        private func follow(_ session: UIDropSession, in view: UICollectionView) {
            let next = dragged(session).flatMap { item in
                switch item {
                case .folder(let id), .object(let id): place(at: session.location(in: view), forObject: id)
                case .layer(let id): place(at: session.location(in: view), forLayer: id)
                case .part(let id, _): place(at: session.location(in: view), forPartOf: id)
                }
            }
            show(next, in: view)
        }

        private func endDrop(in view: UICollectionView) {
            scroller.rest()
            view.isScrollEnabled = true
            show(nil, in: view)
        }

        private func position(of point: CGPoint) -> (row: Int, share: CGFloat) {
            let position = max(point.y / OutlineCell.height, 0), row = min(Int(position), rows.count - 1)
            return (row, position - CGFloat(row))
        }

        /// The rows that something takes up, with everything that is inside of it.
        private func extent(of row: Int) -> Range<Int> {
            var end = row + 1
            while end < rows.count, rows[end].depth > rows[row].depth { end += 1 }
            return row..<end
        }

        /// What a row is in: a folder, or the layer that it follows.
        private func home(of row: Int) -> UUID? {
            guard case .layer(let id) = rows[row].item else { return editor.project.home(of: rows[row].item.id) }
            return editor.project.object(ofLayer: id)?.layers.first { $0.id == id }?.parent
        }

        private func above(_ row: Int) -> Drop { .between(row, Place(home: home(of: row), sibling: rows[row].anchor, depth: rows[row].depth)) }

        /// Whatever goes below something also goes into the same folder, even when nothing else follows there.
        private func below(_ row: Int) -> Drop {
            // Everything deeper is left out, so the next row is either in the same folder or outside of it.
            let end = extent(of: row).upperBound, sibling = end < rows.count && rows[end].depth == rows[row].depth ? rows[end].anchor : nil
            return .between(end, Place(home: home(of: row), sibling: sibling, depth: rows[row].depth))
        }

        /// The middle of a row takes the layer in. Close to its edges the layer goes above or below it.
        /// Folders are there to take things in, so only little is left of their edges.
        private func place(at point: CGPoint, forLayer id: UUID) -> Drop? {
            guard !rows.isEmpty, let object = editor.project.object(ofLayer: id)?.id else { return nil }
            let family = editor.project.focusing(on: object).followers(ofLayer: id).union([id]), (row, share) = position(of: point)
            switch rows[row].item {
            case .folder: return nil
            // Between the parts of a layer there is no place for another layer.
            case .part(let owner, _): return family.contains(owner) ? nil : rows.firstIndex { $0.item == .layer(owner) }.map { .onto($0) }
            case .object:
                if share > 0.7, row + 1 < rows.count, case .layer(let first) = rows[row + 1].item { return first == id ? nil : above(row + 1) }
                // Close to its upper edge is the end of the object above, if there is one.
                guard share < 0.3, row > 0, rows[row - 1].object != nil else { return .onto(row) }
                return .between(row, Place(depth: rows[row].depth + 1))
            case .layer(let target):
                if family.contains(target) { return nil }
                let isFolder = editor.project.object(ofLayer: target)?.layers.first { $0.id == target }?.isFolder == true
                let zone = OutlineZone(share: share, isFolder: isFolder)
                if zone == .inside { return .onto(row) }
                if zone == .above { return above(row) }
                if extent(of: row).count > 1, case .layer(let first) = rows[row + 1].item { return first == id ? nil : above(row + 1) }
                return below(row)
            }
        }

        /// Parts only go into other layers, or into a new one of an object.
        private func place(at point: CGPoint, forPartOf id: UUID) -> Drop? {
            guard !rows.isEmpty else { return nil }
            var row = position(of: point).row
            if case .part(let owner, _) = rows[row].item { row = rows.firstIndex { $0.item == .layer(owner) } ?? row }
            switch rows[row].item {
            case .layer(let target):
                guard target != id, let layers = editor.project.object(ofLayer: target)?.layers, let layer = layers.first(where: { $0.id == target }) else { return nil }
                let isCollision = editor.project.allLayers.first { $0.id == id }?.isCollision
                return layer.isFolder || layer.isMovable && layer.isCollision == isCollision ? .onto(row) : nil
            case .object: return .onto(row)
            case .folder, .part: return nil
            }
        }

        /// Objects and folders go between others, or into a folder.
        private func place(at point: CGPoint, forObject id: UUID) -> Drop? {
            guard !rows.isEmpty else { return nil }
            // Below everything is outside of all folders.
            if point.y / OutlineCell.height > CGFloat(rows.count) { return .between(rows.count, Place(depth: 0)) }
            var (row, share) = position(of: point)
            if let object = rows[row].object { row = rows.firstIndex { $0.item == .object(object) } ?? row }
            // A folder cannot go into itself.
            if let own = rows.firstIndex(where: { $0.item.id == id }), extent(of: own).contains(row) { return nil }
            let extent = extent(of: row)
            if case .folder = rows[row].item {
                switch OutlineZone(share: share, isFolder: true) {
                case .above: return above(row)
                case .inside: return .onto(row)
                case .below: return extent.count > 1 ? .onto(row) : below(row)
                }
            }
            return point.y / OutlineCell.height < CGFloat(extent.lowerBound + extent.upperBound) / 2 ? above(row) : below(row)
        }

        private func show(_ next: Drop?, in view: UICollectionView) {
            guard next != drop else { return }
            let old = drop
            drop = next
            for case .onto(let row) in [old, next].compactMap(\.self) { view.cellForItem(at: IndexPath(item: row, section: 0))?.setNeedsUpdateConfiguration() }
            guard case .between(let gap, let place) = next else { return mark.isHidden = true }
            let left = OutlineCell.inset(depth: place.depth) + 8
            mark.backgroundColor = view.tintColor
            mark.frame = CGRect(x: left, y: CGFloat(gap) * OutlineCell.height - 1.5, width: view.bounds.width - left - 14, height: 3)
            mark.isHidden = false
            view.bringSubviewToFront(mark)
        }

        func collectionView(_ view: UICollectionView, dropSessionDidExit session: UIDropSession) {
            endDrop(in: view)
            // Whoever wants to get farther up or down moves on past the edge.
            let place = session.location(in: view)
            guard view.bounds.minX - 40...view.bounds.maxX + 40 ~= place.x, place.y < view.bounds.minY + 20 || place.y > view.bounds.maxY - 20 else { return }
            scroller.hold(at: place.y < view.bounds.midY ? 0 : view.bounds.height, in: view) { [weak self, weak view] in
                // The finger may have gone elsewhere meanwhile, and nobody tells the list.
                guard let self, let view else { return }
                let place = session.location(in: view)
                if !(view.bounds.minX - 60...view.bounds.maxX + 60 ~= place.x) || view.bounds.insetBy(dx: 0, dy: -160).minY > place.y || view.bounds.insetBy(dx: 0, dy: -160).maxY < place.y { scroller.rest() }
            }
        }
        func collectionView(_ view: UICollectionView, dropSessionDidEnd session: UIDropSession) { endDrop(in: view) }

        func collectionView(_ view: UICollectionView, performDropWith coordinator: UICollectionViewDropCoordinator) {
            guard let item = dragged(coordinator.session), let drop else { return }
            let members = rows.first { $0.item == item }?.members ?? [item.id]
            show(nil, in: view)
            switch (item, drop) {
            case (.folder, .onto(let row)), (.object, .onto(let row)):
                guard case .folder(let folder) = rows[row].item else { return }
                list.setFolded(false, rows[row].item)
                editor.place(members, inFolder: folder, above: editor.project.firstItem(inFolder: folder))
            case (.folder, .between(_, let place)), (.object, .between(_, let place)):
                if !members.contains(where: { $0 == place.sibling }) { editor.place(members, inFolder: place.home, above: place.sibling) }
            case (.part(let id, let number), .onto(let row)):
                editor.movePart(number, of: id, to: rows[row].item)
            case (.part, .between): break
            case (.layer(let id), .onto(let row)):
                let target = rows[row]
                guard let object = target.object else { return }
                let tree = editor.project.focusing(on: object).layerTree, isObject = target.item == .object(object)
                // An object unfolds by itself, because it is the one in hand from now on.
                if !isObject { list.setFolded(false, target.item) }
                let parent: UUID? = isObject ? nil : target.item.id
                editor.moveLayer(id, toObject: object, under: parent, above: tree.first { $0.layer.parent == parent && $0.id != id }?.id)
            case (.layer(let id), .between(let gap, let place)):
                // At the end of an object, the row above is a part of it.
                guard place.sibling != id, let object = editor.project.object(ofLayer: place.sibling ?? id)?.id, let above = rows[max(gap - 1, 0)].object else { return }
                editor.moveLayer(id, toObject: place.sibling == nil ? above : object, under: place.home, above: place.sibling)
            }
        }
    }
}

/// Where something goes that is dropped on a row, from its upper edge to its lower one.
nonisolated enum OutlineZone {
    case above, inside, below

    init(share: CGFloat, isFolder: Bool) {
        self = share < (isFolder ? 0.25 : 0.3) ? .above : share > (isFolder ? 0.85 : 0.7) ? .below : .inside
    }
}

/// Scrolls a list while something is held at its upper or lower edge.
///
/// The system would scroll at once and fast. In a short list, rows run away from under the finger then.
final class EdgeScroller: NSObject {
    private weak var view: UIScrollView?
    private var link: CADisplayLink?
    private var start: CFTimeInterval = 0
    private var speed: CGFloat = 0
    private var moved: () -> Void = {}

    /// Points in a second for a finger at some height of a list.
    nonisolated static func speed(at y: CGFloat, height: CGFloat) -> CGFloat {
        // As high as a row, but there is always something in between where nothing moves.
        let reach = min(44, height / 4), end = height - y
        guard min(y, end) < reach else { return 0 }
        let share = min(max(1 - min(y, end) / reach, 0), 1)
        return (y < end ? -1 : 1) * (60 + 380 * share * share)
    }

    /// Keeps on scrolling until the finger goes somewhere else. `moved` hears of every step.
    func hold(at y: CGFloat, in view: UIScrollView, moved: @escaping () -> Void) {
        let next = Self.speed(at: y, height: view.bounds.height)
        guard next != 0 else { return rest() }
        if link == nil || (next < 0) != (speed < 0) { start = CACurrentMediaTime() }
        (self.view, self.moved, speed) = (view, moved, next)
        guard link == nil else { return }
        let link = CADisplayLink(target: self, selector: #selector(step))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    func rest() {
        link?.invalidate()
        (link, speed, moved) = (nil, 0, {})
    }

    @objc private func step(_ link: CADisplayLink) {
        // Whoever only passes by does not want to scroll.
        guard let view, link.timestamp - start > 0.2 else { return }
        let least = -view.adjustedContentInset.top, most = max(view.contentSize.height + view.adjustedContentInset.bottom - view.bounds.height, least)
        let next = min(max(view.contentOffset.y + speed * (link.targetTimestamp - link.timestamp), least), most)
        guard next != view.contentOffset.y else { return }
        view.contentOffset.y = next
        moved()
    }
}
