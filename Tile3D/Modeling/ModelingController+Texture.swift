import SwiftUI
import simd

extension ModelingController {
    /// Whether the panel with the tiles is of use at the moment. For faces it is always there, because coming and going with each of them would
    /// push everything else around. Collisions have no picture, so there is nothing to choose for them.
    var showsTiles: Bool { !editsCollision && (tool.usesBrush || tool == .select && elementKind == .face || editsTexture) }

    /// Whether the panel has a row with the tiles that were drawn with a moment ago.
    var showsRecentTiles: Bool { tool != .select && recentTiles.count > 1 }

    /// Selected tiles show their place on the sheet, where it can be moved. Whole layers and parts do that when somebody asks for it.
    var editsTexture: Bool { tool == .select && !selection.isEmpty && (elementKind == .face || paintsWhole && paintNeeds == nil) }

    // MARK: Whole layers

    static let paintSymbol = "paintbrush"

    /// Opens the tiles for everything that is in hand as a whole, or closes them.
    func togglePainting() {
        paintsWhole.toggle()
        guard paintsWhole, takesWhole, let sheet = editor.project.mostUsedSheet(ofLayers: Set(wholeTiles.map(\.layer.id))) else { return }
        editor.activeSheetID = sheet
    }

    /// Why whole layers cannot be painted.
    var paintNeeds: LocalizedStringResource? {
        guard takesWhole else { return obstacle?.text }
        let layers = editor.project.layers(of: selection), all = editor.project.allLayers.filter { layers.contains($0.id) && !$0.isFolder && !$0.isCollision }
        if all.contains(where: { $0.isEditable && !$0.mesh.isEmpty }) { return nil }
        return all.lazy.compactMap(\.editNeeds).first ?? .layerIsEmpty
    }

    /// Everything in whole layers that can be seen and changed.
    private var wholeTiles: [(layer: ModelLayer, faces: Set<Int>)] {
        let chosen = editor.project.layers(of: selection)
        return editor.project.objects.flatMap { object in
            object.layers.filter { chosen.contains($0.id) && $0.isEditable && !$0.isCollision && !$0.mesh.isEmpty }.map { ($0, editor.isolation.seen($0, of: object.id).faces) }
        }
    }

    // MARK: Showing

    /// What the selected tiles show of the active sheet.
    private var texturedFaces: [Face] {
        guard editsTexture, let sheet = editor.activeSheet?.id else { return [] }
        if takesWhole { return wholeTiles.flatMap { layer, faces in layer.mesh.faces.indices.lazy.filter(faces.contains).map { layer.mesh.faces[$0] }.filter { $0.sheet == sheet } } }
        guard let mesh = editor.activeLayer?.mesh else { return [] }
        return selection.faces.filter(mesh.faces.indices.contains).map { mesh.faces[$0] }.filter { $0.sheet == sheet }
    }

    /// The part of the active sheet that the selected tiles show together.
    var textureArea: TextureArea? { TextureArea(of: texturedFaces) }

    /// The tiles of the sheet that the selected ones show.
    var texturedTiles: Set<PixelPoint> {
        guard let sheet = editor.activeSheet else { return [] }
        return Set(Set(texturedFaces.map(\.pixelArea)).flatMap(sheet.tiles))
    }

    /// What each selected tile shows, without repeating the same place. The pieces of a sprite have one outline together.
    var textureOutlines: [[SIMD2<Float>]] {
        guard let size = editor.activeSheet?.tileSize else { return [] }
        var seen: Set<SIMD8<Float>> = [], lines: [SIMD4<Float>: Int] = [:], outlines: [[SIMD2<Float>]] = []
        for face in texturedFaces where outlines.count < 2000 && seen.insert(face.uv).inserted { outlines.append((0..<face.count).map { face.uv(at: $0) }) }
        func line(_ outline: [SIMD2<Float>], _ corner: Int) -> SIMD4<Float> {
            let a = outline[corner], b = outline[(corner + 1) % outline.count]
            return (a.x, a.y) < (b.x, b.y) ? SIMD4(lowHalf: a, highHalf: b) : SIMD4(lowHalf: b, highHalf: a)
        }
        for outline in outlines { for corner in outline.indices { lines[line(outline, corner), default: 0] += 1 } }
        /// Whether both sides of a line are chosen and it runs through the middle of a tile. Lines between two tiles stay.
        func isInside(_ line: SIMD4<Float>) -> Bool {
            let isBorder = (0..<2).contains { line[$0] == line[$0 + 2] && line[$0].truncatingRemainder(dividingBy: Float(size)) == 0 }
            return lines[line]! > 1 && !isBorder
        }
        guard lines.keys.contains(where: isInside) else { return outlines }
        return outlines.flatMap { outline in outline.indices.map { line(outline, $0) }.filter { !isInside($0) }.map { [$0.lowHalf, $0.highHalf] } }
    }

