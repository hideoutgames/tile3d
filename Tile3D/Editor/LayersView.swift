import SwiftUI
import UniformTypeIdentifiers

/// The scene as an outline that can stay open while people work: layers and folders, below each of them what is inside, and below a layer the
/// parts that stand on their own. It fills the space it is given.
///
/// The last 44 points of the header belong to the button that closes the panel around it.
struct LayersView: View {
    let editor: Editor
    /// How many rows there are, for the panel around the list.
    @Binding var count: Int
    @State private var list: OutlineState

    init(editor: Editor, count: Binding<Int> = .constant(0)) {
        self.editor = editor
        _count = count
        _list = State(initialValue: OutlineState(editor.project))
    }

    var body: some View {
        let rows = rows
        VStack(spacing: 0) {
            OutlineHeader(editor: editor, list: list)
            OutlineList(editor: editor, list: list, rows: rows, active: editor.markedRow)
                .mask {
                    // Rows fade out where there is more to scroll to.
                    VStack(spacing: 0) {
                        LinearGradient(colors: [.black.opacity(list.isAtTop ? 1 : 0), .black], startPoint: .top, endPoint: .bottom).frame(height: 14)
                        Rectangle()
                        LinearGradient(colors: [.black, .black.opacity(list.isAtEnd ? 1 : 0)], startPoint: .top, endPoint: .bottom).frame(height: 20)
                    }
                }
            SceneExtras(editor: editor, list: list, rowsAbove: rows.count)
        }
        .frame(minWidth: 220, idealWidth: Metrics.panelWidth, minHeight: 140, idealHeight: 400)
        .onChange(of: rows.count, initial: true) { count = rows.count }
        .onChange(of: editor.project.activeObjectID) { list.open(editor.project.activeObjectID, in: editor.project) }
    }

    private var rows: [Project.OutlineRow] {
        editor.project.outline(folded: list.folded(in: editor.project), sharedLinks: editor.sharedLinks, openParts: list.openParts) { editor.parts(of: $0).count }
    }
}

/// What only the list has to know.
@Observable
final class OutlineState {
    /// The layer, object or folder whose name is being edited.
    var renaming: UUID?
    /// Objects that somebody wants to see the inside of.
    private var unfoldedObjects: Set<UUID> = []
    /// Layers and folders that hide what is inside of them.
    private var folded: Set<UUID> = []
    /// Layers that show their parts.
    private(set) var openParts: Set<UUID> = []
    /// The object that only shows what is inside because it is in hand. The next one takes its place, which keeps big scenes short.
    private var opened: UUID?
    var canPaste: Bool { [.objects, .layers].contains(ClipboardWatch.shared.content) }
    @ObservationIgnored weak var fingers: TwoFingerTap?
    /// Whether what comes down on a button is one of several fingers, which are meant for the row.
    var hasSeveralFingers: Bool { fingers?.hasSeveral ?? false }
    var isAtTop = true
    var isAtEnd = true

    init(_ project: Project) { opened = project.activeObjectID }

    /// Everything that hides what is inside of it.
    func folded(in project: Project) -> Set<UUID> {
        folded.union(project.objects.map(\.id).filter { !isUnfolded($0) })
    }

    private func isUnfolded(_ object: UUID) -> Bool { object == opened || unfoldedObjects.contains(object) }

    /// Layers with others attached to them show those from the start, and their parts only when somebody opens them.
    func isFolded(_ row: Project.OutlineRow) -> Bool {
        switch row.item {
        case .object(let id): if let layer = row.layer, !row.hasChildren { !openParts.contains(layer) } else { !isUnfolded(id) }
        case .folder(let id): folded.contains(id)
        case .layer(let id): row.hasChildren ? folded.contains(id) : !openParts.contains(id)
        case .part: false
        }
    }

    /// Shows what is inside of an object, wherever it is.
    func open(_ object: UUID, in project: Project) {
        opened = object
        var next = project.objects.first { $0.id == object }?.folder, seen: Set<UUID> = []
        while let id = next, seen.insert(id).inserted {
            folded.remove(id)
            next = project.folder(id)?.parent
        }
    }

