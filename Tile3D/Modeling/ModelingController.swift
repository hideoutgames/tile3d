import Observation
import SwiftUI
import simd

enum ModelTool: String, CaseIterable, Identifiable {
    case select, tile, block, paint, erase

    var id: Self { self }

    var title: LocalizedStringResource {
        switch self {
        case .select: "Select"
        case .tile: "Tile"
        case .block: "Block"
        case .paint: "Paint"
        case .erase: "Erase"
        }
    }

    var symbol: String {
        switch self {
        case .select: "cursorarrow"
        case .tile: "square.on.square.dashed"
        case .block: "cube"
        case .paint: "paintbrush"
        case .erase: "eraser"
        }
    }

    var usesBrush: Bool { self == .tile || self == .block || self == .paint }
}

enum ElementKind: String, CaseIterable, Identifiable {
    case face, edge, point

    var id: Self { self }

    var title: LocalizedStringResource {
        switch self {
        case .face: "Tiles"
        case .edge: "Edges"
        case .point: "Points"
        }
    }

    var symbol: String {
        switch self {
        case .face: "square.fill"
        case .edge: "line.diagonal"
        case .point: "circle.fill"
        }
    }
}

struct ModelSelection: Equatable {
    var faces: Set<Int> = []
    var edges: Set<Edge> = []
    var points: Set<Int> = []

    var isEmpty: Bool { faces.isEmpty && edges.isEmpty && points.isEmpty }
}

/// Modeling tools: drawing tiles and blocks, and editing the shape they make.
@Observable
final class ModelingController: CanvasController {
    private unowned let editor: Editor
    private var settings: CanvasSettings { .shared }

    var tool = ModelTool.tile {
        didSet {
            guard tool != oldValue else { return }
            preview = nil
            if tool != .select { clearSelection() }
        }
    }
    var brush = TileBrush()
    var elementKind = ElementKind.face {
        didSet { if elementKind != oldValue { convertSelection(from: oldValue) } }
    }
    var gizmoMode = Gizmo.Mode.move
    var isMirrored = false
    private(set) var selection = ModelSelection()
    private(set) var plane = WorkPlane()
    /// How far the current drag has moved things, shown next to the finger.
    private(set) var dragLabel: String?

    private struct Hit {
        var layer: UUID
        var face: Int
        var distance: Float
        var point: SIMD3<Float>
    }

    private enum Stroke {
        case none
        case draw(origin: SIMD2<Float>, plane: WorkPlane, camera: OrbitCamera, done: Set<SIMD2<Int>>)
        case blocks(plane: WorkPlane, done: Set<SIMD3<Int>>)
        case touch
        case marquee(from: CGPoint, to: CGPoint, kept: ModelSelection)
        case gizmo(Gizmo.Handle, Gizmo, start: Ray, positions: [Int: SIMD3<Float>])
        case plane(start: SIMD3<Float>, ray: Ray)
    }

    private var stroke = Stroke.none
    private var preview: Preview?
    @ObservationIgnored private var lastTap: (face: Int, layer: UUID, time: Date)?

    private enum Preview {
        case tile(CanvasTouch)
        case block(CanvasTouch)
        case face(CanvasTouch)
    }

    init(editor: Editor) { self.editor = editor }

    // MARK: Settings

    private var tileLength: Float { editor.activeSheet.map(editor.project.tileLength) ?? 1 }
    /// Snapping distance in space, or 0 when snapping is off.
    var snapStep: Float { Float(settings.snapPixels) / Float(editor.project.pixelsPerUnit) }

    func setPlane(_ orientation: WorkPlane.Orientation) {
        if plane.orientation == .surface, orientation != .surface { plane.origin = plane.origin.snapped(to: tileLength) }
        plane.orientation = orientation
        plane.update(for: editor.camera)
    }

    /// Turns an automatic plane toward the camera. Only a real change counts, so that nothing redraws for no reason.
    private func updatePlane(for camera: OrbitCamera) {
        var next = plane
        next.update(for: camera)
        if next != plane { plane = next }
    }

    func resetPlane() {
        plane.origin = .zero
        setPlane(.automatic)
    }

    // MARK: Selection

    func clearSelection() { selection = ModelSelection() }

    func finish() {
        cancelStroke()
        preview = nil
    }