    // MARK: Changing

    /// The tiles that a change begins with, by layer. The other sides of a mirror follow them.
    private var changedTiles: [UUID: Set<Int>] {
        if takesWhole { return Dictionary(uniqueKeysWithValues: wholeTiles.map { ($0.layer.id, $0.faces) }) }
        guard let layer = editor.activeLayer, layer.isEditable, case let faces = leading.faces, !faces.isEmpty else { return [:] }
        return [layer.id: faces]
    }

    /// Changes what the selected tiles show. In the middle of a drag, it starts from how everything was before. Whole shapes stay what they are
    /// when there is a way to do the same with all of their tiles.
    private func changeTexture(_ name: StepName? = nil, since start: Project? = nil, shapes: ((inout LayerShape) -> Void)? = nil, _ body: @escaping (inout Mesh, Set<Int>) -> Void) {
        let tiles = changedTiles, mirror = mirror, shapes = takesWhole ? shapes : nil
        guard !tiles.isEmpty else { return }
        guard shapes != nil || editor.canEditTiles(of: Set(tiles.keys), then: { self.changeTexture(name, body) }) else { return }
        editor.change(name) { project in
            for object in project.objects.indices {
                for layer in project.objects[object].layers.indices {
                    guard let faces = tiles[project.objects[object].layers[layer].id] else { continue }
                    if let shapes, var shape = (start ?? project).objects[object].layers[layer].shape {
                        shapes(&shape)
                        // Nothing can be cut out of an empty tile.
                        let mesh = shape.mesh(on: project.sheet(shape.sheet))
                        if !mesh.isEmpty { (project.objects[object].layers[layer].shape, project.objects[object].layers[layer].mesh) = (shape, mesh) }
                        continue
                    }
                    var mesh = (start ?? project).objects[object].layers[layer].mesh
                    body(&mesh, faces)
                    if let mirror { mesh.reflectTextures(of: faces, across: mirror) }
                    project.objects[object].layers[layer].mesh = mesh
                }
            }
        }
        remember()
    }

    func turnTexture() { changeTexture(StepName("Turn Texture", "rotate.right"), shapes: { $0.brush.turn() }) { $0.turnTexture(of: $1) } }
    func mirrorTexture(vertically: Bool) {
        changeTexture(StepName("Flip Texture", "arrow.left.arrow.right"), shapes: { vertically ? $0.brush.flipVertically() : $0.brush.flipHorizontally() }) { $0.mirrorTexture(of: $1, vertically: vertically) }
    }

    /// Stretches the texture so that every selected tile shows whole tiles of the sheet.
    func fitTexture() {
        let project = editor.project
        changeTexture(StepName("Fit Whole Tiles", "arrow.up.left.and.arrow.down.right")) { mesh, faces in
            for (sheet, group) in Dictionary(grouping: faces, by: { mesh.faces[$0].sheet }) {
                if let size = project.sheet(sheet)?.tileSize { mesh.fitTexture(of: group, tileSize: size) }
            }
        }
    }

    /// Gives the texture the same number of pixels per unit as everywhere else.
    func matchTexture() {
        let project = editor.project
        changeTexture(StepName("Match Pixel Size", "squareshape.split.3x3")) { mesh, faces in
            mesh.matchPixels(of: faces, pixelsPerUnit: Float(project.pixelsPerUnit)) { id in
                project.sheet(id).map { SIMD2(Float($0.width), Float($0.height)) }
            }
        }
    }

