import Foundation
import simd
import Testing
import UIKit
@testable import Tile3D

/// Everything that is done on one side of the mirror happens on the others too.
@MainActor struct ModelMirrorTests {
    private static let size = CGSize(width: 1194, height: 834)
    private nonisolated static let ways: [Set<Int>] = [[0], [2], [0, 2], [1], [0, 1], [0, 1, 2]]
    private let editor: Editor
    private var modeling: ModelingController { editor.modeling }
    private var mesh: Mesh { editor.activeLayer!.mesh }
    private var mirror: Mirror { editor.mirror.current! }

    init() {
        editor = Editor(document: ProjectDocument(project: .starter()))
        editor.camera = OrbitCamera(target: SIMD3(0, 1, 0), yaw: 0.6, pitch: 0.6, distance: 14)
        CanvasSettings.shared.placesOnCells = true
        CanvasSettings.shared.snapPixels = 1
        CanvasSettings.shared.snapsToTile = false
        CanvasSettings.shared.repeatsMovement = true
        CanvasSettings.shared.asksToConvert = false
        modeling.elementKind = .face
    }

    // MARK: Hands

    private func touch(_ place: SIMD3<Float>) -> CanvasTouch {
        CanvasTouch(location: editor.camera.project(place, in: Self.size)!, size: Self.size, camera: editor.camera)
    }

    private func inOneStep(_ body: () -> Void) {
        editor.endMoment()
        body()
        editor.endMoment()
    }

    private func tap(_ place: SIMD3<Float>) { inOneStep { modeling.tap(touch(place)) } }

    private func drag(_ start: SIMD3<Float>, _ end: SIMD3<Float>) {
        inOneStep {
            modeling.beginStroke(touch(start))
            for step in 1...8 { modeling.moveStroke(touch(simd_mix(start, end, SIMD3(repeating: Float(step) / 8)))) }
            modeling.endStroke()
        }
    }

    /// Takes the arrow that lies along a way and brings it there.
    private func dragHandle(_ way: SIMD3<Float>, _ location: SourceLocation = #_sourceLocation) {
        let gizmo = modeling.gizmo!, unit = editor.camera.unitsPerPoint(at: gizmo.center, in: Self.size)
        let arrow = gizmo.pulls.first { abs(dot($0, simd_normalize(way))) > 0.99 } ?? simd_abs(simd_normalize(way)), handle = gizmo.center + arrow * 72 * unit
        #expect(modeling.canGrab(touch(handle)), sourceLocation: location)
        drag(handle, handle + way)
    }

    /// A tile that looks different when it is turned or mirrored.
    private func chooseTile() {
        modeling.brush.area = PixelRect(x: 2, y: 1, width: 1, height: 1)
    }

    /// How high the block from `build` is.
    private func top(_ axes: Set<Int>) -> Float { axes.contains(1) ? 2 : 1 }

    /// A block that is the same on both sides, with a tile that shows which way it lies.
    private func build(_ axes: Set<Int>) {
        chooseTile()
        editor.mirror.axes = axes
        editor.mirror.isOn = true
        modeling.tool = .solid(.box)
        let start = SIMD3<Float>(axes.contains(0) ? 0 : -2, 0, axes.contains(2) ? 0 : -2)
        let count = SIMD3(axes.contains(0) ? 2 : 4, 1, axes.contains(2) ? 2 : 4), brush = modeling.brush, mirror = mirror
        func pattern(_ side: BlockSide, _ cell: SIMD2<Int>) -> [SIMD2<Float>] { brush.corners(cell: brush.cell(cell, on: side), tileSize: 16) }
        inOneStep {
            editor.changeMesh { mesh in
                var builder = MeshBuilder()
                for (reflection, place) in mirror.others(of: start, size: SIMD3<Float>(count)) {
                    builder.addBlocks(at: place, count: count, size: 1, uv: { reflection.pattern($0, $1, in: count, from: pattern) }, sheet: editor.activeSheet!.id)
                }
                builder.addBlocks(at: start, count: count, size: 1, uv: pattern, sheet: editor.activeSheet!.id)
                mesh = builder.mesh
            }
        }
    }

    // MARK: Looking

