import SwiftUI
import simd
import Testing
@testable import Tile3D

struct PanelTests {
    private let area = CGRect(x: 0, y: 0, width: 1100, height: 600)
    private let small = PanelLayout.Height(least: 170, ideal: 260), tall = PanelLayout.Height(least: 230, ideal: 460)

    private func frames(_ heights: [PanelLayout.Height], below panel: CGRect? = nil) -> [CGRect] {
        PanelLayout.frames(for: heights, width: 272, in: area, below: panel)
    }

    @Test func aPanelTakesTheCornerWhenItIsFree() {
        #expect(frames([small]) == [CGRect(x: 828, y: 0, width: 272, height: 260)])
    }

    /// Export mode with nothing else open, with the scene beside or below the panel, and in portrait.
    @Test func picturesUseTheRoomBetweenThePanels() {
        let space = CGRect(x: 28, y: 100, width: 1154, height: 700), corner = CGRect(x: 1114, y: 738, width: 96, height: 96)
        let panel = CGRect(x: 886, y: 94, width: 312, height: 560)
        func place(_ aspect: CGFloat, _ others: [CGRect]) -> CGRect { PicturePlace.largest(aspect: aspect, in: space, around: others, gap: 20) }
        #expect(place(1, [panel, corner]) == CGRect(x: 97, y: 100, width: 700, height: 700))
        // The scene stands beside the panel, so a wide picture goes below it, where it is larger.
        let scene = CGRect(x: 602, y: 94, width: 272, height: 236)
        let square = place(1, [panel, corner, scene]), wide = place(16 / 9, [panel, corner, scene])
        #expect(square.maxX <= scene.minX - 20 && square.width == 554)
        #expect(wide.minY >= scene.maxY + 20 && wide.width > 554 && wide.maxX <= panel.minX - 20)
        for picture in [square, wide] {
            #expect(space.contains(picture))
            for panel in [panel, corner, scene] { #expect(!picture.intersects(panel)) }
        }
        #expect(PicturePlace.largest(aspect: 1, in: CGRect(x: 0, y: 0, width: 30, height: 30), around: [], gap: 20) == .zero)
    }

    @Test func panelsStandBelowEachOtherWhileThereIsRoom() {
        let result = frames([small], below: CGRect(x: 828, y: 0, width: 272, height: 300))
        #expect(result == [CGRect(x: 828, y: 312, width: 272, height: 260)])
        // The upper one gives way a little to fit into one column.
        let both = frames([tall, small])
        #expect(both[0] == CGRect(x: 828, y: 0, width: 272, height: 328))
        #expect(both[1] == CGRect(x: 828, y: 340, width: 272, height: 260))
    }

    /// Things in the library must not move away while the list of the scene below it grows.
    @Test func aGrowingPanelLeavesTheOneAboveInPlace() {
        for ideal in stride(from: CGFloat(170), through: 420, by: 50) {
            let both = frames([tall, PanelLayout.Height(least: 170, ideal: ideal)])
            #expect(both[0].minY == 0 && both[0].height >= 230 && both[1].height == min(ideal, 600 - 12 - 230))
        }
    }

    @Test func aPanelUsesTheRoomBelowTheMode() {
        let result = frames([tall, small], below: CGRect(x: 828, y: 0, width: 272, height: 400))
        #expect(result == [CGRect(x: 544, y: 0, width: 272, height: 460), CGRect(x: 828, y: 412, width: 272, height: 188)])
    }

    /// Panels in one column leave the model where it is. A second column would cover it.
    @Test func theModelMovesAsideForASecondColumn() {
        let size = CGSize(width: 1180, height: 820)
        let first = CGRect(x: 890, y: 94, width: 272, height: 360), below = CGRect(x: 890, y: 466, width: 272, height: 220), second = CGRect(x: 606, y: 94, width: 272, height: 460)
        #expect(PanelLayout.aside(for: [first, below], in: size) == 0)
        let aside = PanelLayout.aside(for: [first, below, second], in: size), middle = (1 + CGFloat(aside)) / 2 * size.width
        #expect(abs(middle - (90 + second.minX) / 2) < 0.5)
        #expect(PanelLayout.aside(for: [], in: size) == 0 && PanelLayout.aside(for: [second], in: .zero) == 0)
        // Even a small one hides a part of the model, unless it stays near the edge.
        let small = CGRect(x: 606, y: 94, width: 272, height: 230), low = CGRect(x: 606, y: 640, width: 272, height: 120)
        #expect(PanelLayout.aside(for: [first, small], in: size) == aside && PanelLayout.aside(for: [first, low], in: size) == 0)
        // The whole model fits into the narrow part that is left.
        var camera = OrbitCamera()
        camera.frame((SIMD3(-3, 0, -3), SIMD3(3, 4, 3)))
        (camera.offset.x, camera.coveredWidth) = (aside, abs(aside))
        for x in [Float(-3), 3] { for y in [Float(0), 4] { for z in [Float(-3), 3] {
            let place = camera.project(SIMD3(x, y, z), in: size)!
            #expect(place.x > 60 && place.x < second.minX + 20, "\(place)")
        } } }
    }

    /// A note such as "Saved" must not cover the title of a panel, whether the model moves aside or not.
    @Test func notesStayAwayFromPanels() {
        let size = CGSize(width: 1180, height: 820), half: CGFloat = 90
        func shift(_ panels: [CGRect]) -> CGFloat { PanelLayout.noteShift(for: panels, aside: PanelLayout.aside(for: panels, in: size), in: size) }
        let tiles = CGRect(x: 890, y: 94, width: 272, height: 360), short = CGRect(x: 606, y: 94, width: 272, height: 230), tall = CGRect(x: 606, y: 94, width: 272, height: 460)
        #expect(shift([tiles]) == 0 && shift([]) == 0)
        for panel in [short, tall] {
            let middle = size.width / 2 + shift([tiles, panel])
            #expect(middle + half < panel.minX && middle - half > 160)
            // The same goes for one that the model does not move for.
            #expect(size.width / 2 + PanelLayout.noteShift(for: [tiles, panel], aside: 0, in: size) + half < panel.minX)
        }
        // Far below the note, a panel does not matter.
        #expect(shift([CGRect(x: 606, y: 600, width: 272, height: 200)]) == 0)
    }

    /// In a small window the panels move down instead, and stay there for as long as something is above them.
    @Test func smallWindowsHaveNoRoomBesidePanels() {
        for (width, columns, hasRoom) in [(375, 1, false), (500, 1, false), (600, 1, true), (600, 2, false), (820, 2, true)] {
            for moved in [CGFloat(0), 52, 110] {
                // The second panel is below one that is folded.
                for y in [CGFloat(152), 216] {
                    let panels = (1...columns).map { CGRect(x: CGFloat(width - 288 * $0 + 4 * ($0 - 1)), y: y + moved, width: 272, height: 300) }
                    #expect(PanelLayout.hasRoom(beside: panels, moved: moved) == hasRoom, "\(width), \(columns), \(moved), \(y)")
                }
            }
        }
        #expect(PanelLayout.hasRoom(beside: [], moved: 0) && PanelLayout.hasRoom(beside: [CGRect(x: 0, y: 500, width: 375, height: 200)], moved: 110))
        // Beside a folded panel there is room, but not above the one that follows.
        let folded = CGRect(x: 528, y: 152, width: 52, height: 52), below = CGRect(x: 312, y: 216, width: 272, height: 300)
        #expect(PanelLayout.noteShift(for: [folded, below], aside: 0, in: CGSize(width: 600, height: 812)) == -108)
    }

    /// Several lines need more room. The note gets narrower before it touches anything, also beside two columns of panels in portrait.
    @Test(arguments: [(CGFloat(1376), CGFloat(1092)), (1180, 890), (1180, 606), (834, 550), (834, 262), (820, 248), (744, 460), (700, 416)]) func longNotesStayAwayFromPanels(width: CGFloat, edge: CGFloat) {
        let note = PanelLayout.longNote(for: [CGRect(x: edge, y: 94, width: 272, height: 360)], in: CGSize(width: width, height: 820)), middle = width / 2 + note.shift
        #expect(note.width >= min(edge - 24, 240) && note.width <= 480)
        #expect(middle + note.width / 2 < edge && middle - note.width / 2 > 0)
    }

    /// There is no room beside a panel in a narrow window. What people should read stays in the middle then, and does not leave the window.
    @Test func longNotesStayInNarrowWindows() {
        let note = PanelLayout.longNote(for: [CGRect(x: 91, y: 152, width: 272, height: 300)], in: CGSize(width: 375, height: 800))
        #expect(note.shift == 0 && note.width == 351)
    }

    @Test func onlyAKeyboardAtTheBottomCounts() {
        let window = CGRect(x: 0, y: 0, width: 1180, height: 820)
        #expect(KeyboardGuardView.edge(of: CGRect(x: 0, y: 420, width: 1180, height: 400), in: window) == 420)
        #expect(KeyboardGuardView.edge(of: CGRect(x: -20, y: 420, width: 1366, height: 400), in: window) == 420)
        #expect(KeyboardGuardView.edge(of: CGRect(x: 0, y: 820, width: 1180, height: 400), in: window) == nil)
        #expect(KeyboardGuardView.edge(of: CGRect(x: 700, y: 300, width: 320, height: 260), in: window) == nil)
    }

    @Test func theKeyboardOnlyLiftsWhatItCovers() {
        let frame = CGRect(x: 800, y: 400, width: 272, height: 200)
        #expect(PanelLayout.lifted(frame, above: nil) == frame)
        #expect(PanelLayout.lifted(frame, above: 620) == frame)
        #expect(PanelLayout.lifted(frame, above: 340) == CGRect(x: 800, y: 140, width: 272, height: 200))
        #expect(PanelLayout.lifted(frame, above: 150) == CGRect(x: 800, y: 0, width: 272, height: 150))
    }

    /// An iPad with 11 inches. A tap on a face brings its tiles along, and the first stroke with a new color a row of colors. The model and the
    /// pixels would jump if the list below moved to a column of its own each time.
    @Test(arguments: [(CGFloat(539), CGFloat(363)), (478, 324)]) func aShortListStaysInItsColumn(bottom: CGFloat, mode: CGFloat) {
        let area = CGRect(x: 0, y: 0, width: 1186, height: bottom), panel = CGRect(x: 914, y: 0, width: 272, height: mode)
        let result = PanelLayout.frames(for: [PanelLayout.Height(least: SidePanels.leastLayers, ideal: 330)], width: 272, in: area, below: panel)
        #expect(result == [CGRect(x: 914, y: mode + 12, width: 272, height: bottom - mode - 12)])
    }

    /// With the library or the history open as well, those fold up below the tiles, and nothing moves to the side.
    @Test func tilesNeverOpenAnotherColumn() {
        let scene = PanelLayout.Height(least: SidePanels.leastLayers, ideal: 330), library = PanelLayout.Height(least: 230, ideal: 300), history = PanelLayout.Height(least: 210, ideal: 420)
        // The largest and the smallest iPad, and one with 11 inches.
        for (bottom, height) in [(CGFloat(543), CGFloat(704)), (741, 902), (453, 614)] {
            for (others, ranks) in [([scene], [0]), ([library, scene], [1, 0]), ([scene, history], [0, 2]), ([library, scene], [0, 1]), ([library, scene, history], [1, 0, 2])] {
                for (rows, hasRecent) in [(2, false), (9, false), (9, true), (40, false)] {
                    let sheet = SheetFit(columns: 9, rows: rows, tileSize: 16, width: 272, maxHeight: ModelingView.sheetHeight(in: height, hasScene: true, others: others.count - 1, hasRecent: hasRecent))
                    let area = CGRect(x: 0, y: 0, width: 1186, height: bottom), tiles = CGRect(x: 914, y: 0, width: 272, height: sheet.height + 98 + (hasRecent ? 41 : 0))
                    let alone = PanelLayout.frames(for: others, width: 272, in: area, below: nil, ranks: ranks, isSteady: true), result = PanelLayout.frames(for: others, width: 272, in: area, below: tiles, ranks: ranks, isSteady: true)
                    let columns = Set(alone.map(\.minX))
                    #expect(Set(result.map(\.minX)).isSubset(of: columns.union([914])) && result.allSatisfy { area.contains($0) && !$0.intersects(tiles) }, "\(bottom), \(others.count), \(rows), \(hasRecent): \(result)")
                    // One of them is open as long as the window is not tiny, and with a small sheet it is the one that was opened last.
                    if bottom > 500 || !hasRecent { #expect(result.contains { $0.height > PanelLayout.title }, "\(bottom), \(others.count), \(rows), \(hasRecent): \(result)") }
                    if rows == 2, bottom > 500 { #expect(result[ranks.firstIndex(of: 0)!].height > PanelLayout.title, "\(bottom), \(others.count): \(result)") }
                }
            }
        }
    }

    @Test func aFullColumnStartsANewOne() {
        let result = frames([small, tall], below: CGRect(x: 828, y: 0, width: 272, height: 480))
        #expect(result.map(\.minX) == [544, 544])
        #expect(result[0].minY == 0 && result[1].maxY == 600)
    }

    /// In portrait a second column would cover what people work on, so only what was opened last stays open.
    @Test func panelsFoldUpInPortrait() {
        let area = CGRect(x: 0, y: 0, width: 802, height: 800), sheet = CGRect(x: 530, y: 0, width: 272, height: 400)
        func heights(_ ranks: [Int], below panel: CGRect?) -> [CGFloat] {
            let frames = PanelLayout.frames(for: [tall, small, PanelLayout.Height(least: 210, ideal: 420)], width: 272, in: area, below: panel, ranks: ranks)
            #expect(frames.allSatisfy { $0.minX == 530 && area.contains($0) })
            for (upper, lower) in zip(frames, frames.dropFirst()) { #expect(lower.minY == upper.maxY + PanelLayout.gap) }
            return frames.map(\.height)
        }
        #expect(heights([0, 1, 2], below: nil) == [230, 170, 376] || heights([0, 1, 2], below: nil).allSatisfy { $0 >= 170 })
        #expect(heights([0, 1, 2], below: sheet) == [272, 46, 46] && heights([2, 1, 0], below: sheet) == [46, 46, 272] && heights([1, 0, 2], below: sheet) == [46, 260, 46])
        // There is enough room for two columns in landscape.
        let wide = PanelLayout.frames(for: [tall, small], width: 272, in: CGRect(x: 0, y: 0, width: 1164, height: 600), below: CGRect(x: 892, y: 0, width: 272, height: 400), ranks: [1, 0])
        #expect(wide.map(\.height) == [460, 188] && Set(wide.map(\.minX)).count == 2)
    }

    @Test(arguments: [320.0, 420, 520, 700, 900]) func panelsNeverOverlapOrLeaveTheArea(height: Double) {
        let area = CGRect(x: 0, y: 0, width: 1000, height: height)
        let mode = CGRect(x: 728, y: 0, width: 272, height: 240)
        let result = PanelLayout.frames(for: [tall, small], width: 272, in: area, below: mode)
        #expect(result.allSatisfy { area.contains($0) && !$0.intersects(mode) })
        #expect(!result[0].intersects(result[1]))
    }
}

/// The camera, which keeps the model out from under the panels.
@MainActor
struct CoveredModelTests {
    /// Somebody may switch to another mode right after opening a project, while the camera is still on its way.
    @Test func theModelMovesBackAtAnyTime() async throws {
        let editor = Editor(document: ProjectDocument(project: .starter()))
        let first = CGRect(x: 890, y: 94, width: 272, height: 360), second = CGRect(x: 606, y: 94, width: 272, height: 460)
        editor.canvasFrame = CGRect(x: 0, y: 0, width: 1180, height: 820)
        editor.panels = [first, second]
        // There is nothing to watch yet, so it starts where it belongs.
        #expect(editor.camera.offset.x < -0.2 && editor.camera == editor.settledCamera)
        editor.withCameraAnimation { $0.coveredHeight = 0.2 }
        editor.panels = [first]
        #expect(editor.settledCamera.offset.x == 0 && editor.settledCamera.coveredWidth == 0)
        try await Task.sleep(for: .milliseconds(500))
        #expect(editor.camera.offset.x == 0 && editor.camera.coveredHeight == 0.2)
    }

    /// Level comes after Pixel, so Model and Pixel stay where they are when somebody turns it on.
    @Test func levelStandsBetweenPixelAndRig() {
        CanvasSettings.shared.showsLevels = true
        #expect(EditorMode.offered == [.model, .pixel, .level, .rig, .animate, .export])
    }

    /// People glance at the history while they work, so nothing moves when it needs a column of its own. Any other panel there still counts.
    @Test func theModelStaysWhereItIsForTheHistory() {
        let tiles = CGRect(x: 890, y: 94, width: 272, height: 360), history = CGRect(x: 606, y: 94, width: 272, height: 300), library = CGRect(x: 606, y: 406, width: 272, height: 300)
        CanvasSettings.shared.showsLevels = true
        for mode in [EditorMode.model, .animate, .rig, .level, .export] {
            let editor = Editor(document: ProjectDocument(project: Project.starter().withFirstCube()))
            (editor.export.kind, editor.mode) = (.model, mode)
            editor.canvasFrame = CGRect(x: 0, y: 0, width: 1180, height: 820)
            editor.rigging.canvasSize = mode == .rig ? editor.canvasFrame.size : .zero
            func aside() -> Float { mode == .level ? editor.levels.mapCamera.offset.x : editor.settledCamera.offset.x }
            if mode == .level { editor.levels.show(map: true) }
            (editor.historyPanel, editor.panels) = (history, [history, tiles])
            #expect(aside() == 0, "\(mode)")
            // A note keeps clear of it all the same.
            #expect(590 + editor.noteShift + 90 < history.minX, "\(mode)")
            (editor.historyPanel, editor.panels) = (history, [history, library, tiles])
            if mode != .level { #expect(aside() < -0.1, "\(mode)") }
            (editor.historyPanel, editor.panels) = (nil, [library, tiles])
            if mode != .level { #expect(aside() < -0.1, "\(mode)") }
        }
    }

    /// The camera circles the middle of the world again, from where it looks now and no closer.
    @Test func theFocusGoesBackToTheMiddle() async throws {
        CanvasSettings.shared.showsLevels = true
        let editor = Editor(document: ProjectDocument(project: Project.starter().withFirstCube()))
        for mode in [EditorMode.model, .level] {
            editor.mode = mode
            editor.camera.target = SIMD3(7, 3, -4)
            (editor.camera.yaw, editor.camera.pitch, editor.camera.distance) = (1.1, 0.3, 5)
            editor.levels.mapCamera.target = SIMD3(5, 0, 5)
            var goal = editor.settledCamera
            goal.target = .zero
            editor.resetFocus()
            #expect(editor.settledCamera == goal)
            try await Task.sleep(for: .milliseconds(450))
            #expect(editor.camera == goal && (editor.levels.mapCamera.target == .zero) == (mode == .level))
        }
    }

    /// The panel of Export is wide, and nothing stands across from it.
    @Test func theModelStaysBesideTheExportPanel() async throws {
        let editor = Editor(document: ProjectDocument(project: Project.starter().withFirstCube())), panel = CGRect(x: 486, y: 152, width: 332, height: 500)
        editor.canvasFrame = CGRect(x: 0, y: 0, width: 834, height: 1210)
        (editor.export.kind, editor.mode) = (.model, .export)
        editor.panels = [panel]
        #expect(abs((1 + CGFloat(editor.settledCamera.offset.x)) / 2 * 834 - panel.minX / 2) < 0.5)
        // A picture has a frame for that, and afterward everything is back in its place.
        let before = editor.settledCamera
        editor.export.kind = .picture
        editor.export.place(CGRect(x: 28, y: 700, width: 400, height: 400), in: editor.canvasFrame.size)
        #expect(editor.settledCamera.offset != before.offset)
        editor.export.kind = .model
        #expect(editor.settledCamera == before)
        editor.panels = []
        editor.mode = .model
        #expect(editor.settledCamera.offset.x == 0)
    }

    /// The map of a level keeps clear of panels like a model does, also while it moves somewhere else.
    @Test func mapsStayBesideThePanels() async throws {
        CanvasSettings.shared.showsLevels = true
        let editor = Editor(document: ProjectDocument(project: .starter())), levels: LevelController = editor.levels, panel = CGRect(x: 546, y: 152, width: 272, height: 400)
        editor.canvasFrame = CGRect(x: 0, y: 0, width: 834, height: 1210)
        editor.mode = .level
        editor.panels = [panel]
        try await Task.sleep(for: .milliseconds(500))
        func middle() -> CGFloat { (1 + CGFloat(levels.mapCamera.offset.x)) / 2 * 834 }
        #expect(abs(middle() - (90 + panel.minX) / 2) < 0.5 && editor.settledCamera.offset.x == 0)
        // Whatever is in the middle of the map is seen there, and a finger finds it.
        let place = try #require(levels.mapCamera.project(levels.mapCamera.target, in: editor.canvasFrame.size))
        #expect(abs(place.x - middle()) < 0.5)
        let ray = levels.mapCamera.ray(through: place, in: editor.canvasFrame.size), distance = try #require(ray.distance(toPlaneAt: levels.mapCamera.target, normal: .up))
        #expect(simd_distance(ray.point(at: distance), levels.mapCamera.target) < 0.01)
        levels.centerMap(on: SIMD3(5, 0, 5))
        editor.panels = []
        try await Task.sleep(for: .milliseconds(500))
        #expect(levels.mapCamera.target == SIMD3(5, 0, 5) && levels.mapCamera.offset.x == 0)
        levels.frameMap()
        editor.panels = [panel]
        levels.stopFlight()
        #expect(abs(middle() - (90 + panel.minX) / 2) < 0.5)
        // In the corner nothing covers it, and the model in front moves aside instead.
        levels.show(map: false)
        try await Task.sleep(for: .milliseconds(500))
        #expect(levels.mapCamera.offset.x == 0 && editor.camera.offset.x < -0.2)
    }
}

/// The panels on screen, next to a stand in for the panel of the mode.
@MainActor
@Suite(.serialized)
struct SidePanelTests {
    private let editor = Editor(document: ProjectDocument(project: .starter()))
    private let window: UIWindow
    private let host: UIHostingController<SidePanels>
    /// So tall that nothing fits below it.
    private static let tiles = CGRect(x: 908, y: 0, width: 272, height: 560)

    init() throws {
        window = UIWindow(windowScene: try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first))
        window.frame = CGRect(x: 0, y: 0, width: 1180, height: 700)
        host = UIHostingController(rootView: SidePanels(editor: editor, modePanel: Self.tiles))
        host.safeAreaRegions = []
        window.rootViewController = host
        window.isHidden = false
    }

    /// Runs while only the scene panel is open, and leaves the settings as they were.
    private func withScenePanel(_ body: () async throws -> Void) async throws {
        let settings = CanvasSettings.shared, old = (settings.showsLayers, settings.showsLibrary, settings.showsHistory)
        defer {
            (settings.showsLayers, settings.showsLibrary, settings.showsHistory) = old
            window.isHidden = true
        }
        (settings.showsLayers, settings.showsLibrary, settings.showsHistory) = (true, false, false)
        try await body()
    }

    /// The right edge of the scene panel after a while.
    private func edge(after wait: Duration) async throws -> CGFloat {
        try await Task.sleep(for: wait)
        return try #require(editor.panels.first).maxX
    }

    /// The tiles come and go with every selection in Model, so the scene stays in its column and folds up.
    @Test func theSceneStaysInItsColumnInModel() async throws {
        try await withScenePanel {
            for panel in [Self.tiles, nil, Self.tiles] {
                host.rootView = SidePanels(editor: editor, modePanel: panel)
                let place = try await edge(after: .milliseconds(200))
                #expect(place == 1180 && (editor.panels[0].height == PanelLayout.title) == (panel != nil))
            }
        }
    }

    /// Some tools have a panel and others have none.
    @Test func panelsGoToTheEdgeAsSoonAsItIsFree() async throws {
        editor.mode = .rig
        try await withScenePanel {
            let first = try await edge(after: .milliseconds(200))
            host.rootView = SidePanels(editor: editor, modePanel: nil)
            let free = try await edge(after: .milliseconds(150))
            host.rootView = SidePanels(editor: editor, modePanel: Self.tiles)
            let last = try await edge(after: .milliseconds(150))
            #expect([first, free, last] == [Self.tiles.minX - PanelLayout.gap, 1180, Self.tiles.minX - PanelLayout.gap])
        }
    }

    /// A tap on something in a panel can change the tool. The next tap must not miss because of that.
    @Test func panelsWaitForTheFingerInThem() async throws {
        let anchor = PanelAnchor()
        anchor.modePanelMoves(to: Self.tiles)
        anchor.noteTouch(true)
        anchor.modePanelMoves(to: nil)
        #expect(anchor.held == Self.tiles)
        anchor.noteTouch(false)
        try await Task.sleep(for: .milliseconds(300))
        #expect(anchor.held == Self.tiles)
        try await Task.sleep(for: .milliseconds(900))
        #expect(anchor.held == nil)
        // A finger alone moves nothing.
        anchor.noteTouch(true)
        #expect(anchor.held == nil)
        anchor.settle()
        // Another mode, or another panel, puts everything in order right away.
        anchor.modePanelMoves(to: Self.tiles)
        anchor.noteTouch(true)
        anchor.modePanelMoves(to: nil)
        #expect(anchor.held == Self.tiles)
        anchor.settle()
        #expect(anchor.held == nil)
        // Without a finger nothing is held in the first place.
        anchor.modePanelMoves(to: Self.tiles)
        anchor.modePanelMoves(to: nil)
        #expect(anchor.held == nil)
    }

    /// On the way to Level the sheet of tiles is smaller for a moment, and the panels below it move up and down again. The last place counts.
    @Test func theEditorKnowsWherePanelsEndUp() async throws {
        let editor = Editor(document: ProjectDocument(project: Project.starter().withFirstCube()))
        window.rootViewController = UIHostingController(rootView: NavigationStack { EditorView(editor: editor, share: URL.temporaryDirectory) {} })
        window.frame = CGRect(x: 0, y: 0, width: 834, height: 1210)
        try await withScenePanel {
            CanvasSettings.shared.showsHistory = true
            // Only a selected tile brings its sheet along.
            editor.modeling.elementKind = .face
            editor.modeling.select(faces: [0])
            // The first look at a whole editor takes a while when other tests keep the machine busy.
            var sheet = CGRect.zero, still = 0
            while still < 8 {
                try await Task.sleep(for: .milliseconds(50))
                if let last = editor.panels.last, last == sheet, editor.panels.count == 3 { still += 1 } else { (sheet, still) = (editor.panels.last ?? .zero, 0) }
            }
            for _ in 0..<3 {
                #expect(Set(editor.panels.map(\.minX)) == [sheet.minX] && editor.panels.allSatisfy { $0.height > PanelLayout.title })
                withAnimation(.snappy(duration: 0.22)) { editor.mode = .level }
                try await Task.sleep(for: .milliseconds(500))
                // The model in the corner takes a lot of room, so the history folds up. The scene comes first until somebody opens something else.
                #expect(editor.panels.last == sheet && Set(editor.panels.map(\.minX)) == [sheet.minX], "\(editor.panels)")
                #expect(editor.panels.first?.minY == sheet.maxY + PanelLayout.gap && editor.panels[0].height > PanelLayout.title && editor.panels[1].height == PanelLayout.title, "\(editor.panels)")
                withAnimation(.snappy(duration: 0.22)) { editor.mode = .model }
                try await Task.sleep(for: .milliseconds(500))
            }
            // Whoever switches a panel on wants to see it.
            editor.mode = .level
            for isOn in [false, true] {
                CanvasSettings.shared.showsHistory = isOn
                try await Task.sleep(for: .milliseconds(500))
                #expect((editor.panels[0].height > PanelLayout.title) != isOn, "\(isOn) \(editor.panels)")
            }
            #expect(editor.panels.count == 3 && editor.panels[1].height > PanelLayout.title)
        }
    }

    /// The panel of one mode is still there for a moment when the next mode begins.
    @Test func theModelStaysInTheMiddleWhileModesChange() async throws {
        let editor = Editor(document: ProjectDocument(project: try #require(StarterScene.hero.open())))
        // Only tools that use tiles have a panel for them.
        editor.modeling.tool = .tile
        window.rootViewController = UIHostingController(rootView: NavigationStack { EditorView(editor: editor, share: URL.temporaryDirectory) {} })
        window.frame = CGRect(x: 0, y: 0, width: 1210, height: 834)
        try await withScenePanel {
            try await Task.sleep(for: .milliseconds(400))
            for mode in [EditorMode.animate, .model, .animate] {
                editor.mode = mode
                try await Task.sleep(for: .milliseconds(500))
                #expect(editor.panels.allSatisfy { $0.maxX > 1180 }, "\(mode)")
                #expect(editor.settledCamera.offset.x == 0, "\(mode)")
            }
            // Somebody turns the iPad while the panel of the tiles is still on its way out.
            for wait in [0, 30, 120, 250] {
                editor.mode = .model
                window.frame.size = CGSize(width: 1210, height: 834)
                try await Task.sleep(for: .milliseconds(450))
                #expect(editor.panels.count == 2)
                editor.mode = .animate
                try await Task.sleep(for: .milliseconds(wait))
                window.frame.size = CGSize(width: 834, height: 1210)
                try await Task.sleep(for: .milliseconds(450))
                #expect(editor.panels.count == 1 && editor.panels[0].minY < 200, "\(wait) \(editor.panels)")
            }
        }
    }
}
