import Foundation
import simd
import Testing
@testable import Tile3D

/// What the settings put into a project for people who try things out.
@MainActor
struct TestModelTests {
    private let scene = Project.testModels()
    private let models = TestModel.rows.flatMap(\.self)

    @Test func picture() throws { try Body.save("test-models", [Body.picture(scene.merged(), yaw: 0.6, pitch: 0.5, zoom: 1.6, showsBones: false, size: 1400)], columns: 1) }

    @Test func everyoneIsReadyToMove() {
        #expect(scene.objects.map(\.name) == models.map(\.name) && Set(models.map(\.name)).count == 13 && scene.sheets.count == 1)
        for (model, object) in zip(models, scene.objects) {
            let alone = scene.isolating(object.id)
            #expect(alone.skeleton.kind == model.kind && !alone.isMissingWeights, "\(model.name)")
            #expect(Motion.all(for: alone.skeleton) == Motion.all(for: model.kind), "\(model.name)")
            // Every tile follows a bone. Hips have none of their own when a body is a single box, but they carry the rest.
            let bones = object.skeleton.bones, used = Set(object.layers.flatMap { $0.mesh.faces.map { Int($0.bone) } })
            #expect(used.isSubset(of: Set(bones.map(\.id))), "\(model.name)")
            for bone in bones where !used.contains(bone.id) { #expect(bones.contains { $0.parent == bone.id }, "\(model.name) \(bone.name)") }
        }
        #expect(Set(scene.allLayers.map(\.id)).count == scene.allLayers.count)
    }

    @Test func everyoneHasRoom() {
        let boxes = scene.objects.map { $0.bounds! }
        for (index, box) in boxes.enumerated() {
            #expect(box.min.y == 0 && scene.objects[index].origin.y == 0)
            for other in boxes.dropFirst(index + 1) {
                let gap = simd_max(other.min - box.max, box.min - other.max)
                #expect(max(gap.x, gap.z) > 0.5, "\(models[index].name)")
            }
        }
    }

    /// The skeletons are the ones that a tap in Rig mode gives, wherever a model stands.
    @Test func aTapGivesTheSameSkeleton() {
        let editor = Editor(document: ProjectDocument(project: scene))
        for (model, object) in zip(models, scene.objects) {
            editor.continueWith(object.id)
            editor.rigging.fit(model.kind)
            let bones = editor.project.skeleton.bones
            #expect(bones.map(\.name) == object.skeleton.bones.map(\.name), "\(model.name)")
            for (bone, other) in zip(bones, object.skeleton.bones) {
                #expect(simd_distance(bone.head, other.head) < 1e-3 && simd_distance(bone.tail, other.tail) < 1e-3, "\(model.name) \(bone.name)")
            }
        }
    }

    @Test func allOfThemAreSaved() throws {
        let copy = try ProjectPackage.read(ProjectPackage.write(scene))
        #expect(copy.objects.map(\.name) == scene.objects.map(\.name) && copy.objects.map(\.skeleton) == scene.objects.map(\.skeleton))
        #expect(copy.allLayers.map { $0.mesh.faces.map(\.bone) } == scene.allLayers.map { $0.mesh.faces.map(\.bone) })
    }
}
