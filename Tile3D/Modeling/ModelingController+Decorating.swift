import SwiftUI
import simd

extension ModelingController {
    func decorate(_ frame: inout SceneFrame, size: CGSize) {
        canvasSize = size
        frame.plane = WorkPlane()
        if tool.places {
            drawingPlane.follow(
                frame.camera, step: editor.gridLength, fingers: { [weak editor] in editor?.canvasFingers ?? 0 }, isBusy: { [weak self] in self?.isDrawing ?? false })
            frame.plane = plane
            frame.planeOpacity = drawingPlane.opacity
            frame.fadingPlane = drawingPlane.leaving
            frame.fadingPlaneOpacity = drawingPlane.leavingOpacity
        }
        frame.snapStep = snapStep
        frame.overlay.showsGrid = settings.showsGrid
        frame.edgeOpacity = settings.showsEdges ? 0.14 : 0
        frame.showsSmoothEdges = !selectsObjects

        // Nobody can take points in hand where nothing can be changed, such as those of a level.
        if tool == .select, let layer = editor.activeLayer, layer.isEditable, obstacle == nil {
            if elementKind == .point || elementKind == .edge { frame.edgeOpacity = 0.4 }
            if takesParts { drawParts(of: layer.mesh, into: &frame) } else if !takesWhole { addSelection(of: layer.mesh, to: &frame) }
        } else if tool == .cut(.point), let layer = editor.activeLayer, layer.isEditable, obstacle == nil {
            // Whoever adds points has to see where there are some.
            frame.edgeOpacity = 0.4
            let new = addedPoints.flatMap { $0.revision == layer.mesh.revision ? $0.points : nil } ?? []
            drawPoints(of: editor.isolation.seen(layer), layer.mesh, selected: new, shinesThrough: false, frame.colors, into: &frame.overlay)
        }
        if selectsObjects { drawObjects(into: &frame) } else { editor.mirror.draw(into: &frame, size: size, isBusy: isDrawing) }
        drawPreview(into: &frame)
        drawSolidHandles(into: &frame, size: size)
        if case .marquee(let from, let to, _, _) = stroke { drawMarquee(from, to, size: size, into: &frame) }
        drawGizmo(into: &frame, size: size)
    }

    // MARK: Selection

    private func addSelection(of mesh: Mesh, to frame: inout SceneFrame) {
        let isDark = frame.colors.label.x > 0.5, revision = seenLayer?.mesh.revision ?? mesh.revision
        let key = ModelingCache.TwinKey(version: selectionVersion, revision: revision, mirror: mirror)
        if let known = cache.selectionOverlay, known.key == key, known.dark == isDark { return frame.overlay.add(known.overlay) }
        var overlay = SceneOverlay()
        drawTwins(mesh, frame.colors, into: &overlay)
        drawSelection(mesh, frame.colors, into: &overlay)
        cache.selectionOverlay = (key, isDark, overlay)
        frame.overlay.add(overlay)
    }

    /// What follows the selection on the other sides of the mirror, a little lighter than the selection itself.
    private func drawTwins(_ mesh: Mesh, _ colors: CanvasColors, into overlay: inout SceneOverlay) {
        let twins = seen(twins), color = colors.selection.opacity(0.6)
        for face in twins.faces where face < mesh.faces.count {
            overlay.fill(mesh.positions(of: face), color.opacity(0.18))
            overlay.outline(mesh.positions(of: face), color, width: 1.5)
        }
        for edge in twins.edges where edge.b < mesh.vertices.count { overlay.line(mesh.position(edge.a), mesh.position(edge.b), color, width: 3, onTop: true) }
        for point in twins.points where point < mesh.vertices.count {
            overlay.point(mesh.position(point), .white, size: 13, border: color, borderWidth: 3, onTop: true)
        }
    }

    private func drawSelection(_ mesh: Mesh, _ colors: CanvasColors, into overlay: inout SceneOverlay) {
        let color = colors.selection
        var sides: [Edge: Int] = [:]
        for face in selection.faces where face < mesh.faces.count {
            overlay.fill(mesh.positions(of: face), color.opacity(0.22))
            for edge in mesh.faces[face].edges { sides[edge, default: 0] += 1 }
        }
        // The outline of the whole selection is strong, and the lines between its tiles are only hinted at.
        for (edge, count) in sides where count == 1 {
            overlay.line(mesh.position(edge.a), mesh.position(edge.b), colors.halo.opacity(0.7), width: 5.5)
        }
        for (edge, count) in sides {
            let a = mesh.position(edge.a), b = mesh.position(edge.b)
            overlay.line(a, b, count == 1 ? color : color.opacity(0.35), width: count == 1 ? 3 : 1)
            if count == 1 { overlay.line(a, b, color.opacity(0.3), width: 1.5, onTop: true) }
        }
        for edge in selection.edges where edge.b < mesh.vertices.count {
            overlay.line(mesh.position(edge.a), mesh.position(edge.b), colors.halo, width: 7, onTop: true)
        }
        for edge in selection.edges where edge.b < mesh.vertices.count {
            overlay.line(mesh.position(edge.a), mesh.position(edge.b), color, width: 4, onTop: true)
        }
        guard let seen = seenLayer else { return }
        // What a finger reaches behind the model shines through. In a huge mesh there would be nothing else to see.
        let shinesThrough = selectsThrough && mesh.vertices.count < 20_000
        if elementKind == .edge, shinesThrough {
            for edge in cache.edges(of: seen) { overlay.line(mesh.position(edge.a), mesh.position(edge.b), colors.label.opacity(0.14), width: 1.5, onTop: true) }
        }
        if elementKind == .point { drawPoints(of: seen, mesh, selected: selection.points, shinesThrough: shinesThrough, colors, into: &overlay) }
    }

