import simd

/// Turns changes made in the space of the model into poses, which are relative to a parent.
nonisolated struct PoseSpace: Sendable {
    /// What the parent does to its children. Identity for whatever has no parent.
    var parent = simd_float4x4.identity
    /// The point a part turns around while the model is at rest.
    var pivot: SIMD3<Float>
    /// Where bones have taken a layer that follows them. The pivot has gone along, but poses are stored as if it had not.
    var carrier = simd_float4x4.identity

    /// A stored pose, measured from where the pivot is now.
    func held(_ pose: Pose) -> Pose { pose.turning(around: pivot, insteadOf: carrier.inverse.transform(point: pivot)) }
    /// The other way around.
    func stored(_ pose: Pose) -> Pose { pose.turning(around: carrier.inverse.transform(point: pivot), insteadOf: pivot) }

    func center(_ pose: Pose) -> SIMD3<Float> { parent.transform(point: pivot + pose.translation) }

    /// The directions of the part itself, which match the world axes at rest.
    func axes(_ pose: Pose) -> [SIMD3<Float>] {
        let rotation = parent.turn * pose.rotation
        return [.right, .up, .forward].map(rotation.act)
    }

    func moved(_ pose: Pose, by offset: SIMD3<Float>) -> Pose {
        var pose = pose
        pose.translation += parent.inverse.transform(direction: offset)
        return pose
    }

    func turned(_ pose: Pose, by turn: simd_quatf) -> Pose {
        var pose = pose
        let base = parent.turn
        pose.rotation = simd_normalize(base.inverse * turn * base * pose.rotation)
        return pose
    }

    func scaled(_ pose: Pose, by scale: SIMD3<Float>) -> Pose {
        var pose = pose
        pose.scale = simd_clamp(pose.scale * scale, SIMD3(repeating: 0.01), SIMD3(repeating: 100))
        return pose
    }

    func matrix(_ pose: Pose) -> simd_float4x4 {
        parent * simd_float4x4(translation: pivot + pose.translation, rotation: pose.rotation, scale: pose.scale)
            * simd_float4x4(translation: -pivot)
    }
}

nonisolated extension simd_float4x4 {
    /// The rotation without any scale.
    var turn: simd_quatf {
        let x = columns.0.xyz.normalizedOrZero
        let y = (columns.1.xyz - x * dot(x, columns.1.xyz)).normalizedOrZero
        guard x != .zero, y != .zero else { return simd_quatf(ix: 0, iy: 0, iz: 0, r: 1) }
        return simd_quatf(simd_float3x3(x, y, cross(x, y)))
    }
}

nonisolated extension simd_quatf {
    /// The shortest turn between two directions. Also works when they are opposite.
    init(turning from: SIMD3<Float>, to: SIMD3<Float>) {
        let a = from.normalizedOrZero, b = to.normalizedOrZero
        if a == .zero || b == .zero {
            self.init(ix: 0, iy: 0, iz: 0, r: 1)
        } else if dot(a, b) < -0.9999 {
            self.init(angle: .pi, axis: a.anyPerpendicular)
        } else {
            self.init(from: a, to: b)
        }
    }
}

nonisolated extension SIMD3 where Scalar == Float {
    var anyPerpendicular: SIMD3<Float> { cross(self, abs(y) < 0.9 ? .up : .right).normalizedOrZero }

    /// The part of this vector that points away from a line.
    func across(_ direction: SIMD3<Float>) -> SIMD3<Float> { self - direction * dot(self, direction) }
}

/// Bends a row of joints so that its end reaches a target.
nonisolated enum LimbSolver {
    /// Returns new places for the joints. The first one stays, and all distances are kept.
    /// `bend` tells which way a straight limb folds.
    static func solve(_ joints: [SIMD3<Float>], target: SIMD3<Float>, bend: SIMD3<Float>) -> [SIMD3<Float>] {
        guard joints.count > 1 else { return joints }
        let lengths = zip(joints, joints.dropFirst()).map { simd_distance($0, $1) }
        let total = lengths.reduce(0, +), root = joints[0]
        let distance = simd_distance(target, root)
        guard total > 1e-5, distance > total * 1e-4 else { return joints }
        let direction = (target - root) / distance

        guard lengths.count > 1, distance < total * 0.9999 else {
            return lengths.reduce(into: [root]) { $0.append($0.last! + direction * $1) }
        }

        // Swing the whole limb toward the target first, so that it keeps folding the same way.
        let swing = simd_quatf(turning: joints.last! - root, to: direction)
        var points = joints.map { root + swing.act($0 - root) }
        let hint = swing.act(bend).across(direction).normalizedOrZero
        let side = hint == .zero ? direction.anyPerpendicular : hint

        if lengths.count == 2 {
            let elbow = (points[1] - root).across(direction)
            let outward = simd_length(elbow) > total * 0.01 ? simd_normalize(elbow) : side
            let reach = max(distance, abs(lengths[0] - lengths[1]) * 1.0001)
            let along = (lengths[0] * lengths[0] - lengths[1] * lengths[1] + reach * reach) / (2 * reach)
            let height = max(lengths[0] * lengths[0] - along * along, 0).squareRoot()
            points[1] = root + direction * along + outward * height
            points[2] = root + direction * reach
            return points
        }

        for index in 1..<points.count - 1 where simd_length((points[index] - root).across(direction)) < total * 0.01 {
            points[index] += side * total * 0.1
        }
        let last = points.count - 1
        for _ in 0..<64 {
            points[last] = target
            for index in stride(from: last - 1, to: 0, by: -1) {
                points[index] = points[index + 1] + (points[index] - points[index + 1]).normalizedOrZero * lengths[index]
            }
            for index in 1...last {
                points[index] = points[index - 1] + (points[index] - points[index - 1]).normalizedOrZero * lengths[index - 1]
            }
            if simd_distance(points[last], target) < total * 1e-4 { break }
        }
        return points
    }
}

