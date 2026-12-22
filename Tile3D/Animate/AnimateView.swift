import SwiftUI

/// Tools and timeline of Animate mode.
struct AnimateView: View {
    let editor: Editor
    @Bindable var animation: AnimationController

    init(editor: Editor) {
        self.editor = editor
        animation = editor.animation
    }

    var body: some View {
        VStack(spacing: 12) {
            ToolPalette(
                items: animation.tools.map { ToolItem(value: $0, title: $0.title, symbol: $0.symbol) },
                selection: $animation.tool)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .animation(.snappy(duration: 0.25), value: animation.tools)
            TimelinePanel(animation: animation)
        }
        .background { AnimateShortcuts(animation: animation) }
    }
}

/// Shortcuts for a connected keyboard.
private struct AnimateShortcuts: View {
    let animation: AnimationController

    var body: some View {
        Group {
            Button("Play") { animation.togglePlayback() }.keyboardShortcut(.space, modifiers: [])
            Button("Next Frame") { animation.step(by: 1) }.keyboardShortcut(.rightArrow, modifiers: [])
            Button("Previous Frame") { animation.step(by: -1) }.keyboardShortcut(.leftArrow, modifiers: [])
            Button("Next Key") { animation.goToNextKey() }.keyboardShortcut(.rightArrow, modifiers: .option)
            Button("Previous Key") { animation.goToPreviousKey() }.keyboardShortcut(.leftArrow, modifiers: .option)
            Button("Add Key") { animation.addKey() }.keyboardShortcut("k", modifiers: [])
            Button("Delete Keys") { animation.deleteSelectedKeys() }.keyboardShortcut(.delete, modifiers: [])
            Button("Copy Pose") { animation.copyPose() }.keyboardShortcut("c", modifiers: .command)
            Button("Paste Pose") { animation.pastePose() }.keyboardShortcut("v", modifiers: .command)
        }
        .opacity(0)
        .accessibilityHidden(true)
    }
}
