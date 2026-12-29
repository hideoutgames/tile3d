import Observation
import SwiftUI

/// Hides everything but a part of the scene, so that people reach what is behind or inside of something else.
///
/// It is only a way of looking. The project knows nothing about it, so nothing of it is saved, exported or undone. Whatever is not known to be
/// hidden can be seen, which is why new things always show up. Model and Pixel share it, and the other modes show everything.
@Observable
final class Isolation {
    @ObservationIgnored private unowned let editor: Editor
    /// Whether something is hidden until people ask for all of it.
    private(set) var isOn = false
    /// Counts up when something else is hidden, so that the canvas hears about it.
    private var version = 0

    /// Hidden as a whole, by id.
    @ObservationIgnored private var objects: Set<UUID> = []
    @ObservationIgnored private var layers: Set<UUID> = []
    /// Layers of which only some tiles are hidden.
    @ObservationIgnored private var parts: [UUID: Part] = [:]
    /// What was hidden in earlier versions of a mesh, for undo.
    @ObservationIgnored private var known = History<[Bool]>()
    /// What a tool has said about the meshes that it is about to show.
    @ObservationIgnored private var told: [Revision: [Bool]] = [:]

    private struct Part {
        /// How the layer is right now, and how it was before the change that is being made.
        var now: HiddenTiles
        var before: HiddenTiles
        /// Another version that somebody has asked for.
        var other: HiddenTiles?

        init(_ tiles: HiddenTiles) { (now, before) = (tiles, tiles) }
    }

    init(editor: Editor) { self.editor = editor }

    var isActive: Bool { isOn && (editor.mode == .model || editor.mode == .pixel) }

    // MARK: Switching

    var needs: LocalizedStringResource? { isOn || canBegin ? nil : "Everything selected" }

    /// Whether anything can be seen beside the selection.
    var canBegin: Bool {
        let modeling = editor.modeling!, selection = modeling.selection, project = editor.project
        guard !selection.isEmpty else { return false }
        func isSeen(_ layer: ModelLayer) -> Bool { layer.isVisible && !layer.mesh.isEmpty }
        let shown = shownLayers, owners = shownObjects
        for object in project.objects where !selection.objects.contains(object.id) && object.isVisible {
            if !owners.contains(object.id) ? object.layers.contains(where: isSeen) : object.layers.contains(where: { !shown.contains($0.id) && isSeen($0) }) { return true }
        }
        return !selection.isWhole && modeling.touchedTiles.count < editor.activeLayer?.mesh.faces.count ?? 0
    }

    /// The layers that the selection belongs to, with everything that follows them. Those of whole objects are not among them.
    private var shownLayers: Set<UUID> {
        let selection = editor.modeling.selection
        return selection.isWhole ? editor.project.family(of: selection.layers) : Set([editor.activeLayer?.id].compactMap(\.self))
    }

    /// The objects that something is selected in, or that are selected themselves.
    private var shownObjects: Set<UUID> {
        let selection = editor.modeling.selection
        return selection.isWhole ? selection.objects.union(editor.project.owners(of: selection.layers).map(\.id)) : [editor.project.activeObjectID]
    }

    func toggle() { if isOn { end() } else { begin() } }

    /// Hides a part of a layer that stands on its own, on top of what is hidden already.
    func hide(part number: Int, of id: UUID) {
        guard let layer = editor.project.object(ofLayer: id)?.layers.first(where: { $0.id == id }), case let pieces = editor.parts(of: layer), pieces.indices.contains(number) else { return }
        follow()
        var isHidden = isOn ? tiles(of: id, layer.mesh)?.isHidden ?? [] : []
        if isHidden.isEmpty { isHidden = layer.mesh.faces.map { _ in false } }
        for tile in pieces[number] { isHidden[tile] = true }
        known = History()
        hide(isHidden, of: layer)
        (isOn, version) = (true, version + 1)
    }

    /// Whether nothing can be seen of a part, although its layer is there.
    func hides(part number: Int, of layer: ModelLayer) -> Bool {
        guard version >= 0, case let isHidden = hiddenTiles(of: layer.id, layer.mesh), !isHidden.isEmpty, case let pieces = editor.parts(of: layer), pieces.indices.contains(number) else { return false }
        return pieces[number].allSatisfy { isHidden.indices.contains($0) && isHidden[$0] }
    }

