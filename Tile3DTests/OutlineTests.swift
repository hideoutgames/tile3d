import SwiftUI
import Testing
@testable import Tile3D

/// The lists beside the canvas, the way people use them.
@MainActor @Suite(.serialized, .timeLimit(.minutes(1)))
struct OutlineTests {
    private let editor = Editor(document: ProjectDocument(project: Project.starter().withFirstCube()))
    private let window: UIWindow

    init() throws {
        window = UIWindow(windowScene: try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first))
    }

    private func show(_ view: some View, height: CGFloat = 300) async throws {
        window.frame = CGRect(x: 0, y: 0, width: Metrics.panelWidth, height: height)
        let host = UIHostingController(rootView: view)
        host.safeAreaRegions = []
        window.rootViewController = host
        window.makeKeyAndVisible()
        try await Task.sleep(for: .milliseconds(300))
    }

    private func views<Kind: UIView>(_ kind: Kind.Type) -> [Kind] {
        func inside(_ view: UIView) -> [Kind] { (view as? Kind).map { [$0] } ?? [] + view.subviews.flatMap(inside) }
        return inside(window)
    }

    // MARK: Names

    private var names: [String] { editor.document.history.timeline.compactMap(\.name).map { String(localized: $0.title) } }

    /// Starts to name the object in hand in the list of the scene.
    private func type(_ name: String?) async throws {
        let list = OutlineState(editor.project), id = editor.project.activeObjectID
        list.renaming = id
        let editor = editor
        try await show(Probe(editor: editor, list: list, id: id))
        let field = try #require(views(UITextField.self).first)
        #expect(field.isFirstResponder && field.text == "Box")
        guard let name else { return }
        field.selectAll(nil)
        field.insertText(name)
        try await Task.sleep(for: .milliseconds(100))
    }

    private struct Probe: View {
        let editor: Editor
        let list: OutlineState
        let id: UUID

        var body: some View {
            if let object = editor.project.objects.first(where: { $0.id == id }) {
                OutlineName(editor: editor, list: list, id: id, name: object.name, isStrong: true, isVisible: true) { name in editor.updateObject(id, .rename) { $0.name = name } }
            }
        }
    }

    /// The name is the last thing that was done, so that is what goes back.
    @Test func undoTakesBackANameThatIsBeingTyped() async throws {
        defer { window.isHidden = true }
        editor.inOneStep { editor.updateObject(editor.project.activeObjectID, .show) { $0.origin.x = 1 } }
        let before = names
        try await type("Tower")
        editor.undo()
        #expect(editor.project.activeObject.name == "Box" && editor.project.activeObject.origin.x == 1 && editor.canRedo)
        try await Task.sleep(for: .milliseconds(300))
        // Nothing comes later when the field has gone.
        #expect(names == before + ["Rename"] && editor.document.history.position == before.count && views(UITextField.self).isEmpty)
        editor.redo()
        #expect(editor.project.activeObject.name == "Tower" && !editor.canRedo)
    }

    @Test func anUntouchedNameIsNoStep() async throws {
        defer { window.isHidden = true }
        editor.inOneStep { editor.updateObject(editor.project.activeObjectID, .show) { $0.origin.x = 1 } }
        let before = names
        try await type(nil)
        editor.undo()
        try await Task.sleep(for: .milliseconds(300))
        #expect(editor.project.activeObject.origin.x != 1 && names == before && editor.canRedo)
    }

    /// Whoever looks at an earlier step has typed the name before that.
    @Test func theHistoryWaitsForTheName() async throws {
        defer { window.isHidden = true }
        editor.inOneStep { editor.updateObject(editor.project.activeObjectID, .show) { $0.origin.x = 1 } }
        try await type("Tower")
        try await editor.look(at: editor.document.history.timeline[0])
        #expect(editor.history.look?.project.activeObject.name == "Box" && names.last == "Rename")
        editor.history.stopLooking()
        #expect(editor.project.activeObject.name == "Tower")
    }

    // MARK: Rows

    /// What is on screen right now, without anything being drawn again for it.
    private func picture() throws -> PixelImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: window.bounds.size, format: format).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: false) }
        return PixelImage(try #require(image.cgImage))
    }

    nonisolated enum RowChange: CaseIterable {
        /// The first linked copy, as the Object Brush makes it. The object in hand stays the same.
        case copy
        /// A folder that was empty gets an object.
        case folder
        /// The tiles of a layer are no longer in one piece.
        case parts
    }

    /// Signs and buttons that come into a row can be seen right away, the same as in a list that is new.
    @Test(arguments: RowChange.allCases) func rowsShowWhatComesIntoThem(_ change: RowChange) async throws {
        defer { window.isHidden = true }
        let id = editor.project.activeObjectID, folder = change == .folder ? editor.addFolder() : UUID()
        try await show(LayersView(editor: editor))
        let before = try picture()
        editor.change { project in
            guard let index = project.objectIndex(id) else { return }
            switch change {
            case .copy:
                project.prepareLink(of: id)
                var copy = project.objects[index].copied(named: "Copy")
                copy.origin.x += 4
                project.add(copy, after: id)
                project.activeObjectID = id
            case .folder: project.objects[index].folder = folder
            case .parts:
                var tiles = project.objects[index].layers[0].mesh
                tiles.updateVertices(tiles.vertices.indices) { _, vertex in vertex.position.x += 5 }
                project.objects[index].layers[0].mesh.append(tiles)
            }
        }
        try await Task.sleep(for: .milliseconds(900))
        let followed = try picture()
        try await show(LayersView(editor: editor))
        let fresh = try picture()
        #expect(difference(before, fresh) > 40, "Nothing has changed in the first place")
        #expect(difference(followed, fresh) < 8, "\(difference(followed, fresh)) pixels")
    }

    /// How many pixels look different.
    private func difference(_ one: PixelImage, _ two: PixelImage) -> Int {
        zip(one.pixels, two.pixels).count { max(abs(Int($0.r) - Int($1.r)), abs(Int($0.g) - Int($1.g)), abs(Int($0.b) - Int($1.b))) > 30 }
    }

    @Observable final class Bones { var rows: [BoneTree.Row] = [] }

    private struct BoneList: View {
        let rigging: RigController
        let bones: Bones
        var body: some View { BoneTree(rigging: rigging, rows: bones.rows, selected: nil, isAtEnd: .constant(true)) }
    }

    /// The same goes for the bones, which get a sign when nothing follows them any more.
    @Test func bonesShowThatTheyMoveNothing() async throws {
        defer { window.isHidden = true }
        let bones = Bones()
        bones.rows = ["Hips", "Chest", "Head"].enumerated().map { BoneTree.Row(id: $0.offset, name: $0.element, depth: $0.offset, number: $0.offset, isIdle: false) }
        try await show(BoneList(rigging: editor.rigging, bones: bones))
        let before = try picture()
        bones.rows[1].isIdle = true
        try await Task.sleep(for: .milliseconds(900))
        let followed = try picture()
        try await show(BoneList(rigging: editor.rigging, bones: bones))
        let fresh = try picture()
        #expect(difference(before, fresh) > 40, "Nothing has changed in the first place")
        #expect(difference(followed, fresh) < 8, "\(difference(followed, fresh)) pixels")
    }

    // MARK: Steps

    /// The present is always at the top of the list, with a picture of its own.
    @Test func thePresentIsInSight() async throws {
        defer { window.isHidden = true }
        for index in 0..<9 { editor.inOneStep { editor.updateObject(editor.project.activeObjectID, .move) { $0.origin.x = Float(index) } } }
        try await show(HistoryPanel(editor: editor), height: 260)
        for name in ["", "A", "B"] {
            if !name.isEmpty { editor.inOneStep { editor.updateObject(editor.project.activeObjectID, .rename) { $0.name = name } } }
            try await Task.sleep(for: .milliseconds(700))
            let list = try #require(views(UIScrollView.self).max { $0.contentSize.height < $1.contentSize.height }), present = try #require(editor.history.chapters.last?.last)
            #expect(list.contentOffset.y + list.adjustedContentInset.top < 1 && present.place == .present && editor.history.picture(of: present) != nil)
        }
    }
}
