import SwiftUI
import simd

/// Where a selection is, how far it is turned and how large it is, as numbers that people can read and type.
struct SelectionNumbers: Equatable {
    enum Row: CaseIterable { case location, rotation, scale }

    /// One of the nine numbers.
    struct Field: Hashable {
        var row: Row
        var axis: Int
    }

    /// The point that everything turns around, which is where the handles are.
    var center: SIMD3<Float>
    var stance = Stance()

    /// In pixels, degrees or percent.
    func value(_ field: Field, pixelsPerUnit: Float) -> Double {
        let value: Double = switch field.row {
        case .location: Double(center[field.axis] * pixelsPerUnit)
        case .rotation: Double(stance.turn[field.axis])
        case .scale: Double(stance.scale[field.axis]) * 100
        }
        return (value * 1000).rounded() / 1000
    }

    /// Takes a number that somebody has typed. One that is far too long stops where there is nothing more to see. Linked sides keep their
    /// proportions, and nothing gets more than `growth` times as large.
    mutating func set(_ value: Double, _ field: Field, pixelsPerUnit: Float, isLinked: Bool, growth: Float) {
        guard !value.isNaN else { return }
        let axis = field.axis, most = Double(Transformation.reach)
        switch field.row {
        case .location: center[axis] = Float(min(max(value / Double(pixelsPerUnit), -most), most))
        case .rotation: stance.turn[axis] = Float(min(max(value, -Transformation.mostDegrees), Transformation.mostDegrees))
        case .scale:
            let old = stance.scale, next = min(Float(min(max(value, 1), 1e9)) / 100, old[axis] * growth)
            if isLinked { stance.scale = old * (next / old[axis]) }
            // Otherwise tiny errors would stand in the place of the number.
            stance.scale[axis] = next
        }
    }
}

/// What somebody is typing. Every number starts from how things were before its first digit, and all of its digits are one step.
struct TypedNumbers {
    let start: SelectionNumbers
    let growth: Float
    var now: SelectionNumbers
    var isApplied = false
    /// Both tell whether something else has happened since.
    var step: Int
    var version: Int
}

extension ModelingController {
    /// The numbers of the selection. Nil when there is nothing that can be moved.
    ///
    /// Objects and layers remember how far they were turned and scaled. Several of them together, and parts of a layer, have no turn of their
    /// own, so theirs begins at zero, and goes on for as long as nothing else is done.
    var numbers: SelectionNumbers? {
        guard tool == .select, !selection.isEmpty else { return nil }
        if let typedNumbers, isCurrent(typedNumbers) { return typedNumbers.now }
        guard let center = selectsObjects ? objectBounds.flatMap({ _ in objectOrigin }) : gizmo?.center else { return nil }
        return SelectionNumbers(center: center, stance: movesOrigin ? Stance() : ownStance ?? Stance())
    }

    /// Opens the panel with the numbers. Those of single points are there to be changed, so a shape is converted first.
    func showNumbers() {
        guard selectsObjects || canEdit(then: { self.showsNumbers = true }) else { return }
        showsNumbers = true
    }

    /// A single point has no size, and neither has an origin, so they can only be moved.
    var canType: (SelectionNumbers.Row) -> Bool { { [self] in $0 == .location || canChooseHandles } }

    func number(_ field: SelectionNumbers.Field) -> Double? { numbers?.value(field, pixelsPerUnit: Float(editor.project.pixelsPerUnit)) }

    private func isCurrent(_ typed: TypedNumbers) -> Bool { typed.step == editor.changeCount && typed.version == selectionVersion }

    /// How the only object or layer in the selection stands.
    private var ownStance: Stance? {
        guard selectsObjects, selection.objects.count + selection.layers.count == 1, chosenFolder == nil else { return nil }
        let project = editor.project
        if let place = selection.layers.first.flatMap(project.place(ofLayer:)) { return project.objects[place.object].layers[place.layer].stance }
        return project.objectIndex(selection.objects.first).flatMap { project.objects[$0].stance }
    }

    /// The next number that is typed starts from how things are now, and is a step of its own.
    func beginNumber() {
        guard let numbers, let bounds = selectionBounds else { return }
        typedNumbers = TypedNumbers(
            start: numbers, growth: max(Transformation.reach / max((bounds.max - bounds.min).max(), 1e-3), 1), now: numbers, step: editor.changeCount, version: selectionVersion)
    }

    /// Takes a number that somebody types. It takes the place of the one with a digit less.
    func setNumber(_ value: Double, _ field: SelectionNumbers.Field) {
        if typedNumbers.map(isCurrent) != true { beginNumber() }
        guard var typed = typedNumbers, isCurrent(typed), canType(field.row) else { return }
        var next = typed.start
        next.set(value, field, pixelsPerUnit: Float(editor.project.pixelsPerUnit), isLinked: settings.linksScale, growth: typed.growth)
        guard next != typed.now else { return }
        if typed.isApplied { editor.takeBackLastChange() }
        typed.isApplied = next != typed.start
        typed.now = typed.isApplied ? apply(next, from: typed.start, field.row) : next
        (typed.step, typed.version) = (editor.changeCount, selectionVersion)
        typedNumbers = typed
    }

    // MARK: Applying

    /// Makes a step out of the difference between two sets of numbers. Returns the ones that it has really become, because points on a mirror
    /// stay there.
    private func apply(_ next: SelectionNumbers, from start: SelectionNumbers, _ row: SelectionNumbers.Row) -> SelectionNumbers {
        if movesOrigin {
            setOrigin { _ in next.center }
            return next
        }
        let name: StepName = switch row {
        case .location: .move
        case .rotation: .turn
        case .scale: .scale
        }
        let way = simd_float4x4(translation: next.center - start.center) * start.stance.way(to: next.stance, around: start.center)
        guard selectsObjects else { return movePoints(by: way, name, row, next) }
        let objects = movedObjects, layers = selection.layers, isAlone = objects.count + layers.count == 1 && chosenFolder == nil
        editor.change(name) { project in
            project.transformObjects(objects, by: way)
            project.transformLayers(layers, by: way)
            // What was typed is what stands there, whatever else would be the same turn, and without tiny errors.
            guard isAlone else { return }
            let stance = next.stance == Stance() ? nil : next.stance
            if let place = layers.first.flatMap(project.place(ofLayer:)) { project.objects[place.object].layers[place.layer].stance = stance }
            if let id = objects.first { project.updateObject(id) { ($0.origin, $0.stance) = (next.center, stance) } }
        }
        return next
    }

    private func movePoints(by way: simd_float4x4, _ name: StepName, _ row: SelectionNumbers.Row, _ next: SelectionNumbers) -> SelectionNumbers {
        guard let mesh = editor.activeLayer?.mesh, let old = selectionBounds else { return next }
        let earlier = repeatableMove, move = PointMove(mesh, selectedVertices(in: mesh), keepsShape: row != .scale, mirror: earlier == .identity ? nil : mirror, clipping: clippedTileSizes)
        editor.beginChange(name)
        show(move, isNewCopy: earlier == .identity) { way.transform(point: $0).settled }
        settle(move, by: row == .location ? way.translation : nil)
        if let earlier { repeatableMove = way * earlier }
        editor.endChange()
        remember()
        var result = next
        if row == .location, let new = selectionBounds { result.center = next.center - way.translation + (new.min + new.max - old.min - old.max) / 2 }
        return result
    }
}
