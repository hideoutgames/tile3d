import SwiftUI
import UniformTypeIdentifiers

/// The main menu: every project as a picture, and the way to a new one.
struct HomeView: View {
    let namespace: Namespace.ID
    let open: (ProjectItem) -> Void
    let openFile: (URL) -> Void

    private let store = ProjectStore.shared
    @AppStorage("home.order") private var order = ProjectOrder.date
    @State private var layout = HomeLayout()
    @State private var scroll: CGFloat = 0
    @State private var search = ""
    @State private var isSelecting = false
    @State private var selection: Set<ProjectItem.ID> = []
    @State private var isChoosing = false
    /// A picture from outside that is about to become a tile sheet.
    @State private var picture: SheetPicture?
    @State private var isOpeningFile = false
    @State private var showsSettings = false
    /// Opens as soon as the template chooser is out of the way.
    @State private var created: ProjectItem?
    /// Pictures of new projects, until the store has drawn the real ones.
    @State private var starterPictures: [ProjectItem.ID: UIImage] = [:]
    @State private var failure: LocalizedStringKey?
    @State private var notice: LocalizedStringKey?
    @State private var world = StarterScene.today

    private var items: [ProjectItem] {
        let words = search.split(separator: " ")
        let found = store.items.filter { item in words.allSatisfy { item.name.localizedStandardContains($0) } }
        return order == .date ? found : found.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private var isEmpty: Bool { store.items.isEmpty }

    var body: some View {
        NavigationStack {
            ZStack {
                SkyView(sky: layout.sky(isEmpty: isEmpty, scene: isEmpty ? .cottage : world), height: layout.skyHeight(isEmpty: isEmpty), scroll: isEmpty ? 0 : scroll, isTurnable: isEmpty)
                    .ignoresSafeArea()
                if isEmpty { welcome } else { gallery }
            }
            .animation(.smooth(duration: 0.4), value: isEmpty)
            .onGeometryChange(for: HomeLayout.self) { HomeLayout($0) } action: { next in
                // Scrolling can fold the search field away. The sky stays where it is meanwhile.
                if scroll < 1 || next.size != layout.size { layout = next }
            }
            .toolbar { toolbar }
            .toolbarBackgroundVisibility(.hidden, for: .navigationBar)
            .navigationBarTitleDisplayMode(.inline)
            // Renaming or searching must not push the projects around.
            .ignoresSafeArea(.keyboard)
        }
        .sheet(isPresented: $isChoosing, onDismiss: openCreated) { TemplatePicker(picture: picture, choose: create) }
        .sheet(isPresented: $showsSettings) { SettingsView() }
        .fileImporter(isPresented: $isOpeningFile, allowedContentTypes: [.tile3DProject, .image]) { result in
            guard let url = try? result.get() else { return }
            if url.isPicture { start(with: url) } else { openFile(url) }
        }
        .onOpenURL { if $0.isPicture { start(with: $0) } }
        .alert(failure ?? "", isPresented: Binding { failure != nil } set: { if !$0 { failure = nil } }) {}
        .onChange(of: isEmpty) { if isEmpty { endSelecting() } }
    }

    // MARK: Without projects

    private var welcome: some View {
        VStack(spacing: 26) {
            Text("Tile3D").font(.system(size: layout.titleSize, weight: .bold)).accessibilityAddTraits(.isHeader)
            NewProjectButton { isChoosing = true }
        }
        .padding(.top, layout.welcomeTop)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .ignoresSafeArea()
        .transition(.opacity)
    }

    // MARK: With projects

    private var gallery: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("Tile3D")
                    .font(.system(size: layout.titleSize, weight: .bold))
                    .accessibilityAddTraits(.isHeader)
                    .frame(height: layout.headerHeight, alignment: .bottomLeading)
                    .padding(.bottom, layout.isCompact ? 16 : 26)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: layout.cardWidth, maximum: layout.cardWidth * 1.5), spacing: layout.spacing)], alignment: .leading, spacing: layout.spacing + 6) {
                    ForEach(items) { item in card(item) }
                }
            }
            .padding(.horizontal, layout.margin)
            .padding(.bottom, 24)
            .animation(.snappy(duration: 0.3), value: items)
        }
        .scrollDismissesKeyboard(.immediately)
        .scrollEdgeEffectStyle(.soft, for: .all)
        .onScrollGeometryChange(for: CGFloat.self) { max($0.contentOffset.y + $0.contentInsets.top, 0) } action: { scroll = $1 }
        .overlay { if items.isEmpty { ContentUnavailableView.search(text: search) } }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 12) {
                if let notice {
                    Label(notice, systemImage: "checkmark")
                        .font(.callout.weight(.medium))
                        .padding(.horizontal, 18)
                        .frame(height: 44)
                        .glassEffect(.regular, in: .capsule)
                        .transition(.opacity.combined(with: .offset(y: 8)))
                }
                bottomBar
            }
            .padding(.bottom, 10)
            .animation(.snappy(duration: 0.3), value: isSelecting)
            .animation(.snappy(duration: 0.3), value: notice == nil)
        }
        .modifier(ProjectSearch(text: $search, isShown: store.items.count > 8))
        .transition(.opacity)
    }

    private func card(_ item: ProjectItem) -> some View {
        ProjectCard(
            item: item, picture: store.picture(of: item) ?? starterPictures[item.id],
            namespace: namespace, isSelected: isSelecting ? selection.contains(item.id) : nil
        ) {
            if isSelecting { selection.formSymmetricDifference([item.id]) } else { open(item) }
        } saveTemplate: { saveTemplate(item) } failed: { failure = $0 }
    }

    @ViewBuilder private var bottomBar: some View {
        if isSelecting {
            SelectedProjectsBar(items: store.items.filter { selection.contains($0.id) }, done: endSelecting) { failure = $0 }
        } else {
            NewProjectButton { isChoosing = true }
        }
    }

    // MARK: Bar

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            // Takes over when the large name scrolls away.
            Text("Tile3D").font(.headline).opacity(!isEmpty && scroll > layout.headerHeight - 20 ? 1 : 0).accessibilityHidden(true)
                .animation(.easeOut(duration: 0.2), value: scroll > layout.headerHeight - 20)
        }
        if isSelecting {
            ToolbarItem(placement: .confirmationAction) { Button(role: .confirm, action: endSelecting) }
        } else {
            if store.items.count > 1 {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu("More", systemImage: "ellipsis") {
                        Button("Select", systemImage: "checkmark.circle") { isSelecting = true }
                        Picker("Sort", selection: $order) {
                            Label("Date", systemImage: "calendar").tag(ProjectOrder.date)
                            Label("Name", systemImage: "textformat").tag(ProjectOrder.name)
                        }
                        .pickerStyle(.inline)
                    }
                }
            }
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button("Open", systemImage: "folder") { isOpeningFile = true }.keyboardShortcut("o")
                Button("Settings", systemImage: "gearshape") { showsSettings = true }.keyboardShortcut(",")
            }
        }
    }

    private func endSelecting() {
        isSelecting = false
        selection = []
    }

    // MARK: Templates and new projects

    private func saveTemplate(_ item: ProjectItem) {
        Task {
            do {
                try Shelf.templates.save(await ProjectPackage.load(item.url), name: item.name)
                notice = "Template Saved"
                try? await Task.sleep(for: .seconds(1.8))
                notice = nil
            } catch {
                failure = "The template can’t be saved."
            }
        }
    }

    /// Makes a project out of a picture of tiles that somebody opened with the app.
    private func start(with url: URL) {
        Task {
            guard let picture = await SheetPicture.read(url) else { return failure = "The image can’t be opened." }
            self.picture = picture
            isChoosing = true
        }
    }

    private func create(_ new: NewProject) {
        do {
            let picture = new.project.isEmpty ? nil : new.picture
            let item = try store.create(new.project, name: new.name, preview: picture?.cgImage.map(PixelImage.init))
            starterPictures[item.id] = picture
            created = item
        } catch {
            failure = "The project can’t be created."
        }
    }

    private func openCreated() {
        picture = nil
        guard let item = created else { return }
        created = nil
        open(item)
    }
}

