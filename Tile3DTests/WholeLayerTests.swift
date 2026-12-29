import CoreGraphics
import Foundation
import simd
import Testing
import UIKit
@testable import Tile3D

/// Layers that are selected and moved as a whole, one level below objects.
@MainActor struct WholeLayerTests {
    private static let size = CGSize(width: 1194, height: 834)
    private let editor: Editor
    private var modeling: ModelingController { editor.modeling }
    private var project: Project { editor.project }

    init() {
        editor = Editor(document: ProjectDocument(project: .starter()))
        editor.camera = OrbitCamera(target: SIMD3(2, 0.5, 1), yaw: 0.5, pitch: 0.6, distance: 16)
        CanvasSettings.shared.placesOnCells = true
        CanvasSettings.shared.snapPixels = 1
        CanvasSettings.shared.snapsToTile = false
        CanvasSettings.shared.repeatsMovement = true
    }

    private func inOneStep(_ body: () -> Void) {
        editor.endMoment()
        body()
        editor.endMoment()
    }

    private func layer(_ name: String, _ size: SIMD3<Int> = .one, at place: SIMD3<Float>, under parent: UUID? = nil) -> ModelLayer {
        var layer = ModelLayer(name: name)
        layer.parent = parent
        layer.mesh.addBlocks(at: place, count: size, size: 1, uv: { _, _ in [SIMD2(0, 16), SIMD2(16, 16), SIMD2(16, 0), .zero] }, sheet: editor.activeSheet!.id)
        return layer
    }

