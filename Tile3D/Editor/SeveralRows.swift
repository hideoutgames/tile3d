import Foundation

/// Several rows of the scene list at once. What is selected together is always of one kind: objects, layers of one object, or parts of one
/// layer, because everything that can be done with them works on one of these.
extension Editor {
    /// Whether the list takes more than one thing in hand. Other modes only ever go on with one.
    var selectsRows: Bool { mode == .model }

    /// Whether a row stands for something that is selected or in hand. A layer does not when that is only one of its parts.
    func isMarked(_ row: Project.OutlineRow) -> Bool {
        switch row.item {
        case .folder(let id): isFolderMarked(id)
        // Linked copies share a row, and any of them can be the one.
        case .object: row.members.contains(where: isMarked)
        case .layer(let id): isMarked(id) && layer(id).map(hasMarkedPart) == false
        case .part(let id, let number): layer(id).map { isPartMarked(number, of: $0) } ?? false
        }
    }

    private func layer(_ id: UUID) -> ModelLayer? { project.object(ofLayer: id)?.layers.first { $0.id == id } }

    // MARK: Selecting

    /// Adds a row to what is selected, or takes it out again.
    func toggleRow(_ row: Project.OutlineRow) {
        guard selectsRows else { return }
        let adds = !isMarked(row)
        switch row.item {
        case .folder(let id): choose(objects: Set(project.objects(inFolder: id)), adds: adds)
        case .object: choose(objects: Set(row.members), adds: adds)
        case .layer(let id): choose(layers: [id], adds: adds)
        case .part(let id, let number): choose(parts: [number], of: id, adds: adds)
        }
    }

    /// Selects everything from the closest row that is selected already to another one. Whatever was selected before stays that way.
    func selectRows(to index: Int, in rows: [Project.OutlineRow]) {
        guard selectsRows, rows.indices.contains(index) else { return }
        // With nothing to start from, it is like any other tap.
        guard let start = rows.indices.filter({ isMarked(rows[$0]) }).min(by: { abs($0 - index) < abs($1 - index) }) else { return toggleRow(rows[index]) }
        let range = min(start, index)...max(start, index), target = rows[index]
        var objects: Set<UUID> = [], layers: Set<UUID> = [], parts: Set<Int> = []
        for place in range {
            if let object = rows[place].object { objects.insert(object) }
            switch rows[place].item {
            case .folder(let id):
                // What is in an open folder has rows of its own, and those further down are not meant.
                let isOpen = place + 1 < rows.count && rows[place + 1].depth > rows[place].depth
                if !isOpen || place == index { objects.formUnion(project.objects(inFolder: id)) }
            case .object: objects.formUnion(rows[place].members)
            case .layer(let id): layers.insert(id)
            case .part(let id, let number):
                layers.insert(id)
                parts.insert(number)
            }
        }
        switch target.item {
        case .part(let id, _) where objects.count == 1 && layers.count == 1: choose(parts: parts, of: id, adds: true)
        case .part(let id, _) where objects.count == 1, .layer(let id) where objects.count == 1:
            // Others may hang on the layers that this one hangs on, and those are not meant either.
            choose(layers: layers.subtracting(project.focusing(on: target.object!).ancestors(ofLayer: id)), adds: true)
        default: choose(objects: objects, adds: true)
        }
    }

    private func choose(objects ids: Set<UUID>, adds: Bool) {
        guard !ids.isEmpty else { return }
        var next: Set<UUID> = [project.activeObjectID]
        if selectsWhole {
            // Something inside of an object gives way to the whole object, but it does not go together with others.
            if !modeling.selection.layers.isEmpty || modeling.takesParts, !ids.contains(project.activeObjectID) { return refuse("Pick objects or layers, not both") }
            next = modeling.selection.objects
        }
        if adds { next.formUnion(ids) } else { next.subtract(ids) }
        if next.isEmpty { modeling.clearSelection() } else { modeling.select(objects: next) }
    }

    private func choose(layers ids: Set<UUID>, adds: Bool) {
        guard let object = ids.first.flatMap(project.object(ofLayer:))?.id else { return }
        let chosen = modeling.selection, isInHand = object == project.activeObjectID
        var next = chosen.layers
        if !selectsWhole {
            guard isInHand else { return refuse("Pick layers of the same object") }
            next = Set([activeLayer?.id].compactMap(\.self))
        } else if !chosen.layers.isEmpty {
            guard isInHand else { return refuse("Pick layers of the same object") }
        } else if !chosen.objects.isEmpty {
            // Whoever has an object in hand goes on with something inside of it, but not with several of them.
            guard chosen.objects == [object] else { return refuse("Pick objects or layers, not both") }
        } else if modeling.takesParts {
            guard let layer = activeLayer?.id, ids.contains(layer) else { return refuse("Pick layers or parts, not both") }
        }
        if adds { next.formUnion(ids) } else { next.subtract(ids) }
        if next.isEmpty { modeling.clearSelection() } else { modeling.select(layers: next) }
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
        var result: [Project.OutlineRow.Item] = []
        switch row.item {
        case .folder: break
        case .object:
            let chosen = modeling.selection.objects
            func visit(_ items: [Project.SceneItem]) {
                for item in items {
                    if let children = item.children {
                        // A folder goes as a whole when everything in it is selected, unless somebody takes something out of it.
                        let isWhole = isFolderMarked(item.id) && item.objects.allSatisfy { !row.members.contains($0) }
                        if isWhole { result.append(.folder(item.id)) } else { visit(children) }
                    } else if chosen.contains(item.id) {
                        result.append(.object(item.id))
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
        case .layer:
            // Whatever hangs on another layer comes along with that one.
            let chosen = modeling.selection.layers
            result = project.layerTree.map(\.id).filter { id in chosen.contains(id) && !project.ancestors(ofLayer: id).contains(where: chosen.contains) }.map { .layer($0) }
        case .part(let id, _):
            if let layer = layer(id) { result = parts(of: layer).indices.filter { isPartMarked($0, of: layer) }.map { .part(id, $0) } }
        }
        return [row.item] + result.filter { $0 != row.item }
    }
}
