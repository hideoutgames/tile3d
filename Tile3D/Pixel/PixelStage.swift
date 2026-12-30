import MetalKit
import SwiftUI

/// The two sides of Pixel mode: one fills the window, and the other one sits in the corner until it is tapped.
struct PixelStage: UIViewRepresentable {
    let editor: Editor

    func makeUIView(context: Context) -> PixelStageView { PixelStageView(editor: editor) }
    func updateUIView(_ view: PixelStageView, context: Context) {}

    /// The card in the corner: a row with a title, and the picture below it.
    static let cornerSize = CGSize(width: Metrics.panelWidth, height: 214)
    static let cornerPadding: CGFloat = 6
    static let titleHeight: CGFloat = 38
    static let pictureSize = CGSize(width: cornerSize.width - 2 * cornerPadding, height: cornerSize.height - titleHeight - cornerPadding)
    /// Room for the bar with tool options that runs along the bottom of a narrow window.
    static let barHeight: CGFloat = 62

    static func isNarrow(_ width: CGFloat) -> Bool { TopBarRoom.isNarrow(width) }

    /// How much smaller than the window its content looks in the corner.
    static func cornerScale(for size: CGSize) -> CGFloat {
        max(pictureSize.width / max(size.width, 1), pictureSize.height / max(size.height, 1))
    }
}

/// The flat sheet and the model.
final class PixelStageView: CanvasStageView {
    private let sheet: PixelCanvasView
    private let model: SceneCanvasView

    init(editor: Editor) {
        (sheet, model) = (PixelCanvasView(editor: editor), SceneCanvasView(editor: editor, home: .pixels))
        super.init(editor: editor, first: sheet, second: model, isSecondInFront: editor.pixels.paintsOnModel)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var wantsSecond: Bool { editor.pixels.paintsOnModel }
    override var isCurrent: Bool { editor.mode == .pixel }

    override func bringForward(second: Bool) { editor.pixels.paint(onModel: second) }

    override func prepareCanvases(cornerScale: CGFloat) {
        sheet.cornerScale = isSecondInFront ? cornerScale : nil
        model.previewScale = isSecondInFront ? nil : cornerScale
        sheet.barInsets = safeAreaInsets
    }
}
