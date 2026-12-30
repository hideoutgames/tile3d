import SwiftUI

/// Everything that was done to the project, and the look back at any of it.
///
/// Whoever looks back sees an earlier state on the canvas, but the project stays the way it is, also on disk. Nothing changes before they decide to
/// go back there, and that is a step like any other.
@Observable
final class HistoryController {
    typealias State = ProjectHistory.State
    typealias Chapter = ProjectHistory.Chapter

    @ObservationIgnored private unowned let editor: Editor

    init(editor: Editor) { self.editor = editor }

    // MARK: The list

    /// Counts up when steps of older versions have got a name.
    private var namesFound = 0
    @ObservationIgnored private var known: (changes: Int, names: Int, chapters: [Chapter])?

    /// Some minutes of work each, in the order in which they happened.
    var chapters: [Chapter] {
        let changes = editor.changeCount, names = namesFound
        if let known, known.changes == changes, known.names == names { return known.chapters }
        let chapters = ProjectHistory.chapters(of: editor.document.history.timeline)
        known = (changes, names, chapters)
        return chapters
    }

    /// Whether there are steps of older versions, which did not write down what they are called.
    var hasNamelessSteps: Bool { chapters.contains { $0.states.contains { $0.name == nil && $0.id != ProjectHistory.beginning } } }

    /// Looks into those steps. That takes a moment, and after the next save they are known.
    func findNames() async {
        guard hasNamelessSteps else { return }
        let history = editor.document.history
        let found = AsyncStream<Void> { news in
            let search = Task.detached(priority: .utility) {
                history.findNames { news.yield() }
                news.finish()
            }
            news.onTermination = { _ in search.cancel() }
        }
        for await _ in found { namesFound += 1 }
    }

    // MARK: Looking back

    /// An earlier state that takes the place of the project on the canvas.
    struct Look {
        let state: State
        let project: Project
    }

    private(set) var look: Look?
    /// What somebody wants to look at. With thousands of steps in between it takes a moment to get there.
    private(set) var goal: State?
    @ObservationIgnored private var search: Task<Void, Never>?

    /// While somebody looks back, nothing on the screen may change the project.
    var isLooking: Bool { goal != nil }
    /// The state that the canvas shows, or is about to show.
    var shown: State.ID { goal?.id ?? editor.document.history.present }

    func look(at state: State) {
        guard state.place != .present else { return stopLooking() }
        guard !editor.isInsideChange, state != goal else { return }
        editor.finishTyping?()
        editor.canvasController?.hover(nil)
        // These have controls of their own on the canvas.
        _ = (editor.references.putAway(), editor.lights.putAway(), editor.pictureCamera.putAway())
        search?.cancel()
        goal = state
        let history = editor.document.history, present = editor.project
        search = Task { [weak self] in
            var project: Project?
            _ = await Self.find([state.id], in: history, from: present) { project = $1 }
            guard !Task.isCancelled, let self else { return }
            guard let project else {
                goal = look?.state
                editor.notice = Editor.Notice(text: "This step can’t be shown", symbol: "exclamationmark.triangle", seconds: 2)
                return
            }
            look = Look(state: state, project: project)
        }
    }

    /// Shows the project as it is again.
    func stopLooking() {
        search?.cancel()
        (search, goal, look) = (nil, nil, nil)
    }

    /// Counts up when somebody goes back, so that the list can show where they are now.
    private(set) var returns = 0

    /// Makes the state on the canvas the present one.
    func goBack() {
        guard let look, look.state == goal else { return }
        stopLooking()
        editor.goBack(to: look)
        returns += 1
    }

    @concurrent private nonisolated static func find(
        _ states: Set<State.ID>, in history: ProjectHistory, from present: Project, or milestone: ProjectHistory.Milestone? = nil, _ found: @MainActor (State.ID, Project) async -> Void
    ) async -> ProjectHistory.Milestone? {
        await history.find(states, from: present, or: milestone) { await found($0, $1) }
    }