    /// Lets only some tiles of a layer count, see `ModelingController.scope`.
    func hold(_ tiles: Set<Int>, of layer: ModelLayer) {
        end()
        hide(layer.mesh.faces.indices.map { !tiles.contains($0) }, of: layer)
        (isOn, version) = (!parts.isEmpty, version + 1)
    }

    /// The layer of which only some tiles count.
    var heldLayer: UUID? { version >= 0 && isActive ? parts.keys.first : nil }

    /// Hides everything that is not selected.
    func begin() {
        guard !isOn, canBegin else { return }
        let modeling = editor.modeling!, selection = modeling.selection, project = editor.project, owners = shownObjects
        objects = Set(project.objects.map(\.id)).subtracting(owners)
        layers = Set(project.objects.filter { owners.contains($0.id) && !selection.objects.contains($0.id) }.flatMap { $0.layers.map(\.id) }).subtracting(shownLayers)
        if !selection.isWhole, let layer = editor.activeLayer {
            let shown = modeling.touchedTiles
            hide(layer.mesh.faces.indices.map { !shown.contains($0) }, of: layer)
        }
        (isOn, version) = (true, version + 1)
    }

    func end() {
        guard isOn else { return }
        (objects, layers, parts, known, told) = ([], [], [:], History(), [:])
        (isOn, version) = (false, version + 1)
    }

    private func hide(_ isHidden: [Bool], of layer: ModelLayer) {
        parts[layer.id] = isHidden.contains(true) ? Part(HiddenTiles(layer.mesh, isHidden)) : nil
        known.set(isHidden, for: layer.mesh.revision)
    }

    /// Shows something that somebody has chosen, with everything in it. In modes that show everything there is no need for that.
    func show(_ item: Project.OutlineRow.Item) { if isActive { reveal(item) } }

    private func reveal(_ item: Project.OutlineRow.Item) {
        let project = editor.project
        func show(layer id: UUID) {
            layers.remove(id)
            parts[id] = nil
        }
        func show(object id: UUID) {
            objects.remove(id)
            for layer in project.objects.first(where: { $0.id == id })?.layers ?? [] { show(layer: layer.id) }
        }
        switch item {
        case .folder(let id): project.objects(inFolder: id).forEach(show(object:))
        case .object(let id): show(object: id)
        case .layer(let id):
            guard let object = project.object(ofLayer: id) else { return }
            open(object)
            for id in project.focusing(on: object.id).followers(ofLayer: id).union([id]) { show(layer: id) }
        case .part(let id, let number):
            guard let object = project.object(ofLayer: id), let layer = object.layers.first(where: { $0.id == id }), case let pieces = editor.parts(of: layer),
                  pieces.indices.contains(number) else { return }
            open(object)
            follow()
            guard var isHidden = layers.remove(id) == nil ? parts[id]?.now.isHidden : layer.mesh.faces.map({ _ in true }) else { return }
            for tile in pieces[number] where tile < isHidden.count { isHidden[tile] = false }
            // It stays in sight, also when people go back to a time when it was not.
            known = History()
            hide(isHidden, of: layer)
        }
        version += 1
        if !hidesAnything { end() }
    }

    /// Shows what is taken in hand as a whole. Hidden tiles of something that can be seen stay hidden.
    func reach(_ item: Project.OutlineRow.Item) {
        guard isOn else { return }
        switch item {
        case .object(let id): if objects.contains(id) { reveal(item) }
        case .layer(let id): if layers.contains(id) || editor.project.object(ofLayer: id).map({ objects.contains($0.id) }) ?? false { reveal(item) }
        case .folder, .part: break
        }
    }

    /// From now on, the layers of a hidden object are hidden one by one.
    private func open(_ object: SceneObject) { if objects.remove(object.id) != nil { layers.formUnion(object.layers.map(\.id)) } }

