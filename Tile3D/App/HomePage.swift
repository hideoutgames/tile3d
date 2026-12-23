import SwiftUI

/// One tab of the main menu: a large name in front of the sky, a card for everything in a folder, and one large button.
struct HomePage<Tools: View, Action: View, Note: View, Starters: View>: View {
    let tab: HomeTab
    let store: ProjectStore
    let sky: SharedSky
    let namespace: Namespace.ID
    let open: (ProjectItem) -> Void
    /// Makes a template of a project, or a project out of an object.
    let reuse: (ProjectItem) -> Void
    @Binding var failure: LocalizedStringKey?
    /// Brings cards in while people look on.
    var importer: LibraryImport?
    /// Buttons for the bar.
    @ViewBuilder let tools: Tools
    @ViewBuilder let action: Action
    /// Floats above the button for a while.
    @ViewBuilder let note: Note
    /// Something to begin with, for a tab that is empty or nearly empty, in the size of its cards.
    @ViewBuilder let starters: (CGFloat, CGFloat) -> Starters

    @AppStorage private var order: ProjectOrder
    @State private var layout: HomeLayout
    @State private var scroll = HomeScroll()
    @State private var search = ""
    @State private var isSelecting = false
    @State private var selection: Set<ProjectItem.ID> = []
    /// The card whose menu was used last.
    @State private var chosen: ProjectItem?
    @State private var isRenaming = false
    @State private var isDeleting = false
    @State private var name = ""
    @State private var showsSettings = false
    /// Whether this tab is the one that people see. What changes in the other one is just there when they come back.
    @State private var isOnScreen = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(
        _ tab: HomeTab, _ store: ProjectStore, sky: SharedSky, namespace: Namespace.ID, failure: Binding<LocalizedStringKey?>, importer: LibraryImport? = nil,
        open: @escaping (ProjectItem) -> Void, reuse: @escaping (ProjectItem) -> Void,
        @ViewBuilder tools: () -> Tools, @ViewBuilder action: () -> Action, @ViewBuilder note: () -> Note,
        @ViewBuilder starters: @escaping (CGFloat, CGFloat) -> Starters
    ) {
        (self.tab, self.store, self.sky, self.namespace, self.importer) = (tab, store, sky, namespace, importer)
        (self.open, self.reuse, self.starters) = (open, reuse, starters)
        (self.tools, self.action, self.note) = (tools(), action(), note())
        _failure = failure
        _order = AppStorage(wrappedValue: .date, tab == .library ? "library.order" : "home.order")
        _layout = State(initialValue: HomeLayout(tab))
    }

    private var isEmpty: Bool { store.items.isEmpty }
    /// Whether there is enough to search.
    private var hasSearch: Bool { store.items.count > 8 }

    private var items: [ProjectItem] {
        let words = search.split(separator: " "), all = store.items(in: order)
        return words.isEmpty ? all : all.filter { item in words.allSatisfy { item.name.localizedStandardContains($0) } }
    }

    var body: some View {
        NavigationStack {
            Group {
                if isEmpty { welcome } else { gallery(items) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                // Behind the layout and not a part of it, or its height would change the size that it is made for.
                HomeSky(shared: sky, layout: layout, isEmpty: isEmpty, scroll: scroll).ignoresSafeArea()
            }
            .animation(isOnScreen ? .smooth(duration: 0.4) : nil, value: isEmpty)
            .onGeometryChange(for: HomeLayout.self) { [tab] in HomeLayout(tab, $0) } action: { next in
                // Scrolling can fold the search field away. The sky stays where it is meanwhile.
                if scroll.offset < 1 || next.size != layout.size { layout = next }
            }
            .toolbar { toolbar }
            .toolbarBackgroundVisibility(.hidden, for: .navigationBar)
            .toolbarVisibility(isSelecting ? .hidden : .automatic, for: .tabBar)
            .navigationBarTitleDisplayMode(.inline)
            // Renaming or searching must not push the cards around.
            .ignoresSafeArea(.keyboard)
        }
        .sheet(isPresented: $showsSettings) { SettingsView() }
        .alert("Rename", isPresented: $isRenaming, presenting: chosen) { item in
            TextField("Name", text: $name)
            Button("Cancel", role: .cancel) {}
            Button("Rename") { rename(item) }
        }
        .alert("Delete “\(chosen?.name ?? "")”?", isPresented: $isDeleting, presenting: chosen) { item in
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) { delete(item) }
        }
        .onChange(of: isEmpty) { if isEmpty { endSelecting() } }
        .onAppear { isOnScreen = true }
        .onDisappear { isOnScreen = false }
    }

