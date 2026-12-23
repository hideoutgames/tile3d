import Foundation
import Synchronization

/// Every step of a project, back to the very first one, and those that were taken back. It is saved with the project, so that nobody ever
/// loses a step.
nonisolated struct ProjectHistory: Sendable {
    /// Earlier states. The one before the present comes last.
    private(set) var past = Steps()
    /// Later states, after steps were taken back. The one after the present comes last.
    private(set) var future = Steps()

    /// What all steps of a project may take up on disk, in bytes. That is enough for years of work, and still not too much for iCloud.
    static let limit = 256 << 20

    init() {}

    init(past: Steps, future: Steps) { (self.past, self.future) = (past, future) }

    var isEmpty: Bool { past.isEmpty && future.isEmpty }
    var pages: [HistoryPage] { past.pages + future.pages }

    /// Remembers what was there before a change. Whatever was taken back before that is gone.
    mutating func add(_ step: ProjectMemory) {
        future = Steps()
        past.add(step)
        past.trim(to: Self.limit)
    }

    /// Forgets the last step, because another one takes its place.
    mutating func removeLast() { _ = past.takeLast() }

    /// Makes room in the memory after everything has been saved. The last page of each direction will be needed again soon.
    func rest() {
        for steps in [past, future] { for page in steps.pages.dropLast() { page.rest() } }
    }

    /// The state before the last change.
    mutating func stepBack(from present: Project) -> Project? { Self.step(from: present, along: &past, leaving: &future) }

    /// The state after the change that was taken back last.
    mutating func stepForward(from present: Project) -> Project? { Self.step(from: present, along: &future, leaving: &past) }

    private static func step(from present: Project, along steps: inout Steps, leaving others: inout Steps) -> Project? {
        guard let result = steps.takeLast()?.restored(from: present), result.isSound else {
            // These steps belong to another project, or their file is broken. All others start from them, so they are of no use either.
            steps = Steps()
            return nil
        }
        others.add(ProjectMemory(present, comparedTo: result))
        return result
    }

    /// Steps in one direction, in pages. A full page never changes again, so saving only has to write the last one.
    struct Steps: Sendable {
        private(set) var pages: [HistoryPage] = []

        init(_ pages: [HistoryPage] = []) { self.pages = pages }

        var isEmpty: Bool { pages.isEmpty }
        var count: Int { pages.reduce(0) { $0 + $1.count } }

        mutating func add(_ step: ProjectMemory) {
            if let last = pages.last, !last.isFull, let steps = last.steps {
                pages[pages.count - 1] = HistoryPage(steps + [step])
            } else {
                pages.append(HistoryPage([step]))
            }
        }

        mutating func takeLast() -> ProjectMemory? {
            guard let page = pages.popLast(), var steps = page.steps, let step = steps.popLast() else { return nil }
            if !steps.isEmpty { pages.append(HistoryPage(steps)) }
            return step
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
    }
}

/// Some steps that share a file. They are only unpacked when somebody goes back that far.
nonisolated final class HistoryPage: Sendable {
    /// The name of the file. A page with other steps is another page.
    let id: UUID
    let count: Int
    let isFull: Bool
    private let content: Mutex<Content>

    private struct Content {
        /// At least one of them is there.
        var steps: [ProjectMemory]?
        var file: Data?
    }

    private static let fullCount = 64
    /// In bytes, before anything is packed.
    private static let fullSize = 6 << 20

    init(_ steps: [ProjectMemory]) {
        (id, count) = (UUID(), steps.count)
        isFull = steps.count >= Self.fullCount || steps.reduce(0) { $0 + $1.pixelCount * 4 + $1.shapeCount * 64 } > Self.fullSize
        content = Mutex(Content(steps: steps))
    }

    /// A page from a file.
    init(id: UUID, count: Int, file: Data) {
        (self.id, self.count) = (id, count)
        // Nobody knows how large it is before it is unpacked, and a new page costs nothing.
        isFull = true
        content = Mutex(Content(file: file))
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
