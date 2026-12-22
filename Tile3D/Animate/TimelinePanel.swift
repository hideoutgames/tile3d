import SwiftUI

extension Easing {
    var title: LocalizedStringResource {
        switch self {
        case .linear: "Linear"
        case .smooth: "Smooth"
        case .hold: "Hold"
        case .easeIn: "Ease In"
        case .easeOut: "Ease Out"
        case .overshoot: "Overshoot"
        }
    }

    var symbol: String {
        switch self {
        case .linear: "line.diagonal"
        case .smooth: "point.bottomleft.forward.to.point.topright.scurvepath"
        case .hold: "stairs"
        case .easeIn, .easeOut, .overshoot: "line.diagonal"
        }
    }
}

/// Playback, keys and time in one floating panel at the bottom.
struct TimelinePanel: View {
    let animation: AnimationController

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                HStack(spacing: 0) {
                    ClipMenu(animation: animation)
                    Spacer()
                    KeyButtons(animation: animation)
                }
                Transport(animation: animation)
            }
            .padding(.horizontal, 8)
            .frame(height: Self.controlsHeight)
            KeyTimeline(animation: animation)
                .frame(height: Self.timelineHeight(isExpanded: animation.isExpanded))
                .overlay(alignment: .top) { hint }
        }
        .padding(.bottom, Self.bottomPadding)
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

    private static let controlsHeight: CGFloat = 46
    private static let bottomPadding: CGFloat = 6

    private static func timelineHeight(isExpanded: Bool) -> CGFloat {
        TimelineLayout.topHeight + (isExpanded ? TimelineLayout.rowHeight * 5.5 : 0)
    }

    static func height(isExpanded: Bool) -> CGFloat { controlsHeight + timelineHeight(isExpanded: isExpanded) + bottomPadding }
}

private struct Transport: View {
    let animation: AnimationController

    var body: some View {
        HStack(spacing: 6) {
            BarButton(title: "Previous Key", symbol: "backward.end.fill") { animation.goToPreviousKey() }
            BarButton(title: animation.isPlaying ? "Pause" : "Play", symbol: animation.isPlaying ? "pause.fill" : "play.fill") {
                animation.togglePlayback()
            }
            BarButton(title: "Next Key", symbol: "forward.end.fill") { animation.goToNextKey() }
        }
        .disabled(!animation.shownClip.hasKeys)
    }
}

/// The name of the clip, which opens everything about clips.
private struct ClipMenu: View {
    let animation: AnimationController
    @State private var showsSettings = false
    @State private var isRenaming = false
    @State private var name = ""

    var body: some View {
        Menu {
            if animation.clips.count > 1 {
                Picker("Animation", selection: Binding { animation.shownClip.id } set: { animation.showClip($0) }) {
                    ForEach(animation.clips) { Text($0.name).tag($0.id) }
                }
                .pickerStyle(.inline)
            }
            Button("New Animation", systemImage: "plus") { animation.addClip() }
            Section {
                Button("Length and Speed", systemImage: "timer") { showsSettings = true }
                Button("Rename", systemImage: "pencil") {
                    name = animation.shownClip.name
                    isRenaming = true
                }
                if animation.clip != nil {
                    Button("Duplicate", systemImage: "plus.square.on.square") { animation.duplicateClip() }
                    Button("Delete", systemImage: "trash", role: .destructive) { animation.deleteClip() }
                }
            }
        } label: {
            HStack(spacing: 5) {
                Text(animation.shownClip.name)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: 200, minHeight: 40, alignment: .leading)
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, 10)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .popover(isPresented: $showsSettings, arrowEdge: .bottom) { ClipSettings(animation: animation) }
        .alert("Rename Animation", isPresented: $isRenaming) {
            TextField("Name", text: $name)
            Button("Cancel", role: .cancel) {}
            Button("Rename") {
                let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
                if !name.isEmpty { animation.renameClip(name) }
            }
        }
    }
}

