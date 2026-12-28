import SwiftUI
import UniformTypeIdentifiers

/// The main menu: every project and everything in the library as a picture, and the way to more of both.
struct HomeView: View {
    let namespace: Namespace.ID
    let open: (ProjectItem) -> Void
    let openFile: (URL) -> Void
    var store = ProjectStore.shared
    var library = Shelf.objects
    var importer = LibraryImport.shared

    @State private var tab = HomeTab.last
    @AppStorage("home.order") private var projectOrder = ProjectOrder.date
    @AppStorage("library.order") private var libraryOrder = ProjectOrder.date
    /// What the template chooser starts with, while it is open.
    @State private var choice: Choice?
    @State private var isOpeningFile = false
    @State private var isImporting = false
    @State private var isInStudio = false
    /// Whether somebody holds files over the menu.
    @State private var isTargeted = false
    /// Opens as soon as the template chooser is out of the way.
    @State private var created: ProjectItem?
    @State private var failure: LocalizedStringKey?
    @State private var notice: LocalizedStringKey?

    var body: some View {
        TabView(selection: $tab) {
            Tab("Projects", systemImage: "square.grid.2x2", value: HomeTab.projects) { projectsTab }
            Tab("Library", systemImage: "shippingbox", value: HomeTab.library) { libraryTab }
        }
        .sheet(item: $choice, onDismiss: openCreated) { TemplatePicker(picture: $0.picture, choose: create) }
        .onOpenURL { if $0.isPicture || ModelImport.canImport($0) { receive($0) } }
        .alert(failure ?? "", isPresented: Binding { failure != nil } set: { if !$0 { failure = nil } }) {}
        .showsLibraryReports()
        .onChange(of: tab) { HomeTab.last = tab }
        .task(priority: .low) {
            // Both tabs open with their pictures in place, and whoever scrolls down finds them there.
            store.pictures.prepare(store.items(in: projectOrder))
            library.pictures.prepare(library.items(in: libraryOrder).prefix(60))
            // The first project opens sooner with these.
            await RenderPipelines.prepare()
        }
    }

    /// Reads the pictures that people see first. The menu needs a moment until it has all of its cards, so they are there by then.
    static func preparePictures() {
        func order(_ key: String) -> ProjectOrder { UserDefaults.standard.string(forKey: key).flatMap(ProjectOrder.init) ?? .date }
        let isLibrary = HomeTab.last == .library, store = isLibrary ? Shelf.objects : .shared
        store.pictures.prepare(store.items(in: order(isLibrary ? "library.order" : "home.order")).prefix(isLibrary ? 40 : 16), .userInitiated)
    }

    // MARK: Projects

    private var projectsTab: some View {
        HomePage(.projects, store, namespace: namespace, failure: $failure, open: open, reuse: saveTemplate, start: start) {
            Button("Open", systemImage: "folder") { isOpeningFile = true }.keyboardShortcut("o")
        } action: {
            HomeButton(title: "New Project", symbol: "plus") { choice = Choice() }.keyboardShortcut("n")
        } note: {
            ZStack {
                if let notice {
                    Label(notice, systemImage: "checkmark")
                        .font(.callout.weight(.medium))
                        .padding(.horizontal, 18)
                        .frame(height: 44)
                        .glassEffect(.regular, in: .capsule)
                        .transition(.opacity.combined(with: .offset(y: 8)))
                }
            }
            .animation(.snappy(duration: 0.3), value: notice == nil)
        } starters: { size, spacing in
            StarterRow(size: size, spacing: spacing, start: start) { choice = Choice(picture: $0) }
        }
        .dropsModels(isTargeted: $isTargeted) { files, folder in
            // Projects stay here, and everything else goes to where it can be used.
            let projects = files.filter { $0.pathExtension == "tile3d" }, others = files.filter { $0.pathExtension != "tile3d" }
            do { try store.add(projects.map { PackedProject(name: $0.deletingPathExtension().lastPathComponent, file: $0) }) } catch { failure = "The project can’t be created." }
            withExtendedLifetime(folder) {}
            if !others.isEmpty {
                tab = .library
                importer.add(others, in: folder)
            }
        }
        .fileImporter(isPresented: $isOpeningFile, allowedContentTypes: [.image] + ModelDrop.types.filter { $0 != .folder }) { result in
            do { receive(try result.get()) } catch { failure = "The file can’t be opened." }
        }
    }

    private func saveTemplate(_ item: ProjectItem) {
        Task {
            do {
                try await Shelf.templates.save(ProjectPackage.load(item.url), name: item.name)
                notice = "Template Saved"
                try? await Task.sleep(for: .seconds(1.8))
                notice = nil
            } catch {
                failure = "The template can’t be saved."
            }
        }
    }

    // MARK: Library

