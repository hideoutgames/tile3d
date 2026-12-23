import PhotosUI
import SwiftUI

/// What the template chooser hands over.
struct NewProject {
    var project: Project
    var name: String
    /// Shown until the project has a picture of its own.
    var picture: UIImage?
}

/// Lets people start from an empty project, a finished scene, a picture of tiles or something they saved themselves.
struct TemplatePicker: View {
    /// Called with the choice, right before the picker closes itself. Closing it without a choice calls nothing.
    let choose: (NewProject) -> Void
    private let shelf = Shelf.templates
    @State private var path: [SheetPicture]
    @State private var layout = PickerLayout()
    @State private var failed = false
    @State private var problem: Editor.Problem?
    @Environment(\.dismiss) private var dismiss

    /// Starts with the setup of a sheet when there is a picture already.
    init(picture: SheetPicture? = nil, choose: @escaping (NewProject) -> Void) {
        self.choose = choose
        _path = State(initialValue: picture.map { [$0] } ?? [])
    }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 32) {
                    grid {
                        card(String(localized: "Empty")) { EmptyFloor().padding(28) } action: { finish(.starter(), name: String(localized: "Untitled")) }
                        ForEach(StarterScene.allCases) { scene in
                            card(String(localized: scene.title)) {
                                ModelPictureView(key: scene.pictureKey) { scene.open() }
                            } action: { finish(scene.open(), name: String(localized: scene.title), picture: ModelPicture.known(scene.pictureKey)) }
                        }
                    }
                    if !shelf.items.isEmpty {
                        VStack(alignment: .leading, spacing: 14) {
                            Text("My Templates").font(.title3.bold()).accessibilityAddTraits(.isHeader)
                            grid {
                                ForEach(shelf.items) { item in
                                    card(item.name) { SavedPicture(item: item, in: shelf) } action: { open(item) }
                                        .shelfMenu(item, in: shelf) { problem = $0 }
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, layout.margin)
                .padding(.vertical, PickerLayout.edge)
            }
            .onGeometryChange(for: CGSize.self) { $0.size } action: { layout = PickerLayout(size: $0) }
            .navigationTitle("New Project")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(role: .cancel) { dismiss() } }
                ToolbarItem(placement: .primaryAction) { ImageMenu { path = [$0] } }
            }
            .navigationDestination(for: SheetPicture.self) { picture in
                SheetSetup(picture: picture) { finish($0.project(), name: $0.name) }
            }
        }
        .presentationSizing(.page)
        .alert("The template can’t be opened.", isPresented: $failed) {}
        .tells($problem)
        .task { await shelf.reload() }
    }

    private func grid(@ViewBuilder content: () -> some View) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: PickerLayout.gap), count: layout.columns), alignment: .leading, spacing: PickerLayout.gap) { content() }
    }

    private func card(_ name: String, @ViewBuilder picture: () -> some View, action: @escaping () -> Void) -> some View {
        Button(action: action) { ModelCard(title: Text(name), shape: layout.shape) { picture() } }
            .buttonStyle(CardButtonStyle())
            .accessibilityLabel(name)
    }

    private func open(_ item: ProjectItem) {
        Task { finish(try? await ProjectPackage.load(item.url), name: item.name, picture: shelf.picture(of: item)) }
    }

    private func finish(_ project: Project?, name: String, picture: UIImage? = nil) {
        guard let project else { return failed = true }
        choose(NewProject(project: project, name: name, picture: picture))
        dismiss()
    }
}

/// Makes the cards as large as the sheet allows while all of them can be seen at once.
nonisolated struct PickerLayout: Equatable {
    static let gap: CGFloat = 20, edge: CGFloat = 24
    /// The name below a picture.
    private static let title: CGFloat = 30

    var columns = 3
    var margin: CGFloat = 28
    /// The width of a picture for a height of one.
    var shape: CGFloat = 1

    init() {}

    init(size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        columns = size.width > size.height ? 3 : 2
        margin = size.width < 500 ? 18 : 28
        let rows = CGFloat((StarterScene.allCases.count + columns) / columns)
        let width = (size.width - margin * 2 - Self.gap * CGFloat(columns - 1)) / CGFloat(columns)
        let height = (size.height - Self.edge * 2 - Self.gap * (rows - 1)) / rows - Self.title
        shape = width / min(max(height, width * 0.75), width * 1.05)
    }
}

/// The picture that was saved with a project.
struct SavedPicture: View {
    let item: ProjectItem
    let store: ProjectStore

    init(item: ProjectItem, in store: ProjectStore) { (self.item, self.store) = (item, store) }

    var body: some View {
        if let image = store.picture(of: item) {
            Image(uiImage: image)
                .interpolation(image.size.width < 300 ? .none : .medium)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .padding(8)
        } else if store.isEmpty(item) {
            Image(systemName: "cube").font(.largeTitle).foregroundStyle(.tertiary)
        }
    }
}

/// Starts a model with a picture from Photos or Files.
private struct ImageMenu: View {
    let use: (SheetPicture) -> Void
    @State private var isChoosingPhoto = false
    @State private var isChoosingFile = false
    @State private var photo: PhotosPickerItem?
    @State private var failed = false

    var body: some View {
        Menu("From Image", systemImage: "photo.badge.plus") {
            Button("Photos", systemImage: "photo.on.rectangle") { isChoosingPhoto = true }
            Button("Files", systemImage: "folder") { isChoosingFile = true }
        }
        .labelStyle(.titleAndIcon)
        .photosPicker(isPresented: $isChoosingPhoto, selection: $photo, matching: .images, preferredItemEncoding: .current)
        .fileImporter(isPresented: $isChoosingFile, allowedContentTypes: [.image]) { result in
            guard let url = try? result.get() else { return }
            Task { open(await SheetPicture.read(url)) }
        }
        .onChange(of: photo) { _, item in
            guard let item else { return }
            photo = nil
            Task {
                let data = try? await item.loadTransferable(type: Data.self)
                open(await SheetPicture.read(data, name: String(localized: "Tiles")))
            }
        }
        .alert("The image can’t be opened.", isPresented: $failed) {}
    }

    private func open(_ picture: SheetPicture?) {
        if let picture { use(picture) } else { failed = true }
    }
}