    func setFolded(_ isFolded: Bool, _ row: Project.OutlineRow) {
        switch row.item {
        case .object(let id):
            // The one in hand still has to know how many parts there are.
            if id == opened, row.hasChildren { opened = nil }
            if isFolded { unfoldedObjects.remove(id) } else { unfoldedObjects.insert(id) }
            guard let layer = row.layer else { return }
            folded.remove(layer)
            if isFolded { openParts.remove(layer) } else { openParts.insert(layer) }
        case .folder(let id): if isFolded { folded.insert(id) } else { folded.remove(id) }
        case .layer(let id):
            if isFolded { folded.insert(id) } else { folded.remove(id) }
            if isFolded { openParts.remove(id) } else { openParts.insert(id) }
        case .part: break
        }
    }
}

private struct OutlineHeader: View {
    let editor: Editor
    let list: OutlineState
    @State private var isImporting = false
    @State private var isCarving = false
    @State private var isInStudio = false

    var body: some View {
        HStack(spacing: 0) {
            Text("Scene")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
                .padding(.leading, 18)
            Spacer()
            Menu {
                Button("New Layer", systemImage: "square.3.layers.3d") { editor.addLayer(inFolder: editor.heldFolder) }
                if CanvasSettings.shared.showsLevels {
                    Button("New Level", systemImage: "map") {
                        editor.mode = .level
                        editor.levels.addLevel()
                    }
                }
                Button("Import", systemImage: "square.and.arrow.down") { isImporting = true }
                Button("From Views", systemImage: "square.split.bottomrightquarter") { isCarving = true }
                if CanvasSettings.shared.showsImportStudio { Button("Import Studio", systemImage: "puzzlepiece.extension") { isInStudio = true } }
                Section {
                    // A folder is of no use before it has a name, so that comes first.
                    Button("New Folder", systemImage: "folder") {
                        list.renaming = editor.addEmptyFolder()
                    }
                }
                Section {
                    MenuItem(title: "Collision", symbol: "cube.transparent", needs: editor.project.activeObject.isEmpty ? .layerIsEmpty : nil) {
                        editor.addCollision(to: editor.project.activeObjectID)
                    }
                    Button("Empty Collision", systemImage: "square.dashed") { editor.addCollision(nil, to: editor.project.activeObjectID) }
                }
                Section { MenuItem(title: "Light", symbol: "lightbulb", needs: editor.lights.canShow ? nil : "Only available in the 3D view") { editor.lights.add() } }
                if list.canPaste { Button("Paste", systemImage: "document.on.clipboard") { editor.pasteWhole() } }
            } label: {
                Image(systemName: "plus")
                    .font(.body.weight(.medium))
                    .frame(width: 44, height: 46)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .menuOrder(.fixed)
            .hoverEffect(.highlight)
            .accessibilityLabel("Add")
        }
        .padding(.trailing, 44)
        .frame(height: 46)
        .fileImporter(isPresented: $isImporting, allowedContentTypes: ModelDrop.choices, allowsMultipleSelection: true) { result in
            do { editor.place(try result.get()) } catch { LibraryImport.shared.add(.failure(error)) }
        }
        .sheet(isPresented: $isCarving) { FromViewsView(editor: editor) }
        .fullScreenCover(isPresented: $isInStudio) {
            ImportStudioView(sheets: editor.project.sheets, sheetID: editor.activeSheet?.id, pixelsPerUnit: editor.project.pixelsPerUnit) { project, name in editor.place([ImportedModel(name: name, project: project)]) }
        }
    }
}

// MARK: Rows

struct OutlineCell: View {
    let editor: Editor
    let list: OutlineState
    let row: Project.OutlineRow
    /// A layer hovers over this one and would go inside.
    let isTarget: Bool
    /// What a tap on the row does.
    let tap: () -> Void

    static let height: CGFloat = 44
    static let indent: CGFloat = 16

    static func inset(depth: Int) -> CGFloat { 10 + CGFloat(min(depth, 5)) * indent }

    var body: some View {
        switch row.item {
        case .folder(let id):
            if let folder = editor.project.folder(id) { folderRow(folder) }
        case .object(let id):
            if let index = editor.project.objectIndex(id) { objectRow(editor.project.objects[index]) }
        case .layer(let id):
            if let layer = editor.project.object(ofLayer: id)?.layers.first(where: { $0.id == id }) { layerRow(layer) }
        case .part(let id, let number):
            if let layer = editor.project.object(ofLayer: id)?.layers.first(where: { $0.id == id }) { partRow(layer, number) }
        }
    }