    func validate() {
        guard let mesh = editor.activeLayer?.mesh else { return clearSelection() }
        selection.faces = selection.faces.filter { $0 < mesh.faces.count }
        selection.points = selection.points.filter { $0 < mesh.vertices.count }
        if !selection.edges.isEmpty {
            let all = Set(mesh.uniqueEdges)
            selection.edges.formIntersection(all)
        }
    }

    func selectAll() {
        guard let mesh = editor.activeLayer?.mesh else { return }
        tool = .select
        switch elementKind {
        case .face: selection.faces = Set(mesh.faces.indices)
        case .edge: selection.edges = Set(mesh.uniqueEdges)
        case .point: selection.points = Set(mesh.vertices.indices)
        }
    }

    /// Selects tiles of the active layer, whatever tool was active before.
    func select(faces: Set<Int>) {
        tool = .select
        elementKind = .face
        selection = ModelSelection(faces: faces)
    }

    private func convertSelection(from old: ElementKind) {
        guard let mesh = editor.activeLayer?.mesh, !selection.isEmpty else { return }
        let points = selectedVertices(in: mesh)
        selection = ModelSelection()
        switch elementKind {
        case .point: selection.points = points
        case .edge: selection.edges = Set(mesh.uniqueEdges.filter { points.contains($0.a) && points.contains($0.b) })
        case .face: selection.faces = Set(mesh.faces.indices.filter { mesh.faces[$0].indices.allSatisfy(points.contains) })
        }
    }

    private func selectedVertices(in mesh: Mesh) -> Set<Int> {
        var result = selection.points.union(mesh.vertices(of: selection.faces))
        for edge in selection.edges { result.formUnion([edge.a, edge.b]) }
        return result.filter { $0 < mesh.vertices.count }
    }

    var selectionBounds: (min: SIMD3<Float>, max: SIMD3<Float>)? {
        guard !selection.isEmpty, let mesh = editor.activeLayer?.mesh else { return nil }
        let points = selectedVertices(in: mesh).map { mesh.position($0) }
        guard let first = points.first else { return nil }
        return (points.reduce(first, simd_min), points.reduce(first, simd_max))
    }

    private var gizmo: Gizmo? {
        guard tool == .select, let bounds = selectionBounds else { return nil }
        return Gizmo(mode: gizmoMode, center: (bounds.min + bounds.max) / 2)
    }

    // MARK: Actions

    func deleteSelection() {
        let selection = selection
        editor.changeMesh { mesh in
            if !selection.faces.isEmpty { mesh.removeFaces(selection.faces) }
            if !selection.points.isEmpty { mesh.removeVertices(selection.points) }
            if !selection.edges.isEmpty {
                mesh.removeFaces(Set(mesh.faces.indices.filter { !selection.edges.isDisjoint(with: mesh.faces[$0].edges) }))
            }
        }
        clearSelection()
    }

    var canExtrude: Bool { !selection.faces.isEmpty || !selection.edges.isEmpty }

    /// Pulls the selection out by one tile.
    func extrude() {
        let selected = selection, length = tileLength
        if !selected.faces.isEmpty {
            editor.changeMesh { mesh in
                let direction = selected.faces.reduce(SIMD3<Float>.zero) { $0 + mesh.normal(of: $1) }.normalizedOrZero
                mesh.extrude(selected.faces, by: (direction == .zero ? .up : direction) * length)
            }
        } else if !selected.edges.isEmpty {
            var result = selected.edges
            editor.changeMesh { result = $0.extrude(selected.edges, by: nil) }
            selection.edges = result
        }
        gizmoMode = .move
    }

    func duplicateSelection() {
        guard let mesh = editor.activeLayer?.mesh, !selection.faces.isEmpty else { return }
        let copy = mesh.extracting(selection.faces)
        editor.changeMesh { $0.append(copy) }
        selection.faces = Set(mesh.faces.count..<mesh.faces.count + copy.faces.count)
        gizmoMode = .move
    }

    func flipSelection() {
        let faces = selection.faces
        editor.changeMesh { $0.flip(faces) }
    }

    func turnSelectionTexture() {
        let faces = selection.faces
        editor.changeMesh { $0.turnTexture(of: faces) }
    }

    /// Mirrors the selected tiles across an axis through their middle.
    func mirrorSelection(axis: Int) {
        guard let bounds = selectionBounds else { return }
        let middle = (bounds.min + bounds.max) / 2
        let selected = selection
        editor.changeMesh { mesh in
            mesh.updateVertices(selectedVertices(in: mesh)) { _, vertex in
                vertex.position[axis] = 2 * middle[axis] - vertex.position[axis]
            }
            mesh.flip(selected.faces)
        }
        weldSelection()
    }

