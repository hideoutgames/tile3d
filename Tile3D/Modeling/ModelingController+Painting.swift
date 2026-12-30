import SwiftUI
import simd

/// A tile that was drawn with before.
struct RecentTile: Hashable, Codable {
    var sheet: UUID
    var area: PixelRect
}

extension ModelingController {
    // MARK: Choosing tiles

    /// Called when a stroke uses the chosen tile.
    func noteTile() {
        brush.seed &+= 1
        guard let sheet = editor.activeSheet?.id else { return }
        let tile = RecentTile(sheet: sheet, area: brush.area)
        guard recentTiles.first != tile else { return }
        recentTiles = Array(([tile] + recentTiles.filter { $0 != tile }).prefix(6))
    }

    func use(_ tile: RecentTile) {
        guard editor.project.sheet(tile.sheet) != nil else { return }
        editor.activeSheetID = tile.sheet
        brush.area = tile.area
    }

    func pickTile(_ face: Face) {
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

    // MARK: Painting and erasing

    private func faces(_ scope: FillScope, from face: Int, in mesh: Mesh, _ seen: SeenMesh) -> Set<Int> {
        var result: Set<Int> = switch scope {
        case .tile: mesh.picture(around: face, on: editor.project.sheets).filter(seen.contains(face:))
        case .area: seen.flatArea(around: face)
        case .connected: seen.connected(to: face)
        case .sameTile: seen.sameTile(as: face)
        }
        if let mirror {
            let twins = cache.twinTable(of: mesh, mirror)
            result.formUnion(twins.others(of: result, twins.face))
        }
        return result
    }

    /// Paints or erases what is under the finger. Looks at the model as it was when the stroke began, so that erasing
    /// does not dig deeper while the finger rests.
    func applyToFaces(_ touch: CanvasTouch) {
        let before = editor.projectBeforeChange
        var best: (layer: Int, seen: SeenMesh, hit: TileHit)?
        for (index, layer) in before.layers.enumerated() where canReach(layer) {
            let seen = editor.isolation.seen(layer)
            if let hit = seen.hit(touch.ray), hit.shows(over: best?.hit) { best = (index, seen, hit) }
        }
        // A finger that goes on over a shape leaves it alone, unless nobody has to be asked.
        guard let best, before.layers[best.layer].shape == nil || !settings.asksToConvert else { return }
        let layer = before.layers[best.layer].id, mesh = before.layers[best.layer].mesh
        guard case .faces(var done) = stroke, !(done[layer]?.contains(best.hit.face) ?? false) else { return }
        let scope: FillScope
        switch tool {
        case .fill(let chosen), .clear(let chosen): scope = chosen
        default: return
        }
        let new = faces(scope, from: best.hit.face, in: mesh, best.seen).subtracting(done[layer] ?? [])
        done[layer, default: []].formUnion(new)
        stroke = .faces(done)
        editor.activeLayerID = layer
        if case .clear = tool {
            let erased = done[layer] ?? []
            editor.change(tool.stepName) { project in
                project.layers[best.layer].mesh = mesh
                project.layers[best.layer].mesh.removeFaces(erased)
            }
        } else {
            let twins = mirror.map { cache.twinTable(of: mesh, $0) }
            editor.change(tool.stepName) { paint(new, in: &$0.layers[best.layer].mesh, from: mesh.center(of: best.hit.face), twins) }
        }
    }

    /// Paints one side the way it was touched, and shows the others the same in the mirror.
    private func paint(_ faces: Set<Int>, in mesh: inout Mesh, from place: SIMD3<Float>, _ twins: Twins?) {
        guard let twins else { return paint(faces, in: &mesh) }
        let before = mesh, mirror = twins.mirror
        /// How many planes are between a face and the finger.
        func steps(_ face: Int) -> Int {
            let center = before.center(of: face)
            return mirror.axes.count { (center[$0] - mirror.place[$0]) * (place[$0] - mirror.place[$0]) < 0 }
        }
        var shown: Set<Int> = [], done: Set<Int> = []
        for face in faces.sorted(by: { (steps($0), $0) < (steps($1), $1) }) where done.insert(face).inserted {
            shown.insert(face)
            for reflection in mirror.reflections { if let twin = twins.face(face, reflection) { done.insert(twin) } }
        }
        paint(shown, in: &mesh)
        mesh.reflectTextures(of: shown, across: mirror, twins)
    }

    /// Puts the chosen tile onto faces. Patterns of several tiles go on from one face to the next.
    func paint(_ faces: some Sequence<Int>, in mesh: inout Mesh) {
        guard let sheet = editor.activeSheet else { return }
        let length = tileLength
        for face in faces {
            let axes = Mesh.surfaceAxes(normal: mesh.normal(of: face)), center = mesh.center(of: face)
            let cell = SIMD2(Int((dot(center, axes.right) / length).rounded(.down)), Int((dot(center, axes.up) / length).rounded(.down)))
            let noise = brush.noise(at: center)
            mesh.setTexture(of: face, sheet: sheet.id) { brush.pixel(cell: cell, at: $0, tileSize: sheet.tileSize, noise: noise) }
        }
    }

    // MARK: Cutting

    /// Plans a cut from the side of the tile that is closest to the finger, straight to the other side.
    func planCut(_ touch: CanvasTouch) {
        guard case .cut(let scope) = tool, let hit = hit(touch) else {
            preview = nil
            dragLabel = nil
            return
        }
        // A step of a whole tile has no room inside of a tile, so cuts fall back to pixels.
        let step = settings.snapsToTile ? min(settings.snapPixels, 1) : settings.snapPixels
        if scope == .point { return planPoint(hit, reach: 14 * touch.camera.unitsPerPoint(at: hit.point, in: touch.size), pixels: step) }
        let face = hit.mesh.faces[hit.face]
        var best: (corner: Int, share: Float, gap: Float)?
        for corner in 0..<face.count {
            let a = hit.mesh.position(face[corner]), way = hit.mesh.position(face[(corner + 1) % face.count]) - a
            let share = min(max(dot(hit.point - a, way) / max(dot(way, way), 1e-6), 0), 1)
            let gap = simd_distance(a + way * share, hit.point)
            if gap < best?.gap ?? .infinity { best = (corner, share, gap) }
        }
        guard let best else { return }
        let place = hit.mesh.pixelPlace(face: hit.face, corner: best.corner, share: best.share, pixels: step)
        guard place.share > 0.001, place.share < 0.999 else { return }
        let edges = cuttableEdges(of: hit.mesh, layer: hit.layer), a = hit.mesh.position(face[best.corner]), b = hit.mesh.position(face[(best.corner + 1) % face.count])
        let start = Mesh.CutStart(
            point: simd_mix(a, b, SIMD3(repeating: place.share)), center: hit.mesh.center(of: hit.face), normal: hit.mesh.normal(of: hit.face), isLoop: scope == .loop)
        let cut = hit.mesh.cut(face: hit.face, corner: best.corner, at: place.share, isLoop: start.isLoop, edges: edges)
        let others = (mirror?.reflections ?? []).compactMap { hit.mesh.cut(from: start.reflected($0), edges: edges) }
        preview = .cut(hit.layer, start, [cut] + others)
        label(place.before, place.after)
    }

    /// Plans a single point: on a side of the tile when the finger is close to one, or else inside of it.
    private func planPoint(_ hit: Hit, reach: Float, pixels: Int) {
        guard let (point, side) = hit.mesh.newPoint(on: hit.face, at: hit.point, reach: reach, pixels: pixels) else { return }
        // Moving within the same pixel changes nothing.
        if case .point(hit.layer, point, _, _) = preview {} else {
            var mesh = hit.mesh
            let new = mesh.addPoint(point, across: mirror)
            preview = .point(hit.layer, point, new.map(mesh.position), mesh.uniqueEdges.filter { new.contains($0.a) || new.contains($0.b) }.map { (mesh.position($0.a), mesh.position($0.b)) })
        }
        if let side { label(side.before, side.after) } else { dragLabel = nil }
    }

    private func label(_ before: Float, _ after: Float) {
        guard case .cut = stroke else { return }
        let parts = [before, after].map { Double($0).formatted(.number.precision(.fractionLength(0...1))) }
        dragLabel = "\(parts[0]) + \(parts[1]) px"
    }

    func applyCut() {
        if case .point(let layer, let point, _, _) = preview { return addPoint(point, to: layer) }
        guard case .cut(let layer, let start, _) = preview, let index = editor.project.layerIndex(layer) else { return }
        editor.activeLayerID = layer
        let mirror = mirror
        editor.change(tool.stepName) { $0.layers[index].mesh.cut(from: start, across: mirror) { cuttableEdges(of: $0, layer: layer) } }
        preview = nil
    }

    private func addPoint(_ point: Mesh.NewPoint, to layer: UUID) {
        preview = nil
        guard let index = editor.project.layerIndex(layer) else { return }
        editor.activeLayerID = layer
        let mirror = mirror, before = editor.project.layers[index].mesh.revision
        var new: Set<Int> = []
        editor.change(tool.stepName) { new = $0.layers[index].mesh.addPoint(point, across: mirror) }
        // Points keep their numbers when others come after them.
        if let addedPoints, addedPoints.revision == before { new.formUnion(addedPoints.points) }
        addedPoints = (editor.project.layers[index].mesh.revision, new)
    }

    /// Nobody adds a point just to have it, so the new ones are in hand as soon as something can be done with them.
    func selectAddedPoints() {
        guard let addedPoints, addedPoints.revision == editor.activeLayer?.mesh.revision, canChange() else { return }
        elementKind = .point
        selection = ModelSelection(points: addedPoints.points)
    }

    /// The edges that a cut can go through. It ends where the next tile is hidden.
    private func cuttableEdges(of mesh: Mesh, layer: UUID) -> EdgeTable {
        let hidden = hiddenTiles(of: mesh, layer: layer)
        return hidden.isEmpty ? cache.edgeTable(of: mesh) : EdgeTable(mesh, without: hidden)
    }

    /// Hidden tiles that tools have to leave alone. Whatever mirrors a tile that can be seen belongs to it, and changes along with it.
    func hiddenTiles(of mesh: Mesh, layer: UUID) -> Set<Int> {
        let isHidden = editor.isolation.hiddenTiles(of: layer, mesh)
        guard !isHidden.isEmpty else { return [] }
        let hidden = Set(isHidden.indices.filter { isHidden[$0] })
        guard let mirror else { return hidden }
        let twins = cache.twinTable(of: mesh, mirror)
        return hidden.subtracting(twins.others(of: Set(isHidden.indices.filter { !isHidden[$0] }), twins.face))
    }
}