nonisolated extension Skeleton {
    /// The bones that follow when the end of this one is dragged, starting at the body.
    /// It stops where several bones meet, so pulling a hand never bends the back.
    func limb(endingAt id: Int) -> [Bone] {
        guard let end = bone(id) else { return [] }
        var limb = [end]
        while limb.count < 3, let parent = bone(limb[0].parent), next(after: parent) != nil { limb.insert(parent, at: 0) }
        return limb
    }

    /// The only bone that goes on where this one ends. One that sits somewhere beside it, like an eye on a head, does not.
    func next(after bone: Bone) -> Bone? {
        let children = children(of: bone.id)
        return children.count == 1 && simd_distance(children[0].head, bone.tail) < bone.length * 0.35 ? children[0] : nil
    }

    /// Which way a limb folds when it is straight. Knees go forward, elbows and the back legs of animals go back.
    private func bend(of limb: [Bone]) -> SIMD3<Float> {
        guard let first = limb.first, let last = limb.last else { return facing.forward }
        let line = (last.tail - first.head).normalizedOrZero
        if limb.count > 1 {
            let elbow = (limb[1].head - first.head).across(line)
            if simd_length(elbow) > simd_distance(last.tail, first.head) * 0.02 { return simd_normalize(elbow) }
        }
        switch first.role {
        case .thigh: return kind == .person ? facing.forward : -facing.forward
        case .frontThigh: return facing.forward
        case .upperArm, .wing: return -facing.forward
        default: break
        }
        let heights = bones.flatMap { [dot($0.head, facing.up), dot($0.tail, facing.up)] }
        let low = heights.min() ?? 0, high = heights.max() ?? 0
        let isLeg = dot(line, facing.up) < -0.5 && dot(last.tail, facing.up) < low + (high - low) * 0.2
        return isLeg ? facing.forward : -facing.forward
    }

    /// A foot sits at an angle to the leg. It keeps its direction while the leg moves.
    private func endsInFoot(_ limb: [Bone]) -> Bool {
        guard limb.count == 3 else { return false }
        let leg = (limb[1].tail - limb[1].head).normalizedOrZero, foot = (limb[2].tail - limb[2].head).normalizedOrZero
        return dot(leg, foot) < 0.75
    }

    /// Poses for a limb whose end is dragged to a place in the model. A foot keeps its direction, or takes the given one.
    func reach(_ id: Int, to target: SIMD3<Float>, turn: simd_quatf? = nil, from pose: (Int) -> Pose) -> [Int: Pose] {
        let limb = limb(endingAt: id)
        guard let first = limb.first else { return [:] }
        let matrices = skinMatrices(pose)
        func matrix(_ bone: Int?) -> simd_float4x4 { index(of: bone).map { matrices[$0] } ?? .identity }

        var joints = limb.map { matrix($0.id).transform(point: $0.head) }
        joints.append(matrix(id).transform(point: limb.last!.tail))
        var target = target
        let keepsFoot = endsInFoot(limb), footTurn = turn ?? matrix(id).turn
        if keepsFoot {
            target -= footTurn.act(matrix(id).turn.inverse.act(joints[3] - joints[2]))
            joints.removeLast()
        }
        let bend = matrix(first.parent).turn.act(bend(of: keepsFoot ? Array(limb.dropLast()) : limb))
        let solved = LimbSolver.solve(joints, target: target, bend: bend)

        var result: [Int: Pose] = [:]
        var parent = matrix(first.parent)
        for (index, bone) in limb.enumerated() {
            let space = PoseSpace(parent: parent, pivot: bone.head)
            var next = pose(bone.id)
            if index + 1 < solved.count {
                let end = index + 1 < limb.count ? limb[index + 1].head + pose(limb[index + 1].id).translation : bone.tail
                next = space.aimed(next, end, along: solved[index + 1] - solved[index])
            } else {
                next.rotation = simd_normalize(parent.turn.inverse * footTurn)
            }
            result[bone.id] = next
            parent = space.matrix(next)
        }
        return result
    }

    /// Poses for a limb whose knee or elbow is dragged. What is below stays as close to its place as it can.
    /// The bone is the one above the joint.
    func bend(_ id: Int, to target: SIMD3<Float>, from pose: (Int) -> Pose) -> [Int: Pose] {
        guard let upper = bone(id), let lower = children(of: id).first else { return [:] }
        let matrices = skinMatrices(pose)
        func matrix(_ bone: Int?) -> simd_float4x4 { index(of: bone).map { matrices[$0] } ?? .identity }
        let foot = children(of: lower.id).first
        let end = foot.map { matrix($0.id).transform(point: $0.head) } ?? matrix(lower.id).transform(point: lower.tail)

        let space = PoseSpace(parent: matrix(upper.parent), pivot: upper.head)
        let first = space.aimed(pose(id), lower.head + pose(lower.id).translation, along: target - space.center(pose(id)))
        let below = PoseSpace(parent: space.matrix(first), pivot: lower.head)
        let tip = foot.map { $0.head + pose($0.id).translation } ?? lower.tail
        let second = below.aimed(pose(lower.id), tip, along: end - below.center(pose(lower.id)))
        var result = [id: first, lower.id: second]
        if let foot {
            result[foot.id] = pose(foot.id)
            result[foot.id]!.rotation = simd_normalize(below.matrix(second).turn.inverse * matrix(foot.id).turn)
        }
        return result
    }
}

