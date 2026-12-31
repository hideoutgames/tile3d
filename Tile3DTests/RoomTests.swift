import SwiftUI
import Testing
@testable import Tile3D

/// The bar at the bottom gets its longest when everything is selected, and it still has to fit into one row on every iPad.
@MainActor struct BarWidthTests {
    /// The narrowest window without its margins.
    private static let narrow = 375 - 2 * Metrics.margin
    /// From an iPad mini that is held upright to a large iPad on its side.
    private static let rooms = [744, 810, 820, 834, 870, 910, 1000, 1024, 1032, 1080, 1194, 1376].map { CGFloat($0) - 2 * Metrics.margin }

    private func size(_ editor: Editor, in width: CGFloat, grid: CGFloat = 88) -> CGSize {
        // The handles stand beside the bar, above it, or in it. The bar gets a second row when it would reach into them.
        let handles = HandleBar.place(in: CGSize(width: width, height: 1000), tools: 425, barHeight: 50)
        return UIHostingController(rootView: ModelBar(editor: editor, modeling: editor.modeling, handles: handles, width: width, grid: grid))
            .sizeThatFits(in: CGSize(width: width, height: 1000))
    }

    /// The rooms where the bar needs a second row.
    private func tooSmall(_ editor: Editor, grid: CGFloat = 88) -> [CGFloat] { Self.rooms.filter { size(editor, in: $0, grid: grid).height != 50 } }

    private func fits(_ editor: Editor) -> Bool {
        let narrow = size(editor, in: Self.narrow), high = tooSmall(editor)
        if !high.isEmpty { print("ROOM", editor.modeling.elementKind, high) }
        return high.isEmpty && narrow.width <= Self.narrow && narrow.height <= 174
    }

    @Test func selectionsFit() {
        let editor = Editor(document: ProjectDocument(project: Humanoid.project(isRigged: false))), modeling = editor.modeling!
        modeling.tool = .select
        for isCollision in [false, true] {
            if isCollision { editor.inOneStep { editor.addCollision(to: editor.project.activeObjectID) } }
            for kind in ElementKind.allCases {
                modeling.elementKind = kind
                modeling.selectAll()
                #expect(!modeling.selection.isEmpty && fits(editor), "\(kind), collision: \(isCollision)")
            }
        }
    }

    /// The longest name of a grid takes the room from buttons on the right.
    @Test func longGridsFit() {
        let editor = Editor(document: ProjectDocument(project: Humanoid.project(isRigged: false))), modeling = editor.modeling!, settings = CanvasSettings.shared
        let old = (settings.snapsToTile, settings.snapPixels)
        defer { (settings.snapsToTile, settings.snapPixels) = old }
        (settings.snapsToTile, settings.snapPixels) = (true, 1)
        editor.setGridSize(1.0 / 64)
        modeling.tool = .select
        let grid = UIHostingController(rootView: SnapButton(editor: editor)).sizeThatFits(in: CGSize(width: 500, height: 100)).width
        #expect(grid > 124)
        for kind in ElementKind.allCases {
            modeling.elementKind = kind
            modeling.selectAll()
            // Only the oldest iPads that are held upright get a second row for such a small one.
            #expect(tooSmall(editor, grid: grid).allSatisfy { $0 == 778 }, "\(kind)")
        }
    }

