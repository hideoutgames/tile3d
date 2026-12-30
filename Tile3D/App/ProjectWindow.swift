import Observation
import SwiftUI

/// Opens the projects of one window, and brings the last one back when the app was gone in the meantime.
///
/// The system has a memory for such things, but only writes it down when the app leaves the screen. After a crash it would bring back whatever
/// was open the time before.
@Observable
final class ProjectWindow {
    /// The project on screen. Nil while the main menu is there.
    var session: ProjectSession?
    /// Whether a project could not be opened.
    var failed = false

    /// The project that is on its way. Whoever chooses another one meanwhile gets that.
    @ObservationIgnored private var wanted: ProjectItem.ID?
    /// Whether nobody has asked for it, because it was open the last time.
    @ObservationIgnored private var isReturning = false
    /// The projects that somebody has left for a while, to change something in the library. The last one comes last.
    @ObservationIgnored private var left: [ProjectItem] = []
    /// What the system calls the window.
    @ObservationIgnored private var id: String?
    /// The place of the project that was open when the app stopped.
    @ObservationIgnored private var last: String?
    @ObservationIgnored private let defaults: UserDefaults
    private static let key = "projects.open"

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    /// Which project each window has open, by its place.
    private var known: [String: String] {
        get { defaults.dictionary(forKey: Self.key) as? [String: String] ?? [:] }
        set { defaults.set(newValue, forKey: Self.key) }
    }

    /// Called as soon as the window is there. Those that somebody has closed for good are forgotten.
    ///
    /// The project is only noted again after it has been open for a moment. If it takes the app down before that, the next start leads to the main
    /// menu.
    func connect(to window: String, among windows: Set<String>) {
        (id, last) = (window, known[window])
        known = known.filter { $0.key != window && windows.contains($0.key) }
    }

    // MARK: Opening

    func open(_ item: ProjectItem) {
        left = []
        load(item)
    }

    /// Opens something from the library, and comes back to this project when that is closed.
    func visit(_ item: ProjectItem) {
        guard let session, session.item.id != item.id else { return }
        left.append(session.item)
        load(item)
    }

    /// Closes the project on the screen.
    func close() {
        if let last = left.popLast() { load(last) } else { session = nil }
    }

    private func load(_ item: ProjectItem) {
        guard wanted != item.id else { return }
        (wanted, isReturning) = (item.id, false)
        Task {
            let file = ProjectFile(item.url), isOpen = await file.openProject()
            guard wanted == item.id else {
                if isOpen { await file.closeWithoutSaving() }
                return
            }
            (wanted, isReturning) = (nil, false)
            // Whoever cannot go on somewhere else stays where they are. The main menu is always there.
            if isOpen { session = ProjectSession(file: file, item: item, store: Shelf.store(of: item)) } else { (failed, left) = (true, []) }
        }
    }

    /// Goes on where the app was when it stopped.
    func returnToLast(of items: [ProjectItem]) {
        guard session == nil, wanted == nil, let last, let item = items.first(where: { Self.place(of: $0) == last }) else { return }
        open(item)
        isReturning = true
    }

    /// Whoever does something in the main menu does not want to end up somewhere else.
    func stayInMenu() { if isReturning { (wanted, isReturning) = (nil, false) } }

    // MARK: Remembering

    /// Notes what is open as soon as that has gone well for a moment. Called again whenever the project changes, or its place.
    func follow() async {
        if session != nil, id.flatMap({ known[$0] }) == nil { try? await Task.sleep(for: .seconds(2)) }
        if !Task.isCancelled { note() }
    }

    func note() {
        let place = session.map { Self.place(of: $0.item) }
        guard let id, known[id] != place else { return }
        known[id] = place
    }

    /// The folder of the app is somewhere else after every update, so that part is left out.
    private static func place(of item: ProjectItem) -> String { item.id.replacing(URL.homeDirectory.standardizedFileURL.path(percentEncoded: false), with: "~/") }
}

/// Tells which window a view is in, by the name that the system has for it.
struct WindowFinder: UIViewRepresentable {
    let found: (String) -> Void

    func makeUIView(context: Context) -> Finder {
        let view = Finder()
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: Finder, context: Context) { view.found = found }

    final class Finder: UIView {
        var found: (String) -> Void = { _ in }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard let id = window?.windowScene?.session.persistentIdentifier else { return }
            // Not in the middle of an update.
            Task { [weak self] in self?.found(id) }
        }
    }
}
