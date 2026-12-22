import CoreGraphics
import simd

/// What a finger can take hold of on a bone.
nonisolated enum BonePart: Sendable {
    case whole, head, tail

    var ends: [Joint.End] {
        switch self {
        case .whole: [.head, .tail]
        case .head: [.head]
        case .tail: [.tail]
        }
    }
}

nonisolated struct BoneSelection: Equatable, Sendable {
    var bone: Int
    var part = BonePart.whole
}

nonisolated extension Skeleton {
    /// The bone under a finger. Close to one of its ends the joint is meant, otherwise the whole bone.
    func pick(at location: CGPoint, camera: OrbitCamera, size: CGSize, reach: CGFloat = 24) -> BoneSelection? {
        var best: (selection: BoneSelection, gap: CGFloat, depth: Float)?
        for bone in bones {
            guard let head = camera.project(bone.head, in: size), let tail = camera.project(bone.tail, in: size) else { continue }
            let along = CGPoint(x: tail.x - head.x, y: tail.y - head.y)
            let length = hypot(along.x, along.y)
            let t = length > 0.01
                ? min(max(((location.x - head.x) * along.x + (location.y - head.y) * along.y) / (length * length), 0), 1) : 0
            let gap = hypot(head.x + along.x * t - location.x, head.y + along.y * t - location.y)
            guard gap < reach else { continue }
            let depth = dot(simd_mix(bone.head, bone.tail, SIMD3(repeating: Float(t))) - camera.position, -camera.back)
            // Bones that overlap on screen: the one in front wins. At a shared joint the parent comes first.
            if let best, gap > best.gap + 3 || (gap > best.gap - 3 && depth > best.depth - 1e-3) { continue }
            let joint = min(18, length * 0.3)
            let part: BonePart = t * length < joint ? .head : (1 - t) * length < joint ? .tail : .whole
            best = (BoneSelection(bone: bone.id, part: part), gap, depth)
        }
        return best?.selection
    }

    /// The joint under a finger. Where bones meet, the end of the parent is returned.
    func pickJoint(at location: CGPoint, camera: OrbitCamera, size: CGSize, reach: CGFloat = 20) -> Joint? {
        var best: (joint: Joint, gap: CGFloat)?
        for end in [Joint.End.tail, .head] {
            for bone in bones {
                guard let place = camera.project(bone.position(end), in: size) else { continue }
                let gap = hypot(place.x - location.x, place.y - location.y)
                if gap < (best.map { $0.gap - 0.5 } ?? reach) { best = (Joint(bone: bone.id, end: end), gap) }
            }
        }
        return best?.joint
    }
}
