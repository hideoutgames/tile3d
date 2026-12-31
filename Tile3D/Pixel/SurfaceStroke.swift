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

/// A stroke on the model. It may run over many faces, layers, objects and sheets.
nonisolated struct SurfaceStroke {
    /// The model before the stroke.
    let start: Project
    /// Like `start`, but with the new tiles of faces that got their own.
    private var base: Project
    /// What the model looks like now.
    private(set) var project: Project
    var ink: Ink
    var tip: BrushTip
    /// Lines of single pixels lose the corners that make them look thick.
    let isThin: Bool
    /// How fine the pixels are that the size of the brush is meant for, and those of all textures.
    private let detail: Int
    private let details: [UUID: Int]
    /// The picture to draw on for each sheet: a pixel layer, or its light. Sheets without one stay as they are.
    private(set) var pixelLayers: [UUID: UUID]
    /// Gives every face its own tile before it is painted.
    let makesUnique: Bool

    /// What was painted on each face, in the pixels that it showed at the start.
    private(set) var marks: [FaceID: Set<PixelPoint>] = [:]
    /// The painted faces in the order in which they were reached.
    private var order: [FaceID] = []
    /// What was painted on the other pictures of a tile that moves, when it is not the same as on the first one.
    private var pictureMarks: [FaceID: [Int: [PixelPoint]]] = [:]
    /// How far the tile of a face has moved on its sheet.
    private var offsets: [FaceID: PixelPoint] = [:]

    private struct Place: Hashable {
        var sheet: Int
        var pixel: PixelPoint
    }

    /// Thin lines need to know how often they cover a pixel, so that a corner can be taken back.
    private var visits: [Place: Int] = [:]
    /// The last two spots for the finger and for each of its reflections.
    private var trails: [Int: [SurfaceSpot]] = [:]

    init(_ project: Project, ink: Ink, tip: BrushTip = BrushTip(), isThin: Bool = true, detail: Int = 1, pixelLayers: [UUID: UUID], makesUnique: Bool = false) {
        (start, base, self.project) = (project, project, project)
        (self.ink, self.tip, self.isThin, self.pixelLayers, self.makesUnique) = (ink, tip, isThin, pixelLayers, makesUnique)
        (self.detail, details) = (detail, Dictionary(uniqueKeysWithValues: project.sheets.compactMap { sheet in sheet.unwrapping.map { (sheet.id, $0.detail) } }))
    }

    /// The brush is as large on the model everywhere, no matter how fine the pixels are there.
    private func tip(on sheet: UUID) -> BrushTip {
        let other = details[sheet] ?? 1
        return other == detail ? tip : BrushTip(size: max((tip.size * other + detail / 2) / detail, 1), isRound: tip.isRound)
    }

    /// Follows the finger along the surface. The first hand is the finger, and all others are its reflections.
    mutating func add(_ path: [SurfaceSpot?], on surface: Surface, hand: Int = 0) {
        if isThin {
            // On finer pixels, the same line is several of them wide.
            guard path.contains(where: { $0.map { details[$0.sheet] ?? 1 > detail } ?? false }) else { return addThin(path, hand: hand) }
            trails[hand] = nil
        }
        var pixels = FacePixels()
        for (number, spot) in path.enumerated() {
            guard let spot, let tree = surface.trees[spot.layer] else { continue }
            // A very large brush covers nearly the same from one pixel to the next.
            let tip = tip(on: spot.sheet), step = max(tip.size / 32, 1)
            guard number % step == 0 || number == path.count - 1 || spot.face != path[number - 1]?.face else { continue }
            for found in tree.pixels(under: tip, at: spot.at) { pixels.add(found.pixel, on: FaceID(layer: spot.layer, face: found.face)) }
        }
        paint(pixels)
    }

    mutating func paint(_ pixels: FacePixels, onAllPictures: Bool = true) {
        var changed: [Int: [PixelPoint]] = [:]
        for face in pixels.faces {
            guard let sheet = reach(face), let points = pixels.points[face] else { continue }
            marks[face, default: []].formUnion(points)
            if !onAllPictures { pictureMarks[face] = pictureMarks[face] ?? [:] }
            changed[sheet, default: []] += points.map { moved($0, on: face) }
        }
        for (sheet, points) in changed { draw(points, sheet: sheet, onAllPictures: onAllPictures) { _ in true } }
    }

    /// Paints on another picture of the moving tile that a face shows, at the place that it had at the start.
    mutating func paint(_ points: [PixelPoint], onPicture frame: Int, of face: FaceID) {
        guard let sheet = reach(face), let old = start.movingTile(of: face), let new = base.movingTile(of: face), min(old.frames.count, new.frames.count) > frame else { return }
        pictureMarks[face, default: [:]][frame, default: []] += points
        let back = old.frames[frame].way(to: old.frames[0]), way = new.frames[0].way(to: new.frames[frame]), area = new.area(of: frame)
        let places = points.map { moved($0.moved(by: back), on: face).moved(by: way) }.filter { area.contains($0.x, $0.y) }
        draw(places, sheet: sheet, onAllPictures: false) { _ in true }
    }

    private mutating func addThin(_ path: [SurfaceSpot?], hand: Int) {
        var changed: [Int: [PixelPoint]] = [:], trail = trails[hand] ?? []
        defer { trails[hand] = trail }
        for spot in path {
            guard let spot else {
                trail = []
                continue
            }
            if trail.last == spot { continue }
            if trail.count == 2, trail.allSatisfy({ $0.face == spot.face }), PixelStroke.isCorner(trail[0].at.pixel, trail[1].at.pixel, spot.at.pixel) {
                let corner = trail.removeLast().at.pixel
                if let sheet = reach(spot.face) {
                    let place = Place(sheet: sheet, pixel: moved(corner, on: spot.face)), count = visits[place] ?? 0
                    visits[place] = count > 1 ? count - 1 : nil
                    if count <= 1 { marks[spot.face]?.remove(corner) }
                    changed[sheet, default: []].append(place.pixel)
                }
            }
            trail = trail.suffix(1) + [spot]
            guard let sheet = reach(spot.face) else { continue }
            let place = Place(sheet: sheet, pixel: moved(spot.at.pixel, on: spot.face))
            visits[place, default: 0] += 1
            marks[spot.face, default: []].insert(spot.at.pixel)
            changed[sheet, default: []].append(place.pixel)
        }
        let visits = visits
        for (sheet, points) in changed { draw(points, sheet: sheet) { visits[Place(sheet: sheet, pixel: $0)] != nil } }
    }

    /// The whole stroke again, but with tiles that no other face shows.
    func withUniqueTiles() -> Project {
        var copy = SurfaceStroke(start, ink: ink, pixelLayers: pixelLayers, makesUnique: true)
        for face in order {
            copy.paint(FacePixels(faces: [face], points: [face: Array(marks[face] ?? [])]), onAllPictures: pictureMarks[face] == nil)
            for (frame, points) in pictureMarks[face] ?? [:] { copy.paint(points, onPicture: frame, of: face) }
        }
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

    /// Gets a face ready to be painted. Returns its sheet, or nil when nothing can be drawn there.
    private mutating func reach(_ face: FaceID) -> Int? {
        guard let id = base.face(face)?.sheet, pixelLayers[id] != nil else { return nil }
        if marks[face] == nil {
            marks[face] = []
            order.append(face)
            if makesUnique { separate(face) }
        }
        return base.face(face).flatMap { base.sheetIndex($0.sheet) }
    }

    /// The sheet pixel that a spot shows by now. Faces may have moved to a tile of their own.
    func place(of spot: SurfaceSpot) -> PixelPoint { moved(spot.at.pixel, on: spot.face) }

    private func moved(_ point: PixelPoint, on face: FaceID) -> PixelPoint {
        guard let offset = offsets[face] else { return point }
        return PixelPoint(x: point.x + offset.x, y: point.y + offset.y)
    }

    /// Pictures that somebody drew for a moving tile all get the same stroke, or it would come and go. Others follow later by themselves.
    private mutating func draw(_ points: [PixelPoint], sheet: Int, onAllPictures: Bool = true, isInked: (PixelPoint) -> Bool) {
        guard let picture = base.sheets[sheet].bitmaps.first(where: { $0.id == pixelLayers[base.sheets[sheet].id] }) else { return }
        let ink = ink, moving = onAllPictures ? base.sheets[sheet].moving.filter { $0.motion == nil } : []
        project.sheets[sheet].updateBitmaps { layer in
            guard layer.id == picture.id else { return }
            layer.image.redraw(points, over: picture.image) { isInked($0) ? ink : nil }
            for tile in moving {
                let own = points.filter { tile.area.contains($0.x, $0.y) }
                for way in own.isEmpty ? [] : tile.ways {
                    layer.image.redraw(own.map { $0.moved(by: way) }, over: picture.image) { isInked($0.moved(by: PixelPoint(x: -way.x, y: -way.y))) ? ink : nil }
                }
            }
        }
    }

    private mutating func separate(_ face: FaceID) {
        guard !base.faces(sharingTileWith: face, limit: 1).isEmpty else { return }
        if let id = base.face(face)?.sheet, base.sheet(id)?.isUnwrapped == true {
            // The whole layer gets a texture of its own. Nothing on it has been painted yet, or it would have one already.
            guard let (sheet, layers) = base.separateTexture(ofLayer: face.layer, from: id), let place = project.place(ofLayer: face.layer) else { return }
            project.sheets.append(sheet)
            project.objects[place.object].layers[place.layer].takeTexture(sheet.id, insteadOf: id)
            pixelLayers[sheet.id] = pixelLayers[id].flatMap { layers[$0] }
            return
        }
        guard let move = base.makeUnique(face) else { return }
        project.repeatMove(move, of: face, from: base)
        offsets[face] = move
    }
}

private nonisolated extension Project {
    /// The moving tile that a face shows.
    func movingTile(of id: FaceID) -> MovingTile? {
        guard let face = face(id), let sheet = sheet(face.sheet), let place = sheet.picture(at: face.pixelArea), place.frame == 0 else { return nil }
        return sheet.moving[place.tile]
    }

    /// Does the same as `makeUnique` did in a copy of this project, and leaves everything drawn so far in place.
    mutating func repeatMove(_ offset: PixelPoint, of id: FaceID, from other: Project) {
        guard let old = face(id), let new = other.face(id), let index = sheetIndex(old.sheet), let owner = place(ofLayer: id.layer),
              let otherIndex = other.sheetIndex(old.sheet) else { return }
        let grown = other.sheets[otherIndex], size = sheets[index].tileSize, known = Set(sheets[index].moving.map(\.id))
        if grown.height != sheets[index].height { sheets[index].resize(width: grown.width, height: grown.height) }
        let tiles = sheets[index].tiles(touching: old.pixelArea)
        let target = PixelRect(x: tiles.x * size + offset.x, y: tiles.y * size + offset.y, width: tiles.width * size, height: tiles.height * size)
        // When the tile moves, its copy came with pictures.
        let pictures = grown.moving.filter { !known.contains($0.id) }.flatMap(\.areas)
        sheets[index].updateBitmaps { layer in
            guard let source = grown.bitmaps.first(where: { $0.id == layer.id }) else { return }
            for area in [target] + pictures { layer.image.restore(area, from: source.image) }
        }
        (sheets[index].moving, sheets[index].ownHeight) = (grown.moving, grown.ownHeight)
        objects[owner.object].layers[owner.layer].mesh.update(face: id.face) { $0 = new }
    }
}
