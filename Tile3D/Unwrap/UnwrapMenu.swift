import SwiftUI
import simd

/// What gets a texture of its own: whole layers, or some faces of one.
struct UnwrapSubject {
    var faces: [UUID: Set<Int>]
    /// Whole layers take everything along that comes later.
    var isWhole: Bool
    /// The texture gets the same name.
    var name: String
}

extension Editor {
    /// Everything among some layers that can be unwrapped right now.
    func unwrapSubject(layers ids: Set<UUID>) -> UnwrapSubject {
        let layers = project.allLayers.filter { ids.contains($0.id) && $0.canUnwrap && $0.isEditable }
        let homes = Set(layers.compactMap { project.object(ofLayer: $0.id)?.id }), folders = Set(project.objects.filter { homes.contains($0.id) }.map(\.folder))
        // Several layers have the name of the folder that they are in.
        let name = layers.count == 1 ? project.title(ofLayer: layers[0].id)
            : homes.count == 1 ? project.objects.first { homes.contains($0.id) }?.name
            : folders.count == 1 ? project.folder(folders.first!)?.name : nil
        return UnwrapSubject(
            faces: Dictionary(uniqueKeysWithValues: layers.map { ($0.id, Set($0.mesh.faces.indices)) }), isWhole: true,
            name: name ?? layers.first.map { project.title(ofLayer: $0.id) } ?? "")
    }

    /// Why nothing among some layers can be unwrapped. Nil when something can.
    func unwrapNeeds(layers ids: Set<UUID>) -> LocalizedStringResource? {
        let layers = project.allLayers.filter { ids.contains($0.id) && !$0.isFolder && !$0.isCollision }
        if layers.contains(where: { $0.canUnwrap && $0.isEditable }) { return nil }
        return layers.lazy.compactMap(\.editNeeds).first ?? .layerIsEmpty
    }

    /// How fine the texture is that all of these faces are on already. Nil when some of them have tiles.
    func unwrapDetail(of subject: UnwrapSubject) -> Int? {
        let details = Dictionary(uniqueKeysWithValues: project.sheets.compactMap { sheet in sheet.unwrapping.map { (sheet.id, $0.detail) } })
        guard !details.isEmpty else { return nil }
        var result: Int?
        for layer in project.allLayers {
            for face in subject.faces[layer.id] ?? [] where layer.mesh.faces.indices.contains(face) {
                guard let detail = details[layer.mesh.faces[face].sheet], result == nil || result == detail else { return nil }
                result = detail
            }
        }
        return result
    }

    /// Gives faces a texture of their own. Nobody sees a difference on the model, so a note says that it has worked.
    func unwrap(_ subject: UnwrapSubject, detail: Int) {
        guard canEditTiles(of: Set(subject.faces.keys), then: { self.unwrap(subject, detail: detail) }) else { return }
        pixels.cancel()
        var next = project
        guard let id = next.unwrap(subject.faces, detail: detail, wholeLayers: subject.isWhole, named: subject.name) else { return notice = .textureIsFull }
        change(.unwrap) { $0 = next }
        // Whatever another app has of it is in other places from now on.
        SheetFiles.shared.forget(id)
        modeling.remember()
        showSheet(id)
        if buildsWithTiles { leaveTexture() }
        // Whoever goes to Pixel now wants to paint on the model.
        if mode != .pixel { pixels.paintsOnModel = true }
        notice = Notice(text: "Unwrapped, ready to paint", symbol: Unwrapping.symbol, seconds: 1.8)
    }

    /// Whether the tool in hand needs a sheet with tiles.
    var buildsWithTiles: Bool { mode == .level || mode == .model && modeling.tool != .select }