    /// Joins the selected points in their middle.
    func mergeSelection() {
        guard let bounds = selectionBounds, let mesh = editor.activeLayer?.mesh else { return }
        let points = selectedVertices(in: mesh)
        let middle = ((bounds.min + bounds.max) / 2).snapped(to: snapStep)
        editor.beginChange()
        editor.changeMesh { $0.updateVertices(points) { _, vertex in vertex.position = middle } }
        weldSelection()
        editor.endChange()
        clearSelection()
    }

    /// Moves every selected point to the nearest grid step.
    func snapSelection() {
        let step = snapStep > 0 ? snapStep : 1 / Float(editor.project.pixelsPerUnit)
        editor.beginChange()
        editor.changeMesh { mesh in
            mesh.updateVertices(selectedVertices(in: mesh)) { _, vertex in vertex.position = vertex.position.snapped(to: step) }
        }
        weldSelection()
        editor.endChange()
    }

    func moveSelectionToNewLayer() {
        guard let mesh = editor.activeLayer?.mesh, !selection.faces.isEmpty, let index = editor.project.layerIndex(editor.activeLayer?.id) else { return }
        let faces = selection.faces
        var layer = ModelLayer(name: String(localized: "Layer \(editor.project.layers.count + 1)"))
        layer.mesh = mesh.extracting(faces)
        editor.change { project in
            project.layers[index].mesh.removeFaces(faces)
            project.layers.insert(layer, at: index + 1)
        }
        editor.activeLayerID = layer.id
        selection = ModelSelection(faces: Set(layer.mesh.faces.indices))
    }

    /// The selected tiles as a mesh of their own, or everything visible.
    var selectedMesh: Mesh? {
        guard !selection.faces.isEmpty else { return nil }
        return editor.activeLayer?.mesh.extracting(selection.faces)
    }

    private func weldSelection() {
        let old = selection
        var map: (vertices: [Int], faces: [Int?]) = ([], [])
        editor.changeMesh { map = $0.weld() }
        guard !map.vertices.isEmpty else { return }
        selection.faces = Set(old.faces.compactMap { map.faces[$0] })
        selection.points = Set(old.points.map { map.vertices[$0] }.filter { $0 >= 0 })
        selection.edges = Set(old.edges.compactMap { edge in
            let a = map.vertices[edge.a], b = map.vertices[edge.b]
            return a >= 0 && b >= 0 && a != b ? Edge(a, b) : nil
        })
    }

    // MARK: Picking

    private func hit(_ touch: CanvasTouch) -> Hit? {
        let ray = touch.ray
        var best: Hit?
        for layer in editor.project.layers where layer.isEditable {
            if let hit = layer.mesh.hit(ray), hit.distance < best?.distance ?? .infinity {
                best = Hit(layer: layer.id, face: hit.face, distance: hit.distance, point: ray.point(at: hit.distance))
            }
        }
        return best
    }

    private func nearestPoint(_ touch: CanvasTouch) -> Int? {
        guard let mesh = editor.activeLayer?.mesh else { return nil }
        let blocked = hit(touch)?.distance ?? .infinity
        var best: (index: Int, score: CGFloat)?
        for (index, vertex) in mesh.vertices.enumerated() {
            guard let place = touch.camera.project(vertex.position, in: touch.size) else { continue }
            let gap = hypot(place.x - touch.location.x, place.y - touch.location.y)
            guard gap < 28 else { continue }
            let depth = dot(vertex.position - touch.ray.origin, touch.ray.direction)
            let score = gap + (depth > blocked + tileLength * 0.3 ? 100 : 0)
            if score < best?.score ?? 60 { best = (index, score) }
        }
        return best?.index
    }