    private var hidesAnything: Bool {
        editor.project.objects.contains { object in
            object.isVisible && object.layers.contains { layer in
                layer.isVisible && !layer.mesh.isEmpty && (objects.contains(object.id) || layers.contains(layer.id) || parts[layer.id]?.now.isHidden.contains(true) == true)
            }
        }
    }

    /// Lets a hidden layer take in new tiles that can be seen. Only what it has already stays hidden.
    func makeRoom() {
        guard isOn, let layer = editor.activeLayer, hides(layer.id, of: editor.project.activeObjectID) else { return }
        open(editor.project.activeObject)
        layers.remove(layer.id)
        hide(layer.mesh.faces.map { _ in true }, of: layer)
        version += 1
    }

    // MARK: Looking

    func hides(_ layer: UUID, of object: UUID) -> Bool { isActive && (objects.contains(object) || layers.contains(layer)) }

    /// Whether nothing of an object is hidden, so that it can be taken as a whole.
    func showsAll(ofObject id: UUID) -> Bool {
        guard isActive else { return true }
        return !objects.contains(id) && editor.project.objects.first { $0.id == id }?.layers.allSatisfy { showsAll(ofLayer: $0.id) } ?? true
    }

    func showsAll(ofLayer id: UUID) -> Bool { !isActive || !layers.contains(id) && parts[id]?.now.isHidden.contains(true) != true }

    /// What can be seen of a layer. Everything, unless the layer or some of its tiles are hidden.
    func seen(_ layer: ModelLayer, of object: UUID? = nil) -> SeenMesh {
        guard isActive else { return SeenMesh(layer.mesh) }
        if hides(layer.id, of: object ?? editor.project.activeObjectID) { return SeenMesh(layer.mesh, hiding: layer.mesh.faces.map { _ in true }) }
        return tiles(of: layer.id, layer.mesh)?.seen ?? SeenMesh(layer.mesh)
    }

    /// For every tile of some version of a layer whether it is hidden. Empty when nothing is.
    func hiddenTiles(of id: UUID, _ mesh: Mesh) -> [Bool] { isActive ? tiles(of: id, mesh)?.isHidden ?? [] : [] }

    /// The project with nothing but what can be seen, for drawing it and for finding places in it. Its tiles have other numbers, unless
    /// layers with hidden tiles stay whole.
    func visible(_ project: Project, keepsLayersWhole: Bool = false) -> Project {
        guard version >= 0, isActive else { return project }
        follow()
        var result = project
        for object in project.objects.indices {
            let isHidden = objects.contains(project.objects[object].id)
            if isHidden { result.objects[object].isVisible = false }
            // The layers of the object in hand count wherever it is, and going through all others would only take time.
            guard !isHidden || project.objects[object].id == project.activeObjectID else { continue }
            for (index, layer) in project.objects[object].layers.enumerated() {
                if isHidden || layers.contains(layer.id) {
                    result.objects[object].layers[index].isVisible = false
                } else if !keepsLayersWhole, let tiles = tiles(of: layer.id, layer.mesh) {
                    result.objects[object].layers[index].mesh = tiles.seen.mesh
                }
            }
        }
        return result
    }

    // MARK: Following changes

    /// Finds hidden tiles again after a change. This has to happen after every single one, because several at once are hard to tell apart.
    func follow() {
        guard isOn, !parts.isEmpty else { return }
        let project = editor.project, past = editor.projectBeforeChange
        for (id, old) in parts {
            guard let now = project.mesh(ofLayer: id) else { continue }
            var part = old
            let before = past.mesh(ofLayer: id) ?? now
            if part.before.mesh.revision != before.revision { part.before = find(before, part) }
            if part.now.mesh.revision != now.revision { part.now = find(now, part) }
            if before.revision == now.revision, known[now.revision] == nil { known.set(part.now.isHidden, for: now.revision) }
            parts[id] = part
        }
        told = [:]
    }

    private func find(_ mesh: Mesh, _ part: Part) -> HiddenTiles {
        if let same = [part.now, part.before, part.other].lazy.compactMap(\.self).first(where: { $0.mesh.revision == mesh.revision }) { return same }
        if let isHidden = told[mesh.revision] ?? known[mesh.revision], isHidden.count == mesh.faces.count { return HiddenTiles(mesh, isHidden) }
        // A drag makes every step out of the mesh that it began with. What follows after it goes on with the last step.
        let first = part.before.following(mesh)
        guard first.missing > 0, part.now !== part.before else { return first.tiles }
        let second = part.now.following(mesh)
        return second.missing < first.missing ? second.tiles : first.tiles
    }