    // MARK: Empty

    /// The name and the way to start, with the world next to them or above them, and things to start from below.
    private var welcome: some View {
        let side: HorizontalAlignment = layout.isWide ? .leading : .center
        return VStack(alignment: side, spacing: layout.welcomeSpacing) {
            VStack(alignment: side, spacing: 4) {
                title(size: layout.welcomeTitleSize)
                    .frame(maxWidth: layout.welcomeTitleWidth, alignment: layout.isWide ? .leading : .center)
                if tab == .library {
                    Text("Keep 3D models here to use them in any project.")
                        .font(layout.isCompact ? .body : .title3)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(layout.isWide ? .leading : .center)
                        .frame(maxWidth: layout.welcomeTextWidth, alignment: layout.isWide ? .leading : .center)
                }
            }
            action.overlay(alignment: layout.isWide ? .topLeading : .top) { note.fixedSize().offset(y: 76) }
        }
        .padding(.top, layout.welcomeTop)
        .padding(.leading, layout.isWide ? layout.margin * 2 : 0)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: layout.isWide ? .topLeading : .top)
        .overlay(alignment: .bottom) {
            starters(layout.starterSize, layout.margin).frame(height: layout.starterRowHeight, alignment: .top)
        }
        .ignoresSafeArea()
        .transition(.opacity)
    }

    private func title(size: CGFloat) -> some View {
        Text(tab.title)
            .font(.system(size: size, weight: .bold))
            .lineLimit(1)
            .minimumScaleFactor(0.4)
            .accessibilityAddTraits(.isHeader)
    }

    // MARK: Cards

    private func gallery(_ items: [ProjectItem]) -> some View {
        ScrollViewReader { scroller in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    title(size: layout.titleSize)
                        .id(tab)
                        .frame(maxWidth: layout.titleWidth, alignment: .leading)
                        .frame(height: layout.headerHeight, alignment: .bottomLeading)
                        .padding(.bottom, layout.isCompact ? 16 : 26)
                    // A few projects leave room for the starters below them. Many fill the width.
                    let isFew = tab == .projects && store.items.count <= 3, widest = layout.cardWidth * (isFew ? 1.1 : 1.5)
                    LazyVGrid(
                        columns: [GridItem(.adaptive(minimum: layout.cardWidth, maximum: widest), spacing: layout.spacing, alignment: .top)],
                        alignment: .leading, spacing: layout.spacing + 6
                    ) {
                        ForEach(items) { item in card(item) }
                    }
                    if isFew, !isSelecting {
                        Text("Start with")
                            .font(.headline)
                            .accessibilityAddTraits(.isHeader)
                            .padding(.top, 38)
                            .padding(.bottom, 14)
                        starters(layout.isCompact ? 96 : 118, layout.margin)
                            .padding(.horizontal, -layout.margin)
                    }
                }
                .padding(.horizontal, layout.margin)
                .padding(.bottom, 24)
                .animation(isOnScreen ? .snappy(duration: 0.3) : nil, value: items)
            }
            .followsImport(importer, scroller) {
                // Whatever comes in has to be seen.
                search = ""
                endSelecting()
            }
            .onChange(of: search) { scroller.scrollTo(tab, anchor: .top) }
        }
        .scrollDismissesKeyboard(.immediately)
        .scrollEdgeEffectStyle(.soft, for: .all)
        .onScrollGeometryChange(for: CGFloat.self) { max($0.contentOffset.y + $0.contentInsets.top, 0) } action: { scroll.offset = $1 }
        .overlay { if items.isEmpty { ContentUnavailableView.search(text: search) } }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 12) {
                note
                if isSelecting {
                    SelectionBar(tab: tab, store: store, items: store.items(in: order).filter { selection.contains($0.id) }, done: endSelecting) { failure = $0 }
                } else {
                    action
                }
            }
            .padding(.bottom, 10)
            .animation(.snappy(duration: 0.3), value: isSelecting)
        }
        .background {
            // On a view of its own, so that the cards stay the way they are when it comes or goes.
            if hasSearch { Color.clear.searchable(text: $search, placement: .toolbar) }
        }
        .onChange(of: hasSearch) { if !hasSearch { search = "" } }
        // Everything that was found has been deleted.
        .onChange(of: store.items.count) { old, new in if new < old, self.items.isEmpty { search = "" } }
        .transition(.opacity)
    }

    private func card(_ item: ProjectItem) -> some View {
        let isSelected = isSelecting ? selection.contains(item.id) : nil
        return Button {
            if isSelecting { selection.formSymmetricDifference([item.id]) } else { open(item) }
        } label: {
            HomeCard(item: item, tab: tab, store: store, layout: layout, namespace: namespace, isSelected: isSelected)
        }
        .buttonStyle(CardButtonStyle())
        .contextMenu { if !isSelecting { menu(for: item) } }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected == true ? .isSelected : [])
        .transition(.scale(scale: reduceMotion ? 1 : 0.8).combined(with: .opacity))
    }

    @ViewBuilder private func menu(for item: ProjectItem) -> some View {
        Section {
            if tab == .library { Button("New Project", systemImage: "plus") { reuse(item) } }
            Button("Rename", systemImage: "pencil") {
                (chosen, name, isRenaming) = (item, item.name, true)
            }
            Button("Duplicate", systemImage: "plus.square.on.square") { duplicate(item) }
            if tab == .projects { Button("Save as Template", systemImage: "doc.badge.plus") { reuse(item) } }
            ShareLink(item: item.url)
        }
        Section {
            if item.isElsewhere {
                Button("Remove from List", systemImage: "minus.circle") { delete(item) }
            } else {
                Button("Delete", systemImage: "trash", role: .destructive) { (chosen, isDeleting) = (item, true) }
            }
        }
    }

    // MARK: Bar

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        if isSelecting {
            ToolbarItem(placement: .topBarLeading) {
                let shown = Set(items.map(\.id)), hasAll = selection.isSuperset(of: shown)
                Button(hasAll ? "Deselect All" : "Select All") { if hasAll { selection.subtract(shown) } else { selection.formUnion(shown) } }
            }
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
                tools
                Button("Settings", systemImage: "gearshape") { showsSettings = true }.keyboardShortcut(",")
            }
        }
    }

    private func endSelecting() {
        isSelecting = false
        selection = []
    }

    // MARK: Changes

    private func rename(_ item: ProjectItem) {
        let name = name
        Task { do { try await store.rename(item, to: name) } catch { failure = "“\(item.name)” can’t be renamed." } }
    }

    private func duplicate(_ item: ProjectItem) {
        do { try store.duplicate(item) } catch { failure = "“\(item.name)” can’t be duplicated." }
    }

    private func delete(_ item: ProjectItem) {
        do { try store.delete(item) } catch { failure = "“\(item.name)” can’t be deleted." }
    }
}

