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
            // The timeline has all of the space below, so nothing else is in the way there.
            ToolColumn(beside: 0, most: CGSize(width: 0, height: Metrics.paletteHeight(animation.tools.count) + 10 + PartActions.tallest)) {
                GlassEffectContainer {
                    VStack(spacing: 10) {
                        ToolPalette(
                            items: animation.tools.map { ToolItem(value: $0, title: $0.title, symbol: $0.symbol) },
                            selection: $animation.tool)
                        if animation.selection != nil, !animation.isPlaying {
                            PartActions(animation: animation)
                                .transition(.scale(0.8, anchor: .top).combined(with: .opacity))
                        }
                    }
                }
            }
            .onGeometryChange(for: CGSize.self) { $0.size } action: { animation.freeArea = $0 }
            .animation(.snappy(duration: 0.25), value: animation.tools)
            .animation(.snappy(duration: 0.25), value: animation.selection)
            .animation(.snappy(duration: 0.25), value: animation.isPlaying)
            TimelinePanel(animation: animation)
        }
        .onAppear { animation.prepare() }
        .background { AnimateShortcuts(animation: animation) }
    }
}

/// What to do with the selected part.
private struct PartActions: View {
    let animation: AnimationController
    /// With all three of them.
    static let tallest: CGFloat = 3 * 44 + 10

    var body: some View {
        VStack(spacing: 0) {
            if animation.canPin {
                BarButton(title: animation.isPinned ? "Unpin" : "Pin", symbol: animation.isPinned ? "pin.fill" : "pin", isOn: animation.isPinned) {
                    animation.togglePin()
                }
            }
            if animation.canMirrorSelection {
                BarButton(title: "Mirror to Other Side", symbol: "arrow.left.and.right.righttriangle.left.righttriangle.right") { animation.mirrorSelection() }
            }
            BarButton(title: "Reset", symbol: "arrow.counterclockwise") { animation.resetSelection() }
        }
        .padding(.vertical, 5)
        .frame(width: 54)
        .glassEffect(.regular.interactive(), in: .capsule)
    }
}

/// Shortcuts for a connected keyboard.
private struct AnimateShortcuts: View {
    let animation: AnimationController

    var body: some View {
        Group {
            Button("Play") { animation.togglePlayback() }.keyboardShortcut(.space, modifiers: [])
            Button("Loop") { animation.setLoops(!animation.shownClip.loops) }.keyboardShortcut("l", modifiers: [])
            Button("Next Frame") { animation.step(by: 1) }.keyboardShortcut(.rightArrow, modifiers: [])
            Button("Previous Frame") { animation.step(by: -1) }.keyboardShortcut(.leftArrow, modifiers: [])
            Button("Next Key") { animation.goToNextKey() }.keyboardShortcut(.rightArrow, modifiers: .option)
            Button("Previous Key") { animation.goToPreviousKey() }.keyboardShortcut(.leftArrow, modifiers: .option)
            Button("Add Key") { animation.addKey() }.keyboardShortcut("k", modifiers: [])
            Button("Delete Keys") { animation.deleteSelectedKeys() }.keyboardShortcut(.delete, modifiers: [])
            Button("Copy Pose") { animation.copyPose() }.keyboardShortcut("c", modifiers: .command)
            Button("Paste Pose") { animation.pastePose() }.keyboardShortcut("v", modifiers: .command)
            Button("Paste Mirrored") { animation.pastePose(isMirrored: true) }.keyboardShortcut("v", modifiers: [.command, .shift])
            Button("Pin") { animation.togglePin() }.keyboardShortcut("p", modifiers: [])
        }
        .disabled(animation.editor.isTyping)
        .opacity(0)
        .accessibilityHidden(true)
    }
}