    private func drawPoints(of seen: SeenMesh, _ mesh: Mesh, selected: Set<Int>, shinesThrough: Bool, _ colors: CanvasColors, into overlay: inout SceneOverlay) {
        for index in mesh.vertices.indices where seen.contains(point: index) {
            let isSelected = selected.contains(index)
            if !isSelected, shinesThrough {
                overlay.point(mesh.position(index), .white.opacity(0.4), size: 10, border: colors.label.opacity(0.25), borderWidth: 1.5, onTop: true)
            }
            overlay.point(
                mesh.position(index), isSelected ? colors.selection : .white, size: isSelected ? 14 : 10,
                border: isSelected ? .white : colors.label.opacity(0.55), borderWidth: isSelected ? 2 : 1.5, onTop: isSelected)
        }
    }

    // MARK: Objects

    /// Draws a line around selected objects, and shows them where they are being dragged.
    private func drawObjects(into frame: inout SceneFrame) {
        let colors = frame.colors, move = objectMove ?? .identity
        if let objectMove {
            for id in movedObjects { frame.objectTransforms[id] = objectMove }
            for id in movedLayers { frame.layerTransforms[id] = objectMove }
            showGrowingShapes(by: objectMove, in: &frame)
        }
        frame.addOutline(of: objectContours, moved: move, size: canvasSize)
        guard let origin = objectOrigin, let bounds = objectBounds else { return }
        if any(origin .< bounds.min - 0.01) || any(origin .> bounds.max + 0.01) {
            // An origin on its own needs something that shows where it belongs.
            let middle = move.transform(point: (bounds.min + bounds.max) / 2), start = move.transform(point: origin)
            frame.overlay.line(isTurning ? origin : start, middle, colors.selection.opacity(0.5), width: 1.5, onTop: true)
        }
        guard movesOrigin else { return }
        for object in editor.visibleProject.objects where object.isVisible {
            guard let box = object.bounds else { continue }
            frame.overlay.point((box.min + box.max) / 2, .white, size: 9, border: colors.selection, borderWidth: 2, onTop: true)
        }
        let unit = frame.camera.unitsPerPoint(at: origin, in: canvasSize)
        let ring = (0...32).map { step -> SIMD3<Float> in
            let angle = Float(step) / 32 * 2 * .pi
            return origin + (frame.camera.right * cos(angle) + frame.camera.up * sin(angle)) * 17 * unit
        }
        frame.overlay.path(ring, colors.selection, width: 3, halo: colors.halo)
    }

    /// Shapes get more tiles right while they are made larger, and not only when the finger lifts.
    private func showGrowingShapes(by move: simd_float4x4, in frame: inout SceneFrame) {
        let lengths = [move.columns.0, move.columns.1, move.columns.2].map { simd_length($0.xyz) }, moved = (objects: movedObjects, layers: movedLayers), project = editor.project
        guard lengths.contains(where: { abs($0 - 1) > 1e-4 }) else { return }
        if cache.grownShapes?.move != move { cache.grownShapes = (move, [:]) }
        for object in frame.project.objects.indices {
            let id = frame.project.objects[object].id
            for index in frame.project.objects[object].layers.indices {
                let layer = frame.project.objects[object].layers[index].id
                guard moved.objects.contains(id) || moved.layers.contains(layer), let shape = frame.project.objects[object].layers[index].shape, shape.solid.kind != .sprite else { continue }
                let mesh = cache.grownShapes?.meshes[layer] ?? project.place(ofLayer: layer).map { place in
                    var grown = project.objects[place.object].layers[place.layer]
                    grown.transform(by: move, isAnimated: false)
                    return grown.finished(pixel: project.pixelLength).mesh
                }
                guard let mesh else { continue }
                cache.grownShapes?.meshes[layer] = mesh
                frame.project.objects[object].layers[index].mesh = mesh
                // It is there already, so it must not move once more.
                frame.layerTransforms[layer] = moved.objects.contains(id) ? move.inverse : .identity
            }
        }
    }