    /// How fine a texture has to be, so that some faces are as fine there as they are now. Nil when none is. Colors do not count, because nobody can
    /// see how fine they are.
    func detail(keeping subject: UnwrapSubject) -> Int? {
        let details = Dictionary(uniqueKeysWithValues: project.sheets.compactMap { sheet in sheet.unwrapping.map { (sheet.id, $0.detail) } })
        var sources = TextureSources(project.sheets), pixels: Float = 0, area: Float = 0, finest = 1
        for layer in project.allLayers {
            for index in subject.faces[layer.id] ?? [] where layer.mesh.faces.indices.contains(index) {
                let face = layer.mesh.faces[index]
                // Whatever was painted already should lose nothing at all. Pictures from elsewhere can be a bit finer here and there.
                if let detail = details[face.sheet] { finest = max(finest, detail); continue }
                if sources.isPlain(face) { continue }
                let points = layer.mesh.positions(of: index)
                pixels += face.shownArea
                area += simd_length(points.count == 4 ? cross(points[2] - points[0], points[3] - points[1]) : cross(points[1] - points[0], points[2] - points[0])) / 2
            }
        }
        let ratio = area > 1e-9 ? (pixels / area).squareRoot() / Float(project.pixelsPerUnit) : 1
        return Unwrapping.details.first { $0 >= finest && Float($0) * FlatFace.most >= ratio }
    }

    /// Goes from a texture back to the sheet that somebody has built with last. A texture has no tiles.
    func leaveTexture() {
        guard activeSheet?.isUnwrapped == true, let next = project.sheets.first(where: { $0.id == tileSheetID && !$0.isUnwrapped }) ?? project.sheets.first(where: { !$0.isUnwrapped }) else { return }
        showSheet(next.id)
    }
}

extension ModelingController {
    /// What Unwrap means for the selection. Nil for whatever has no faces.
    var unwrapSubject: UnwrapSubject? {
        guard !editsCollision, !selection.isEmpty else { return nil }
        if takesWhole { return editor.unwrapSubject(layers: editor.project.layers(of: selection)) }
        guard let layer = editor.activeLayer, layer.canUnwrap, case let faces = everywhere.faces, !faces.isEmpty else { return nil }
        return UnwrapSubject(faces: [layer.id: faces], isWhole: false, name: editor.project.title(ofLayer: layer.id))
    }
}

extension StepName {
    static let unwrap = StepName("Unwrap", Unwrapping.symbol)
}

/// Gives faces a texture of their own, as fine as somebody wants it. Those that have one can get another number of pixels.
struct UnwrapMenu: View {
    let editor: Editor
    let subject: UnwrapSubject
    var needs: LocalizedStringResource?

    /// The same for whole layers.
    init(editor: Editor, layers: Set<UUID>) { (self.editor, subject, needs) = (editor, editor.unwrapSubject(layers: layers), editor.unwrapNeeds(layers: layers)) }
    init(editor: Editor, subject: UnwrapSubject) { (self.editor, self.subject) = (editor, subject) }

    var body: some View {
        if needs != nil {
            MenuItem(title: "Unwrap", symbol: Unwrapping.symbol, needs: needs) {}
        } else {
            let project = editor.project, current = editor.unwrapDetail(of: subject), layers = Set(subject.faces.keys)
            let same = current == nil ? editor.detail(keeping: subject) : nil
            let tile = project.mostUsedSheet(ofLayers: layers).flatMap(project.sheet)?.plainTileSize ?? project.pixelsPerUnit, plain = project.pixelCount(ofUnwrapped: subject.faces, detail: 1)
            Menu("Unwrap", systemImage: Unwrapping.symbol) {
                Section("Pixels per Tile") {
                    ForEach(Unwrapping.details.filter { $0 == 1 || tile * $0 <= 256 }, id: \.self) { detail in
                        // Between the pieces, there has to be some room as well.
                        let isTooLarge = plain * Double(detail * detail) > Double(TextureRoom.longest * TextureRoom.longest) * 0.7
                        Toggle(isOn: Binding { current == detail } set: { _ in editor.unwrap(subject, detail: detail) }) {
                            Text(verbatim: "\(tile * detail)")
                            if isTooLarge { Text("Too large for a texture") } else if detail == same { Text("As fine as now") }
                        }
                        .disabled(isTooLarge)
                    }
                }
                if let current { Button("Unwrap Again", systemImage: "arrow.clockwise") { editor.unwrap(subject, detail: current) } }
            }
        }
    }
}
