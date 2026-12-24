import Foundation
import Synchronization
import simd

nonisolated extension Skeleton {
    /// The bone with a role, on one side for limbs.
    func bone(_ role: BoneRole, isLeft: Bool? = nil) -> Bone? {
        bones.first { bone in
            guard bone.role == role else { return false }
            guard let isLeft else { return true }
            let place = (bone.head + bone.tail) / 2
            return (dot(place - mirrored(place), facing.side) > 0) == isLeft
        }
    }

    /// What kind of body the bones make up.
    var kind: SkeletonKind {
        let roles = Set(bones.compactMap(\.role))
        if roles.contains(.frontThigh) { return .animal }
        // Somebody with arms and wings is an angel.
        if roles.contains(.upperArm) { return .person }
        if roles.contains(.wing) { return .bird }
        // Limbs that nobody has found, or that a model does not have. How the body lies still tells what it is.
        guard let trunk = bone(.hips) ?? bone(.spine), roles.contains(.head) || roles.contains(.thigh) || roles.isSuperset(of: [.hips, .spine]) else {
            if roles.contains(.thigh) { return .person }
            return roles.isDisjoint(with: [.link, .tail]) ? .object : .chain
        }
        let along = (bones.last { $0.role == .spine } ?? trunk).tail - trunk.head
        if abs(dot(along, facing.up)) < abs(dot(along, facing.forward)) { return .animal }
        return roles.contains(.spine) ? .person : .bird
    }

    /// The skeleton with everything that ready made motion goes by. Bones that were placed or renamed by hand, or come from another app, get
    /// their roles from their names. Where names say nothing, the shape of the skeleton does.
    var withRoles: Skeleton { RoleFinder.result(for: self) }
}