nonisolated extension PoseSpace {
    /// Turns a part so that a point of it lies in a direction, as seen from where the part turns.
    func aimed(_ pose: Pose, _ point: SIMD3<Float>, along direction: SIMD3<Float>) -> Pose {
        turned(pose, by: simd_quatf(turning: matrix(pose).transform(direction: point - pivot), to: direction))
    }
}

// MARK: Picking

nonisolated extension Mesh {
    /// The mesh the way it looks in a pose. Bones are named by their ids.
    func posed(_ bones: [Int32: simd_float4x4], layer: simd_float4x4) -> Mesh {
        var result = self
        result.updateVertices(vertices.indices) { _, vertex in
            var skin = simd_float4x4()
            var total: Float = 0
            for slot in 0..<4 {
                guard vertex.weights[slot] > 0, let bone = bones[vertex.bones[slot]] else { continue }
                skin += bone * vertex.weights[slot]
                total += vertex.weights[slot]
            }
            vertex.position = layer.transform(point: total > 0 ? skin.transform(point: vertex.position) : vertex.position)
        }
        return result
    }

    /// The bone that moves a spot on a face the most, or nil where the face follows no bone.
    func strongestBone(at point: SIMD3<Float>, on face: Int) -> Int? {
        var best: (inside: Float, corners: [(vertex: Int, share: Float)])?
        for triangle in faces[face].triangles {
            let corners = [triangle.0, triangle.1, triangle.2].map { faces[face][$0] }
            let a = position(corners[0]), b = position(corners[1]), c = position(corners[2])
            let normal = cross(b - a, c - a)
            let area = dot(normal, normal)
            guard area > 0 else { continue }
            let u = dot(cross(c - b, point - b), normal) / area, v = dot(cross(a - c, point - c), normal) / area
            let shares = [u, v, 1 - u - v]
            // For a quad, take the triangle that contains the point.
            if best == nil || shares.min()! > best!.inside { best = (shares.min()!, Array(zip(corners, shares)).map { ($0, max($1, 0)) }) }
        }
        var influence: [Int32: Float] = [:]
        for corner in best?.corners ?? [] {
            let vertex = vertices[corner.vertex]
            for slot in 0..<4 where vertex.bones[slot] >= 0 && vertex.weights[slot] > 0 {
                influence[vertex.bones[slot], default: 0] += vertex.weights[slot] * corner.share
            }
        }
        return influence.max { ($0.value, $1.key) < ($1.value, $0.key) }.map { Int($0.key) }
    }
}

nonisolated extension Pose {
    /// The same movement with another pivot.
    func turning(around pivot: SIMD3<Float>, insteadOf old: SIMD3<Float>) -> Pose {
        guard pivot != old else { return self }
        var result = self
        result.translation += rotation.act(scale * (pivot - old)) - (pivot - old)
        return result
    }
}

nonisolated extension ModelLayer {
    /// Moves the point the layer turns around without changing how a pose looks.
    func pose(_ pose: Pose, afterMovingPivotTo pivot: SIMD3<Float>) -> Pose { pose.turning(around: pivot, insteadOf: pivotPoint) }
}
