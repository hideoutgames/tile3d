import SwiftUI

extension Easing {
    var title: LocalizedStringResource {
        switch self {
        case .smooth: "Smooth"
        case .linear: "Linear"
        case .easeIn: "Ease In"
        case .easeOut: "Ease Out"
        case .overshoot: "Overshoot"
        case .hold: "Hold"
        }
    }

    /// The curve as a small picture that takes on the color of the text around it.
    var picture: UIImage {
        let size = CGSize(width: 24, height: 24), area = CGRect(origin: .zero, size: size).insetBy(dx: 4, dy: 5)
        return UIGraphicsImageRenderer(size: size).image { _ in
            let line = UIBezierPath(cgPath: EasingCurve(easing: self).path(in: area).cgPath)
            (line.lineWidth, line.lineCapStyle, line.lineJoinStyle) = (2.2, .round, .round)
            UIColor.black.setStroke()
            line.stroke()
        }.withRenderingMode(.alwaysTemplate)
    }
}

/// How a value moves from the lower left to the upper right.
nonisolated struct EasingCurve: Shape {
    let easing: Easing

    func path(in rect: CGRect) -> Path {
        func point(_ t: CGFloat, _ value: CGFloat) -> CGPoint { CGPoint(x: rect.minX + rect.width * t, y: rect.maxY - rect.height * value) }
        return Path { path in
            path.move(to: point(0, 0))
            if easing == .hold { return path.addLines([point(0, 0), point(0.75, 0), point(0.75, 1), point(1, 1)]) }
            // Room for the part that swings past the end.
            let scale: CGFloat = easing == .overshoot ? 0.86 : 1
            for step in 1...24 {
                let t = CGFloat(step) / 24
                path.addLine(to: point(t, CGFloat(easing.progress(Float(t))) * scale))
            }
        }
    }
}