/// Finds out what the bones of any skeleton are for.
private nonisolated struct RoleFinder {
    private var skeleton: Skeleton
    private let names: [Int: BoneName]
    private var roles: [Int: BoneRole] = [:]
    /// The distance between the outermost joints.
    private let size: Float

    private static let legs: Set<BoneRole> = [.thigh, .shin, .foot, .frontThigh, .frontShin]
    private static let limbs = legs.union([.upperArm, .forearm, .wing, .wingTip])

    /// The canvas asks for the same skeleton with every image.
    private static let known = Mutex<[(skeleton: Skeleton, result: Skeleton)]>([])

    static func result(for skeleton: Skeleton) -> Skeleton {
        if let known = known.withLock({ $0.first { $0.skeleton == skeleton }?.result }) { return known }
        var finder = RoleFinder(skeleton)
        finder.find()
        let result = finder.skeleton
        known.withLock { $0 = [(skeleton, result)] + $0.prefix(7) }
        return result
    }

    private init(_ skeleton: Skeleton) {
        self.skeleton = skeleton
        names = Dictionary(uniqueKeysWithValues: skeleton.bones.map { ($0.id, BoneName($0.name)) })
        size = max(skeleton.size, 1e-4)
    }

    private mutating func find() {
        // Ready made skeletons know their roles and their front, unless somebody has given a bone another name since.
        let isReadyMade = skeleton.bones.contains { $0.role != nil }
        for bone in skeleton.bones { if let role = bone.role, names[bone.id]!.fits(role) { roles[bone.id] = role } }
        guard roles.count < skeleton.bones.count else { return }
        nameLimbs()
        nameTrunk()
        if !isReadyMade {
            findFront()
            divideLegs()
            if Self.legs.isDisjoint(with: roles.values) { nameByShape() }
            nameTorso()
        }
        for bone in skeleton.bones { skeleton.update(bone.id) { $0.role = roles[bone.id] } }
    }

    // MARK: Names

    /// The closest limb that a bone hangs from.
    private func limb(above id: Int) -> BoneRole? { skeleton.path(toRootFrom: id).dropFirst().lazy.compactMap { roles[$0] }.first(where: Self.limbs.contains) }

    private func carries(_ id: Int, _ isPart: (BoneName) -> Bool) -> Bool { skeleton.descendants(of: id).contains { isPart(names[$0]!) } }

    /// Parents come first, so what hangs from an upper part is the lower one, no matter what it is called. Some apps call the upper part of a
    /// leg just that, and the lower one the leg.
    private mutating func nameLimbs() {
        for bone in skeleton.bones where roles[bone.id] == nil {
            let name = names[bone.id]!, above = limb(above: bone.id)
            switch name.part {
            case .leg, .thigh, .shin, .foot,
                 .hips where name.isLeft != nil:
                // Some apps cut the bones of a limb in two. The second half follows the first one.
                if above != nil, name.part == .leg, carries(bone.id, { $0.part == .shin }) { continue }
                switch above {
                case .thigh where name.part != .thigh: roles[bone.id] = name.part == .foot ? .foot : .shin
                case .frontThigh where name.part != .thigh: roles[bone.id] = name.part == .foot ? .foot : .frontShin
                case .shin where name.part != .shin, .frontShin where name.part != .shin, .foot: roles[bone.id] = .foot
                case .thigh, .frontThigh, .shin, .frontShin: break
                default:
                    // Something that only leads to the leg, or a foot without one.
                    if name.part == .foot || name.part != .thigh && carries(bone.id, { $0.part == .thigh || name.part == .hips && $0.part == .leg }) { continue }
                    roles[bone.id] = name.isFront == true ? .frontThigh : .thigh
                }
            case .shoulder where name.isLeft != nil && above == nil && !carries(bone.id) { [.arm, .leg, .thigh].contains($0.part) }: roles[bone.id] = .upperArm
            case .arm where above == .upperArm && carries(bone.id) { $0.part == .forearm }: break
            case .arm, .forearm: roles[bone.id] = above == .upperArm ? .forearm : above == .forearm ? nil : .upperArm
            case .wing: roles[bone.id] = above == .wing ? .wingTip : above == .wingTip ? nil : .wing
            default: break
            }
        }
    }

    private mutating func nameTrunk() {
        for bone in skeleton.bones where roles[bone.id] == nil {
            let name = names[bone.id]!, above = Set(skeleton.path(toRootFrom: bone.id).dropFirst().compactMap { roles[$0] })
            switch name.part {
            case .hips where name.isLeft == nil, .body: if above.isDisjoint(with: [.hips, .head]) { roles[bone.id] = .hips } else if name.part == .body { roles[bone.id] = .spine }
            case .spine: if above.isDisjoint(with: [.neck, .head]) { roles[bone.id] = .spine }
            case .neck: if !above.contains(.head) { roles[bone.id] = .neck }
            case .head: if !above.contains(.head) { roles[bone.id] = .head }
            case .tail: roles[bone.id] = .tail
            case .link: roles[bone.id] = .link
            default: break
            }
        }
        dropMisplaced()
        divideSpine()
    }

    /// Some apps call all bones from the hips to the head the spine.
    private mutating func divideSpine() {
        let found = Set(roles.values), up = skeleton.facing.up
        let arms = skeleton.bones.filter { roles[$0.id] == .upperArm }.map { dot($0.head, up) }, row = skeleton.bones.filter { [.spine, .neck].contains(roles[$0.id]) }
        if !found.contains(.head), row.count > 1, let last = row.last, let arm = arms.max(), dot(last.head, up) > arm - size * 0.02 {
            roles[last.id] = .head
            if !found.contains(.neck), row.count > 2 { roles[row[row.count - 2].id] = dot(row[row.count - 2].head, up) > arm - size * 0.02 ? .neck : .spine }
        }
        if !found.contains(.hips), row.count(where: { roles[$0.id] == .spine }) > 1, skeleton.descendants(of: row[0].id).contains(where: { roles[$0] == .thigh }) {
            roles[row[0].id] = .hips
        }
    }

    /// Whoever turns a head must not turn everything that hangs from it, which happens when somebody began to build there.
    private mutating func dropMisplaced() {
        for bone in skeleton.bones where [.neck, .head, .tail].contains(roles[bone.id]) {
            if skeleton.descendants(of: bone.id).contains(where: { roles[$0].map { Self.limbs.contains($0) || $0 == .hips } ?? false }) { roles[bone.id] = nil }
        }
    }

    /// Arms and heads hang from the upper body, which does most of the acting. In a person with a single bone for the body, that is the one.
    private mutating func nameTorso() {
        guard !roles.values.contains(where: { [.spine, .frontThigh, .wing].contains($0) }),
              let top = skeleton.bones.first(where: { roles[$0.id] == .upperArm }) ?? skeleton.bones.first(where: { [.neck, .head].contains(roles[$0.id]) }),
              let torso = skeleton.path(toRootFrom: top.id).dropFirst().first(where: { names[$0]!.part != .shoulder && names[$0]!.isLeft == nil }).flatMap(skeleton.bone) else { return }
        let along = torso.tail - torso.head
        guard roles.values.contains(.upperArm) || abs(dot(along, skeleton.facing.up)) >= abs(dot(along, skeleton.facing.forward)) else { return }
        roles[torso.id] = .spine
    }

    // MARK: Places

    /// A place seen from the front of the model: to its left, up and forward.
    private func place(_ point: SIMD3<Float>) -> SIMD3<Float> {
        let facing = skeleton.facing
        return SIMD3(dot(point, facing.side) - (skeleton.center ?? 0), dot(point, facing.up), dot(point, facing.forward))
    }

    private func middle(_ bones: [Bone]) -> SIMD3<Float>? {
        bones.isEmpty ? nil : bones.reduce(.zero) { $0 + ($1.head + $1.tail) / 2 } / Float(bones.count)
    }

    /// Left and right tell where the front is. Models from other apps may look anywhere.
    private mutating func findFront() {
        let sides = [true, false].map { isLeft in middle(skeleton.bones.filter { names[$0.id]!.isLeft == isLeft }) }
        guard let left = sides[0], let right = sides[1] else { return seeFront() }
        let up = skeleton.facing.up, across = (left - right).across(up)
        guard simd_length(across) > size * 0.03 else { return seeFront() }
        let ahead = simd_normalize(cross(across, up))
        let known = [skeleton.facing, skeleton.facing.next, skeleton.facing.next.next, skeleton.facing.next.next.next].max { dot($0.forward, ahead) < dot($1.forward, ahead) }!
        // A pose is never quite the same on both sides, so the usual directions come first.
        let facing = dot(known.forward, ahead) > 0.9 ? known : Facing(forward: ahead, up: up)
        guard skeleton.center == nil || facing != skeleton.facing else { return }
        skeleton.facing = facing
        let trunk = skeleton.bones.filter { [.hips, .spine, .neck, .head].contains(roles[$0.id]) }
        skeleton.center = dot(trunk.isEmpty ? (left + right) / 2 : trunk.reduce(.zero) { $0 + $1.head } / Float(trunk.count), skeleton.facing.side)
    }

    private mutating func seeFront() {
        let layout = Layout.best(for: skeleton, size: size)
        (skeleton.facing, skeleton.center) = (layout.facing, layout.center)
        // The head is in front, or the tail behind.
        let trunk = skeleton.bones.filter { [.hips, .spine].contains(roles[$0.id]) }, head = skeleton.bones.filter { roles[$0.id] == .head }
        let legs = skeleton.bones.filter { [.thigh, .frontThigh].contains(roles[$0.id]) }
        guard let body = middle(legs) ?? middle(trunk) else { return }
        let ahead = middle(head).map { place($0).z - place(body).z } ?? skeleton.bones.last { roles[$0.id] == .tail }.map { place(body).z - place($0.tail).z } ?? 0
        if ahead < -size * 0.1 { turnAround() }
    }

    private mutating func turnAround() {
        skeleton.facing = skeleton.facing.next.next
        skeleton.center = skeleton.center.map { -$0 }
    }

    /// Four legs with the same name have two in front. In some apps, the front legs of an animal are arms that stand on the ground.
    private mutating func divideLegs() {
        guard !roles.values.contains(.frontThigh) else { return }
        let legs = skeleton.bones.filter { roles[$0.id] == .thigh }.sorted { place($0.head).z < place($1.head).z }
        guard let first = legs.first, let last = legs.last else { return }
        if legs.count > 2, place(last.head).z - place(first.head).z > size * 0.12 {
            let border = (place(last.head).z + place(first.head).z) / 2
            for leg in legs where place(leg.head).z > border { makeFrontLeg(leg.id) }
            return
        }
        let arms = skeleton.bones.filter { roles[$0.id] == .upperArm }, heights = skeleton.bones.flatMap { [place($0.head).y, place($0.tail).y] }
        guard let hips = middle(legs).map(place), let shoulders = middle(arms).map(place), let low = heights.min(), let high = heights.max() else { return }
        let hands = arms.compactMap { arm in ([arm.id] + skeleton.descendants(of: arm.id)).compactMap { skeleton.bone($0) }.map { place($0.tail).y }.min() }
        let stands = hands.allSatisfy { $0 < low + (high - low) * 0.15 }, ahead = shoulders.z - hips.z
        if stands, abs(ahead) > size * 0.2, abs(ahead) > abs(shoulders.y - hips.y) { arms.forEach { makeFrontLeg($0.id) } }
    }

    private mutating func makeFrontLeg(_ id: Int) {
        roles[id] = .frontThigh
        for below in skeleton.descendants(of: id) { if [.shin, .forearm].contains(roles[below]) { roles[below] = .frontShin } }
    }

    // MARK: Shape

    /// Legs come in pairs and reach the ground, and what is left in the middle is the body, a head or a tail.
    private mutating func nameByShape() {
        let layout = Layout.best(for: skeleton, size: size)
        (skeleton.facing, skeleton.center) = (layout.facing, layout.center)
        let limbs = layout.limbs.filter { limb in limb.pairs.allSatisfy { roles[$0.left] == nil && !names[$0.left]!.isOther } }
        let legs = limbs.filter { $0.end.y < layout.low + layout.height * 0.15 && $0.start.y - $0.end.y > simd_distance($0.start, $0.end) * 0.6 }
            .sorted { $0.start.z + $0.end.z < $1.start.z + $1.end.z }
        // Arms and wings begin above the legs. A thing on wheels has no arms.
        let border = legs.first?.start.y ?? layout.low + layout.height * 0.45
        let others = limbs.filter { limb in limb.start.y > border - size * 0.02 && !legs.contains { $0.pairs[0].left == limb.pairs[0].left } }.sorted { $0.length > $1.length }
        guard !legs.isEmpty || !others.isEmpty else {
            // Bones in a single row that begin where the one before ends.
            let row = skeleton.bones
            if roles.isEmpty, row.count > 2, zip(row, row.dropFirst()).allSatisfy({ $1.parent == $0.id && simd_distance($0.tail, $1.head) < size * 0.02 }) {
                for bone in row { roles[bone.id] = .link }
            }
            return
        }
        let trunk = trunk(of: legs + others), ends = branches(of: trunk, in: layout)
        if let hind = legs.first, let front = legs.last, front.start.z - hind.start.z > size * 0.12 {
            nameAnimal(front: front, hind: hind, trunk, ends, layout)
        } else {
            nameBiped(legs.max { $0.length < $1.length }, others.first, trunk, ends, layout)
        }
    }

    private func height(of row: [Bone]) -> Float { place(row.last!.tail).y }

    private mutating func nameAnimal(front: Layout.Limb, hind: Layout.Limb, _ trunk: [Bone], _ ends: [[Bone]], _ layout: Layout) {
        let border = (hind.start.z + front.start.z) / 2
        var ahead = ends.filter { place($0.last!.tail).z > border }.max { height(of: $0) < height(of: $1) }
        var behind = ends.filter { place($0.last!.tail).z <= border }.max { height(of: $0) < height(of: $1) }
        // Whatever rises higher is the head. An animal without a tail is more likely than one without a head.
        let isTurned = behind.map { behind in ahead.map { height(of: behind) > height(of: $0) + layout.height * 0.2 } ?? true } ?? false
        name(isTurned ? front : hind, [.thigh, .shin, .foot])
        name(isTurned ? hind : front, [.frontThigh, .frontShin, .foot])
        if isTurned {
            turnAround()
            swap(&ahead, &behind)
        }
        nameHead(ahead)
        behind?.forEach { roles[$0.id] = roles[$0.id] ?? .tail }
        nameBody(trunk, isPerson: false)
    }

    private mutating func nameBiped(_ leg: Layout.Limb?, _ limb: Layout.Limb?, _ trunk: [Bone], _ ends: [[Bone]], _ layout: Layout) {
        let head = ends.max { height(of: $0) + place($0.last!.tail).z * 0.5 < height(of: $1) + place($1.last!.tail).z * 0.5 }
        let tail = ends.first { row in row[0].id != head?[0].id && place(row[0].head).z - place(row.last!.tail).z > size * 0.1 }
        let isBird = limb.map { looksLikeBird(wings: $0, legs: leg, trunk: trunk, head: head, hasTail: tail != nil, layout) } ?? false
        if let leg { name(leg, [.thigh, .shin, .foot]) }
        if let limb { name(limb, isBird ? [.wing, .wingTip] : [.upperArm, .forearm]) }
        tail?.forEach { roles[$0.id] = roles[$0.id] ?? .tail }
        if !isBird, trunk.count == 1, let head, head.count > 1, roles[trunk[0].id] == nil {
            // Without arms, nothing tells where the hips end and the upper body begins.
            roles[trunk[0].id] = .hips
            roles[head[0].id] = roles[head[0].id] ?? .spine
            nameHead(Array(head.dropFirst()))
        } else {
            nameHead(head)
            nameBody(trunk, isPerson: !isBird)
        }
        // Toes point ahead.
        if skeleton.bones.filter({ roles[$0.id] == .foot }).reduce(0, { $0 + place($1.tail).z - place($1.head).z }) < -size * 0.02 { turnAround() }
    }

    /// Gives roles to both sides of a limb, from the body outward. A short bone that lies across is a foot at once.
    private mutating func name(_ limb: Layout.Limb, _ list: [BoneRole]) {
        for (index, pair) in limb.pairs.prefix(list.count).enumerated() {
            var role = list[index]
            if list.last == .foot, index > 0, let bone = skeleton.bone(pair.left), abs(place(bone.head).y - place(bone.tail).y) < bone.length * 0.5 { role = .foot }
            (roles[pair.left], roles[pair.right]) = (role, role)
            if role == .foot { break }
        }
    }

    private mutating func nameHead(_ bones: [Bone]?) {
        guard let bones, let last = bones.last else { return }
        roles[last.id] = roles[last.id] ?? .head
        if bones.count > 1, roles[bones[0].id] == nil { roles[bones[0].id] = .neck }
    }

    private mutating func nameBody(_ trunk: [Bone], isPerson: Bool) {
        for (index, bone) in trunk.enumerated() where roles[bone.id] == nil { roles[bone.id] = index == 0 && (trunk.count > 1 || !isPerson) ? .hips : .spine }
    }

    /// The bones in the middle that limbs hang from, from the root outward.
    private func trunk(of limbs: [Layout.Limb]) -> [Bone] {
        let ids = Set(limbs.flatMap { limb in skeleton.path(toRootFrom: limb.pairs[0].left).dropFirst().filter { id in !limb.connectors.contains(id) } })
        let bones = skeleton.bones.filter { ids.contains($0.id) }
        return bones.isEmpty ? Array(skeleton.bones.filter { $0.parent == nil }.prefix(1)) : bones
    }

    /// Rows of bones in the middle that lead away from the trunk.
    private func branches(of trunk: [Bone], in layout: Layout) -> [[Bone]] {
        let ids = Set(trunk.map(\.id))
        return layout.middle.filter { !ids.contains($0.id) && ($0.parent.map(ids.contains) ?? true) && !names[$0.id]!.isOther }.map { first in
            var row = [first]
            while let next = skeleton.children(of: row.last!.id).filter({ child in layout.middle.contains { $0.id == child.id } }).max(by: { $0.length < $1.length }) { row.append(next) }
            return row
        }
    }

    /// Birds have a tail, lean forward and stand on short legs. No sign alone is enough.
    private func looksLikeBird(wings: Layout.Limb, legs: Layout.Limb?, trunk: [Bone], head: [Bone]?, hasTail: Bool, _ layout: Layout) -> Bool {
        let body = place(trunk.last!.tail) - place(trunk[0].head)
        var signs = hasTail ? 2 : 0
        if abs(body.z) > abs(body.y) { signs += 2 }
        if let head { signs += place(head.last!.tail).z - place(trunk[0].head).z > size * 0.12 ? 1 : -1 }
        if let legs {
            if legs.length < layout.height * 0.3 { signs += 1 }
            if wings.length > legs.length * 1.3 { signs += 1 }
        }
        return signs > 2
    }
}