    private func nearestEdge(_ touch: CanvasTouch) -> Edge? {
        guard let mesh = editor.activeLayer?.mesh else { return nil }
        let blocked = hit(touch)?.distance ?? .infinity
        var best: (edge: Edge, score: CGFloat)?
        for edge in mesh.uniqueEdges {
            guard let a = touch.camera.project(mesh.position(edge.a), in: touch.size),
                  let b = touch.camera.project(mesh.position(edge.b), in: touch.size) else { continue }
            let along = CGPoint(x: b.x - a.x, y: b.y - a.y)
            let length = max(along.x * along.x + along.y * along.y, 0.001)
            let t = min(max(((touch.location.x - a.x) * along.x + (touch.location.y - a.y) * along.y) / length, 0), 1)
            let gap = hypot(a.x + along.x * t - touch.location.x, a.y + along.y * t - touch.location.y)
            guard gap < 24 else { continue }
            let place = simd_mix(mesh.position(edge.a), mesh.position(edge.b), SIMD3(repeating: Float(t)))
            let depth = dot(place - touch.ray.origin, touch.ray.direction)
            let score = gap + (depth > blocked + tileLength * 0.3 ? 100 : 0)
            if score < best?.score ?? 60 { best = (edge, score) }
        }
        return best?.edge
    }

    // MARK: Touches

    func tap(_ touch: CanvasTouch) {
        preview = nil
        switch tool {
        case .select: select(touch)
        case .tile, .block, .paint, .erase:
            beginStroke(touch)
            endStroke()
        }
    }

    private func select(_ touch: CanvasTouch) {
        switch elementKind {
        case .face:
            guard let hit = hit(touch) else { return clearSelection() }
            if hit.layer != editor.activeLayer?.id {
                clearSelection()
                editor.activeLayerID = hit.layer
            }
            // A second tap in quick succession takes everything that is connected.
            if let lastTap, lastTap.face == hit.face, lastTap.layer == hit.layer, Date.now.timeIntervalSince(lastTap.time) < 0.35,
               let mesh = editor.activeLayer?.mesh {
                selection.faces.formUnion(mesh.connected(to: hit.face))
                self.lastTap = nil
                return
            }
            lastTap = (hit.face, hit.layer, .now)
            selection.faces.formSymmetricDifference([hit.face])
        case .edge:
            guard let edge = nearestEdge(touch) else { return clearSelection() }
            selection.edges.formSymmetricDifference([edge])
        case .point:
            guard let point = nearestPoint(touch) else { return clearSelection() }
            selection.points.formSymmetricDifference([point])
        }
    }

    func canGrab(_ touch: CanvasTouch) -> Bool {
        if let gizmo { return gizmo.handle(at: touch.location, camera: touch.camera, size: touch.size) != nil }
        return isOnPlaneHandle(touch)
    }

    func beginStroke(_ touch: CanvasTouch) {
        preview = nil
        updatePlane(for: touch.camera)
        if isOnPlaneHandle(touch) {
            stroke = .plane(start: plane.origin, ray: touch.ray)
            return
        }
        switch tool {
        case .select:
            if let gizmo, let handle = gizmo.handle(at: touch.location, camera: touch.camera, size: touch.size), let mesh = editor.activeLayer?.mesh {
                let positions = Dictionary(uniqueKeysWithValues: selectedVertices(in: mesh).map { ($0, mesh.position($0)) })
                editor.beginChange()
                stroke = .gizmo(handle, gizmo, start: touch.ray, positions: positions)
            } else {
                stroke = .marquee(from: touch.location, to: touch.location, kept: selection)
            }
        case .tile:
            guard let point = plane.hit(touch.ray) else { return }
            editor.beginChange()
            stroke = .draw(origin: placement(of: point, touch), plane: plane, camera: touch.camera, done: [])
            drawTiles(touch)
        case .block:
            editor.beginChange()
            stroke = .blocks(plane: plane, done: [])
            drawBlock(touch, isFirst: true)
        case .paint, .erase:
            editor.beginChange()
            stroke = .touch
            applyToFace(touch)
        }
    }

    func moveStroke(_ touch: CanvasTouch) {
        switch stroke {
        case .none: break
        case .draw: drawTiles(touch)
        case .blocks: drawBlock(touch, isFirst: false)
        case .touch: applyToFace(touch)
        case .marquee(let from, _, let kept):
            stroke = .marquee(from: from, to: touch.location, kept: kept)
            selectInMarquee(from: from, to: touch.location, kept: kept, touch)
        case .gizmo(let handle, let gizmo, let start, let positions):
            let change = gizmo.change(handle, from: start, to: touch.ray, camera: touch.camera, step: snapStep)
            let snapsPoints = gizmo.mode == .scale || positions.count == 1 ? snapStep : 0
            editor.changeMesh { mesh in
                mesh.updateVertices(positions.keys) { index, vertex in
                    vertex.position = change.apply(to: positions[index]!, around: gizmo.center, axes: gizmo.axes).snapped(to: snapsPoints)
                }
            }
            dragLabel = label(for: change, mode: gizmo.mode)
        case .plane(let start, let ray):
            guard let a = ray.parameter(alongAxis: plane.normal, through: start),
                  let b = touch.ray.parameter(alongAxis: plane.normal, through: start) else { return }
            let step = settings.placesOnCells ? tileLength : snapStep
            let distance = step > 0 ? ((b - a) / step).rounded() * step : b - a
            plane.origin = start + plane.normal * distance
            dragLabel = pixels(distance)
        }
    }

