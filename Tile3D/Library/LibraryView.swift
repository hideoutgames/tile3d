import SwiftUI

/// The panel with objects that people have saved, for any of their projects. Tap one to place it, or pull it out to where it belongs.
///
/// It fills the size it is given. The last 44 points of its header stay free for the button that closes the panel.
struct LibraryView: View {
    let editor: Editor
    var shelf = Shelf.objects
    var importer = LibraryImport.shared
    /// The same as in the main menu, where it can be changed.
    @AppStorage("library.order") private var order = ProjectOrder.date
    @State private var search = ""
    @State private var isSearching = false
    @State private var isImporting = false
    @State private var pulled: PulledObject?
    @State private var size = CGSize.zero
    @FocusState private var isSearchFocused: Bool
    /// Leads to something in here and back. Nil when this is not in a window of the app.
    @Environment(ProjectWindow.self) private var window: ProjectWindow?

    private var shown: [ProjectItem] {
        let words = search.split(separator: " "), all = shelf.items(in: order)
        return words.isEmpty ? all : all.filter { item in words.allSatisfy { item.name.localizedStandardContains($0) } }
    }

    /// How tall the panel has to be to show everything, for a panel with three pictures in a row.
    static func height(for count: Int) -> CGFloat { CGFloat((count + 2) / 3) * 86 + 50 }

