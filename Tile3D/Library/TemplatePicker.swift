import SwiftUI

/// Lets people begin with nothing, with tiles of stone, with a picture or with something they saved themselves.
struct TemplatePicker: View {
    /// Called with the choice, right before the picker closes itself. Closing it without a choice calls nothing.
    let choose: (NewProject) -> Void
    private let shelf = Shelf.templates
    @State private var path: [SheetPicture]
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
                        ForEach(Starter.allCases, id: \.self) { starter in
                            StarterButton(starter: starter, start: finish) { path = [$0] } label: {
                                ModelCard(title: Text(starter.title)) { StarterPicture(starter: starter).padding(26) }
                            }
                        }
                    }
                    if !shelf.items.isEmpty {
                        VStack(alignment: .leading, spacing: 14) {
                            Text("My Templates").font(.title3.bold()).accessibilityAddTraits(.isHeader)
                            grid {
                                ForEach(shelf.items) { item in
                                    Button { open(item) } label: { ModelCard(title: Text(item.name)) { SavedPicture(item: item, in: shelf) } }
                                        .buttonStyle(CardButtonStyle())
                                        .accessibilityLabel(item.name)
                                        .shelfMenu(item, in: shelf) { problem = $0 }
                                }
                            }
                        }
                    }
                }
                .padding(24)
            }
            .scrollBounceBehavior(.basedOnSize)
            .navigationTitle("New Project")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(role: .cancel) { dismiss() } }
            }
            .navigationDestination(for: SheetPicture.self) { picture in
                SheetSetup(picture: picture) { finish(NewProject(project: $0.project(), name: $0.name)) }
            }
        }
        .presentationSizing(ChooserSizing(isSmall: path.isEmpty && shelf.items.isEmpty))
        .tells($problem)
        .task { await shelf.reload() }
    }

    private func grid(@ViewBuilder content: () -> some View) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 20, alignment: .top), count: 3), alignment: .leading, spacing: 20) { content() }
    }

    private func open(_ item: ProjectItem) {
        Task {
            do { finish(NewProject(project: try await ProjectPackage.load(item.url), name: item.name, picture: shelf.picture(of: item))) } catch {
                problem = Editor.Problem(title: "The template can’t be opened.", error)
            }
        }
    }

    private func finish(_ project: NewProject) {
        choose(project)
        dismiss()
    }
}

/// Three cards need little room. A picture to set up and templates of somebody's own need more.
private struct ChooserSizing: PresentationSizing {
    let isSmall: Bool

    func proposedSize(for root: PresentationSizingRoot, context: PresentationSizingContext) -> ProposedViewSize {
        isSmall ? ProposedViewSize(width: 660, height: 340) : PagePresentationSizing.page.proposedSize(for: root, context: context)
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
