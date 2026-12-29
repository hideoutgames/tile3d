import Foundation
import simd

/// One object of the scene the way it is drawn in an image.
struct SceneBody {
    var object: UUID
    /// Only visible ones, with meshes that suit the pose.
    var layers: [ModelLayer]
    /// Where layers have moved to. Those without an entry are where they were built.
    var moves: [UUID: simd_float4x4]
    /// The bones that points follow, and how each of them has moved. Nothing has to follow a bone at rest.
    var bones: [Int] = []
    var joints: [simd_float4x4] = []
}

extension SceneFrame {
    /// Everything that can be seen, in the order of the objects.
    var bodies: [SceneBody] {
        project.objects.filter(\.isVisible).map { object in
            var body = SceneBody(object: object.id, layers: object.layers.filter(\.isShown), moves: [:])
            if object.id == project.activeObjectID || project.objects.count == 1 {
                body.moves = layerTransforms
                if bones != nil || overlay.weightBone != nil {
                    body.bones = object.skeleton.bones.map(\.id)
                    body.joints = bones ?? body.bones.map { _ in .identity }
                }
            } else if let pose = objectPoses[object.id] {
                body.moves = project.alone(object).layerMatrices { pose(.layer($0)) }
                if object.hasRig {
                    body.bones = object.skeleton.bones.map(\.id)
                    body.joints = object.skeleton.skinMatrices { pose(.bone($0)) }
                    for index in body.layers.indices { body.layers[index].mesh = RigidParts.mesh(of: body.layers[index]) }
                }
            } else {
                // Layers of several objects can be on their way at once.
                body.moves = layerTransforms
            }
            if let move = objectTransforms[object.id] {
                for layer in body.layers { body.moves[layer.id] = move * (body.moves[layer.id] ?? .identity) }
            }
            return body
        }
    }
}
