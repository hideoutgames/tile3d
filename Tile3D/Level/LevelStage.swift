import SwiftUI

/// The two sides of Level mode: the map from above, and the model.
struct LevelStage: UIViewRepresentable {
    let editor: Editor

    func makeUIView(context: Context) -> LevelStageView { LevelStageView(editor: editor) }
    func updateUIView(_ view: LevelStageView, context: Context) {}

    /// The card in the corner is the same as in Pixel mode, with a gap beside it.
    static let cornerSpace = PixelStage.cornerSize.width + 12
}

final class LevelStageView: CanvasStageView {
    private let map: SceneCanvasView
    private let model: SceneCanvasView

    init(editor: Editor) {
        (map, model) = (SceneCanvasView(editor: editor, home: .map), SceneCanvasView(editor: editor, home: .level))
        super.init(editor: editor, first: map, second: model, isSecondInFront: !editor.levels.isMapInFront)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var wantsSecond: Bool { !editor.levels.isMapInFront }
    override var isCurrent: Bool { editor.mode == .level }

    override func bringForward(second: Bool) { editor.levels.show(map: !second) }

    override func prepareCanvases(cornerScale: CGFloat) {
        map.previewScale = isSecondInFront ? cornerScale : nil
        model.previewScale = isSecondInFront ? nil : cornerScale
    }
}

/// The title of the card in the corner. It names the side that waits there, and shows that a tap brings it forward.
struct LevelCornerTitle: View {
    let levels: LevelController

    var body: some View {
        let isMap = !levels.isMapInFront
        CornerCardTitle(title: isMap ? "Map" : "3D", symbol: isMap ? "map.fill" : "cube.fill", hint: isMap ? "Show the Map" : "Show the Model") { levels.show(map: isMap) }
            .id(isMap)
    }
}