    var body: some View {
        VStack(spacing: 0) {
            header
                .padding(.leading, 16)
                .padding(.trailing, 44)
                .frame(height: 46)
            ScrollViewReader { scroller in
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 62, maximum: 110), spacing: 10)], spacing: 10) {
                        ForEach(shown) { item in
                            LibraryCard(item: item, shelf: shelf, isPulled: pulled?.item == item) { place(item) } pull: { move(item, $0) } drop: { drop(at: $0) }
                                .onAppear { shelf.preparePictures(after: item, in: shown) }
                                .shelfMenu(item, in: shelf) { editor.problem = $0 } actions: {
                                    if let window { Button("Edit", systemImage: "square.and.pencil") { window.visit(item) } }
                                    if !shelf.isEmpty(item) { Button("Paint with It", systemImage: "tree") { paint(with: item) } }
                                }
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.bottom, 14)
                    .animation(.snappy(duration: 0.25), value: shelf.items)
                }
                .scrollBounceBehavior(.basedOnSize)
                .followsImport(importer, scroller) { search = "" }
            }
            .overlay {
                if shelf.items.isEmpty {
                    invitation
                } else if shown.isEmpty {
                    Image(systemName: "magnifyingglass").font(.title2).foregroundStyle(.tertiary).accessibilityLabel("No Results")
                }
            }
        }
        .coordinateSpace(.named(PulledObject.space))
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
        .overlay { pulledPicture }
        .task { await shelf.reload() }
        .onChange(of: importer.note) { editor.tellAbout(importer.note) }
        .fileImporter(isPresented: $isImporting, allowedContentTypes: ModelDrop.choices, allowsMultipleSelection: true, onCompletion: importer.add)
    }

    // MARK: Header

    @ViewBuilder private var header: some View {
        if isSearching {
            HStack(spacing: 4) {
                TextField("Search", text: $search)
                    .focused($isSearchFocused)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                headerButton("End Search", "xmark.circle.fill") {
                    search = ""
                    isSearching = false
                }
                .foregroundStyle(.secondary)
            }
        } else {
            HStack(spacing: 0) {
                Text("Library").font(.headline).lineLimit(1).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                if importer.isSlow { ImportRing(importer: importer).transition(.opacity) }
                // An empty library has its own buttons.
                if !shelf.items.isEmpty {
                    headerButton("Search", "magnifyingglass") {
                        isSearching = true
                        isSearchFocused = true
                    }
                    Menu("Add", systemImage: "plus") {
                        saveButtons
                        Section { importButton }
                    }
                    .menuOrder(.fixed)
                    .labelStyle(.iconOnly)
                    .font(.system(size: 15, weight: .semibold))
                    .buttonStyle(.borderless)
                    .frame(width: 38, height: 44)
                    .contentShape(.rect)
                }
            }
        }
    }

    private func headerButton(_ title: LocalizedStringKey, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(title, systemImage: symbol, action: action)
            .labelStyle(.iconOnly)
            .font(.system(size: 15, weight: .semibold))
            .buttonStyle(.borderless)
            .frame(width: 38, height: 44)
            .contentShape(.rect)
    }

    /// Save the object that is being edited, or only the tiles of it that are selected.
    @ViewBuilder private var saveButtons: some View {
        let object = editor.project.activeObject
        if let folder = editor.folderToBind.flatMap(editor.project.folder) {
            Button("Save \(folder.name)", systemImage: "folder") { editor.saveToLibrary(.folder(folder.id)) }
        } else if !object.isEmpty {
            Button("Save \(object.name)", systemImage: "square.3.layers.3d") { editor.saveToLibrary(object.id) }
        }
        if !editor.modeling.selection.faces.isEmpty, !editor.modeling.editsCollision { Button("Save Selection", systemImage: "square.dashed") { editor.saveSelectionToLibrary() } }
    }

    private var importButton: some View {
        Button("Import", systemImage: "square.and.arrow.down") { isImporting = true }
    }

    /// Tells what the library is for, and offers to put something in.
    private var invitation: some View {
        VStack(spacing: 14) {
            Text("Keep 3D models here to use them in any project.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 190)
            VStack(spacing: 8) {
                saveButtons
                importButton
            }
            .lineLimit(1)
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .buttonSizing(.flexible)
            .frame(maxWidth: 170)
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 16)
    }

    // MARK: Objects

    private func place(_ item: ProjectItem) {
        Task { do { try await editor.place(ProjectPackage.load(item.url), name: item.name) } catch { tell(error) } }
    }

    private func paint(with item: ProjectItem) {
        Task { do { try await editor.modeling.paint(with: item) } catch { tell(error) } }
    }

    private func tell(_ error: any Error) { editor.problem = Editor.Problem(title: "The model can’t be opened.", error) }

    /// Shows the picture under the finger on the panel, and the object itself everywhere else.
    @ViewBuilder private var pulledPicture: some View {
        if let pulled {
            SavedPicture(item: pulled.item, in: shelf)
                .frame(width: 84, height: 84)
                .position(pulled.touch.inPanel)
                .opacity(editor.placing == nil ? 1 : 0)
                .animation(.easeOut(duration: 0.15), value: editor.placing == nil)
                .allowsHitTesting(false)
        }
    }

    private func move(_ item: ProjectItem, _ touch: PullTouch) {
        if pulled?.item != item {
            // Large objects take a moment, and the finger is already on its way.
            let loading = Task { try await ProjectPackage.load(item.url) }
            pulled = PulledObject(item: item, loading: loading, touch: touch)
            Task {
                guard let object = try? await loading.value, pulled?.loading == loading else { return }
                pulled?.object = object
                showPulled()
            }
        }
        pulled?.touch = touch
        showPulled()
    }

    private func showPulled() {
        guard let pulled, let object = pulled.object, !CGRect(origin: .zero, size: size).contains(pulled.touch.inPanel) else { return editor.placing = nil }
        editor.placing = editor.preview(of: object, along: editor.ray(throughWindow: pulled.touch.inWindow))
    }

    private func drop(at touch: PullTouch?) {
        guard let pulled else { return }
        (self.pulled, editor.placing) = (nil, nil)
        guard let touch, !CGRect(origin: .zero, size: size).contains(touch.inPanel) else { return }
        let ray = editor.ray(throughWindow: touch.inWindow)
        if let object = pulled.object { return editor.place(object, name: pulled.item.name, along: ray) }
        Task { do { try await editor.place(pulled.loading.value, name: pulled.item.name, along: ray) } catch { tell(error) } }
    }
}

