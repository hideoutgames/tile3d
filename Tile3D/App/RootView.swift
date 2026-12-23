import SwiftUI

/// The main menu, with the open project on top of it.
struct RootView: View {
    @State private var session: ProjectSession?
    @State private var isOpening = false
    @State private var failed = false
    /// A project that was closed and could not be saved. It stays alive until somebody has decided what happens to it.
    @State private var unsaved: ProjectSession?
    /// The project to return to when the system closed the app in the background.
    @SceneStorage("project") private var last: String?
    @Namespace private var namespace
    @Environment(\.scenePhase) private var phase

    var body: some View {
        HomeView(namespace: namespace, open: open, openFile: { open(Shelf.item(at: $0)) })
            .environment(\.isCovered, session != nil)
            .modifier(unsavedAlert(isActive: session == nil))
            .fullScreenCover(item: $session) { session in
                EditorScreen(session: session, close: close)
                    .navigationTransition(.zoom(sourceID: session.source, in: namespace))
                    // Drags belong to the canvas.
                    .interactiveDismissDisabled()
                    .background { DismissGuard() }
                    .modifier(unsavedAlert(isActive: true))
            }
            // The system can take the editor away as well, so closing happens here and nowhere else.
            .onChange(of: session) { old, _ in if let old { leave(old) } }
            .onOpenURL { url in
                close()
                // The main menu turns pictures into new projects, and takes 3D files into the library.
                if !url.isPicture, !ModelImport.canImport(url) { open(Shelf.item(at: url)) }
            }
            .alert("The project can’t be opened.", isPresented: $failed) {}
            .task {
                await ProjectStore.shared.reload()
                if session == nil, let last, let item = (ProjectStore.shared.items + Shelf.objects.items).first(where: { $0.id == last }) { open(item) }
            }
            .onChange(of: phase) {
                Task {
                    if phase == .active {
                        await ProjectStore.shared.reload()
                        await Shelf.objects.reload()
                    } else {
                        await session?.save()
                    }
                }
            }
            .preferredColorScheme(CanvasSettings.shared.appearance.scheme)
    }

    private func open(_ item: ProjectItem) {
        guard !isOpening else { return }
        isOpening = true
        Task {
            let file = ProjectFile(item.url)
            if await file.openProject() {
                session = ProjectSession(file: file, item: item, store: Shelf.store(of: item))
                last = item.id
            } else {
                failed = true
            }
            isOpening = false
        }
    }

    private func close() {
        session = nil
        last = nil
    }

    /// Saves a project that is no longer on screen, and lets go of it as soon as everything is safe.
    private func leave(_ session: ProjectSession) {
        Task {
            guard await !session.close() else { return }
            // The question comes up here, and not once more after going back.
            session.showsProblem = false
            unsaved = session
        }
    }

    private func unsavedAlert(isActive: Bool) -> some ViewModifier {
        SaveAlert(session: unsaved, isShown: Binding { isActive && unsaved != nil } set: { if !$0 { unsaved = nil } }) { session in
            leave(session)
        } saveCopy: { session in
            Task { if await session.saveCopy() { leave(session) } else { unsaved = session } }
        } others: { session in
            Button("Discard Changes", role: .destructive) { session.discard() }
            // Without a button like this, the system adds one that does nothing, and the changes would be gone.
            Button("Back to Project", role: .cancel) { (self.session, last) = (session, session.item.id) }
        }
    }
}

extension EnvironmentValues {
    /// Whether an open project hides the main menu. The menu stays alive below it, so it has to stop moving by itself.
    @Entry var isCovered = false
}

/// The editor with its bar at the top.
private struct EditorScreen: View {
    @Bindable var session: ProjectSession
    let close: () -> Void

    private var warning: (() -> Void)? {
        guard session.problem != nil else { return nil }
        return { session.remind() }
    }

    var body: some View {
        NavigationStack {
            EditorView(editor: session.editor, share: session.item.url, warn: warning, close: close)
                .navigationTitle($session.name)
        }
        .modifier(SaveAlert(session: session.problem == nil ? nil : session, isShown: $session.showsProblem) { session in
            Task { await session.save() }
        } saveCopy: { session in
            Task { await session.saveCopy() }
        } others: { _ in
            Button("Not Now", role: .cancel) {}
        })
        .alert("Both versions are kept.", isPresented: Binding { session.conflict != nil } set: { if !$0 { session.conflict = nil } }, presenting: session.conflict) { _ in
        } message: { conflict in
            if let device = conflict.device {
                Text("“\(session.name)” was also changed on “\(device)”. That version is now called “\(conflict.copy.name)”.")
            } else {
                Text("“\(session.name)” was also changed on another device. That version is now called “\(conflict.copy.name)”.")
            }
        }
    }
}