    private func folderRow(_ folder: SceneFolder) -> some View {
        let isActive = editor.heldFolder == folder.id, isVisible = editor.isFolderVisible(folder.id)
        return content(isVisible: isVisible, isActive: isActive || editor.isFolderMarked(folder.id)) {
            FolderPicture(isActive: isActive)
        } name: {
            name(folder.name, isStrong: true, isVisible: isVisible)
        } options: {
            if editor.isFolderLocked(folder.id) { unlock(editor.things(of: row)) }
            if isActive, !isRenaming { options("Folder Options") { OutlineFolderMenu(editor: editor, list: list, row: row) } }
        } toggle: {
            editor.toggleFolder(folder.id)
        }
        .accessibilityLabel(folder.name)
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }

    private var isRenaming: Bool { list.renaming == row.item.id }

    private func name(_ name: String, isStrong: Bool, isVisible: Bool) -> some View {
        OutlineName(editor: editor, list: list, id: row.item.id, name: name, isStrong: isStrong, isVisible: isVisible) { editor.rename(row.item, $0) }
    }

    private func unlock(_ things: ModelSelection) -> some View {
        button("Unlock", "lock.fill", size: .caption, width: 26) { editor.setLocked(false, things) }.foregroundStyle(.secondary)
    }

    /// One of several parts of a layer. It has no name of its own, because nobody can say which one it is after the next change.
    private func partRow(_ layer: ModelLayer, _ number: Int) -> some View {
        let isActive = editor.isPartMarked(number, of: layer), name = layer.isCollision ? "Shape \(number + 1)" : "Part \(number + 1)" as LocalizedStringResource
        // Other modes always show all of them.
        let canHide = editor.mode == .model || editor.mode == .pixel, isVisible = layer.isVisible && !(canHide && editor.isolation.hides(part: number, of: layer))
        return content(isVisible: isVisible, isActive: isActive, picture: { PartPicture(editor: editor, layer: layer, number: number) }, name: {
            Text(name).font(.callout).fontWeight(isActive ? .semibold : .regular).foregroundStyle(isVisible ? .primary : .secondary)
                .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
        }, options: {
            if isActive { options("Part Options") { OutlinePartMenu(editor: editor, layer: layer, number: number) } }
        }, toggle: canHide ? { editor.togglePart(number, of: layer) } : nil)
        .accessibilityLabel(Text(name))
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }

    /// Something that stands on its own: a layer, or a folder with several that belong together.
    private func objectRow(_ object: SceneObject) -> some View {
        let layer = object.onlyLayer, isInHand = object.id == editor.project.activeObjectID && editor.emptyFolderInHand == nil, isActive = layer.map(isActive) ?? false || editor.isMarked(row)
        let isVisible = row.together.isEmpty ? object.isShown : editor.isAnyVisible(Set(row.together))
        return content(isVisible: isVisible, isActive: isActive) {
            if let layer, layer.isFolder || layer.isCollision {
                picture(of: layer, isInHand: isInHand)
            } else {
                OutlinePicture(layers: object.layers.filter(\.isShown).map { $0.finished(pixel: editor.project.pixelLength) }, sheets: editor.project.sheets, isActive: isInHand)
                    .overlay(alignment: .bottomTrailing) { if layer == nil { RowSign(symbol: "folder.fill") } else if let symbol = layer?.sign { RowSign(symbol: symbol) } }
            }
        } name: {
            name(object.name, isStrong: isActive || layer?.isFolder != false, isVisible: isVisible)
        } options: {
            if layer?.isLocked ?? object.isLocked { unlock(editor.things(of: row)) }
            if row.copies > 1, let link = object.link { linkMenu(link.group, folder: object.folder) }
            if isInHand || isActive, !isRenaming { options(layer?.isFolder == false ? "Layer Options" : "Folder Options") { OutlineMenu(editor: editor, list: list, row: row) } }
        } toggle: {
            editor.toggleObjects(Set(row.members))
        }
        .accessibilityLabel(object.name)
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }

    /// Whether a layer is in hand. With one of its parts in hand, the row of that part is marked instead, as long as it is there.
    private func isActive(_ layer: ModelLayer) -> Bool { editor.isMarked(layer.id) && (!list.openParts.contains(layer.id) || !editor.hasMarkedPart(layer)) }

