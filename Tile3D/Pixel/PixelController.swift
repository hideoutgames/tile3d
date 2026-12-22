import Observation
import SwiftUI
import simd

enum PixelTool: String, CaseIterable, Identifiable {
    case pencil, eraser, fill, shape, select, picker

    var id: Self { self }

    var title: LocalizedStringResource {
        switch self {
        case .pencil: "Pencil"
        case .eraser: "Eraser"
        case .fill: "Fill"
        case .shape: "Shape"
        case .select: "Select"
        case .picker: "Pick Color"
        }
    }

    var symbol: String {
        switch self {
        case .pencil: "pencil"
        case .eraser: "eraser"
        case .fill: "drop"
        case .shape: "square.on.circle"
        case .select: "rectangle.dashed"
        case .picker: "eyedropper"
        }
    }
}

/// Drawing on tile sheets, either on the flat sheet or right on the model.
@Observable
final class PixelController: CanvasController {
    private unowned let editor: Editor

    var turnsWithTwoFingers: Bool { paintsOnModel }

    var tool = PixelTool.pencil {
        didSet { if tool != .select { selection = nil } }
    }
    var color: RGBA
    var brushSize = 1
    var shape = PixelShape.rectangle
    var isShapeFilled = false
    /// Keeps strokes inside the tile that they start on.
    var staysInTile = false
    /// Repeats every stroke on the other half of the tile.
    var isMirrored = false
    /// Shows the model instead of the flat sheet as the drawing surface.
    var paintsOnModel = false
    var showsPreview = true
    var activeLayerID: UUID?
    private(set) var selection: PixelRect?
    /// The color under the finger while picking.
    private(set) var pickedPoint: PixelPoint?

    private struct Stroke {
        var tool: PixelTool
        var start: PixelPoint
        var points: [PixelPoint]
        var base: PixelImage
        var area: PixelRect
        var floating: PixelImage?
        var origin: PixelRect?
    }

    private var stroke: Stroke?

    init(editor: Editor) {
        self.editor = editor
        color = editor.project.palette.first ?? .black
    }

    // MARK: Active layer

    var sheet: Sheet? { editor.activeSheet }

    var layer: PixelLayer? {
        guard let sheet else { return nil }
        return sheet.layerIndex(activeLayerID).map { sheet.layers[$0] } ?? sheet.layers.last
    }

    private var isDrawable: Bool { layer.map { $0.isVisible && !$0.isLocked } ?? false }

    func validate() {
        stroke = nil
        if let selection, let sheet, selection.intersection(sheet.bounds) != selection { self.selection = nil }
    }

    func finish() {
        cancel()
        selection = nil
    }

    private func setImage(_ image: PixelImage) {
        guard let sheetIndex = editor.project.sheetIndex(sheet?.id), let layerIndex = sheet?.layerIndex(layer?.id) else { return }
        editor.change { $0.sheets[sheetIndex].layers[layerIndex].image = image }
    }

    // MARK: Drawing

    private func tileArea(at point: PixelPoint, in sheet: Sheet) -> PixelRect {
        let size = sheet.tileSize
        return PixelRect(x: Int((Double(point.x) / Double(size)).rounded(.down)) * size, y: Int((Double(point.y) / Double(size)).rounded(.down)) * size, width: size, height: size)
    }

    func begin(at point: PixelPoint, limitedTo limit: PixelRect? = nil) {
        guard let sheet, let layer else { return }
        if tool == .picker { return pick(at: point) }
        guard isDrawable else { return }
        var area = limit ?? sheet.bounds
        if staysInTile { area = area.intersection(tileArea(at: point, in: sheet)) }
        if tool != .select, let selection { area = area.intersection(selection) }
        var next = Stroke(tool: tool, start: point, points: [point], base: layer.image, area: area)
        if tool == .select {
            if let selection, selection.contains(point.x, point.y) {
                next.floating = layer.image.cropped(to: selection)
                next.origin = selection
                next.base.clear(selection)
                editor.beginChange()
            } else {
                selection = nil
            }
            stroke = next
            return
        }
        editor.beginChange()
        stroke = next
        render()
    }

    func move(to point: PixelPoint, continuous: Bool = true) {
        if tool == .picker { return pick(at: point) }
        guard var current = stroke, let last = current.points.last, last != point else { return }
        switch current.tool {
        case .pencil, .eraser:
            current.points += continuous ? PixelImage.line(from: last, to: point).dropFirst() : [point]
        case .fill:
            current.points.append(point)
        default:
            current.points = [current.start, point]
        }
        stroke = current
        render()
    }

    func end() {
        pickedPoint = nil
        guard let current = stroke else { return }
        stroke = nil
        if current.tool == .select {
            if current.floating != nil {
                editor.endChange()
            } else if current.points.count < 2, let sheet {
                // A tap takes the whole tile.
                selection = tileArea(at: current.start, in: sheet).intersection(sheet.bounds)
                if selection?.isEmpty == true { selection = nil }
            }
            return
        }
        editor.endChange()
    }

