import SwiftUI

/// One tab of the main menu: a large name in front of the sky, a card for everything in a folder, and one large button.
struct HomePage<Tools: View, Action: View, Note: View, Starters: View>: View {
    let tab: HomeTab
    let store: ProjectStore
    let namespace: Namespace.ID
    let open: (ProjectItem) -> Void
    /// Makes a template of a project, or a project out of an object.
    let reuse: (ProjectItem) -> Void
    /// Opens something new.
    let start: (NewProject) -> Void
    @Binding var failure: LocalizedStringKey?
    /// Brings cards in while people look on.
    var importer: LibraryImport?
    /// Buttons for the bar.
    @ViewBuilder let tools: Tools
    @ViewBuilder let action: Action
    /// Floats above the button for a while.
    @ViewBuilder let note: Note
    /// Something to begin with, for a tab that is empty or nearly empty, with the size of its cards and the space between them.
    @ViewBuilder let starters: (CGFloat, CGFloat) -> Starters

    @AppStorage private var order: ProjectOrder
    @State private var layout: HomeLayout
    @State private var scroll = SkyScroll()
    @State private var search = ""
    @State private var isSearching = false
    @State private var isSelecting = false
    @State private var selection: Set<ProjectItem.ID> = []
    /// The card whose menu was used last.
    @State private var chosen: ProjectItem?
    @State private var isRenaming = false
    @State private var isDeleting = false
    @State private var name = ""
    @State private var showsSettings = false
    /// Opens as soon as the settings are out of the way.
    @State private var added: NewProject?
    /// Whether this tab is the one that people see. What changes in the other one is just there when they come back.
    @State private var isOnScreen = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(
        _ tab: HomeTab, _ store: ProjectStore, namespace: Namespace.ID, failure: Binding<LocalizedStringKey?>, importer: LibraryImport? = nil,
        open: @escaping (ProjectItem) -> Void, reuse: @escaping (ProjectItem) -> Void, start: @escaping (NewProject) -> Void,
        @ViewBuilder tools: () -> Tools, @ViewBuilder action: () -> Action, @ViewBuilder note: () -> Note,
        @ViewBuilder starters: @escaping (CGFloat, CGFloat) -> Starters
    ) {
        (self.tab, self.store, self.namespace, self.importer) = (tab, store, namespace, importer)
        (self.open, self.reuse, self.start, self.starters) = (open, reuse, start, starters)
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
                SkyView(horizon: layout.horizon(isEmpty: isEmpty), glow: min(layout.size.width * 0.75, 620), scroll: scroll).ignoresSafeArea()
            }
            .animation(isOnScreen ? .smooth(duration: 0.4) : nil, value: isEmpty)
            .onGeometryChange(for: HomeLayout.self) { [tab] in HomeLayout(tab, $0) } action: { next in
                // The bar can change its height while people scroll. The sky stays where it is meanwhile.
                if scroll.offset < 1 || next.size != layout.size { layout = next }
            }
            .toolbar { toolbar }
            .toolbarBackgroundVisibility(.hidden, for: .navigationBar)
            .toolbarVisibility(isSelecting ? .hidden : .automatic, for: .tabBar)
            .navigationBarTitleDisplayMode(.inline)
            // Renaming or searching must not push the cards around.
            .ignoresSafeArea(.keyboard)
        }
        .sheet(isPresented: $showsSettings, onDismiss: startAdded) { SettingsView { added = $0 } }
        .alert("Rename", isPresented: $isRenaming, presenting: chosen) { item in
            TextField("Name", text: $name)
            Button("Cancel", role: .cancel) {}
            Button("Rename") { rename(item) }
        }
        .alert("Delete “\(chosen?.name ?? "")”?", isPresented: $isDeleting, presenting: chosen) { item in
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) { delete(item) }
        }
        .onChange(of: isEmpty) {
            guard isEmpty else { return }
            endSelecting()
            scroll.offset = 0
        }
        .onAppear { isOnScreen = true }
        .onDisappear { isOnScreen = false }
    }

    // MARK: Empty

    /// The name and the way to start in the middle of the sky, and things to start with below.
    private var welcome: some View {
        VStack(spacing: layout.welcomeSpacing) {
            VStack(spacing: 4) {
                title(size: layout.welcomeTitleSize)
                if tab == .library {
                    Text("Keep 3D models here to use them in any project.")
                        .font(layout.isCompact ? .body : .title3)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
            }
            action.overlay(alignment: .top) { note.frame(width: min(layout.size.width - layout.margin * 2, 440)).offset(y: 76) }
        }
        .padding(.horizontal, layout.margin)
        .padding(.top, layout.welcomeTop)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .overlay(alignment: .bottom) {
            starters(layout.starterSize, layout.starterSpacing).frame(height: layout.starterRowHeight, alignment: .top)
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
                        .frame(height: layout.headerHeight, alignment: .bottomLeading)
                        .padding(.bottom, layout.isCompact ? 16 : 26)
                    // A few projects leave room for the starters below them. Many fill the width.
                    let isFew = tab == .projects && store.items.count <= 3, widest = layout.cardWidth * (isFew ? 1.1 : 1.5)
                    LazyVGrid(
                        columns: [GridItem(.adaptive(minimum: layout.cardWidth, maximum: widest), spacing: layout.spacing, alignment: .top)],
                        alignment: .leading, spacing: layout.spacing + 6
                    ) {
                        ForEach(items) { item in card(item).onAppear { store.preparePictures(after: item, in: items) } }
                    }
                    if isFew, !isSelecting {
                        Text("Start with")
                            .font(.headline)
                            .accessibilityAddTraits(.isHeader)
                            .padding(.top, 38)
                            .padding(.bottom, 14)
                        starters(layout.isCompact ? 96 : 118, layout.starterSpacing)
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
        .onChange(of: hasSearch) { if !hasSearch { endSearching() } }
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
        } else if isSearching {
            ToolbarItem(placement: .topBarTrailing) { SearchField(text: $search, width: layout.searchWidth) }
            ToolbarSpacer(.fixed, placement: .topBarTrailing)
            ToolbarItem(placement: .topBarTrailing) { Button("End Search", systemImage: "xmark", action: endSearching).keyboardShortcut(.cancelAction) }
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
            if hasSearch {
                ToolbarSpacer(.fixed, placement: .topBarTrailing)
                ToolbarItem(placement: .topBarTrailing) { Button("Search", systemImage: "magnifyingglass") { isSearching = true }.keyboardShortcut("f") }
            }
        }
    }

    private func endSelecting() {
        isSelecting = false
        selection = []
    }

    private func endSearching() {
        search = ""
        isSearching = false
    }

    // MARK: Changes

    private func startAdded() {
        guard let new = added else { return }
        added = nil
        start(new)
    }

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

// MARK: Pieces

/// Stands in the bar while somebody looks for something. The one of the system hides all other buttons in most windows, or only leaves dots of
/// them, so nothing there would show how to end the search.
private struct SearchField: View {
    @Binding var text: String
    let width: CGFloat
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
            TextField("Search", text: $text)
                .focused($isFocused)
                .autocorrectionDisabled()
                .submitLabel(.search)
        }
        .padding(.horizontal, 10)
        .frame(width: width)
        .onAppear { isFocused = true }
    }
}

