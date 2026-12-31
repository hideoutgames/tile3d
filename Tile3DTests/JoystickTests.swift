import SwiftUI
import Testing
import UIKit
@testable import Tile3D

/// With the joystick turned on, the tools move up as far as they have to, and nothing at the leading edge covers anything else.
@MainActor @Suite(.serialized) struct JoystickTests {
    /// The short and the long side of every iPad.
    private static let iPads: [(CGFloat, CGFloat)] = [(744, 1133), (810, 1080), (820, 1180), (834, 1194), (834, 1210), (1024, 1366), (1032, 1376)]

    /// What a mode gets of a window that fills the screen.
    private func area(_ width: CGFloat, _ height: CGFloat) -> CGSize { CGSize(width: width - 2 * Metrics.margin, height: height - (TopBarRoom.isNarrow(width) ? 152 : 94) - 36) }

    private func tools(_ count: Int) -> CGSize { CGSize(width: Metrics.paletteWidth, height: Metrics.paletteHeight(count)) }

    /// On every iPad, the joystick has room below the tools of each mode, and these move no farther than they have to.
    @Test func everyIPadHasRoomBelowTheTools() {
        for (short, long) in Self.iPads {
            for area in [area(long, short), area(short, long)] {
                let bar = area.width < 1028 ? ToolColumnLayout.row : 0, handles = HandleBar.place(in: area, tools: tools(8).height, barHeight: 50)
                let modes: [(String, CGSize, ToolColumnLayout)] = [
                    ("Model", tools(8), ToolColumnLayout(below: ModelingView.room(below: handles, in: area, barHeight: 50), hasJoystick: true)),
                    ("Pixel", tools(8), ToolColumnLayout(below: bar, most: CGSize(width: 108, height: tools(8).height + ToolColumnLayout.row), hasJoystick: true)),
                    ("Level", tools(10), ToolColumnLayout(below: bar, hasJoystick: true)),
                    ("Rig", tools(4), ToolColumnLayout(hasJoystick: true))
                ]
                for (name, tools, layout) in modes {
                    let (place, joystick) = layout.frames(of: tools, in: area), middle = (area.height - tools.height) / 2
                    #expect(joystick.minX == 0 && joystick.maxY == area.height - layout.below, "\(name), \(area)")
                    #expect(place.minY >= 0 && joystick.minY - place.maxY >= ToolColumnLayout.gap, "\(name), \(area)")
                    #expect(place.minY == middle || joystick.minY - place.maxY == ToolColumnLayout.gap && place.minY < middle, "\(name), \(area)")
                }
            }
        }
        // The buttons for a tile stand above the tools of Pixel.
        let small = area(1133, 744), layout = ToolColumnLayout(most: CGSize(width: 108, height: tools(8).height + ToolColumnLayout.row), hasJoystick: true)
        #expect(layout.frames(of: tools(8), in: small).tools.minY >= ToolColumnLayout.row)
    }

    /// In a low window there is only room beside the tools, which then stay in the middle, and above the bar.
    @Test func lowWindowsPutItBesideTheTools() {
        for height in stride(from: CGFloat(300), through: 900, by: 10) {
            for below in [CGFloat(0), 62, 124] {
                let area = CGSize(width: 1000, height: height), tools = tools(8), layout = ToolColumnLayout(below: below, hasJoystick: true)
                let (place, joystick) = layout.frames(of: tools, in: area)
                #expect(!place.insetBy(dx: -11, dy: -11).intersects(joystick), "\(height), \(below)")
                #expect(joystick.maxY <= height - below, "\(height), \(below)")
                if joystick.minX > 0 {
                    #expect(joystick.maxY == height - max(below, 62) && place == ToolColumnLayout(below: below).frames(of: tools, in: area).tools, "\(height), \(below)")
                }
            }
        }
        // It does not go to the side and back when buttons come and go below the tools.
        let area = CGSize(width: 1000, height: 420), most = CGSize(width: 0, height: 302), layout = ToolColumnLayout(beside: 0, most: most, hasJoystick: true)
        #expect(layout.frames(of: tools(3), in: area).joystick == layout.frames(of: CGSize(width: 54, height: 302), in: area).joystick)
    }

    /// The places above rely on that.
    @Test func palettesAreAsTallAsExpected() {
        for count in [1, 3, 8, 10] {
            let items = (0..<count).map { ToolItem(value: $0, title: "Tool", symbol: "cube") }
            let size = UIHostingController(rootView: ToolPalette(items: items, selection: .constant(0))).sizeThatFits(in: CGSize(width: 500, height: 2000))
            #expect(size == tools(count), "\(count)")
        }
    }

    // MARK: The real editor

