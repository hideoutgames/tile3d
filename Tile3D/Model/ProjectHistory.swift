import Foundation
import Synchronization

/// Every step of a project, back to the very first one, and those that were taken back. It is saved with the project, so that nobody ever
/// loses a step.
///
/// Somebody who goes back and does something else starts a new branch. The steps that were there before stay with the state where both begin.
nonisolated struct ProjectHistory: Sendable {
    /// Earlier states. The one before the present comes last.
    private(set) var past = Steps()
    /// Later states, after steps were taken back. The one after the present comes last.
    private(set) var future = Steps()
    /// Other steps that also begin at the present state. The ones that were left last come first.
    private(set) var branches: [Steps] = []
    /// The next step replaces the one that was just taken back, so nobody will miss that.
    private var replacesFuture = false

    /// What all steps of a project may take up on disk, in bytes. That is enough for years of work, and still not too much for iCloud.
    static let limit = 256 << 20
    /// Each branch has files of its own, and saving has to touch all of them.
    static let mostBranches = 100

    init() {}

    init(past: Steps, future: Steps, branches: [Steps] = []) { (self.past, self.future, self.branches) = (past, future, branches) }

    var isEmpty: Bool { past.isEmpty && future.isEmpty && branches.isEmpty }
    /// All pages, also those of branches.
    var pages: [HistoryPage] { ([past, future] + branches).flatMap(\.allPages) }

    // MARK: Steps

    /// Remembers what was there before a change.
    mutating func add(_ step: ProjectMemory, _ name: StepName? = nil) {
        if !future.isEmpty, !replacesFuture { branches.insert(future, at: 0) }
        past.add(step, StepNote(name: name, branches: branches))
        (future, branches, replacesFuture) = (Steps(), [], false)
        trim()
    }

    /// Puts something else in place of the last step, because more has changed in the same moment.
    mutating func replaceLast(with step: ProjectMemory, _ name: StepName?) {
        guard let last = past.takeLast() else { return add(step, name) }
        past.add(step, StepNote(name: name, branches: last.note.branches))
    }

    /// Makes room in the memory after everything has been saved. The last page of each direction will be needed again soon.
    func rest() {
        let needed = Set([past, future].compactMap { $0.pages.last?.id })
        for page in pages where !needed.contains(page.id) { page.rest() }
    }

    /// The state before the last change.
    mutating func stepBack(from present: Project) -> Project? { step(from: present, along: \.past, leaving: \.future) }

    /// The state after the change that was taken back last.
    mutating func stepForward(from present: Project) -> Project? { step(from: present, along: \.future, leaving: \.past) }

    /// The state before the last change, which is about to be made again in another way.
    mutating func stepBackToReplace(from present: Project) -> Project? {
        let result = stepBack(from: present)
        replacesFuture = result != nil
        return result
    }

    private mutating func step(from present: Project, along way: WritableKeyPath<Self, Steps>, leaving others: WritableKeyPath<Self, Steps>) -> Project? {
        replacesFuture = false
        guard let last = self[keyPath: way].takeLast(), let result = last.memory?.restored(from: present), result.isSound else {
            // These steps belong to another project, or their file is broken. All others start from them, so they are of no use either.
            self[keyPath: way] = Steps()
            return nil
        }
        self[keyPath: others].add(ProjectMemory(present, comparedTo: result), StepNote(name: last.note.name, branches: branches))
        branches = last.note.branches
        return result
    }

    // MARK: States

    /// How many states there are to go to. The first one is before all steps.
    var stateCount: Int { past.count + 1 + future.count }
    /// The number of the present state.
    var position: Int { past.count }

    /// Goes to any state, back or forward. Nil when it is the present one, or when there is no way at all.
    mutating func go(to state: Int, from present: Project) -> Project? {
        var result: Project?
        while position != state, let next = position > state ? stepBack(from: result ?? present) : stepForward(from: result ?? present) { result = next }
        return result
    }

    /// Goes to the end of the next branch that begins at a state. The steps that were there until now become a branch themselves, so
    /// doing this again and again leads through all of them.
    mutating func switchBranch(at state: Int, from present: Project) -> Project? {
        let start = go(to: state, from: present)
        guard position == state, !branches.isEmpty else { return start }
        let next = branches.removeFirst()
        if !future.isEmpty { branches.append(future) }
        future = next
        return go(to: stateCount - 1, from: start ?? present) ?? start
    }

    /// What a list shows of a state.
    struct State: Identifiable, Equatable, Sendable {
        /// Its number, from the first one on.
        let id: Int
        /// What led to it. Nil for the first one, and for steps of older versions that nobody has looked into yet.
        var name: StepName?
        /// How many other branches begin here.
        var branchCount: Int
    }

    /// All states in the order in which they were made.
    var states: [State] {
        let before = past.notes, after = Array(future.notes.reversed())
        // A step before the present keeps the state that it started from, and one after it the state that it leads to.
        let names = [nil] + before.map(\.name) + after.map(\.name), rows = before.map(\.branches.count) + [branches.count] + after.map(\.branches.count)
        return zip(names, rows).enumerated().map { State(id: $0, name: $1.0, branchCount: $1.1) }
    }

    /// Looks into steps of older versions, which nobody has named, to find out what they are about. The latest come first. Takes a while for
    /// each page, so it belongs into the background, and says when there is something new to show.
    func findNames(_ found: () -> Void) {
        for page in ([past, future] + branches).flatMap({ $0.pages.reversed() }) where page.findNames() {
            guard !Task.isCancelled else { return }
            found()
        }
    }

    // MARK: Room

    /// Branches that were left long ago go first, and only then the oldest steps.
    private mutating func trim() {
        while past.branchCount > Self.mostBranches, past.dropOldestBranch() {}
        while past.branchCount > 0, pages.reduce(0, { $0 + $1.size }) > Self.limit, past.dropOldestBranch() {}
        past.trim(to: Self.limit)
    }

    /// Steps in one direction, in pages. A full page never changes again, so saving only has to write the last one.
    struct Steps: Sendable {
        private(set) var pages: [HistoryPage] = []

        init(_ pages: [HistoryPage] = []) { self.pages = pages }

        var isEmpty: Bool { pages.isEmpty }
        var count: Int { pages.reduce(0) { $0 + $1.count } }
        var notes: [StepNote] { pages.flatMap(\.namedNotes) }
        /// How many branches begin somewhere on the way, and on theirs.
        var branchCount: Int { pages.reduce(0) { $0 + $1.branchCount } }
        /// With the pages of all branches that begin somewhere on the way.
        var allPages: [HistoryPage] { pages.flatMap { page in page.branchCount == 0 ? [page] : [page] + page.notes.flatMap(\.branches).flatMap(\.allPages) } }

        mutating func add(_ step: ProjectMemory, _ note: StepNote) {
            if let last = pages.last, !last.isFull, let steps = last.steps {
                pages[pages.count - 1] = HistoryPage(steps + [step], last.namedNotes + [note])
            } else {
                pages.append(HistoryPage([step], [note]))
            }
        }

        /// The memory is missing when the file is broken.
        mutating func takeLast() -> (memory: ProjectMemory?, note: StepNote)? {
            guard let page = pages.popLast(), case let notes = page.namedNotes, let note = notes.last else { return nil }
            guard var steps = page.steps, let step = steps.popLast() else { return (nil, note) }
            if !steps.isEmpty { pages.append(HistoryPage(steps, notes.dropLast())) }
            return (step, note)
        }

        /// Lets go of the oldest pages when all of them together get too large.
        fileprivate mutating func trim(to limit: Int) {
            var size = 0
            guard let last = pages.lastIndex(where: { page in
                size += page.size
                return size > limit
            }) else { return }
            pages.removeFirst(last + 1)
        }

        fileprivate mutating func dropOldestBranch() -> Bool {
            guard let page = pages.firstIndex(where: { $0.branchCount > 0 }), let step = pages[page].notes.firstIndex(where: { !$0.branches.isEmpty }) else { return false }
            var notes = pages[page].namedNotes
            notes[step].branches.removeLast()
            pages[page] = pages[page].with(notes)
            return true
        }
    }
}

