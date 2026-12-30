import SwiftUI

/// Panels that are switched on in the bar at the top and stay open while people work.
struct SidePanels: View {
    let editor: Editor
    /// Where the panel of the current mode is, on screen.
    let modePanel: CGRect?
    @Bindable private var settings = CanvasSettings.shared
    @State private var frame = CGRect.zero
    /// The panel with the text field that somebody types into.
    @State private var typing: Kind?
    @State private var anchor = PanelAnchor()
    /// How many rows the list of the scene has. Only the list knows what is folded.
    @State private var sceneRows = 0
    /// What was opened last comes first. In a narrow window without room for all of them, the others fold up to their titles.
    @State private var latest: [Kind] = [.layers, .library, .history]

    private enum Kind { case layers, library, history }

    /// The title, one row, and what stands below the list. On a small iPad this still fits below the tiles of a selected face, and below the
    /// colors with those that were used last.
    nonisolated static let leastLayers: CGFloat = 140

    init(editor: Editor, modePanel: CGRect?) {
        self.editor = editor
        self.modePanel = modePanel
    }

    private var shown: [Kind] {
        // The list of the scene grows while people place things, so it comes after the library, and the history grows with every step.
        // Nothing moves away under a finger then.
        (settings.showsLibrary && (editor.mode == .model || editor.mode == .level) ? [.library] : []) + (settings.showsLayers ? [.layers] : [])
            + (settings.showsHistory ? [.history] : [])
    }

    /// The panel that has the corner, seen from here.
    private var corner: CGRect? { (modePanel ?? anchor.held)?.offsetBy(dx: -frame.minX, dy: -frame.minY) }

    private func open(_ kind: Kind) { latest = [kind] + latest.filter { $0 != kind } }

    /// Opens a panel that has folded up. When even one of them has no room, the panel of the mode folds as well.
    private func unfold(_ kind: Kind) {
        open(kind)
        let height = height(of: kind).least + CGFloat(shown.count - 1) * (PanelLayout.title + PanelLayout.gap)
        if let corner, corner.maxY + PanelLayout.gap + height > frame.height { settings.foldsPanels = true }
    }