private extension HomeTab {
    var title: LocalizedStringKey { self == .library ? "Library" : "Tile3D" }
}

/// How far the cards are scrolled. Only the sky looks at it, so nothing else has to be made again in every image.
@Observable
private final class HomeScroll {
    var offset: CGFloat = 0
}

private struct HomeSky: View {
    let shared: SharedSky
    let layout: HomeLayout
    let isEmpty: Bool
    let scroll: HomeScroll

    var body: some View {
        SkyView(
            shared: shared, sky: layout.sky(isEmpty: isEmpty, scene: isEmpty ? .cottage : shared.world), height: layout.skyHeight(isEmpty: isEmpty),
            glow: min(layout.size.width * 0.75, 620), scroll: isEmpty ? 0 : scroll.offset, isTurnable: isEmpty)
    }
}

// MARK: Pieces

/// A clear pane in front of the sky.
struct SkyCard<Content: View>: View {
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

/// A project or an object as a picture with its name.
private struct HomeCard: View {
    let item: ProjectItem
    let tab: HomeTab
    let store: ProjectStore
    let layout: HomeLayout
    let namespace: Namespace.ID
    /// Nil unless several cards are being selected.
    let isSelected: Bool?

    var body: some View {
        VStack(spacing: tab == .library ? 8 : 10) {
            picture
            if tab == .library {
                Text(item.name).font(.subheadline.weight(.medium)).lineLimit(2).multilineTextAlignment(.center).padding(.horizontal, 4)
            } else {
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
        }
        .contentShape(.rect(cornerRadius: layout.cardRadius))
    }

    private var picture: some View {
        SkyCard(radius: layout.cardRadius) {
            if let picture = store.picture(of: item) {
                Image(uiImage: picture)
                    .interpolation(picture.size.width < 300 ? .none : .medium)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .padding(8)
            } else if store.isEmpty(item) {
                EmptyFloor().padding(20)
            } else {
                Color.clear
            }
        }
        .aspectRatio(layout.cardShape, contentMode: .fit)
        .overlay {
            if isSelected == true { RoundedRectangle(cornerRadius: layout.cardRadius).strokeBorder(.tint, lineWidth: 3) }
        }
        .overlay(alignment: .bottomTrailing) {
            if let isSelected {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.title2)
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(isSelected ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary), .tint)
                    .contentTransition(.symbolEffect(.replace))
                    .padding(tab == .library ? 9 : 12)
            }
        }
        .matchedTransitionSource(id: item.id, in: namespace) { $0.clipShape(.rect(cornerRadius: layout.cardRadius)) }
    }
}

