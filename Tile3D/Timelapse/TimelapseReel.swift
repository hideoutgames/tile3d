import Foundation
import simd

/// What a timelapse shows of the scene.
nonisolated enum TimelapseSubject: Hashable, Sendable {
    case scene
    /// An object, or everything in a folder. It is not there yet at the beginning.
    case only(UUID)

    func objects(in project: Project) -> [SceneObject] {
        guard case .only(let id) = self else { return project.objects }
        let family = project.family(ofFolder: id)
        return project.objects.filter { $0.id == id || $0.folder.map(family.contains) == true }
    }

    /// The scene without everything else.
    func part(of project: Project) -> Project {
        guard case .only = self else { return project }
        var result = project
        result.objects = objects(in: project)
        // A project is never quite empty.
        if result.objects.isEmpty { result.objects = [SceneObject(name: "", layers: [ModelLayer(name: "")])] }
        if !result.objects.contains(where: { $0.id == project.activeObjectID }) { result.activeObjectID = result.objects[0].id }
        return result
    }
}

/// How a project came to be: every step that has changed what it looks like, in the order in which they were made.
///
/// Whatever was taken back is left out, no matter how: with undo, with a way back in the history, or by hand. So a step only counts when it leads to
/// something that was not there before.
nonisolated struct TimelapseReel: Sendable {
    struct Moment: Sendable {
        /// How many steps led to it.
        var state: Int
        /// From where somebody looked at the model. Nil for steps of older versions.
        var view: StepView?
        /// Whether the step can be seen on the model.
        var changesModel: Bool
        /// The sheet that somebody drew on.
        var sheet: UUID?
        /// A few points that tell how much room the model needs, seen from any side.
        var points: [SIMD3<Float>]
    }

    /// Some steps that are in the memory together.
    struct Part: Sendable {
        /// The number of the state before them.
        var first: Int
        var pages: [HistoryPage]
        /// The state after them.
        var end: Project

        var last: Int { first + pages.reduce(0) { $0 + $1.count } }
    }

    let id = UUID()
    let subject: TimelapseSubject
    /// The first one is how the project began, and the last one is how it is now.
    let moments: [Moment]
    let parts: [Part]

    /// Whether anything ever happened.
    var isEmpty: Bool { moments.count < 2 }
    /// Whether some steps are only about pixels.
    var hasStrokes: Bool { moments.contains { $0.sheet != nil } }
    /// Whether at least one step knows from where somebody looked.
    var hasViews: Bool { moments.contains { $0.view != nil } }

    /// Every part keeps a state of the whole project, and with large sheets that adds up.
    static let mostParts = 24
    /// Steps of large projects are packed again as soon as nobody needs them, in bytes on disk.
    private static let large = 16 << 20

    private struct Record {
        var moment: Moment
        var look: UInt64
        var content: UInt64
    }

    /// Goes back through all steps, one after the other. That takes a moment, so it belongs into the background.
    @concurrent static func read(
        _ history: ProjectHistory, of present: Project, showing subject: TimelapseSubject = .scene, mostParts: Int = mostParts
    ) async throws -> TimelapseReel {
        let pages = history.past.pages, size = max((pages.count + mostParts - 1) / mostParts, 1), isLarge = pages.reduce(0) { $0 + $1.size } > large
        let mesher = LevelMesher()
        var reader = LookReader(subject, of: present), parts: [Part] = [], isComplete = true
        // The latest comes first in here.
        var records: [Record] = [], project = present, look = reader.look(of: present), number = history.past.count

        /// Whether all of them could be read.
        func goBack(through page: HistoryPage) throws -> Bool {
            guard let steps = page.steps else { return false }
            let start = (project, look, number, records.count)
            for (step, note) in zip(steps, page.notes).reversed() {
                try Task.checkCancellation()
                let earlier = step.restored(from: project, using: mesher)
                guard earlier.isSound else {
                    (project, look, number) = (start.0, start.1, start.2)
                    records.removeSubrange(start.3...)
                    return false
                }
                let drawn = Self.drawn(from: earlier, to: project).filter { look.sheets?.contains($0.sheet) ?? true }, isSeen = drawn.contains { reader.shows($0.area, of: $0.sheet, on: project) }, before = reader.look(of: earlier)
                let moment = Moment(state: number, view: note.view, changesModel: isSeen || before.model != look.model, sheet: drawn.first?.sheet, points: look.points)
                records.append(Record(moment: moment, look: look.whole, content: look.content))
                (project, look, number) = (earlier, before, number - 1)
            }
            if isLarge { page.rest() }
            return true
        }

        for start in stride(from: 0, to: pages.count, by: size).reversed() where isComplete {
            var part = Part(first: number, pages: [], end: project)
            for page in pages[start..<min(start + size, pages.count)].reversed() where isComplete {
                // Nobody gets past a broken file, so everything begins after it.
                isComplete = try goBack(through: page)
                if isComplete { (part.first, part.pages) = (number, [page] + part.pages) }
            }
            if !part.pages.isEmpty { parts.insert(part, at: 0) }
        }
        records.append(Record(moment: Moment(state: number, changesModel: true, points: look.points), look: look.whole, content: look.content))
        return TimelapseReel(subject: subject, moments: Self.path(records.reversed()), parts: parts)
    }

    /// The sheets with other pixels than before, and where those are.
    private static func drawn(from old: Project, to new: Project) -> [(sheet: UUID, area: PixelRect)] {
        new.sheets.compactMap { sheet in
            guard let before = old.sheets.first(where: { $0.id == sheet.id }) else { return nil }
            let area = sheet.change(since: before)
            return area.isEmpty ? nil : (sheet.id, area)
        }
    }

    /// The steps that led to the last one. Every state comes from the one in which it was made for the first time, so nobody loses anything by taking a
    /// look at an old state and going back to the new one, and whatever leads nowhere is left out.
    private static func path(_ records: some BidirectionalCollection<Record>) -> [Moment] {
        var known: [UInt64: (record: Record, origin: UInt64?)] = [:], origin: UInt64?
        for record in records {
            if known[record.content] == nil { known[record.content] = (record, origin) }
            origin = record.content
        }
        var path: [Record] = []
        while let content = origin, let state = known[content] {
            path.append(state.record)
            origin = state.origin
        }
        path.reverse()
        // Things may have been hidden or shown since then. Steps that nobody can see are none at all.
        return (path + [records.last].compactMap(\.self)).reduce(into: [Record]()) { if $0.last?.look != $1.look { $0.append($1) } }.map(\.moment)
    }
}

