import SwiftUI

/// Playback, keys and time in one floating panel at the bottom.
struct TimelinePanel: View {
    let animation: AnimationController
    /// Whether there is room for more than buttons.
    @State private var isWide = false

    var body: some View {
        VStack(spacing: 0) {
            MiddleLayout(isStacked: animation.stacksControls) {
                HStack(spacing: 0) {
                    ObjectMenu(animation: animation, width: isWide ? 170 : 96)
                    ClipButtons(animation: animation, width: isWide ? 170 : 110)
                }
                Transport(animation: animation)
                KeyButtons(animation: animation, showsCount: isWide)
            }
            .padding(.horizontal, 8)
            .frame(height: Self.controlsHeight(isStacked: animation.stacksControls))
            KeyTimeline(animation: animation)
                .frame(height: Self.timelineHeight(isExpanded: animation.isExpanded))
                .overlay(alignment: .top) { hint }
        }
        .padding(.bottom, Self.bottomPadding)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { (isWide, animation.stacksControls) = ($0 > 1000, $0 < 760) }
        .clipShape(.rect(cornerRadius: Metrics.panelRadius))
        .glassPanel()
    }

    /// Sits in the empty row for keys.
    private var hint: some View {
        ZStack {
            if let hint = animation.hint { Text(hint).transition(.opacity) }
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
        .frame(height: TimelineLayout.summaryHeight)
        .padding(.top, TimelineLayout.rulerHeight)
        .padding(.leading, animation.isExpanded ? TimelineLayout.namesWidth : 0)
        .allowsHitTesting(false)
        .animation(.easeOut(duration: 0.2), value: animation.hint == nil)
    }

    private static let bottomPadding: CGFloat = 6

    private static func controlsHeight(isStacked: Bool) -> CGFloat { isStacked ? 92 : 46 }

    private static func timelineHeight(isExpanded: Bool) -> CGFloat {
        TimelineLayout.topHeight + (isExpanded ? TimelineLayout.rowHeight * 5.5 : 0)
    }

    static func height(isExpanded: Bool, isStacked: Bool) -> CGFloat {
        controlsHeight(isStacked: isStacked) + timelineHeight(isExpanded: isExpanded) + bottomPadding
    }
}

/// Three things in a row: one at each side, and one in the middle that gives way when a side needs the room.
/// Stacked, the first has a row of its own above the others.
struct MiddleLayout: Layout {
    var isStacked = false

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        if isStacked { return CGSize(width: proposal.width ?? sizes.map(\.width).max() ?? 0, height: proposal.height ?? sizes.reduce(0) { $0 + $1.height }) }
        return CGSize(width: proposal.width ?? sizes.reduce(0) { $0 + $1.width }, height: sizes.map(\.height).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let widths = subviews.map { $0.sizeThatFits(.unspecified).width }
        guard widths.count == 3 else { return }
        if isStacked {
            let upper = bounds.minY + bounds.height / 4, lower = bounds.maxY - bounds.height / 4
            for (view, x, y) in [(subviews[0], bounds.minX, upper), (subviews[1], bounds.minX, lower), (subviews[2], bounds.maxX - widths[2], lower)] {
                view.place(at: CGPoint(x: x, y: y), anchor: .leading, proposal: .unspecified)
            }
            return
        }
        let first = bounds.minX + widths[0], last = bounds.maxX - widths[2] - widths[1]
        let places = [bounds.minX, max(min(bounds.midX - widths[1] / 2, last), first), bounds.maxX - widths[2]]
        for (view, x) in zip(subviews, places) { view.place(at: CGPoint(x: x, y: bounds.midY), anchor: .leading, proposal: .unspecified) }
    }
}

private struct Transport: View {
    let animation: AnimationController

