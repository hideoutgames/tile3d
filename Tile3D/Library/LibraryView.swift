import SwiftUI

/// The panel with objects that people have saved, for any of their projects. Tap one to place it, or pull it out to where it belongs.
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

    private var shown: [ShelfItem] {
        let words = search.split(separator: " ")
        return shelf.items.filter { item in words.allSatisfy { item.name.localizedStandardContains($0) } }
    }

    /// How tall the panel has to be to show everything, for a panel with three pictures in a row.
    static func height(for count: Int) -> CGFloat { CGFloat((count + 2) / 3) * 86 + 50 }

    var body: some View {
        VStack(spacing: 0) {
            header
                .padding(.leading, 16)
                .padding(.trailing, 44)
                .frame(height: 46)
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 62, maximum: 110), spacing: 10)], spacing: 10) {
                    ForEach(shown) { item in
                        LibraryCard(item: item, isPulled: pulled?.item == item) { place(item) } pull: { move(item, $0) } drop: { drop(at: $0) }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 14)
                .animation(.snappy(duration: 0.25), value: shelf.items)
            }
            .scrollBounceBehavior(.basedOnSize)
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
                // An empty library has its own button.
                if !shelf.items.isEmpty {
                    headerButton("Search", "magnifyingglass") {
                        isSearching = true
                        isSearchFocused = true
                    }
                    saveButton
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

    /// Saves the object that is being edited, or asks when some of its tiles are selected.
    @ViewBuilder private var saveButton: some View {
        let object = editor.project.activeObject
        if editor.modeling.selection.faces.isEmpty {
            Button("Save \(object.name)", systemImage: "plus") { editor.saveToLibrary(object.id) }.disabled(object.isEmpty)
        } else {
            Menu("Save", systemImage: "plus") {
                Button("Selection", systemImage: "square.dashed") { editor.saveSelectionToLibrary() }
                Button(object.name, systemImage: "cube") { editor.saveToLibrary(object.id) }
            }
        }
    }

    /// Tells what the library is for, and offers to put something in.
    private var invitation: some View {
        VStack(spacing: 14) {
            Image(systemName: "shippingbox").font(.system(size: 32, weight: .light)).foregroundStyle(.tertiary).accessibilityHidden(true)
            Text("Save objects here to use them in any project.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            saveButton
                .lineLimit(1)
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 16)
    }

    // MARK: Objects

    private func place(_ item: ShelfItem) {
        guard let object = try? shelf.open(item) else { return }
        editor.place(object, name: item.name)
    }

    /// Shows the picture under the finger on the panel, and the object itself everywhere else.
    @ViewBuilder private var pulledPicture: some View {
        if let pulled {
            SavedPicture(image: shelf.preview(of: pulled.item))
                .frame(width: 84, height: 84)
                .position(pulled.location)
                .opacity(CGRect(origin: .zero, size: size).contains(pulled.location) ? 1 : 0)
                .animation(.easeOut(duration: 0.15), value: CGRect(origin: .zero, size: size).contains(pulled.location))
                .allowsHitTesting(false)
        }
    }

    private func move(_ item: ShelfItem, _ touch: PullTouch) {
        if pulled?.item != item {
            guard let object = try? shelf.open(item) else { return }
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

    var item: ShelfItem
    var object: Project
    var location: CGPoint
}

private struct PullTouch {
    var inPanel: CGPoint
    var inWindow: CGPoint
}

private struct LibraryCard: View {
    let item: ShelfItem
    let isPulled: Bool
    let place: () -> Void
    let pull: (PullTouch) -> Void
    let drop: (PullTouch?) -> Void

    var body: some View {
        Button(action: place) {
            Backdrop()
                .overlay { SavedPicture(image: Shelf.objects.preview(of: item)) }
                .aspectRatio(1, contentMode: .fit)
                .clipShape(.rect(cornerRadius: 15))
                .overlay { RoundedRectangle(cornerRadius: 15).strokeBorder(.primary.opacity(0.06)) }
                .contentShape(.rect(cornerRadius: 15))
        }
        .buttonStyle(CardButtonStyle())
        .opacity(isPulled ? 0.35 : 1)
        .gesture(PullGesture(moved: pull, ended: drop))
        .shelfMenu(item, in: .objects)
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