    /// What is not the same on all sides. Tiles in the middle only have to have the right shape.
    private func differences(_ mesh: Mesh, _ mirror: Mirror, ignoringSmallTiles: Bool = false) -> [String] {
        let twins = Twins(mesh, mirror)
        var result: [String] = []
        for reflection in mirror.reflections {
            for index in mesh.faces.indices {
                guard let other = twins.face(index, reflection) else {
                    result.append("no twin at \(mesh.center(of: index)) across \(reflection.axes)")
                    continue
                }
                guard other != index else { continue }
                if dot(mesh.normal(of: other), reflection.direction(mesh.normal(of: index))) < 0.99 { result.append("wrong way at \(mesh.center(of: index))") }
                let face = mesh.faces[index], twin = mesh.faces[other], places = mesh.positions(of: other)
                if ignoringSmallTiles, places.allSatisfy({ distance($0, places[0]) < 0.6 }) { continue }
                for corner in 0..<face.count {
                    let place = reflection(mesh.position(face[corner])), match = places.indices.min { distance(places[$0], place) < distance(places[$1], place) }!
                    if distance(face.uv(at: corner), twin.uv(at: match)) > 0.01 || face.tint(at: corner) != twin.tint(at: match) {
                        result.append("other look at \(mesh.center(of: index)) across \(reflection.axes)")
                        break
                    }
                }
            }
        }
        return result
    }

    private func expectSymmetry(ignoringSmallTiles: Bool = false, _ location: SourceLocation = #_sourceLocation) {
        let found = differences(mesh, mirror, ignoringSmallTiles: ignoringSmallTiles)
        #expect(found.isEmpty, "\(found.count): \(found.prefix(3))", sourceLocation: location)
    }

    // MARK: The mirror itself

    @Test(arguments: [[0], [1], [2], [0, 1], [0, 2], [1, 2], [0, 1, 2]]) func blocksShowTheSameInTheMirror(axes: [Int]) {
        let mirror = Mirror(axes: axes, place: SIMD3(0.5, -1.5, -1)), count = SIMD3(3, 2, 4)
        var brush = TileBrush(area: PixelRect(x: 1, y: 2, width: 3, height: 2))
        for turn in 0..<3 {
            brush.turn()
            func pattern(_ side: BlockSide, _ cell: SIMD2<Int>) -> [SIMD2<Float>] { brush.corners(cell: brush.cell(cell, on: side), tileSize: 16) }
            var block = Mesh()
            block.addBlocks(at: SIMD3(4, 0, 5), count: count, size: 1, uv: pattern, sheet: UUID())
            for (reflection, origin) in mirror.others(of: SIMD3(4, 0, 5), size: SIMD3<Float>(count)) {
                var both = block
                both.addBlocks(at: origin, count: count, size: 1, uv: { reflection.pattern($0, $1, in: count, from: pattern) }, sheet: block.faces[0].sheet)
                let found = differences(both, Mirror(axes: reflection.axes, place: mirror.place)).filter { $0.contains("across \(reflection.axes)") || !$0.contains("across") }
                #expect(found.isEmpty, "turn \(turn), \(reflection.axes): \(found.prefix(3))")
            }
        }
    }

    @Test func boxesInTheMiddleHaveNoTwin() {
        let mirror = Mirror(axes: [0, 2], place: SIMD3(0.5, 0, 0.5))
        #expect(mirror.others(of: .zero, size: .one).isEmpty)
        // One plane goes through the middle of this one, so there is only one other place.
        let others = mirror.others(of: SIMD3(3, 0, 0), size: .one)
        #expect(others.map(\.origin) == [SIMD3(-3, 0, 0)])
        #expect(others.map(\.reflection.axes) == [[0]])
        #expect(mirror.others(of: SIMD3(3, 0, 3), size: .one).count == 3)
    }

    // MARK: Placing

    @Test(arguments: Self.ways) func blocksAppearOnAllSides(axes: Set<Int>) {
        build(axes)
        #expect(mesh.bounds!.min == SIMD3(-2, 0, -2) && mesh.bounds!.max == SIMD3(2, top(axes), 2))
        // Nothing is left between the parts.
        #expect(mesh.faces.count == 16 * 2 + 16 * Int(top(axes)))
        #expect(mesh.isClosed)
        expectSymmetry()
    }

    @Test(arguments: Self.ways) func everyShapeIsMirrored(axes: Set<Int>) {
        chooseTile()
        editor.mirror.axes = axes
        editor.mirror.isOn = true
        for tool in ModelTool.shapes {
            inOneStep { editor.changeMesh { $0 = Mesh() } }
            modeling.tool = tool
            tap(SIMD3(3.5, 0, 3.5))
            #expect(!mesh.isEmpty, "\(tool.title)")
            let found = differences(mesh, mirror)
            #expect(found.isEmpty, "\(tool.title): \(found.count), \(found.prefix(2))")
        }
    }

    @Test func strokesWorkFromEitherSide() {
        chooseTile()
        editor.mirror.isOn = true
        modeling.tool = .tile
        drag(SIMD3(-2.5, 0, 0.5), SIMD3(-1.5, 0, 0.5))
        #expect(Set(mesh.faces.indices.map { mesh.center(of: $0).x }) == [-2.5, -1.5, 1.5, 2.5])
        drag(SIMD3(-3.5, 0, 2.5), SIMD3(3.5, 0, 2.5))
        #expect(mesh.faces.count == 4 + 8)
        expectSymmetry()
        editor.undo()
        #expect(mesh.faces.count == 4)
    }

