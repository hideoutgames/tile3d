import Foundation

/// Everything that has ever been done to a project as a single list, whatever was taken back in between, and the way to each state in it.
nonisolated extension ProjectHistory {
    /// The state before all steps.
    static let beginning = UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1))

    /// What the list shows of a state.
    struct State: Identifiable, Equatable, Sendable {
        enum Place: Sendable {
            /// On the way that has led to the present.
            case past
            case present
            /// Taken back. Redo leads there, as long as nothing else is done.
            case ahead
            /// Taken back, and then something else was done.
            case aside
        }

        /// The one of the step that has led there.
        let id: UUID
        /// What led to it. Nil for the first one, and for steps of older versions that nobody has looked into yet.
        var name: StepName?
        var time: Date?
        var place: Place
        /// The state on the way to the present, or that itself, from where one gets to this one. This many steps come before that.
        fileprivate(set) var root: Int

        var isTakenBack: Bool { place == .ahead || place == .aside }
    }

    /// The id of the present state.
    var present: State.ID { past.last?.id ?? Self.beginning }

    /// All states in the order in which they were made. Where somebody took steps back and did something else, those steps come first.
    var timeline: [State] {
        var result = [State(id: Self.beginning, place: past.isEmpty ? .present : .past, root: 0)], root = 0
        func add(_ note: StepNote, _ place: State.Place) { result.append(State(id: note.id, name: note.name, time: note.time, place: place, root: root)) }
        func add(_ branches: [Steps]) {
            for branch in branches.reversed() {
                for note in branch.notes.reversed() {
                    add(note, .aside)
                    add(note.branches)
                }
            }
        }
        let notes = past.notes
        for (number, note) in notes.enumerated() {
            // These begin before the step.
            add(note.branches)
            root = number + 1
            add(note, root == notes.count ? .present : .past)
        }
        add(branches)
        for note in future.notes.reversed() {
            add(note, .ahead)
            add(note.branches)
        }
        return result
    }

    // MARK: Chapters

    /// Some minutes of work, which the list shows as one row.
    struct Chapter: Identifiable, Equatable, Sendable {
        /// In the order in which they were made. There is at least one.
        fileprivate(set) var states: [State]

        /// It grows at its end, so its beginning stays the same.
        var id: State.ID { states[0].id }
        /// What the row shows a picture of.
        var last: State { states[states.count - 1] }
        /// The beginning is no step.
        var stepCount: Int { states.count(where: { $0.id != ProjectHistory.beginning }) }
        var isPresent: Bool { last.place == .present }
        var isTakenBack: Bool { states.allSatisfy(\.isTakenBack) }
    }

    /// Longer than this, and somebody has done something else in between.
    private static let pause: TimeInterval = 180
    private static let longestChapter: TimeInterval = 300
    /// Where nobody knows the time.
    private static let mostSteps = 64
    /// With so many steps in a row that were taken back, people may want to see where they led. Fewer are only corrections.
    private static let longDetour = 5

    /// Divides a timeline into chapters. The present ends one, and so does every place that people may want to go back to.
    static func chapters(of states: [State]) -> [Chapter] {
        var isDetour = [Bool](repeating: false, count: states.count), start = 0
        for index in states.indices {
            guard states[index].place == .aside else { start = index + 1; continue }
            let isEnd = index + 1 == states.count || states[index + 1].place != .aside
            if isEnd, index - start + 1 >= longDetour { for step in start...index { isDetour[step] = true } }
        }
        var result: [Chapter] = []
        for (index, state) in states.enumerated() {
            if let chapter = result.last, isDetour[index] == isDetour[index - 1], !begins(state, after: chapter) {
                result[result.count - 1].states.append(state)
            } else {
                result.append(Chapter(states: [state]))
            }
        }
        return result
    }

    private static func begins(_ state: State, after chapter: Chapter) -> Bool {
        let last = chapter.last
        if last.place == .present || state.name == .goBack { return true }
        guard last.id != beginning else { return false }
        guard let time = state.time, let before = last.time, let first = chapter.states.first(where: { $0.time != nil })?.time else {
            return (state.time == nil) != (last.time == nil) || chapter.states.count >= mostSteps
        }
        return time.timeIntervalSince(before) > pause || time.timeIntervalSince(first) > longestChapter
    }

    // MARK: Finding states

    /// A state on the way that has led to the present, to go on from there.
    struct Milestone: Sendable {
        fileprivate(set) var id: State.ID
        /// How many steps come before it.
        fileprivate(set) var number: Int
        fileprivate(set) var project: Project
    }

    /// Whether some states can be found from a milestone, which has to be on the way to the present for that. What begins right there was looked
    /// at when somebody came by.
    func leads(from milestone: Milestone, to states: [State]) -> Bool {
        milestone.number <= past.count && id(ofPast: milestone.number) == milestone.id && states.allSatisfy { $0.root < milestone.number }
    }

    /// The number of a state that has been taken back, to go there with `go(to:from:)`.
    func number(ofAhead id: State.ID) -> Int? { future.notes.reversed().firstIndex { $0.id == id }.map { past.count + 1 + $0 } }

    private func id(ofPast number: Int) -> State.ID {
        guard number > 0 else { return Self.beginning }
        var rest = number - 1
        for page in past.pages {
            if rest < page.count { return page.notes[rest].id }
            rest -= page.count
        }
        return Self.beginning
    }

    /// Works out what the project was like in some states, those close to the present first, and tells about each of them.
    ///
    /// A step only says what is different from the state after it, as seen from the present. So every way begins there, or at a milestone from
    /// before, and leads away from it. Returns the farthest place that it came by, to go on from there. States behind a broken file are left out.
    func find(_ wanted: Set<State.ID>, from present: Project, or milestone: Milestone? = nil, _ found: (State.ID, Project) async -> Void) async -> Milestone? {
        var missing = wanted

        func tell(_ id: State.ID, _ project: Project) async {
            guard missing.remove(id) != nil, project.isSound else { return }
            await found(id, project)
        }
        /// Goes along steps that lead on from a state, and into every branch on the way that somebody wants something of.
        func follow(_ steps: Steps, from start: Project) async {
            guard steps.leads(to: missing) else { return }
            var project = start
            for page in steps.pages.reversed() {
                guard let memories = page.steps else { return }
                for (memory, note) in zip(memories, page.notes).reversed() {
                    guard !Task.isCancelled, !missing.isEmpty else { return }
                    project = memory.restored(from: project)
                    await tell(note.id, project)
                    for branch in note.branches { await follow(branch, from: project) }
                }
                page.rest()
            }
        }

        var place = milestone ?? Milestone(id: self.present, number: past.count, project: present)
        if milestone == nil {
            await tell(place.id, present)
            await follow(future, from: present)
            for branch in branches { await follow(branch, from: present) }
        } else {
            await tell(place.id, place.project)
        }
        var first = past.count
        for page in past.pages.reversed() {
            first -= page.count
            guard first < place.number else { continue }
            guard !missing.isEmpty, let memories = page.steps else { return place }
            for number in (0..<place.number - first).reversed() {
                guard !Task.isCancelled, !missing.isEmpty else { return place }
                place.project = memories[number].restored(from: place.project)
                place.number -= 1
                place.id = number > 0 ? page.notes[number - 1].id : id(ofPast: place.number)
                await tell(place.id, place.project)
                for branch in page.notes[number].branches { await follow(branch, from: place.project) }
            }
            page.rest()
        }
        return place
    }
}

private nonisolated extension ProjectHistory.Steps {
    var last: StepNote? { pages.last?.notes.last }

    /// Whether one of these states is somewhere on this way, or on one that begins there.
    func leads(to wanted: Set<UUID>) -> Bool {
        !wanted.isEmpty && pages.contains { page in page.notes.contains { wanted.contains($0.id) || $0.branches.contains { $0.leads(to: wanted) } } }
    }
}
