import SwiftUI
import simd

extension ModelingController {
    func decorate(_ frame: inout SceneFrame, size: CGSize) {
        frame.plane = WorkPlane()
        if tool.places {
            drawingPlane.follow(
                frame.camera, size: size, tile: tileLength, fingers: { [weak editor] in editor?.canvasFingers ?? 0 }, isBusy: { [weak self] in self?.isDrawing ?? false })
            canvasSize = size
            frame.plane = plane
            frame.planeOpacity = drawingPlane.opacity
            frame.fadingPlane = drawingPlane.leaving
            frame.fadingPlaneOpacity = drawingPlane.leavingOpacity
        }
        frame.tileLength = tileLength
        frame.snapStep = snapStep
        frame.overlay.showsGrid = settings.showsGrid
        frame.edgeOpacity = settings.showsEdges ? 0.14 : 0

        if tool == .select, let layer = editor.activeLayer, layer.isVisible {
            if elementKind != .face { frame.edgeOpacity = 0.4 }
            addSelection(of: layer.mesh, to: &frame)
        }
        drawPreview(into: &frame)
        drawSolidHandles(into: &frame, size: size)
        if case .marquee(let from, let to, _, _) = stroke { drawMarquee(from, to, size: size, into: &frame) }
        drawGizmo(into: &frame, size: size)
    }

    // MARK: Selection

    private func addSelection(of mesh: Mesh, to frame: inout SceneFrame) {
        let isDark = frame.colors.label.x > 0.5
        if let known = cache.selectionOverlay, known.version == selectionVersion, known.revision == mesh.revision, known.dark == isDark {
            return frame.overlay.add(known.overlay)
        }
        var overlay = SceneOverlay()
        drawSelection(mesh, frame.colors, into: &overlay)
        cache.selectionOverlay = (selectionVersion, mesh.revision, isDark, overlay)
        frame.overlay.add(overlay)
    }

    private func drawSelection(_ mesh: Mesh, _ colors: CanvasColors, into overlay: inout SceneOverlay) {
        let color = colors.selection
        var sides: [Edge: Int] = [:]
        for face in selection.faces where face < mesh.faces.count {
            overlay.fill(mesh.positions(of: face), color.opacity(0.22))
            for edge in mesh.faces[face].edges { sides[edge, default: 0] += 1 }
        }
        // The outline of the whole selection is strong, and the lines between its tiles are only hinted at.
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
        guard elementKind == .point else { return }
        for index in mesh.vertices.indices {
            let isSelected = selection.points.contains(index)
            overlay.point(
                mesh.position(index), isSelected ? color : .white, size: isSelected ? 14 : 10,
                border: isSelected ? .white : colors.label.opacity(0.55), borderWidth: isSelected ? 2 : 1.5, onTop: isSelected)
        }
    }

    // MARK: Handles

    private func drawGizmo(into frame: inout SceneFrame, size: CGSize) {
        var active: TransformGizmo.Handle?, shown = gizmo
        switch stroke {
        case .gizmo(let handle, let start, _, _, _, _):
            active = handle
            // The middle of a selection wanders while it turns, but what it turns around does not.
            if case .turn = handle { shown = start }
        case .pull(let index, var start, _, _):
            active = .pull(index)
            start.center += currentMove.translation
            shown = start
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
                from: tip - handle.direction * 30 * unit, to: tip, unit: unit, camera: frame.camera, color, width: 6, head: 24, halo: frame.colors.halo)
        }
    }

    // MARK: Previews

    private func drawPreview(into frame: inout SceneFrame) {
        let accent = frame.colors.accent
        switch preview {
        case .tiles(let mesh):
            frame.overlay.preview = mesh
            for edge in mesh.uniqueEdges { frame.overlay.line(mesh.position(edge.a), mesh.position(edge.b), accent.opacity(0.7), width: 1.5) }
        case .face(let layer, let face):
            guard let index = editor.project.layerIndex(layer), face < editor.project.layers[index].mesh.faces.count else { return }
            var color = accent
            if case .clear = tool { color = frame.colors.red }
            frame.overlay.outline(editor.project.layers[index].mesh.positions(of: face), color, width: 3)
        case .cut(let layer, let cut):
            guard let mesh = editor.project.layerIndex(layer).map({ editor.project.layers[$0].mesh }) else { return }
            let line = cut.path.map { (cut.position(on: $0.0, in: mesh), cut.position(on: $0.1, in: mesh)) }
            for (a, b) in line { frame.overlay.line(a, b, frame.colors.halo, width: 6) }
            for (a, b) in line {
                frame.overlay.line(a, b, frame.colors.selection, width: 3)
                frame.overlay.line(a, b, frame.colors.selection.opacity(0.3), width: 1.5, onTop: true)
            }
        case nil: break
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

private nonisolated extension SceneOverlay {
    mutating func add(_ other: SceneOverlay) {
        solids += other.solids
        lines += other.lines
        points += other.points
        topSolids += other.topSolids
        topLines += other.topLines
        topPoints += other.topPoints
    }
}
