import SwiftUI

/// Something the library can place: an object of one's own, or one that comes with the app.
struct LibraryItem: Identifiable {
    enum Source {
        case saved(ShelfItem)
        case starter(StarterObject)
    }

    let source: Source

    var id: String {
        switch source {
        case .saved(let item): item.url.absoluteString
        case .starter(let object): object.rawValue
        }
    }

    var name: String {
        switch source {
        case .saved(let item): item.name
        case .starter(let object): String(localized: object.title)
        }
    }

    func open() -> Project? {
        switch source {
        case .saved(let item): try? Shelf.objects.open(item)
        case .starter(let object): object.open()
        }
    }
}

/// The panel with objects that can be placed into any model. Tap one to place it, or pull it out to where it belongs.
///
/// It fills the size it is given. The last 44 points of its header stay free for the button that closes the panel.
struct LibraryView: View {
    let editor: Editor
    @State private var shelf = Shelf.objects
    @State private var search = ""
    @State private var isSearching = false
    @State private var pulled: PulledObject?
    @State private var size = CGSize.zero
    @FocusState private var isSearchFocused: Bool

    private var saved: [LibraryItem] { matching(shelf.items.map { LibraryItem(source: .saved($0)) }) }
    private var starters: [LibraryItem] { matching(StarterObject.allCases.map { LibraryItem(source: .starter($0)) }) }

    private func matching(_ items: [LibraryItem]) -> [LibraryItem] {
        let words = search.split(separator: " ")
        return items.filter { item in words.allSatisfy { item.name.localizedStandardContains($0) } }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
                .padding(.leading, 16)
                .padding(.trailing, 44)
                .frame(height: 46)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if !saved.isEmpty {
                        grid(saved)
                        if !starters.isEmpty { Divider() }
                    }
                    if !starters.isEmpty { grid(starters) }
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 14)
                .animation(.snappy(duration: 0.25), value: shelf.items)
            }
            .scrollBounceBehavior(.basedOnSize)
            .overlay {
                if saved.isEmpty, starters.isEmpty {
                    Image(systemName: "magnifyingglass").font(.title2).foregroundStyle(.tertiary).accessibilityLabel("No Results")
                }
            }
        }
        .coordinateSpace(.named(PulledObject.space))
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
        .overlay { pulledPicture }
        .onAppear { shelf.reload() }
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
                headerButton("Search", "magnifyingglass") {
                    isSearching = true
                    isSearchFocused = true
                }
                saveButton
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

    /// Saves the object that is being edited, or asks when some of its tiles are selected.
    @ViewBuilder private var saveButton: some View {
        let object = editor.project.activeObject
        if editor.modeling.selection.faces.isEmpty {
            headerButton("Save \(object.name)", "plus") { editor.saveToLibrary(object.id) }.disabled(object.isEmpty)
        } else {
            Menu("Save", systemImage: "plus") {
                Button("Selection", systemImage: "square.dashed") { editor.saveSelectionToLibrary() }
                Button(object.name, systemImage: "cube") { editor.saveToLibrary(object.id) }
            }
            .labelStyle(.iconOnly)
            .font(.system(size: 15, weight: .semibold))
            .buttonStyle(.borderless)
            .frame(width: 38, height: 44)
            .contentShape(.rect)
        }
    }

    // MARK: Objects

    private func grid(_ items: [LibraryItem]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 62, maximum: 110), spacing: 10)], spacing: 10) {
            ForEach(items) { item in
                LibraryCard(item: item, isPulled: pulled?.item.id == item.id) { place(item) } pull: { move(item, $0) } drop: { drop(at: $0) }
            }
        }
    }

    private func place(_ item: LibraryItem) {
        guard let object = item.open() else { return }
        editor.place(object, name: item.name)
    }

    /// Shows the picture under the finger on the panel, and the object itself everywhere else.
    @ViewBuilder private var pulledPicture: some View {
        if let pulled {
            LibraryPicture(item: pulled.item)
                .frame(width: 84, height: 84)
                .position(pulled.location)
                .opacity(CGRect(origin: .zero, size: size).contains(pulled.location) ? 1 : 0)
                .animation(.easeOut(duration: 0.15), value: CGRect(origin: .zero, size: size).contains(pulled.location))
                .allowsHitTesting(false)
        }
    }

    private func move(_ item: LibraryItem, _ touch: PullTouch) {
        if pulled?.item.id != item.id {
            guard let object = item.open() else { return }
            pulled = PulledObject(item: item, object: object, location: touch.inPanel)
        }
        pulled?.location = touch.inPanel
        guard let object = pulled?.object, !CGRect(origin: .zero, size: size).contains(touch.inPanel) else { return editor.placing = nil }
        editor.placing = editor.preview(of: object, along: editor.ray(throughWindow: touch.inWindow))
    }

    private func drop(at touch: PullTouch?) {
        defer {
            pulled = nil
            editor.placing = nil
        }
        guard let pulled, let touch, !CGRect(origin: .zero, size: size).contains(touch.inPanel) else { return }
        editor.place(pulled.object, name: pulled.item.name, along: editor.ray(throughWindow: touch.inWindow))
    }
}

