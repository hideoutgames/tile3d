import CoreGraphics
import Foundation
import Testing
import simd
@testable import Tile3D

/// Handles for everything at once, or only for moving, rotating or scaling.
@MainActor struct HandleTests {
    private let size = CGSize(width: 1000, height: 800), camera = OrbitCamera(target: SIMD3(0, 1, 0))

    private func gizmo(_ mode: TransformGizmo.Mode, isWhole: Bool = false, pulls: [SIMD3<Float>] = []) -> TransformGizmo {
        TransformGizmo(
            center: SIMD3(0, 1, 0), extent: SIMD3(2, 2, 2), pulls: pulls, isWhole: isWhole,
            tips: isWhole ? [SIMD3(1, 2, -1), SIMD3(-1, 2, -1)] : [], mode: mode)
    }

    /// Everything that a finger can find anywhere around the middle.
    private func found(_ gizmo: TransformGizmo) -> Set<String> {
        var result: Set<String> = []
        for y in stride(from: 200, through: 600, by: 4) {
            for x in stride(from: 300, through: 700, by: 4) {
                if let handle = gizmo.handle(at: CGPoint(x: x, y: y), camera: camera, size: size) { result.insert("\(handle)") }
            }
        }
        return result
    }

    @Test(arguments: [false, true]) func everyModeHasItsOwnHandles(isWhole: Bool) {
        let moves: Set = ["move(0)", "move(1)", "move(2)", "slide"], turns: Set = ["turn(0)", "turn(1)", "turn(2)"], sizes: Set = ["stretch(0)", "stretch(1)", "stretch(2)", "scale"]
        #expect(found(gizmo(.move, isWhole: isWhole)) == moves)
        #expect(found(gizmo(.rotate, isWhole: isWhole)) == turns)
        #expect(found(gizmo(.scale, isWhole: isWhole)) == sizes)
        #expect(found(gizmo(.all, isWhole: isWhole)) == (isWhole ? moves.union(turns).union(sizes) : moves.union(turns).union(sizes.subtracting(["scale"]))))
        // Pulling something new out of a face belongs to all handles. With those for moving, the face itself can be moved that way.
        #expect(found(gizmo(.all, pulls: [.up])).contains("pull(0)") && !found(gizmo(.all, pulls: [.up])).contains("move(1)"))
        #expect(found(gizmo(.move, pulls: [.up])) == moves)
    }

    /// A knob for scaling follows the finger, and the other side stays where it is.
    @Test(arguments: [0, 1, 2]) func knobsFollowTheFinger(axis: Int) throws {
        var way = SIMD3<Float>.zero
        way[axis] = 1
        for (mode, side) in [(TransformGizmo.Mode.all, Float(-1)), (.scale, 1)] {
            let gizmo = gizmo(mode)
            func ray(_ distance: Float) throws -> Ray { camera.ray(through: try #require(camera.project(gizmo.center + way * side * distance, in: size)), in: size) }
            let (change, center) = gizmo.change(.stretch(axis), from: try ray(0.5), to: try ray(1.5), camera: camera, step: 0, turn: 0)
            #expect(abs(change.scale[axis] - 1.5) < 1e-3 && change.translation == .zero)
            #expect(simd_distance(center, gizmo.center - way * side) < 1e-5)
        }
        // Typing a number does the same.
        var typed = Transformation(.whole(ModelSelection()), .stretch(axis), gizmo(.scale), camera, pixelsPerUnit: 16, earlier: nil)
        typed.set(48, at: 0)
        #expect(abs(typed.change.scale[axis] - 1.5) < 1e-5 && simd_distance(typed.center, SIMD3(0, 1, 0) - way) < 1e-5)
    }

    /// The choice is a line in the corner where that fits beside the bar, a single button where it does not, and above the bar when that fills
    /// the whole width.
    @Test func theChoiceMakesUseOfTheRoom() {
        func place(_ width: CGFloat, _ height: CGFloat, _ bar: ClosedRange<CGFloat>, _ barHeight: CGFloat = 50) -> HandleBar.Place? {
            HandleBar.place(in: CGSize(width: width, height: height), tools: 425, bar: bar, barHeight: barHeight)
        }
        // The size of an iPad with 11 inches, without the margins, in both directions.
        #expect(place(1148, 740, 192...990) == .init() && place(1148, 740, 150...990) == .init(isFolded: true) && place(788, 1100, 0...788, 112) == .init(lift: 124))
        // Without room below the tools, it is in the bar.
        #expect(place(1148, 640, 20...990) == nil && place(1148, 540, 200...900) == nil && place(500, 1100, 0...500, 174) == nil)
    }

    @Test func aChoiceIsOfferedWhereThereIsOne() throws {
        let editor = Editor(document: ProjectDocument(project: try #require(Starter.empty.project))), modeling = editor.modeling!
        #expect(!modeling.canChooseHandles)
        modeling.handleMode = .scale
        modeling.elementKind = .point
        modeling.selection = ModelSelection(points: [0])
        // A single point can only be moved, whatever was chosen before.
        #expect(!modeling.canChooseHandles && modeling.handles(camera, size)?.mode == .all)
        modeling.selection = ModelSelection(points: [0, 1])
        #expect(modeling.canChooseHandles && modeling.handles(camera, size)?.mode == .scale)
        modeling.select(objects: [editor.project.objects[0].id])
        #expect(modeling.canChooseHandles && modeling.handles(camera, size)?.mode == .scale)
        // Where the origin goes is a matter of moving.
        modeling.movesOrigin = true
        #expect(!modeling.canChooseHandles && modeling.handles(camera, size)?.mode == .all)
        modeling.movesOrigin = false
        // It is the same when the project opens again.
        let next = Editor(document: editor.document), saved = try JSONDecoder().decode(ToolMemory.self, from: JSONEncoder().encode(editor.toolMemory))
        next.toolMemory = saved
        #expect(next.modeling.handleMode == .scale)
    }
}