    var body: some View {
        HStack(spacing: animation.stacksControls ? -2 : 6) {
            BarButton(title: "Previous Key", symbol: "backward.end.fill") { animation.goToPreviousKey() }
                .needs(animation.shownClip.hasKeys ? nil : "No keyframes yet")
            BarButton(title: animation.isPlaying ? "Pause" : "Play", symbol: animation.isPlaying ? "pause.fill" : "play.fill") {
                animation.togglePlayback()
            }
            .needs(animation.canPlay ? nil : "No keyframes yet")
            BarButton(title: "Next Key", symbol: "forward.end.fill") { animation.goToNextKey() }
                .needs(animation.shownClip.hasKeys ? nil : "No keyframes yet")
            Toggle("Loop", systemImage: "repeat", isOn: Binding { animation.shownClip.loops } set: { animation.setLoops($0) })
                .toggleStyle(BarToggleStyle(height: 40))
                .needs(animation.clip == nil ? "No animation yet" : nil)
                .opacity(animation.clip == nil ? 0.35 : 1)
        }
    }
}

/// A name that opens a menu.
private struct MenuName: View {
    let name: String
    var symbol: String?
    /// Longer names end in dots.
    let width: CGFloat

    var body: some View {
        HStack(spacing: 5) {
            if let symbol { Image(systemName: symbol).font(.footnote.weight(.medium)).foregroundStyle(.secondary) }
            Text(name)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
            Image(systemName: "chevron.up.chevron.down")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: width, minHeight: 40, alignment: .leading)
        .fixedSize(horizontal: true, vertical: false)
        .padding(.leading, 10)
        .padding(.trailing, 6)
        .contentShape(.rect)
    }
}

/// The name of the object that is being animated, which opens a list with all of them.
private struct ObjectMenu: View {
    let animation: AnimationController
    let width: CGFloat

    var body: some View {
        let project = animation.editor.project
        Menu {
            // Only separate lists have a line between them.
            ForEach(animation.objectGroups, id: \.first?.id) { group in
                Picker("Object", selection: Binding { project.activeObjectID } set: { animation.editor.activate($0) }) {
                    ForEach(group) { Text($0.name).tag($0.id) }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            }
        } label: {
            MenuName(name: project.activeObject.name, symbol: "cube", width: width)
        }
        .buttonStyle(.plain)
        .menuOrder(.fixed)
        .accessibilityLabel("Object")
        .accessibilityValue(project.activeObject.name)
    }
}

/// The name of the clip, which opens everything about clips, and a button for new ones.
private struct ClipButtons: View {
    let animation: AnimationController
    let width: CGFloat
    @State private var showsGallery = false
    @State private var showsSettings = false
    @State private var isRenaming = false
    @State private var name = ""

    var body: some View {
        HStack(spacing: 0) {
            if animation.clip != nil {
                menu
                SpeedButton(animation: animation)
                BarButton(title: "New Animation", symbol: "plus") { showsGallery = true }
                    .popover(isPresented: $showsGallery, arrowEdge: .bottom) { gallery }
            } else {
                // The first thing to do here, so it stands out.
                Button { showsGallery = true } label: {
                    Label("Add Motion", systemImage: "figure.walk.motion").tintedCapsule()
                }
                .buttonStyle(.plain)
                .hoverEffect(.highlight)
                .needs(animation.hasModel ? nil : "Nothing to animate yet")
                .opacity(animation.hasModel ? 1 : 0.4)
                .popover(isPresented: $showsGallery, arrowEdge: .bottom) { gallery }
            }
        }
        .alert("Rename Animation", isPresented: $isRenaming) {
            TextField("Name", text: $name)
            Button("Cancel", role: .cancel) {}
            Button("Rename") {
                let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
                if !name.isEmpty { animation.renameClip(name) }
            }
        }
    }

    private var gallery: some View {
        MotionGallery(animation: animation) { showsGallery = false }.presentationCompactAdaptation(.popover)
    }

