import SwiftUI
import simd

/// The object brush: drawing with whole objects, such as trees, rocks or grass.
extension ModelingController {
    // MARK: Sources

    /// What can be painted with right now. Objects may be gone, and files too.
    var stampSources: [ObjectStamp.Source] {
        stamp.sources.filter { source in
            switch source {
            case .object(let id): editor.project.objects.contains { $0.id == id && !$0.isEmpty }
            case .library(let name): Shelf.objects.item(named: name) != nil
            }
        }
    }

    /// Chooses one thing to paint with, or several when they are mixed.
    func chooseStampSource(_ source: ObjectStamp.Source) {
        bindFolder(source)
        var sources = stamp.mixes ? stampSources : []
        if let index = sources.firstIndex(of: source) { sources.remove(at: index) } else { sources.append(source) }
        stamp.sources = sources
        plannedStamp = nil
        // There is nothing else to choose, and the next tap is meant for the canvas.
        if !stamp.mixes { showsStampSources = false }
    }

    /// Whoever paints with a folder needs all of it as one object. That has the same id.
    private func bindFolder(_ source: ObjectStamp.Source) {
        guard case .object(let id) = source, editor.project.folder(id) != nil else { return }
        editor.heldFolder = id
        editor.bindHeldFolder(.group)
    }

    /// Starts to paint with an object or a folder, whatever tool was active before.
    func paint(with source: ObjectStamp.Source) {
        bindFolder(source)
        stamp.sources = [source]
        plannedStamp = nil
        if editor.mode == .level { editor.levels.tool = .objects } else { tool = .stamp }
    }

    /// Starts to paint with something from the library. It is read first, so that the first stroke does not have to wait.
    func paint(with item: ProjectItem) async throws {
        keep(try await ProjectPackage.load(item.url), as: item.name)
        paint(with: .library(item.name))
    }

    /// A file from the library as a single object. It is read when it is needed for the first time.
    private func file(_ name: String) -> Project? {
        if let known = stampFiles[name] { return known }
        guard let item = Shelf.objects.item(named: name), let project = try? ProjectPackage.read(FileWrapper(url: item.url)) else { return nil }
        keep(project, as: name)
        return stampFiles[name]
    }

    private func keep(_ file: Project, as name: String) {
        var project = file
        project.joinObjects(project.objects.map(\.id))
        project.objects[0].name = name
        project.objects[0].settleOrigin()
        stampFiles[name] = project
    }

    /// The object in the scene that copies are made from. Nil for a file that nobody has painted with yet.
    private func original(_ source: ObjectStamp.Source) -> UUID? {
        switch source {
        case .object(let id): id
        case .library(let name): stamp.originals[name].flatMap { original in editor.project.objectIndex(original.object).map { _ in original.object } }
        }
    }

    /// Everything that was painted with what is chosen now, and the originals.
    private var stampFamily: Set<UUID> { Set(stampSources.compactMap(original).flatMap(editor.project.linkedCopies)).union(stampedCopies) }

    // MARK: Planning

    private func plan() -> StampPlan? {
        if let plannedStamp { return plannedStamp }
        guard let source = stampSources.randomElement() else { return nil }
        let angle: Float = switch stamp.turn {
        case .none: 0
        case .quarters: Float(Int.random(in: 0..<4)) * .pi / 2
        case .free: Float.random(in: 0..<2 * .pi)
        }
        // Half and double are equally far from the original.
        let scale = Float(exp2(Double.random(in: -1...1) * log2(1 + stamp.variation)))
        plannedStamp = StampPlan(source: source, angle: angle, scale: scale)
        return plannedStamp
    }

    /// Where a copy would stand. Copies that are all the same stay on the grid.
    private func stampPlace(_ touch: CanvasTouch, for plan: StampPlan) -> SIMD3<Float>? {
        guard var place = editor.visibleProject.ground(touch.ray, ignoring: stampFamily) else { return nil }
        if editor.mode == .level { return shape(of: plan).map { editor.levels.offset(of: $0, to: place, ignoring: stampFamily) } }
        let step = stamp.isExact ? snapStep : 0, pixel = 1 / Float(editor.project.pixelsPerUnit)
        for axis in [0, 2] { place[axis] = step > 0 ? (place[axis] / step).rounded() * step : (place[axis] / pixel).rounded() * pixel }
        return place
    }

