import SwiftUI

/// Lets people start from a template that came with the app or that they made themselves.
struct TemplatePicker: View {
    let choose: (Project?) -> Void
    @State private var shelf = Shelf.templates
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150, maximum: 190), spacing: 20)], spacing: 24) {
                    ForEach(BuiltInTemplate.allCases) { template in
                        ShelfTile(name: String(localized: template.title), image: BuiltInPreview.image(template)) {
                            finish(template.project)
                        }
                    }
                    ForEach(shelf.items) { item in
                        ShelfTile(name: item.name, image: shelf.preview(of: item)) { finish(try? shelf.open(item)) }
                            .shelfMenu(item, in: shelf)
                    }
                }
                .padding(24)
            }
            .navigationTitle("Templates")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(role: .cancel) { finish(nil) } }
            }
        }
        .onAppear { shelf.reload() }
    }

    private func finish(_ project: Project?) {
        choose(project)
        dismiss()
    }
}

/// Pictures of the built in templates, drawn once.
@MainActor
private enum BuiltInPreview {
    private static var images: [BuiltInTemplate: UIImage] = [:]

    static func image(_ template: BuiltInTemplate) -> UIImage? {
        if let image = images[template] { return image }
        let image = template.project.sheets.first.map { UIImage(cgImage: $0.composite.cgImage) }
        images[template] = image
        return image
    }
}

/// A picture with a name, used for templates and library objects.
struct ShelfTile: View {
    let name: String
    let image: UIImage?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 20).fill(.quaternary.opacity(0.6))
                    if let image {
                        Image(uiImage: image)
                            .interpolation(image.size.width < 300 ? .none : .medium)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .clipShape(.rect(cornerRadius: 8))
                            .padding(14)
                    } else {
                        Image(systemName: "cube").font(.largeTitle).foregroundStyle(.tertiary)
                    }
                }
                .aspectRatio(1, contentMode: .fit)
                Text(name).font(.subheadline).lineLimit(1)
            }
            .contentShape(.rect(cornerRadius: 20))
        }
        .buttonStyle(.plain)
        .hoverEffect(.lift)
        .accessibilityLabel(name)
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