enum ProjectOrder: String {
    case date, name
}

/// Sizes of the main menu for a window.
nonisolated struct HomeLayout: Equatable {
    /// The whole window.
    var size = CGSize(width: 1200, height: 800)
    /// Where the bar and the search field end.
    var bar: CGFloat = 74

    init() {}

    init(size: CGSize, bar: CGFloat) { (self.size, self.bar) = (size, bar) }

    init(_ geometry: GeometryProxy) {
        let edges = geometry.safeAreaInsets
        self.init(size: CGSize(width: geometry.size.width + edges.leading + edges.trailing, height: geometry.size.height + edges.top + edges.bottom), bar: edges.top)
    }

    var isCompact: Bool { size.width < 600 }
    var margin: CGFloat { isCompact ? 18 : 36 }
    var spacing: CGFloat { isCompact ? 16 : 26 }
    var cardWidth: CGFloat { isCompact ? 150 : 236 }
    var titleSize: CGFloat { isCompact ? 44 : 68 }
    /// The space for the name, below the bar.
    var headerHeight: CGFloat { isCompact ? 84 : size.height > size.width ? 196 : 158 }
    /// Where the name starts when there are no projects, below the world.
    var welcomeTop: CGFloat { size.height * 0.64 }

    func skyHeight(isEmpty: Bool) -> CGFloat { isEmpty ? size.height : bar + headerHeight + 190 }

    func sky(isEmpty: Bool, scene: StarterScene) -> Sky {
        let width = size.width
        func cloud(_ x: CGFloat, _ y: CGFloat, _ size: CGFloat, _ speed: CGFloat, _ depth: Float) -> Sky.Cloud {
            Sky.Cloud(start: CGPoint(x: width * x, y: y), size: isCompact ? size * 0.7 : size, speed: speed, depth: depth)
        }
        if isEmpty {
            let height = size.height, side = min(width * 0.72, height * 0.52)
            return Sky(worlds: [.init(scene: scene, center: CGPoint(x: width / 2, y: height * 0.36), size: side)], clouds: [
                cloud(0.04, height * 0.16, 210, 7, 2.2), cloud(0.62, height * 0.1, 150, 4, 3), cloud(0.8, height * 0.34, 240, 8, 1.8),
                cloud(0.2, height * 0.5, 170, 5, 2.6), cloud(0.95, height * 0.62, 190, 6, 2.2), cloud(0.4, height * 0.82, 260, 9, 1.7)
            ])
        }
        let bottom = bar + headerHeight, side = isCompact ? headerHeight + 14 : min(bottom - 28, width * 0.3)
        return Sky(worlds: [.init(scene: scene, center: CGPoint(x: width * (isCompact ? 0.76 : 0.5), y: bottom - side * 0.46), size: side)], clouds: [
            cloud(0.02, bar - 10, 190, 6, 2.4), cloud(0.34, bar - 24, 120, 3.4, 3.2), cloud(0.66, bottom - 60, 230, 7, 2),
            cloud(0.86, bar + 10, 140, 4, 3), cloud(0.16, bottom + 50, 170, 5, 2.6)
        ])
    }
}