    // MARK: Pictures

    private struct Picture: Hashable {
        var state: State.ID
        /// On the flat sheet, the picture is that of the sheet. Otherwise it is the model.
        var sheet: UUID?
    }

    static let pictureSize: CGFloat = 56
    private var pictures: [Picture: CGImage] = [:]
    /// Rows on screen want one.
    @ObservationIgnored private var wanted: [State.ID: State] = [:]
    /// States that cannot be found, because a file is broken.
    @ObservationIgnored private var missing: Set<Picture> = []
    @ObservationIgnored private var drawing: Task<Void, Never>?
    /// How far the last search went, so that the next one can go on from there when somebody scrolls down.
    @ObservationIgnored private var milestone: ProjectHistory.Milestone?

    /// The sheet that people draw on right now, unless they paint on the model.
    var pictureSheet: UUID? { editor.mode == .pixel && !editor.pixels.paintsOnModel ? editor.activeSheet?.id : nil }

    func picture(of state: State) -> CGImage? { pictures[Picture(state: state.id, sheet: pictureSheet)] }

    func wantPicture(of state: State) {
        wanted[state.id] = state
        drawPictures()
    }

    func needPictureNoMore(of state: State) { wanted[state.id] = nil }

    private func drawPictures() {
        guard drawing == nil else { return }
        drawing = Task { [weak self] in
            // Rows that only rush by need none, and drawing must not hold up anybody at work.
            repeat { try? await Task.sleep(for: .milliseconds(120)) } while self?.editor.isBusy == true
            await self?.drawMissingPictures()
            guard let self else { return }
            drawing = nil
            if !undrawn.isEmpty { drawPictures() }
        }
    }

    private var undrawn: [State] {
        let sheet = pictureSheet
        return wanted.values.filter { state in
            let picture = Picture(state: state.id, sheet: sheet)
            return pictures[picture] == nil && !missing.contains(picture)
        }
    }

    private func drawMissingPictures() async {
        let states = undrawn, sheet = pictureSheet, history = editor.document.history
        guard !states.isEmpty else { return }
        let start = milestone.flatMap { history.leads(from: $0, to: states) ? $0 : nil }
        var left = Set(states.map(\.id))
        let end = await Self.find(left, in: history, from: editor.project, or: start) { [weak self] id, project in
            left.remove(id)
            guard let picture = await Self.draw(project, sheet: sheet) else { return }
            self?.pictures[Picture(state: id, sheet: sheet)] = picture
        }
        guard !Task.isCancelled else { return }
        missing.formUnion(left.map { Picture(state: $0, sheet: sheet) })
        // A new picture of the present is no reason to begin anew farther down.
        if let end, milestone.map({ end.number < $0.number || !history.leads(from: $0, to: []) }) ?? true { milestone = end }
        // Hundreds of them need no more memory than a single large sheet.
        if pictures.count > 400 { pictures = pictures.filter { wanted[$0.key.state] != nil } }
    }

    private static func draw(_ project: Project, sheet: UUID?) async -> CGImage? {
        let size = Int(pictureSize * 3)
        guard let sheet = project.sheets.first(where: { $0.id == sheet }) else { return await Renderer.picture(of: project, size: size)?.cgImage }
        return await shrunk(sheet.composite, to: size)
    }

    @concurrent private nonisolated static func shrunk(_ picture: PixelImage, to size: Int) async -> CGImage? {
        let scale = Double(size) / Double(max(picture.width, picture.height))
        guard scale < 1 else { return picture.cgImage }
        return UIImage(cgImage: picture.cgImage).preparingThumbnail(of: CGSize(width: max(Double(picture.width) * scale, 1), height: max(Double(picture.height) * scale, 1)))?.cgImage
    }

    /// The project came in anew, with another history.
    func reset() {
        stopLooking()
        drawing?.cancel()
        (drawing, milestone, known) = (nil, nil, nil)
        (pictures, missing) = ([:], [])
    }
}
