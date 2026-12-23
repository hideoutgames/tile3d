import Metal
import QuartzCore
import SwiftUI
import Testing
@testable import Tile3D

/// How much work the main menu is on the device that runs this. Set TILE3D_SPEED to measure. Nothing is saved.
@MainActor
@Suite(.enabled(if: ProcessInfo.processInfo.environment["TILE3D_SPEED"] != nil), .serialized)
struct MenuSpeedTests {
    @Observable
    final class Stage {
        var session: ProjectSession?
    }

    private struct Menu: View {
        let store: ProjectStore
        let library: ProjectStore
        @Bindable var stage: Stage
        @Namespace private var namespace

        var body: some View {
            HomeView(namespace: namespace, open: { _ in }, openFile: { _ in }, store: store, library: library, importer: LibraryImport(into: library))
                .environment(\.isCovered, stage.session != nil)
                // A window of a test does not say so by itself.
                .environment(\.scenePhase, .active)
                .fullScreenCover(item: $stage.session) { session in
                    NavigationStack { EditorView(editor: session.editor, share: session.item.url) {} }
                        .navigationTransition(.zoom(sourceID: session.source, in: namespace))
                }
        }
    }

    private func report(_ text: String) { print("MENU | \(text)") }
    private func number(_ value: Double, _ digits: Int = 1) -> String { value.formatted(.number.precision(.fractionLength(digits)).locale(Locale(identifier: "en"))) }