    var body: some View {
        let all = shown, frames = PanelLayout.frames(
            for: all.map(height), width: Metrics.panelWidth, in: CGRect(origin: .zero, size: frame.size), below: corner, ranks: all.map { latest.firstIndex(of: $0)! },
            // The tiles come with one tool or a selection, and are gone again a moment later.
            isSteady: editor.mode == .model)
        // A window can be too small for all of them. The others come back as soon as the panel of the mode is folded.
        let visible = zip(all, frames).filter { $1.minX >= 0 }, kinds = visible.map(\.0)
        let places = visible.map { $1.offsetBy(dx: frame.minX, dy: frame.minY) }
        // The panels are on top of what is measured, because one that is still too tall would make the room look larger than it is.
        Color.clear.overlay(alignment: .topLeading) {
            ZStack(alignment: .topLeading) {
                ForEach(visible, id: \.0) { kind, place in
                    let isFolded = place.height <= PanelLayout.title
                    let place = typing == kind ? PanelLayout.lifted(place, above: editor.keyboardEdge.map { $0 - PanelLayout.gap - frame.minY }) : place
                    // The others keep their places, so that the list stays under the finger.
                    panel(kind, isFolded: isFolded)
                        .goesAway(while: editor.history.isLooking && kind != .history)
                        .background { TypingDetector { isTyping in if isTyping { typing = kind } else if typing == kind { typing = nil } } }
                        .gesture(TouchWatch(change: anchor.noteTouch))
                        .environment(\.panelHeight, place.height)
                        .frame(width: place.width, height: place.height)
                        .offset(x: place.minX, y: place.minY)
                        // The panel that somebody types into may have to cover the others.
                        .zIndex(typing == kind ? 1 : 0)
                        .transition(PanelTransition())
                }
            }
        }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame = $0 }
        .onChange(of: modePanel, initial: true) { anchor.modePanelMoves(to: modePanel) }
        // Whoever changes the mode, or opens or closes a panel, expects them to line up right away.
        .onChange(of: editor.mode) { anchor.settle() }
        .onChange(of: settings.showsLayers) { open(.layers) }
        .onChange(of: settings.showsLibrary) { open(.library) }
        .onChange(of: settings.showsHistory) {
            open(.history)
            if !settings.showsHistory { editor.history.stopLooking() }
        }
        .onChange(of: kinds) { anchor.settle() }
        .background {
            ValueWatch(value: places + [modePanel].compactMap(\.self)) { all in
                editor.pixels.sidePanel = places.min { $0.minX < $1.minX }
                editor.export.sidePanels = places
                editor.historyPanel = kinds.firstIndex(of: .history).map { places[$0] }
                editor.panels = all
            }
        }
        .onDisappear { editor.export.sidePanels = [] }
        .animation(.snappy(duration: 0.28), value: kinds)
        .animation(.snappy(duration: 0.28), value: latest)
        .animation(.snappy(duration: 0.28), value: modePanel)
        .animation(.snappy(duration: 0.28), value: anchor.held)
        .animation(.snappy(duration: 0.28), value: settings.foldsPanels)
        .animation(.snappy(duration: 0.28), value: editor.keyboardEdge)
        .animation(.snappy(duration: 0.28), value: typing)
    }

    @ViewBuilder private func panel(_ kind: Kind, isFolded: Bool) -> some View {
        let unfold = isFolded ? { unfold(kind) } : nil
        switch kind {
        case .layers:
            ToolPanel(title: editor.mode == .pixel ? "Layers" : "Scene", unfold: unfold, close: { settings.showsLayers = false }) {
                if editor.mode == .pixel { PixelLayersView(editor: editor) } else { LayersView(editor: editor, count: $sceneRows) }
            }
        case .library:
            ToolPanel(title: "Library", unfold: unfold, close: { settings.showsLibrary = false }) { LibraryView(editor: editor) }
        case .history:
            ToolPanel(title: "History", unfold: unfold, close: { settings.showsHistory = false }) { HistoryPanel(editor: editor) }
        }
    }

    private func height(of kind: Kind) -> PanelLayout.Height {
        switch kind {
        case .layers:
            let rows = editor.mode == .pixel ? editor.pixels.sheet?.layers.count ?? 1 : sceneRows
            let ideal = editor.mode == .pixel ? CGFloat(rows) * 44 + 108 : CGFloat(rows) * 44 + 54 + SceneExtras.height(for: SceneExtras.count(in: editor))
            // With many rows it takes what the others leave. The model moves aside for a second column, so a short list is better than a new column.
            return PanelLayout.Height(least: Self.leastLayers, ideal: min(max(ideal, 150), 640))
        case .library:
            return PanelLayout.Height(least: 230, ideal: min(max(LibraryView.height(for: Shelf.objects.items.count), 230), 460))
        case .history:
            return PanelLayout.Height(least: 210, ideal: min(max(HistoryPanel.height(for: editor), 210), 440))
        }
    }
}

/// A panel comes and goes in place. While it goes, fingers reach what is below it already.
private struct PanelTransition: Transition {
    func body(content: Content, phase: TransitionPhase) -> some View {
        content
            .scaleEffect(phase.isIdentity ? 1 : 0.94, anchor: .topTrailing)
            .opacity(phase.isIdentity ? 1 : 0)
            .allowsHitTesting(phase != .didDisappear)
    }
}

/// A floating panel with a button that closes it. The last 44 points of the first 46 belong to that button.
private struct ToolPanel<Content: View>: View {
    let title: LocalizedStringResource
    /// Opens the panel again after it has folded up. Nil while it is open.
    let unfold: (() -> Void)?
    let close: () -> Void
    @ViewBuilder let content: Content

    var body: some View {
        content
            // A folded panel is lower than its content would like to be.
            .frame(minHeight: 0, maxHeight: .infinity, alignment: .top)
            .frame(maxWidth: .infinity)
            // It stays alive, so that everything in it is the way it was.
            .opacity(unfold == nil ? 1 : 0)
            .allowsHitTesting(unfold == nil)
            .accessibilityHidden(unfold != nil)
            .overlay(alignment: .top) { if let unfold { foldedTitle(unfold) } }
            .clipShape(.rect(cornerRadius: Metrics.panelRadius))
            .overlay(alignment: .topTrailing) {
                Button("Close", systemImage: "xmark", action: close)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 44, height: 46)
                    .contentShape(.rect)
                    .hoverEffect(.highlight)
                    .padding(.trailing, 4)
            }
            .glassPanel()
    }

    private func foldedTitle(_ unfold: @escaping () -> Void) -> some View {
        Button(action: unfold) {
            HStack(spacing: 7) {
                Text(title).font(.headline)
                Image(systemName: "chevron.down").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                Spacer()
            }
            .padding(.leading, 18)
            .frame(height: PanelLayout.title)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .accessibilityHint("Shows the panel")
    }
}