    func endStroke() {
        switch stroke {
        case .none, .marquee, .plane: break
        case .gizmo:
            weldSelection()
            editor.endChange()
        case .draw, .blocks, .touch: editor.endChange()
        }
        stroke = .none
        dragLabel = nil
    }

    func cancelStroke() {
        switch stroke {
        case .marquee(_, _, let kept): selection = kept
        case .plane(let start, _): plane.origin = start
        default: editor.cancelChange()
        }
        stroke = .none
        dragLabel = nil
    }

    func hover(_ touch: CanvasTouch?) {
        guard let touch, case .none = stroke else { return preview = nil }
        switch tool {
        case .tile: preview = .tile(touch)
        case .block: preview = .block(touch)
        case .paint, .erase: preview = .face(touch)
        case .select: preview = nil
        }
    }

    private func label(for change: Gizmo.Change, mode: Gizmo.Mode) -> String {
        switch mode {
        case .move:
            let parts = (0..<3).filter { abs(change.translation[$0]) > 1e-5 }
            guard !parts.isEmpty else { return pixels(0) }
            return parts.map { "\(["X", "Y", "Z"][$0]) \(pixels(change.translation[$0]))" }.joined(separator: "  ")
        case .rotate:
            return Measurement(value: Double(change.angle * 180 / .pi), unit: UnitAngle.degrees)
                .formatted(.measurement(width: .narrow, numberFormatStyle: .number.precision(.fractionLength(0))))
        case .scale:
            let value = (0..<3).map { change.scale[$0] }.max { abs($0 - 1) < abs($1 - 1) } ?? 1
            return Double(value).formatted(.percent.precision(.fractionLength(0)))
        }
    }

    private func pixels(_ distance: Float) -> String {
        let value = Double(distance) * Double(editor.project.pixelsPerUnit)
        return "\(value.formatted(.number.precision(.fractionLength(0...1)))) px"
    }

    // MARK: Drawing

    /// Bottom left of the tile under a point, on whole cells or on snapping steps.
    private func placement(of point: SIMD3<Float>, _ touch: CanvasTouch) -> SIMD2<Float> {
        let local = plane.local(point, facing: touch.camera), length = tileLength
        if settings.placesOnCells { return ((local + 1e-4) / length).rounded(.down) * length }
        let corner = local - length / 2
        return snapStep > 0 ? (corner / snapStep).rounded(.toNearestOrAwayFromZero) * snapStep : corner
    }

    private func stampCells(around cell: SIMD2<Int>) -> [SIMD2<Int>] {
        let start = cell &- SIMD2((brush.columns - 1) / 2, (brush.rows - 1) / 2)
        return (0..<brush.rows).flatMap { row in (0..<brush.columns).map { start &+ SIMD2($0, row) } }
    }

    private func drawTiles(_ touch: CanvasTouch) {
        guard case .draw(let origin, let plane, let camera, var done) = stroke, let sheet = editor.activeSheet,
              let point = plane.hit(touch.ray) else { return }
        let length = tileLength
        let offset = ((plane.local(point, facing: camera) - origin) / length + 1e-4).rounded(.down)
        guard abs(offset.x) < 512, abs(offset.y) < 512 else { return }
        let cell = SIMD2(Int(offset.x), Int(offset.y))
        let phase = SIMD2((brush.columns - 1) / 2, (brush.rows - 1) / 2)
        let cells = stampCells(around: cell).filter { done.insert($0).inserted }
        guard !cells.isEmpty else { return }
        stroke = .draw(origin: origin, plane: plane, camera: camera, done: done)
        editor.changeMesh { mesh in
            for cell in cells {
                let local = origin + SIMD2(Float(cell.x), Float(cell.y)) * length
                let corners = plane.corners(at: local, size: SIMD2(repeating: length), facing: camera)
                place(corners, uv: brush.corners(cell: cell &+ phase, tileSize: sheet.tileSize), sheet: sheet.id, in: &mesh)
            }
        }
        if plane.orientation != .surface { rememberPlace(point) }
    }