    @Test func aMirrorThroughTheMiddleOfATileLeavesThatTileAlone() {
        chooseTile()
        editor.mirror.isOn = true
        moveMirror(to: 0.5)
        modeling.tool = .draw(.line)
        drag(SIMD3(0.5, 0, 0.5), SIMD3(2.5, 0, 0.5))
        #expect(Set(mesh.faces.indices.map { mesh.center(of: $0).x }) == [-1.5, -0.5, 0.5, 1.5, 2.5])
        expectSymmetry()
        // The one in the middle shows the tile the way it was chosen.
        let middle = mesh.faces.indices.first { mesh.center(of: $0).x == 0.5 }!, right = mesh.faces.indices.first { mesh.center(of: $0).x == 1.5 }!
        #expect(mesh.faces[middle].uv == mesh.faces[right].uv)
    }

    @Test func whatHoversShowsOnBothSides() {
        editor.mirror.isOn = true
        for tool in [ModelTool.tile, .block, .solid(.box), .solid(.ramp)] {
            modeling.tool = tool
            modeling.hover(touch(SIMD3(2.5, 0, 0.5)))
            guard case .tiles(let shown) = modeling.preview else {
                Issue.record("Nothing hovers for \(tool.title)")
                continue
            }
            #expect(shown.bounds!.min.x == -shown.bounds!.max.x)
        }
    }

    // MARK: Painting

    @Test(arguments: Self.ways) func paintIsMirrored(axes: Set<Int>) {
        build(axes)
        modeling.brush.area = PixelRect(x: 4, y: 3, width: 1, height: 1)
        let before = mesh
        modeling.tool = .paint
        tap(SIMD3(0.5, top(axes), 1.5))
        let changed = mesh.faces.indices.filter { mesh.faces[$0].uv != before.faces[$0].uv }
        #expect(changed.count == 1 << axes.count)
        expectSymmetry()
        modeling.tool = .fill(.area)
        modeling.brush.area = PixelRect(x: 0, y: 4, width: 2, height: 2)
        tap(SIMD3(1.5, top(axes), 1.5))
        expectSymmetry()
        editor.undo()
        editor.undo()
        #expect(mesh.faces == before.faces)
    }

    @Test(arguments: Self.ways) func erasingAndShadingAreMirrored(axes: Set<Int>) {
        build(axes)
        modeling.tool = .shade(.shadow)
        tap(SIMD3(1.9, top(axes), 1.9))
        #expect(modeling.isShaded)
        expectSymmetry()
        modeling.tool = .erase
        let count = mesh.faces.count
        tap(SIMD3(1.5, top(axes), 1.5))
        #expect(count - mesh.faces.count == 1 << axes.count)
        expectSymmetry()
    }

    // MARK: Moving

    private func select(_ kind: ElementKind, _ places: SIMD3<Float>...) {
        modeling.tool = .select
        modeling.elementKind = kind
        modeling.clearSelection()
        for place in places { modeling.tap(touch(place)) }
    }

    @Test(arguments: Self.ways) func pointsMoveOnAllSides(axes: Set<Int>) {
        build(axes)
        let top = top(axes)
        select(.point, SIMD3(2, top, 2))
        #expect(modeling.selection.points.count == 1)
        #expect(modeling.twins.points.count == (1 << axes.count) - 1)
        let before = mesh
        dragHandle(SIMD3(0.5, 0, 0))
        #expect(mesh.bounds!.max.x == 2.5)
        #expect(mesh.bounds!.min.x == (axes.contains(0) ? -2.5 : -2))
        expectSymmetry()
        dragHandle(SIMD3(0, 0.75, 0))
        #expect(mesh.bounds!.max.y == top + 0.75)
        #expect(mesh.bounds!.min.y == (axes.contains(1) ? -0.75 : 0))
        expectSymmetry()
        editor.undo()
        editor.undo()
        #expect(mesh.vertices == before.vertices)
    }

    @Test func eitherSideCanBeMoved() {
        build([0])
        editor.camera.yaw = -0.6
        select(.point, SIMD3(-2, 1, 2))
        dragHandle(SIMD3(0, 0.5, 0))
        #expect(mesh.vertices.count { $0.position.y == 1.5 } == 2)
        expectSymmetry()
    }

    @Test func pointsOnTheMirrorStayOnIt() {
        build([0])
        select(.point, SIMD3(0, 1, 2))
        #expect(modeling.twins.points.isEmpty)
        let before = mesh
        dragHandle(SIMD3(0.75, 0, 0))
        #expect(mesh.vertices == before.vertices)
        dragHandle(SIMD3(0, 0.75, 0))
        #expect(mesh.vertices.count { $0.position.y == 1.75 } == 1)
        expectSymmetry()
    }

