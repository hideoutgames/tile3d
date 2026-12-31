import Foundation
import Observation

/// The timelapse that Export shows and writes. It reads the history in the background, and brings the states that the canvas is about to show.
@Observable
final class TimelapseController {
    /// What the reel was read from.
    struct Source: Equatable {
        /// Counts up with every step.
        var step: Int
        var subject: TimelapseSubject
    }

    private(set) var reel: TimelapseReel?
    /// Whoever reads the history right now. Only the last one counts.
    private var reader: UUID?
    var isReading: Bool { reader != nil }
    @ObservationIgnored private var source: Source?

    /// Reads all steps, unless that has been done already.
    func read(_ history: ProjectHistory, of project: Project, _ source: Source) async {
        guard source != self.source else { return }
        let id = UUID()
        reader = id
        let result = try? await TimelapseReel.read(history, of: project, showing: source.subject)
        guard reader == id else { return }
        reader = nil
        guard !Task.isCancelled else { return }
        (reel, self.source) = (result, source)
        (states, shown, wanted, cut) = (result.map(TimelapseStates.init), nil, nil, nil)
    }

    /// Many states of a large project take up a lot of memory, and it only takes a moment to read them again. A file that is being written keeps its own.
    func forget() {
        (reader, reel, source) = (nil, nil, nil)
        (states, shown, wanted, cut) = (nil, nil, nil, nil)
    }

    // MARK: The cut

    private struct Key: Equatable {
        var reel: UUID
        var settings: TimelapseSettings
        var rate: Double
        var frame: TimelapseCut.Frame
    }

    @ObservationIgnored private var cut: (key: Key, cut: TimelapseCut)?

    /// Nil as long as nobody has read the history, and when nothing ever happened.
    func cut(_ settings: TimelapseSettings, framesPerSecond rate: Double, frame: TimelapseCut.Frame) -> TimelapseCut? {
        guard let reel, !reel.isEmpty else { return nil }
        let key = Key(reel: reel.id, settings: settings, rate: rate, frame: frame)
        if let cut, cut.key == key { return cut.cut }
        let result = TimelapseCut(reel, settings, framesPerSecond: rate, frame: frame)
        cut = (key, result)
        return result
    }

    // MARK: On the canvas

    @ObservationIgnored private var states: TimelapseStates?
    private var shown: (state: Int, project: Project?)?
    @ObservationIgnored private var wanted: Int?
    @ObservationIgnored private var search: Task<Void, Never>?

    /// The project after so many steps, or the last one that was ready. The canvas never waits, and leaves some out when they come too fast.
    func scene(at state: Int) -> Project? {
        if wanted != state {
            wanted = state
            bringWanted()
        }
        return shown?.project
    }

    private func bringWanted() {
        guard search == nil, let states else { return }
        search = Task { [weak self] in
            while let state = self?.wanted, state != self?.shown?.state {
                let project = await states.scene(at: state)
                guard let self, self.states === states else { break }
                // One that is missing is passed over like all others that come too late.
                shown = (state, project ?? shown?.project)
            }
            self?.search = nil
        }
    }
}
