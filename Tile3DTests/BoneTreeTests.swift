import CoreGraphics
import simd
import Testing
@testable import Tile3D

/// Bones that are added in the list, and that hang from others after they were dragged there.
@MainActor
struct BoneTreeTests {
    private let editor: Editor
    private var rig: RigController { editor.rigging }

    /// Hips with a spine and a head, an arm on each side, and a cape that hangs from nothing.
    init() {
        var project = Look.cube()
        var skeleton = Skeleton()
        let hips = skeleton.add(name: "Hips", parent: nil, head: SIMD3(0, 0, 0), tail: SIMD3(0, 1, 0))
        let spine = skeleton.add(name: "Spine", parent: hips, head: SIMD3(0, 1, 0), tail: SIMD3(0, 2, 0))
        skeleton.add(name: "Head", parent: spine, head: SIMD3(0, 2, 0), tail: SIMD3(0, 3, 0))
        skeleton.add(name: "Arm.L", parent: spine, head: SIMD3(0.5, 2, 0), tail: SIMD3(1.5, 2, 0))
        skeleton.add(name: "Arm.R", parent: spine, head: SIMD3(-0.5, 2, 0), tail: SIMD3(-1.5, 2, 0))
        skeleton.add(name: "Cape", parent: nil, head: SIMD3(0, 2, -0.5), tail: SIMD3(0, 1, -0.5))
        skeleton.center = 0
        project.skeleton = skeleton
        editor = Editor(document: ProjectDocument(project: project))
        editor.mode = .rig
        rig.editsBothSides = false
    }

    private func id(_ name: String) -> Int { rig.skeleton.bones.first { $0.name == name }!.id }
    /// The tree in words, with a dot for every level.
    private var tree: [String] { rig.skeleton.tree.map { String(repeating: ".", count: $0.depth) + $0.bone.name } }

    private func rows() -> [BoneTree.Row] {
        rig.skeleton.tree.enumerated().map { BoneTree.Row(id: $1.bone.id, name: $1.bone.name, depth: $1.depth, number: $0, isIdle: false) }
    }

    private func drop(_ name: String, at position: CGFloat) {
        switch BoneTree.drop(id(name), at: position, in: rows(), parent: { rig.skeleton.bone($0)?.parent }) {
        case .onto(let row): rig.hang(id(name), from: rows()[row].id)
        case .between(_, let parent, let sibling, _): rig.hang(id(name), from: parent, above: sibling)
        case nil: break
        }
    }

    @Test func bonesHangWhereTheyAreDropped() {
        #expect(tree == ["Hips", ".Spine", "..Head", "..Arm.L", "..Arm.R", "Cape"])
        // Onto a bone.
        drop("Cape", at: 1.5)
        #expect(tree == ["Hips", ".Spine", "..Head", "..Arm.L", "..Arm.R", "..Cape"])
        // Between two others, right below a parent, and above everything.
        drop("Cape", at: 3.1)
        #expect(tree == ["Hips", ".Spine", "..Head", "..Cape", "..Arm.L", "..Arm.R"])
        drop("Cape", at: 1.9)
        #expect(tree == ["Hips", ".Spine", "..Cape", "..Head", "..Arm.L", "..Arm.R"])
        drop("Cape", at: 0.1)
        #expect(tree == ["Cape", "Hips", ".Spine", "..Head", "..Arm.L", "..Arm.R"])
        // Below everything, a bone becomes another root and takes along what hangs from it.
        drop("Spine", at: 6.2)
        #expect(tree == ["Cape", "Hips", "Spine", ".Head", ".Arm.L", ".Arm.R"])
        for _ in 0..<5 { editor.undo() }
        #expect(tree == ["Hips", ".Spine", "..Head", "..Arm.L", "..Arm.R", "Cape"] && !editor.canUndo)
    }

    @Test func noBoneHangsFromItself() {
        let before = tree
        for place in [1.5, 2.5, 4.9] as [CGFloat] {
            #expect(BoneTree.drop(id("Spine"), at: place, in: rows(), parent: { rig.skeleton.bone($0)?.parent }) == nil)
        }
        // The place where it is already is no change, and no step to undo.
        drop("Head", at: 1.9)
        rig.hang(id("Hips"), from: id("Head"))
        rig.hang(id("Head"), from: id("Spine"), above: id("Arm.L"))
        #expect(tree == before && !editor.canUndo)
    }

    @Test func theOtherSideGoesAlongWithTheMirror() {
        rig.editsBothSides = true
        rig.hang(id("Arm.L"), from: id("Hips"))
        #expect(tree == ["Hips", ".Spine", "..Head", ".Arm.L", ".Arm.R", "Cape"])
        editor.undo()
        #expect(tree == ["Hips", ".Spine", "..Head", "..Arm.L", "..Arm.R", "Cape"])
        // Somebody who only wants to sort them does not move the other one.
        rig.hang(id("Arm.R"), from: id("Spine"), above: id("Head"))
        #expect(tree == ["Hips", ".Spine", "..Arm.R", "..Head", "..Arm.L", "Cape"])
        rig.editsBothSides = false
        rig.setParent(of: id("Arm.L"), to: nil)
        #expect(tree == ["Hips", ".Spine", "..Arm.R", "..Head", "Cape", "Arm.L"])
    }

    /// New roots begin in the middle of the view, whatever tool is in hand.
    @Test(arguments: [false, true]) func rootsAreAdded(isMirrored: Bool) throws {
        rig.editsBothSides = isMirrored
        rig.tool = .paint
        editor.camera.target = SIMD3(0.1, 1, 0)
        rig.addRoot()
        var root = try #require(rig.selectedBone)
        #expect(rig.tool == .select && root.parent == nil && root.length > 0 && rig.skeleton.bones.count == 7)
        #expect(simd_distance(root.head, SIMD3(isMirrored ? 0 : 0.1, 1, 0)) < 0.06)
        editor.undo()
        #expect(rig.skeleton.bones.count == 6)
        // Beside the body, the other side gets one as well.
        editor.camera.target = SIMD3(3, 1, 0)
        rig.addRoot()
        root = try #require(rig.selectedBone)
        #expect(rig.skeleton.bones.count == (isMirrored ? 8 : 7) && BoneSide(name: root.name) == (isMirrored ? .left : nil))
        rig.tool = .add
        rig.addChild(to: root.id)
        #expect(rig.selectedBone?.parent == root.id && rig.tool == .select)
    }

    /// Every engine wants a single root, however many there are here.
    @Test func filesHaveASingleRoot() throws {
        let scene = try ExportScene(editor.project, options: ExportOptions(), rotation: .quaternion)
        #expect(scene.joints.count { $0.parent == nil } == 1 && scene.joints.count == 7)
    }
}
