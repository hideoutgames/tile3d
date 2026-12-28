import QuartzCore

/// Wakes a canvas up when a moving tile shows its next picture.
final class TileTimer {
    private var task: Task<Void, Never>?

    /// Only the last call counts. Without a time, there is nothing to wait for.
    func wake(at time: Double?, _ action: @escaping () -> Void) {
        task?.cancel()
        guard let time else { return }
        task = Task {
            try? await Task.sleep(for: .seconds(max(time - CACurrentMediaTime(), 0) + 0.001), tolerance: .milliseconds(1))
            if !Task.isCancelled { action() }
        }
    }
}

extension SceneFrame {
    /// Shows every moving tile the way it is at a moment. All of them go by the same clock, so that water stays together everywhere.
    mutating func showPictures(at seconds: Double) {
        for sheet in project.sheets where !sheet.moving.isEmpty { pictures[sheet.id] = sheet.moving.map { $0.frame(at: seconds) } }
    }
}

extension Editor {
    /// Whether moving tiles go on by themselves right now.
    ///
    /// Whoever paints on the model or takes a color from it needs it to hold still, because a pixel can only be hit while it stays where it
    /// is. Pictures and videos decide about time on their own.
    var movesTiles: Bool {
        guard CanvasSettings.shared.movesTiles else { return false }
        switch mode {
        case .pixel: return !pixels.paintsOnModel || pixels.tool == .move && pixels.surfaceStroke == nil && !pixels.isPicking
        case .export: return export.tab == .model
        case .model, .level, .rig, .animate: return true
        }
    }

    /// Whether lights get darker and brighter by themselves right now. Their pixels stay where they are, so they never have to rest while
    /// somebody paints.
    var movesLights: Bool { CanvasSettings.shared.movesTiles && (mode != .export || export.tab == .model) }
}