/// An object on its way from the panel to the canvas.
private struct PulledObject {
    static let space = "library"

    var item: ProjectItem
    var loading: Task<Project, any Error>
    var object: Project?
    var touch: PullTouch
}

private struct PullTouch {
    var inPanel: CGPoint
    var inWindow: CGPoint
}

private struct LibraryCard: View {
    let item: ProjectItem
    let shelf: ProjectStore
    let isPulled: Bool
    let place: () -> Void
    let pull: (PullTouch) -> Void
    let drop: (PullTouch?) -> Void

    var body: some View {
        Button(action: place) {
            Backdrop()
                .overlay { SavedPicture(item: item, in: shelf) }
                .aspectRatio(1, contentMode: .fit)
                .clipShape(.rect(cornerRadius: 15))
                .overlay { RoundedRectangle(cornerRadius: 15).strokeBorder(Backdrop.edge) }
                .contentShape([.interaction, .contextMenuPreview], .rect(cornerRadius: 15))
        }
        .buttonStyle(CardButtonStyle())
        .opacity(isPulled ? 0.35 : 1)
        .gesture(PullGesture(moved: pull, ended: drop))
        .help(item.name)
        .accessibilityLabel(item.name)
    }
}

/// Starts with a sideways drag, so that up and down still scroll the panel.
private struct PullGesture: UIGestureRecognizerRepresentable {
    let moved: (PullTouch) -> Void
    let ended: (PullTouch?) -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let pan = gestureRecognizer as? UIPanGestureRecognizer else { return false }
            let way = pan.translation(in: pan.view)
            return abs(way.x) > abs(way.y)
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let recognizer = UIPanGestureRecognizer()
        recognizer.maximumNumberOfTouches = 1
        recognizer.delegate = context.coordinator
        return recognizer
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        let touch = PullTouch(inPanel: context.converter.location(in: .named(PulledObject.space)), inWindow: context.converter.location(in: .global))
        switch recognizer.state {
        case .began, .changed: moved(touch)
        case .ended: ended(touch)
        default: ended(nil)
        }
    }
}

extension View {
    /// What can be done with a saved item in this place, and then rename, share and delete. The item may be gone when something fails, so
    /// others have to tell about that.
    func shelfMenu(
        _ item: ProjectItem, in shelf: ProjectStore, failed: @escaping (Editor.Problem) -> Void, @ViewBuilder actions: () -> some View = { EmptyView() }
    ) -> some View { modifier(ShelfMenu(item: item, shelf: shelf, failed: failed, actions: actions())) }
}

private struct ShelfMenu<Actions: View>: ViewModifier {
    let item: ProjectItem
    let shelf: ProjectStore
    let failed: (Editor.Problem) -> Void
    let actions: Actions
    @State private var isRenaming = false
    @State private var isDeleting = false
    @State private var name = ""

    func body(content: Content) -> some View {
        content
            .contextMenu {
                Section(item.name) {
                    actions
                    Button("Rename", systemImage: "pencil") {
                        name = item.name
                        isRenaming = true
                    }
                    ShareLink(item: item.url)
                    Button("Delete", systemImage: "trash", role: .destructive) { isDeleting = true }
                }
            }
            .alert("Rename", isPresented: $isRenaming) {
                TextField("Name", text: $name)
                Button("Cancel", role: .cancel) {}
                Button("Rename") {
                    let name = name
                    Task { do { try await shelf.rename(item, to: name) } catch { failed(Editor.Problem(title: "“\(item.name)” can’t be renamed.", error)) } }
                }
            }
            .alert("Delete “\(item.name)”?", isPresented: $isDeleting) {
                Button("Cancel", role: .cancel) {}
                Button("Delete", role: .destructive) { do { try shelf.delete(item) } catch { failed(Editor.Problem(title: "“\(item.name)” can’t be deleted.", error)) } }
            }
    }
}