    func cancel() {
        pickedPoint = nil
        guard let current = stroke else { return }
        stroke = nil
        if let origin = current.origin { selection = origin }
        editor.cancelChange()
    }

    private func render() {
        guard let current = stroke, let sheet else { return }
        var image = current.base
        switch current.tool {
        case .pencil, .eraser:
            let points = brushSize == 1 && !paintsOnModel ? PixelImage.withoutCorners(current.points) : current.points
            image.draw(mirrored(points, in: sheet), size: brushSize, color: current.tool == .eraser ? nil : color, over: current.base, in: current.area)
        case .fill:
            for point in mirrored([current.points.last!], in: sheet) { image.fill(from: point, with: color, in: current.area) }
        case .shape:
            let points = PixelImage.outline(of: shape, from: current.start, to: current.points.last!, filled: isShapeFilled)
            image.draw(mirrored(points, in: sheet), size: shape == .line || !isShapeFilled ? brushSize : 1, color: color, over: current.base, in: current.area)
        case .select:
            guard let end = current.points.last else { return }
            if let floating = current.floating, let origin = current.origin {
                let x = origin.x + end.x - current.start.x, y = origin.y + end.y - current.start.y
                image.stamp(floating, x: x, y: y)
                let place = PixelRect(x: x, y: y, width: origin.width, height: origin.height).intersection(sheet.bounds)
                selection = place.isEmpty ? nil : place
            } else {
                let area = PixelRect(from: current.start, to: end).intersection(sheet.bounds)
                selection = area.isEmpty ? nil : area
                return
            }
        case .picker:
            return
        }
        setImage(image)
    }

    /// Adds the reflection of every point across the middle of its tile.
    private func mirrored(_ points: [PixelPoint], in sheet: Sheet) -> [PixelPoint] {
        guard isMirrored else { return points }
        return points + points.map { point in
            let tile = tileArea(at: point, in: sheet)
            // Even brushes reach one pixel further right than left.
            return PixelPoint(x: tile.x + tile.maxX - 1 - point.x - (brushSize % 2 == 0 ? 1 : 0), y: point.y)
        }
    }

    func pick(at point: PixelPoint) {
        guard let sheet, sheet.bounds.contains(point.x, point.y) else { return }
        let found = sheet.composite[point.x, point.y]
        guard found.a > 0 else { return }
        color = found
        pickedPoint = point
    }

    // MARK: Selection

    func deleteSelection() { editSelection { image, area in image.clear(area) } }

    func flipSelection(horizontally: Bool) {
        editSelection { image, area in
            let flipped = image.cropped(to: area).flipped(horizontally: horizontally)
            image.clear(area)
            image.stamp(flipped, x: area.x, y: area.y)
        }
    }

    func turnSelection() {
        guard let selection, selection.width == selection.height else { return }
        editSelection { image, area in
            let turned = image.cropped(to: area).turned
            image.clear(area)
            image.stamp(turned, x: area.x, y: area.y)
        }
    }

    func copySelection() {
        guard let selection, let layer else { return }
        UIPasteboard.general.setData(layer.image.cropped(to: selection).pngData, forPasteboardType: "public.png")
    }

    /// Puts the copied image on the canvas, ready to be moved.
    func paste() {
        guard let sheet, let layer, isDrawable, let data = UIPasteboard.general.data(forPasteboardType: "public.png") ?? UIPasteboard.general.image?.pngData(),
              let image = PixelImage(data: data) else { return }
        let origin = selection ?? PixelRect(x: 0, y: 0, width: 0, height: 0)
        var result = layer.image
        result.stamp(image, x: origin.x, y: origin.y)
        setImage(result)
        tool = .select
        selection = PixelRect(x: origin.x, y: origin.y, width: image.width, height: image.height).intersection(sheet.bounds)
    }

    private func editSelection(_ body: (inout PixelImage, PixelRect) -> Void) {
        guard let selection, let layer, isDrawable else { return }
        var image = layer.image
        body(&image, selection)
        setImage(image)
    }

    // MARK: Palette

    func addColorToPalette() {
        guard !editor.project.palette.contains(color) else { return }
        let color = color
        editor.change { $0.palette.append(color) }
    }

    func removeFromPalette(_ color: RGBA) { editor.change { $0.palette.removeAll { $0 == color } } }

    func useSheetColorsAsPalette() {
        guard let colors = sheet?.composite.dominantColors(limit: 64), !colors.isEmpty else { return }
        let sorted = colors.sorted { a, b in
            let (ha, sa, la) = a.hueOrder, (hb, sb, lb) = b.hueOrder
            return (ha, la, sa) < (hb, lb, sb)
        }
        editor.change { $0.palette = sorted }
    }