    /// The more room there is, the more has a place of its own, and the handles never give way for that.
    @Test func theRightSideGoesIntoTheMenu() {
        func room(_ window: CGFloat) -> BarRoom { BarRoom(width: window - 2 * Metrics.margin, leading: HandleBar.room, grid: 88) }
        // Upright, with 11 and with 13 inches, and then on its side.
        #expect(room(834).parts == [.texture] && room(1032).parts == [.texture, .clipboard, .selecting])
        for window in [1133, 1180, 1194, 1210, 1376] { #expect(room(CGFloat(window)).parts == Set(BarRoom.Part.allCases)) }
        // Two buttons before the menu on its side with 11 inches, and all four with 13.
        #expect([1180, 1194, 1210].allSatisfy { 84..<126 ~= room($0).tools } && room(1376).tools >= 168)
        #expect(BarRoom.least + HandleBar.room <= 810 - 2 * Metrics.margin)
    }

    /// The sign for linked copies comes on top of everything else.
    @Test func linkedCopiesFit() {
        let editor = Editor(document: ProjectDocument(project: Humanoid.project(isRigged: false))), modeling = editor.modeling!
        modeling.select(objects: editor.inOneStep { editor.duplicateObjects([editor.project.activeObjectID]) })
        #expect(modeling.selection.objects.count == 1 && fits(editor))
        modeling.select(layers: [editor.project.layers[0].id])
        #expect(modeling.selection.layers.count == 1 && fits(editor))
        // While the origin moves, its button is there as well.
        modeling.movesOrigin = true
        #expect(fits(editor))
    }

    @Test func toolsFit() {
        let editor = Editor(document: ProjectDocument(project: Humanoid.project(isRigged: false))), modeling = editor.modeling!
        for tool in ModelTool.groups(shape: modeling.shape).flatMap(\.self) + ModelTool.shapes {
            modeling.tool = tool
            #expect(fits(editor), "\(tool)")
        }
    }
}

/// Panels keep clear of the top bar and of the compass, however much is in them.
@MainActor struct PanelRoomTests {
    private func height(_ content: CGFloat, room: CGFloat) -> CGFloat {
        let view = VStack(spacing: 0) {
            Color.red.frame(height: 40)
            FittingHeight { ScrollView { Color.blue.frame(height: content) } }
            Color.red.frame(height: 60)
        }
        return UIHostingController(rootView: view).sizeThatFits(in: CGSize(width: 300, height: room)).height
    }

    @Test func panelsNeverGetTallerThanTheirRoom() {
        #expect(height(200, room: 800) == 300 && height(700, room: 800) == 800 && height(2000, room: 400) == 400)
    }

    @Test func theCompassGoesBesideLongPanels() throws {
        let area = CGRect(x: 16, y: 94, width: 1178, height: 704), corner = CGRect(x: 1106, y: 710, width: 88, height: 88)
        #expect(CompassPlace.place(in: area, beside: nil) == corner)
        // Short panels leave the corner free, and those that touch it do not.
        #expect(CompassPlace.place(in: area, beside: CGRect(x: 882, y: 94, width: 312, height: 500)) == corner)
        for height in [610.0, 704] {
            let panel = CGRect(x: 882, y: 94, width: 312, height: height), place = try #require(CompassPlace.place(in: area, beside: panel))
            #expect(place.maxX == 874 && place.maxY == corner.maxY && !place.intersects(panel))
        }
    }

    /// Without room beside the panel it would cover the tools, and push everything past the edge of the window.
    @Test func theCompassLeavesTheSmallestWindows() {
        for width in stride(from: CGFloat(375), through: 700, by: 25) {
            let area = CGRect(x: 16, y: 94, width: width - 32, height: 600), panel = CGRect(x: width - 288, y: 94, width: 272, height: 590)
            let place = CompassPlace.place(in: area, beside: panel)
            #expect((place == nil) == (width < 466), "\(width)")
            #expect(place == nil || place!.minX >= 82, "\(width)")
            // It is there again as soon as the panel is short enough.
            #expect(CompassPlace.place(in: area, beside: CGRect(x: width - 288, y: 94, width: 272, height: 300)) != nil)
        }
    }

    /// A window can become so small that the list of the scene has no room beside another panel. It never pushes the rest away.
    @Test func panelsTellWhenTheyHaveNoRoom() {
        let heights = [PanelLayout.Height(least: 170, ideal: 420)], area = CGRect(x: 0, y: 0, width: 343, height: 600)
        let beside = PanelLayout.frames(for: heights, width: 272, in: area, below: CGRect(x: 31, y: 0, width: 312, height: 560))
        #expect(beside[0].minX < 0)
        let folded = PanelLayout.frames(for: heights, width: 272, in: area, below: CGRect(x: 291, y: 0, width: 52, height: 52))
        #expect(folded == [CGRect(x: 71, y: 64, width: 272, height: 420)])
    }

