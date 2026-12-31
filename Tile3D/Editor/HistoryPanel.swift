import SwiftUI

/// Everything that was done to the project, the latest first, with a small picture for every few minutes. A tap shows on the canvas what it looked
/// like then. The project only changes when somebody decides to go back there, and whatever came later stays in the list.
///
/// The last 44 points of the header belong to the button that closes the panel around it.
struct HistoryPanel: View {
    let editor: Editor
    /// Chapters that show their single steps.
    @State private var unfolded: Set<ProjectHistory.Chapter.ID> = []

    /// How tall the panel would like to be.
    static func height(for editor: Editor) -> CGFloat { 46 + CGFloat(editor.history.chapters.count) * ChapterRow.height + 10 }

    private enum Row: Identifiable {
        case day(Date)
        case chapter(ProjectHistory.Chapter)
        case step(ProjectHistory.State)

        var id: AnyHashable {
            switch self {
            case .day(let date): date
            case .chapter(let chapter): chapter.id
            case .step(let state): [state.id]
            }
        }
    }

    private var rows: [Row] {
        var result: [Row] = [], day = Date.now
        for chapter in editor.history.chapters.reversed() {
            if let time = chapter.last.time, !chapter.isPresent, !Calendar.current.isDate(time, inSameDayAs: day) {
                result.append(.day(Calendar.current.startOfDay(for: time)))
                day = time
            }
            result.append(.chapter(chapter))
            if unfolded.contains(chapter.id) { result += chapter.states.reversed().map(Row.step) }
        }
        return result
    }

    var body: some View {
        let history = editor.history!
        PanelContent(title: "History") {
            // It shows all of them as a video.
            if editor.mode != .export || !editor.export.isTimelapse {
                Button { editor.export.openTimelapse() } label: { Image(systemName: "film").frame(width: 44, height: 46).contentShape(.rect) }
                    .buttonStyle(.plain)
                    .hoverEffect(.highlight)
                    .padding(.horizontal, -12)
                    .accessibilityLabel("Timelapse")
                    .needs(editor.export.hasSteps ? nil : "No steps yet")
                    .disabled(history.isLooking)
            }
        } content: {
            FadingList(present: history.returns) {
                ForEach(rows) { row in
                    switch row {
                    case .day(let date): DayRow(date: date)
                    case .chapter(let chapter):
                        ChapterRow(history: history, chapter: chapter, isUnfolded: unfolded.contains(chapter.id)) {
                            withAnimation(.snappy(duration: 0.25)) { unfolded.formSymmetricDifference([chapter.id]) }
                        }
                    case .step(let state): StepRow(state: state, isShown: history.shown == state.id) { history.look(at: state) }
                    }
                }
            }
        }
        .task(id: history.hasNamelessSteps) { await history.findNames() }
    }
}

/// Rows fade out where there is more to scroll to.
private struct FadingList<Rows: View>: View {
    /// Leads back to the top as soon as it changes, because the present is there.
    let present: Int
    @ViewBuilder let rows: Rows
    @State private var place = ScrollPosition(edge: .top)
    @State private var isAtTop = true
    @State private var isAtEnd = true

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 0) { rows }.padding(.bottom, 8)
        }
        .scrollIndicators(.hidden)
        .scrollPosition($place)
        .onChange(of: present) { withAnimation(.snappy(duration: 0.35)) { place.scrollTo(edge: .top) } }
        .onScrollGeometryChange(for: [Bool].self) { [$0.contentOffset.y <= 1, $0.contentOffset.y + $0.containerSize.height >= $0.contentSize.height - 1] } action: { _, edges in
            (isAtTop, isAtEnd) = (edges[0], edges[1])
        }
        .mask {
            VStack(spacing: 0) {
                LinearGradient(colors: [.black.opacity(isAtTop ? 1 : 0), .black], startPoint: .top, endPoint: .bottom).frame(height: 14)
                Rectangle()
                LinearGradient(colors: [.black, .black.opacity(isAtEnd ? 1 : 0)], startPoint: .top, endPoint: .bottom).frame(height: 20)
            }
        }
    }
}

// MARK: Rows

private struct DayRow: View {
    let date: Date

    var body: some View {
        Text(date.nameOfDay)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, minHeight: 32, alignment: .bottomLeading)
            .padding(.leading, 18)
            .padding(.bottom, 4)
            .accessibilityAddTraits(.isHeader)
    }
}

private extension Date {
    /// Such as "Yesterday".
    var nameOfDay: String {
        let formatter = DateFormatter()
        (formatter.dateStyle, formatter.timeStyle, formatter.doesRelativeDateFormatting) = (.medium, .none, true)
        return formatter.string(from: self)
    }
}