    @Test func bothSidesMeetInTheMiddle() {
        chooseTile()
        editor.mirror.isOn = true
        modeling.tool = .solid(.box)
        tap(SIMD3(0.5, 0, 0.5))
        #expect(mesh.faces.count == 10)
        select(.edge, SIMD3(1, 1, 0.5))
        dragHandle(SIMD3(-3, 0, 0))
        // The top closed like a tent, and nobody got to the other side.
        #expect(mesh.vertices.count == 6 + 2)
        #expect(mesh.vertices.filter { $0.position.y == 1 }.allSatisfy { $0.position.x == 0 })
        #expect(mesh.isClosed)
        expectSymmetry()
    }

    @Test func aSelectionOnBothSidesFollowsOneOfThem() {
        build([0])
        select(.point, SIMD3(2, 1, 2), SIMD3(-2, 1, 2))
        #expect(modeling.selection.points.count == 2)
        #expect(modeling.twins.points.isEmpty)
        dragHandle(SIMD3(0.5, 0, 0))
        #expect(mesh.bounds!.max.x == 2.5 && mesh.bounds!.min.x == -2.5)
        expectSymmetry()
    }

    @Test func whoeverMovesEverythingMovesTheMirrorToo() {
        build([0])
        modeling.tool = .select
        modeling.elementKind = .point
        modeling.selectAll()
        dragHandle(SIMD3(1, 0, 0))
        #expect(mesh.bounds!.min.x == -1 && mesh.bounds!.max.x == 3)
        #expect(mirror.place.x == 1)
        expectSymmetry()
    }

    // MARK: Pulling

    @Test(arguments: Self.ways) func pullsGrowTogether(axes: Set<Int>) {
        build(axes)
        // These tiles touch their twins, so there must not be a wall between them.
        let top = top(axes)
        select(.face, SIMD3(0.5, top, 0.5))
        dragHandle(SIMD3(0, 1, 0))
        #expect(mesh.bounds!.max.y == top + 1)
        #expect(mesh.bounds!.min.y == (axes.contains(1) ? -1 : 0))
        #expect(mesh.isClosed)
        #expect(mesh.faces { center, _ in center.y == top + 0.5 }.count == [4, 6, 8][axes.subtracting([1]).count])
        #expect(modeling.selection.faces.count == 1 && modeling.twins.faces.count == (1 << axes.count) - 1)
        expectSymmetry()
        // The selection goes on, so the next pull adds another floor.
        dragHandle(SIMD3(0, 1, 0))
        #expect(mesh.bounds!.max.y == top + 2)
        expectSymmetry()
        editor.undo()
        editor.undo()
        #expect(mesh.bounds!.max.y == top)
        #expect(modeling.selection.faces.count == 1)
    }

    @Test(arguments: Self.ways) func pullsGoOppositeWays(axes: Set<Int>) {
        build(axes)
        select(.face, SIMD3(2, 0.5, 1.5))
        dragHandle(SIMD3(1, 0, 0))
        #expect(mesh.bounds!.max.x == 3)
        #expect(mesh.bounds!.min.x == (axes.contains(0) ? -3 : -2))
        #expect(mesh.isClosed)
        #expect(modeling.twins.faces.count == (1 << axes.count) - 1)
        expectSymmetry()
    }

    @Test func pushesStopAtTheMirror() {
        build([0])
        select(.face, SIMD3(2, 0.5, 1.5))
        dragHandle(SIMD3(4, 0, 0))
        dragHandle(SIMD3(-0.5, 0, 0))
        expectSymmetry()
        #expect(mesh.isClosed)
        let gizmo = modeling.gizmo!
        #expect(gizmo.center.x == 5.5)
        // Far past the mirror: both sides meet there and leave a gap in the block.
        inOneStep {
            modeling.beginStroke(touch(gizmo.center + SIMD3(72 * editor.camera.unitsPerPoint(at: gizmo.center, in: Self.size), 0, 0)))
            guard case .transform(let pull, let ray) = modeling.stroke, case .pull(let mirrored) = pull.subject else {
                Issue.record("The arrow was not taken")
                return
            }
            #expect(mirrored.held(SIMD3(-9, 0, 0)) == SIMD3(-5.5, 0, 0))
            _ = ray
            modeling.cancelStroke()
        }
    }

