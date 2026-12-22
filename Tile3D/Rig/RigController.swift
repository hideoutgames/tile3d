import Observation
import SwiftUI
import simd

/// Rigging tools: building a skeleton and painting how much each bone moves the model.
@Observable
final class RigController: CanvasController {
    private unowned let editor: Editor

    init(editor: Editor) { self.editor = editor }
}
