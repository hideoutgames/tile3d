import Observation
import SwiftUI
import simd

/// Posing and playback of animation clips.
@Observable
final class AnimationController: CanvasController {
    private unowned let editor: Editor

    init(editor: Editor) { self.editor = editor }
}
