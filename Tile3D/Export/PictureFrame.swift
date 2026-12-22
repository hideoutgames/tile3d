import SwiftUI

/// Dims everything that will not be in the picture.
struct PictureFrame: View {
    let export: ExportController

    var body: some View {
        GeometryReader { safe in
            GeometryReader { content(size: $0.size, insets: safe.safeAreaInsets) }.ignoresSafeArea()
        }
        .animation(.easeOut(duration: 0.2), value: export.isFitted)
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
            .task(id: export.turning) {
                try? await Task.sleep(for: .milliseconds(180))
                if !Task.isCancelled { export.keepFitted() }
            }

            if !export.isFitted, !export.isEmpty {
                Button("Fit", systemImage: "arrow.up.left.and.arrow.down.right") { export.fitPicture() }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.glass)
                    .buttonBorderShape(.circle)
                    .controlSize(.large)
                    .position(x: area.maxX - 34, y: area.maxY - 34)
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

    /// The largest frame that fits next to the panel or below it. The compass keeps its corner.
    private func area(in size: CGSize, insets: EdgeInsets) -> CGRect {
        let margin: CGFloat = 28, gap: CGFloat = 20, compass: CGFloat = 96, panel = export.panelArea
        let top = max(panel.minY, insets.top) + 6, bottom = size.height - max(insets.bottom, margin)
        let beside = CGRect(x: margin, y: top, width: min(panel.minX - gap, size.width - compass - gap) - margin, height: bottom - top)
        let below = CGRect(x: margin, y: panel.maxY + gap, width: size.width - margin * 2, height: bottom - compass - panel.maxY - gap)
        func fitted(_ place: CGRect) -> CGRect {
            guard place.width > 40, place.height > 40 else { return .zero }
            let aspect = export.plan.aspect
            let width = min(place.width, place.height * aspect).rounded(.down), height = (width / aspect).rounded(.down)
            return CGRect(x: (place.midX - width / 2).rounded(), y: (place.midY - height / 2).rounded(), width: width, height: height)
        }
        let first = fitted(beside), second = fitted(below)
        return first.width >= second.width ? first : second
    }
}