/// A clear pane in front of the sky.
struct SkyCard<Content: View>: View {
    let radius: CGFloat
    @ViewBuilder let content: Content
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        RoundedRectangle(cornerRadius: radius)
            .fill(.white.opacity(scheme == .dark ? 0.08 : 0.66))
            .overlay { RoundedRectangle(cornerRadius: radius).strokeBorder(.white.opacity(scheme == .dark ? 0.1 : 0.9)) }
            // Only of the pane. With the picture on it, the system would have to find out its outline again for every image.
            .shadow(color: .black.opacity(scheme == .dark ? 0.3 : 0.07), radius: 16, y: 7)
            .overlay { content }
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
                        ChangeDate(date: item.modified)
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
        // Without a shape for its corners, because the system would cut them off all the time and not only on the way.
        .matchedTransitionSource(id: item.id, in: namespace)
    }
}

/// How long ago something was changed. That stays true for as long as somebody looks at it.
private struct ChangeDate: View {
    let date: Date
    /// Going back to the main menu is a reason to look again.
    @Environment(\.isCovered) private var isCovered

    var body: some View {
        _ = isCovered
        return TimelineView(.everyMinute) { _ in
            // Within the first minute the seconds would not be true for long.
            Text((Date.now.timeIntervalSince(date) < 60 ? .now : date).formatted(.relative(presentation: .named)))
        }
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
