import Foundation

/// Several rows of the scene list at once: layers and folders from anywhere in the scene, or else parts of one layer.
extension Editor {
    /// Whether the list takes more than one thing in hand. Other modes only ever go on with one.
    var selectsRows: Bool { mode == .model }

    /// Whether a row stands for something that is selected or in hand. A layer does not when that is only one of its parts.
    func isMarked(_ row: Project.OutlineRow) -> Bool {
        switch row.item {
        case .folder(let id): isFolderMarked(id)
        // Linked copies share a row, and any of them can be the one.
        case .object: !markedObjects.isDisjoint(with: row.members) || row.layer.map(isWholeMarked) ?? false
        case .layer(let id): isWholeMarked(id)
        case .part(let id, let number): layer(id).map { isPartMarked(number, of: $0) } ?? false
        }
    }

    private func isWholeMarked(_ id: UUID) -> Bool { isMarked(id) && layer(id).map(hasMarkedPart) == false }
    private func layer(_ id: UUID) -> ModelLayer? { project.object(ofLayer: id)?.layers.first { $0.id == id } }

    /// What a row stands for, as a selection. Parts are none, because they only make sense in the layer in hand.
    func things(of row: Project.OutlineRow) -> ModelSelection {
        switch row.item {
        case .folder(let id): ModelSelection(objects: project.contents(ofFolder: id))
        case .object: ModelSelection(objects: Set(row.members))
        case .layer(let id): ModelSelection(layers: [id])
        case .part: ModelSelection()
        }
    }

    // MARK: Selecting

    /// Goes on with what a row stands for. With points, edges or faces in hand, that means all of those in the layer or the part.
    func take(_ row: Project.OutlineRow) {
        isolation.show(row.item)
        switch row.item {
        case .folder(let id): return takeFolder(id)
        // A row that several copies share stands for all of them.
        case .object(let id): if selectsWhole { modeling.select(objects: Set(row.members)) } else if let layer = row.layer { takeContents(ofLayer: layer) } else { activate(id) }
        case .layer(let id): if selectsWhole { modeling.select(layers: [id]) } else { takeContents(ofLayer: id) }
        case .part(let id, let number):
            selectPart(number, of: id)
            if modeling.scope.heldLayer == id { modeling.takeContents() }
        }
        heldFolder = nil
    }

    private func takeContents(ofLayer id: UUID) {
        activateLayer(id)
        if mode == .model, layer(id)?.isFolder == false { modeling.takeContents() }
    }

    /// Adds a row to what is selected, or takes it out again.
    func toggleRow(_ row: Project.OutlineRow) {
        guard selectsRows else { return }
        let adds = !isMarked(row)
        if case .part(let id, let number) = row.item { choose(parts: [number], of: id, adds: adds) } else { choose(things(of: row), adds: adds) }
    }

    /// Selects everything from the closest row that is selected already to another one. Whatever was selected before stays that way.
    func selectRows(to index: Int, in rows: [Project.OutlineRow]) {
        guard selectsRows, rows.indices.contains(index) else { return }
        // With nothing to start from, it is like any other tap.
        guard let start = rows.indices.filter({ isMarked(rows[$0]) }).min(by: { abs($0 - index) < abs($1 - index) }) else { return toggleRow(rows[index]) }
        let range = min(start, index)...max(start, index)
        if case .part(let id, _) = rows[index].item {
            let numbers = range.compactMap { if case .part(id, let number) = rows[$0].item { number } else { nil } }
            // The layer may be the row to begin with.
            if range.allSatisfy({ rows[$0].item == .layer(id) || rows[$0].layer == id || rows[$0].item.id == id }) { return choose(parts: Set(numbers), of: id, adds: true) }
        }
        var things = ModelSelection(), place = range.lowerBound
        while range.contains(place) {
            let row = rows[place], end = rows[(place + 1)...].firstIndex { $0.depth <= row.depth } ?? rows.count
            if case .part(let id, _) = row.item {
                things.layers.insert(id)
            } else if place == index || end - 1 <= range.upperBound {
                // Everything inside comes along.
                let own = self.things(of: row)
                things.objects.formUnion(own.objects)
                things.layers.formUnion(own.layers)
                place = end
                continue
            }
            // Of something open that goes on beyond the last row, only the rows in between are meant.
            place += 1
        }
        choose(things, adds: true)
    }