private struct ClipSettings: View {
    @Bindable var animation: AnimationController
    /// The clip when this opened. New lengths start from it, so keys come back when the clip grows again.
    @State private var original: Clip
    @State private var stretchesKeys = false

    init(animation: AnimationController) {
        self.animation = animation
        _original = State(initialValue: animation.shownClip)
    }

    var body: some View {
        let clip = animation.shownClip
        Form {
            Section {
                Stepper(value: Binding { clip.frameCount } set: { setLength($0) }, in: Clip.frameRange) {
                    LabeledContent("Length", value: String(localized: "\(clip.frameCount) frames"))
                }
                Toggle("Stretch Keys", isOn: $stretchesKeys)
            }
            Section {
                Picker("Speed", selection: Binding { clip.framesPerSecond } set: { animation.setSpeed($0) }) {
                    ForEach(Set(Clip.speeds + [clip.framesPerSecond]).sorted(), id: \.self) { Text("\($0) fps").tag($0) }
                }
                Toggle("Loop", isOn: Binding { clip.loops } set: { animation.setLoops($0) })
                Toggle("Play Stepped", isOn: $animation.isStepped)
            }
        }
        .frame(width: 330, height: 340)
        .scrollBounceBehavior(.basedOnSize)
        .onChange(of: stretchesKeys) { original = animation.shownClip }
    }

    private func setLength(_ frames: Int) { animation.setLength(frames, of: original, stretching: stretchesKeys) }
}

/// Everything about keys and poses, and the switch for the taller timeline.
private struct KeyButtons: View {
    let animation: AnimationController

    var body: some View {
        HStack(spacing: 2) {
            if !animation.selectedKeys.isEmpty {
                Menu {
                    Picker("Motion", selection: Binding { animation.selectedEasing } set: { if let easing = $0 { animation.setSelectedEasing(easing) } }) {
                        ForEach(Easing.allCases, id: \.self) { Label(String(localized: $0.title), systemImage: $0.symbol).tag(Easing?.some($0)) }
                    }
                    .pickerStyle(.inline)
                } label: {
                    BarSymbol(symbol: (animation.selectedEasing ?? .smooth).symbol)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Motion")
                BarButton(title: "Delete Keys", symbol: "trash") { animation.deleteSelectedKeys() }
            }
            Group {
                AddKeyButton(animation: animation)
                PoseMenu(animation: animation)
            }
            .disabled(!animation.hasModel)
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
                Label("Add Key", systemImage: "plus.diamond.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .frame(height: 34)
                    .background(.tint, in: .capsule)
                    .padding(.horizontal, 4)
            } else {
                BarSymbol(symbol: "plus.diamond")
            }
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .accessibilityLabel("Add Key")
    }
}

private struct PoseMenu: View {
    @Bindable var animation: AnimationController

    var body: some View {
        Menu {
            Section {
                Button("Key Whole Pose", systemImage: "plus.diamond") { animation.keyWholePose() }
                Button("Copy Pose", systemImage: "document.on.document") { animation.copyPose() }
                Button("Paste Pose", systemImage: "document.on.clipboard") { animation.pastePose() }
                    .disabled(!animation.canPastePose)
                Button("Mirror Pose", systemImage: "arrow.left.and.right.righttriangle.left.righttriangle.right") { animation.mirrorPose() }
                Button("Reset Pose", systemImage: "arrow.counterclockwise") { animation.resetPose() }
            }
            if let name = animation.selectionName {
                Section(name) {
                    if animation.canMirrorSelection {
                        Button("Mirror to Other Side", systemImage: "arrow.left.arrow.right") { animation.mirrorSelection() }
                    }
                    Button("Reset", systemImage: "arrow.counterclockwise") { animation.resetSelection() }
                }
            }
            Section {
                if animation.shownClip.hasKeys {
                    Button("Repeat Start at End", systemImage: "repeat") { animation.closeLoop() }
                }
                Toggle("Auto Key", systemImage: "record.circle", isOn: $animation.isAutoKeyOn)
            }
        } label: {
            BarSymbol(symbol: "ellipsis")
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Pose")
    }
}