    /// Lays the selected tiles side by side on their sheet, so that one picture runs around the edges between them. A sheet that is too small
    /// for that gets larger.
    func unfoldTexture() {
        guard editor.canEditTiles(of: Set(changedTiles.keys), then: { self.unfoldTexture() }) else { return }
        var next = editor.project
        for (layer, faces) in changedTiles.sorted(by: { $0.key.uuidString < $1.key.uuidString }) {
            guard let place = next.place(ofLayer: layer), case let old = next.objects[place.object].layers[place.layer].mesh else { continue }
            var mesh = old
            for (id, faces) in Dictionary(grouping: faces, by: { old.faces[$0].sheet }) {
                guard let index = next.sheetIndex(id) else { continue }
                let sheet = next.sheets[index], net = TextureNet(Set(faces), of: old, pixelsPerUnit: Float(next.pixelsPerUnit), tileSize: sheet.tileSize, columns: sheet.columns)
                guard let place = net.place(on: PixelSize(width: sheet.width, height: sheet.height)) ?? next.makeRoom(for: net, of: old, onSheet: index) else {
                    return editor.notice = .sheetIsTooSmall
                }
                net.apply(to: &mesh, at: place)
            }
            if let mirror { mesh.reflectTextures(of: faces, across: mirror) }
            next.objects[place.object].layers[place.layer].mesh = mesh
        }
        let isLarger = zip(next.sheets, editor.project.sheets).contains { $0.height != $1.height || $0.width != $1.width }
        editor.change(StepName("Unfold", "rectangle.split.3x1")) { $0 = next }
        remember()
        if isLarger { editor.notice = .sheetHasGrown }
    }

    /// Shows the chosen tile on everything that is selected.
    func paintSelection() {
        guard let sheet = editor.activeSheet else { return }
        noteTile()
        let brush = brush
        changeTexture(ModelTool.fill(.tile).stepName, shapes: { $0.paint(with: brush, of: sheet) }) { [self] in paint($1, in: &$0) }
    }

    // MARK: Dragging on the sheet

    func beginTextureDrag() { editor.beginChange(StepName("Move Texture", "square.dashed")) }

    /// Moves or stretches what the selected tiles show, starting from how it was when the drag began.
    func dragTexture(from old: TextureArea, to new: TextureArea) {
        guard let sheet = editor.activeSheet?.id else { return }
        // A shape shows whole tiles, so it goes from one to the next. It has nothing that could be stretched.
        let move: ((inout LayerShape) -> Void)? = old.size != new.size ? nil : { shape in
            let way = ((new.min - old.min) / Float(shape.tileSize)).rounded(.toNearestOrAwayFromZero), area = shape.brush.area
            if shape.sheet == sheet { shape.brush.area = PixelRect(x: max(area.x + Int(way.x), 0), y: max(area.y + Int(way.y), 0), width: area.width, height: area.height) }
        }
        changeTexture(since: editor.projectBeforeChange, shapes: move) { mesh, faces in mesh.moveTexture(of: faces.filter { mesh.faces[$0].sheet == sheet }, from: old, to: new) }
        dragLabel = new.size == old.size ? nil : "\(Int(new.size.x.rounded())) × \(Int(new.size.y.rounded())) px"
    }

    /// Moves the corners of the selected tiles that were at one place of the sheet when the drag began.
    func dragTextureCorner(from old: SIMD2<Float>, to new: SIMD2<Float>) {
        guard let sheet = editor.activeSheet?.id else { return }
        changeTexture(since: editor.projectBeforeChange) { mesh, faces in
            mesh.moveTextureCorners(of: faces.filter { mesh.faces[$0].sheet == sheet }, at: old, to: new)
            mesh.chooseDiagonals(of: faces)
        }
        dragLabel = "\(Int(new.x)), \(Int(new.y)) px"
    }

    func endTextureDrag() {
        remember()
        editor.endChange()
        dragLabel = nil
    }
}
