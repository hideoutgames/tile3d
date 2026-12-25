import simd
import SwiftUI
import TipKit

/// Shows how to move around, one short tip at a time, until somebody has done it once.
struct CanvasTips: View {
    let editor: Editor
    @State private var tips = TipGroup(.ordered) {
        TurnTip()
        ZoomTip()
        StrokeTip()
    }
    /// Nothing has to be watched after the last tip.
    @State private var isLearning = ![TurnTip().status, ZoomTip().status, StrokeTip().status].allSatisfy(\.isInvalidated)

    var body: some View {
        ZStack {
            if let tip = tips.currentTip {
                TipView(tip)
                    .tipViewStyle(CapsuleTip())
                    .id(tip.id)
                    .transition(.opacity.combined(with: .offset(y: 8)))
            }
        }
        .animation(.snappy(duration: 0.3), value: tips.currentTip?.id)
        .background { if isLearning { Watcher(editor: editor) } }
    }

    /// Somebody has dragged over the model with a tool that draws. If that only turned the view, it may not be what they wanted.
    static func noteDrag(on editor: Editor, draws: Bool) {
        guard editor.mode == .model, editor.modeling.tool != .select else { return }
        if draws { return StrokeTip().invalidate(reason: .actionPerformed) }
        guard !editor.pixels.hasPencil else { return }
        StrokeTip.signs += 2
        // Somebody who wants to draw has no use for the tip that would come before.
        if StrokeTip.isDue { ZoomTip().invalidate(reason: .displayCountExceeded) }
    }
}

/// On the map of a level, one finger draws, so nobody finds out by chance how to move it.
struct MapTips: View {
    let levels: LevelController
    private let tip = MapTip()

    var body: some View {
        TipView(tip)
            .tipViewStyle(CapsuleTip())
            .onChange(of: levels.mapCamera) { before, after in
                if simd_distance(before.target, after.target) + abs(before.distance - after.distance) > 0.05, levels.editor.canvasFingers > 1 { tip.invalidate(reason: .actionPerformed) }
            }
    }
}

private struct MapTip: Tip {
    var title: Text { Text("Move and zoom with two fingers") }
    var image: Image? { Image(systemName: "hand.pinch") }
    var options: [any TipOption] { MaxDisplayCount(3) }
}

private extension Tips.Status {
    var isInvalidated: Bool { if case .invalidated = self { true } else { false } }
}

/// Notices when somebody does what a tip is about.
private struct Watcher: View {
    let editor: Editor
    @State private var start: OrbitCamera?

    private var tileCount: Int { editor.project.allLayers.reduce(0) { $0 + $1.mesh.faces.count } }

    var body: some View {
        Color.clear
            .onAppear { start = editor.camera }
            .onChange(of: editor.camera) { _, camera in
                guard let start else { return }
                if abs(camera.yaw - start.yaw) + abs(camera.pitch - start.pitch) > 0.25 { TurnTip().invalidate(reason: .actionPerformed) }
                if abs(camera.distance / start.distance - 1) > 0.12 { ZoomTip().invalidate(reason: .actionPerformed) }
            }
            .onChange(of: tileCount) { before, after in
                // A stroke adds tile after tile without a pause, so it is over before the tip would help.
                guard after > before else { return }
                StrokeTip.signs += 1
            }
    }
}

private struct TurnTip: Tip {
    var title: Text { CanvasSettings.shared.drawsWithFinger ? Text("Turn with two fingers") : Text("Drag to turn") }
    var image: Image? { Image(systemName: "rotate.3d") }
    var options: [any TipOption] { MaxDisplayCount(1) }
}

private struct ZoomTip: Tip {
    var title: Text { Text("Pinch to zoom") }
    var image: Image? { Image(systemName: "arrow.up.left.and.arrow.down.right") }
    var options: [any TipOption] { MaxDisplayCount(1) }
}

/// Appears once a few tiles were placed one by one, or when somebody drags a finger again and again without drawing anything.
private struct StrokeTip: Tip {
    @Parameter static var signs: Int = 0
    static var isDue: Bool { signs >= 4 }

    var title: Text { CanvasSettings.shared.drawsWithFinger ? Text("Drag to draw") : Text("Press, then drag to draw") }
    var image: Image? { Image(systemName: "hand.draw") }
    var options: [any TipOption] { MaxDisplayCount(1) }
    var rules: [Rule] { #Rule(Self.$signs) { $0 >= 4 } }
}

/// A tip as small as the bars around it.
private struct CapsuleTip: TipViewStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 10) {
            configuration.image?
                .font(.system(size: 19, weight: .medium))
                .foregroundStyle(.tint)
            configuration.title?.font(.callout.weight(.medium))
            Button("Close", systemImage: "xmark") { configuration.tip.invalidate(reason: .tipClosed) }
                .labelStyle(.iconOnly)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .buttonStyle(.plain)
                .frame(width: 32, height: 44)
                .contentShape(.rect)
        }
        .padding(.leading, 18)
        .padding(.trailing, 8)
        .frame(height: 50)
        .glassEffect(.regular, in: .capsule)
    }
}