    @ViewBuilder private func picture(of layer: ModelLayer, isInHand: Bool = false) -> some View {
        if layer.isFolder {
            FolderPicture(isActive: isInHand)
        } else if let collision = layer.collision {
            Image(systemName: "cube.transparent")
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(Color(uiColor: collision.hue.uiColor))
                .frame(width: 32, height: 32)
                .background(Color(uiColor: collision.hue.uiColor).opacity(0.14), in: .rect(cornerRadius: 9))
        } else {
            OutlinePicture(layers: [layer.finished(pixel: editor.project.pixelLength)], sheets: editor.project.sheets)
                .overlay(alignment: .bottomTrailing) { if let symbol = layer.sign { RowSign(symbol: symbol) } }
        }
    }

    private func layerRow(_ layer: ModelLayer) -> some View {
        let isActive = isActive(layer)
        return content(isVisible: layer.isVisible, isActive: isActive) {
            picture(of: layer)
        } name: {
            name(layer.name, isStrong: isActive || layer.isFolder, isVisible: layer.isVisible)
        } options: {
            if layer.isLocked { unlock(editor.things(of: row)) }
            if isActive, !isRenaming { options(layer.isFolder ? "Folder Options" : "Layer Options") { OutlineMenu(editor: editor, list: list, row: row) } }
        } toggle: {
            editor.toggleLayer(layer.id)
        }
        .accessibilityLabel(layer.name)
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }

    private func content(
        isVisible: Bool, isActive: Bool, @ViewBuilder picture: () -> some View, @ViewBuilder name: () -> some View, @ViewBuilder options: () -> some View,
        toggle: (() -> Void)? = nil
    ) -> some View {
        HStack(spacing: 0) {
            picture()
                .opacity(isVisible ? 1 : 0.4)
                .overlay { rowArea(width: 32) }
                .overlay(alignment: .leading) { if row.hasChildren || row.parts > 1 { foldButton.offset(x: -20) } }
                .padding(.trailing, 9)
            // This is where the row in hand has its menu.
            name().overlay(alignment: .trailing) { if !isActive, toggle != nil { rowArea(width: 30) } }
            options()
            if let toggle {
                button(isVisible ? "Hide" : "Show", isVisible ? "eye" : "eye.slash", size: .callout, width: 36) {
                    if !isVisible, !isPart { editor.isolation.show(row.item) }
                    toggle()
                }
                    .foregroundStyle(isVisible ? .secondary : .tertiary)
            } else {
                Color.clear.frame(width: 36, height: 1)
            }
        }
        .padding(.leading, Self.inset(depth: row.depth) + 7)
        .padding(.trailing, 4)
        .frame(height: Self.height)
        .background {
            RoundedRectangle(cornerRadius: 14)
                .fill(isActive ? AnyShapeStyle(.tint.opacity(0.16)) : AnyShapeStyle(.clear))
                .strokeBorder(isTarget ? AnyShapeStyle(.tint) : AnyShapeStyle(.clear), lineWidth: 2)
                .padding(.vertical, 1)
        }
        .padding(.horizontal, 6)
        .contentShape(.rect)
        .accessibilityElement(children: .contain)
        .accessibilityActions { if editor.selectsRows { Button(isActive ? "Remove from Selection" : "Add to Selection") { editor.toggleRow(row) } } }
    }

    private var isPart: Bool { if case .part = row.item { true } else { false } }

    /// A part of the row beside a button. The system also gives a button the fingers that come down close to it, and those are meant for the row.
    private func rowArea(width: CGFloat) -> some View {
        Color.clear.frame(width: width, height: Self.height).contentShape(.rect).onTapGesture(perform: tap).accessibilityHidden(true)
    }