    /// Lists only scroll right at their edges while something is dragged, and faster the closer it is.
    @Test func listsScrollAtTheirEdges() {
        let speeds = [-5, 0, 20, 43, 45, 200, 355, 357, 400].map { EdgeScroller.speed(at: $0, height: 400) }
        #expect(speeds.prefix(4).allSatisfy { $0 < 0 } && speeds[4...6] == [0, 0, 0] && speeds[7] > 0 && speeds[8] > speeds[7])
        #expect(speeds[0] == speeds[1] && speeds[1] < speeds[2] && speeds[2] < speeds[3])
        // In a low list, there is still room in the middle where a row can be dropped in peace.
        #expect(EdgeScroller.speed(at: 60, height: 120) == 0 && EdgeScroller.speed(at: 31, height: 120) == 0 && EdgeScroller.speed(at: 10, height: 120) < 0)
    }

    /// A finger that rests for a moment before it scrolls does not pick up a row.
    @Test func rowsWaitBeforeTheyAreLifted() {
        let editor = Editor(document: ProjectDocument(project: Humanoid.project()))
        let lists = [
            OutlineList.Coordinator(editor: editor, list: OutlineState(editor.project)).makeView(),
            BoneTree.Coordinator(rigging: editor.rigging) { _ in }.makeView()
        ]
        for list in lists {
            #expect(list.dragInteractionEnabled && list.interactions.compactMap { $0 as? UIDragInteraction }.map(\.liftBehavior) == [.extended])
        }
    }

    /// Folders are there to take things in, so most of their row does that.
    @Test func foldersCatchWhatIsDroppedOnThem() {
        #expect([0.1, 0.5, 0.83, 0.95].map { OutlineZone(share: $0, isFolder: true) } == [.above, .inside, .inside, .below])
        #expect([0.1, 0.28, 0.5, 0.83].map { OutlineZone(share: $0, isFolder: false) } == [.above, .above, .inside, .below])
    }
}

/// In a small window the tools leave room for the second row that the bar gets with a selection.
struct ToolRoomTests {
    @Test func theBarNeverCoversATool() {
        let tools = CGSize(width: 54, height: 390)
        for height in stride(from: CGFloat(440), through: 1200, by: 20) {
            for bar in [CGFloat(50), 112] {
                let size = CGSize(width: 375, height: height), below = ModelingView.room(below: nil, in: size, barHeight: bar)
                let top = ToolColumnLayout(below: below).frames(of: tools, in: size).tools.minY, room = height - 112 - SteadyBar.spacing - tools.height
                #expect(top >= 0 && (room < 0 || top <= room), "\(height), \(bar)")
                // They stay in the middle where that is possible.
                #expect(top == (height - tools.height) / 2 || top == max(room, 0), "\(height), \(bar)")
            }
        }
        // Larger windows have a single row, and the handles stand in it or above it.
        let large = CGSize(width: 1178, height: 704)
        #expect(ModelingView.room(below: nil, in: large, barHeight: 50) == 62 && ModelingView.room(below: .init(), in: large, barHeight: 50) == 62)
        #expect(ModelingView.room(below: .init(lift: 62), in: large, barHeight: 50) == 124)
    }

    /// The system hides what does not fit at the top. That must not happen on any iPad, whatever a project has.
    @Test func everythingFitsAtTheTop() {
        for width in [744, 810, 820, 834, 1024, 1032, 1080, 1133, 1180, 1210, 1366, 1376] as [CGFloat] {
            // The button for Focus Mode is always there. The one that repeats an export gives way first, because it is in the menu beside the name too.
            #expect(TopBarRoom(width: width).fits(switches: 6, buttons: 1), "\(width)")
            #expect(TopBarRoom(width: width).fits(switches: 5, buttons: 2), "\(width)")
        }
        // With the modes in the same row there is less room than in a window that is a little narrower.
        #expect(TopBarRoom.isNarrow(1032) && !TopBarRoom.isNarrow(1080) && !TopBarRoom(width: 1080).fits(switches: 6, buttons: 2) && TopBarRoom(width: 1032).fits(switches: 6, buttons: 2))
        // The controls of a window need some of the room.
        let window = TopBarRoom(width: 679, controls: 66)
        #expect(window.fits(switches: 5) && !window.fits(switches: 6) && !window.fits(switches: 5, buttons: 1))
        #expect(!TopBarRoom(width: 631, controls: 66).fits(switches: 5) && TopBarRoom(width: 749, controls: 66).fits(switches: 5, buttons: 1))
    }
}
