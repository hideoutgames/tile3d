import SwiftUI

/// Dims everything that will not be in the picture.
struct PictureFrame: View {
    let export: ExportController

    var body: some View {
        GeometryReader { safe in
            GeometryReader { content(size: $0.size, insets: safe.safeAreaInsets) }.ignoresSafeArea()
        }
        .animation(.easeOut(duration: 0.2), value: export.isFitted)
        .animation(.easeOut(duration: 0.25), value: export.focusMark == nil)
        .sensoryFeedback(.selection, trigger: export.focus)
    }

    @ViewBuilder private func content(size: CGSize, insets: EdgeInsets) -> some View {
        let area = area(in: size, insets: insets)
        ZStack(alignment: .topLeading) {
            ZStack {
                Rectangle()
                    .fill(.black.opacity(0.3))
                    .mask { Rectangle().overlay { frame(area).blendMode(.destinationOut) }.compositingGroup() }
                frame(area).opacity(0).overlay { Rectangle().stroke(.white, lineWidth: 1).frame(width: area.width, height: area.height).position(x: area.midX, y: area.midY) }
                TimelineView(.animation(minimumInterval: 1 / export.playbackRate, paused: !export.isPlaying)) { context in
                    Color.clear.onChange(of: context.date) { export.play(at: context.date) }
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onChange(of: Place(area: area, size: size), initial: true) { export.place(area, in: size) }
            .task(id: export.turning) { await export.keepFitted() }
            .task(id: export.editor.camera) { await export.keepCamera() }

            if let mark = export.focusMark, let point = export.focusPoint {
                FocusSquare()
                    .id(mark)
                    .position(point)
                    .transition(.opacity)
            }

            if !export.isFitted, !export.isEmpty {
                Button("Fit", systemImage: "arrow.up.left.and.arrow.down.right") { export.fitPicture() }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.glass)
                    .buttonBorderShape(.circle)
                    .controlSize(.large)
                    // A timelapse has a sheet in the other corner.
                    .position(x: export.isTimelapse ? area.minX + 34 : area.maxX - 34, y: area.maxY - 34)
                    .transition(.opacity)
            }
        }
    }

    private struct Place: Equatable {
        var area: CGRect
        var size: CGSize
    }

    private func frame(_ area: CGRect) -> some View {
        Rectangle().frame(width: area.width, height: area.height).position(x: area.midX, y: area.midY)
    }

    private func area(in size: CGSize, insets: EdgeInsets) -> CGRect {
        let margin: CGFloat = 28, panel = export.panelArea
        let top = max(panel.minY, insets.top) + 6, bottom = size.height - max(insets.bottom, margin)
        let space = CGRect(x: margin, y: top, width: size.width - margin * 2, height: bottom - top)
        let edges = CGRect(x: Metrics.margin, y: 0, width: size.width - insets.trailing - Metrics.margin * 2, height: size.height - insets.bottom - Metrics.margin)
        let corner = CompassPlace.withJoystick(in: edges, beside: panel)
        return PicturePlace.largest(aspect: export.plainPlan.aspect, in: space, around: [panel, corner ?? .zero] + export.sidePanels, gap: 20)
    }
}

/// Closes in on what is sharp, the way a camera shows it.
private struct FocusSquare: View {
    @Environment(\.accessibilityReduceMotion) private var reducesMotion
    @State private var isSet = false

    var body: some View {
        RoundedRectangle(cornerRadius: 9)
            .strokeBorder(.yellow, lineWidth: 1.5)
            .frame(width: 70, height: 70)
            .shadow(color: .black.opacity(0.45), radius: 1.5)
            .scaleEffect(isSet || reducesMotion ? 1 : 1.45)
            .opacity(isSet ? 1 : 0.2)
            .onAppear { withAnimation(.snappy(duration: 0.28)) { isSet = true } }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// Finds room for a picture where nothing covers it.
nonisolated enum PicturePlace {
    /// The largest one that fits, in the middle of its place. Everything that takes up room is at the trailing edge.
    static func largest(aspect: CGFloat, in space: CGRect, around obstacles: [CGRect], gap: CGFloat) -> CGRect {
        let taken = obstacles.filter { !$0.isEmpty }.map { $0.insetBy(dx: -gap, dy: -gap) }
        var best = CGRect.zero
        for top in [space.minY] + taken.map(\.maxY) {
            for bottom in [space.maxY] + taken.map(\.minY) {
                for right in [space.maxX] + taken.map(\.minX) {
                    let place = CGRect(x: space.minX, y: top, width: min(right, space.maxX) - space.minX, height: min(bottom, space.maxY) - top)
                    guard top >= space.minY, right - space.minX > 40, bottom - top > 40, !taken.contains(where: place.overlaps) else { continue }
                    let width = min(place.width, place.height * aspect).rounded(.down), height = (width / aspect).rounded(.down)
                    guard width > best.width else { continue }
                    best = CGRect(x: (place.midX - width / 2).rounded(), y: (place.midY - height / 2).rounded(), width: width, height: height)
                }
            }
        }
        return best
    }
}

private nonisolated extension CGRect {
    /// Unlike `intersects`, places that only touch are free.
    func overlaps(_ other: CGRect) -> Bool {
        minX < other.maxX - 0.01 && maxX > other.minX + 0.01 && minY < other.maxY - 0.01 && maxY > other.minY + 0.01
    }
}