    private func setLayers(_ layers: [ModelLayer]) { inOneStep { editor.change { $0.layers = layers } } }
    private func find(_ id: UUID) throws -> ModelLayer { try #require(project.object(ofLayer: id)?.layers.first { $0.id == id }) }
    private func low(_ id: UUID) throws -> SIMD3<Float> { try #require(try find(id).mesh.bounds).min }

    private func tap(_ place: SIMD3<Float>) {
        inOneStep { modeling.tap(CanvasTouch(location: editor.camera.project(place, in: Self.size)!, size: Self.size, camera: editor.camera)) }
    }

    private func turn(_ degrees: Float, around place: SIMD3<Float>) -> simd_float4x4 {
        .around(place, simd_float4x4(simd_quatf(angle: degrees * .pi / 180, axis: .up)))
    }

    // MARK: Selecting

    @Test func theSecondTapGoesOneLevelDeeper() throws {
        let core = layer("Core", at: .zero), hat = layer("Hat", at: SIMD3(4, 0, 0))
        setLayers([core, hat])
        inOneStep { editor.addObject() }
        let other = project.activeObjectID, first = project.objects[0].id
        inOneStep { editor.change { [mesh = layer("", at: SIMD3(0, 0, 4)).mesh] in $0.layers[0].mesh = mesh } }
        modeling.tool = .select
        modeling.elementKind = .object
        modeling.clearSelection()

        tap(SIMD3(4.5, 1, 0.5))
        #expect(modeling.selection == ModelSelection(objects: [first]))
        #expect(editor.isMarked(first) && !editor.isMarked(hat.id))
        tap(SIMD3(4.3, 1, 0.7))
        #expect(modeling.selection == ModelSelection(layers: [hat.id]))
        #expect(editor.activeLayerID == hat.id)
        #expect(editor.isMarked(hat.id) && !editor.isMarked(first))
        tap(SIMD3(0.5, 1, 0.5))
        #expect(modeling.selection == ModelSelection(layers: [core.id]))
        // Another object, or nothing at all, goes back to whole objects.
        tap(SIMD3(0.5, 1, 4.5))
        #expect(modeling.selection == ModelSelection(objects: [other]))
        // There is nothing to go into, so a copy of this stays an object of its own.
        tap(SIMD3(0.3, 1, 4.7))
        #expect(modeling.selection == ModelSelection(objects: [other]))
        tap(SIMD3(4.5, 1, 0.5))
        tap(SIMD3(4.3, 1, 0.7))
        #expect(modeling.selection.layers == [hat.id])
        tap(SIMD3(-3, 0, 1))
        #expect(modeling.selection.isEmpty)
        tap(SIMD3(4.5, 1, 0.5))
        #expect(modeling.selection == ModelSelection(objects: [first]))
    }

    @Test func handlesSitWhereTheLayerTurns() throws {
        var arm = layer("Arm", SIMD3(1, 2, 1), at: SIMD3(2, 1, 0))
        let plain = layer("Plain", at: .zero)
        arm.pivot = SIMD3(2, 3, 0.5)
        setLayers([plain, arm])
        modeling.select(layers: [arm.id])
        #expect(modeling.objectOrigin == SIMD3(2, 3, 0.5))
        modeling.select(layers: [plain.id])
        #expect(modeling.objectOrigin == SIMD3(0.5, 0, 0.5))
        inOneStep { modeling.moveOriginToMiddle() }
        #expect(try find(plain.id).pivot == SIMD3(0.5, 0.5, 0.5))
        // Going on with the points takes all of this layer, and nothing else.
        modeling.elementKind = .point
        #expect(modeling.selection.points.count == 8)
        #expect(editor.activeLayerID == plain.id)
    }

    // MARK: Moving

    @Test func layersInsideComeAlong() throws {
        let body = layer("Body", at: .zero), arm = layer("Arm", at: SIMD3(1, 0, 0), under: body.id), hand = layer("Hand", at: SIMD3(2, 0, 0), under: arm.id)
        var locked = layer("Locked", at: SIMD3(0, 1, 0), under: body.id), hidden = layer("Hidden", at: SIMD3(0, 2, 0), under: body.id)
        locked.isLocked = true
        hidden.isVisible = false
        let beside = layer("Beside", at: SIMD3(0, 0, 4))
        setLayers([body, arm, hand, locked, hidden, beside])
        inOneStep { editor.transformLayers([body.id], by: simd_float4x4(translation: SIMD3(0, 3, 0))) }
        for id in [body.id, arm.id, hand.id] { #expect(try low(id).y == 3) }
        #expect(try low(locked.id).y == 1)
        #expect(try low(hidden.id).y == 2)
        #expect(try low(beside.id).y == 0)
        inOneStep { editor.transformLayers([arm.id], by: simd_float4x4(translation: SIMD3(1, 0, 0))) }
        #expect(try low(hand.id).x == 3)
        #expect(try low(body.id).x == 0)
        editor.undo()
        editor.undo()
        for id in [body.id, arm.id, hand.id] { #expect(try low(id).y == 0) }
        // A locked layer has nothing to take hold of.
        modeling.select(layers: [locked.id])
        #expect(modeling.objectGizmo(editor.camera, Self.size) == nil)
    }

    /// A drag only shows the layers somewhere else, and one step moves them at the end.
    @Test func aDragIsOneStep() throws {
        let body = layer("Body", at: .zero), arm = layer("Arm", at: SIMD3(1, 0, 0), under: body.id), beside = layer("Beside", at: SIMD3(0, 0, 4))
        setLayers([body, arm, beside])
        modeling.select(layers: [body.id])
        let gizmo = try #require(modeling.objectGizmo(editor.camera, Self.size)), unit = editor.camera.unitsPerPoint(at: gizmo.center, in: Self.size)
        func touch(_ height: Float) -> CanvasTouch {
            CanvasTouch(location: editor.camera.project(gizmo.center + SIMD3(0, height, 0), in: Self.size)!, size: Self.size, camera: editor.camera)
        }
        inOneStep {
            modeling.beginStroke(touch(76 * unit))
            modeling.moveStroke(touch(76 * unit + 1))
            let frame = editor.sceneFrame(camera: editor.camera, colors: CanvasColors(.current), size: Self.size, isPreview: false)
            #expect(Set(frame.layerTransforms.keys) == [body.id, arm.id])
            #expect(project.layers[0].mesh.bounds?.min.y == 0)
            modeling.endStroke()
        }
        #expect(abs(try low(arm.id).y - 1) < 0.1)
        #expect(try low(beside.id).y == 0)
        editor.undo()
        #expect(try low(arm.id).y == 0)
    }

    /// A layer with keys has to look the same at every moment, only at another place.
    @Test func motionComesAlong() throws {
        let body = layer("Body", at: .zero), wheel = layer("Wheel", SIMD3(1, 2, 1), at: SIMD3(3, 0, 0), under: body.id)
        setLayers([body, wheel])
        var pose = Pose.rest
        pose.rotation = simd_quatf(angle: 0.7, axis: .forward)
        pose.translation = SIMD3(0.5, 1, 0)
        var pull = Pose.rest
        pull.translation.z = 2
        inOneStep {
            editor.change { project in
                var clip = Clip(name: "Turn")
                clip.updateTrack(.layer(wheel.id)) { $0.setKey(Keyframe(frame: 0, pose: pose)) }
                clip.updateTrack(.layer(body.id)) { $0.setKey(Keyframe(frame: 0, pose: pull)) }
                project.clips = [clip]
            }
        }
        func shown(_ id: UUID) throws -> [SIMD3<Float>] {
            let clip = project.clips[0], matrix = project.layerMatrices { clip.pose(of: .layer($0), at: 0) }[id] ?? .identity
            return try find(id).mesh.vertices.map { matrix.transform(point: $0.position) }
        }
        let before = try shown(wheel.id), bodyBefore = try shown(body.id), matrix = turn(40, around: SIMD3(1, 0, 1)) * simd_float4x4(translation: SIMD3(0, 2, 0))
        inOneStep { editor.transformLayers([wheel.id], by: matrix) }
        // The body still pulls the wheel along the way it did before.
        for (old, new) in zip(before, try shown(wheel.id)) {
            let expected = matrix.transform(point: old - pull.translation) + pull.translation
            #expect(simd_distance(expected, new) < 1e-3)
        }
        #expect(try shown(body.id) == bodyBefore)
        let turned = try shown(wheel.id)
        // Both together turn like one thing.
        inOneStep { editor.transformLayers([body.id], by: matrix) }
        for (old, new) in zip(turned, try shown(wheel.id)) { #expect(simd_distance(matrix.transform(point: old), new) < 1e-3) }
    }

    /// Showing and hiding does not touch the mesh, but it does change what there is to see.
    @Test func theOutlineFollowsWhatIsVisible() throws {
        let body = layer("Body", at: .zero), arm = layer("Arm", at: SIMD3(1, 0, 0), under: body.id)
        setLayers([body, arm, layer("Post", at: SIMD3(-3, 0, 0))])
        let object = project.activeObjectID
        modeling.select(objects: [object])
        #expect(modeling.objectContours.count == 3)
        inOneStep { editor.toggleLayer(arm.id) }
        #expect(modeling.selection.objects == [object])
        #expect(modeling.objectContours.count == 2)
        #expect(modeling.objectBounds?.max.x == 1)
        editor.undo()
        #expect(modeling.selection.objects == [object])
        #expect(modeling.objectContours.count == 3)
        // The same for a layer. When it is locked itself, there is nothing left to take hold of.
        modeling.select(layers: [body.id])
        #expect(modeling.objectContours.count == 2)
        inOneStep { editor.updateLayer(arm.id) { $0.isLocked = true } }
        #expect(modeling.selection.layers == [body.id])
        #expect(modeling.objectContours.count == 1)
        inOneStep { editor.updateLayer(body.id) { $0.isLocked = true } }
        #expect(modeling.selection.layers == [body.id])
        #expect(modeling.objectGizmo(editor.camera, Self.size) == nil)
    }

    // MARK: Copies

    /// Petals inside of one object, each 45 degrees farther around the middle of the flower.
    private func flower() throws -> (petal: UUID, middle: SIMD3<Float>) {
        var petal = layer("Petal", at: SIMD3(2, 0, 0))
        petal.pivot = SIMD3(0.5, 0, 0.5)
        setLayers([layer("Core", at: .zero), petal])
        modeling.select(layers: [petal.id])
        inOneStep { modeling.duplicateWhole() }
        inOneStep { editor.transformLayers(modeling.selection.layers, by: turn(45, around: petal.pivot!)) }
        return (petal.id, petal.pivot!)
    }

    private func isPetal(_ id: UUID, of first: UUID, at degrees: Float, around middle: SIMD3<Float>) throws -> Bool {
        let matrix = turn(degrees, around: middle)
        return zip(try find(first).mesh.vertices, try find(id).mesh.vertices).allSatisfy { simd_distance(matrix.transform(point: $0.position), $1.position) < 1e-3 }
    }

    @Test func copiesGoOnTheWayTheLastOneWasMoved() throws {
        let (petal, middle) = try flower()
        for degrees in [Float(90), 135] {
            inOneStep { modeling.duplicateWhole() }
            #expect(try isPetal(try #require(modeling.selection.layers.first), of: petal, at: degrees, around: middle))
        }
        #expect(project.layers.map(\.name) == ["Core", "Petal", "Petal 2", "Petal 3", "Petal 4"])
        #expect(project.objects.count == 1)
        let last = modeling.selection.layers
        inOneStep { modeling.duplicateWhole() }
        editor.undo()
        #expect(modeling.selection.layers == last)
        CanvasSettings.shared.repeatsMovement = false
        inOneStep { modeling.duplicateWhole() }
        #expect(try isPetal(try #require(modeling.selection.layers.first), of: petal, at: 135, around: middle))
        CanvasSettings.shared.repeatsMovement = true
    }

    @Test func copiesGoOnInAnObjectThatWasTurned() throws {
        let (petal, middle) = try flower(), matrix = turn(30, around: SIMD3(5, 0, 5)) * simd_float4x4(translation: SIMD3(2, 3, 1))
        let copies = modeling.selection.layers
        inOneStep { editor.transformObjects([project.activeObjectID], by: matrix) }
        modeling.select(layers: copies)
        inOneStep { modeling.duplicateWhole() }
        #expect(try isPetal(try #require(modeling.selection.layers.first), of: petal, at: 90, around: matrix.transform(point: middle)))
    }

    @Test func layersArePastedIntoTheActiveObject() throws {
        var body = layer("Body", at: .zero)
        body.mesh.updateVertices(body.mesh.vertices.indices) { _, vertex in vertex.setWeight(1, of: 3) }
        let arm = layer("Arm", at: SIMD3(1, 0, 0), under: body.id)
        setLayers([body, arm, layer("Post", at: SIMD3(-3, 0, 0))])
        modeling.select(layers: [body.id])
        modeling.copySelection()
        #expect(editor.canPasteLayers && !editor.canPasteObjects)
        // Beside the original in the same folder.
        inOneStep { modeling.paste() }
        #expect(Set(project.layers.map(\.name)) == ["Body", "Arm", "Post", "Body 2", "Arm 2"])
        let pasted = try #require(modeling.selection.layers.first)
        #expect(project.followers(ofLayer: pasted).count == 1)
        // Beside a layer that stands alone, it does the same, without the bones that these weights mean.
        inOneStep { editor.addObject() }
        inOneStep { modeling.paste() }
        #expect(project.objects.count == 3 && project.layers.count == 2 && project.activeObject.name == "Body" && project.activeObject.onlyLayer?.name == "Body")
        #expect(project.layers.allSatisfy { !$0.mesh.vertices.contains(where: \.isWeighted) })
        #expect(modeling.selection.objects == [project.activeObjectID])
        UIPasteboard.general.items = []
    }

    @Test func aLayerBecomesAnObject() throws {
        let body = layer("Body", at: .zero), sword = layer("Sword", at: SIMD3(2, 0, 0)), gem = layer("Gem", at: SIMD3(2, 1, 0), under: sword.id)
        setLayers([body, sword, gem])
        modeling.select(layers: [sword.id])
        inOneStep { editor.standAlone(modeling.selection.layers) }
        #expect(project.objects.map { Set($0.layers.map(\.name)) } == [["Body"], ["Sword", "Gem"]])
        #expect(project.activeObject.name == "Sword")
        #expect(project.activeObject.origin == SIMD3(2.5, 0, 0.5))
        #expect(modeling.selection == ModelSelection(objects: [project.activeObjectID]))
        editor.undo()
        #expect(project.objects.count == 1 && project.layers.count == 3)
    }

    @Test func mirroringKeepsTilesFacingOutward() throws {
        var arm = layer("Arm", SIMD3(2, 1, 1), at: SIMD3(1, 0, 0))
        arm.pivot = SIMD3(0.5, 0, 0.5)
        setLayers([layer("Body", at: .zero), arm])
        modeling.select(layers: [arm.id])
        inOneStep { modeling.flipWhole(axis: 0) }
        #expect(try low(arm.id) == SIMD3(-2, 0, 0))
        #expect(project.layers[0].mesh.bounds?.min == .zero)
        let mesh = try find(arm.id).mesh, middle = SIMD3<Float>(-1, 0.5, 0.5)
        #expect(mesh.faces.indices.allSatisfy { dot(mesh.normal(of: $0), mesh.center(of: $0) - middle) > 0 })
        editor.undo()
        #expect(try low(arm.id) == SIMD3(1, 0, 0))
    }

    @Test func deletingTakesWhatIsInside() throws {
        let body = layer("Body", at: .zero), arm = layer("Arm", at: SIMD3(1, 0, 0), under: body.id)
        var locked = layer("Locked", at: SIMD3(0, 1, 0), under: body.id)
        locked.isLocked = true
        setLayers([body, arm, locked, layer("Post", at: SIMD3(-3, 0, 0))])
        modeling.select(layers: [body.id])
        inOneStep { modeling.deleteWhole() }
        #expect(project.layers.map(\.name) == ["Locked", "Post"])
        #expect(modeling.selection.isEmpty)
        editor.undo()
        #expect(project.layers.count == 4)
    }

    @Test func theLastMovementIsSaved() throws {
        let (petal, middle) = try flower(), copy = try #require(modeling.selection.layers.first)
        let data = try JSONEncoder().encode(try find(copy)), loaded = try JSONDecoder().decode(ModelLayer.self, from: data)
        #expect(loaded.sinceCopy?.matrix == (try find(copy)).sinceCopy?.matrix)
        #expect(try find(petal).sinceCopy == nil)
        // Files from before have nothing to say about it.
        var old = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        old["sinceCopy"] = nil
        let layer = try JSONDecoder().decode(ModelLayer.self, from: JSONSerialization.data(withJSONObject: old))
        #expect(layer.sinceCopy == nil && layer.pivot == middle)
    }
}
