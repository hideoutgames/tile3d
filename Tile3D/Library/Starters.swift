import PhotosUI
import SwiftUI

/// What the template chooser hands over.
struct NewProject {
    var project: Project
    var name: String
    /// Shown until the project has a picture of its own.
    var picture: UIImage?
}

/// What a project can begin with.
enum Starter: CaseIterable {
    /// Nothing but plain colors.
    case empty
    /// A sheet with tiles of stone.
    case stone
    /// A picture of tiles that somebody has.
    case image

    var title: LocalizedStringKey {
        switch self {
        case .empty: "Empty"
        case .stone: "Stone"
        case .image: "From Image"
        }
    }

    /// What a tap begins with. Nil when people have to choose something first.
    var project: Project? {
        switch self {
        case .empty: .starter().withFirstCube()
        // This tile is a single block with a border, so that the cube looks built.
        case .stone: BuiltInSheet.stone.open().map { .starter($0).withFirstCube(of: PixelPoint(x: 0, y: 2)) }
        case .image: nil
        }
    }
}

/// Begins a project with a tap, or asks where the picture is first.
struct StarterButton<Label: View>: View {
    let starter: Starter
    let start: (NewProject) -> Void
    let use: (SheetPicture) -> Void
    @ViewBuilder let label: Label

    var body: some View {
        Group {
            if starter == .image {
                ImageMenu(use: use) { label }
            } else {
                Button { if let project = starter.project { start(NewProject(project: project, name: String(localized: "Untitled"))) } } label: { label }
            }
        }
        .buttonStyle(CardButtonStyle())
    }
}

/// What stands on the card of a starter.
struct StarterPicture: View {
    let starter: Starter
    /// Enlarged first and made smaller on the card, so that every pixel looks the same there, whatever size the card has.
    private static let stone = BuiltInSheet.stone.open().map { $0.composite.scaled(width: $0.width * 4, height: $0.height * 4).cgImage }

    var body: some View {
        switch starter {
        case .empty: EmptyFloor()
        case .stone:
            if let sheet = Self.stone { Image(decorative: sheet, scale: 1).interpolation(.high).resizable().aspectRatio(contentMode: .fit) }
        case .image:
            Image(systemName: "photo.badge.plus").resizable().aspectRatio(contentMode: .fit).fontWeight(.light).foregroundStyle(.tint).scaleEffect(0.62)
        }
    }
}

/// Starts a model with a picture from Photos or Files.
private struct ImageMenu<Label: View>: View {
    let use: (SheetPicture) -> Void
    @ViewBuilder let label: Label
    @State private var isChoosingPhoto = false
    @State private var isChoosingFile = false
    @State private var photo: PhotosPickerItem?
    @State private var failed = false

    var body: some View {
        Menu {
            Button("Photos", systemImage: "photo.on.rectangle") { isChoosingPhoto = true }
            Button("Files", systemImage: "folder") { isChoosingFile = true }
        } label: {
            label
        }
        .menuStyle(.button)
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