/// Remembers where the panel of the mode was when a tap in one of the panels beside it closed it. They take its room as soon as
/// it is free, but not under a finger: until that has been away for a moment, the next tap has to find what it is meant for.
@Observable
final class PanelAnchor {
    private var isBusy = false
    private var last: CGRect?
    @ObservationIgnored private var modePanel: CGRect?
    @ObservationIgnored private var rest: Task<Void, Never>?

    /// Where the panel of the mode still counts, although it is gone.
    var held: CGRect? { isBusy ? last : nil }

    func modePanelMoves(to area: CGRect?) {
        modePanel = area
        if area != nil || !isBusy { last = area }
    }

    func noteTouch(_ isTouched: Bool) {
        rest?.cancel()
        isBusy = true
        guard !isTouched else { return }
        rest = Task { [weak self] in
            try? await Task.sleep(for: .seconds(0.8))
            if !Task.isCancelled { self?.settle() }
        }
    }

    func settle() {
        rest?.cancel()
        isBusy = false
        last = modePanel
    }
}

/// Notices fingers on a view without taking part in what they do there.
struct TouchWatch: UIGestureRecognizerRepresentable {
    let change: (Bool) -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> TouchWatcher {
        let watcher = TouchWatcher()
        watcher.cancelsTouchesInView = false
        watcher.delaysTouchesEnded = false
        watcher.delegate = context.coordinator
        return watcher
    }

    func updateUIGestureRecognizer(_ watcher: TouchWatcher, context: Context) { watcher.change = change }
}

/// Never recognizes anything, so that every other gesture goes on as if it was not there.
final class TouchWatcher: UIGestureRecognizer {
    var change: (Bool) -> Void = { _ in }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) { change(true) }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) { finish(event) }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { finish(event) }

    private func finish(_ event: UIEvent) {
        guard event.touches(for: self)?.contains(where: { $0.phase != .ended && $0.phase != .cancelled }) != true else { return }
        state = .failed
        change(false)
    }
}

