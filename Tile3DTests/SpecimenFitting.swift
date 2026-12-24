import Foundation
import simd
@testable import Tile3D

/// How well bones and tiles fit a model whose parts are known.
struct Fitting: Sendable {
    typealias Spot = Specimen.Spot
    typealias Place = SIMD3<Float>

    let skeleton: Skeleton
    /// How far joints are away from where they belong, as a share of the size of the model.
    var distances: [Spot: Float] = [:]
    var missing: [Spot] = []
    /// Bones that make no sense for this body.
    var extra: [String] = []
    /// Tiles that follow the wrong bone.
    var wrong: [Int] = []
    var tileCount = 0
    /// Things that are held or worn and follow more than one bone.
    var torn = 0

    var share: Float { Float(wrong.count) / Float(max(tileCount, 1)) }
    /// Joints that are missing count as far away.
    var error: Float {
        let count = distances.count + missing.count
        return count == 0 ? 0 : (distances.values.reduce(0, +) + Float(missing.count) * 0.25) / Float(count)
    }

    /// Finds bones and tiles for a body the way the app does.
    init?(_ specimen: Specimen, _ build: Specimen.Build) {
        let (mesh, owners) = specimen.mesh(build)
        guard let skeleton = Skeleton.fitted(specimen.kind, to: [mesh], pixel: Figure.pixel) else { return nil }
        self.init(specimen, mesh: mesh, owners: owners, skeleton: skeleton, faces: AutoWeights(skeleton: skeleton, style: .rigid, pixel: Figure.pixel).results(for: [mesh])[0].faces)
    }

    init(_ specimen: Specimen, mesh: Mesh, owners: [[Int]], skeleton: Skeleton, faces: [Int32]) {
        self.skeleton = skeleton
        tileCount = faces.count
        guard specimen.course.isEmpty else {
            measureChain(specimen, mesh, faces)
            return
        }
        measureJoints(specimen)
        extra = skeleton.bones.filter { bone in
            guard let role = bone.role else { return true }
            return specimen.without.contains(role) || specimen.hasOneArm && [.upperArm, .forearm].contains(role) && bone.name.hasSuffix(".R")
        }.map(\.name)
        let bones = Dictionary(uniqueKeysWithValues: skeleton.bones.map { (Int32($0.id), $0) })
        wrong = faces.indices.filter { face in
            !owners[face].contains { index in
                let box = specimen.boxes[index]
                return bones[faces[face]].map { fits($0, box) } ?? (box.part == .ground && faces[face] == Face.still)
            }
        }
        for (index, box) in specimen.boxes.enumerated() where box.isThing {
            // Only tiles that belong to nothing else tell whether it stays whole.
            let own = Set(faces.indices.filter { owners[$0] == [index] }.map { faces[$0] })
            if own.count > 1 { torn += 1 }
        }
    }

    // MARK: Tiles

    private func fits(_ bone: Bone, _ box: Specimen.Box) -> Bool {
        guard let role = bone.role else { return false }
        let isOnSide = bone.name.hasSuffix(box.side > 0 ? ".L" : ".R")
        let isLast = !skeleton.bones.contains { $0.parent == bone.id && [.forearm, .shin, .foot, .frontShin, .wingTip].contains($0.role) }
        return switch box.part {
        case .head: role == .head
        case .neck: [.neck, .head, .spine, .hips].contains(role)
        case .body: [.hips, .spine].contains(role)
        case .trunk: [.hips, .spine, .neck, .head].contains(role)
        case .arm: [.upperArm, .forearm].contains(role) && isOnSide
        case .hand: [.upperArm, .forearm].contains(role) && isOnSide && isLast
        case .shoulder: [.hips, .spine].contains(role) || role == .upperArm && isOnSide
        case .leg: [.thigh, .shin, .foot].contains(role) && isOnSide
        case .foot: [.thigh, .shin, .foot].contains(role) && isOnSide && (isLast || role == .shin || !box.isThing)
        case .foreleg: [.frontThigh, .frontShin].contains(role) && isOnSide
        case .wing: [.wing, .wingTip].contains(role) && isOnSide
        case .tail: role == .tail
        case .link: role == .link
        case .ground: false
        }
    }

    // MARK: Joints

    private func bone(_ roles: [BoneRole], _ side: String = "") -> Bone? {
        roles.lazy.compactMap { role in skeleton.bones.first { $0.role == role && $0.name.hasSuffix(side) } }.first
    }

    private mutating func measureJoints(_ specimen: Specimen) {
        for (spot, place) in specimen.joints {
            let sides: [(name: String, sign: Float)] = switch spot {
            case .neck, .tail, .tailTip: [("", 1)]
            case .shoulder, .hand: specimen.hasOneArm ? [(".L", 1)] : [(".L", 1), (".R", -1)]
            default: [(".L", 1), (".R", -1)]
            }
            var worst: Float = 0
            for side in sides {
                let found: Place? = switch spot {
                case .neck: bone([.head])?.head
                case .shoulder: bone([.upperArm, .wing], side.name)?.head
                case .hand: bone([.forearm, .wingTip, .upperArm, .wing], side.name)?.tail
                case .hip: bone([.thigh], side.name)?.head
                case .sole: bone([.foot], side.name)?.head ?? bone([.shin, .thigh], side.name)?.tail
                case .foreHip: bone([.frontThigh], side.name)?.head
                case .tail: skeleton.bones.first { $0.role == .tail }?.head
                case .tailTip: skeleton.bones.last { $0.role == .tail }?.tail
                }
                guard let found else {
                    worst = .infinity
                    continue
                }
                worst = max(worst, simd_distance(found / Figure.pixel, place * SIMD3(side.sign, 1, 1)))
            }
            if worst == .infinity { missing.append(spot) } else { distances[spot] = worst / specimen.size }
        }
    }

    // MARK: Chains

    private mutating func measureChain(_ specimen: Specimen, _ mesh: Mesh, _ faces: [Int32]) {
        let course = specimen.course, lengths = zip(course, course.dropFirst()).map { simd_distance($0, $1) }, whole = lengths.reduce(0, +)
        /// How far along the line a place is, and how far away from it.
        func project(_ place: Place) -> (along: Float, away: Float) {
            var best = (along: Float.zero, away: Float.infinity), start: Float = 0
            for (index, length) in lengths.enumerated() {
                let way = course[index + 1] - course[index], t = min(max(dot(place - course[index], way) / (length * length), 0), 1)
                let away = simd_distance(place, course[index] + way * t)
                if away < best.away { best = (start + t * length, away) }
                start += length
            }
            return best
        }
        let ends = skeleton.bones.map { (from: project($0.head / Figure.pixel), to: project($0.tail / Figure.pixel)) }
        guard let first = ends.first, let last = ends.last else {
            missing = [.neck]
            return
        }
        let joints = [first.from] + ends.map(\.to)
        distances[.neck] = joints.map(\.away).reduce(0, +) / Float(joints.count) / specimen.size
        // Which end comes first is a matter of taste for some, so only what is left out counts.
        let low = min(first.from.along, last.to.along), high = max(first.from.along, last.to.along)
        distances[.tail] = (low + whole - high) / specimen.size
        let order = Dictionary(uniqueKeysWithValues: skeleton.bones.enumerated().map { (Int32($1.id), $0) })
        wrong = faces.indices.filter { face in
            guard let index = order[faces[face]] else { return true }
            let place = project(mesh.center(of: face) / Figure.pixel).along, range = [ends[index].from.along, ends[index].to.along]
            return place < range.min()! - whole * 0.12 || place > range.max()! + whole * 0.12
        }
    }
}
