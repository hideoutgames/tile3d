import SwiftUI
import simd

extension ModelingController {
    /// Whether the panel with the tiles is of use at the moment.
    /// Collisions have no picture, so there is nothing to choose for them.
    var showsTiles: Bool { !editsCollision && (tool.usesBrush || editsTexture) }

    /// Selected tiles show their place on the sheet, where it can be moved. Parts are taken as they are, like objects.
    var editsTexture: Bool { tool == .select && !selection.faces.isEmpty && !takesParts }

    private var texturedFaces: [Int] {
        guard editsTexture, let mesh = editor.activeLayer?.mesh, let sheet = editor.activeSheet?.id else { return [] }
        return selection.faces.filter { $0 < mesh.faces.count && mesh.faces[$0].sheet == sheet }
    }

    /// The part of the active sheet that the selected tiles show together.
    var textureArea: TextureArea? { editor.activeLayer?.mesh.textureArea(of: texturedFaces) }

    /// The tiles of the sheet that the selected ones show.
    var texturedTiles: Set<PixelPoint> {
        guard let mesh = editor.activeLayer?.mesh, let sheet = editor.activeSheet else { return [] }
        return Set(texturedFaces.flatMap { sheet.tiles(in: mesh.faces[$0].pixelArea) })
    }

    /// What each selected tile shows, without repeating the same place. The pieces of a sprite have one outline together.
    var textureOutlines: [[SIMD2<Float>]] {
        guard let mesh = editor.activeLayer?.mesh, let size = editor.activeSheet?.tileSize else { return [] }
        var seen: Set<SIMD8<Float>> = [], lines: [SIMD4<Float>: Int] = [:]
        let outlines = texturedFaces.prefix(2000).compactMap { index -> [SIMD2<Float>]? in
            let face = mesh.faces[index]
            return seen.insert(face.uv).inserted ? (0..<face.count).map { face.uv(at: $0) } : nil
        }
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

    private func changeTexture(_ name: StepName, _ body: (inout Mesh, Set<Int>) -> Void) {
        let faces = leading.faces, mirror = mirror
        guard !faces.isEmpty else { return }
        editor.changeMesh(name) { mesh in
            body(&mesh, faces)
            if let mirror { mesh.reflectTextures(of: faces, across: mirror) }
        }
        remember()
    }

    func turnTexture() { changeTexture(StepName("Turn Texture", "rotate.right")) { $0.turnTexture(of: $1) } }
    func mirrorTexture(vertically: Bool) { changeTexture(StepName("Flip Texture", "arrow.left.arrow.right")) { $0.mirrorTexture(of: $1, vertically: vertically) } }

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
        let faces = leading.faces
        guard let layer = editor.activeLayer, layer.isEditable, !faces.isEmpty else { return }
        var next = editor.project, mesh = layer.mesh
        for (id, faces) in Dictionary(grouping: faces, by: { layer.mesh.faces[$0].sheet }) {
            guard let index = next.sheetIndex(id) else { continue }
            let sheet = next.sheets[index], net = TextureNet(Set(faces), of: layer.mesh, pixelsPerUnit: Float(next.pixelsPerUnit), tileSize: sheet.tileSize, columns: sheet.columns)
            guard let place = net.place(on: PixelSize(width: sheet.width, height: sheet.height)) ?? next.makeRoom(for: net, of: layer.mesh, onSheet: index) else {
                return editor.notice = .sheetIsTooSmall
            }
            net.apply(to: &mesh, at: place)
        }
        if let mirror { mesh.reflectTextures(of: faces, across: mirror) }
        let isLarger = zip(next.sheets, editor.project.sheets).contains { $0.height != $1.height || $0.width != $1.width }
        editor.change(StepName("Unfold", "rectangle.split.3x1")) { project in
            project = next
            if let index = project.layerIndex(layer.id) { project.layers[index].mesh = mesh }
        }
        remember()
        if isLarger { editor.notice = .sheetHasGrown }
    }

    /// Shows the chosen tile on everything that is selected.
    func paintSelection() {
        noteTile()
        changeTexture(ModelTool.fill(.tile).stepName) { paint($1, in: &$0) }
    }

    // MARK: Dragging on the sheet

    func beginTextureDrag() { editor.beginChange(StepName("Move Texture", "square.dashed")) }

    /// Moves or stretches what the selected tiles show, starting from how it was when the drag began.
    func dragTexture(from old: TextureArea, to new: TextureArea) {
        guard let index = editor.project.layerIndex(editor.activeLayer?.id), let sheet = editor.activeSheet?.id else { return }
        var mesh = editor.projectBeforeChange.layers[index].mesh
        let faces = leading.faces.filter { mesh.faces[$0].sheet == sheet }
        mesh.moveTexture(of: faces, from: old, to: new)
        if let mirror { mesh.reflectTextures(of: faces, across: mirror) }
        editor.changeMesh { $0 = mesh }
        dragLabel = new.size == old.size ? nil : "\(Int(new.size.x.rounded())) × \(Int(new.size.y.rounded())) px"
    }

    /// Moves the corners of the selected tiles that were at one place of the sheet when the drag began.
    func dragTextureCorner(from old: SIMD2<Float>, to new: SIMD2<Float>) {
        guard let index = editor.project.layerIndex(editor.activeLayer?.id), let sheet = editor.activeSheet?.id else { return }
        var mesh = editor.projectBeforeChange.layers[index].mesh
        let faces = leading.faces.filter { mesh.faces[$0].sheet == sheet }, everywhere = everywhere.faces
        mesh.moveTextureCorners(of: faces, at: old, to: new)
        if let mirror { mesh.reflectTextures(of: faces, across: mirror) }
        mesh.chooseDiagonals(of: everywhere)
        editor.changeMesh { $0 = mesh }
        dragLabel = "\(Int(new.x)), \(Int(new.y)) px"
    }

    func endTextureDrag() {
        remember()
        editor.endChange()
        dragLabel = nil
    }
}
