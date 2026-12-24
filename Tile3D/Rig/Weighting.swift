import Foundation

/// Keeps every part of the model attached to its bones without anybody asking for it.
nonisolated extension Project {
    /// How the model follows its bones. Blocks keep their shape unless someone wants them to bend.
    var weightStyle: WeightStyle { skeleton.weightStyle ?? (hasAnyWeights ? .smooth : .rigid) }

    private var hasAnyWeights: Bool { layers.contains { $0.mesh.vertices.contains(where: \.isWeighted) } }

    /// Whether weights stay the way they are. That is so once someone paints them, and in files from before the app
    /// took care of weights itself.
    var keepsWeights: Bool { skeleton.isPainted ?? (skeleton.weightStyle == nil && hasAnyWeights) }

    /// Whether some tile should follow a bone and does not yet, for example because it is new.
    var isMissingWeights: Bool {
        guard hasRig, skeleton.weightStyle != nil || !hasAnyWeights else { return false }
        let isRigid = weightStyle == .rigid, known = Set(skeleton.bones.map { Int32($0.id) })
        return layers.contains { layer in
            guard layer.ignoresBones != true else { return false }
            return isRigid ? layer.mesh.faces.contains { !known.contains($0.bone) && $0.bone != Face.still } : layer.mesh.vertices.contains { !$0.isWeighted && $0.bones.x != Face.still }
        }
    }

    /// The weights that every layer gets on its own.
    func solvedWeights() -> [AutoWeights.Result] {
        let solver = AutoWeights(skeleton: skeleton, style: weightStyle, pixel: 1 / Float(pixelsPerUnit))
        return solver.results(for: layers.map { $0.ignoresBones == true ? Mesh() : $0.mesh })
    }

    /// Takes over weights that were worked out for the layers as they were at that time.
    mutating func apply(_ results: [AutoWeights.Result], for solved: [ModelLayer], onlyMissing: Bool) {
        skeleton.weightStyle = weightStyle
        for (layer, result) in zip(solved, results) {
            guard let index = layerIndex(layer.id), layers[index].mesh.revision == layer.mesh.revision else { continue }
            if layer.ignoresBones == true { layers[index].mesh.removeWeights() } else { layers[index].mesh.apply(result, onlyMissing: onlyMissing) }
        }
    }

    /// Attaches what is new. Weights that were painted stay as they are.
    mutating func addMissingWeights() {
        guard isMissingWeights else { return }
        apply(solvedWeights(), for: layers, onlyMissing: keepsWeights)
    }
}

nonisolated extension Mesh {
    var hasWeights: Bool { faces.contains { $0.bone != -1 } || vertices.contains { $0.isWeighted || $0.bones.x == Face.still } }

    mutating func removeWeights() {
        guard hasWeights else { return }
        updateVertices(vertices.indices) { ($1.bones, $1.weights) = (SIMD4(repeating: -1), .zero) }
        updateFaces { $1.bone = -1 }
    }
}

nonisolated extension Face {
    /// Stands for tiles that follow no bone and stay where they are, such as the floor below a body.
    static let still: Int32 = -2
}

nonisolated extension Mesh {
    /// Everything that may follow a bone.
    var withoutStillTiles: Mesh {
        let still = faces.indices.filter { index in
            let face = faces[index]
            return face.bone == Face.still || face.bone < 0 && face.indices.allSatisfy { vertices[$0].bones.x == Face.still }
        }
        var result = self
        result.removeFaces(Set(still))
        return result
    }
}
