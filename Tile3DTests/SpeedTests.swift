import QuartzCore
import SwiftUI
import Synchronization
import Testing
@testable import Tile3D

/// How fast the canvas is on the device that runs this. Set TILE3D_SPEED to measure. Nothing is saved.
@MainActor
@Suite(.enabled(if: ProcessInfo.processInfo.environment["TILE3D_SPEED"] != nil), .serialized)
struct SpeedTests {
    private static let models: [(name: String, project: Project)] = [
        ("cottage", StarterScene.cottage.open() ?? .tileSet()), ("20000 tiles", Look.hills(tiles: 20_000))
    ]

    private func report(_ text: String) { print("SPEED | \(text)") }

    private func number(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(1)).locale(Locale(identifier: "en"))) }

    private var window: UIWindow? { UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).first }

    /// The graphics chip and the main thread, one image at a time at the size of the screen.
    @Test func imagesByThemselves() throws {
        let screen = try #require(window?.windowScene?.screen)
        let size = CGSize(width: max(screen.bounds.width, screen.bounds.height), height: min(screen.bounds.width, screen.bounds.height))
        report("screen \(Int(size.width * screen.scale)) x \(Int(size.height * screen.scale)) at \(screen.maximumFramesPerSecond) Hz")
        for (name, project) in Self.models {
            var frame = Look.frame(project, Look.camera(project))
            frame.overlay.showsGrid = true
            frame.edgeOpacity = 0.14
            func measure(_ what: String, detail: ImageDetail = ImageDetail(isFine: false), _ change: (inout SceneFrame) -> Void) throws {
                var gpu: [Double] = [], cpu: [Double] = []
                for _ in 0..<30 {
                    change(&frame)
                    let start = ContinuousClock.now
                    let commands = try Look.encode(frame, width: Int(size.width), height: Int(size.height), scale: Int(screen.scale), detail: detail).commands
                    cpu.append((ContinuousClock.now - start) / .milliseconds(1))
                    commands.commit()
                    commands.waitUntilCompleted()
                    gpu.append((commands.gpuEndTime - commands.gpuStartTime) * 1000)
                }
                report("\(name), \(what): graphics \(number(gpu.sorted()[15])) ms, main thread \(number(cpu.sorted()[15])) ms")
            }
            try measure("turning") { $0.camera.yaw += 0.03 }
            try measure("turning with 75 percent", detail: ImageDetail(pixels: 0.75, isFine: false)) { $0.camera.yaw += 0.03 }
            try measure("turning with 60 percent", detail: ImageDetail(pixels: 0.6, isFine: false)) { $0.camera.yaw += 0.03 }
            try measure("standing still") { _ in }
            try measure("the image after a movement", detail: .full) { $0.camera.yaw += 0.03 }
            frame.light.castsShadows = false
            try measure("turning without shadows") { $0.camera.yaw += 0.03 }
            frame.isLit = false
            try measure("turning without light") { $0.camera.yaw += 0.03 }
            frame.isLit = true
            frame.light.castsShadows = true
            // Some of the tiles flow, first painted from edge to edge and then with holes, which let their shadows change as well.
            for (what, hole) in [("the next picture of moving tiles", false), ("the next picture of moving tiles with holes", true)] {
                let still = frame.project, sheet = still.sheets[0].id, size = still.sheets[0].tileSize
                if hole { frame.project.sheets[0].layers[0].image[size + 2, size + 2] = .clear }
                frame.project.animate(PixelRect(x: size, y: size, width: size, height: size), onSheet: 0, with: .flow)
                var picture = 0
                try measure(what, detail: .full) { frame in
                    picture = (picture + 1) % 8
                    frame.pictures[sheet] = [picture]
                }
                (frame.project, frame.pictures) = (still, [:])
            }
            for (what, detail) in [("moving a point", ImageDetail(isFine: false)), ("moving a point with small shadow maps", ImageDetail(shadowSize: 1024, isFine: false))] {
                try measure(what, detail: detail) { frame in
                    frame.project.layers[0].mesh.updateVertices([0]) { $1.position.y += 0.01 }
                }
            }
        }
    }

    /// Work that happens besides drawing: saving, small pictures, undo and finding what a finger touches.
    @Test func everythingElse() throws {
        for (name, project) in Self.models {
            func measure(_ what: String, _ work: () throws -> Void) rethrows {
                var times: [Double] = []
                for _ in 0..<9 {
                    let start = ContinuousClock.now
                    try work()
                    times.append((ContinuousClock.now - start) / .milliseconds(1))
                }
                report("\(name), \(what): \(number(times.sorted()[4])) ms")
            }
            measure("picture for the main menu") { _ = Renderer.thumbnail(of: project) }
            measure("picture of a layer") { _ = Renderer.thumbnail(of: project, size: 80) }
            try measure("writing the file") { _ = try ProjectPackage.write(project) }
            let editor = Editor(document: ProjectDocument(project: project))
            measure("moving a point as one step") {
                editor.endMoment()
                editor.changeMesh { $0.updateVertices([0]) { $1.position.y += 0.01 } }
                editor.endMoment()
            }
            measure("undo") { editor.undo() }
        }
    }

    /// The whole editor on screen, the way a person sees it.
    @Test func editorOnScreen() async throws {
        let window = try #require(window), before = window.rootViewController, settings = CanvasSettings.shared
        let old = (settings.showsLayers, settings.showsLibrary, settings.foldsPanels)
        defer {
            window.rootViewController = before
            (settings.showsLayers, settings.showsLibrary, settings.foldsPanels) = old
        }
        for (name, project) in Self.models {
            let editor = Editor(document: ProjectDocument(project: project))
            window.rootViewController = UIHostingController(rootView: NavigationStack {
                EditorView(editor: editor, share: URL.temporaryDirectory) {}
            })
            (settings.showsLayers, settings.showsLibrary, settings.foldsPanels) = (false, false, false)
            try await Task.sleep(for: .seconds(1))
            await measure("\(name), turning") { editor.camera.yaw += 0.02 }
            editor.hidesTools = true
            try await Task.sleep(for: .milliseconds(500))
            await measure("\(name), turning without tools") { editor.camera.yaw += 0.02 }
            editor.hidesTools = false
            (settings.showsLayers, settings.showsLibrary) = (true, true)
            try await Task.sleep(for: .milliseconds(700))
            await measure("\(name), turning with all panels") { editor.camera.yaw += 0.02 }
            editor.beginChange()
            await measure("\(name), dragging a point") { editor.changeMesh { $0.updateVertices([0]) { $1.position.y += 0.005 } } }
            editor.cancelChange()
        }
    }

    private struct Menu: View {
        let library: ProjectStore
        @Namespace private var namespace

        var body: some View {
            HomeView(namespace: namespace, open: { _ in }, openFile: { _ in }, store: library, library: library, importer: LibraryImport(into: library))
        }
    }

    /// The library with a whole kit in it.
    @Test func libraryOnScreen() async throws {
        let window = try #require(window), before = window.rootViewController, defaults = UserDefaults.standard, tab = defaults.string(forKey: "home.tab")
        let folder = TemporaryFolder(), first = ProjectStore(folder: folder.url)
        defer {
            window.rootViewController = before
            defaults.set(tab, forKey: "home.tab")
        }
        for piece in SamplePiece.allCases { try await first.save(piece.project, name: piece.rawValue) }
        for number in 0..<300 { try FileManager.default.copyItem(at: first.items[number % first.items.count].url, to: folder.url.appending(path: "Object \(number).tile3d")) }
        defaults.set("library", forKey: "home.tab")
        for order in [ProjectOrder.date, .name] {
            defaults.set(order.rawValue, forKey: "library.order")
            let start = ContinuousClock.now, library = ProjectStore(folder: folder.url, pictureSize: 320), read = ContinuousClock.now
            window.rootViewController = UIHostingController(rootView: Menu(library: library))
            window.layoutIfNeeded()
            report("300 objects by \(order.rawValue): reading \(number((read - start) / .milliseconds(1))) ms, first image \(number((ContinuousClock.now - read) / .milliseconds(1))) ms")
            try await Task.sleep(for: .seconds(1))
            func scrollView(in view: UIView) -> UIScrollView? { (view as? UIScrollView).flatMap { $0.contentSize.height > 2000 ? $0 : nil } ?? view.subviews.lazy.compactMap(scrollView).first }
            let list = try #require(scrollView(in: window))
            await measure("300 objects by \(order.rawValue), resting") {}
            await measure("300 objects by \(order.rawValue), scrolling") { list.contentOffset.y = min(list.contentOffset.y + 30, list.contentSize.height - 900) }
            await measure("300 objects by \(order.rawValue), scrolling back") { list.contentOffset.y = max(list.contentOffset.y - 30, 0) }
            var info = task_vm_info_data_t(), count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
            _ = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) } }
            report("memory \(info.phys_footprint / 1_048_576) MB")
        }
        defaults.removeObject(forKey: "library.order")
    }

    /// Changes something before every image for two seconds, and counts how many images make it to the screen in time.
    private func measure(_ name: String, _ change: @escaping () -> Void) async {
        let presented = Presented()
        SceneCanvasView.onPresented = { time in presented.times.withLock { if time > 0 { $0.append(time) } } }
        defer { SceneCanvasView.onPresented = nil }
        let ticker = Ticker(change)
        try? await Task.sleep(for: .seconds(2))
        let steps = ticker.stop().dropFirst(5).sorted()
        guard steps.count > 10 else { return report("\(name): too few images") }
        let average = steps.reduce(0, +) / Double(steps.count)
        let shown = presented.times.withLock(\.self).sorted()
        let rate = shown.count > 10 ? "\(number(Double(shown.count - 1) / (shown.last! - shown[0])))" : "unknown"
        report("\(name): \(rate) images per second on the screen, main thread ready for \(number(1000 / average)), typical \(number(steps[steps.count / 2])) ms, slowest twentieth \(number(steps[steps.count * 19 / 20])) ms, work \(number(ticker.work)) ms")
    }

    /// When images reached the screen. The simulator does not tell.
    private final class Presented: Sendable {
        let times = Mutex<[CFTimeInterval]>([])
    }

    private final class Ticker: NSObject {
        private let change: () -> Void
        private var link: CADisplayLink?
        private var last: CFTimeInterval?
        private var steps: [Double] = []
        /// How long the main thread was busy with one change, on average, without drawing.
        private(set) var work = 0.0

        init(_ change: @escaping () -> Void) {
            self.change = change
            super.init()
            link = CADisplayLink(target: self, selector: #selector(tick))
            link?.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
            link?.add(to: .main, forMode: .common)
        }

        @objc private func tick(_ link: CADisplayLink) {
            let now = CACurrentMediaTime()
            if let last { steps.append((now - last) * 1000) }
            last = now
            change()
            work += ((CACurrentMediaTime() - now) * 1000 - work) / Double(steps.count + 1)
        }

        func stop() -> [Double] {
            link?.invalidate()
            return steps
        }
    }
}