    /// The room that a copy takes up around the point that it stands on.
    private func shape(of plan: StampPlan) -> PlacedObject? {
        var object: SceneObject, density: Float = 1, plan = plan
        if let id = original(plan.source), let known = editor.project.objects.first(where: { $0.id == id }) {
            (object, plan) = (known, relative(plan))
        } else if case .library(let name) = plan.source, let file = file(name) {
            (object, density) = (file.objects[0], Float(file.pixelsPerUnit) / Float(editor.project.pixelsPerUnit))
        } else {
            return nil
        }
        object.transform(by: matrix(of: plan, from: object.origin, to: .zero, density: density), .stretches)
        return object.bounds.map { PlacedObject(low: $0.min, high: $0.max) }
    }

    /// Brings something to its place, after it was turned and scaled by chance.
    private func matrix(of plan: StampPlan, from origin: SIMD3<Float>, to place: SIMD3<Float>, density: Float = 1) -> simd_float4x4 {
        simd_float4x4(translation: place, rotation: simd_quatf(angle: plan.angle, axis: .up), scale: SIMD3(repeating: plan.scale * density)) * simd_float4x4(translation: -origin)
    }

    /// The next copy, right where a tap would put it, and the sheets that it needs.
    func stampPreview(_ touch: CanvasTouch) -> (mesh: Mesh, sheets: [Sheet])? {
        guard !isErasingStamps, let plan = plan(), let place = stampPlace(touch, for: plan) else { return nil }
        var object: SceneObject, sheets: [Sheet] = []
        if let id = original(plan.source), let known = editor.project.objects.first(where: { $0.id == id }) {
            object = known
            let relative = self.relative(plan)
            object.transform(by: matrix(of: relative, from: object.origin, to: place), .stretches)
        } else if case .library(let name) = plan.source, let file = file(name) {
            (object, sheets) = (file.objects[0], file.sheets)
            object.transform(by: matrix(of: plan, from: object.origin, to: place, density: Float(file.pixelsPerUnit) / Float(editor.project.pixelsPerUnit)), .stretches)
        } else {
            return nil
        }
        var mesh = Mesh()
        for layer in object.layers where layer.isShown { mesh.append(layer.finished(pixel: editor.project.pixelLength).mesh) }
        return (mesh, sheets)
    }

    /// What it takes to get from the first copy of a file to the next one, because the first one was turned and scaled by chance as well.
    private func relative(_ plan: StampPlan) -> StampPlan {
        guard case .library(let name) = plan.source, let first = stamp.originals[name] else { return plan }
        return StampPlan(source: plan.source, angle: plan.angle - first.angle, scale: plan.scale / first.scale)
    }

    /// The room that the next copy takes up.
    private func radius(of plan: StampPlan) -> Float? {
        if let id = original(plan.source), let object = editor.project.objects.first(where: { $0.id == id }) {
            return editor.project.standingRadius(of: object) * relative(plan).scale
        }
        guard case .library(let name) = plan.source, let file = file(name) else { return nil }
        return file.standingRadius(of: file.objects[0]) * plan.scale * Float(file.pixelsPerUnit) / Float(editor.project.pixelsPerUnit)
    }

    // MARK: Painting

    func beginStamping(_ touch: CanvasTouch) {
        if isErasingStamps {
            editor.beginChange(tool.stepName)
            stroke = .eraseStamps
            return eraseStamps(touch)
        }
        guard let plan = plan() else { return showsStampSources = true }
        editor.beginChange(tool.stepName)
        let project = editor.project
        let family = stampFamily, taken = project.objects.filter { family.contains($0.id) }.map { ($0.origin, project.standingRadius(of: $0)) }
        stroke = .stamp(StampStroke(last: touch, taken: taken, next: plan))
        // The first one goes where the finger is, no matter how close others are. That is what somebody asked for.
        put(at: touch, keepsDistance: false)
    }

