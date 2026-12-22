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
    /// What the template chooser starts with, while it is open.
    @State private var choice: Choice?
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
            Group {
                if isEmpty { welcome } else { gallery }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                // Behind the layout and not a part of it, or its height would change the size that it is made for.
                SkyView(
                    sky: layout.sky(isEmpty: isEmpty, scene: isEmpty ? .cottage : world), height: layout.skyHeight(isEmpty: isEmpty),
                    scroll: isEmpty ? 0 : scroll, isTurnable: isEmpty)
                    .ignoresSafeArea()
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
        .sheet(item: $choice, onDismiss: openCreated) { TemplatePicker(picture: $0.picture, choose: create) }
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

    /// The name and the way to start, with the world next to them or above them, and models to start from below.
    private var welcome: some View {
        VStack(spacing: 0) {
            VStack(alignment: layout.isWide ? .leading : .center, spacing: layout.isCompact ? 18 : 26) {
                Text("Tile3D").font(.system(size: layout.welcomeTitleSize, weight: .bold)).accessibilityAddTraits(.isHeader)
                NewProjectButton { choice = Choice() }
            }
            .padding(.leading, layout.isWide ? layout.margin * 2 : 0)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: layout.isWide ? .leading : .bottom)
            .padding(.bottom, layout.isWide ? 0 : layout.isCompact ? 22 : 40)
            StarterRow(size: layout.starterSize, margin: layout.margin, start: start)
                .frame(height: layout.starterRowHeight, alignment: .top)
        }
        .padding(.top, layout.bar)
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
                // A few projects leave room for the starters below them. Many fill the width.
                let isFew = store.items.count <= 3, widest = layout.cardWidth * (isFew ? 1.1 : 1.5)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: layout.cardWidth, maximum: widest), spacing: layout.spacing)], alignment: .leading, spacing: layout.spacing + 6) {
                    ForEach(items) { item in card(item) }
                }
                if isFew, !isSelecting {
                    Text("Start with")
                        .font(.headline)
                        .accessibilityAddTraits(.isHeader)
                        .padding(.top, 38)
                        .padding(.bottom, 14)
                    StarterRow(size: layout.isCompact ? 96 : 118, margin: layout.margin, start: start)
                        .padding(.horizontal, -layout.margin)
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
            NewProjectButton { choice = Choice() }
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
            choice = Choice(picture: picture)
        }
    }

    /// Opens a copy of a starter right away.
    private func start(_ new: NewProject) {
        create(new)
        openCreated()
    }

    private func create(_ new: NewProject) {
        do {
            let picture = new.project.isSceneEmpty ? nil : new.picture
            let item = try store.create(new.project, name: new.name, preview: picture?.cgImage.map(PixelImage.init))
            starterPictures[item.id] = picture
            created = item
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

    /// Without projects, the name stands next to the world in wide windows and below it in others.
    var isWide: Bool { size.width >= 860 && size.width > size.height }
    var welcomeTitleSize: CGFloat { isCompact ? 48 : isWide ? min(size.width * 0.078, 104) : 80 }
    var starterSize: CGFloat { isCompact || size.height < 700 ? 108 : 148 }
    /// The row of starters with its names, down to the lower edge of the window.
    var starterRowHeight: CGFloat { starterSize + (isCompact ? 66 : 76) }

    /// The room for the first world.
    var welcomeWorld: CGRect {
        let top = bar - 24, bottom = size.height - starterRowHeight
        if isWide {
            let left = margin * 2 + welcomeTitleSize * 3.4
            return CGRect(x: left, y: top, width: size.width - margin - left, height: bottom - top - 14)
        }
        let below = welcomeTitleSize + (isCompact ? 100 : 160)
        return CGRect(x: margin, y: top, width: size.width - margin * 2, height: max(bottom - below - top, 0))
    }

    func skyHeight(isEmpty: Bool) -> CGFloat { isEmpty ? size.height : bar + headerHeight + 190 }

    func sky(isEmpty: Bool, scene: StarterScene) -> Sky {
        let width = size.width
        func cloud(_ x: CGFloat, _ y: CGFloat, _ size: CGFloat, _ speed: CGFloat, _ depth: Float) -> Sky.Cloud {
            Sky.Cloud(start: CGPoint(x: width * x, y: y), size: isCompact ? size * 0.7 : size, speed: speed, depth: depth)
        }
        if isEmpty {
            let height = size.height, room = welcomeWorld, side = min(room.width, room.height)
            return Sky(worlds: [.init(scene: scene, center: CGPoint(x: room.midX, y: room.midY), size: side)], clouds: [
                cloud(0.02, height * 0.16, 210, 7, 2.2), cloud(0.3, height * 0.1, 140, 4, 3), cloud(0.86, height * 0.2, 180, 5, 2.4),
                cloud(0.12, height * 0.62, 190, 6, 2.2), cloud(0.94, height * 0.56, 230, 8, 1.7), cloud(0.5, height * 0.78, 250, 8, 1.8)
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

/// A clear pane in front of the sky.
private struct SkyCard<Content: View>: View {
    let radius: CGFloat
    @ViewBuilder let content: Content
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        RoundedRectangle(cornerRadius: radius)
            .fill(.white.opacity(scheme == .dark ? 0.08 : 0.66))
            .overlay { content }
            .overlay { RoundedRectangle(cornerRadius: radius).strokeBorder(.white.opacity(scheme == .dark ? 0.1 : 0.9)) }
            .shadow(color: .black.opacity(scheme == .dark ? 0.3 : 0.07), radius: 16, y: 7)
    }
}

/// Models that open a copy of themselves with one tap, after an empty one.
private struct StarterRow: View {
    let size: CGFloat
    let margin: CGFloat
    let start: (NewProject) -> Void

    var body: some View {
        ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: size * 0.13) {
                card(BuiltInTemplate.empty.title) { EmptyFloor().padding(size * 0.1) } start: {
                    start(NewProject(project: BuiltInTemplate.empty.project, name: String(localized: "Untitled")))
                }
                ForEach([StarterScene.cottage, .island, .tower, .hero, .market, .room, .treasure, .forest]) { scene in
                    let key = "scene.\(scene.rawValue)"
                    card(scene.title) { ModelPictureView(key: key) { scene.open() } } start: {
                        guard let project = scene.open() else { return }
                        start(NewProject(project: project, name: String(localized: scene.title), picture: ModelPicture.known(key)))
                    }
                }
            }
            .padding(.horizontal, margin)
        }
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
    }

    private func card(_ title: LocalizedStringResource, @ViewBuilder picture: () -> some View, start: @escaping () -> Void) -> some View {
        Button(action: start) {
            VStack(spacing: 8) {
                SkyCard(radius: size * 0.16) { picture() }.frame(width: size, height: size)
                Text(title).font(.subheadline.weight(.medium)).lineLimit(1)
            }
            .contentShape(.rect(cornerRadius: size * 0.16))
        }
        .buttonStyle(CardButtonStyle())
        .accessibilityLabel(Text(title))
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
        SkyCard(radius: Self.radius) {
            if let picture {
                Image(uiImage: picture)
                    .interpolation(picture.size.width < 300 ? .none : .medium)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .padding(8)
            } else {
                EmptyFloor().padding(20)
            }
        }
        .aspectRatio(1.3, contentMode: .fit)
        .overlay {
            if isSelected == true { RoundedRectangle(cornerRadius: Self.radius).strokeBorder(.tint, lineWidth: 3) }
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