    /// Shows that an object has linked copies, and what can be done about them. Those of the one in hand stand out, because they change with it.
    private func linkMenu(_ group: UUID, folder: UUID?) -> some View {
        let isFamily = editor.project.activeObject.link?.group == group, isShared = editor.sharedLinks.contains(group)
        return Menu {
            LinkItems(editor: editor, objects: Set(row.members))
            if editor.project.objects.count(where: { $0.link?.group == group && $0.folder == folder }) > 1 {
                Section {
                    Button(isShared ? "Show Every Copy" : "Show as One Row", systemImage: isShared ? "list.bullet" : "rectangle.compress.vertical") {
                        withAnimation(.snappy(duration: 0.2)) { editor.sharedLinks.formSymmetricDifference([group]) }
                    }
                }
            }
        } label: {
            HStack(spacing: 3) {
                Image(systemName: "link").font(.system(size: 10, weight: .bold))
                if !row.together.isEmpty { Text(row.together.count, format: .number).font(.caption.weight(.semibold).monospacedDigit()).transition(.identity) }
            }
            // The list refreshes a row in the middle of an animation of its own, and whatever fades in then stays invisible.
            .transaction { $0.animation = nil }
            .foregroundStyle(isFamily ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
            .padding(.horizontal, 7)
            .frame(height: 20)
            .background(isFamily ? AnyShapeStyle(.tint.opacity(0.16)) : AnyShapeStyle(.quaternary.opacity(0.6)), in: .capsule)
            .padding(.horizontal, 3)
            .frame(height: Self.height)
            .contentShape(.rect)
        }
        .menuOrder(.fixed)
        .buttonStyle(.plain)
        // The list refreshes a row in the middle of an animation of its own. A sign that fades in then stays invisible.
        .transition(.identity)
        .accessibilityLabel("Linked Copies")
        .accessibilityValue(Text(row.copies, format: .number))
    }

    private var foldButton: some View {
        let isFolded = list.isFolded(row)
        return Button {
            guard !list.hasSeveralFingers else { return }
            withAnimation(.snappy(duration: 0.2)) { list.setFolded(!isFolded, row) }
        } label: {
            Image(systemName: "chevron.right")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(.secondary)
                .rotationEffect(.degrees(isFolded ? 0 : 90))
                .frame(width: 22, height: Self.height)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isFolded ? "Unfold" : "Fold")
    }

    private func options(_ title: LocalizedStringKey, @ViewBuilder menu: () -> some View) -> some View {
        Menu(content: menu) { symbol("ellipsis", .callout, width: 30) }
            .menuOrder(.fixed)
            .buttonStyle(.plain)
            .accessibilityLabel(title)
    }

    private func button(_ title: LocalizedStringKey, _ name: String, size: Font, width: CGFloat, action: @escaping () -> Void) -> some View {
        Button { if !list.hasSeveralFingers { action() } } label: { symbol(name, size, width: width) }
            .buttonStyle(.plain)
            .accessibilityLabel(title)
    }

    private func symbol(_ name: String, _ size: Font, width: CGFloat) -> some View {
        Image(systemName: name)
            .font(size)
            .contentTransition(.symbolEffect(.replace))
            .frame(width: width, height: Self.height)
            .contentShape(.rect)
    }
}

/// The name, which turns into a text field in place.
struct OutlineName: View {
    let editor: Editor
    let list: OutlineState
    let id: UUID
    let name: String
    let isStrong: Bool
    let isVisible: Bool
    let rename: (String) -> Void
    @State private var text = ""
    @State private var selection: TextSelection?
    @FocusState private var isFocused: Bool

    var body: some View {
        Group {
            if list.renaming == id {
                TextField("Name", text: $text, selection: $selection)
                    .focused($isFocused)
                    .submitLabel(.done)
                    .onSubmit(finish)
                    .onAppear {
                        text = name
                        isFocused = true
                    }
                    .onChange(of: isFocused) {
                        guard isFocused else { return finish() }
                        // The first letter replaces the old name.
                        selection = TextSelection(range: text.startIndex..<text.endIndex)
                        editor.finishTyping = finish
                    }
            } else {
                Text(name)
                    .fontWeight(isStrong ? .semibold : .regular)
                    .foregroundStyle(isVisible ? .primary : .secondary)
                    .lineLimit(1)
            }
        }
        .font(.callout)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func finish() {
        guard list.renaming == id else { return }
        (list.renaming, editor.finishTyping) = (nil, nil)
        let next = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !next.isEmpty, next != name { rename(next) }
    }
}

/// A small picture of some layers. Waits until nobody is drawing before it is made again.
struct OutlinePicture: View {
    let layers: [ModelLayer]
    let sheets: [Sheet]
    /// Marks the object in hand.
    var isActive = false
    @State private var image: Image?

    var body: some View {
        RoundedRectangle(cornerRadius: 9)
            .fill(.fill.tertiary)
            .strokeBorder(isActive ? AnyShapeStyle(.tint) : AnyShapeStyle(.clear), lineWidth: 1.5)
            .overlay { image?.resizable().scaledToFit().padding(1.5) }
            .frame(width: 32, height: 32)
            .task(id: layers.map(\.mesh.revision) as [AnyHashable] + sheets.flatMap(\.contentKey)) {
                if image != nil { try? await Task.sleep(for: .milliseconds(400)) }
                guard !Task.isCancelled else { return }
                image = Self.picture(of: layers, sheets: sheets)
            }
            .accessibilityHidden(true)
    }