    /// Adds a face, and its reflection when mirroring is on.
    private func place(_ corners: [SIMD3<Float>], uv: [SIMD2<Float>], sheet: UUID, in mesh: inout Mesh) {
        mesh.setFace(corners, uv: uv, sheet: sheet)
        if isMirrored { mesh.setFace(corners.reversed().map(mirrored), uv: uv.reversed(), sheet: sheet) }
    }

    private func mirrored(_ point: SIMD3<Float>) -> SIMD3<Float> { SIMD3(-point.x, point.y, point.z) }

    /// Lets a new automatic plane continue from the last tile when the camera turns.
    private func rememberPlace(_ point: SIMD3<Float>) {
        let normal = simd_abs(plane.normal)
        let snapped = (point / tileLength).rounded(.down) * tileLength
        plane.origin = plane.origin * normal + snapped * (1 - normal)
    }

    private func blockCell(_ touch: CanvasTouch, plane: WorkPlane) -> SIMD3<Float>? {
        let length = tileLength
        func cell(_ point: SIMD3<Float>, _ outward: SIMD3<Float>) -> SIMD3<Float> {
            ((point + outward * length * 0.5) / length).rounded(.down) * length
        }
        if let hit = hit(touch), let mesh = editor.project.layerIndex(hit.layer).map({ editor.project.layers[$0].mesh }) {
            var normal = mesh.normal(of: hit.face)
            if dot(normal, touch.ray.direction) > 0 { normal = -normal }
            return cell(hit.point, normal)
        }
        guard let point = plane.hit(touch.ray) else { return nil }
        let viewer = touch.camera.directionToViewer(from: point)
        return cell(point, plane.normal * (dot(plane.normal, viewer) >= 0 ? 1 : -1))
    }

    private func drawBlock(_ touch: CanvasTouch, isFirst: Bool) {
        guard case .blocks(let plane, var done) = stroke, let sheet = editor.activeSheet else { return }
        // After the first block, a drag continues on the layer of cells that the block started.
        let cell: SIMD3<Float>?
        if isFirst {
            cell = blockCell(touch, plane: plane)
        } else {
            cell = plane.hit(touch.ray).map { point in
                let along = SIMD3<Float>(1, 1, 1) - simd_abs(plane.normal)
                return (point / tileLength + 1e-4).rounded(.down) * tileLength * along + plane.origin * simd_abs(plane.normal)
            }
        }
        guard let cell else { return }
        let key = SIMD3<Int>((cell / tileLength).rounded(.toNearestOrAwayFromZero))
        guard simd_abs(cell).max() < 512, done.insert(key).inserted else { return }
        var next = plane
        if isFirst {
            // Continue on the plane that faces the camera, at the depth of the first block.
            next.orientation = plane.orientation == .surface ? .automatic : plane.orientation
            next.update(for: touch.camera)
            next.origin = cell
        }
        stroke = .blocks(plane: next, done: done)
        editor.changeMesh { mesh in
            add(cell, sheet: sheet, in: &mesh)
            if isMirrored {
                let other = SIMD3(-cell.x - tileLength, cell.y, cell.z)
                if other != cell { add(other, sheet: sheet, in: &mesh) }
            }
        }
    }

    private func add(_ cell: SIMD3<Float>, sheet: Sheet, in mesh: inout Mesh) {
        mesh.addBlock(at: cell, size: tileLength, uv: { brush.corners(for: $0, tileSize: sheet.tileSize) }, sheet: sheet.id)
    }

    private func applyToFace(_ touch: CanvasTouch) {
        guard let hit = hit(touch), let index = editor.project.layerIndex(hit.layer) else { return }
        editor.activeLayerID = hit.layer
        let mesh = editor.project.layers[index].mesh
        var faces = [hit.face]
        if isMirrored {
            let corners = mesh.positions(of: hit.face).compactMap { mesh.vertex(at: mirrored($0)) }
            if let other = mesh.face(using: Set(corners)), other != hit.face { faces.append(other) }
        }
        if tool == .erase {
            editor.change { $0.layers[index].mesh.removeFaces(Set(faces)) }
        } else if let sheet = editor.activeSheet {
            let length = tileLength, brush = brush
            editor.change { project in
                for face in faces {
                    let axes = Mesh.surfaceAxes(normal: mesh.normal(of: face))
                    let center = mesh.center(of: face)
                    let cell = SIMD2(Int(floor(dot(center, axes.right) / length)), Int(floor(dot(center, axes.up) / length)))
                    project.layers[index].mesh.setTexture(of: face, sheet: sheet.id) { brush.pixel(cell: cell, at: $0, tileSize: sheet.tileSize) }
                }
            }
        }
    }