/// Brings the states of a reel back, best one after the other.
actor TimelapseStates {
    private let reel: TimelapseReel
    private var place: (part: Int, history: ProjectHistory, project: Project)?
    private let still = StillScene()
    private let mesher = LevelMesher()
    private var drawn: (state: Int, project: Project)?

    init(_ reel: TimelapseReel) { self.reel = reel }

    /// The project after so many steps. Nil when there is no way to it.
    func project(at state: Int) -> Project? {
        let parts = reel.parts
        // Where one part ends, the next one begins.
        guard let part = place.map(\.part).flatMap({ (parts[$0].first...parts[$0].last).contains(state) ? $0 : nil }) ?? parts.lastIndex(where: { $0.first <= state }) else { return nil }
        if place?.part != part { place = (part, ProjectHistory(past: ProjectHistory.Steps(parts[part].pages), future: ProjectHistory.Steps()), parts[part].end) }
        let number = state - parts[part].first
        if let next = place!.history.go(to: number, from: place!.project, using: mesher) { place!.project = next }
        return place!.history.position == number ? place!.project : nil
    }

    /// What a picture of it draws.
    func scene(at state: Int) -> Project? {
        if let drawn, drawn.state == state { return drawn.project }
        guard let project = project(at: state) else { return nil }
        let scene = still.joined(reel.subject.part(of: project).finished(), moving: [])
        drawn = (state, scene)
        return scene
    }
}