    static func picture(of layers: [ModelLayer], sheets: [Sheet]) -> Image? {
        guard layers.contains(where: { !$0.mesh.isEmpty }) else { return nil }
        let shown = layers.map { layer in
            var layer = layer
            layer.isVisible = true
            return layer
        }
        return Renderer.thumbnail(of: Project(layers: shown, sheets: sheets, palette: []), size: 80).map { Image(decorative: $0.cgImage, scale: 2) }
    }
}

private struct FolderPicture: View {
    /// Marks the folder in hand.
    var isActive = false

    var body: some View {
        Image(systemName: "folder.fill")
            .font(.system(size: 15, weight: .medium))
            .foregroundStyle(.tint)
            .frame(width: 32, height: 32)
            .background(.tint.opacity(0.14), in: .rect(cornerRadius: 9))
            .overlay { if isActive { RoundedRectangle(cornerRadius: 9).strokeBorder(.tint, lineWidth: 1.5) } }
            .accessibilityHidden(true)
    }
}

private extension ModelLayer {
    /// What makes the layer different from one with ordinary tiles.
    var sign: String? { shape?.solid.kind.symbol ?? (texture == nil ? nil : Unwrapping.symbol) }
}

/// Tells more about a picture: it shows everything in a folder, a shape that still has its handles, or a layer with a texture of its own.
private struct RowSign: View {
    let symbol: String

    var body: some View {
        Image(systemName: symbol)
            .symbolVariant(.fill)
            .font(.system(size: 8, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: 16, height: 16)
            .background(.tint, in: .circle)
            .offset(x: 4, y: 3)
            .accessibilityHidden(true)
    }
}

/// A small picture of one part. Most changes happen somewhere else in the layer, and then it stays the same.
private struct PartPicture: View {
    let editor: Editor
    let layer: ModelLayer
    let number: Int
    @State private var image: Image?
    @State private var shown: Int?

    var body: some View {
        RoundedRectangle(cornerRadius: 9)
            .fill(.fill.tertiary)
            .overlay { image?.resizable().scaledToFit().padding(1.5) }
            .frame(width: 32, height: 32)
            .task(id: [layer.mesh.revision, number] as [AnyHashable] + editor.project.sheets.flatMap(\.contentKey)) {
                if image != nil { try? await Task.sleep(for: .milliseconds(400)) }
                let parts = editor.parts(of: layer)
                guard !Task.isCancelled, parts.indices.contains(number) else { return }
                var part = layer
                (part.mesh, part.collision) = (layer.mesh.extracting(parts[number]), nil)
                var hasher = Hasher()
                for vertex in part.mesh.vertices { hasher.combine(vertex.position) }
                for face in part.mesh.faces { hasher.combine(face.uv) }
                hasher.combine(editor.project.sheets.flatMap(\.contentKey))
                let key = hasher.finalize()
                guard key != shown else { return }
                (image, shown) = (OutlinePicture.picture(of: [part], sheets: editor.project.sheets), key)
            }
            .accessibilityHidden(true)
    }
}

/// One layer in a list of pixel layers.
struct LayerRow: View {
    static let height: CGFloat = 46

    let name: String
    let isActive: Bool
    let isVisible: Bool
    let isLocked: Bool
    let toggleVisibility: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Text(name)
                .fontWeight(isActive ? .semibold : .regular)
                .foregroundStyle(isActive ? AnyShapeStyle(.tint) : isVisible ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                .lineLimit(1)
            Spacer()
            if isLocked {
                Image(systemName: "lock.fill").font(.footnote).foregroundStyle(.secondary).accessibilityLabel("Locked")
            }
            Button(action: toggleVisibility) {
                Image(systemName: isVisible ? "eye" : "eye.slash")
                    .foregroundStyle(isVisible ? .secondary : .tertiary)
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 36, height: 36)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isVisible ? "Hide" : "Show")
        }
        .frame(height: LayerRow.height)
        .listRowInsets(EdgeInsets(top: 0, leading: 20, bottom: 0, trailing: 14))
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }
}
