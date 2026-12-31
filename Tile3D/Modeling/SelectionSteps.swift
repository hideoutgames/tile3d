import Foundation

/// What was selected one after the other, for every state of the project. So undo takes back a selection as well, when that was the last thing that
/// somebody did.
///
/// It changes nothing about the model, so it is not saved, and the list of all steps leaves it out.
struct SelectionSteps {
    /// Everything that it takes to select the same things again.
    struct Step: Equatable {
        var kind: ElementKind
        var selection: ModelSelection
        var object: UUID
        var layer: UUID?
        /// The tiles that points and edges are taken from, when these are not all of the layer.
        var scope: Set<Int>?
        /// The folder in hand.
        var folder: UUID?
        /// Whether these are copies that nobody has let go of since they were made.
        var isFresh = false
        /// How many points and tiles the layer has. Their numbers mean nothing in another mesh.
        var size: SIMD2<Int>

        /// Whether people see a difference. Nothing is the same everywhere, and whole layers do not depend on the one in hand.
        func looksLike(_ other: Step) -> Bool {
            if selection.isEmpty || other.selection.isEmpty { return selection.isEmpty == other.selection.isEmpty }
            return kind == other.kind && selection == other.selection && (selection.isWhole || layer == other.layer)
        }

        fileprivate var weight: Int { selection.faces.count + selection.edges.count + selection.points.count + (scope?.count ?? 0) + 1 }
    }

    private struct List {
        var steps: [Step]
        var index = 0

        var weight: Int { steps.reduce(0) { $0 + $1.weight } }

        mutating func add(_ step: Step) {
            steps.removeSubrange((index + 1)...)
            steps.append(step)
            index += 1
        }

        mutating func replace(with step: Step) {
            steps.removeSubrange(index...)
            steps.append(step)
        }
    }

    /// By the number of the state, see `ProjectHistory.position`.
    private var lists: [Int: List] = [:]
    /// How many things all of them may hold together.
    private static let limit = 2_000_000

    func current(at state: Int) -> Step? { lists[state].map { $0.steps[$0.index] } }
    func canGoBack(at state: Int) -> Bool { lists[state].map { $0.index > 0 } ?? false }
    func canGoForward(at state: Int) -> Bool { lists[state].map { $0.index + 1 < $0.steps.count } ?? false }

    /// The model has just changed. What is selected now is where this state begins, and later ones are gone.
    mutating func begin(with step: Step, at state: Int) {
        lists = lists.filter { $0.key < state }
        lists[state] = List(steps: [step])
        trim()
    }

    /// Takes in what is selected after something else was. Joined, both are one step.
    mutating func add(_ step: Step, after before: Step, at state: Int, isJoined: Bool = false) {
        var list = lists[state] ?? List(steps: [before])
        // It can change without a step, for example with the tool.
        if !list.steps[list.index].looksLike(before) { list.add(before) }
        if step.looksLike(before) { list.steps[list.index] = step } else if isJoined, list.index > 0 { list.replace(with: step) } else { list.add(step) }
        lists[state] = list
        trim()
    }

    /// Goes one step back or forward, and tells what was selected there.
    mutating func go(by way: Int, at state: Int) -> Step? {
        guard var list = lists[state], list.steps.indices.contains(list.index + way) else { return nil }
        list.index += way
        lists[state] = list
        return list.steps[list.index]
    }

    /// Only a part of a step may be left, because some of it is hidden by now.
    mutating func correct(_ step: Step, at state: Int) { if let index = lists[state]?.index { lists[state]!.steps[index] = step } }

    mutating func removeAll() { lists = [:] }
    mutating func remove(at state: Int) { lists[state] = nil }

    /// The oldest go first.
    private mutating func trim() {
        var weight = lists.values.reduce(0) { $0 + $1.weight }
        for state in lists.keys.sorted().dropLast() where weight > Self.limit { weight -= lists.removeValue(forKey: state)!.weight }
        guard let last = lists.keys.max() else { return }
        while weight > Self.limit || lists[last]!.steps.count > 200, lists[last]!.index > 0 {
            weight -= lists[last]!.steps.removeFirst().weight
            lists[last]!.index -= 1
        }
    }
}

extension ModelingController {
    /// Whether undo is about selections right now. With another tool nobody would see them.
    private var hasSteps: Bool { editor.mode == .model && tool == .select }
    var canTakeBackSelection: Bool { hasSteps && hasEarlierSelection }
    var canBringBackSelection: Bool { hasSteps && hasLaterSelection }

    private var state: Int { editor.document.history.position }

