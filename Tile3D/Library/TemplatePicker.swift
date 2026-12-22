import PhotosUI
import SwiftUI

/// Lets people start from an empty model, a picture of tiles, a finished scene or something they saved themselves.
struct TemplatePicker: View {
    let choose: (Project?) -> Void
    @State private var shelf = Shelf.templates
    @State private var path: [SheetPicture] = []
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 34) {
                    section("Basic", minimum: 132) {
                        ForEach(BuiltInTemplate.allCases) { template in
                            card(String(localized: template.title)) {
                                ModelPictureView(key: "template.\(template.rawValue)") { template.sample }
                            } action: { finish(template.project) }
                        }
                        ImageCard { path = [$0] }
                    }
                    section("Models", minimum: 190) {
                        ForEach(StarterScene.allCases) { scene in
                            card(String(localized: scene.title)) {
                                ModelPictureView(key: "scene.\(scene.rawValue)") { scene.open() }
                            } action: { finish(scene.open()) }
                        }
                    }
                    if !shelf.items.isEmpty {
                        section("My Templates", minimum: 190) {
                            ForEach(shelf.items) { item in
                                card(item.name) { SavedPicture(image: shelf.preview(of: item)) } action: { finish(try? shelf.open(item)) }
                                    .shelfMenu(item, in: shelf)
                            }
                        }
                    }
                }
                .padding(28)
            }
            .navigationTitle("Templates")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(role: .cancel) { finish(nil) } }
            }
            .navigationDestination(for: SheetPicture.self) { picture in
                SheetSetup(picture: picture) { finish($0) }
            }
        }
        .presentationSizing(.page)
        .onAppear { shelf.reload() }
    }

    private func section(_ title: LocalizedStringKey, minimum: CGFloat, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title).font(.title3.bold()).accessibilityAddTraits(.isHeader)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: minimum, maximum: minimum * 1.6), spacing: 20)], alignment: .leading, spacing: 24) {
                content()
            }
        }
    }

    private func card(_ name: String, @ViewBuilder picture: () -> some View, action: @escaping () -> Void) -> some View {
        Button(action: action) { ModelCard(title: Text(name)) { picture() } }
            .buttonStyle(CardButtonStyle())
            .accessibilityLabel(name)
    }

    private func finish(_ project: Project?) {
        choose(project)
        dismiss()
    }
}

/// The preview that was saved with a project.
struct SavedPicture: View {
    let image: UIImage?

    var body: some View {
        if let image {
            Image(uiImage: image)
                .interpolation(image.size.width < 300 ? .none : .medium)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .padding(8)
        } else {
            Image(systemName: "cube").font(.largeTitle).foregroundStyle(.tertiary)
        }
    }
}

/// Starts a model with a picture from Photos or Files.
private struct ImageCard: View {
    let use: (SheetPicture) -> Void
    @State private var isChoosingPhoto = false
    @State private var isChoosingFile = false
    @State private var photo: PhotosPickerItem?
    @State private var failed = false

    var body: some View {
        Menu {
            Button("Photos", systemImage: "photo.on.rectangle") { isChoosingPhoto = true }
            Button("Files", systemImage: "folder") { isChoosingFile = true }
        } label: {
            ModelCard(title: Text("From Image")) {
                Image(systemName: "photo.badge.plus")
                    .font(.system(size: 40, weight: .regular))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.tint)
            }
        }
        .buttonStyle(CardButtonStyle())
        .accessibilityLabel("From Image")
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