/// An object on its way from the panel to the canvas.
private struct PulledObject {
    static let space = "library"

    var item: LibraryItem
    var object: Project
    var location: CGPoint
}

private struct PullTouch {
    var inPanel: CGPoint
    var inWindow: CGPoint
}

private struct LibraryCard: View {
    let item: LibraryItem
    let isPulled: Bool
    let place: () -> Void
    let pull: (PullTouch) -> Void
    let drop: (PullTouch?) -> Void

    var body: some View {
        Button(action: place) {
            Backdrop()
                .overlay { LibraryPicture(item: item) }
                .aspectRatio(1, contentMode: .fit)
                .clipShape(.rect(cornerRadius: 15))
                .overlay { RoundedRectangle(cornerRadius: 15).strokeBorder(.primary.opacity(0.06)) }
                .contentShape(.rect(cornerRadius: 15))
        }
        .buttonStyle(CardButtonStyle())
        .opacity(isPulled ? 0.35 : 1)
        .gesture(PullGesture(moved: pull, ended: drop))
        .modifier(SavedItemMenu(item: item))
        .help(item.name)
        .accessibilityLabel(item.name)
    }
}

private struct LibraryPicture: View {
    let item: LibraryItem

    var body: some View {
        switch item.source {
        case .saved(let saved): SavedPicture(image: Shelf.objects.preview(of: saved))
        case .starter(let object): ModelPictureView(key: "object.\(object.rawValue)") { object.open() }
        }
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

private struct SavedItemMenu: ViewModifier {
    let item: LibraryItem

    func body(content: Content) -> some View {
        if case .saved(let saved) = item.source { content.shelfMenu(saved, in: .objects) } else { content }
    }
}

extension View {
    /// Rename, share and delete for a saved item.
    func shelfMenu(_ item: ShelfItem, in shelf: Shelf) -> some View { modifier(ShelfMenu(item: item, shelf: shelf)) }
}

private struct ShelfMenu: ViewModifier {
    let item: ShelfItem
    let shelf: Shelf
    @State private var isRenaming = false
    @State private var name = ""

    func body(content: Content) -> some View {
        content
            .contextMenu {
                Section(item.name) {
                    Button("Rename", systemImage: "pencil") {
                        name = item.name
                        isRenaming = true
                    }
                    ShareLink(item: item.url)
                    Button("Delete", systemImage: "trash", role: .destructive) { shelf.delete(item) }
                }
            }
            .alert("Rename", isPresented: $isRenaming) {
                TextField("Name", text: $name)
                Button("Cancel", role: .cancel) {}
                Button("Rename") { shelf.rename(item, to: name) }
            }
    }
}
