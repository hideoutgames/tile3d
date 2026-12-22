import Foundation
import simd

extension SceneFrame {
    /// Puts the other visible objects of the scene next to the one that is being edited, so that everything after this sees one list of layers.
    mutating func addOtherObjects() {
        if let move = objectTransforms[project.activeObjectID] {
            for layer in project.layers { layerTransforms[layer.id] = move * (layerTransforms[layer.id] ?? .identity) }
        }
        if !project.activeObject.isVisible { project.layers = [] }
        // Where two tiles share a place, the later one in the list shows, whichever object is active.
        let active = project.objectIndex(project.activeObjectID) ?? 0
        var below: [ModelLayer] = []
        for (index, object) in project.objects.enumerated() where object.isVisible && object.id != project.activeObjectID {
            let offset = (index + 1) * 100_000, pose = objectPoses[object.id]
            var moves: [UUID: simd_float4x4] = [:]
            if let pose {
                var alone = project
                alone.activate(object.id)
                moves = alone.layerMatrices { pose(.layer($0)) }
                if object.hasRig {
                    let rest = project.skeleton.bones.count
                    bones = (bones ?? Array(repeating: .identity, count: rest)) + object.skeleton.skinMatrices { pose(.bone($0)) }
                    project.skeleton.append(object.skeleton, movingIDsBy: offset)
                }
            }
            for var layer in object.layers where layer.isVisible {
                layer.mesh = MovedBones.mesh(of: layer, by: offset, isPosed: pose != nil)
                let own = moves[layer.id]
                if let move = objectTransforms[object.id] { layerTransforms[layer.id] = move * (own ?? .identity) } else { layerTransforms[layer.id] = own }
                if index < active { below.append(layer) } else { project.layers.append(layer) }
            }
        }
        project.layers.insert(contentsOf: below, at: 0)
    }
}

/// Meshes of other objects, with bone ids that do not collide with those of the active object. They only change with the mesh.
@MainActor
private enum MovedBones {
    private struct Key: Equatable { var revision: Revision, offset: Int, isPosed: Bool }
    private static var known: [UUID: (key: Key, mesh: Mesh)] = [:]

    static func mesh(of layer: ModelLayer, by offset: Int, isPosed: Bool) -> Mesh {
        guard layer.mesh.vertices.contains(where: \.isWeighted) || layer.mesh.hasRigidTiles else { return layer.mesh }
        let key = Key(revision: layer.mesh.revision, offset: offset, isPosed: isPosed)
        if let cached = known[layer.id], cached.key == key { return cached.mesh }
        if known.count > 400 { known = [:] }
        var mesh = isPosed ? RigidParts.mesh(of: layer) : layer.mesh
        mesh.edit { vertices, faces in
            for index in vertices.indices {
                for slot in 0..<4 where vertices[index].bones[slot] >= 0 { vertices[index].bones[slot] += Int32(offset) }
                // At rest, nothing has to follow a bone.
                if !isPosed { vertices[index].weights = .zero }
            }
            for index in faces.indices where faces[index].bone >= 0 { faces[index].bone = isPosed ? faces[index].bone + Int32(offset) : -1 }
        }
        known[layer.id] = (key, mesh)
        return mesh
    }
}