    @Test func outerEdgesGrowOnBothSides() {
        editor.mirror.isOn = true
        modeling.tool = .solid(.plane)
        drag(SIMD3(0.5, 0, 0.5), SIMD3(1.5, 0, 1.5))
        select(.edge, SIMD3(1.5, 0, 2))
        dragHandle(SIMD3(0, 0, 1))
        #expect(mesh.bounds!.max.z == 3)
        #expect(mesh.faces.count == 8 + 2)
        #expect(modeling.selection.edges.count == 1 && modeling.twins.edges.count == 1)
        expectSymmetry()
    }

    // MARK: Shaping

    private enum Action: String, CaseIterable {
        case delete, deletePoints, deleteEdges, turnOver, flipAcross, flipUp, flipDeep, turnTexture, mirrorTexture, fit, match, unfold, dragCorner, paintSelected
        case merge, snap, flatten, bevel, fill, bridge, extrude, cutAround, cutTile
    }

    @Test(arguments: Self.ways, Action.allCases) private func actionsHappenOnAllSides(axes: Set<Int>, action: Action) {
        build(axes)
        let high = top(axes), top = SIMD3<Float>(1.5, high, 1.5)
        switch action {
        case .merge, .deletePoints: select(.point, SIMD3(1, high, 1), SIMD3(2, high, 1))
        case .snap:
            select(.point, SIMD3(1, high, 1))
            CanvasSettings.shared.snapPixels = 0
            dragHandle(SIMD3(0.03, 0, 0))
            CanvasSettings.shared.snapPixels = 1
        case .deleteEdges, .bevel: select(.edge, SIMD3(1, high, 1.5))
        case .fill, .bridge:
            select(.face, top)
            inOneStep { modeling.deleteSelection() }
            if action == .fill { select(.edge, SIMD3(1.5, high, 1)) } else { select(.edge, SIMD3(1.5, high, 1), SIMD3(1.5, high, 2)) }
        default: select(.face, top)
        }
        let before = mesh
        expectSymmetry()
        inOneStep {
            switch action {
            case .delete, .deletePoints, .deleteEdges: modeling.deleteSelection()
            case .turnOver: modeling.turnOverSelection()
            case .flipAcross: modeling.flipSelection(axis: 0)
            case .flipUp: modeling.flipSelection(axis: 1)
            case .flipDeep: modeling.flipSelection(axis: 2)
            case .turnTexture: modeling.turnTexture()
            case .mirrorTexture: modeling.mirrorTexture(vertically: false)
            case .fit: modeling.fitTexture()
            case .match: modeling.matchTexture()
            case .unfold: modeling.unfoldTexture()
            case .dragCorner:
                let area = modeling.textureArea!
                modeling.beginTextureDrag()
                modeling.dragTextureCorner(from: area.max, to: area.max - SIMD2(6, 3))
                modeling.endTextureDrag()
            case .paintSelected:
                modeling.brush.area = PixelRect(x: 5, y: 5, width: 1, height: 1)
                modeling.paintSelection()
            case .merge: modeling.mergeSelection()
            case .snap: modeling.snapSelection()
            case .flatten:
                modeling.elementKind = .point
                modeling.flattenSelection()
            case .bevel: modeling.bevelSelection()
            case .fill: modeling.fillSelection()
            case .bridge: modeling.bridgeSelection()
            case .extrude: modeling.extrude()
            case .cutAround, .cutTile:
                modeling.tool = .cut(action == .cutTile ? .tile : .loop)
                modeling.tap(touch(SIMD3(1.3, high, 1.05)))
            }
        }
        let isIdle = [.fit, .match, .unfold, .flatten].contains(action)
        #expect(isIdle || mesh.faces != before.faces || mesh.vertices != before.vertices)
        // The little corners that a bevel leaves show a dot of the tile beside them, which may be another one.
        expectSymmetry(ignoringSmallTiles: action == .bevel)
        guard !isIdle else { return }
        editor.undo()
        #expect(mesh.faces == before.faces && mesh.vertices == before.vertices)
    }

    @Test func aCutThroughATileInTheMiddleIsMadeTwice() {
        editor.mirror.isOn = true
        moveMirror(to: 0.5)
        modeling.tool = .solid(.box)
        tap(SIMD3(0.5, 0, 0.5))
        #expect(mesh.faces.count == 6)
        modeling.tool = .cut(.loop)
        tap(SIMD3(0.75, 1, 0.97))
        // Four sides were cut into three parts each.
        #expect(mesh.faces.count == 2 + 4 * 3)
        #expect(Set(mesh.vertices.map { ($0.position.x * 1024).rounded() / 1024 }) == [0, 0.25, 0.75, 1])
        #expect(mesh.isClosed)
    }

