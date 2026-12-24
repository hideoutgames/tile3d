import simd

/// Divides a model among its bones.
///
/// Whatever a bone runs through follows it. Between two bones, the model is cut where the least holds it together, so a leg ends where the
/// belly begins, and a hat goes with the head that it sits on.
nonisolated struct BoneRegions {
    /// Stands for the floor below a body. It follows no bone and stays where it is.
    static let floor = -2

    private let grid: SolidGrid
    private let bones: [Bone]
    /// 1 for limbs on the left, -1 for those on the right, and 0 for everything in the middle.
    private let sides: [Float]
    /// Where the plane between left and right is.
    private let middle: Float
    let seeds: BoneSeeds
    /// How far every cell is away from every bone, cell by cell.
    private let distances: [Float]
    /// The closest bone that each one hangs from, among those that run through the model.
    private var parents: [Int?] = []
    /// How high and how low each thing reaches that no bone runs through.
    private var heights: [Int: ClosedRange<Float>] = [:]
    /// The number of the bone that each part follows.
    private var owners: [Int]

    /// The number of the bone that a block follows, `floor`, or -1 when there is none.
    func owner(of block: Int32) -> Int { block < 0 ? -1 : owners[part(block)] }

    private func part(_ block: Int32) -> Int { seeds.parts[Int(block)] }

    /// Bones may miss thin tiles by `reach`. `ground` is how high the floor is that a body stands on, if there is one.
    init(_ grid: SolidGrid, bones: [Bone], sides: [Float], middle: Float, reach: Float, ground: Float?) {
        (self.grid, self.bones, self.sides, self.middle) = (grid, bones, sides, middle)
        distances = grid.cells.flatMap { cell in bones.map { $0.distance(to: cell.center) } }
        seeds = BoneSeeds(grid, bones, distances: distances, reach: reach)
        owners = [Int](repeating: -1, count: grid.blockCount)
        // Bones that miss the model altogether still move what is closest to them.
        let found = Set(seeds.bones).subtracting([-1]), present = found.isEmpty ? Array(bones.indices) : found.sorted()
        guard !present.isEmpty else { return }
        parents = bones.map { bone in
            var next = bone.parent
            while let parent = bones.firstIndex(where: { $0.id == next }) {
                if present.contains(parent) { return parent }
                next = bones[parent].parent
            }
            return nil
        }
        for cell in grid.cells where seeds.isThing[part(cell.block)] {
            let range = heights[part(cell.block)] ?? cell.center.y...cell.center.y
            heights[part(cell.block)] = min(range.lowerBound, cell.center.y)...max(range.upperBound, cell.center.y)
        }
        if let ground { leaveFloor(below: ground) }

        let groups = groups(), open = Set(seeds.parts).filter { owners[$0] == -1 }.sorted()
        let held = Set(seeds.bones.indices.filter { seeds.bones[$0] >= 0 }.map { groups[$0] })
        divide(open.filter { held.contains(groups[$0]) }, among: present)
        placeLooseThings(open.filter { !held.contains(groups[$0]) }, groups, among: present)
    }

    private mutating func leaveFloor(below ground: Float) {
        // Somebody who puts bones into the floor wants it to move.
        guard !bones.contains(where: { max($0.head.y, $0.tail.y) < ground + 1e-3 || min($0.head.y, $0.tail.y) < ground - abs($0.head.y - $0.tail.y) * 0.3 }) else { return }
        for cell in grid.cells where cell.center.y < ground { owners[part(cell.block)] = Self.floor }
        for cell in grid.cells where cell.center.y > ground { owners[part(cell.block)] = -1 }
    }

    // MARK: Loose things

    /// A number for each part that is the same for all that hang together.
    private func groups() -> [Int] {
        var roots = Array(owners.indices)
        func root(_ part: Int) -> Int {
            var part = part
            while roots[part] != part { part = roots[part] }
            return part
        }
        for link in grid.links where owners[part(link.a)] != Self.floor && owners[part(link.b)] != Self.floor {
            let a = root(part(link.a)), b = root(part(link.b))
            roots[max(a, b)] = min(a, b)
        }
        for part in roots.indices { roots[part] = root(part) }
        return roots
    }

    /// Whatever hangs together with no bone follows the closest one. Something held in a hand reaches far away from it, so the place where it
    /// comes closest counts as much as all of it.
    private mutating func placeLooseThings(_ parts: [Int], _ groups: [Int], among present: [Int]) {
        let loose = Set(parts), count = bones.count
        var sums: [Int: (volume: Float, all: [Float], least: [Float])] = [:]
        for (index, cell) in grid.cells.enumerated() where loose.contains(part(cell.block)) {
            var sum = sums[groups[part(cell.block)]] ?? (0, present.map { _ in 0 }, present.map { _ in .infinity })
            sum.volume += cell.volume
            for (number, bone) in present.enumerated() {
                let distance = distances[index * count + bone]
                (sum.all[number], sum.least[number]) = (sum.all[number] + distance * cell.volume, min(sum.least[number], distance))
            }
            sums[groups[part(cell.block)]] = sum
        }
        let closest = sums.mapValues { sum in
            let scores = zip(sum.all, sum.least).map { $0 / sum.volume + $1 }, least = scores.min()!
            // Right between bones, it goes with the one that the others hang from.
            return common(present.indices.filter { scores[$0] <= least * 1.02 + 1e-4 }.map { present[$0] })
        }
        for part in parts { owners[part] = closest[groups[part]]! }
    }

    /// The closest bone that all of these hang from, which may be one of them.
    private func common(_ bones: [Int]) -> Int {
        func path(_ bone: Int) -> [Int] { [bone] + (parents[bone].map(path) ?? []) }
        return path(bones[0]).first { bone in bones.allSatisfy { path($0).contains(bone) } } ?? bones[0]
    }

    // MARK: Cutting

    /// Cuts off one limb after the other, and then goes on inside of each limb.
    private mutating func divide(_ parts: [Int], among present: [Int]) {
        guard present.count > 1 else {
            for part in parts { owners[part] = present[0] }
            return
        }
        /// The last bone on the way up, as long as that is one of these.
        func top(_ bone: Int, below root: Int?) -> Int {
            var bone = bone
            while let parent = parents[bone], parent != root, present.contains(parent) { bone = parent }
            return bone
        }
        let tops = Set(present.map { top($0, below: nil) }).sorted()
        let limbs = tops.count > 1
            ? Dictionary(grouping: present) { top($0, below: nil) }.filter { $0.key != tops[0] }
            : Dictionary(grouping: present.filter { $0 != tops[0] }) { top($0, below: tops[0]) }
        var rest = parts, others = Set(present)
        for limb in limbs.sorted(by: { $0.key < $1.key }) {
            others.subtract(limb.value)
            let own = cut(limb.value, limb.key, from: rest, others: others)
            divide(own, among: limb.value)
            rest = Array(Set(rest).subtracting(own)).sorted()
        }
        divide(rest, among: others.sorted())
    }

    /// The parts that go with a limb, which begins with its first bone.
    private func cut(_ limb: [Int], _ first: Int, from list: [Int], others: Set<Int>) -> [Int] {
        var numbers = [Int](repeating: -1, count: owners.count)
        for (index, part) in list.enumerated() { numbers[part] = index }
        let own = Set(limb), side = sides[first]
        // Above zero, a part goes with the limb.
        var pull = [Float](repeating: 0, count: list.count), links: [(a: Int, b: Int, strength: Float)] = []
        for link in grid.links {
            let from = part(link.a), to = part(link.b), a = numbers[from], b = numbers[to]
            guard from != to, a >= 0 || b >= 0, owners[from] != Self.floor, owners[to] != Self.floor else { continue }
            // Limbs on the left and on the right belong apart.
            let strength = link.area * (side != 0 && link.isAcross ? 0.2 : 1) * hold(link, from, to)
            guard a >= 0, b >= 0 else {
                // What has been cut off already belongs to the others.
                pull[max(a, b)] -= strength
                continue
            }
            links.append((a, b, strength))
            // What touches a hand is held by it, even if it touches the body as well.
            if side != 0, seeds.isThing[from], own.contains(seeds.bones[to]) { pull[a] += strength * 4 }
            if side != 0, seeds.isThing[to], own.contains(seeds.bones[from]) { pull[b] += strength * 4 }
        }
        addPlaces(of: limb, first, others, numbers, to: &pull)
        let firm = ((links.map(\.strength).max() ?? 1) + 1) * 1e3
        for (index, part) in list.enumerated() where seeds.bones[part] >= 0 { pull[index] = own.contains(seeds.bones[part]) ? firm : -firm }
        if side != 0 {
            var beside = [Float](repeating: 0, count: list.count), volumes = beside
            for cell in grid.cells where numbers[part(cell.block)] >= 0 {
                volumes[numbers[part(cell.block)]] += cell.volume
                if side * (cell.center.x - middle) < 0 { beside[numbers[part(cell.block)]] += cell.volume }
            }
            // Nothing on the left follows a limb on the right.
            for (index, part) in list.enumerated() where seeds.bones[part] < 0 && beside[index] > volumes[index] * 0.4 { pull[index] = -firm }
        }
        var cut = NarrowestCut(pull: pull, links: links)
        return zip(list, cut.solve()).filter(\.1).map(\.0)
    }

    /// Hair hangs from the head and a cape from the shoulders, whatever else they touch further down.
    private func hold(_ link: SolidGrid.Link, _ from: Int, _ to: Int) -> Float {
        guard seeds.isThing[from] != seeds.isThing[to], let range = heights[seeds.isThing[from] ? from : to] else { return 1 }
        return 0.5 + min(max((link.center.y - range.lowerBound) / max(range.upperBound - range.lowerBound, 1e-3), 0), 1)
    }

    /// Lets the places of the bones count, which decide when a model is as thick everywhere.
    private func addPlaces(of limb: [Int], _ first: Int, _ others: Set<Int>, _ numbers: [Int], to pull: inout [Float]) {
        let joint = bones[first].head, thick = max(seeds.thickness[first], 1e-3), side = sides[first], size = grid.box!.size.max()
        for (index, cell) in grid.cells.enumerated() {
            let number = numbers[part(cell.block)], row = index * bones.count
            guard number >= 0, !seeds.isThing[part(cell.block)] else { continue }
            let nearest = limb.min { distances[row + $0] < distances[row + $1] }!, away = simd_distance(cell.center, joint) / thick
            // Around the joint, everything goes with the bone that is closer.
            if away < 1 { pull[number] += (others.map { distances[row + $0] }.min()! - distances[row + nearest]) * cell.volume / (thick * thick) * (1 - away * away) }
            guard side != 0 else { continue }
            // A limb is as thick toward the body as away from it.
            let room = max(seeds.thickness[nearest] / 2, 1e-3), inward = (bones[nearest].closestPoint(to: cell.center).x - cell.center.x) * side
            pull[number] -= min(max(inward / room - 1.2, 0), 1) * cell.volume / size * 12
        }
    }
}