    private var menu: some View {
        Menu {
            if animation.clips.count > 1 {
                Picker("Animation", selection: Binding { animation.shownClip.id } set: { animation.showClip($0) }) {
                    ForEach(animation.clips) { Text($0.name).tag($0.id) }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            }
            Section {
                Button("Settings", systemImage: "slider.horizontal.3") { showsSettings = true }
                Button("Rename", systemImage: "pencil") {
                    name = animation.shownClip.name
                    isRenaming = true
                }
                Button("Duplicate", systemImage: "plus.square.on.square") { animation.duplicateClip() }
                Button("Reverse", systemImage: "arrow.uturn.backward") { animation.reverseClip() }
                if animation.canMirrorClip {
                    Button("Swap Left and Right", systemImage: "arrow.left.arrow.right") { animation.mirrorClip() }
                }
            }
            Button("Delete", systemImage: "trash", role: .destructive) { animation.deleteClip() }
        } label: {
            MenuName(name: animation.shownClip.name, width: width)
        }
        .buttonStyle(.plain)
        .menuOrder(.fixed)
        .popover(isPresented: $showsSettings, arrowEdge: .bottom) { ClipSettings(animation: animation).presentationCompactAdaptation(.popover) }
    }
}

private struct ClipSettings: View {
    @Bindable var animation: AnimationController
    /// New lengths start from here.
    @State private var original: TimelineState

    init(animation: AnimationController) {
        self.animation = animation
        _original = State(initialValue: animation.state)
    }

    var body: some View {
        let clip = animation.shownClip
        Form {
            Section {
                Stepper(value: Binding { clip.frameCount } set: { animation.setLength($0, from: original) }, in: Clip.frameRange) {
                    LabeledContent("Length", value: String(localized: "\(clip.frameCount) frames"))
                }
                Toggle("Keys Follow Length", isOn: $animation.keysFollowLength)
            }
            Section {
                Picker("Frame Rate", selection: Binding { clip.framesPerSecond } set: { animation.setFrameRate($0) }) {
                    ForEach(Set(Clip.frameRates + [clip.framesPerSecond]).sorted(), id: \.self) { Text("\($0) fps").tag($0) }
                }
                LabeledContent("Duration", value: Measurement(value: clip.duration, unit: UnitDuration.seconds)
                    .formatted(.measurement(width: .narrow, usage: .asProvided, numberFormatStyle: .number.precision(.fractionLength(0...2)))))
                Toggle("Play Stepped", isOn: $animation.isStepped)
            }
        }
        .frame(width: 330, height: 346)
        .scrollBounceBehavior(.basedOnSize)
        .onChange(of: animation.keysFollowLength) { original = animation.state }
    }
}

/// Everything about keys and poses, and the switch for the taller timeline.
private struct KeyButtons: View {
    @Bindable var animation: AnimationController
    let showsCount: Bool