/// What the list of steps knows about one of them without unpacking it.
nonisolated struct StepNote: Sendable {
    /// Nil for steps of older versions, which did not write it down.
    var name: StepName?
    /// Other steps that also begin at the state that this one keeps. The ones that were left last come first.
    var branches: [ProjectHistory.Steps] = []
}

/// Some steps that share a file. They are only unpacked when somebody goes back that far.
nonisolated final class HistoryPage: Sendable {
    /// The name of the file. A page with other steps is another page.
    let id: UUID
    /// One for every step.
    let notes: [StepNote]
    /// How many branches begin at one of its steps, and at theirs.
    let branchCount: Int
    let isFull: Bool
    private let content: Mutex<Content>

    private struct Content {
        /// At least one of them is there.
        var steps: [ProjectMemory]?
        var file: Data?
        /// What the steps are about, when somebody has looked into a page without names.
        var names: [StepName]?
    }

    private static let fullCount = 64
    /// In bytes, before anything is packed.
    private static let fullSize = 6 << 20

    var count: Int { notes.count }

    private init(id: UUID, notes: [StepNote], isFull: Bool, content: Content) {
        (self.id, self.notes, self.isFull) = (id, notes, isFull)
        branchCount = notes.reduce(0) { $0 + $1.branches.reduce(0) { $0 + 1 + $1.branchCount } }
        self.content = Mutex(content)
    }

    convenience init(_ steps: [ProjectMemory], _ notes: [StepNote]) {
        let isFull = steps.count >= Self.fullCount || steps.reduce(0) { $0 + $1.pixelCount * 4 + $1.shapeCount * 64 } > Self.fullSize
        self.init(id: UUID(), notes: notes, isFull: isFull, content: Content(steps: steps))
    }

    /// A page from a file.
    convenience init(id: UUID, notes: [StepNote], file: Data) {
        // Nobody knows how large it is before it is unpacked, and a new page costs nothing.
        self.init(id: id, notes: notes, isFull: true, content: Content(file: file))
    }

    /// The same steps in the same file, with something else known about them.
    func with(_ notes: [StepNote]) -> HistoryPage {
        let content = content.withLock { $0 }
        return HistoryPage(id: id, notes: notes, isFull: isFull, content: content)
    }

    /// The notes with everything that is known about their names by now.
    var namedNotes: [StepNote] {
        guard let names = content.withLock({ $0.names }) else { return notes }
        return zip(notes, names).map { StepNote(name: $0.name ?? $1, branches: $0.branches) }
    }

    /// Finds names for steps without one. Returns whether there were any.
    fileprivate func findNames() -> Bool {
        let (known, isResting) = content.withLock { ($0.names != nil, $0.steps == nil) }
        guard !known, notes.contains(where: { $0.name == nil }), let names = steps?.map(StepName.init) else { return false }
        content.withLock { content in
            content.names = names
            if isResting { content.steps = nil }
        }
        return true
    }

    /// What it takes up on disk, as far as that is known.
    var size: Int { content.withLock { $0.file?.count ?? 0 } }

    /// The step that is taken back first comes last. Nil when the file is broken.
    var steps: [ProjectMemory]? {
        let (known, file) = content.withLock { ($0.steps, $0.file) }
        if let known { return known }
        guard let file, let data = try? (file as NSData).decompressed(using: .lzfse) as Data,
              let steps = try? PropertyListDecoder().decode(StoredSteps.self, from: data).memories, steps.count == count else { return nil }
        content.withLock { $0.steps = steps }
        return steps
    }

    /// Packs the steps for the file. Takes a while, so it belongs into the background.
    func packed() throws -> Data {
        let (known, steps) = content.withLock { ($0.file, $0.steps) }
        if let known { return known }
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let file = try (encoder.encode(StoredSteps(steps ?? [])) as NSData).compressed(using: .lzfse) as Data
        content.withLock { $0.file = file }
        return file
    }

    /// Makes room in the memory. The steps are unpacked again when somebody needs them.
    func rest() {
        content.withLock { if $0.file != nil { $0.steps = nil } }
    }
}

nonisolated extension Project {
    /// Whether everything fits together, for states that come out of a file.
    fileprivate var isSound: Bool { !objects.isEmpty && allLayers.allSatisfy(\.mesh.isSound) }
}