    private func selectInMarquee(from: CGPoint, to: CGPoint, kept: ModelSelection, _ touch: CanvasTouch) {
        guard let mesh = editor.activeLayer?.mesh, editor.activeLayer?.isEditable == true else { return }
        let area = CGRect(x: min(from.x, to.x), y: min(from.y, to.y), width: abs(from.x - to.x), height: abs(from.y - to.y))
        func isInside(_ point: SIMD3<Float>) -> Bool { touch.camera.project(point, in: touch.size).map(area.contains) ?? false }
        var next = kept
        switch elementKind {
        case .face: next.faces.formUnion(mesh.faces.indices.filter { isInside(mesh.center(of: $0)) })
        case .point: next.points.formUnion(mesh.vertices.indices.filter { isInside(mesh.position($0)) })
        case .edge:
            next.edges.formUnion(mesh.uniqueEdges.filter { isInside((mesh.position($0.a) + mesh.position($0.b)) / 2) })
        }
        selection = next
    }

    // MARK: Work plane handle

    /// Shown in front of the plane so that it can be pushed along its normal.
    private func planeHandle(_ camera: OrbitCamera) -> SIMD3<Float>? {
        guard tool == .tile, settings.showsGrid else { return nil }
        let viewer = camera.directionToViewer(from: plane.origin)
        guard abs(dot(viewer, plane.normal)) < 0.985 else { return nil }
        return plane.origin
    }

    private func isOnPlaneHandle(_ touch: CanvasTouch) -> Bool {
        guard let handle = planeHandle(touch.camera) else { return false }
        let unit = touch.camera.unitsPerPoint(at: handle, in: touch.size)
        return [Float(14), 34, 54].contains { step in
            guard let place = touch.camera.project(handle + plane.normal * step * unit, in: touch.size) else { return false }
            return hypot(place.x - touch.location.x, place.y - touch.location.y) < 20
        }
    }

    // MARK: Menu

    func menu(_ touch: CanvasTouch) -> UIMenu? {
        guard let hit = hit(touch), let index = editor.project.layerIndex(hit.layer) else {
            guard plane.origin != .zero || plane.orientation == .surface else { return nil }
            return UIMenu(children: [
                UIAction(title: String(localized: "Reset Grid")) { [weak self] _ in self?.resetPlane() }
            ])
        }
        let mesh = editor.project.layers[index].mesh
        return UIMenu(children: [
            UIAction(title: String(localized: "Pick Tile")) { [weak self] _ in self?.pickTile(mesh.faces[hit.face]) },
            UIAction(title: String(localized: "Draw Here")) { [weak self] _ in self?.alignPlane(to: hit.face, in: mesh) },
            UIAction(title: String(localized: "Select Connected")) { [weak self] _ in
                guard let self else { return }
                tool = .select
                elementKind = .face
                editor.activeLayerID = hit.layer
                selection = ModelSelection(faces: mesh.connected(to: hit.face))
            }
        ])
    }

    private func pickTile(_ face: Face) {
        guard let sheet = editor.project.sheet(face.sheet) else { return }
        editor.activeSheetID = sheet.id
        let bounds = face.uvBounds, size = Float(sheet.tileSize)
        let left = Int((bounds.min.x / size + 0.01).rounded(.down)), top = Int((bounds.min.y / size + 0.01).rounded(.down))
        brush = TileBrush(area: PixelRect(
            x: min(max(left, 0), sheet.columns - 1), y: min(max(top, 0), sheet.rows - 1),
            width: max(1, Int(((bounds.max.x - bounds.min.x) / size).rounded())),
            height: max(1, Int(((bounds.max.y - bounds.min.y) / size).rounded()))))
        if !tool.usesBrush { tool = .paint }
    }

    private func alignPlane(to face: Int, in mesh: Mesh) {
        let normal = mesh.normal(of: face), corner = mesh.position(mesh.faces[face][0])
        let size = simd_abs(normal)
        tool = .tile
        if size.max() > 0.999 {
            plane.origin = corner
            setPlane(size.y > 0.9 ? .floor : size.z > 0.9 ? .front : .side)
        } else {
            let axes = Mesh.surfaceAxes(normal: normal)
            let points = mesh.positions(of: face)
            let left = points.map { dot($0 - corner, axes.right) }.min()!, low = points.map { dot($0 - corner, axes.up) }.min()!
            plane.align(origin: corner + axes.right * left + axes.up * low, right: axes.right, up: axes.up)
        }
    }

