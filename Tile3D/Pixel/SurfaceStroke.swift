import Foundation

/// Pixels on several faces, in the order in which the faces were reached.
nonisolated struct FacePixels {
    private(set) var faces: [FaceID] = []
    private(set) var points: [FaceID: [PixelPoint]] = [:]

    init(faces: [FaceID] = [], points: [FaceID: [PixelPoint]] = [:]) { (self.faces, self.points) = (faces, points) }

    mutating func add(_ point: PixelPoint, on face: FaceID) {
        if points[face] == nil { faces.append(face) }
        points[face, default: []].append(point)
    }
}

/// A stroke on the model. It may run over many faces, layers and sheets.
nonisolated struct SurfaceStroke {
    /// The model before the stroke.
    let start: Project
    /// Like `start`, but with the new tiles of faces that got their own.
    private var base: Project
    /// What the model looks like now.
    private(set) var project: Project
    let ink: Ink
    var tip: BrushTip
    /// Lines of single pixels lose the corners that make them look thick.
    let isThin: Bool
    /// The pixel layer to draw on for each sheet. Sheets without one stay as they are.
    let pixelLayers: [UUID: UUID]
    /// Gives every face its own tile before it is painted.
    let makesUnique: Bool

    /// What was painted on each face, in the pixels that it showed at the start.
    private(set) var marks: [FaceID: Set<PixelPoint>] = [:]
    /// The painted faces in the order in which they were reached.
    private var order: [FaceID] = []
    /// How far the tile of a face has moved on its sheet.
    private var offsets: [FaceID: PixelPoint] = [:]

    private struct Place: Hashable {
        var sheet: Int
        var pixel: PixelPoint
    }

    /// Thin lines need to know how often they cover a pixel, so that a corner can be taken back.
    private var visits: [Place: Int] = [:]
    /// The last two spots for the finger and for its reflection.
    private var trails: [[SurfaceSpot]] = [[], []]

    init(_ project: Project, ink: Ink, tip: BrushTip = BrushTip(), isThin: Bool = true, pixelLayers: [UUID: UUID], makesUnique: Bool = false) {
        (start, base, self.project) = (project, project, project)
        (self.ink, self.tip, self.isThin, self.pixelLayers, self.makesUnique) = (ink, tip, isThin, pixelLayers, makesUnique)
    }

    /// Follows the finger along the surface. The second hand is its reflection.
    mutating func add(_ path: [SurfaceSpot?], on surface: Surface, hand: Int = 0) {
        var pixels = FacePixels()
        for spot in path {
            guard let spot, let tree = surface.trees[spot.layer] else {
                trails[hand] = []
                continue
            }
            if isThin {
                if trails[hand].last == spot { continue }
                if trails[hand].count == 2, trails[hand].allSatisfy({ $0.face == spot.face }),
                   PixelStroke.isCorner(trails[hand][0].at.pixel, trails[hand][1].at.pixel, spot.at.pixel) {
                    paint(pixels)
                    pixels = FacePixels()
                    takeBack(trails[hand].removeLast())
                }
                trails[hand] = trails[hand].suffix(1) + [spot]
            }
            for found in tree.pixels(under: tip, at: spot.at) {
                pixels.add(found.pixel, on: FaceID(layer: spot.layer, face: found.face))
            }
        }
        paint(pixels)
    }

    mutating func paint(_ pixels: FacePixels) {
        var places: [Int: [PixelPoint]] = [:]
        for face in pixels.faces {
            guard let sheet = target(of: face)?.sheet, let points = pixels.points[face] else { continue }
            if marks[face] == nil {
                order.append(face)
                if makesUnique { separate(face) }
            }
            marks[face, default: []].formUnion(points)
            let offset = offsets[face] ?? PixelPoint(x: 0, y: 0)
            for point in points {
                let pixel = PixelPoint(x: point.x + offset.x, y: point.y + offset.y)
                places[sheet, default: []].append(pixel)
                if isThin { visits[Place(sheet: sheet, pixel: pixel), default: 0] += 1 }
            }
        }
        for (sheet, points) in places { draw(points, sheet: sheet) }
    }

    /// The whole stroke again, but with tiles that no other face shows.
    func withUniqueTiles() -> Project {
        var copy = SurfaceStroke(start, ink: ink, pixelLayers: pixelLayers, makesUnique: true)
        for face in order { copy.paint(FacePixels(faces: [face], points: [face: Array(marks[face] ?? [])])) }
        return copy.project
    }

    /// Faces that changed although the stroke never touched them.
    func bystanders(limit: Int) -> [FaceID] {
        var result: Set<FaceID> = []
        for face in marks.keys {
            result.formUnion(start.faces(sharingTileWith: face, limit: limit))
            if result.count > limit { break }
        }
        return result.filter { marks[$0] == nil }
    }

    private func target(of face: FaceID) -> (sheet: Int, layer: Int)? {
        guard let id = start.face(face)?.sheet, let sheet = start.sheetIndex(id), let layer = start.sheets[sheet].layerIndex(pixelLayers[id]) else { return nil }
        return (sheet, layer)
    }

    private mutating func draw(_ points: [PixelPoint], sheet: Int) {
        guard let first = points.first, let layer = project.sheets[sheet].layerIndex(pixelLayers[project.sheets[sheet].id]) else { return }
        var low = first, high = first
        for point in points {
            low = PixelPoint(x: min(low.x, point.x), y: min(low.y, point.y))
            high = PixelPoint(x: max(high.x, point.x), y: max(high.y, point.y))
        }
        let old = base.sheets[sheet].layers[layer].image, width = old.width
        project.sheets[sheet].layers[layer].image.edit(in: PixelRect(from: low, to: high)) { out in
            old.pixels.withUnsafeBufferPointer { source in
                for point in points where old.contains(point.x, point.y) {
                    out[point.y * width + point.x] = ink.result(over: source[point.y * width + point.x], x: point.x, y: point.y)
                }
            }
        }
    }

    private mutating func takeBack(_ spot: SurfaceSpot) {
        guard let (sheet, layer) = target(of: spot.face) else { return }
        let offset = offsets[spot.face] ?? PixelPoint(x: 0, y: 0)
        let pixel = PixelPoint(x: spot.at.pixel.x + offset.x, y: spot.at.pixel.y + offset.y), place = Place(sheet: sheet, pixel: pixel)
        guard let count = visits[place] else { return }
        visits[place] = count > 1 ? count - 1 : nil
        guard count == 1 else { return }
        marks[spot.face]?.remove(spot.at.pixel)
        project.sheets[sheet].layers[layer].image[pixel.x, pixel.y] = base.sheets[sheet].layers[layer].image[pixel.x, pixel.y]
    }

    private mutating func separate(_ face: FaceID) {
        guard !base.faces(sharingTileWith: face, limit: 1).isEmpty, let move = base.makeUnique(face) else { return }
        project.repeatMove(move, of: face, from: base)
        offsets[face] = move
    }
}

private nonisolated extension Project {
    /// Does the same as `makeUnique` did in a copy of this project, and leaves everything drawn so far in place.
    mutating func repeatMove(_ offset: PixelPoint, of id: FaceID, from other: Project) {
        guard let old = face(id), let index = sheetIndex(old.sheet), let layer = layerIndex(id.layer), let otherIndex = other.sheetIndex(old.sheet) else { return }
        let grown = other.sheets[otherIndex], size = sheets[index].tileSize
        if grown.height != sheets[index].height { sheets[index].resize(width: grown.width, height: grown.height) }
        let tiles = sheets[index].tiles(touching: old.pixelArea)
        let target = PixelRect(x: tiles.x * size + offset.x, y: tiles.y * size + offset.y, width: tiles.width * size, height: tiles.height * size)
        for pixels in sheets[index].layers.indices { sheets[index].layers[pixels].image.restore(target, from: grown.layers[pixels].image) }
        layers[layer].mesh.update(face: id.face) { $0 = other.layers[layer].mesh.faces[id.face] }
    }
}
