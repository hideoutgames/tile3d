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
        guard let shape = SkeletonFitter.shape(of: meshes, kind, facing: facing) else { return nil }
        var fitter = SkeletonFitter(shape: shape, pixel: pixel)
        return fitter.fit(kind)
    }
}

/// Looks for the parts of a body in the outline of a model and places joints between them.
nonisolated struct SkeletonFitter {
    private typealias Place = SIMD3<Float>

    private let shape: ModelShape
    /// The size of a sheet pixel in space.
    private let pixel: Float
    private var skeleton = Skeleton()

    private var height: Float { shape.height }
    /// Differences smaller than this are not seen.
    private var slack: Float { shape.spacing * 0.6 }

    fileprivate init(shape: ModelShape, pixel: Float) {
        (self.shape, self.pixel) = (shape, pixel)
        skeleton.facing = shape.facing
        skeleton.center = shape.center
    }

    fileprivate mutating func fit(_ kind: SkeletonKind) -> Skeleton {
        switch kind {
        case .person: addPerson()
        case .animal: addAnimal()
        case .bird: addBird()
        case .chain: addChain()
        case .object:
            let box = shape.box
            add("Body", .hips, nil, Place(0, 0, box.center.z), Place(0, max(box.max.y, pixel), box.center.z))
        }
        return skeleton
    }

    // MARK: Facing

    /// The model seen from its front, as far as its shape gives that away.
    fileprivate static func shape(of meshes: [Mesh], _ kind: SkeletonKind, facing: Facing?) -> ModelShape? {
        if let facing { return ModelShape(meshes, facing: facing) }
        let ahead = Facing.along(meshes)
        guard let front = ModelShape(meshes, facing: ahead) else { return nil }
        guard kind != .chain, kind != .object, let side = ModelShape(meshes, facing: ahead.next) else { return front }
        // Bodies look the same on their left and right, but not at their front and back.
        let spread = spread(front)
        let facesAlongX: Bool = if abs(front.symmetry - side.symmetry) > 0.12 {
            side.symmetry > front.symmetry
        } else if kind == .person {
            spread.z > spread.x * 1.2
        } else {
            spread.x > spread.z * 1.1
        }
        let shape = facesAlongX ? side : front
        guard looksBack(shape, kind) else { return shape }
        return ModelShape(meshes, facing: shape.facing.next.next)
    }

    /// How far the surface lies from its middle on average. Unlike the size, a long stick hardly changes this.
    private static func spread(_ shape: ModelShape) -> Place {
        let area = shape.points.reduce(0) { $0 + $1.area }
        let center = shape.points.reduce(Place.zero) { $0 + $1.place * $1.area } / area
        return shape.points.reduce(Place.zero) { $0 + abs($1.place - center) * $1.area } / area
    }

    /// Whether the head of an animal or the toes of a person point backward.
    private static func looksBack(_ shape: ModelShape, _ kind: SkeletonKind) -> Bool {
        let height = shape.height, depth = shape.box.size.z
        func middle(_ range: ClosedRange<Float>) -> Float? {
            let part = shape.points.filter { range.contains($0.place.y / max(height, 1e-4)) }
            let area = part.reduce(0) { $0 + $1.area }
            return area > 0 ? part.reduce(0) { $0 + $1.place.z * $1.area } / area : nil
        }
        if kind == .person {
            guard let toes = shape.box(where: { $0.y < height * 0.1 }), let leg = shape.box(where: { $0.y > height * 0.15 && $0.y < height * 0.3 }) else { return false }
            return leg.min.z - toes.min.z > toes.max.z - leg.max.z + depth * 0.04
        }
        guard let head = middle(0.72...1) else { return false }
        return head < -depth * 0.06
    }

    // MARK: Building

    @discardableResult
    private mutating func add(_ name: String, _ role: BoneRole, _ parent: Int?, _ head: Place, _ tail: Place) -> Int {
        skeleton.add(name: name, role: role, parent: parent, head: tidy(head), tail: tidy(tail))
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

    /// The joints of an arm or leg on the left side, from the body outward.
    private struct Limb {
        var joints: [Place]
        var isLeft = true
        var isRight = true
    }

    /// Adds a limb on both sides. The names are for its bones in order. A limb with a single bone takes `whole`.
    private mutating func add(_ limb: Limb, whole: String, names: [String], roles: [BoneRole], parent: Int) {
        for (side, sign, isThere) in [("L", Float(1), limb.isLeft), ("R", -1, limb.isRight)] where isThere {
            var parent = parent
            let flip = Place(sign, 1, 1)
            for index in 0..<limb.joints.count - 1 {
                let name = limb.joints.count == 2 ? whole : names[index]
                parent = add("\(name).\(side)", roles[index], parent, limb.joints[index] * flip, limb.joints[index + 1] * flip)
            }
        }
    }

    // MARK: Person

    private mutating func addPerson() {
        let legsTop = crotch(), neck = neck(above: legsTop)
        let trunk = trunk(from: legsTop, to: neck)
        let half = trunk ?? shape.box.max.x
        let body = shape.box { $0.y > legsTop && $0.y < neck && abs($0.x) <= half + slack } ?? shape.box
        let z = body.center.z

        let waist = shape.joint(1, from: legsTop, to: neck, at: 0.28, in: body) ?? legsTop + (neck - legsTop) * 0.24
        let hips = add("Hips", .hips, nil, Place(0, legsTop, z), Place(0, waist, z))
        let spine = add("Spine", .spine, hips, Place(0, waist, z), Place(0, neck, z))
        let head = shape.box { $0.y > neck } ?? body
        add("Head", .head, spine, Place(0, neck, z), Place(0, max(height, neck + pixel), (z + head.center.z) / 2))
        if let trunk, let arm = arm(beside: trunk, from: legsTop, to: neck) {
            add(arm, whole: "Arm", names: ["Upper Arm", "Forearm"], roles: [.upperArm, .forearm], parent: spine)
        }
        if let leg = leg(below: legsTop, within: half, hasFoot: true) {
            let names = leg.joints.count == 3 && leg.foot ? ["Leg", "Foot"] : ["Thigh", "Shin", "Foot"]
            let roles: [BoneRole] = leg.joints.count == 3 && leg.foot ? [.thigh, .foot] : [.thigh, .shin, .foot]
            add(Limb(joints: leg.joints), whole: "Leg", names: names, roles: roles, parent: hips)
        }
    }

    /// Where the legs end and the body begins.
    private func crotch() -> Float {
        // Legs that do not touch leave a gap in the middle.
        let rows = shape.slices(1, count: 40, from: 0, to: height)
        func isSplit(_ row: ModelShape.Slice) -> Bool {
            let sides = row.places.map(\.x)
            return sides.contains { $0 > 0 } && sides.contains { $0 < 0 } && sides.allSatisfy { abs($0) > slack }
        }
        if let first = rows.prefix(4).firstIndex(where: isSplit) {
            let top = rows[first...].prefix(while: isSplit).last!.end
            if top > height * 0.05, top < height * 0.75 { return shape.seam(1, near: top, within: height * 0.05) ?? top }
        }
        // Legs that touch end where the lids of blocks are, or where the outline changes.
        func fit(_ y: Float) -> Float { exp(-pow((y / height - 0.4) / 0.13, 2)) }
        let seams = shape.seams(1).filter { $0 > height * 0.15 && $0 < height * 0.62 }
        let width = shape.box { $0.y < height * 0.12 }?.max.x ?? shape.box.max.x
        let lids = Dictionary(grouping: shape.points.filter { $0.isLid(1) && abs($0.place.x) < width * 0.8 }) { Int32(($0.place.y * 200).rounded()) }
            .mapValues { $0.reduce(0) { $0 + $1.area } }
        let best = seams.map { y -> (y: Float, score: Float) in
            let key = Int32((y * 200).rounded()), area = (key - 1...key + 1).reduce(0) { $0 + (lids[$1] ?? 0) }
            return (y, fit(y) * ((area > width * width * 0.3 ? 1 : 0) + 0.8 * step(at: y)))
        }.max { $0.score < $1.score }
        if let best, best.score > 0.1 { return best.y }
        return shape.seam(1, near: height * 0.4, within: height * 0.1) ?? height * 0.4
    }

    /// How much the outline changes at a height, from 0 to 1.
    private func step(at y: Float) -> Float {
        let seams = shape.seams(1), reach = max(shape.spacing * 1.6, height * 0.05)
        let last = seams.last { $0 < y - 2e-3 } ?? 0, next = seams.first { $0 > y + 2e-3 } ?? height
        func box(_ low: Float, _ high: Float) -> ModelShape.Box? { shape.band(from: low + 1e-3, to: high - 1e-3) }
        guard let below = box(max(last, y - reach), y) ?? box(y - reach, y), let above = box(y, min(next, y + reach)) ?? box(y, y + reach) else { return 0 }
        let size = simd_max(shape.box.size, Place(repeating: shape.spacing))
        let change = abs(above.size - below.size) / size
        return min(change.x + change.z, 1.5) / 1.5
    }

    /// Where the head begins.
    private func neck(above low: Float) -> Float {
        let room = height - low
        let best = shape.seams(1).compactMap { y -> (y: Float, score: Float)? in
            let share = (y - low) / room
            guard share > 0.15, share < 0.93 else { return nil }
            return (y, exp(-pow((share - 0.6) / 0.26, 2)) * step(at: y))
        }.max { $0.score < $1.score }
        if let best, best.score > 0.08 { return best.y }
        return shape.seam(1, near: low + room * 0.6, within: room * 0.15) ?? low + room * 0.6
    }

    /// Half the width of the body without what sticks out of it. Nil when nothing does.
    private func trunk(from low: Float, to high: Float) -> Float? {
        let rows = shape.slices(1, count: 16, from: low, to: high).filter { !$0.places.isEmpty }
        guard !rows.isEmpty else { return nil }
        let outer = rows.map { row in row.places.map { abs($0.x) }.max()! }
        let widest = outer.max()!

        // Arms beside the body with a gap between them.
        let inner = rows.compactMap { row -> Float? in
            let sides = row.places.map { abs($0.x) }.sorted()
            guard sides[0] < widest * 0.4 else { return nil }
            return zip(sides, sides.dropFirst()).first { $1 - $0 > shape.spacing * 1.7 }?.0
        }
        if inner.count * 10 >= rows.count * 3 { return snapped(inner.sorted()[inner.count / 2]) }
        // Arms that reach out to the sides.
        let narrow = outer.sorted()[outer.count / 5]
        if widest > narrow * 1.3 + shape.spacing { return snapped(narrow) }
        // Arms that touch the body are blocks of their own.
        let walls = shape.points.filter { $0.isLid(0) && $0.place.y > low && $0.place.y < high && abs($0.place.x) > widest * 0.2 && abs($0.place.x) < widest * 0.93 }
        let areas = Dictionary(grouping: walls) { Int((abs($0.place.x) / max(pixel, 1e-3) * 2).rounded()) }.mapValues { $0.reduce(0) { $0 + $1.area } }
        let depth = max(shape.box.size.z, shape.spacing)
        if let most = areas.max(by: { $0.value < $1.value }), most.value > (high - low) * depth * 0.4 { return Float(most.key) * pixel / 2 }
        // Arms that belong to the same shape as the body end beside the legs.
        if let legs = shape.box(where: { $0.y < low * 0.5 }), legs.max.x < widest * 0.9 { return snapped(legs.max.x) }
        return nil
    }

    private func snapped(_ x: Float) -> Float { shape.seam(0, near: x, within: shape.spacing * 1.5) ?? x }

    /// An arm or a wing on the left side.
    private func arm(beside trunk: Float, from low: Float, to high: Float) -> Limb? {
        func region(_ sign: Float) -> ModelShape.Box? {
            // Turned to the left side, so that both can be compared.
            let points = shape.points.lazy.map { Place($0.place.x * sign, $0.place.y, $0.place.z) }
                .filter { $0.x > trunk + slack * 0.5 && $0.y > low * 0.45 && $0.y < high - 1e-3 }
            guard var box = ModelShape.Box(points), max(box.size.x, box.size.y) > height * 0.1 else { return nil }
            if box.min.x - trunk < shape.spacing { box.min.x = trunk }
            return box
        }
        let left = region(1), right = region(-1)
        // The simpler side shows the arm. The other one may hold something.
        guard let area = [left, right].compactMap({ $0 }).min(by: { $0.size.sum() < $1.size.sum() }) else { return nil }
        let sign: Float = area == left ? 1 : -1
        let points = shape.points.lazy.map { Place($0.place.x * sign, $0.place.y, $0.place.z) }.filter { place in
            (0..<3).allSatisfy { place[$0] >= area.min[$0] - 1e-3 && place[$0] <= area.max[$0] + 1e-3 }
        }
        let box = ModelShape.Box([Place(trunk, area.min.y, area.min.z), area.max])!
        func center(_ axis: Int, _ from: Float, _ to: Float) -> Place {
            guard var part = ModelShape.Box(points.filter { $0[axis] >= from && $0[axis] <= to }) else { return area.center }
            if part.min.x - area.min.x < shape.spacing { part.min.x = area.min.x }
            return part.center
        }

        var start: Place, end: Place
        let axis: Int
        if area.size.y > area.size.x * 1.15 {
            axis = 1
            start = center(1, area.max.y - area.size.y * 0.2, area.max.y)
            start.y = area.max.y - min(area.size.x / 2, area.size.y * 0.2)
            end = center(1, area.min.y, area.min.y + area.size.y * 0.2)
            end.y = area.min.y
        } else {
            axis = 0
            start = center(0, area.min.x, area.min.x + area.size.x * 0.25)
            start.x = trunk
            end = center(0, area.max.x - area.size.x * 0.25, area.max.x)
            end.x = area.max.x
        }
        var limb = Limb(joints: [start, end], isLeft: left != nil, isRight: right != nil)
        // Back to the side that the points came from.
        let flip = Place(sign, 1, 1)
        let from = axis == 1 ? area.max.y : trunk
        if let seam = shape.joint(axis, from: from * flip[axis], to: end[axis] * flip[axis], in: ModelShape.Box([box.min * flip, box.max * flip])!) {
            let bend = seam * flip[axis]
            limb.joints.insert(simd_mix(start, end, Place(repeating: (bend - start[axis]) / (end[axis] - start[axis]))), at: 1)
        }
        return limb
    }

    /// A leg on the left side, below a height. Only looks at a stretch of the model when `range` is given.
    private func leg(below top: Float, within half: Float, along range: ClosedRange<Float>? = nil, hasFoot: Bool = false) -> (joints: [Place], foot: Bool)? {
        func isLeg(_ place: Place) -> Bool {
            place.y < top && place.x > 0 && place.x < half + 1e-3 && range.map { $0.contains(place.z) } ?? true
        }
        guard top > height * 0.03, let area = shape.box(where: isLeg), area.size.y > top * 0.5 else { return nil }
        // One pillar in the middle is not a pair of legs.
        let isSplit = area.min.x > slack || shape.seam(0, near: 0, within: 2e-3, where: { $0.y < top * 0.9 && (range?.contains($0.z) ?? true) }) != nil
        guard isSplit else { return nil }
        let upper = shape.box { isLeg($0) && $0.y > top * 0.4 && $0.y < top * 0.97 } ?? area
        let x = upper.center.x, z = upper.center.z

        // A foot reaches further forward than the leg above it.
        let rows = shape.slices(1, count: 24, from: 0, to: top, where: isLeg)
        let limit = upper.max.z + max(upper.size.z * 0.12, shape.spacing * 0.5)
        let toes = hasFoot ? rows.prefix { $0.box.map { $0.max.z > limit } ?? false } : []
        var joints = [Place(x, top, z)]
        var low: Float = 0
        if let last = toes.last, last.end < top * 0.5 {
            low = shape.seam(1, near: last.end, within: top * 0.1) { isLeg($0) && $0.y > 1e-3 } ?? last.end
            joints += [Place(x, low, z), Place(x, low * 0.35, toes.map { $0.box!.max.z }.max()!)]
        } else {
            joints.append(Place(x, 0, z))
        }
        if let knee = shape.joint(1, from: top, to: low, in: shape.box { isLeg($0) && $0.y > low + 1e-3 } ?? area) { joints.insert(Place(x, knee, z), at: 1) }
        return (joints, low > 0)
    }

    // MARK: Animal

    private mutating func addAnimal() {
        let length = shape.box.size.z, back = shape.box.min.z
        // The feet are in two groups, and above the gap between them is the belly.
        let feet = shape.points.map(\.place).filter { $0.y < height * 0.1 }.map(\.z).sorted()
        let gap = zip(feet, feet.dropFirst()).max { $0.1 - $0.0 < $1.1 - $1.0 }.flatMap { $1 - $0 > length * 0.1 ? $0...$1 : nil }
        let between = gap ?? back + length * 0.3...back + length * 0.7, split = (between.lowerBound + between.upperBound) / 2
        let middle = shape.box { $0.z > between.lowerBound + shape.spacing && $0.z < between.upperBound - shape.spacing } ?? shape.box
        let belly = gap == nil ? 0 : middle.min.y, hasLegs = belly > height * 0.08

        // The body has its usual height between the legs. The head and the tail rise above it or reach beyond it.
        let heights = shape.slices(2, count: 20, from: between.lowerBound, to: between.upperBound).compactMap { $0.box?.max.y }.sorted()
        let top = snappedHeight(heights.isEmpty ? height * 0.7 : heights[heights.count / 2]), thick = max(top - belly, pixel)
        let tail = tailEnd(belly: belly, top: top, width: middle.size.x), rump = tail ?? back
        let front = hasLegs ? shape.box { $0.y < belly * 0.9 && $0.z > split }?.max.z : nil
        let reach = front ?? shape.box.max.z - length * 0.2
        let chest = shape.seam(2, near: reach, within: length * 0.1) { $0.y > belly && $0.y < top + 1e-3 } ?? reach
        let backLeg = hasLegs ? leg(below: belly, within: .infinity, along: (tail.map { $0 + slack } ?? back)...split) : nil
        let frontLeg = hasLegs ? leg(below: belly, within: .infinity, along: split...max(chest, reach)) : nil

        let y = belly + thick * 0.55, start = backLeg?.joints[0].z ?? rump + length * 0.1, end = frontLeg?.joints[0].z ?? chest - length * 0.1
        let trunk = ModelShape.Box([Place(middle.min.x, belly, rump), Place(middle.max.x, top, chest)])!
        let hips: Int, shoulders: Int
        if let waist = shape.joint(2, from: rump, to: chest, in: trunk) {
            hips = add("Hips", .hips, nil, Place(0, y, min(start, waist - pixel)), Place(0, y, waist))
            shoulders = add("Spine", .spine, hips, Place(0, y, waist), Place(0, y, max(end, waist + pixel)))
        } else {
            hips = add("Body", .hips, nil, Place(0, y, start), Place(0, y, max(end, start + pixel)))
            shoulders = hips
        }
        addHead(above: top, belly: belly, chest: chest, parent: shoulders)
        addTail(behind: rump, above: top, belly: belly, hips: start, parent: hips)
        if let frontLeg {
            add(Limb(joints: frontLeg.joints), whole: "Front Leg", names: ["Front Leg", "Front Shin"], roles: [.frontThigh, .frontShin], parent: shoulders)
        }
        if let backLeg {
            add(Limb(joints: backLeg.joints), whole: "Back Leg", names: ["Back Leg", "Back Shin"], roles: [.thigh, .shin], parent: hips)
        }
    }

    private func snappedHeight(_ y: Float) -> Float { shape.seam(1, near: y, within: shape.spacing * 1.5) ?? y }

    /// Where a thin tail begins, seen from behind. Nil without one.
    private func tailEnd(belly: Float, top: Float, width: Float) -> Float? {
        let length = shape.box.size.z, back = shape.box.min.z
        let rows = shape.slices(2, count: 40, from: back, to: back + length * 0.5) { $0.y > belly * 0.9 }
        let thin = rows.prefix { row in
            guard let box = row.box else { return true }
            return box.size.x < width * 0.65 || box.size.y < (top - belly) * 0.45
        }
        guard let last = thin.last, last.end - back > length * 0.04, thin.count < rows.count else { return nil }
        return shape.seam(2, near: last.end, within: shape.spacing * 2) ?? last.end
    }

    private mutating func addHead(above top: Float, belly: Float, chest: Float, parent: Int) {
        func isHead(_ place: Place) -> Bool { place.z > chest + slack && place.y > belly * 0.5 || place.y > top + slack && place.z > 0 }
        guard let area = shape.box(where: isHead), max(area.size.y, area.size.z) > height * 0.08 else { return }
        var parent = parent
        var start = Place(0, area.min.y + area.size.y * 0.3, min(area.min.z + area.size.z * 0.08, chest))
        // A neck is thinner than the head on top of it.
        let rows = shape.slices(1, count: 14, from: top, to: height, where: isHead).map { $0.box?.size.z ?? 0 }
        let deepest = rows.max() ?? 0, thin = rows.prefix { $0 < deepest * 0.72 }.count
        let rise = (height - top) * Float(thin) / Float(rows.count)
        if rise > height * 0.12 {
            let low = shape.box { isHead($0) && $0.y < top + rise * 0.3 && $0.y > top - slack } ?? area
            let high = shape.box { isHead($0) && $0.y < top + rise && $0.y > top + rise * 0.7 } ?? area
            let end = Place(0, snappedHeight(top + rise), high.center.z)
            parent = add("Neck", .neck, parent, Place(0, top - (top - belly) * 0.15, low.center.z), end)
            start = end
        }
        let face = shape.box { isHead($0) && $0.y > start.y - 1e-3 } ?? area
        add("Head", .head, parent, start, Place(0, max(face.center.y, start.y), max(face.max.z, start.z + pixel)))
    }

    private mutating func addTail(behind rump: Float, above top: Float, belly: Float, hips: Float, parent: Int) {
        func isTail(_ place: Place) -> Bool { place.z < rump - slack * 0.5 && place.y > belly * 0.5 || place.y > top + slack && place.z < min(hips, 0) }
        let places = shape.points.map(\.place).filter(isTail)
        guard let area = ModelShape.Box(places), max(area.size.y, area.size.z) > shape.box.size.max() * 0.05 else { return }
        let root: Place, tip: Place
        if area.size.y > area.size.z * 1.2 {
            // Hangs down like the tail of a horse, or stands up like the one of a cat.
            let hangs = area.center.y < top
            root = Place(0, hangs ? min(area.max.y, top) : max(area.min.y, belly), hangs ? max(area.center.z, area.max.z - slack) : area.center.z)
            tip = Place(0, hangs ? area.min.y : area.max.y, area.center.z)
        } else {
            let near = places.filter { $0.z > area.max.z - max(area.size.z * 0.3, slack) }
            let start = Place(0, min(max((ModelShape.Box(near) ?? area).center.y, belly), top), max(area.max.z, rump))
            let farthest = places.map { distance($0, start) }.max()!
            let end = ModelShape.Box(places.filter { distance($0, start) > farthest * 0.88 })?.center ?? area.center
            (root, tip) = (start, Place(0, end.y, area.min.z))
        }
        let axis = area.size.y > area.size.z ? 1 : 2
        guard distance(tip, root) > pixel else { return }
        guard let bend = shape.joint(axis, from: root[axis], to: tip[axis], in: area) else {
            add("Tail", .tail, parent, root, tip)
            return
        }
        let middle = simd_mix(root, tip, Place(repeating: (bend - root[axis]) / (tip[axis] - root[axis])))
        let first = add("Tail", .tail, parent, root, middle)
        add("Tail 2", .tail, first, middle, tip)
    }

    // MARK: Bird

    private mutating func addBird() {
        // The legs are thin sticks below the body.
        let rows = shape.slices(1, count: 40, from: 0, to: height)
        let legs = rows.prefix { row in row.places.contains { $0.x > 0 } && row.places.allSatisfy { abs($0.x) > slack } }
        let belly = legs.isEmpty ? 0 : snappedHeight(legs.last!.end)
        let neck = neck(above: belly)
        let trunk = trunk(from: belly, to: neck)
        let half = trunk ?? shape.box.max.x
        let core = shape.box { $0.y > belly && $0.y < neck && abs($0.x) <= half + slack } ?? shape.box
        let rump = tailEnd(belly: belly, top: neck, width: core.size.x)
        let body = rump.flatMap { rump in shape.box { $0.y > belly && $0.y < neck && abs($0.x) <= half + slack && $0.z > rump } } ?? core

        let z = body.center.z, hipsY = belly + (neck - belly) * 0.3
        let hips = add("Body", .hips, nil, Place(0, hipsY, z), Place(0, neck, z))
        add("Head", .head, hips, Place(0, neck, z), Place(0, max(height, neck + pixel), z))
        if let trunk, let wing = arm(beside: trunk, from: belly, to: neck) {
            add(wing, whole: "Wing", names: ["Wing", "Wing Tip"], roles: [.wing, .wingTip], parent: hips)
        }
        if let rump { addTail(behind: rump, above: height, belly: belly, hips: z, parent: hips) }
        if belly > 0, let leg = leg(below: belly, within: half) {
            add(Limb(joints: leg.joints), whole: "Leg", names: ["Leg", "Shin"], roles: [.thigh, .shin], parent: hips)
        }
    }

    // MARK: Chain

    private mutating func addChain() {
        let size = shape.box.size
        let axis = size.y >= max(size.x, size.z) ? 1 : size.z >= size.x ? 2 : 0
        let low = shape.box.min[axis], high = shape.box.max[axis], length = high - low
        // Chains hang from their thicker end, or stand on the ground.
        let ends = shape.slices(axis, count: 5, from: low, to: high).map { slice in slice.box.map { $0.size.sum() - $0.size[axis] } ?? 0 }
        let startsHigh = axis == 1 ? ends[4] > ends[0] * 1.3 : axis == 2 ? ends[4] >= ends[0] * 0.8 : ends[4] > ends[0] * 1.3

        let seams = shape.seams(axis).filter { $0 > low + length * 0.08 && $0 < high - length * 0.08 }
        let count = min(max(seams.count + 1, 2), max(3, min(6, Int((length / max(size.sum() - length, pixel) * 2.5).rounded()))))
        var stops = [low]
        for index in 1..<count {
            let wanted = low + length * Float(index) / Float(count)
            let stop = seams.min { abs($0 - wanted) < abs($1 - wanted) }.flatMap { abs($0 - wanted) < length / Float(count) * 0.5 ? $0 : nil } ?? wanted
            if stop > stops.last! + length * 0.05 { stops.append(stop) }
        }
        stops.append(high)
        // Follows the middle of the shape around its bends.
        var joints = stops.map { stop -> Place in
            let around = shape.box { abs($0[axis] - stop) < max(length * 0.04, shape.spacing * 1.2) } ?? shape.box
            var place = around.center
            place[axis] = stop
            if axis != 0, abs(place.x) < shape.spacing { place.x = 0 }
            return place
        }
        if startsHigh { joints.reverse() }
        var parent: Int?
        for index in 0..<joints.count - 1 {
            parent = add(index == 0 ? "Link" : "Link \(index + 1)", .link, parent, joints[index], joints[index + 1])
        }
    }
}