    private var selectionStep: SelectionSteps.Step {
        let layer = editor.activeLayer, isHeld = scope.heldLayer != nil && scope.heldLayer == layer?.id
        return SelectionSteps.Step(
            kind: elementKind, selection: selection, object: editor.project.activeObjectID, layer: layer?.id, scope: isHeld ? seenLayer?.faces : nil, folder: editor.heldFolder,
            isFresh: !editor.freshCopies.isEmpty, size: layer.map { SIMD2($0.mesh.vertices.count, $0.mesh.faces.count) } ?? .zero)
    }

    /// Looks at the end of this moment what is selected then. A single tap may change it several times.
    func noteSelection() {
        guard !isNotingSelection else { return }
        isNotingSelection = true
        // The project may be closed by then, and these tools only work together with the editor.
        Task { [weak editor] in editor?.endMoment() }
    }

    /// The model has another shape now, so whatever is selected belongs to that.
    func noteChange() {
        isNewState = true
        noteSelection()
    }

    /// Notes what is selected, if that is still to be done.
    func settleSelection() {
        guard isNotingSelection else { return }
        // The end of a drag asks for this once more.
        guard !isDrawing, !editor.isInsideChange else { return isNotingSelection = false }
        isNotingSelection = false
        let now = selectionStep
        if isNewState {
            selectionSteps.begin(with: now, at: state)
        } else {
            var nothing = now
            (nothing.selection, nothing.folder) = (ModelSelection(), nil)
            selectionSteps.add(now, after: lastSelectionStep ?? nothing, at: state, isJoined: joinsSelections)
        }
        (isNewState, joinsSelections, lastSelectionStep) = (false, false, now)
        refreshSelectionSteps()
    }

    private func refreshSelectionSteps() {
        let (back, forward) = (selectionSteps.canGoBack(at: state), selectionSteps.canGoForward(at: state))
        if hasEarlierSelection != back { hasEarlierSelection = back }
        if hasLaterSelection != forward { hasLaterSelection = forward }
    }

    /// Goes back to what was selected before, as long as nothing else has happened since. Returns whether there was anything.
    func takeBackSelection() -> Bool { changeSelection(by: -1) }
    func bringBackSelection() -> Bool { changeSelection(by: 1) }

    private func changeSelection(by way: Int) -> Bool {
        settleSelection()
        guard hasSteps, !isDrawing, let step = selectionSteps.go(by: way, at: state) else { return false }
        guard restore(step) else {
            selectionSteps.remove(at: state)
            refreshSelectionSteps()
            return false
        }
        (repeatableMove, isSelectionUsed, lastTap) = (nil, false, nil)
        return true
    }

    /// Undo or redo has led to another state of the project. What was selected there last is selected again.
    func arrive() {
        (isNewState, joinsSelections) = (false, false)
        if hasSteps, let step = selectionSteps.current(at: state) { _ = restore(step) }
        lastSelectionStep = selectionStep
        refreshSelectionSteps()
    }

    /// Selects what was selected in a step. Returns false when that is no longer there.
    private func restore(_ step: SelectionSteps.Step) -> Bool {
        let project = editor.project
        if step.selection.isWhole {
            let layers = Set(project.allLayers.map(\.id))
            guard step.selection.objects.allSatisfy({ project.objectIndex($0) != nil }), step.selection.layers.isSubset(of: layers) else { return false }
        } else if !step.selection.isEmpty {
            guard let mesh = project.object(ofLayer: step.layer ?? UUID())?.layers.first(where: { $0.id == step.layer })?.mesh,
                  step.size == SIMD2(mesh.vertices.count, mesh.faces.count) else { return false }
        }
        if step.selection.isEmpty {
            if !selection.isEmpty { selection = ModelSelection() }
            // A folder may have been in hand, with nothing in it that could be selected.
            if step.folder != nil, project.activeObjectID != step.object, project.objectIndex(step.object) != nil { editor.activate(step.object) }
        } else if !selectionStep.looksLike(step) || scope.heldLayer != nil || step.scope != nil {
            if project.activeObjectID != step.object { editor.activate(step.object) }
            if editor.activeLayer?.id != step.layer { editor.activeLayerID = step.layer }
            for id in step.selection.objects { editor.isolation.show(.object(id)) }
            for id in step.selection.layers { editor.isolation.show(.layer(id)) }
            // Another kind of thing would turn what is selected into something else on the way.
            if elementKind != step.kind {
                selection = ModelSelection()
                elementKind = step.kind
            }
            scope.end()
            if let tiles = step.scope, let layer = editor.activeLayer { scope.hold(tiles, of: layer) }
            selection = step.selection.isWhole ? step.selection : seen(step.selection)
        }
        editor.heldFolder = step.folder.flatMap { project.folder($0)?.id }
        if step.isFresh, selection.isWhole { editor.freshCopies = selection.objects.union(selection.layers) }
        knownObject = editor.project.activeObjectID
        lastSelectionStep = selectionStep
        selectionSteps.correct(lastSelectionStep!, at: state)
        refreshSelectionSteps()
        return true
    }
}
