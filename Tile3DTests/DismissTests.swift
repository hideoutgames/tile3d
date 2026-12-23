import SwiftUI
import Testing
import UIKit
@testable import Tile3D

/// An open project stays open until somebody closes it.
@MainActor
struct DismissTests {
    /// Opens something with a zoom, just like the main menu does.
    private struct Menu: View {
        @State private var isOpen = false
        @Namespace private var space

        var body: some View {
            Color.gray.frame(width: 100, height: 100)
                .matchedTransitionSource(id: 1, in: space)
                .onAppear { isOpen = true }
                .fullScreenCover(isPresented: $isOpen) {
                    Color.blue.navigationTransition(.zoom(sourceID: 1, in: space)).interactiveDismissDisabled().background { DismissGuard() }
                }
        }
    }

    /// This also tells when a new version of the system calls its gestures something else.
    @Test func dragsDoNotCloseAProject() async throws {
        let window = UIWindow(windowScene: try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first))
        window.rootViewController = UIHostingController(rootView: Menu())
        window.isHidden = false
        defer { window.isHidden = true }
        func all(in view: UIView) -> [UIView] { [view] + view.subviews.flatMap(all) }
        var drags: [UIGestureRecognizer] { all(in: window).flatMap { $0.gestureRecognizers ?? [] }.filter { $0.name?.hasPrefix("com.apple.UIKit.ZoomInteractiveDismiss") == true } }
        var guards: [DismissGuard.GuardView] { all(in: window).compactMap { $0 as? DismissGuard.GuardView } }
        for _ in 0..<200 where guards.isEmpty || drags.count < 3 { try await Task.sleep(for: .milliseconds(10)) }
        let view = try #require(guards.first), others = all(in: window).flatMap { $0.gestureRecognizers ?? [] }.filter { !drags.contains($0) && $0.isEnabled }
        #expect(drags.count == 3 && view.watch.view === window)
        // They come back whenever the window changes, and are gone again at the next touch.
        for _ in 0..<2 {
            drags.forEach { $0.isEnabled = true }
            #expect(!view.gestureRecognizer(view.watch, shouldReceive: UIEvent()))
            #expect(drags.allSatisfy { !$0.isEnabled } && others.allSatisfy(\.isEnabled))
        }
    }
}