    func moveStamping(_ painting: StampStroke, _ touch: CanvasTouch) {
        // A fast finger leaves gaps between two events, and copies belong into those too.
        let way = CGPoint(x: touch.location.x - painting.last.location.x, y: touch.location.y - painting.last.location.y)
        let steps = max(Int(hypot(way.x, way.y) / 12), 1)
        for step in 1...steps {
            var between = touch
            let share = CGFloat(step) / CGFloat(steps)
            between.location = CGPoint(x: painting.last.location.x + way.x * share, y: painting.last.location.y + way.y * share)
            put(at: between, keepsDistance: true)
        }
        if case .stamp(var next) = stroke {
            next.last = touch
            stroke = .stamp(next)
        }
    }

    private func put(at touch: CanvasTouch, keepsDistance: Bool) {
        guard case .stamp(var painting) = stroke, let place = stampPlace(touch, for: painting.next), let radius = radius(of: painting.next) else { return }
        let plan = painting.next
        let isClose = painting.taken.contains { other in
            let gap = SIMD2(other.place.x - place.x, other.place.z - place.z)
            return abs(other.place.y - place.y) < radius * 4 && simd_length(gap) < (radius + other.radius) * Float(stamp.spacing) - 1e-3
        }
        guard !(keepsDistance && isClose) else { return }
        var id: UUID?
        if let source = original(plan.source) {
            let relative = relative(plan)
            editor.change { id = $0.stamp(source, at: place, angle: relative.angle, scale: relative.scale, isLinked: stamp.isLinked) }
        } else if case .library(let name) = plan.source, let file = file(name) {
            editor.change { project in
                let active = project.activeObjectID, isFirst = project.isUntouched
                guard var object = project.adoptObjects(of: file).first else { return }
                object.transform(by: matrix(of: plan, from: object.origin, to: place), .stretches)
                object.rename(project.freeObjectName(like: name))
                project.add(object)
                if isFirst { project.removeObject(active) } else { project.activeObjectID = active }
                id = object.id
            }
            if let id { stamp.originals[name] = ObjectStamp.Original(object: id, angle: plan.angle, scale: plan.scale) }
        }
        guard let id else { return }
        stampedCopies.insert(id)
        // A forest shares one row in the list from the start. Whoever wants to see every tree there can change that, and it stays that way.
        let family = editor.project.linkedCopies(of: id)
        if family.count == 2, let link = editor.project.objects.first(where: { $0.id == id })?.link { editor.sharedLinks.insert(link.group) }
        painting.taken.append((place, radius))
        plannedStamp = nil
        if let next = self.plan() { painting.next = next }
        stroke = .stamp(painting)
    }

    /// Takes copies away that a finger goes over. Everything else is safe.
    func eraseStamps(_ touch: CanvasTouch) {
        guard let object = editor.mode == .level ? editor.levels.model(at: touch) : sceneHit(touch)?.object, stampFamily.contains(object), editor.project.objects.count > 1 else { return }
        // Another copy takes over when the one that all others are made from goes away. The last one of its kind stays, because nothing
        // would be left to paint with.
        let others = editor.project.linkedCopies(of: object).filter { $0 != object }
        if let index = stamp.sources.firstIndex(of: .object(object)) {
            guard let next = others.first else { return }
            stamp.sources[index] = .object(next)
        }
        if let name = stamp.originals.first(where: { $0.value.object == object })?.key { stamp.originals[name] = nil }
        editor.change { $0.removeObject(object) }
    }

    /// Ends a stroke. One that put nothing down is no step.
    func endStamping() {
        let isSame = editor.projectBeforeChange.objects.map(\.id) == editor.project.objects.map(\.id)
        if isSame { editor.cancelChange() } else { editor.endChange() }
        editor.validate()
    }
}