    private func choose(_ things: ModelSelection, adds: Bool) {
        guard things.isWhole else { return }
        var next = ModelSelection()
        if !selectsWhole {
            // The layer in hand is the first one.
            if let layer = activeLayer { next.layers = [layer.id] }
        } else if modeling.takesParts {
            // A part gives way to its layer, but it does not go together with others.
            guard things.objects.contains(project.activeObjectID) || activeLayer.map({ things.layers.contains($0.id) }) ?? false else { return refuse("Pick layers or parts, not both") }
        } else {
            next = modeling.selection
        }
        let whole = project.settled(objects: next.objects, layers: next.layers)
        (next.objects, next.layers) = (whole.objects, whole.layers)
        if adds {
            // Whoever has a folder in hand goes on with something inside of it.
            for owner in project.owners(of: things.layers) where !things.objects.contains(owner.id) {
                next.objects.remove(owner.id)
                next.layers.subtract(things.layers.flatMap(project.alone(owner).ancestors(ofLayer:)))
            }
            next.objects.formUnion(things.objects)
            next.layers.formUnion(things.layers)
        } else {
            next.objects.subtract(things.objects)
            next.layers.subtract(things.layers)
        }
        if next.isEmpty { modeling.clearSelection() } else { modeling.select(next) }
    }

    private func choose(parts numbers: Set<Int>, of id: UUID, adds: Bool) {
        guard let layer = layer(id), let first = numbers.min(), case let parts = parts(of: layer), numbers.allSatisfy(parts.indices.contains) else { return }
        // Where nothing can be changed, only the layer is taken in hand.
        guard layer.isMovable else { return selectPart(first, of: id) }
        let chosen = modeling.selection, isInHand = id == activeLayer?.id
        var next: Set<Int> = []
        if !selectsWhole {
            if modeling.scope.isActive {
                guard isInHand else { return refuse("Pick parts of the same layer") }
                let outside = modeling.scope.hiddenTiles(of: id, layer.mesh)
                next = Set(outside.indices.filter { !outside[$0] })
            }
        } else if modeling.takesParts {
            guard isInHand else { return refuse("Pick parts of the same layer") }
            next = chosen.faces
        } else if !chosen.layers.isEmpty || !chosen.objects.isEmpty {
            guard chosen.layers == [id] || chosen.objects == [project.object(ofLayer: id)?.id] else { return refuse("Pick layers or parts, not both") }
        }
        let tiles = numbers.flatMap { parts[$0] }
        if adds { next.formUnion(tiles) } else { next.subtract(tiles) }
        switch (selectsWhole, next.isEmpty) {
        case (true, true): modeling.clearSelection()
        case (true, false): modeling.select(parts: next, of: id)
        case (false, true): modeling.scope.end()
        case (false, false): modeling.hold(next, of: id)
        }
    }

    private func refuse(_ reason: LocalizedStringResource) { notice = Notice(text: reason, symbol: "checklist") }

    // MARK: Moving

    /// The rows that move along when one of them is dragged: all that are selected together with it. The one that is dragged comes first.
    func companions(of row: Project.OutlineRow, in rows: [Project.OutlineRow]) -> [Project.OutlineRow.Item] {
        guard selectsRows, isMarked(row) else { return [row.item] }
        if case .part(let id, _) = row.item {
            let parts = layer(id).map { layer in parts(of: layer).indices.filter { isPartMarked($0, of: layer) }.map { Project.OutlineRow.Item.part(id, $0) } } ?? []
            return [row.item] + parts.filter { $0 != row.item }
        }
        if case .folder = row.item, modeling.selection.objects == project.contents(ofFolder: row.item.id), modeling.selection.layers.isEmpty { return [row.item] }
        let chosen = modeling.selection
        var result: [Project.OutlineRow.Item] = []
        func visit(_ items: [Project.SceneItem]) {
            for item in items {
                if let children = item.children {
                    // A folder goes as a whole when everything in it is selected, unless somebody takes something out of it.
                    let isWhole = isFolderMarked(item.id) && item.objects.allSatisfy { !row.members.contains($0) }
                    if isWhole { result.append(.folder(item.id)) } else { visit(children) }
                } else if chosen.objects.contains(item.id) {
                    result.append(.object(item.id))
                } else if !chosen.layers.isEmpty, let object = project.objects.first(where: { $0.id == item.id }) {
                    // Whatever hangs on another layer comes along with that one.
                    let view = project.alone(object)
                    result += view.layerTree.map(\.id).filter { chosen.layers.contains($0) && chosen.layers.isDisjoint(with: view.ancestors(ofLayer: $0)) }.map { .layer($0) }
                }
            }
        }
        visit(project.sceneTree)
        // Copies that share a row are one thing here.
        let shared = rows.filter { !$0.together.isEmpty }
        result = result.reduce(into: []) { all, item in
            let item = shared.first { $0.members.contains(item.id) }?.item ?? item
            if !all.contains(item) { all.append(item) }
        }
        return [row.item] + result.filter { $0 != row.item }
    }
}