/// A few minutes of work: what the model looked like at the end of them, and how much was done.
private struct ChapterRow: View {
    let history: HistoryController
    let chapter: ProjectHistory.Chapter
    let isUnfolded: Bool
    let fold: () -> Void

    static let height: CGFloat = 70
    private var isShown: Bool { history.shown == chapter.last.id }
    private var isFaint: Bool { chapter.isTakenBack && !isShown }

    private var title: LocalizedStringResource {
        if chapter.isPresent { "Now" } else if let time = chapter.last.time { "\(time.formatted(date: .omitted, time: .shortened))" } else { "Earlier" }
    }

    private var steps: LocalizedStringResource {
        switch (chapter.stepCount, chapter.isTakenBack) {
        case (0, _): "No steps yet"
        case (1, false): "1 step"
        case (1, true): "1 step taken back"
        case (let count, false): "\(count) steps"
        case (let count, true): "\(count) steps taken back"
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            // A second tap shows what was done in detail.
            Button { if isShown { fold() } else { history.look(at: chapter.last) } } label: {
                HStack(spacing: 12) {
                    StatePicture(history: history, state: chapter.last).opacity(isFaint ? 0.7 : 1)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).font(.callout.monospacedDigit()).fontWeight(isShown ? .semibold : .medium).foregroundStyle(isFaint ? .secondary : .primary)
                        Text(steps).font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
                    }
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.leading, 8)
                .frame(height: Self.height)
                .contentShape(.rect)
            }
            .accessibilityAddTraits(isShown ? .isSelected : [])
            Button(action: fold) {
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(isUnfolded ? 90 : 0))
                    .frame(width: 40, height: Self.height)
                    .contentShape(.rect)
            }
            .accessibilityLabel(isUnfolded ? "Fold" : "Show Steps")
        }
        .buttonStyle(.plain)
        // The step itself is marked as soon as it can be seen.
        .background { RowMark(isShown: isShown && !isUnfolded) }
        .padding(.horizontal, 6)
    }
}

/// Whatever the canvas shows is marked, like the layer in hand in the list of the scene.
private struct RowMark: View {
    let isShown: Bool

    var body: some View { RoundedRectangle(cornerRadius: 14).fill(isShown ? AnyShapeStyle(.tint.opacity(0.16)) : AnyShapeStyle(.clear)).padding(.vertical, 1) }
}

private struct StatePicture: View {
    let history: HistoryController
    let state: ProjectHistory.State
    /// The one from before stays until there is another one.
    @State private var last: CGImage?

    var body: some View {
        let picture = history.picture(of: state), size = HistoryController.pictureSize
        ZStack {
            RoundedRectangle(cornerRadius: 11).fill(.quaternary.opacity(0.5))
            if let picture = picture ?? last {
                Image(decorative: picture, scale: 1)
                    .resizable()
                    // Small sheets show their pixels.
                    .interpolation(CGFloat(max(picture.width, picture.height)) < size * 3 ? .none : .high)
                    .scaledToFit()
                    .padding(2)
            }
        }
        .frame(width: size, height: size)
        .clipShape(.rect(cornerRadius: 11))
        .onAppear { history.wantPicture(of: state) }
        .onDisappear { history.needPictureNoMore(of: state) }
        .onChange(of: state) { old, new in
            history.needPictureNoMore(of: old)
            history.wantPicture(of: new)
        }
        .onChange(of: history.pictureSheet) { history.wantPicture(of: state) }
        .onChange(of: picture, initial: true) { if let picture { last = picture } }
        .accessibilityHidden(true)
    }
}

private struct StepRow: View {
    let state: ProjectHistory.State
    let isShown: Bool
    let look: () -> Void

    private var isFirst: Bool { state.id == ProjectHistory.beginning }
    private var title: LocalizedStringResource { isFirst ? "Beginning" : state.name?.title ?? "Step" }
    private var symbol: String { isFirst ? "flag" : state.name?.symbol ?? "circle.dotted" }

    var body: some View {
        Button(action: look) {
            HStack(spacing: 10) {
                Image(systemName: symbol)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(isShown ? AnyShapeStyle(.tint) : state.isTakenBack ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.secondary))
                    .frame(width: 24)
                Text(title)
                    .font(.callout)
                    .fontWeight(isShown ? .semibold : .regular)
                    .foregroundStyle(state.isTakenBack ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.primary))
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.leading, 24)
            .frame(height: 38)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .background { RowMark(isShown: isShown) }
        .padding(.horizontal, 6)
        .accessibilityAddTraits(isShown ? .isSelected : [])
    }
}