    // MARK: Painting on the model

    private struct Spot {
        var point: PixelPoint
        var area: PixelRect
        var sheet: UUID
    }

    private func spot(_ touch: CanvasTouch) -> Spot? {
        let ray = touch.ray
        var best: (layer: ModelLayer, face: Int, distance: Float)?
        for layer in editor.project.layers where layer.isVisible {
            if let hit = layer.mesh.hit(ray), hit.distance < best?.distance ?? .infinity { best = (layer, hit.face, hit.distance) }
        }
        guard let best, let sheet = editor.project.sheet(best.layer.mesh.faces[best.face].sheet),
              let uv = best.layer.mesh.textureCoordinate(on: best.face, at: ray.point(at: best.distance)) else { return nil }
        let area = best.layer.mesh.faces[best.face].uvBounds
        let low = PixelPoint(x: Int(area.min.x.rounded(.down)), y: Int(area.min.y.rounded(.down)))
        let high = PixelPoint(x: Int(area.max.x.rounded(.up)) - 1, y: Int(area.max.y.rounded(.up)) - 1)
        let point = PixelPoint(x: min(max(Int(uv.x.rounded(.down)), low.x), high.x), y: min(max(Int(uv.y.rounded(.down)), low.y), high.y))
        return Spot(point: point, area: PixelRect(from: low, to: high), sheet: sheet.id)
    }

    @ObservationIgnored private var lastSpot: (spot: Spot, location: CGPoint)?

    func tap(_ touch: CanvasTouch) {
        beginStroke(touch)
        endStroke()
    }

    func canGrab(_ touch: CanvasTouch) -> Bool { spot(touch) != nil }

    func beginStroke(_ touch: CanvasTouch) {
        guard let spot = spot(touch), tool != .select, tool != .shape else { return }
        editor.activeSheetID = spot.sheet
        lastSpot = (spot, touch.location)
        begin(at: spot.point)
    }

    func moveStroke(_ touch: CanvasTouch) {
        guard let last = lastSpot else { return }
        // Follow the path in small steps, because neighbors on the model can be far apart on the sheet.
        let distance = hypot(touch.location.x - last.location.x, touch.location.y - last.location.y)
        let steps = max(1, Int(distance / 3))
        for step in 1...steps {
            let t = CGFloat(step) / CGFloat(steps)
            var between = touch
            between.location = CGPoint(x: last.location.x + (touch.location.x - last.location.x) * t, y: last.location.y + (touch.location.y - last.location.y) * t)
            guard let spot = spot(between), spot.sheet == editor.activeSheet?.id else { continue }
            let isNear = spot.area == lastSpot?.spot.area
            move(to: spot.point, continuous: isNear)
            lastSpot?.spot = spot
        }
        lastSpot?.location = touch.location
    }

    func endStroke() {
        lastSpot = nil
        end()
    }

    func cancelStroke() {
        lastSpot = nil
        cancel()
    }
}

nonisolated extension RGBA {
    /// Values to sort a palette by: grays first, then by hue.
    var hueOrder: (hue: Int, saturation: Int, lightness: Int) {
        let high = max(r, g, b), low = min(r, g, b), range = Double(high) - Double(low)
        let lightness = Int(high) + Int(low)
        guard range > 12 else { return (-1, 0, lightness) }
        let sector = switch high {
        case r: (Double(g) - Double(b)) / range
        case g: (Double(b) - Double(r)) / range + 2
        default: (Double(r) - Double(g)) / range + 4
        }
        return (Int((sector < 0 ? sector + 6 : sector) * 2), Int(range), lightness)
    }

    var color: Color { Color(.sRGB, red: Double(r) / 255, green: Double(g) / 255, blue: Double(b) / 255, opacity: Double(a) / 255) }
}

nonisolated extension Mesh {
    /// Sheet pixels shown at a point on a face.
    func textureCoordinate(on index: Int, at point: SIMD3<Float>) -> SIMD2<Float>? {
        let face = faces[index]
        var nearest: (outside: Float, uv: SIMD2<Float>)?
        for triangle in face.triangles {
            let a = position(face[triangle.0]), b = position(face[triangle.1]), c = position(face[triangle.2])
            let normal = cross(b - a, c - a), size = dot(normal, normal)
            guard size > 1e-12 else { continue }
            let v = dot(cross(point - a, c - a), normal) / size, w = dot(cross(b - a, point - a), normal) / size
            let u = 1 - v - w
            let outside = max(-u, -v, -w, 0)
            let uv = face.uv(at: triangle.0) * u + face.uv(at: triangle.1) * v + face.uv(at: triangle.2) * w
            if outside < nearest?.outside ?? .infinity { nearest = (outside, uv) }
        }
        return nearest?.uv
    }
}