/// What to do with several cards at once.
private struct SelectionBar: View {
    let tab: HomeTab
    let store: ProjectStore
    let items: [ProjectItem]
    let done: () -> Void
    let failed: (LocalizedStringKey) -> Void
    @State private var isDeleting = false

    var body: some View {
        HStack(spacing: 4) {
            Text(items.isEmpty ? tab == .library ? "Select Objects" : "Select Projects" : "\(items.count) Selected")
                .font(.callout.weight(.medium))
                .monospacedDigit()
                .contentTransition(.numericText())
                .padding(.leading, 14)
                .padding(.trailing, 10)
            Group {
                BarButton(title: "Duplicate", symbol: "plus.square.on.square") {
                    // Every copy goes to the front, so the copies keep the order of the originals.
                    do { for item in items.reversed() { try store.duplicate(item) } } catch { failed("Not everything can be duplicated.") }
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
        .alert(question, isPresented: $isDeleting) {
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) {
                do { try store.delete(items) } catch { failed("Not everything can be deleted.") }
                done()
            }
        }
    }

    private var question: LocalizedStringKey {
        if tab == .library { return items.count == 1 ? "Delete 1 Object?" : "Delete \(items.count) Objects?" }
        return items.count == 1 ? "Delete 1 Project?" : "Delete \(items.count) Projects?"
    }
}

private extension ProjectItem {
    var isInCloud: Bool { url.path(percentEncoded: false).contains("/Mobile Documents/") }
}
