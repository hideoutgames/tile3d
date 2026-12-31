import SwiftUI

/// The rows with everything fingers can do to them: tapping, scrolling, selecting several, and dropping them between or onto others.
struct OutlineList: UIViewRepresentable {
    let editor: Editor
    let list: OutlineState
    let rows: [Project.OutlineRow]
    /// What is in hand.
    let active: Project.OutlineRow.Item?

    func makeCoordinator() -> Coordinator { Coordinator(editor: editor, list: list) }
    func makeUIView(context: Context) -> UICollectionView { context.coordinator.makeView() }
    func updateUIView(_ view: UICollectionView, context: Context) { context.coordinator.show(rows, active: active, in: view) }

    final class Coordinator: NSObject, UICollectionViewDelegate, UICollectionViewDragDelegate, UICollectionViewDropDelegate, UIGestureRecognizerDelegate {
        private let editor: Editor
        private let list: OutlineState
        private var rows: [Project.OutlineRow] = []
        private var active: Project.OutlineRow.Item?
        /// The layer in hand has changed, but its row has not been on screen since.
        private var isBehind = false
        private var source: UICollectionViewDiffableDataSource<Int, Project.OutlineRow.Item>!
        private let mark = UIView()
        /// With what was selected before it, in case it turns out to be the first of two fingers.
        private var lastTap: (item: Project.OutlineRow.Item, time: Date, place: CGPoint, before: ModelSelection)?
        private var fingers: TwoFingerTap!

        /// Where something that is dragged would go.
        private enum Drop: Equatable {
            /// Into the row with this number.
            case onto(Int)
            /// Above the row with this number, or below all rows.
            case between(Int, Place)
        }

        /// Above a sibling, or below everything else in the same place.
        private struct Place: Equatable {
            var home: Project.Home
            var sibling: UUID?
            var depth: Int
        }
        private var drop: Drop?
        private let scroller = EdgeScroller()
        /// The row that a finger pulls to the side, and whether it has gone far enough.
        private var pulled: (item: Project.OutlineRow.Item, isDone: Bool)?
        private var haptics: UISelectionFeedbackGenerator?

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
            addSelecting(to: view)
            view.onShrink = { [weak self, weak view] height in view.map { self?.keepInSight(in: $0, from: height) } }
            return view
        }

        /// A panel that opens above the list takes room from it. The row in hand stays in sight then, unless somebody has scrolled away from it.
        private func keepInSight(in view: UICollectionView, from height: CGFloat) {
            guard let index = row(of: active) else { return }
            let place = CGFloat(index) * OutlineCell.height - view.contentOffset.y
            if place >= -1, place + OutlineCell.height <= height + 1 { reveal(active, in: view, animated: false) }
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
            if case .part(let id, _) = item { return row(ofLayer: id) }
            return nil
        }