    private func tiles(of id: UUID, _ mesh: Mesh) -> HiddenTiles? {
        guard let part = parts[id] else { return nil }
        let tiles = find(mesh, part)
        if tiles !== part.now, tiles !== part.before { parts[id]!.other = tiles }
        return tiles
    }

    /// Tools that know what is hidden in a mesh say so before they show it.
    func tell(_ isHidden: [Bool], about mesh: Mesh) { if isOn { told[mesh.revision] = isHidden } }

    /// Shows tiles of the layer in hand that somebody has drawn once more the way they were.
    func keep(_ isHidden: [Bool]) {
        guard isOn, let layer = editor.activeLayer, isHidden.count == layer.mesh.faces.count, parts[layer.id] != nil else { return }
        known = History()
        hide(isHidden, of: layer)
        version += 1
    }

    /// Undo can go on with something that is hidden. What is in hand can always be seen, as long as there is anything to see.
    func validate() {
        guard isOn else { return }
        follow()
        if objects.contains(editor.project.activeObjectID) {
            let last = editor.activeLayerID.flatMap(editor.project.object(ofLayer:))
            if let next = ([last].compactMap(\.self) + editor.project.objects).first(where: { !objects.contains($0.id) }) { editor.document.project.activate(next.id) }
        }
        let object = editor.project.activeObject
        guard !objects.contains(object.id), editor.activeLayer.map({ layers.contains($0.id) }) ?? true else { return }
        if let next = object.layers.last(where: { !layers.contains($0.id) && !$0.isFolder }) { editor.activeLayerID = next.id }
    }
}

extension Editor {
    /// The project with nothing but what can be seen, see `Isolation`.
    var visibleProject: Project { isolation.visible(project) }

    /// How far everything at the top of the canvas gives way to the button that shows all again.
    var topInset: CGFloat { ShowAllButton.isShown(editor: self) ? ShowAllButton.height + 8 : 0 }
    /// Notes also give way to numbers that can be changed.
    var noteInset: CGFloat { mode == .model && modeling.showsAmounts ? 58 : 0 }
    /// In small windows panels give way as well, because there is no room beside them.
    var panelInset: CGFloat { isTight ? topInset + noteInset : 0 }
}

/// Hides everything but the selection, and shows it again.
struct IsolateButton: View {
    let isolation: Isolation

    var body: some View {
        BarButton(title: "Isolate", symbol: "eye.square", isOn: isolation.isOn) { isolation.toggle() }
            .needs(isolation.needs)
    }
}

/// What stays at the top of the canvas, unlike notes: the button that shows everything again, and numbers that can be changed.
struct TopBars: View {
    let editor: Editor

    var body: some View {
        VStack(spacing: 8) {
            if ShowAllButton.isShown(editor: editor) { ShowAllButton(isolation: editor.isolation).transition(.opacity) }
            if editor.mode == .model { AmountBar(modeling: editor.modeling) }
        }
        .animation(.easeOut(duration: 0.18), value: ShowAllButton.isShown(editor: editor))
    }
}

/// Brings back everything that is hidden. It stands over the canvas for as long as something is, so that nobody wonders where the model has gone.
struct ShowAllButton: View {
    let isolation: Isolation

    static let height: CGFloat = 44

    /// The flat sheet has nothing to hide.
    static func isShown(editor: Editor) -> Bool { editor.isolation.isActive && (editor.mode == .model || editor.pixels.paintsOnModel) }

    var body: some View {
        Button { isolation.end() } label: {
            HStack(spacing: 7) {
                Image(systemName: "eye").foregroundStyle(.tint)
                Text("Show All")
            }
            .font(.callout.weight(.medium))
            .padding(.horizontal, 18)
            .frame(height: Self.height)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .capsule)
        .coversCanvas()
        .hoverEffect(.highlight)
        .keyboardShortcut(.escape, modifiers: [])
    }
}