    // MARK: Drawing helpers

    func decorate(_ frame: inout SceneFrame, size: CGSize) {
        if case .none = stroke { updatePlane(for: frame.camera) }
        frame.plane = plane
        frame.tileLength = tileLength
        frame.snapStep = snapStep
        frame.overlay.showsGrid = settings.showsGrid
        frame.edgeOpacity = settings.showsEdges ? 0.14 : 0
        let accent = frame.colors.accent

        if let handle = planeHandle(frame.camera) {
            let unit = frame.camera.unitsPerPoint(at: handle, in: size)
            let axis = simd_abs(plane.normal)
            let color = axis.max() > 0.99 ? frame.colors.axis(axis.x > 0.9 ? 0 : axis.y > 0.9 ? 1 : 2) : accent
            let tip = handle + plane.normal * 44 * unit
            frame.overlay.line(handle, tip, color, width: 4, onTop: true)
            frame.overlay.point(tip, color, size: 20, onTop: true)
        }

        if let mesh = editor.activeLayer?.mesh, editor.activeLayer?.isVisible == true, tool == .select {
            drawSelection(mesh, into: &frame)
        }
        drawPreview(into: &frame)

        if case .marquee(let from, let to, _) = stroke { drawMarquee(from, to, size: size, into: &frame) }
        if let gizmo {
            var active: Gizmo.Handle?
            if case .gizmo(let handle, _, _, _) = stroke { active = handle }
            gizmo.draw(into: &frame.overlay, camera: frame.camera, size: size, colors: frame.colors, active: active)
        }
    }

    private func drawSelection(_ mesh: Mesh, into frame: inout SceneFrame) {
        let accent = frame.colors.selection
        if elementKind != .face { frame.edgeOpacity = 0.4 }
        for face in selection.faces where face < mesh.faces.count {
            let points = mesh.positions(of: face)
            frame.overlay.fill(points, accent.opacity(0.14))
            frame.overlay.outline(points, accent, width: 2)
            frame.overlay.outline(points, accent.opacity(0.25), width: 1.5, onTop: true)
        }
        for edge in selection.edges {
            frame.overlay.line(mesh.position(edge.a), mesh.position(edge.b), accent, width: 4, onTop: true)
        }
        if elementKind == .point {
            for index in mesh.vertices.indices {
                let isSelected = selection.points.contains(index)
                frame.overlay.point(
                    mesh.position(index), isSelected ? accent : .white, size: isSelected ? 13 : 9,
                    border: isSelected ? .white : frame.colors.label.opacity(0.5), borderWidth: isSelected ? 2 : 1, onTop: isSelected)
            }
        }
    }

    private func drawPreview(into frame: inout SceneFrame) {
        guard let preview, let sheet = editor.activeSheet else { return }
        var mesh = Mesh()
        switch preview {
        case .tile(let touch):
            guard let point = plane.hit(touch.ray) else { return }
            let origin = placement(of: point, touch), length = tileLength
            let phase = SIMD2((brush.columns - 1) / 2, (brush.rows - 1) / 2)
            for cell in stampCells(around: .zero) {
                let corners = plane.corners(
                    at: origin + SIMD2(Float(cell.x), Float(cell.y)) * length, size: SIMD2(repeating: length), facing: touch.camera)
                place(corners, uv: brush.corners(cell: cell &+ phase, tileSize: sheet.tileSize), sheet: sheet.id, in: &mesh)
            }
        case .block(let touch):
            guard let cell = blockCell(touch, plane: plane) else { return }
            add(cell, sheet: sheet, in: &mesh)
        case .face(let touch):
            guard let hit = hit(touch), let index = editor.project.layerIndex(hit.layer) else { return }
            let points = editor.project.layers[index].mesh.positions(of: hit.face)
            frame.overlay.outline(points, tool == .erase ? frame.colors.red : frame.colors.accent, width: 3)
            return
        }
        frame.overlay.preview = mesh
        for index in mesh.faces.indices { frame.overlay.outline(mesh.positions(of: index), frame.colors.accent.opacity(0.7), width: 1.5) }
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