/// Finds room for panels at the trailing edge: below the panel of the mode, or in columns beside it. In a narrow window, such as in portrait,
/// a second column would cover what people work on, so panels fold up to their titles instead.
nonisolated struct PanelLayout {
    struct Height: Equatable {
        /// With less than this, the panel moves to a column of its own.
        var least: CGFloat
        var ideal: CGFloat
    }

    static let gap: CGFloat = 12
    /// How high the title of a panel is, which is all that is left of one that has folded up.
    static let title: CGFloat = 46
    /// What two columns have to leave of the canvas.
    private static let leastCanvas: CGFloat = 400

    /// Those that have to fold up so that all of them fit below each other. The ones with the highest ranks go first. `room` is for all together.
    private static func folded(_ heights: [Height], _ ranks: [Int], room: CGFloat) -> [Height] {
        var result = heights
        for index in heights.indices.sorted(by: { ranks[$0] > ranks[$1] }) where result.reduce(-gap, { $0 + $1.least + gap }) > room {
            result[index] = Height(least: title, ideal: title)
        }
        return result
    }

    private typealias Column = (x: CGFloat, y: CGFloat, panels: [Int])

    /// Every panel goes to the first column with enough room, counted from the trailing edge.
    private static func columns(for heights: [Height], width: CGFloat, in area: CGRect, below panel: CGRect?) -> [Column] {
        var columns: [Column] = [(area.maxX - width, panel.map { max($0.maxY + gap, area.minY) } ?? area.minY, [])]
        for (index, height) in heights.enumerated() {
            func room(_ column: Column) -> CGFloat {
                area.maxY - column.y - column.panels.reduce(0) { $0 + heights[$1].least + gap }
            }
            if let column = columns.firstIndex(where: { room($0) >= height.least || ($0.panels.isEmpty && $0.y <= area.minY) }) {
                columns[column].panels.append(index)
            } else {
                // A wide panel of the mode pushes the next column farther away.
                let x = columns.count == 1 ? min(columns[0].x, panel?.minX ?? columns[0].x) : columns[columns.count - 1].x
                columns.append((x - gap - width, area.minY, [index]))
            }
        }
        return columns
    }

    /// `ranks` tell for each panel how many others were opened after it. Panels that have no room at all are beyond the leading edge. A steady
    /// layout has no more columns with the panel of the mode than without it, because the model would move aside every time that one comes. Those
    /// that have no room below it fold up as well.
    static func frames(for heights: [Height], width: CGFloat, in area: CGRect, below panel: CGRect?, ranks: [Int]? = nil, isSteady: Bool = false) -> [CGRect] {
        let isNarrow = area.width - (width + gap) * 2 < leastCanvas, ranks = ranks ?? Array(heights.indices)
        var heights = heights
        if isNarrow {
            heights = folded(heights, ranks, room: area.maxY - (panel.map { max($0.maxY + gap, area.minY) } ?? area.minY))
        } else if isSteady, panel != nil {
            let most = Self.columns(for: heights, width: width, in: area, below: nil).count, wanted = heights, order = heights.indices.sorted { ranks[$0] < ranks[$1] }
            func fits() -> Bool { Self.columns(for: heights, width: width, in: area, below: panel).count <= most }
            for index in order.reversed() where !fits() { heights[index] = Height(least: title, ideal: title) }
            // A short one may still have room where a tall one had none.
            for index in order where heights[index] != wanted[index] {
                let folded = heights[index]
                heights[index] = wanted[index]
                if !fits() { heights[index] = folded }
            }
        }
        let columns = Self.columns(for: heights, width: width, in: area, below: panel)
        var result = [CGRect](repeating: .zero, count: heights.count)
        for column in columns {
            var y = column.y
            for (place, index) in column.panels.enumerated() {
                // The panels below get what they would like to have, as long as enough is left for this one.
                let below = column.panels[(place + 1)...].reduce(0) { $0 + heights[$1].ideal + gap }
                let room = max(area.maxY - y - below, min(heights[index].least, area.maxY - y))
                result[index] = CGRect(x: column.x, y: y, width: width, height: max(min(heights[index].ideal, room), 0))
                y = result[index].maxY + gap
            }
        }
        return result
    }

    /// How far a model moves aside, as a share of half the width, when panels reach the middle of the canvas and would cover it. `tools` is what
    /// the palette at the other edge takes up.
    static func aside(for panels: [CGRect], in size: CGSize, tools: CGFloat = 90) -> Float {
        let edge = panels.filter { $0.minY < size.height * 0.7 && $0.maxY > size.height * 0.3 }.map(\.minX).min() ?? size.width
        guard size.width > 0, edge < size.width / 2 + 200, edge > tools + 240 else { return 0 }
        return Float((tools + edge) / size.width) - 1
    }

    /// Panels that begin farther down are not in the way of anything at the top of the canvas.
    private static let reach: CGFloat = 270
    /// With less room beside them, panels are not avoided any more.
    private static let leastRoom: CGFloat = 240

    /// How far a note at the top of the canvas moves to the side, so that it touches no panel and stays above the model, which has moved by
    /// `aside`.
    static func noteShift(for panels: [CGRect], aside: Float, in size: CGSize) -> CGFloat {
        let edge = panels.filter { $0.minY < reach }.map(\.minX).min() ?? .infinity
        return min(CGFloat(aside) / 2 * size.width, edge - 120 - size.width / 2, 0)
    }

    /// Whether a note fits beside the panels. `moved` is how far they have made room for others already.
    static func hasRoom(beside panels: [CGRect], moved: CGFloat) -> Bool { panels.allSatisfy { $0.minX >= leastRoom || $0.minY - moved >= reach } }

    /// The room beside the panels for a note with several lines. It gets narrower before it touches one. In a small window it stays in the
    /// middle, and lies on top of the panels for its short time.
    static func longNote(for panels: [CGRect], in size: CGSize) -> (width: CGFloat, shift: CGFloat) {
        let edge = panels.filter { $0.minY < reach }.map(\.minX).min() ?? size.width, margin: CGFloat = 12
        guard edge >= leastRoom else { return (min(size.width - margin * 2, 480), 0) }
        let width = min(edge - margin * 2, 480)
        return (width, min(edge - margin - width / 2 - size.width / 2, 0))
    }

    /// Moves a panel up, and makes it shorter when it has to be, so that the keyboard does not cover it.
    static func lifted(_ frame: CGRect, above edge: CGFloat?) -> CGRect {
        guard let edge, frame.maxY > edge else { return frame }
        let height = min(frame.height, max(edge, 0))
        return CGRect(x: frame.minX, y: max(edge - height, 0), width: frame.width, height: height)
    }
}

/// Tells the editor where the panel of the current mode is.
struct ModePanelFrame: PreferenceKey {
    static let defaultValue: CGRect? = nil

    static func reduce(value: inout CGRect?, nextValue: () -> CGRect?) { value = nextValue() ?? value }
}