    @Test func copiesGetATwinOnTheWay() {
        build([0])
        select(.face, SIMD3(1.5, 1, 1.5))
        inOneStep { modeling.duplicateSelection() }
        dragHandle(SIMD3(0, 1, 0))
        #expect(mesh.faces { center, _ in center.y == 2 }.count == 2)
        expectSymmetry()
        inOneStep { modeling.duplicateSelection() }
        #expect(mesh.faces { center, _ in center.y == 3 }.count == 2)
        expectSymmetry()
        dragHandle(SIMD3(1, 0, 0))
        #expect(mesh.faces { center, _ in center.y == 3 }.map { mesh.center(of: $0).x }.sorted() == [-2.5, 2.5])
        expectSymmetry()
        editor.undo()
        editor.undo()
        editor.undo()
        editor.undo()
        #expect(mesh.faces.count == 48)
    }

    // MARK: Place

    @Test func aFlatMirrorIsMovedUpAndDown() {
        build([1])
        #expect(mirror.place.y == 1)
        moveMirror(1, to: 3.1)
        #expect(mirror.place.y == 3)
        modeling.tool = .solid(.box)
        tap(SIMD3(1.5, 2, 1.5))
        // It has a layer of its own, stands on its lower half and goes on with the same mirror.
        #expect(mesh.bounds!.max.y == 4 && mesh.bounds!.min.y == 2 && editor.project.objects.count == 2)
        #expect(editor.project.activeObject.origin.y == 2 && mirror.place.y == 3)
    }

    @Test func theFirstBlockGetsItsTwinOnTop() {
        editor.mirror.axes = [1]
        editor.mirror.isOn = true
        modeling.tool = .solid(.box)
        tap(SIMD3(0.5, 0, 0.5))
        #expect(mesh.bounds!.min.y == 0 && mesh.bounds!.max.y == 2)
        #expect(editor.project.activeObject.origin.y == 0)
        expectSymmetry()
        // The mirror stays on top while the block is pulled up.
        let handle = modeling.solidHandles(editor.camera).first { $0.axis == 1 }!, place = modeling.place(of: handle, on: modeling.draft!, editor.camera, Self.size)
        drag(place, place + SIMD3(0, 2, 0))
        #expect(mirror.place.y == 3)
        #expect(mesh.bounds!.min.y == 0 && mesh.bounds!.max.y == 6)
        expectSymmetry()
        // Whatever comes next leaves the mirror where it is.
        tap(SIMD3(3.5, 0, 0.5))
        #expect(mirror.place.y == 3)
        expectSymmetry()
    }

    /// Takes the handle of the mirror and brings it somewhere else.
    private func moveMirror(_ axis: Int = 0, to place: Float, _ location: SourceLocation = #_sourceLocation) {
        let start = editor.mirror.handle(axis, editor.camera, Self.size), camera = editor.camera
        var end = start
        end[axis] = place
        #expect(modeling.canGrab(touch(start)), sourceLocation: location)
        drag(start, end)
        #expect(editor.camera == camera)
    }

    @Test func theMirrorMovesByHalfTiles() {
        build([0])
        #expect(mirror.place.x == 0)
        moveMirror(to: 1.02)
        #expect(mirror.place.x == 1)
        moveMirror(to: 2.6)
        #expect(mirror.place.x == 2.5)
        // The middle of the model holds on to it.
        moveMirror(to: 0.06)
        #expect(mirror.place.x == 0)
        // None of this changes the model.
        #expect(mesh.faces.count == 48)
        #expect(!modeling.isDrawing)
    }

    /// Undo takes the mirror back, and the list of all steps knows about it.
    @Test func movingTheMirrorIsAStep() {
        build([0])
        modeling.select(faces: [3, 4])
        editor.endMoment()
        let start = editor.document.history.past.count, before = mesh
        var steps: Int { editor.document.history.past.count - start }
        moveMirror(to: 1)
        #expect(steps == 1 && editor.lastStepName == .moveMirror && mirror.place.x == 1)
        moveMirror(to: 2.5)
        #expect(steps == 2 && modeling.selection.faces == [3, 4] && mesh.revision == before.revision)
        editor.undo()
        #expect(steps == 1 && mirror.place.x == 1 && modeling.selection.faces == [3, 4])
        editor.undo()
        #expect(steps == 0 && mirror.place.x == 0)
        editor.redo()
        editor.redo()
        #expect(steps == 2 && mirror.place.x == 2.5)
        // Whoever brings it back in the same drag, or puts a second finger down, has not moved anything.
        let handle = editor.mirror.handle(0, editor.camera, Self.size)
        for ends in [true, false] {
            inOneStep {
                modeling.beginStroke(touch(handle))
                modeling.moveStroke(touch(handle + SIMD3(1, 0, 0)))
                #expect(mirror.place.x == 3.5)
                if ends {
                    modeling.moveStroke(touch(handle))
                    modeling.endStroke()
                } else {
                    modeling.cancelStroke()
                }
            }
            #expect(steps == 2 && mirror.place.x == 2.5)
        }
    }

