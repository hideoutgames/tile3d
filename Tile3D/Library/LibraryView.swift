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

/// Objects that can be placed into any model. Tap one to place it, or drag it to where it belongs.
struct LibraryView: View {
    let editor: Editor
    let close: () -> Void
    @State private var shelf = Shelf.objects
    @State private var search = ""
    @State private var failed = false

    private var saved: [LibraryItem] { matching(shelf.items.map { LibraryItem(source: .saved($0)) }) }
    private var starters: [LibraryItem] { matching(StarterObject.allCases.map { LibraryItem(source: .starter($0)) }) }

    private func matching(_ items: [LibraryItem]) -> [LibraryItem] {
        let words = search.split(separator: " ")
        return items.filter { item in words.allSatisfy { item.name.localizedStandardContains($0) } }
    }

    var body: some View {
        PopoverPanel(title: "Library") {
            Button("Save Selection", systemImage: "plus") {
                do { try editor.saveToLibrary() } catch { failed = true }
            }
            .disabled(editor.objectToSave == nil)
        } content: {
            SearchField(text: $search)
                .padding(.horizontal, 16)
                .padding(.bottom, 10)
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    if !saved.isEmpty { section("My Objects", saved) }
                    if !starters.isEmpty { section("Objects", starters) }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 20)
                .animation(.snappy(duration: 0.25), value: shelf.items)
            }
            .scrollDismissesKeyboard(.immediately)
            .overlay {
                if saved.isEmpty, starters.isEmpty { ContentUnavailableView.search(text: search) }
            }
        }
        .frame(width: 440, height: 620)
        .onAppear { shelf.reload() }
        .alert("The object can’t be saved.", isPresented: $failed) {}
    }

    private func section(_ title: LocalizedStringKey, _ items: [LibraryItem]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary).accessibilityAddTraits(.isHeader)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14), count: 3), spacing: 16) {
                ForEach(items) { item in LibraryCard(item: item, editor: editor, close: close) }
            }
        }
    }
}

private struct LibraryCard: View {
    let item: LibraryItem
    let editor: Editor
    let close: () -> Void

    var body: some View {
        Button {
            guard let object = item.open() else { return }
            editor.place(object, name: item.name)
            close()
        } label: {
            ModelCard(title: Text(item.name)) { picture }
        }
        .buttonStyle(CardButtonStyle())
        .accessibilityLabel(item.name)
        .onDrag {
            // The library would cover the place where the object is going.
            Task {
                try? await Task.sleep(for: .milliseconds(250))
                close()
            }
            return LibraryDrag.begin(item)
        } preview: {
            picture.frame(width: 130, height: 130)
        }
        .modifier(SavedItemMenu(item: item))
    }

    @ViewBuilder private var picture: some View {
        switch item.source {
        case .saved(let saved): SavedPicture(image: Shelf.objects.preview(of: saved))
        case .starter(let object): ModelPictureView(key: "object.\(object.rawValue)") { object.open() }
        }
    }
}

private struct SavedItemMenu: ViewModifier {
    let item: LibraryItem

    func body(content: Content) -> some View {
        if case .saved(let saved) = item.source { content.shelfMenu(saved, in: .objects) } else { content }
    }
}

/// A search field for panels that have no navigation bar.
private struct SearchField: View {
    @Binding var text: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Search", text: $text)
                .autocorrectionDisabled()
                .submitLabel(.search)
            if !text.isEmpty {
                Button("Clear", systemImage: "xmark.circle.fill") { text = "" }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 40)
        .background(.quaternary.opacity(0.7), in: .capsule)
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
                Button("Rename", systemImage: "pencil") {
                    name = item.name
                    isRenaming = true
                }
                ShareLink(item: item.url)
                Button("Delete", systemImage: "trash", role: .destructive) { shelf.delete(item) }
            }
            .alert("Rename", isPresented: $isRenaming) {
                TextField("Name", text: $name)
                Button("Cancel", role: .cancel) {}
                Button("Rename") { shelf.rename(item, to: name) }
            }
    }
}