private extension StarterScene {
    /// The world above the projects changes from day to day.
    static var today: StarterScene {
        let worlds: [StarterScene] = [.cottage, .island, .tower, .forest, .market]
        return worlds[(Calendar.current.ordinality(of: .day, in: .era, for: .now) ?? 0) % worlds.count]
    }
}

// MARK: Pieces

private struct NewProjectButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label("New Project", systemImage: "plus")
                .font(.title3.weight(.semibold))
                .padding(.horizontal, 18)
                .frame(height: 44)
        }
        .buttonStyle(.glassProminent)
        .buttonBorderShape(.capsule)
        .keyboardShortcut("n")
    }
}

/// A project as a picture with its name and age.
private struct ProjectCard: View {
    let item: ProjectItem
    let picture: UIImage?
    let namespace: Namespace.ID
    /// Nil unless several projects are being selected.
    let isSelected: Bool?
    let action: () -> Void
    let saveTemplate: () -> Void
    let failed: (LocalizedStringKey) -> Void
    @State private var isRenaming = false
    @State private var isDeleting = false
    @State private var name = ""
    @Environment(\.colorScheme) private var scheme

    private let store = ProjectStore.shared
    private static let radius: CGFloat = 26

    var body: some View {
        Button(action: action) {
            VStack(spacing: 10) {
                frame
                VStack(spacing: 2) {
                    Text(item.name).font(.headline).lineLimit(1)
                    HStack(spacing: 5) {
                        if item.isElsewhere { Image(systemName: item.isInCloud ? "icloud" : "folder").imageScale(.small) }
                        Text(item.modified, format: .relative(presentation: .named))
                    }
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                }
                .padding(.horizontal, 8)
            }
            .contentShape(.rect(cornerRadius: Self.radius))
        }
        .buttonStyle(CardButtonStyle())
        .contextMenu { if isSelected == nil { menu } }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected == true ? .isSelected : [])
        .alert("Rename", isPresented: $isRenaming) {
            TextField("Name", text: $name)
            Button("Cancel", role: .cancel) {}
            Button("Rename", action: rename)
        }
        .alert("Delete “\(item.name)”?", isPresented: $isDeleting) {
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive, action: delete)
        }
    }

    private var frame: some View {
        ZStack {
            RoundedRectangle(cornerRadius: Self.radius)
                .fill(scheme == .dark ? AnyShapeStyle(.white.opacity(0.08)) : AnyShapeStyle(.white.opacity(0.66)))
            if let picture {
                Image(uiImage: picture)
                    .interpolation(picture.size.width < 300 ? .none : .medium)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .padding(8)
            } else {
                EmptyFloor()
            }
        }
        .aspectRatio(1.3, contentMode: .fit)
        .overlay {
            RoundedRectangle(cornerRadius: Self.radius)
                .strokeBorder(isSelected == true ? AnyShapeStyle(.tint) : AnyShapeStyle(.white.opacity(scheme == .dark ? 0.1 : 0.9)), lineWidth: isSelected == true ? 3 : 1)
        }
        .overlay(alignment: .bottomTrailing) {
            if let isSelected {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.title2)
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(isSelected ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary), .tint)
                    .contentTransition(.symbolEffect(.replace))
                    .padding(12)
            }
        }
        .matchedTransitionSource(id: item.id, in: namespace) { $0.clipShape(.rect(cornerRadius: Self.radius)) }
        .shadow(color: .black.opacity(scheme == .dark ? 0.3 : 0.07), radius: 16, y: 7)
    }

    @ViewBuilder private var menu: some View {
        Section {
            Button("Rename", systemImage: "pencil") {
                name = item.name
                isRenaming = true
            }
            Button("Duplicate", systemImage: "plus.square.on.square", action: duplicate)
            Button("Save as Template", systemImage: "doc.badge.plus", action: saveTemplate)
            ShareLink(item: item.url)
        }
        Section {
            if item.isElsewhere {
                Button("Remove from List", systemImage: "minus.circle", action: delete)
            } else {
                Button("Delete", systemImage: "trash", role: .destructive) { isDeleting = true }
            }
        }
    }

    // MARK: Actions

    private func rename() {
        let name = name
        Task { do { try await store.rename(item, to: name) } catch { failed("The project can’t be renamed.") } }
    }

    private func duplicate() {
        do { try store.duplicate(item) } catch { failed("The project can’t be duplicated.") }
    }

    private func delete() {
        do { try store.delete(item) } catch { failed("The project can’t be deleted.") }
    }
}