    /// Whatever moves an object moves its mirror in the same step, and its origin has nothing to do with that.
    @Test func undoOfAMoveTakesTheMirrorAlong() {
        build([0])
        moveMirror(to: 1)
        modeling.tool = .select
        modeling.elementKind = .point
        modeling.selectAll()
        dragHandle(SIMD3(1, 0, 0))
        #expect(mirror.place.x == 2)
        editor.undoStep()
        #expect(mirror.place.x == 1)
        let object = editor.project.activeObjectID, turn = simd_float4x4(simd_quatf(angle: .pi / 2, axis: .up)), start = mirror.place
        inOneStep { editor.transformObjects([object], by: turn) }
        #expect(mirror.place == turn.transform(point: start).settled && mirror.place != start)
        editor.undoStep()
        modeling.elementKind = .object
        modeling.select(objects: [object])
        inOneStep { modeling.setOrigin { _ in SIMD3(5, 0, 5) } }
        #expect(editor.project.activeObject.origin == SIMD3(5, 0, 5) && mirror.place == start)
        editor.undoStep()
        #expect(mirror.place == start)
        // A layer beside it goes on with the same one.
        inOneStep { editor.addNeighbor() }
        #expect(editor.project.activeObjectID != object && mirror.place == start && editor.lastStepName == .addLayer)
    }

    @Test func aTapOnTheHandleOpensThePanel() {
        build([0])
        let before = mesh
        modeling.tap(touch(editor.mirror.handle(0, editor.camera, Self.size)))
        #expect(editor.mirror.showsPanel)
        #expect(mesh.faces == before.faces)
    }

    @Test func theMirrorFindsTheMiddle() {
        func object(_ boxes: [(SIMD3<Float>, SIMD3<Int>)], origin: SIMD3<Float> = .zero) -> SceneObject {
            var object = SceneObject.empty(named: "")
            for (corner, count) in boxes { object.layers[0].mesh.addBlocks(at: corner, count: count, size: 1, uv: { _, _ in [.zero, .zero, .zero, .zero] }, sheet: UUID()) }
            object.origin = origin
            return object
        }
        #expect(object([]).middle(along: 0, step: 0.5) == 0)
        #expect(object([(SIMD3(2, 0, 0), SIMD3(3, 2, 1))]).middle(along: 0, step: 0.5) == 3.5)
        #expect(object([(SIMD3(2, 0, 0), SIMD3(3, 2, 1))]).middle(along: 2, step: 0.5) == 0.5)
        #expect(object([(SIMD3(2, 0, 0), SIMD3(3, 5, 1))]).middle(along: 1, step: 0.5) == 2.5)
        // A sword on one side does not move the middle of a body.
        let body: [(SIMD3<Float>, SIMD3<Int>)] = [
            (SIMD3(4, 0, 0), SIMD3(1, 3, 1)), (SIMD3(6, 0, 0), SIMD3(1, 3, 1)), (SIMD3(4, 3, 0), SIMD3(3, 4, 1)), (SIMD3(3, 5, 0), .one), (SIMD3(7, 5, 0), .one)
        ]
        #expect(object(body).middle(along: 0, step: 0.5) == 5.5)
        #expect(object(body + [(SIMD3(8, 5, 0), SIMD3(4, 1, 1))]).middle(along: 0, step: 0.5) == 5.5)
        // One half that was built up to the middle of the scene.
        let half: [(SIMD3<Float>, SIMD3<Int>)] = [(SIMD3(0, 0, 0), SIMD3(3, 1, 1)), (SIMD3(0, 1, 0), SIMD3(2, 1, 1)), (SIMD3(0, 2, 0), .one), (SIMD3(2, 3, 0), .one)]
        #expect(object(half).middle(along: 0, step: 0.5) == 0)
    }

    @Test func everyObjectHasItsOwnMirror() {
        build([0])
        moveMirror(to: 1)
        let first = editor.project.activeObjectID
        var other = editor.project.activeObject.copied(named: "Other")
        other.transform(by: simd_float4x4(translation: SIMD3(10, 0, 0)))
        inOneStep { editor.change { $0.add(other) } }
        editor.validate()
        // A copy has its mirror at the same place as the original.
        #expect(mirror.place.x == 11)
        editor.activate(first)
        #expect(mirror.place.x == 1)
        // A mirror goes along when its object is moved as a whole.
        inOneStep { editor.transformObjects([first], by: simd_float4x4(translation: SIMD3(0, 0, 3)) * simd_float4x4(translation: SIMD3(-4, 0, 0))) }
        #expect(mirror.place.x == -3)
        editor.undo()
        #expect(mirror.place.x == 1)
    }