private nonisolated extension BoneName {
    /// Whether a role still says the same as the name.
    func fits(_ role: BoneRole) -> Bool {
        switch part {
        case nil, .shoulder: true
        case .hips, .body, .spine: [.hips, .spine].contains(role)
        case .neck, .head: [.neck, .head].contains(role)
        case .arm, .forearm: [.upperArm, .forearm].contains(role)
        case .leg, .thigh, .shin, .foot:
            role == .foot || isFront != true && [.thigh, .shin].contains(role) || isFront != false && [.frontThigh, .frontShin].contains(role)
        case .wing: [.wing, .wingTip].contains(role)
        case .tail: role == .tail
        case .link: role == .link
        }
    }
}

/// What comes in pairs in a skeleton that faces a direction, and what stands between them.
private nonisolated struct Layout {
    struct Limb {
        /// Bones of both sides, from the body outward.
        var pairs: [(left: Int, right: Int)]
        /// Bones that only lead from the middle to where the limb begins.
        var connectors: Set<Int> = []
        /// Where the left side begins and ends: to the left, up and forward.
        var start: SIMD3<Float>
        var end: SIMD3<Float>
        var length: Float
    }

    let facing: Facing
    let center: Float
    private(set) var limbs: [Limb] = []
    private(set) var middle: [Bone] = []
    /// How much of all bones is in the middle or has a twin, from 0 to 1.
    private(set) var share: Float = 0
    private(set) var low: Float = 0
    private(set) var height: Float = 0

    /// Seen from the side, nothing of a body has a twin.
    static func best(for skeleton: Skeleton, size: Float) -> Layout {
        let own = Layout(skeleton, facing: skeleton.facing, center: skeleton.center, size: size), other = Layout(skeleton, facing: skeleton.facing.next, center: nil, size: size)
        return other.share > own.share + 0.1 ? other : own
    }

    private init(_ skeleton: Skeleton, facing: Facing, center: Float?, size: Float) {
        self.facing = facing
        let joints = skeleton.bones.flatMap { [$0.head, $0.tail] }, across = joints.map { dot($0, facing.side) }
        let center = center ?? ((across.min() ?? 0) + (across.max() ?? 0)) / 2
        self.center = center
        func place(_ point: SIMD3<Float>) -> SIMD3<Float> { SIMD3(dot(point, facing.side) - center, dot(point, facing.up), dot(point, facing.forward)) }
        let heights = joints.map { dot($0, facing.up) }
        low = heights.min() ?? 0
        height = (heights.max() ?? 0) - low

        let slack = size * 0.02, flip = SIMD3<Float>(-1, 1, 1)
        let places = Dictionary(uniqueKeysWithValues: skeleton.bones.map { ($0.id, (head: place($0.head), tail: place($0.tail))) })
        func side(_ bone: Bone) -> Float { places[bone.id]!.head.x + places[bone.id]!.tail.x }
        middle = skeleton.bones.filter { abs(places[$0.id]!.head.x) < slack && abs(places[$0.id]!.tail.x) < slack }
        let inMiddle = Set(middle.map(\.id)), right = skeleton.bones.filter { !inMiddle.contains($0.id) && side($0) < 0 }
        var twins: [Int: Int] = [:]
        for bone in skeleton.bones where !inMiddle.contains(bone.id) && side(bone) > 0 {
            let own = places[bone.id]!
            func gap(_ other: Bone) -> Float { simd_distance(own.head * flip, places[other.id]!.head) + simd_distance(own.tail * flip, places[other.id]!.tail) }
            if let twin = right.min(by: { gap($0) < gap($1) }), gap(twin) < size * 0.12 { twins[bone.id] = twin.id }
        }
        let known = inMiddle.union(twins.keys).union(twins.values), all = skeleton.bones.reduce(0) { $0 + $1.length }
        share = skeleton.bones.filter { known.contains($0.id) }.reduce(0) { $0 + $1.length } / max(all, 1e-6)

        for first in skeleton.bones where twins[first.id] != nil && first.parent.flatMap({ twins[$0] }) == nil {
            var row = [first]
            while let next = skeleton.children(of: row.last!.id).filter({ twins[$0.id] != nil }).max(by: { $0.length < $1.length }) { row.append(next) }
            // Hips and shoulders reach out from the middle before a leg or an arm begins.
            var connectors: Set<Int> = []
            if row.count > 1, abs(places[first.id]!.head.x) < slack, first.length < row[1].length * 0.8 { connectors.insert(row.removeFirst().id) }
            limbs.append(Limb(
                pairs: row.map { ($0.id, twins[$0.id]!) }, connectors: connectors, start: places[row[0].id]!.head, end: places[row.last!.id]!.tail,
                length: row.reduce(0) { $0 + $1.length }))
        }
    }
}