/// What to do with several projects at once.
private struct SelectedProjectsBar: View {
    let items: [ProjectItem]
    let done: () -> Void
    let failed: (LocalizedStringKey) -> Void
    @State private var isDeleting = false
    private let store = ProjectStore.shared

    var body: some View {
        HStack(spacing: 4) {
            Text(items.isEmpty ? "Select Projects" : "\(items.count) Selected")
                .font(.callout.weight(.medium))
                .monospacedDigit()
                .contentTransition(.numericText())
                .padding(.leading, 14)
                .padding(.trailing, 10)
            Group {
                BarButton(title: "Duplicate", symbol: "plus.square.on.square") {
                    // The last copy ends up in front, so the copies keep the order of the originals.
                    do { for item in items.reversed() { try store.duplicate(item) } } catch { failed("The projects can’t be duplicated.") }
                    done()
                }
                ShareLink(items: items.map(\.url)) { BarSymbol(symbol: "square.and.arrow.up") }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Share")
                BarButton(title: "Delete", symbol: "trash") { isDeleting = true }
            }
            .disabled(items.isEmpty)
        }
        .glassBar()
        .animation(.snappy(duration: 0.2), value: items.count)
        .alert(items.count == 1 ? "Delete 1 Project?" : "Delete \(items.count) Projects?", isPresented: $isDeleting) {
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) {
                do { for item in items { try store.delete(item) } } catch { failed("The projects can’t be deleted.") }
                done()
            }
        }
    }
}

/// Stands for a project that nobody has built anything in yet.
private struct EmptyFloor: View {
    var body: some View {
        Canvas { context, size in
            let unit = min(size.width / 8, size.height / 5), middle = CGPoint(x: size.width / 2, y: size.height / 2)
            func point(_ x: Double, _ z: Double) -> CGPoint {
                CGPoint(x: middle.x + (x - z) * 0.866 * unit, y: middle.y + (x + z) * 0.5 * unit)
            }
            var lines = Path()
            for step in 0...4 {
                let a = Double(step) - 2
                lines.addLines([point(a, -2), point(a, 2)])
                lines.addLines([point(-2, a), point(2, a)])
            }
            context.stroke(lines, with: .style(.tertiary), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
        }
        .padding(20)
    }
}

/// A search field in the bar, once there is enough to search.
private struct ProjectSearch: ViewModifier {
    @Binding var text: String
    let isShown: Bool

    func body(content: Content) -> some View {
        if isShown { content.searchable(text: $text, placement: .toolbar) } else { content }
    }
}

extension URL {
    /// Whether this is an image and not a project.
    var isPicture: Bool { UTType(filenameExtension: pathExtension)?.conforms(to: .image) ?? false }
}

private extension ProjectItem {
    var isInCloud: Bool { url.path().contains("/Mobile%20Documents/") || url.path(percentEncoded: false).contains("/Mobile Documents/") }
}

extension ProjectPackage {
    /// Reads a project without holding up the interface.
    @concurrent static func load(_ url: URL) async throws -> Project { try read(FileWrapper(url: url)) }
}