    @Test func wholeObjectsMoveAsTheyAre() {
        build([0])
        modeling.tool = .select
        modeling.elementKind = .object
        #expect(modeling.mirror == nil)
        modeling.elementKind = .point
        #expect(modeling.mirror != nil)
    }

    @Test func whatIsBuiltAroundAMirrorStandsInItsMiddle() {
        editor.mirror.isOn = true
        moveMirror(to: 2.5)
        modeling.tool = .solid(.box)
        tap(SIMD3(4.5, 0, 0.5))
        #expect(editor.project.activeObject.origin.x == 2.5)
        #expect(mirror.place.x == 2.5)
        #expect(mesh.bounds!.min.x == 0 && mesh.bounds!.max.x == 5)
    }

    // MARK: Copying a side

    private func place(_ boxes: [(corner: SIMD3<Float>, count: SIMD3<Int>)]) {
        inOneStep {
            editor.changeMesh { mesh in
                for box in boxes {
                    mesh.addBlocks(at: box.corner, count: box.count, size: 1, uv: { _, _ in [SIMD2(0, 16), SIMD2(16, 16), SIMD2(16, 0), .zero] }, sheet: editor.activeSheet!.id)
                }
            }
        }
    }

    @Test func aFinishedHalfBecomesAWhole() {
        place([(.zero, SIMD3(3, 1, 1)), (SIMD3(0, 1, 0), .one)])
        let volume = mesh.volume
        editor.mirror.isOn = true
        #expect(mirror.place.x == 0)
        #expect(!modeling.isSymmetric)
        #expect(modeling.mirrorSides.count == 1)
        let before = mesh
        inOneStep { modeling.copySide(modeling.mirrorSides[0]) }
        #expect(abs(mesh.volume - 2 * volume) < 0.001)
        #expect(mesh.isClosed)
        #expect(modeling.isSymmetric)
        // The wall between both halves is gone.
        #expect(mesh.faces { center, normal in center.x == 0 && abs(normal.x) > 0.9 }.isEmpty)
        expectSymmetry()
        editor.undo()
        #expect(mesh.faces == before.faces)
    }

    @Test(arguments: [true, false]) func oneSideReplacesTheOther(isUpper: Bool) {
        build([0])
        place([(SIMD3(1, 1, 1), .one)])
        #expect(!modeling.isSymmetric)
        let sides = modeling.mirrorSides
        #expect(sides.count == 2 && Set(sides.map(\.isUpper)) == [true, false])
        inOneStep { modeling.copySide(sides.first { $0.isUpper == isUpper }!) }
        #expect(mesh.bounds!.max.y == (isUpper ? 2 : 1))
        #expect(abs(mesh.volume - (isUpper ? 18 : 16)) < 0.001)
        #expect(mesh.isClosed)
        expectSymmetry()
    }

    @Test func tilesAcrossTheMirrorAreCut() {
        place([(.zero, SIMD3(3, 1, 1)), (SIMD3(2, 1, 0), SIMD3(1, 2, 1))])
        editor.mirror.isOn = true
        moveMirror(to: 1.5)
        #expect(mirror.place.x == 1.5)
        inOneStep { modeling.copySide(modeling.mirrorSides.first { $0.isUpper }!) }
        #expect(mesh.isClosed)
        #expect(mesh.bounds!.min.x == 0 && mesh.bounds!.max.x == 3 && mesh.bounds!.max.y == 3)
        expectSymmetry()
        // The tiles in the middle look the same on both sides already and stay whole.
        #expect(mesh.faces { center, _ in center.x == 1.5 }.count == 4)
    }

    @Test func aCopiedSideFollowsTheOtherBones() throws {
        var project = RigidPartTests.rigged(Body.grown, .person)
        let skeleton = project.skeleton, index = project.layers.firstIndex { !$0.mesh.isEmpty }!
        let place = project.activeObject.middle(along: 0, step: 0.5), mirror = Mirror(axes: [0], place: SIMD3(place, 0, 0))
        let bones = skeleton.counterparts(in: mirror.reflections[0])
        #expect(!bones.isEmpty)
        #expect(skeleton.counterparts(in: Reflection(across: [2], at: .zero)).isEmpty)
        let mesh = project.layers[index].mesh, result = mesh.symmetric(across: 0, at: mirror.place, keepsUpper: true, bones: bones)
        project.layers[index].mesh = result
        let twins = Twins(result, mirror)
        var count = 0
        for face in result.faces.indices where result.center(of: face).x > place + 0.05 {
            let twin = try #require(twins.face(face, mirror.reflections[0]))
            let bone = result.faces[face].bone
            #expect(result.faces[twin].bone == bones[bone] ?? bone)
            if bones[bone] != nil { count += 1 }
        }
        #expect(count > 0)
    }
}