    private var window: UIWindow? { UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).first }

    private static func scrollView(in view: UIView) -> UIScrollView? {
        (view as? UIScrollView).flatMap { $0.contentSize.height > $0.bounds.height * 1.5 ? $0 : nil } ?? view.subviews.lazy.compactMap(scrollView).first
    }

    /// Shows the main menu with some projects in it, each with a picture, for as long as `body` takes.
    private func withMenu(_ count: Int, _ style: UIUserInterfaceStyle = .light, _ body: @MainActor (UIWindow, ProjectStore, Stage) async throws -> Void) async throws {
        let window = try #require(window), before = window.rootViewController, folder = TemporaryFolder(), defaults = UserDefaults.standard, tab = defaults.string(forKey: "home.tab")
        defer {
            window.rootViewController = before
            window.overrideUserInterfaceStyle = .unspecified
            defaults.set(tab, forKey: "home.tab")
        }
        defaults.set("projects", forKey: "home.tab")
        window.overrideUserInterfaceStyle = style
        let first = ProjectStore(folder: folder.url.appending(path: "First", directoryHint: .isDirectory)), place = folder.url.appending(path: "All", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        for scene in StarterScene.allCases { try await first.save(scene.open()!, name: scene.rawValue) }
        for number in 0..<count { try FileManager.default.copyItem(at: first.items[number % first.items.count].url, to: place.appending(path: "Project \(number).tile3d")) }
        let watch = Watch(), store = ProjectStore(folder: place), stage = Stage()
        window.rootViewController = UIHostingController(rootView: Menu(store: store, library: ProjectStore(folder: folder.url.appending(path: "Library", directoryHint: .isDirectory)), stage: stage))
        window.layoutIfNeeded()
        let start = watch.time
        try await Task.sleep(for: .seconds(1.5))
        report("\(count) projects, opening: \(number(start)) ms until the first image, \(watch.stop())")
        try await Task.sleep(for: .seconds(1))
        try await body(window, store, stage)
    }

    @Test(arguments: [(0, UIUserInterfaceStyle.light), (40, .light), (40, .dark)]) func menuOnScreen(_ count: Int, _ style: UIUserInterfaceStyle) async throws {
        try await withMenu(count, style) { window, store, stage in
            let title = "\(count) projects, \(style == .light ? "light" : "dark")"
            @MainActor func measure(_ name: String, seconds: Double = 3, _ change: @escaping () -> Void = {}) async throws {
                let watch = Watch(change)
                try await Task.sleep(for: .seconds(seconds))
                report("\(title), \(name): \(watch.stop())")
            }
            try await measure("resting")
            guard count > 0 else { return }
            let list = try #require(Self.scrollView(in: window))
            list.delegate?.scrollViewWillBeginDragging?(list)
            try await measure("scrolling slowly") { list.contentOffset.y = min(list.contentOffset.y + 4, list.contentSize.height - list.bounds.height) }
            list.contentOffset.y = 0
            try await measure("scrolling fast") { list.contentOffset.y = min(list.contentOffset.y + 30, list.contentSize.height - list.bounds.height) }
            list.contentOffset.y = 0
            list.delegate?.scrollViewDidEndDragging?(list, willDecelerate: false)
            try await Task.sleep(for: .seconds(1))

            let item = store.items[0], file = ProjectFile(item.url)
            #expect(await file.openProject())
            let session = ProjectSession(file: file, item: item, store: store)
            stage.session = session
            try await Task.sleep(for: .seconds(2))
            try await measure("under an editor")
            session.editor.change { $0.objects[0].name = "Changed" }
            let watch = Watch()
            stage.session = nil
            #expect(await session.close())
            try await Task.sleep(for: .seconds(1))
            report("\(title), leaving a project: \(watch.stop())")
        }
    }

    /// What the system does to put the page together, measured with its own renderer. While something moves behind the cards or the cards themselves
    /// move, it has to do that for every image.
    @Test(arguments: [(0, UIUserInterfaceStyle.light), (40, .light), (40, .dark)]) func pageByItself(_ count: Int, _ style: UIUserInterfaceStyle) async throws {
        try await withMenu(count, style) { window, _, _ in
            let device = try #require(MTLCreateSystemDefaultDevice()), queue = try #require(device.makeCommandQueue())
            let view = try #require(window.rootViewController?.view), size = view.bounds.size, scale = window.screen.scale
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: Int(size.width * scale), height: Int(size.height * scale), mipmapped: false)
            descriptor.usage = [.renderTarget, .shaderRead]
            let texture = try #require(device.makeTexture(descriptor: descriptor)), root = CALayer()
            view.removeFromSuperview()
            root.bounds.size = CGSize(width: texture.width, height: texture.height)
            root.anchorPoint = .zero
            view.layer.transform = CATransform3DMakeScale(scale, scale, 1)
            view.layer.position = CGPoint(x: root.bounds.midX, y: root.bounds.midY)
            root.addSublayer(view.layer)
            let renderer = CARenderer(mtlTexture: texture, options: [kCARendererMetalCommandQueue: queue])
            renderer.layer = root
            renderer.bounds = root.bounds
            CATransaction.flush()
            // Others may use the chip as well, so the best of several rounds counts.
            var rounds: [Double] = []
            for _ in 0..<12 {
                let first = try #require(queue.makeCommandBuffer())
                first.commit()
                for _ in 0..<20 {
                    renderer.beginFrame(atTime: CACurrentMediaTime(), timeStamp: nil)
                    renderer.addUpdate(renderer.bounds)
                    renderer.render()
                    renderer.endFrame()
                }
                let last = try #require(queue.makeCommandBuffer())
                last.commit()
                await last.completed()
                rounds.append((last.gpuStartTime - first.gpuEndTime) * 1000 / 20)
            }
            report("\(count) projects, \(style == .light ? "light" : "dark"), putting the page together: \(number(rounds.min()!, 2)) ms on the graphics chip")
        }
    }

    /// Changes something before every image, and finds out how much work that is and whether every image is in time.
    private final class Watch: NSObject {
        private let change: () -> Void
        private var link: CADisplayLink?
        private var last: CFTimeInterval?
        private var steps: [Double] = []
        private let start = CACurrentMediaTime(), work = Watch.work

        /// Milliseconds since it began.
        var time: Double { (CACurrentMediaTime() - start) * 1000 }

        init(_ change: @escaping () -> Void = {}) {
            self.change = change
            super.init()
            link = CADisplayLink(target: self, selector: #selector(tick))
            link?.add(to: .main, forMode: .common)
        }

        @objc private func tick(_ link: CADisplayLink) {
            let now = CACurrentMediaTime()
            steps.append((now - (last ?? start)) * 1000)
            last = now
            change()
        }

        func stop() -> String {
            link?.invalidate()
            func text(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(1)).locale(Locale(identifier: "en"))) }
            let busy = Self.work - work
            return "main thread busy \(text(busy)) ms in \(text(time / 1000)) s, \(steps.count { $0 > 25 }) of \(steps.count) images late, longest wait \(text(steps.max() ?? 0)) ms"
        }

        /// Milliseconds that the main thread has been working.
        private static var work: Double {
            var info = thread_basic_info(), count = mach_msg_type_number_t(MemoryLayout<thread_basic_info>.size / MemoryLayout<natural_t>.size)
            _ = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { thread_info(mach_thread_self(), thread_flavor_t(THREAD_BASIC_INFO), $0, &count) } }
            return Double(info.user_time.seconds + info.system_time.seconds) * 1000 + Double(info.user_time.microseconds + info.system_time.microseconds) / 1000
        }
    }
}
