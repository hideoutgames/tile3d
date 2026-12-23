import QuartzCore
import SwiftUI
import simd

nonisolated extension CanvasColors {
    /// The sky and the floor at night. Whatever is drawn on top of them has to be light then.
    func at(night: Float) -> CanvasColors {
        guard night > 0 else { return self }
        var result = self
        func mix(_ part: WritableKeyPath<CanvasColors, SIMD4<Float>>, _ value: SIMD4<Float>) { result[keyPath: part] = simd_mix(self[keyPath: part], value, SIMD4(repeating: night)) }
        mix(\.background, SIMD4(0.105, 0.13, 0.225, 1))
        mix(\.sky, SIMD4(0.022, 0.032, 0.085, 1))
        mix(\.ground, SIMD4(0.03, 0.04, 0.085, 1))
        mix(\.shadow, SIMD4(0, 0, 0.02, 1.4))
        mix(\.empty.0, SIMD4(0.2, 0.215, 0.27, 1))
        mix(\.empty.1, SIMD4(0.165, 0.178, 0.23, 1))
        mix(\.grid, SIMD4(0.7, 0.8, 1, 0.36))
        mix(\.label, .white)
        return result
    }
}

/// Lets night fall and day break within a moment, so that nobody loses sight of what they are working on.
struct Nightfall {
    static let duration = 0.45

    /// From 0 by day to 1 at night, at an even pace.
    private var share: Double?
    private var last = 0.0
    private(set) var isMoving = false

    /// Goes on toward day or night, and tells how dark it is now. A view that has just appeared begins with what it finds.
    mutating func amount(isNight: Bool, at time: CFTimeInterval) -> Float {
        let goal: Double = isNight ? 1 : 0, old = share ?? goal
        // The first step after a rest is a small one, however long nothing was drawn.
        let step = min(isMoving ? time - last : 0, 0.1) / Self.duration
        let next = goal > old ? min(old + step, goal) : max(old - step, goal)
        (share, last, isMoving) = (next, time, next != goal)
        return Float(next * next * (3 - 2 * next))
    }
}

extension Editor {
    /// Nobody can judge a lamp at noon, so it gets dark as long as somebody makes one or has a light in hand.
    var needsNight: Bool {
        if lights.adjusted != nil, mode != .export { return true }
        return switch mode {
        case .pixel: pixels.shownTool == .glow
        case .model: modeling.tool == .shade(.glow)
        case .level, .rig, .animate, .export: false
        }
    }

    /// Whether the model is shown at night right now. Pictures have a time of day of their own.
    var isNight: Bool {
        if mode == .export, export.tab == .render { return export.plan.isNight }
        return needsNight || CanvasSettings.shared.showsNight
    }

    /// Whether the canvas that fills the window is dark, so that everything on top of it has to be dark as well.
    /// The flat sheet stays bright with other tools, because colors are chosen there, and so does the map of a level.
    var isInTheDark: Bool { mode == .pixel && !pixels.paintsOnModel ? needsNight : isNight && !(mode == .level && levels.isMapInFront) }
}

extension UIView {
    /// The look that somebody has chosen for the app, also while the interface is dark because of the night.
    var dayTraits: UITraitCollection {
        let chosen = CanvasSettings.shared.appearance.style, system = window?.windowScene?.traitCollection.userInterfaceStyle ?? .unspecified
        let style = chosen == .unspecified ? system : chosen
        guard style != .unspecified, style != traitCollection.userInterfaceStyle else { return traitCollection }
        return traitCollection.modifyingTraits { $0.userInterfaceStyle = style }
    }
}

extension CanvasSettings {
    /// Nights need light, if only that of the moon. They bring it back when it is off, and without it there are none.
    var showsNight: Bool {
        get { isNight && isLit }
        set {
            isNight = newValue
            if newValue { isLit = true }
        }
    }
}

extension CanvasSettings.Appearance {
    /// The same choice for UIKit.
    var style: UIUserInterfaceStyle {
        switch self {
        case .automatic: .unspecified
        case .light: .light
        case .dark: .dark
        }
    }
}
