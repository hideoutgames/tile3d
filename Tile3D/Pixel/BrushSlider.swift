import SwiftUI

/// The size of the brush, right next to the tools. While it is dragged, the tip shows on the canvas at its real size.
struct BrushSlider: View {
    @Bindable var pixels: PixelController

    private static let length: CGFloat = 150
    private static let thumb: CGFloat = 24
    private static let width: CGFloat = 44

    /// From 0 for a single pixel to 1 for the largest brush.
    private var part: CGFloat { CGFloat(pixels.brushSize - 1) / CGFloat(PixelController.largestBrush - 1) }

    var body: some View {
        VStack(spacing: 10) {
            Text(pixels.brushSize, format: .number)
                .font(.footnote.weight(.semibold).monospacedDigit())
                .lineLimit(1)
                .fixedSize()
                .frame(width: Self.width, height: 16)
            track
            if pixels.brushSize > 2 {
                tipButton.transition(.opacity)
            }
            if pixels.hasPencil, pixels.brushSize > 1 {
                pressureButton.transition(.opacity)
            }
        }
        .padding(.top, 14)
        .padding(.bottom, pixels.brushSize > 1 ? 6 : 14)
        .frame(width: Self.width)
        .glassEffect(.regular.interactive(), in: .capsule)
        .animation(.snappy(duration: 0.2), value: pixels.brushSize > 2)
        .sensoryFeedback(.selection, trigger: pixels.brushSize)
    }

    // MARK: Track

    private var track: some View {
        ZStack(alignment: .bottom) {
            Wedge().fill(.quaternary)
            Wedge().fill(.tint)
                .mask(alignment: .bottom) { Rectangle().frame(height: Self.thumb / 2 + part * (Self.length - Self.thumb)) }
            Circle()
                .fill(.white)
                .shadow(color: .black.opacity(0.3), radius: 2, y: 0.5)
                .frame(width: Self.thumb, height: Self.thumb)
                .scaleEffect(pixels.isSizing ? 1.15 : 1)
                .overlay(alignment: .leading) { if pixels.isSizing { bubble.offset(x: Self.thumb + 22) } }
                .offset(y: -part * (Self.length - Self.thumb))
        }
        .frame(width: Self.width, height: Self.length)
        .contentShape(.rect)
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    if !pixels.isSizing { withAnimation(.snappy(duration: 0.15)) { pixels.isSizing = true } }
                    let part = 1 - (value.location.y - Self.thumb / 2) / (Self.length - Self.thumb)
                    set(1 + Int((part * CGFloat(PixelController.largestBrush - 1)).rounded()))
                }
                .onEnded { _ in withAnimation(.easeOut(duration: 0.25)) { pixels.isSizing = false } })
        .accessibilityElement()
        .accessibilityLabel("Brush Size")
        .accessibilityValue(Text(pixels.brushSize, format: .number))
        .accessibilityAdjustableAction { set(pixels.brushSize + ($0 == .increment ? 1 : -1)) }
    }

    private func set(_ size: Int) {
        let size = min(max(size, 1), PixelController.largestBrush)
        if size != pixels.brushSize { pixels.brushSize = size }
    }

    /// The pixels of the tip with the number, next to the finger that would hide them otherwise.
    private var bubble: some View {
        VStack(spacing: 6) {
            TipSwatch(tip: BrushTip(size: pixels.brushSize, isRound: pixels.isRound), largest: 64)
            Text("\(pixels.brushSize) px")
                .font(.callout.weight(.semibold).monospacedDigit())
                .lineLimit(1)
                .fixedSize()
        }
        .frame(width: 92, height: 110)
        .glassEffect(.regular, in: .rect(cornerRadius: 24))
        .fixedSize()
        .transition(.scale(scale: 0.8, anchor: .leading).combined(with: .opacity))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    // MARK: Buttons

    private var tipButton: some View {
        Button { pixels.isRound.toggle() } label: {
            Image(systemName: pixels.isRound ? "circle.fill" : "square.fill")
                .font(.system(size: 15))
                .contentTransition(.symbolEffect(.replace))
                .frame(width: Self.width, height: 36)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(pixels.isRound ? "Round Brush" : "Square Brush")
    }

    private var pressureButton: some View {
        Button { pixels.usesPressure.toggle() } label: {
            Image(systemName: "applepencil.gen1")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(pixels.usesPressure ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                .frame(width: Self.width, height: 36)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Pressure")
        .accessibilityAddTraits(pixels.usesPressure ? .isSelected : [])
    }
}

/// A track that gets wider toward the top, like the brush does.
private nonisolated struct Wedge: Shape {
    func path(in rect: CGRect) -> Path {
        let top: CGFloat = 7, bottom: CGFloat = 1.5
        return Path { path in
            path.addArc(center: CGPoint(x: rect.midX, y: rect.minY + top), radius: top, startAngle: .degrees(180), endAngle: .degrees(0), clockwise: false)
            path.addArc(center: CGPoint(x: rect.midX, y: rect.maxY - bottom), radius: bottom, startAngle: .degrees(0), endAngle: .degrees(180), clockwise: false)
            path.closeSubpath()
        }
    }
}

/// The pixels of a brush tip.
private struct TipSwatch: View {
    let tip: BrushTip
    let largest: CGFloat

    var body: some View {
        Canvas { context, size in
            // Small brushes stay small, so that the picture grows along with the slider.
            let pixel = min(size.width / CGFloat(tip.size), 9), start = (size.width - pixel * CGFloat(tip.size)) / 2
            var path = Path()
            for offset in tip.offsets {
                path.addRect(CGRect(x: start + CGFloat(offset.x + tip.reach) * pixel, y: start + CGFloat(offset.y + tip.reach) * pixel, width: pixel, height: pixel))
            }
            context.fill(path, with: .style(.primary))
        }
        .frame(width: largest, height: largest)
    }
}
