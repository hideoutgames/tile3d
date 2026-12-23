import SwiftUI

/// The sky seen from above, with a sun to drag around. The viewer is at the bottom, and the edge is the horizon.
struct SunDial: View {
    @Binding var yaw: Float
    @Binding var pitch: Float
    var isOn = true
    /// The moon takes the place of the sun.
    var isNight = false

    private let size: CGFloat = 104
    private static let lowest: Float = 0.2
    private var reach: CGFloat { size / 2 - 14 }

    /// From the middle of the dial.
    private var sun: CGPoint {
        let distance = CGFloat(cos(pitch) / cos(Self.lowest)) * reach
        return CGPoint(x: CGFloat(sin(yaw)) * distance, y: CGFloat(cos(yaw)) * distance)
    }

    var body: some View {
        ZStack {
            Circle().fill(RadialGradient(
                colors: [Color(.sRGB, red: 0.62, green: 0.82, blue: 1), Color(.sRGB, red: 0.36, green: 0.62, blue: 0.95)],
                center: .center, startRadius: 0, endRadius: size / 2))
            Circle().fill(RadialGradient(
                colors: [Color(.sRGB, red: 0.2, green: 0.26, blue: 0.46), Color(.sRGB, red: 0.07, green: 0.1, blue: 0.23)],
                center: .center, startRadius: 0, endRadius: size / 2)).opacity(isNight ? 1 : 0)
            Circle().strokeBorder(.white.opacity(0.35), lineWidth: 1)
            Circle().stroke(.white.opacity(0.22), lineWidth: 1).frame(width: reach, height: reach)
            shadow
            LittleBlock(yaw: yaw, pitch: pitch).frame(width: 24, height: 26).brightness(isNight ? -0.35 : 0)
            Circle()
                .fill(isNight ? Color(.sRGB, red: 0.86, green: 0.9, blue: 1) : Color(.sRGB, red: 1, green: 0.84, blue: 0.3))
                .overlay { Circle().strokeBorder(.white, lineWidth: 2) }
                .frame(width: 22, height: 22)
                .shadow(color: isNight ? Color(.sRGB, red: 0.6, green: 0.72, blue: 1).opacity(0.7) : Color(.sRGB, red: 1, green: 0.8, blue: 0.2).opacity(0.9), radius: 7)
                .offset(x: sun.x, y: sun.y)
        }
        .frame(width: size, height: size)
        .saturation(isOn ? 1 : 0)
        .opacity(isOn ? 1 : 0.5)
        .contentShape(.circle)
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { move(to: CGPoint(x: $0.location.x - size / 2, y: $0.location.y - size / 2)) }
        )
        .disabled(!isOn)
        .accessibilityElement()
        .accessibilityLabel(isNight ? "Moon" : "Sun")
        .accessibilityValue(Text(Measurement(value: Double(yaw) * 180 / .pi, unit: UnitAngle.degrees).formatted(.measurement(width: .wide, numberFormatStyle: .number.precision(.fractionLength(0))))))
        .accessibilityAdjustableAction { yaw += ($0 == .increment ? 1 : -1) * .pi / 12 }
    }

    /// Falls away from the sun, and gets longer the lower it stands.
    private var shadow: some View {
        let length = min(1 / tan(CGFloat(max(pitch, Self.lowest))), 2.4) * 13
        return Capsule()
            .fill(.black.opacity(0.28))
            .frame(width: 14 + length, height: 14)
            .offset(x: length / 2)
            .rotationEffect(.radians(Double(atan2(-cos(yaw), -sin(yaw)))))
            .blur(radius: 2)
            .offset(y: 5)
    }

    private func move(to point: CGPoint) {
        let distance = min(hypot(point.x, point.y) / reach, 1)
        if distance > 0.02 { yaw = Float(atan2(point.x, point.y)) }
        pitch = acos(Float(distance) * cos(Self.lowest))
    }
}

/// A block that shows what the light does to its three visible sides.
private struct LittleBlock: View {
    let yaw: Float
    let pitch: Float

    var body: some View {
        let sun = SIMD3(sin(yaw) * cos(pitch), sin(pitch), cos(yaw) * cos(pitch))
        // The block stands on a corner toward the viewer, so its sides look to the left and to the right.
        let left = SIMD3<Float>(-0.71, 0, 0.71), right = SIMD3<Float>(0.71, 0, 0.71)
        Canvas { context, size in
            let w = size.width, h = size.height, quarter = h * 0.25
            func side(_ points: [CGPoint], _ light: Float) {
                var path = Path()
                path.addLines(points)
                path.closeSubpath()
                context.fill(path, with: .color(white: Double(0.62 + 0.38 * max(light, 0))))
            }
            let middle = CGPoint(x: w / 2, y: quarter * 2)
            side([CGPoint(x: w / 2, y: 0), CGPoint(x: w, y: quarter), middle, CGPoint(x: 0, y: quarter)], sun.y)
            side([CGPoint(x: 0, y: quarter), middle, CGPoint(x: w / 2, y: h), CGPoint(x: 0, y: h - quarter)], dot(sun, left))
            side([middle, CGPoint(x: w, y: quarter), CGPoint(x: w, y: h - quarter), CGPoint(x: w / 2, y: h)], dot(sun, right))
        }
        .allowsHitTesting(false)
    }
}

private func dot(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float { (a * b).sum() }
