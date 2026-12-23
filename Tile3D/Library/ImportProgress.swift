import SwiftUI

/// How far an import is. A tap stops it, like a download in the App Store.
struct ImportRing: View {
    let importer: LibraryImport

    var body: some View {
        Button(action: importer.stop) {
            ZStack {
                if importer.total == 0 {
                    ProgressView()
                } else {
                    Circle().stroke(.quaternary, lineWidth: 2.5)
                    Circle()
                        .trim(from: 0, to: Double(importer.done) / Double(importer.total))
                        .stroke(.tint, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .animation(.linear(duration: 0.2), value: importer.done)
                    RoundedRectangle(cornerRadius: 1.5).fill(.tint).frame(width: 7, height: 7)
                }
            }
            .frame(width: 22, height: 22)
            .frame(width: 44, height: 44)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .accessibilityLabel("Stop Import")
        .accessibilityValue("\(importer.done) of \(importer.total)")
    }
}

/// The ring with numbers for the main menu, and afterward what people should know about the models.
struct ImportNote: View {
    let importer: LibraryImport

    var body: some View {
        ZStack {
            if importer.isSlow {
                HStack(spacing: 0) {
                    ImportRing(importer: importer)
                    if importer.total > 0 {
                        Text("\(importer.done) of \(importer.total)")
                            .font(.callout.weight(.medium))
                            .monospacedDigit()
                            .padding(.trailing, 18)
                            .accessibilityHidden(true)
                    }
                }
                .frame(height: 44)
                .glassEffect(.regular, in: .capsule)
                .transition(.opacity.combined(with: .offset(y: 8)))
            } else if let note = importer.note {
                Label(note, systemImage: "photo.badge.exclamationmark")
                    .font(.callout.weight(.medium))
                    .padding(.horizontal, 18)
                    .padding(.vertical, 10)
                    .frame(maxWidth: 440)
                    .fixedSize(horizontal: false, vertical: true)
                    .glassEffect(.regular, in: .rect(cornerRadius: 22))
                    .transition(.opacity.combined(with: .offset(y: 8)))
            }
        }
        .animation(.snappy(duration: 0.3), value: importer.isSlow)
        .animation(.snappy(duration: 0.3), value: importer.note)
        .onChange(of: importer.note) { if let note = importer.note { AccessibilityNotification.Announcement(note).post() } }
    }
}

extension View {
    /// Tells people what did not work in the library, as soon as they look at this view and are not in the middle of something.
    func showsLibraryReports(isBusy: @escaping () -> Bool = { false }) -> some View { modifier(LibraryReports(isBusy: isBusy)) }
}

private struct LibraryReports: ViewModifier {
    let isBusy: () -> Bool
    private let importer = LibraryImport.shared
    @State private var place = PlaceOnScreen()
    @State private var report: LibraryImport.Report?
    @State private var isShown = false

    func body(content: Content) -> some View {
        content
            .background { PlaceFinder(place: place) }
            .task(id: isShown ? 0 : importer.reports.count) {
                // The app may have several windows, and most of them are hidden. Something else may be on top of this one, too.
                while !isShown, !importer.reports.isEmpty {
                    if place.isInFront, !isBusy() {
                        report = importer.takeReport()
                        isShown = true
                    } else {
                        guard (try? await Task.sleep(for: .milliseconds(300))) != nil else { return }
                    }
                }
            }
            .alert(report?.title ?? "", isPresented: $isShown) {} message: {
                if let report, !report.message.isEmpty { Text(report.message) }
            }
    }
}

/// Knows whether people see a view right now.
private final class PlaceOnScreen {
    fileprivate weak var view: UIView?

    /// Whether the window is in use, and no sheet, alert or other screen lies on top of the view.
    var isInFront: Bool {
        guard let view, view.window?.windowScene?.activationState == .foregroundActive else { return false }
        let controller = sequence(first: view as UIResponder, next: \.next).lazy.compactMap { $0 as? UIViewController }.first
        return controller?.presentedViewController == nil
    }
}

private struct PlaceFinder: UIViewRepresentable {
    let place: PlaceOnScreen

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        place.view = view
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {}
}

extension View {
    /// Scrolls to what comes into the library, unless somebody has scrolled away meanwhile. `begin` is called when an import starts.
    func followsImport(_ importer: LibraryImport?, _ scroller: ScrollViewProxy, begin: @escaping () -> Void) -> some View {
        modifier(FollowImport(importer: importer, scroller: scroller, begin: begin))
    }
}

private struct FollowImport: ViewModifier {
    let importer: LibraryImport?
    let scroller: ScrollViewProxy
    let begin: () -> Void
    @State private var isFollowing = true
    @State private var seen: ProjectItem.ID?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .onScrollPhaseChange { _, phase in if phase == .interacting { isFollowing = false } }
            .onChange(of: importer?.isRunning) {
                guard importer?.isRunning == true else { return }
                isFollowing = true
                begin()
            }
            .task(id: importer?.arrival) {
                guard let arrival = importer?.arrival, arrival != seen else { return }
                seen = arrival
                if isFollowing { withAnimation(reduceMotion ? nil : .smooth(duration: 0.4)) { scroller.scrollTo(arrival, anchor: .center) } }
            }
    }
}