        private func row(ofLayer id: UUID) -> Int? { rows.firstIndex { $0.item == .layer(id) || $0.layer == id } }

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
            // Two fingers are one tap together, and none of them is one of its own.
            guard !fingers.hasSeveral else { return }
            let place = fingers.lastPlace
            if let lastTap, lastTap.item == item, lastTap.time.timeIntervalSinceNow > -0.4 {
                self.lastTap = nil
                // A second finger can be so late that the first one has left already. It comes down beside it, and a second tap of the same finger does not.
                if editor.selectsRows, hypot(place.x - lastTap.place.x, place.y - lastTap.place.y) > 30, let index = rows.firstIndex(where: { $0.item == item }) {
                    if lastTap.before.isWhole { editor.modeling.select(lastTap.before) }
                    return extend(to: index)
                }
                if case .part = item { return }
                list.renaming = item.id
                return
            }
            lastTap = (item, .now, place, editor.modeling.selection)
            if let row = rows.first(where: { $0.item == item }) { editor.take(row) }
        }

        // MARK: Selecting several

        /// A row that is pulled to the side joins the selection or leaves it, and a tap with two fingers takes everything up to there.
        private func addSelecting(to view: UICollectionView) {
            let swipe = UIPanGestureRecognizer(target: self, action: #selector(pull))
            swipe.maximumNumberOfTouches = 1
            swipe.allowedTouchTypes = [UITouch.TouchType.direct, .pencil].map { $0.rawValue as NSNumber }
            swipe.delegate = self
            fingers = TwoFingerTap(target: self, action: #selector(tapWithTwo))
            list.fingers = fingers
            for recognizer in [swipe, fingers!] { view.addGestureRecognizer(recognizer) }
            // The list only scrolls up and down, and it is clear right away which of the two a finger does.
            view.panGestureRecognizer.require(toFail: swipe)
            haptics = UISelectionFeedbackGenerator(view: view)
        }

        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let swipe = recognizer as? UIPanGestureRecognizer, let view = swipe.view as? UICollectionView, editor.selectsRows, list.renaming == nil else { return false }
            let way = swipe.velocity(in: view), place = swipe.location(in: view), start = swipe.translation(in: view)
            guard abs(way.x) > abs(way.y) * 1.5, let path = view.indexPathForItem(at: CGPoint(x: place.x - start.x, y: place.y - start.y)) else { return false }
            pulled = (rows[path.item].item, false)
            haptics?.prepare()
            return true
        }

        @objc private func pull(_ swipe: UIPanGestureRecognizer) {
            guard let view = swipe.view as? UICollectionView, let (item, isDone) = pulled, let index = rows.firstIndex(where: { $0.item == item }) else { return }
            let way = swipe.translation(in: view).x, content = view.cellForItem(at: IndexPath(item: index, section: 0))?.contentView
            switch swipe.state {
            case .began, .changed:
                // The row gives way less and less, because there is nowhere to go.
                content?.transform = CGAffineTransform(translationX: way / (1 + abs(way) / 44), y: 0)
                guard !isDone, abs(way) > 22 else { return }
                pulled?.isDone = true
                toggle(rows[index])
            default:
                // A quick flick may be over before it gets that far.
                if swipe.state == .ended, !isDone, abs(swipe.velocity(in: view).x) > 250 { toggle(rows[index]) }
                pulled = nil
                UIView.animate(springDuration: 0.3, bounce: 0.2, options: .allowUserInteraction) { content?.transform = .identity }
            }
        }

        private func toggle(_ row: Project.OutlineRow) {
            haptics?.selectionChanged()
            take(row.item) { editor.toggleRow(row) }
        }

        @objc private func tapWithTwo(_ tap: TwoFingerTap) {
            guard tap.state == .recognized, let view = tap.view as? UICollectionView, editor.selectsRows, list.renaming == nil, let index = view.indexPathForItem(at: tap.middle)?.item else { return }
            extend(to: index)
        }

        private func extend(to index: Int) {
            haptics?.selectionChanged()
            take(rows[index].item) { editor.selectRows(to: index, in: rows) }
        }

        /// Whatever is hidden shows itself when somebody wants it, and no folder is the one in hand any more.
        private func take(_ item: Project.OutlineRow.Item, _ action: () -> Void) {
            lastTap = nil
            editor.isolation.show(item)
            action()
            editor.heldFolder = nil
        }

        // MARK: Dragging

        func collectionView(_ view: UICollectionView, itemsForBeginning session: UIDragSession, at path: IndexPath) -> [UIDragItem] {
            guard list.renaming == nil else { return [] }
            if case .part(let id, _) = rows[path.item].item, editor.project.object(ofLayer: id)?.layers.first(where: { $0.id == id })?.isEditable != true { return [] }
            // The system shows how many there are.
            return editor.companions(of: rows[path.item], in: rows).map { row in
                let item = UIDragItem(itemProvider: NSItemProvider())
                item.localObject = row
                return item
            }
        }

        func collectionView(_ view: UICollectionView, dragPreviewParametersForItemAt path: IndexPath) -> UIDragPreviewParameters? {
            let parameters = UIDragPreviewParameters()
            // Several lie on top of each other, and nobody could read them if they were clear.
            parameters.backgroundColor = rows.indices.contains(path.item) && editor.companions(of: rows[path.item], in: rows).count > 1 ? .secondarySystemGroupedBackground : .clear
            if let cell = view.cellForItem(at: path) { parameters.visiblePath = UIBezierPath(roundedRect: cell.bounds.insetBy(dx: 6, dy: 1), cornerRadius: 14) }
            return parameters
        }

        /// Everything that is on its way. The one under the finger comes first.
        private func dragged(_ session: UIDropSession) -> [Project.OutlineRow.Item] { session.localDragSession?.items.compactMap { $0.localObject as? Project.OutlineRow.Item } ?? [] }

        func collectionView(_ view: UICollectionView, canHandle session: UIDropSession) -> Bool { !dragged(session).isEmpty }

        func collectionView(_ view: UICollectionView, dropSessionDidEnter session: UIDropSession) { view.isScrollEnabled = false }

        func collectionView(_ view: UICollectionView, dropSessionDidUpdate session: UIDropSession, withDestinationIndexPath path: IndexPath?) -> UICollectionViewDropProposal {
            follow(session, in: view)
            scroller.hold(at: session.location(in: view).y - view.bounds.minY, in: view) { [weak self, weak view] in if let view { self?.follow(session, in: view) } }
            return UICollectionViewDropProposal(operation: drop == nil ? .cancel : .move, intent: .unspecified)
        }

        private func follow(_ session: UIDropSession, in view: UICollectionView) {
            let items = dragged(session), spot = session.location(in: view), next: Drop? = if case .part(let id, _) = items.first { place(at: spot, forPartsOf: id) } else { place(at: spot, for: items) }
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

        private func above(_ row: Int) -> Drop { .between(row, Place(home: editor.project.home(of: rows[row].item), sibling: rows[row].anchor, depth: rows[row].depth)) }

        /// Whatever goes below something also goes into the same folder, even when nothing else follows there.
        private func below(_ row: Int) -> Drop {
            // Everything deeper is left out, so the next row is either in the same folder or outside of it.
            let end = extent(of: row).upperBound, sibling = end < rows.count && rows[end].depth == rows[row].depth ? rows[end].anchor : nil
            return .between(end, Place(home: editor.project.home(of: rows[row].item), sibling: sibling, depth: rows[row].depth))
        }

        private func isFolder(_ row: Project.OutlineRow) -> Bool {
            switch row.item {
            case .folder: true
            case .object(let id): editor.project.objects.first { $0.id == id }.map { $0.onlyLayer?.isFolder ?? true } ?? false
            case .layer(let id): editor.project.object(ofLayer: id)?.layers.first { $0.id == id }?.isFolder == true
            case .part: false
            }
        }

        /// The middle of a row takes things in, and close to its edges they go above or below it. Folders are there to take things in, so only
        /// little is left of their edges.
        private func place(at point: CGPoint, for items: [Project.OutlineRow.Item]) -> Drop? {
            guard !rows.isEmpty, !items.isEmpty else { return nil }
            // Below everything is outside of all folders.
            if point.y / OutlineCell.height > CGFloat(rows.count) { return .between(rows.count, Place(home: .scene(nil), depth: 0)) }
            var (row, share) = position(of: point)
            // Something with bones of its own only goes above or below others that belong together.
            if case .object = editor.project.home(of: rows[row].item), !editor.project.canJoin(items), let object = rows[row].object, let head = rows.firstIndex(where: { $0.item == .object(object) }) {
                (row, share) = (head, (point.y / OutlineCell.height - CGFloat(head)) / CGFloat(extent(of: head).count) < 0.5 ? 0 : 1)
            }
            // Between the parts of a layer there is no place for another layer.
            if case .part(let owner, _) = rows[row].item, let own = self.row(ofLayer: owner) { (row, share) = (own, 0.5) }
            // Nothing goes into itself, and a single thing is there already.
            let own = items.compactMap { item in rows.firstIndex { $0.item == item } }.filter { extent(of: $0).contains(row) }
            guard own.isEmpty || items.count > 1 && own == [row] else { return nil }
            let zone = own.isEmpty ? OutlineZone(share: share, isFolder: isFolder(rows[row])) : share < 0.5 ? .above : .below
            switch zone {
            case .above: return above(row)
            case .inside: return canTake(items, rows[row]) ? .onto(row) : share < 0.5 ? above(row) : below(row)
            case .below:
                // Below something open is the first place inside of it.
                let next = row + 1
                if own.isEmpty, next < rows.count, rows[next].depth > rows[row].depth, !isPart(rows[next]), canTake(items, rows[row]) { return items.contains(rows[next].item) ? nil : above(next) }
                return below(row)
            }
        }

        private func isPart(_ row: Project.OutlineRow) -> Bool { if case .part = row.item { true } else { false } }

        /// Folders that keep things together take everything. Others belong to a body, which only has room for its own bones and keys.
        private func canTake(_ items: [Project.OutlineRow.Item], _ row: Project.OutlineRow) -> Bool { if case .folder = row.item { true } else { editor.project.canJoin(items) } }

        /// Parts only go into other layers, or into a new one of a folder whose layers belong together.
        private func place(at point: CGPoint, forPartsOf id: UUID) -> Drop? {
            guard !rows.isEmpty else { return nil }
            var row = position(of: point).row
            if case .part(let owner, _) = rows[row].item { row = self.row(ofLayer: owner) ?? row }
            guard let object = rows[row].object.flatMap({ id in editor.project.objects.first { $0.id == id } }) else { return nil }
            guard let layer = object.layers.first(where: { $0.id == rows[row].layer ?? rows[row].item.id }) else { return .onto(row) }
            let isCollision = editor.project.allLayers.first { $0.id == id }?.isCollision
            return layer.id != id && (layer.isFolder || layer.isMovable && layer.isCollision == isCollision) ? .onto(row) : nil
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
            let items = dragged(coordinator.session)
            guard let first = items.first, let drop else { return }
            // Copies that share a row all go along with it.
            let members = items.flatMap { item in rows.first { $0.item == item }.map { row in row.together.isEmpty ? [item] : row.together.map { .object($0) } } ?? [item] }
            show(nil, in: view)
            switch (first, drop) {
            case (.part(let id, _), .onto(let row)):
                editor.moveParts(items.compactMap { if case .part(_, let number) = $0 { number } else { nil } }, of: id, to: rows[row].layer.map { .layer($0) } ?? rows[row].item)
            case (.part, .between): break
            case (_, .onto(let row)):
                let target = rows[row]
                // Something that takes others in unfolds, so that people see where they are.
                list.setFolded(false, target)
                let moving = Set(members.map(\.id))
                if case .folder(let folder) = target.item {
                    editor.move(members, to: .scene(folder), above: editor.project.firstItem(inFolder: folder))
                } else if let object = editor.project.objects.first(where: { $0.id == target.object }) {
                    let parent = target.layer ?? (target.item == .object(object.id) ? nil : target.item.id)
                    editor.move(members, to: .object(object.id, under: parent), above: editor.project.alone(object).layerTree.first { $0.layer.parent == parent && !moving.contains($0.id) }?.id)
                }
            case (_, .between(_, let place)): editor.move(members, to: place.home, above: place.sibling)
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