    /// Shows an editor in a window of its own, and tells where the joystick and everything else on the canvas are.
    private func show(_ size: CGSize, _ body: (Editor, () async throws -> (joystick: [CGRect], others: [CGRect])) async throws -> Void) async throws {
        let settings = CanvasSettings.shared, old = (settings.showsJoystick, settings.showsLayers, settings.foldsPanels)
        let scene = try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene), window = UIWindow(windowScene: scene)
        window.windowLevel = .alert + 1
        window.frame = CGRect(origin: .zero, size: size)
        defer {
            window.isHidden = true
            (settings.showsJoystick, settings.showsLayers, settings.foldsPanels) = old
        }
        (settings.showsJoystick, settings.showsLayers, settings.foldsPanels) = (true, true, false)
        let editor = Editor(document: ProjectDocument(project: Humanoid.project()))
        window.rootViewController = UIHostingController(rootView: NavigationStack { EditorView(editor: editor, share: URL.temporaryDirectory) {} })
        window.isHidden = false
        try await body(editor) {
            var last: [CGRect] = [], still = 0
            while still < 6 {
                try await Task.sleep(for: .milliseconds(40))
                let now = editor.references.layout.covers + editor.references.bars
                (last, still) = (now, now == last && !now.isEmpty ? still + 1 : 0)
            }
            let stick = CGSize(width: ToolColumnLayout.joystick, height: ToolColumnLayout.joystick)
            return (last.filter { $0.size == stick }, last.filter { $0.size != stick })
        }
    }

    @Test(arguments: [CGSize(width: 1210, height: 834), CGSize(width: 1133, height: 744), CGSize(width: 744, height: 1133)])
    func nothingCoversTheJoystick(size: CGSize) async throws {
        try await show(size) { editor, places in
            let bone = try #require(editor.project.skeleton.bones.first)
            for (mode, prepare) in [
                (EditorMode.model, { editor.modeling.select(objects: [editor.project.activeObjectID]) }), (.model, { editor.modeling.tool = .tile }),
                (.pixel, { (editor.pixels.paintsOnModel, editor.pixels.tool) = (true, .pencil) }), (.level, { editor.levels.show(map: false) }), (.rig, {}),
                (.animate, { editor.animation.selection = .bone(bone.id) }), (.animate, { editor.animation.isExpanded = true }), (.export, {})
            ] {
                editor.mode = mode
                prepare()
                let (joystick, others) = try await places(), frame = try #require(joystick.first, "\(mode)")
                #expect(joystick.count == 1 && CGRect(origin: .zero, size: size).contains(frame), "\(mode)")
                #expect(others.contains { $0.width == Metrics.paletteWidth } || mode == .export, "\(mode)")
                for other in others { #expect(!other.insetBy(dx: -7, dy: -7).intersects(frame), "\(mode): \(other) and \(frame)") }
            }
        }
    }

    /// Whoever holds it with one hand can do anything with the other one.
    @Test func itStaysWhereItIsInModel() async throws {
        try await show(CGSize(width: 1210, height: 834)) { editor, places in
            let usual = try await places()
            let tools = try #require(usual.others.first { $0.width == Metrics.paletteWidth })
            for change in [{ editor.modeling.select(objects: [editor.project.activeObjectID]) }, { editor.modeling.elementKind = .point; editor.modeling.selectAll() }, { editor.modeling.tool = .tile }, { editor.modeling.tool = .block }] {
                change()
                let now = try await places()
                #expect(now.joystick == usual.joystick && now.others.contains(tools))
            }
            // Without it, the tools are back in the middle.
            CanvasSettings.shared.showsJoystick = false
            let without = try await places()
            #expect(without.joystick.isEmpty && without.others.contains { $0.size == tools.size && $0.minY > tools.minY })
        }
    }

    // MARK: Speed

    @Test func theSpeedIsASetting() {
        let settings = CanvasSettings.shared, old = settings.joystickSpeed
        defer { settings.joystickSpeed = old }
        settings.joystickSpeed = 1
        #expect(SpeedScale.place(of: settings.joystickSpeed) == 0)
        let pull = SIMD2<Float>(1, -0.5), normal = Joystick.way(pull, in: 0.1, speed: 1)
        #expect(Joystick.way(pull, in: 0.1, speed: SpeedScale.speed(at: 1)) == normal * 4 && Joystick.way(pull, in: 0.1, speed: SpeedScale.speed(at: -1)) == normal / 4)
        // It is still there the next time.
        settings.joystickSpeed = 2
        #expect(CanvasSettings().joystickSpeed == 2)
    }

    /// On a small iPad the view options scroll instead of losing their last buttons.
    @Test func theViewOptionsFitEveryWindow() {
        let settings = CanvasSettings.shared, old = settings.showsJoystick
        defer { settings.showsJoystick = old }
        let editor = Editor(document: ProjectDocument(project: Humanoid.project()))
        func height(_ room: CGFloat) -> CGFloat { UIHostingController(rootView: ViewOptions(editor: editor, offersHistory: true, hideTools: {})).sizeThatFits(in: CGSize(width: 340, height: room)).height }
        settings.showsJoystick = false
        let without = height(2000)
        settings.showsJoystick = true
        #expect(height(2000) > without + 40 && height(2000) < 800 && height(500) == 500)
    }
}