    var body: some View {
        HStack(spacing: animation.stacksControls ? -2 : 2) {
            if !animation.selectedKeys.isEmpty {
                if showsCount, animation.selectedKeys.count > 1 {
                    Text("\(animation.selectedKeys.count) Keys")
                        .font(.footnote.weight(.medium))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .padding(.trailing, 6)
                }
                // The last one takes the place of the button that was here before, so it must not be the one that deletes.
                BarButton(title: "Delete Keys", symbol: "trash") { animation.deleteSelectedKeys() }
                BarButton(title: "Duplicate Keys", symbol: "plus.square.on.square") { animation.duplicateSelectedKeys() }
                Menu {
                    Picker("Motion", selection: Binding { animation.selectedEasing } set: { if let easing = $0 { animation.setSelectedEasing(easing) } }) {
                        ForEach(Easing.allCases, id: \.self) { easing in
                            Label { Text(easing.title) } icon: { Image(uiImage: easing.picture) }.tag(Easing?.some(easing))
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                } label: {
                    // Faint when the selected keys do not have the same curve.
                    Image(uiImage: (animation.selectedEasing ?? .smooth).picture)
                        .opacity(animation.selectedEasing == nil ? 0.4 : 1)
                        .frame(width: 40, height: 40)
                        .contentShape(.rect(cornerRadius: 12))
                }
                .buttonStyle(.plain)
                .menuOrder(.fixed)
                .accessibilityLabel("Motion")
            } else {
                BarButton(title: "Ghosts", symbol: "square.on.square.dashed", isOn: animation.showsGhosts) { animation.showsGhosts.toggle() }
                    .needs(animation.clip == nil ? "No animation yet" : nil)
            }
            Group {
                AddKeyButton(animation: animation)
                PoseMenu(animation: animation)
            }
            .needs(animation.hasModel ? nil : "Nothing to animate yet")
            BarButton(title: animation.isExpanded ? "Hide Tracks" : "Show Tracks", symbol: animation.isExpanded ? "chevron.down" : "chevron.up") {
                withAnimation(.snappy(duration: 0.3)) { animation.isExpanded.toggle() }
            }
        }
        .animation(.snappy(duration: 0.2), value: animation.selectedKeys.isEmpty)
    }
}

/// Stands out while a pose has no key yet, because it would get lost.
private struct AddKeyButton: View {
    let animation: AnimationController

    var body: some View {
        Button { animation.addKey() } label: {
            if animation.hasLoosePose {
                Label("Add Key", systemImage: "plus.diamond.fill").tintedCapsule()
            } else {
                BarSymbol(symbol: "plus.diamond")
                    .symbolEffect(.bounce, value: animation.newestKeys.count)
            }
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .sensoryFeedback(.impact(weight: .light), trigger: animation.newestKeys.count)
        .accessibilityLabel("Add Key")
    }
}

private extension View {
    func tintedCapsule() -> some View {
        font(.subheadline.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .frame(height: 34)
            .background(.tint, in: .capsule)
            .padding(.horizontal, 4)
    }
}

private struct PoseMenu: View {
    @Bindable var animation: AnimationController

    var body: some View {
        Menu {
            Section {
                Button("Key Whole Pose", systemImage: "plus.diamond") { animation.keyWholePose() }
                MenuItem(title: "Hold Pose Until Here", symbol: "arrow.right.to.line", needs: animation.canHoldPose ? nil : "No earlier keyframe") { animation.holdPose() }
            }
            Section {
                // One reason is enough for both.
                MenuItem(title: "Half the Time", symbol: "hare", needs: animation.canRetime ? nil : animation.shownClip.hasKeys ? "Select at least two keyframes" : "No keyframes yet") { animation.retime(by: 0.5) }
                Button("Twice the Time", systemImage: "tortoise") { animation.retime(by: 2) }.disabled(!animation.canRetime)
            }
            Section {
                Button("Copy Pose", systemImage: "document.on.document") { animation.copyPose() }
                MenuItem(title: "Paste Pose", symbol: "document.on.clipboard", needs: animation.canPastePose ? nil : "No pose copied yet") { animation.pastePose() }
                Button("Paste Mirrored", systemImage: "arrow.left.and.right.righttriangle.left.righttriangle.right") { animation.pastePose(isMirrored: true) }
                    .disabled(!animation.canPastePose)
            }
            Section {
                Button("Mirror Pose", systemImage: "arrow.left.arrow.right") { animation.mirrorPose() }
                Button("Reset Pose", systemImage: "arrow.counterclockwise") { animation.resetPose() }
            }
            Section {
                Toggle("Motion Path", systemImage: "point.topleft.down.to.point.bottomright.curvepath", isOn: $animation.showsPath)
                Toggle("Auto Key", systemImage: "record.circle", isOn: $animation.isAutoKeyOn)
            }
        } label: {
            BarSymbol(symbol: "ellipsis")
        }
        .buttonStyle(.plain)
        .menuOrder(.fixed)
        .accessibilityLabel("Pose")
    }
}
