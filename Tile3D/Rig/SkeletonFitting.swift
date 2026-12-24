import Foundation
import simd

/// The ready made skeletons.
nonisolated enum SkeletonKind: String, CaseIterable, Identifiable, Sendable {
    case person, animal, bird, chain
    /// One bone that moves everything.
    case object

    var id: Self { self }
}

nonisolated extension Skeleton {
    /// A ready made skeleton with its joints where the model has them. Limbs that the model does not have are left out.
    /// Returns nil for an empty model.
    static func fitted(_ kind: SkeletonKind, to meshes: [Mesh], pixel: Float, facing: Facing? = nil) -> Skeleton? {
        guard let shape = facing.map({ ModelShape(meshes, facing: $0) }) ?? ModelShape.standing(meshes, as: kind) else { return nil }
        var fitter = SkeletonFitter(shape, kind, pixel: pixel)
        if facing == nil, fitter.looksBack, let other = shape.next?.next { fitter = SkeletonFitter(other, kind, pixel: pixel) }
        return fitter.fit()
    }
}

/// Looks for the parts of a body in a model and places joints between them.
nonisolated struct SkeletonFitter {
    private typealias Place = SIMD3<Float>
    private typealias Box = ModelShape.Box

    private let kind: SkeletonKind
    private let shape: ModelShape
    private let scan: BodyScan
    private let trunk: BodyScan.Trunk?
    /// The size of a sheet pixel in space.
    private let pixel: Float
    private var skeleton = Skeleton()

    fileprivate init(_ shape: ModelShape, _ kind: SkeletonKind, pixel: Float) {
        (self.shape, self.kind, self.pixel) = (shape, kind, pixel)
        scan = BodyScan(shape.grid)
        trunk = kind == .animal ? scan.trunk() : nil
        skeleton.facing = shape.facing
        skeleton.center = shape.center
    }

    fileprivate var looksBack: Bool {
        switch kind {
        case .person: scan.hasToesBehind
        case .animal: trunk.map(scan.hasHeadBehind) ?? false
        case .bird: scan.leansBack
        case .chain, .object: false
        }
    }

    fileprivate mutating func fit() -> Skeleton {
        // Something that lies flat on the ground is no body.
        let isFlat = shape.box.size.y < shape.box.size.max() * 0.02
        switch kind {
        case .person where !isFlat: addPerson()
        case .animal where !isFlat: addAnimal()
        case .bird where !isFlat: addBird()
        case .chain: addChain()
        default: addObject()
        }
        // Nothing stays without a bone.
        if skeleton.isEmpty { addObject() }
        return skeleton
    }

    private mutating func addObject() {
        add("Body", .hips, nil, Place(0, 0, shape.box.center.z), Place(0, max(shape.box.max.y, pixel), shape.box.center.z))
    }

    // MARK: Building

    @discardableResult
    private mutating func add(_ name: String, _ role: BoneRole, _ parent: Int?, _ head: Place, _ tail: Place) -> Int {
        let start = tidy(head), end = tidy(tail)
        // Very small parts could end right where they begin.
        return skeleton.add(name: name, role: role, parent: parent, head: start, tail: simd_distance(start, end) < pixel / 4 ? start + .up * pixel / 2 : end)
    }

    /// Joints land on half pixels, except across the model, where both sides have to match.
    private func tidy(_ place: Place) -> Place {
        let point = shape.place(place)
        // The pixels of a model that stands at an angle are not those of the scene.
        guard let across = shape.facing.mirrorAxis else { return point }
        var result = point.snapped(to: pixel / 2)
        result[across] = point[across]
        return result
    }

    /// Adds a limb on both sides, from its joints on the left side. The names are for its bones in order. One with a single bone takes `whole`.
    private mutating func addPair(
        _ joints: [Place], whole: String, names: [String], roles: [BoneRole], parent: Int, isLeft: Bool = true, isRight: Bool = true
    ) {
        for (side, sign, isThere) in [("L", Float(1), isLeft), ("R", -1, isRight)] where isThere {
            var parent = parent
            let flip = Place(sign, 1, 1)
            for index in 0..<joints.count - 1 {
                let name = joints.count == 2 ? whole : names[index]
                parent = add("\(name).\(side)", roles[index], parent, joints[index] * flip, joints[index + 1] * flip)
            }
        }
    }

    /// Adds the joint in the middle of a limb, if its tiles let it bend there.
    private func bent(_ from: Place, _ to: Place, along axis: Int, in box: Box) -> [Place] {
        guard let bend = scan.joint(axis, from: from[axis], to: to[axis], in: box) else { return [from, to] }
        return [from, simd_mix(from, to, Place(repeating: (bend - from[axis]) / (to[axis] - from[axis]))), to]
    }

    private func seam(_ axis: Int, near value: Float, within reach: Float) -> Float { scan.seam(axis, near: value, within: reach) ?? value }

    // MARK: Person

    private mutating func addPerson() {
        let ground = scan.ground, high = scan.top, leg = scan.legs(usual: 0.38, mayWearRobe: true).first
        let legsTop = leg.map { $0.top ?? crotch() }, low = legsTop ?? ground, stand = leg?.box(below: low)
        let (neck, shoulder) = neckAndShoulder(above: low, legs: stand)
        let hipsY = legsTop ?? ground + (neck - ground) * 0.3
        // In the middle of the body, where it begins and where it ends.
        let half = shoulder?.place ?? .infinity, z = scan.center(from: hipsY, to: hipsY + scan.height * 0.05, within: half).z, neckZ = scan.center(from: neck - scan.height * 0.05, to: neck, within: half).z
        let body = scan.box(scan.places { $0.y > low && $0.y < neck && abs($0.x) < half }) ?? shape.box

        let waist = scan.joint(1, from: hipsY, to: neck, at: 0.28, in: body) ?? hipsY + (neck - hipsY) * 0.24
        let hips = add("Hips", .hips, nil, Place(0, hipsY, z), Place(0, waist, z))
        let spine = add("Spine", .spine, hips, Place(0, waist, z), Place(0, neck, neckZ))
        add("Head", .head, spine, Place(0, neck, neckZ), Place(0, max(high, neck + pixel), scan.center(from: neck, to: high).z))
        if let shoulder {
            addSides(beyond: shoulder, from: low, to: neck, legs: stand?.max.x ?? 0, axes: [1, 0, 2], whole: "Arm", names: ["Upper Arm", "Forearm"], roles: [.upperArm, .forearm], parent: spine)
        }
        if let leg, let legsTop { addLeg(leg, below: legsTop, whole: "Leg", names: ["Thigh", "Shin", "Foot"], roles: [.thigh, .shin, .foot], parent: hips) }
    }

    /// Where legs end that are one with the body and do not tell.
    private func crotch() -> Float {
        if let best = scan.cut(scan.layers(1), from: scan.ground, to: scan.top, usual: 0.4, spread: 0.15), best.score > 0.2 { return best.place }
        return seam(1, near: scan.ground + scan.height * 0.4, within: scan.height * 0.1)
    }

    private func neckAndShoulder(above low: Float, legs: Box?) -> (neck: Float, shoulder: BodyScan.Shoulder?) {
        let (neck, shoulder) = scan.neckAndShoulder(above: low, legs: legs), room = scan.top - low
        return (neck ?? seam(1, near: low + room * 0.6, within: room * 0.15), shoulder)
    }

    /// Arms or wings on both sides.
    private mutating func addSides(beyond shoulder: BodyScan.Shoulder, from low: Float, to high: Float, legs: Float, axes: [Int], whole: String, names: [String], roles: [BoneRole], parent: Int) {
        func limb(isLeft: Bool, isAlone: Bool) -> BodyScan.Limb? {
            let places = scan.side(beyond: shoulder, from: low, to: high, isLeft: isLeft, isAlone: isAlone, legs: legs)
            let sign: Float = isLeft ? 1 : -1, reach = scan.height * 0.04, shoulder = shoulder.place
            let near = scan.box(places.filter { place in
                let center = scan.center(place), size = scan.size(place)
                guard abs(center.x) - size.x / 2 < shoulder + reach, center.y > low, center.y < high else { return false }
                return scan.grid.place(at: Place(sign * (shoulder - reach / 4), center.y, center.z)).map(scan.grid.isSolid) ?? false
            })
            let contact = near.flatMap { Box([Place(sign * shoulder, $0.min.y, $0.min.z), Place(sign * shoulder, $0.max.y, $0.max.z)]) }
            let start = Place(sign * (shoulder + reach), high - (high - low) * 0.15, scan.center(from: low, to: high, within: shoulder).z)
            guard let limb = scan.limb(places, contact: contact, start: start, axes: axes), limb.box.size.max() > scan.height * 0.1 else { return nil }
            return limb
        }
        var left = limb(isLeft: true, isAlone: false), right = limb(isLeft: false, isAlone: false)
        if left == nil, right == nil { (left, right) = (limb(isLeft: true, isAlone: true), limb(isLeft: false, isAlone: true)) }
        // The simpler side shows the arm. The other one may hold something.
        guard let best = [left, right].compactMap(\.self).min(by: { $0.box.size.sum() < $1.box.size.sum() }) else { return }
        let flip = Place(best.joint.x > 0 ? 1 : -1, 1, 1)
        addPair(bent(best.joint, best.tip, along: best.axis, in: best.box).map { $0 * flip }, whole: whole, names: names, roles: roles, parent: parent, isLeft: left != nil, isRight: right != nil)
    }

    /// A leg on both sides, with a foot when it reaches forward and somebody has one.
    private mutating func addLeg(_ leg: BodyScan.Leg, below top: Float, whole: String, names: [String], roles: [BoneRole], parent: Int) {
        guard let upper = leg.box(below: top), let ground = leg.layers.first?.start, top - ground > scan.height * 0.03 else { return }
        let x = upper.center.x, z = upper.center.z, limit = upper.max.z + max(upper.size.z * 0.12, scan.height * 0.012)
        let toes = roles.contains(.foot) ? leg.layers.prefix { $0.box.map { $0.max.z > limit } ?? false } : []
        var low = ground, foot: [Place] = [], names = names, roles = roles
        if let last = toes.last, last.end - ground < (top - ground) * 0.5 {
            low = last.end
            foot = [Place(x, ground + (low - ground) * 0.35, toes.map { $0.box!.max.z }.max()!)]
        }
        let area = Box([Place(upper.min.x, low, upper.min.z), Place(upper.max.x, top, upper.max.z)])!
        let joints = bent(Place(x, top, z), Place(x, low, z), along: 1, in: area)
        if joints.count == 2, !foot.isEmpty { (names, roles) = (["Leg", "Foot"], [.thigh, .foot]) }
        addPair(joints + foot, whole: whole, names: names, roles: roles, parent: parent)
    }

    // MARK: Animal

    private mutating func addAnimal() {
        guard let trunk else { return }
        let y = trunk.box.min.y + trunk.box.size.y * 0.55, start = trunk.back?.box.center.z ?? trunk.box.min.z + trunk.box.size.z * 0.15
        let end = max(trunk.front?.box.center.z ?? trunk.box.max.z - trunk.box.size.z * 0.15, start + pixel)
        let hips: Int, shoulders: Int
        if let waist = scan.joint(2, from: trunk.box.min.z, to: trunk.box.max.z, in: trunk.box) {
            hips = add("Hips", .hips, nil, Place(0, y, min(start, waist - pixel)), Place(0, y, waist))
            shoulders = add("Spine", .spine, hips, Place(0, y, waist), Place(0, y, max(end, waist + pixel)))
        } else {
            hips = add("Body", .hips, nil, Place(0, y, start), Place(0, y, end))
            shoulders = hips
        }
        if let head = scan.head(on: trunk) {
            var parent = shoulders
            if let neck = head.neck { parent = add("Neck", .neck, parent, neck, head.joint) }
            add("Head", .head, parent, head.joint, head.tip)
        }
        addTail(scan.tail(behind: trunk), parent: hips)
        if let leg = trunk.front { addPair(bent(leg.hip, leg.sole, along: 1, in: leg.box), whole: "Front Leg", names: ["Front Leg", "Front Shin"], roles: [.frontThigh, .frontShin], parent: shoulders) }
        if let leg = trunk.back { addPair(bent(leg.hip, leg.sole, along: 1, in: leg.box), whole: "Back Leg", names: ["Back Leg", "Back Shin"], roles: [.thigh, .shin], parent: hips) }
    }

    private mutating func addTail(_ tail: BodyScan.Limb?, parent: Int) {
        guard let tail else { return }
        var parent = parent
        let joints = bent(tail.joint * Place(0, 1, 1), tail.tip * Place(0, 1, 1), along: tail.axis, in: tail.box)
        for (index, (from, to)) in zip(joints, joints.dropFirst()).enumerated() {
            parent = add(index == 0 ? "Tail" : "Tail \(index + 1)", .tail, parent, from, to)
        }
    }

    // MARK: Bird

    private mutating func addBird() {
        let leg = scan.legs(usual: 0.25).first, low = leg?.top ?? scan.ground, stand = leg?.box(below: low)
        let (neck, shoulder) = neckAndShoulder(above: low, legs: nil)
        let trunk = scan.trunk(from: low, to: neck, within: shoulder?.place ?? .infinity, around: stand?.center.z)
        let z = trunk.box.center.z, body = add("Body", .hips, nil, Place(0, low + (neck - low) * 0.3, z), Place(0, neck, z))
        if let head = scan.head(on: trunk) {
            let joint = head.neck ?? head.joint
            add("Head", .head, body, joint, Place(0, max(head.top, joint.y + pixel), scan.center(from: neck, to: head.top, within: trunk.box.max.x).z))
        }
        if let shoulder { addSides(beyond: shoulder, from: low, to: neck, legs: 0, axes: [1, 0], whole: "Wing", names: ["Wing", "Wing Tip"], roles: [.wing, .wingTip], parent: body) }
        addTail(scan.tail(behind: trunk), parent: body)
        if let leg, leg.top != nil { addLeg(leg, below: low, whole: "Leg", names: ["Leg", "Shin"], roles: [.thigh, .shin], parent: body) }
    }

    // MARK: Chain

    private mutating func addChain() {
        var joints = Centerline(scan.grid).map { startsFirst($0) ? $0.joints(atMost: 6) : $0.joints(atMost: 6).reversed() } ?? straightJoints
        // Things that run through the middle stay there.
        for index in joints.indices where abs(joints[index].x) < shape.box.size.max() * 0.02 && shape.symmetry > 0.8 { joints[index].x = 0 }
        var parent: Int?
        for (index, (from, to)) in zip(joints, joints.dropFirst()).enumerated() {
            parent = add(index == 0 ? "Link" : "Link \(index + 1)", .link, parent, from, to)
        }
    }

    /// Whether a line begins where the chain does. Chains hang from their thicker end, and trees stand on the ground.
    private func startsFirst(_ line: Centerline) -> Bool {
        let way = line.stops.last!.place - line.stops[0].place, size = simd_abs(way), axis = size.y >= size.max() * 0.99 ? 1 : size.z >= size.x ? 2 : 0
        let first = line.width(atStart: true), last = line.width(atStart: false), (low, high) = way[axis] > 0 ? (first, last) : (last, first)
        let startsHigh = axis == 2 ? high >= low * 0.8 : high > low * 1.3 && (axis == 0 || high < low * 2.5)
        return startsHigh == (way[axis] < 0)
    }

    /// For models that no line leads through.
    private var straightJoints: [Place] {
        let size = shape.box.size, axis = size.y >= max(size.x, size.z) ? 1 : size.z >= size.x ? 2 : 0
        let low = shape.box.min[axis], length = size[axis], count = 4
        let joints = (0...count).map { index -> Place in
            var place = shape.box.center
            place[axis] = low + length * Float(index) / Float(count)
            return place
        }
        return axis == 2 ? joints.reversed() : joints
    }
}