    private var libraryTab: some View {
        HomePage(.library, library, namespace: namespace, failure: $failure, importer: importer, open: open, reuse: start, start: start) {
            if CanvasSettings.shared.showsImportStudio { Button("Import Studio", systemImage: "puzzlepiece.extension") { isInStudio = true } }
        } action: {
            HomeButton(title: "Import", symbol: "square.and.arrow.down") { isImporting = true }.keyboardShortcut("i")
        } note: {
            ImportNote(importer: importer)
        } starters: { _, _ in
        }
        .dropsModels(isTargeted: $isTargeted) { files, folder in importer.add(files, in: folder) }
        .fileImporter(isPresented: $isImporting, allowedContentTypes: ModelDrop.choices, allowsMultipleSelection: true, onCompletion: importer.add)
        .fullScreenCover(isPresented: $isInStudio) {
            ImportStudioView { project, name in
                Task { do { try await importer.save(project, name: name) } catch { failure = "The object can’t be saved." } }
            }
        }
    }

    /// Starts a project with a copy of an object, and goes to where it is from now on.
    private func start(with object: ProjectItem) {
        do {
            let item = try store.duplicate(object)
            Task {
                // The menu closes first, while the card that it belongs to is still there.
                try? await Task.sleep(for: .milliseconds(300))
                tab = .projects
                open(item)
            }
        } catch {
            failure = "The project can’t be created."
        }
    }

    // MARK: Files

    private func receive(_ url: URL) {
        if url.isPicture {
            start(with: url)
        } else if ModelImport.canImport(url) {
            tab = .library
            // Copies that other apps have sent, for example with AirDrop, would stay in their folder forever.
            let folder = TemporaryFolder()
            if url.path(percentEncoded: false).contains("/Documents/Inbox/"), let file = try? folder.take(url) { importer.add([file], in: folder) } else { importer.add([url]) }
        } else {
            openFile(url)
        }
    }

    /// Makes a project out of a picture of tiles.
    private func start(with url: URL) {
        Task {
            guard let picture = await SheetPicture.read(url) else { return failure = "The image can’t be opened." }
            tab = .projects
            choice = Choice(picture: picture)
        }
    }

    // MARK: New projects

    /// Opens a starter or the test models right away, on top of the tab where they are from now on.
    private func start(_ new: NewProject) {
        tab = .projects
        create(new)
        openCreated()
    }

    private func create(_ new: NewProject) {
        do {
            let picture = new.project.isSceneEmpty ? nil : new.picture
            created = try store.create(new.project, name: new.name, preview: picture?.cgImage.map(PixelImage.init))
        } catch {
            failure = "The project can’t be created."
        }
    }

    private func openCreated() {
        guard let item = created else { return }
        created = nil
        open(item)
    }
}

private struct Choice: Identifiable {
    let id = UUID()
    /// Came from outside and is about to become a tile sheet.
    var picture: SheetPicture?
}

private extension HomeTab {
    /// The one that was open last.
    static var last: HomeTab {
        get { UserDefaults.standard.string(forKey: "home.tab").flatMap(HomeTab.init) ?? .projects }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "home.tab") }
    }
}

// MARK: Pieces

private extension View {
    /// Takes files that are dropped anywhere, and shows a frame while they are held over it.
    func dropsModels(isTargeted: Binding<Bool>, receive: @escaping ([URL], TemporaryFolder) -> Void) -> some View {
        overlay {
            if isTargeted.wrappedValue {
                RoundedRectangle(cornerRadius: 26).strokeBorder(.tint, lineWidth: 4).padding(8).ignoresSafeArea().allowsHitTesting(false).transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.15), value: isTargeted.wrappedValue)
        .onDrop(of: ModelDrop.types, delegate: ModelDrop(isTargeted: isTargeted) { _ in receive })
    }
}

/// The one large button of a tab.
private struct HomeButton: View {
    let title: LocalizedStringKey
    let symbol: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.title3.weight(.semibold))
                .padding(.horizontal, 18)
                .frame(height: 44)
        }
        .buttonStyle(.glassProminent)
        .buttonBorderShape(.capsule)
    }
}

/// Everything that a project can begin with, one tap away.
private struct StarterRow: View {
    let size: CGFloat
    let spacing: CGFloat
    let start: (NewProject) -> Void
    let use: (SheetPicture) -> Void

    var body: some View {
        HStack(alignment: .top, spacing: spacing) {
            ForEach(Starter.allCases, id: \.self) { starter in
                StarterButton(starter: starter, start: start, use: use) {
                    VStack(spacing: 10) {
                        SkyCard(radius: size * 0.16) { StarterPicture(starter: starter).padding(size * 0.14) }.frame(width: size, height: size)
                        Text(starter.title).font(.subheadline.weight(.medium)).lineLimit(1).foregroundStyle(.primary)
                    }
                    .contentShape(.rect(cornerRadius: size * 0.16))
                }
            }
        }
    }
}

extension URL {
    /// Whether this is an image and not a project.
    var isPicture: Bool { UTType(filenameExtension: pathExtension)?.conforms(to: .image) ?? false }
}

extension ProjectPackage {
    /// Reads a project without holding up the interface.
    @concurrent static func load(_ url: URL) async throws -> Project { try read(FileWrapper(url: url)) }
}
