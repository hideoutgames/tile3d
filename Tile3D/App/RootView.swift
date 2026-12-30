import SwiftUI

/// The main menu, with the open project on top of it.
struct RootView: View {
    @State private var front = ProjectWindow()
    /// The project that is still on the screen while it goes away.
    @State private var last: ProjectSession?
    /// What the system calls this window.
    @State private var window: String?
    /// A project that was closed and could not be saved. It stays alive until somebody has decided what happens to it.
    @State private var unsaved: ProjectSession?
    @Namespace private var namespace
    @Environment(\.scenePhase) private var phase

    var body: some View {
        HomeView(namespace: namespace, open: front.open, openFile: { front.open(Shelf.item(at: $0)) })
            .environment(\.isCovered, front.session != nil)
            .gesture(TouchWatch { if $0 { front.stayInMenu() } })
            .modifier(unsavedAlert(isActive: front.session == nil))
            // With the project itself as its item, the way from one to another would lead through the main menu.
            .fullScreenCover(isPresented: Binding { front.session != nil } set: { if !$0 { front.session = nil } }, onDismiss: { last = front.session }) {
                if let session = front.session ?? last {
                    ZStack {
                        // Nothing of one project may stay there for the next one.
                        EditorScreen(session: session, close: front.close).id(session.id).transition(.opacity)
                    }
                    .animation(.easeInOut(duration: 0.25), value: session.id)
                    .environment(front)
                    .navigationTransition(.zoom(sourceID: session.source, in: namespace))
                    // Drags belong to the canvas.
                    .interactiveDismissDisabled()
                    .background { DismissGuard() }
                    .modifier(unsavedAlert(isActive: true))
                }
            }
            // The menus and shortcuts for a keyboard only hear what the window itself says, and nothing from a view that covers it.
            .focusedSceneValue(\.editor, front.session?.editor)
            .focusedSceneValue(\.projectName, front.session?.item.name)
            // The system can take the editor away as well, so closing happens here and nowhere else.
            .onChange(of: front.session) { old, new in
                last = new ?? old
                if let old { leave(old) }
            }
            .onOpenURL { url in
                front.session = nil
                // The main menu turns pictures into new projects, and takes 3D files into the library.
                if !url.isPicture, !ModelImport.canImport(url) { front.open(Shelf.item(at: url)) }
            }
            .alert("The project can’t be opened.", isPresented: $front.failed) {}
            .background { WindowFinder { window = $0 } }
            .task(id: window) {
                guard let window else { return }
                front.connect(to: window, among: Set(UIApplication.shared.openSessions.map(\.persistentIdentifier)))
                await ProjectStore.shared.reload()
                front.returnToLast(of: ProjectStore.shared.items + Shelf.objects.items)
            }
            .task(id: front.session?.item.id) { await front.follow() }
            .onChange(of: phase) {
                if phase != .active { front.note() }
                Task {
                    if phase == .active {
                        await ProjectStore.shared.reload()
                        await Shelf.objects.reload()
                    } else {
                        await front.session?.save()
                    }
                }
            }
            .preferredColorScheme(CanvasSettings.shared.appearance.scheme)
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
            Button("Back to Project", role: .cancel) { front.session = session }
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
        .alertInTurn(Text("Both versions are kept."), isPresented: Binding { session.conflict != nil } set: { if !$0 { session.conflict = nil } }, presenting: session.conflict) { _ in
        } message: { conflict in
            if let device = conflict.device {
                Text("“\(session.name)” was also changed on “\(device)”. That version is now called “\(conflict.copy.name)”.")
            } else {
                Text("“\(session.name)” was also changed on another device. That version is now called “\(conflict.copy.name)”.")
            }
        }
    }
}