    private var isTurning: Bool {
        if case .transform(let transformation, _) = stroke, case .turn = transformation.handle { return true }
        return false
    }

    // MARK: Handles

    private func drawGizmo(into frame: inout SceneFrame, size: CGSize) {
        var active: TransformGizmo.Handle?, shown = handles(frame.camera, size)
        switch stroke {
        case .transform(let transformation, _):
            active = transformation.handle
            // The middle of a selection wanders while it turns, but what it turns around does not.
            switch transformation.handle {
            case .turn, .pull: shown = transformation.movedGizmo
            default: if selectsObjects { shown = transformation.movedGizmo }
            }
        case .origin(let moving): active = moving.handle
        case .none: break
        default: return
        }
        shown?.draw(into: &frame.overlay, camera: frame.camera, size: size, colors: frame.colors, active: active)
    }

    private func drawSolidHandles(into frame: inout SceneFrame, size: CGSize) {
        guard let draft else { return }
        var active: SolidHandle?
        switch stroke {
        case .none: break
        case .resize(let handle, _, _, _, _): active = handle
        default: return
        }
        for handle in solidHandles(frame.camera) where active == nil || active == handle {
            let tip = place(of: handle, on: draft, frame.camera, size), unit = frame.camera.unitsPerPoint(at: tip, in: size)
            let color = frame.colors.selection
            frame.overlay.arrow(
                from: tip - direction(of: handle, on: draft) * 30 * unit, to: tip, unit: unit, camera: frame.camera, color, width: 6, head: 24, halo: frame.colors.halo)
        }
    }

    // MARK: Previews

    private func drawPreview(into frame: inout SceneFrame) {
        let accent = frame.colors.accent
        switch preview {
        case .tiles(let mesh):
            if editsCollision {
                for face in mesh.faces.indices { frame.overlay.fill(mesh.positions(of: face), accent.opacity(0.1)) }
            } else {
                frame.overlay.preview = mesh
            }
            for edge in mesh.uniqueEdges { frame.overlay.line(mesh.position(edge.a), mesh.position(edge.b), accent.opacity(0.7), width: 1.5) }
        case .stamp(let mesh, let sheets):
            PlacingPreview(mesh: mesh, sheets: sheets).add(to: &frame)
            frame.overlay.previewOpacity = 0.75
        case .face(let layer, let face):
            guard let mesh = editor.project.allLayers.first(where: { $0.id == layer })?.mesh, face < mesh.faces.count else { return }
            var color = accent
            if case .clear = tool { color = frame.colors.red }
            frame.overlay.outline(mesh.positions(of: face), color, width: 3)
        case .cut(let layer, _, let cuts):
            guard let mesh = editor.project.layerIndex(layer).map({ editor.project.layers[$0].mesh }) else { return }
            drawCut(cuts.flatMap { cut in cut.path.map { (cut.position(on: $0.0, in: mesh), cut.position(on: $0.1, in: mesh)) } }, width: 3, into: &frame)
        case .point(_, _, let points, let edges):
            drawCut(edges, width: 1.5, into: &frame)
            for point in points { frame.overlay.point(point, .white, size: 13, border: frame.colors.selection, borderWidth: 3) }
        case nil: break
        }
    }

    /// Edges that are not there yet.
    private func drawCut(_ edges: [(SIMD3<Float>, SIMD3<Float>)], width: Float, into frame: inout SceneFrame) {
        for (a, b) in edges { frame.overlay.line(a, b, frame.colors.halo, width: width * 2) }
        for (a, b) in edges {
            frame.overlay.line(a, b, frame.colors.selection, width: width)
            frame.overlay.line(a, b, frame.colors.selection.opacity(0.3), width: width / 2, onTop: true)
        }
    }

    private func drawMarquee(_ from: CGPoint, _ to: CGPoint, size: CGSize, into frame: inout SceneFrame) {
        let corners = [from, CGPoint(x: to.x, y: from.y), to, CGPoint(x: from.x, y: to.y)].map { point in
            let ray = frame.camera.ray(through: point, in: size)
            return ray.point(at: frame.camera.isOrthographic ? 10 : frame.camera.distance * 0.5)
        }
        frame.overlay.fill(corners, frame.colors.accent.opacity(0.12), onTop: true)
        frame.overlay.outline(corners, frame.colors.accent, width: 1.5, onTop: true)
    }
}

nonisolated extension SceneOverlay {
    mutating func add(_ other: SceneOverlay) {
        solids += other.solids
        lines += other.lines
        points += other.points
        topSolids += other.topSolids
        topLines += other.topLines
        topPoints += other.topPoints
    }
}
