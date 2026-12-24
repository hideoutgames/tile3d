import simd

/// Animals and birds have a trunk between their legs, and everything else sticks out of it.
nonisolated extension BodyScan {
    struct StandingLeg {
        var hip: Place
        var sole: Place
        var box: Box
    }

    struct Trunk {
        var box: Box
        /// Whether it is that of an animal, and not that of a bird.
        var isLying: Bool
        var front: StandingLeg?
        var back: StandingLeg?
    }

    struct Head {
        /// Where a neck begins. Nil when the head sits right on the body.
        var neck: Place?
        var joint: Place
        var tip: Place
        var width: Float
        var top: Float
        var volume: Float
    }

    // MARK: Trunk

    /// The trunk of an animal.
    func trunk() -> Trunk? {
        let filled = layers(2).filter { $0.area > 0 }
        guard let start = filled.first?.start, let end = filled.last?.end else { return nil }
        let legs = legs(usual: 0.35).filter { $0.top != nil || $0.layers.last!.end < ground + height * 0.7 }.compactMap(standing).sorted { $0.hip.z < $1.hip.z }
        var back = legs.first, front = legs.last
        if legs.count < 2 || front!.hip.z - back!.hip.z < (end - start) * 0.1 {
            // With a single pair of legs, their place tells which one it is.
            let isFront = (front?.hip.z ?? 0) > (start + end) / 2 + (end - start) * 0.1
            if isFront { back = nil } else { front = nil }
        }
        let from = back?.hip.z ?? start + (end - start) * 0.3, to = max(front?.hip.z ?? start + (end - start) * 0.7, from + (end - start) * 0.1)
        guard let (belly, top, half) = girth(from: from, to: to, legs) else { return nil }
        var trunk = trunk(from: belly, to: max(top, belly + height * 0.02), within: half, isLying: true, between: from...to, back, front)
        // A head that is about as large as the body does not stick out of it, only its nose does. It begins where anything changes in front of
        // the legs.
        if let front, (head(on: trunk)?.volume ?? 0) < trunk.box.size.x * trunk.box.size.y * trunk.box.size.z * 0.025 {
            let layers = layers(2) { !isLeg($0, front) }, window = trunk.box.size.z * 0.12
            let ends = layers.indices.dropFirst().filter { layers[$0].area > 0 && layers[$0].start > front.hip.z && layers[$0].start < trunk.box.max.z - window / 2 }
            let best = ends.map { (place: layers[$0].start, score: waist(at: $0, in: layers, window: window)) }.max { $0.score < $1.score }
            if let best, best.score > 0.05 { trunk.box.max.z = best.place }
        }
        return trunk
    }

    /// The trunk of a bird, between two heights and its wings.
    func trunk(from low: Float, to high: Float, within half: Float, around z: Float?) -> Trunk {
        let z = z ?? center(from: low, to: high, within: half).z
        return trunk(from: low, to: high, within: half, isLying: false, between: z...z, nil, nil)
    }

    private func standing(_ leg: Leg) -> StandingLeg? {
        guard let low = leg.layers.first?.start, let high = leg.top ?? leg.layers.last?.end, let box = leg.box(below: high) else { return nil }
        let end = leg.top == nil ? high : sideTop(above: high, box), isBeside = leg.top == nil || end > high
        // One that stands beside the body hangs from the middle of where it touches it.
        let hip = isBeside ? end - min(box.size.x, end - low) / 2 : end
        return StandingLeg(
            hip: Place(box.center.x, hip, box.center.z), sole: Place(box.center.x, low, box.center.z),
            box: Box([Place(box.min.x, low, box.min.z), Place(box.max.x, end, box.max.z)])!)
    }

    /// The body may begin beside a leg and not above it. Then it goes on where the leg ends, but only next to it.
    private func sideTop(above top: Float, _ leg: Box) -> Float {
        func isSolid(_ x: Float, _ y: Int, _ z: Float) -> Bool { grid.place(at: Place(x, middles[1][y], z)).map { counts[$0] } ?? false }
        guard let end = middles[1].indices.first(where: { middles[1][$0] > top && !isSolid(leg.center.x, $0, leg.center.z) }), end > 0,
              let last = middles[0].indices.filter({ middles[0][$0] > 0 }).prefix(while: { isSolid(middles[0][$0], end, leg.center.z) }).last,
              grid.lines[0][last + 1] < leg.min.x * 1.1 else { return top }
        // Something short above it is a neck, and not the body.
        func length(_ y: Int) -> Float { middles[2].indices.reduce(0) { isSolid(leg.min.x / 2, y, middles[2][$1]) ? $0 + sizes[2][$1] : $0 } }
        return length(end) > length(end - 1) * 0.6 ? grid.lines[1][end] : top
    }

    /// Between the legs, the middle of a body shows where the belly and the back are, and how wide it is.
    private func girth(from start: Float, to end: Float, _ legs: [StandingLeg]) -> (belly: Float, top: Float, half: Float)? {
        guard let x = grid.lines[0].firstIndex(where: { $0 > 1e-4 }).map({ $0 - 1 }) else { return nil }
        var lows: [Float] = [], highs: [Float] = [], half: Float = 0
        for z in 0..<grid.count.z where middles[2][z] > start && middles[2][z] < end {
            func isSolid(_ x: Int, _ y: Int) -> Bool { counts[(z * grid.count.y + y) * grid.count.x + x] }
            // The longest stretch from bottom to top.
            let runs = (1..<grid.count.y).filter { isSolid(x, $0) && !isSolid(x, $0 - 1) }.map { low in low...(low..<grid.count.y).prefix { isSolid(x, $0) }.last! }
            func size(_ run: ClosedRange<Int>) -> Float { grid.lines[1][run.upperBound + 1] - grid.lines[1][run.lowerBound] }
            guard let run = runs.max(by: { size($0) < size($1) }) else { continue }
            lows.append(grid.lines[1][run.lowerBound])
            highs.append(grid.lines[1][run.upperBound + 1])
            let row = (z * grid.count.y + (run.lowerBound + run.upperBound) / 2) * grid.count.x
            // Legs may stand beside the body.
            for x in 0..<grid.count.x where counts[row + x] && !legs.contains(where: { isLeg(row + x, $0) }) { half = max(half, grid.lines[0][x + 1]) }
        }
        return lows.isEmpty ? nil : (lows.sorted()[lows.count / 2], highs.sorted()[highs.count * 3 / 10], half)
    }

    /// Goes forward and back from the legs to where the body gets narrower.
    private func trunk(from low: Float, to high: Float, within half: Float, isLying: Bool, between hips: ClosedRange<Float>, _ back: StandingLeg?, _ front: StandingLeg?) -> Trunk {
        let layers = layers(2) { place in
            let center = center(place)
            return center.y > low && center.y < high && (isLying || abs(center.x) < half) && !isLeg(place, back) && !isLeg(place, front)
        }
        let filled = layers.indices.filter { layers[$0].area > 0 }, middle = (hips.lowerBound + hips.upperBound) / 2
        var start = hips.lowerBound, end = hips.upperBound
        if let first = filled.first, let last = filled.last {
            let window = (layers[last].end - layers[first].start) * 0.12
            // Beyond the legs, any change counts. Between them, only a body that gets much narrower has come to its end.
            func isEnd(_ number: Int, isBeyond: Bool, _ outer: Int, _ inner: Int) -> Bool {
                let waist = waist(at: number, in: layers, window: window)
                return isBeyond ? waist > 0.25 : waist > 0.5 && layers[outer].area < layers[inner].area
            }
            start = (filled.dropFirst().last { layers[$0].start < middle && isEnd($0, isBeyond: layers[$0].start <= hips.lowerBound, $0 - 1, $0) }.map { layers[$0] } ?? layers[first]).start
            end = filled.dropFirst().first { layers[$0].start > middle && isEnd($0, isBeyond: layers[$0].start >= hips.upperBound, $0, $0 - 1) }.map { layers[$0].start } ?? layers[last].end
        }
        let width = min(half, layers.filter { $0.start >= start - 1e-4 && $0.end <= end + 1e-4 }.compactMap { $0.box?.max.x }.max() ?? half)
        return Trunk(box: Box([Place(-width, low, start), Place(width, high, end)])!, isLying: isLying, front: front, back: back)
    }

    private func isLeg(_ place: Int, _ leg: StandingLeg?) -> Bool {
        guard let leg else { return false }
        let center = center(place)
        return isInside(leg.box, Place(abs(center.x), center.y, center.z))
    }

    private func isInside(_ box: Box, _ center: Place) -> Bool { all(center .>= box.min) && all(center .<= box.max) }

    /// The sides where a part touches the trunk, and the middle of them.
    private func contact(_ part: [Int], _ trunk: Box) -> (box: Box, center: Place)? {
        var corners: [Place] = [], sum = Place.zero, whole: Float = 0
        for place in part {
            for axis in 0..<3 {
                for (next, sign) in [(place + grid.strides[axis], Float(1)), (place - grid.strides[axis], -1)] {
                    guard counts.indices.contains(next), counts[next], isInside(trunk, center(next)) else { continue }
                    var side = size(place), middle = center(place)
                    middle[axis] += sign * side[axis] / 2
                    side[axis] = 0
                    let area = volume(place) / size(place)[axis]
                    (sum, whole) = (sum + middle * area, whole + area)
                    corners += [middle - side / 2, middle + side / 2]
                }
            }
        }
        return Box(corners).map { ($0, sum / whole) }
    }

    // MARK: Head

    /// Everything above or in front of the trunk that belongs to the head.
    func head(on trunk: Trunk) -> Head? {
        let box = trunk.box, isHump = humps(on: box), low = trunk.isLying ? box.center.z : box.min.z
        let places = counts.indices.filter { place in
            guard counts[place], case let center = center(place), center.y > box.max.y || center.z > box.max.z else { return false }
            // Raised wings are beside the head of a bird.
            guard trunk.isLying else { return abs(center.x) <= box.max.x * 1.02 && (center.z > box.max.z || center.z > low) }
            return center.z > box.max.z || center.z > low && !isHump[index(place).z]
        }
        let front = trunk.front?.hip.z ?? (trunk.isLying ? box.max.z - box.size.z * 0.2 : box.min.z)
        let part = parts(of: places, bridging: height * 0.025).filter { part in part.contains { center($0).z > front } }.max { volume($0) < volume($1) }
        guard let part, let whole = self.box(part) else { return nil }
        let start = contact(part, box)?.center ?? Place(0, min(max(whole.center.y, box.min.y), box.max.y), box.max.z), way = center(part) - start
        let axis = abs(way.y) > abs(way.z) ? 1 : 2, isUp = way[axis] > 0
        var neck: Place?, joint = Place(0, start.y, start.z)
        if let end = neckEnd(part, axis, isUp: isUp, from: start[axis], after: max(height, box.size.z) * 0.08) { (neck, joint) = (joint, end) }
        let face = part.filter { axis == 1 && !isUp ? center($0).y < joint.y : center($0)[axis] > joint[axis] }
        guard let head = self.box(face.isEmpty ? part : face) else { return nil }
        let tip = Place(0, trunk.isLying && isUp ? max(head.center.y, joint.y) : head.center.y, max(head.max.z, joint.z + height * 0.02))
        return Head(neck: neck, joint: joint, tip: tip, width: head.size.x, top: whole.max.y, volume: volume(part))
    }

    /// Shoulders and humps are as wide as the body, and belong to it. A neck is higher than that.
    private func humps(on trunk: Box) -> [Bool] {
        var widths = [Float](repeating: 0, count: grid.count.z), tops = widths
        for place in counts.indices where counts[place] && center(place).y > trunk.max.y {
            let center = center(place), size = size(place), z = index(place).z
            tops[z] = max(tops[z], center.y + size.y / 2)
            if center.y - size.y < trunk.max.y { widths[z] = max(widths[z], abs(center.x) + size.x / 2) }
        }
        return zip(widths, tops).map { $0 > trunk.max.x * 0.85 && $1 - trunk.max.y < trunk.size.y * 0.5 }
    }

    /// Where a neck ends, which is thinner than the head behind it. Nil without one.
    private func neckEnd(_ part: [Int], _ axis: Int, isUp: Bool, from start: Float, after least: Float) -> Place? {
        let inside = Set(part), layers = layers(axis) { inside.contains($0) }, window = layers.reduce(0) { $1.area > 0 ? $0 + $1.size : $0 } * 0.2
        let ends = layers.indices.dropFirst().filter { number in
            let before = layers[isUp ? number - 1 : number].area, after = layers[isUp ? number : number - 1].area
            return before > 0 && after > before * 1.3 && (layers[number].start - start) * (isUp ? 1 : -1) > least
        }
        let best = ends.map { (number: $0, score: waist(at: $0, in: layers, window: window)) }.max { $0.score < $1.score }
        guard let best, best.score > 0.35 else { return nil }
        var result = center(part.filter { index($0)[axis] == (isUp ? best.number - 1 : best.number) })
        result.x = 0
        result[axis] = layers[best.number].start
        return result
    }

    // MARK: Tail

    /// Everything behind the trunk.
    func tail(behind trunk: Trunk) -> Limb? {
        let box = trunk.box, start = Place(0, box.max.y, box.min.z)
        let places = counts.indices.filter { place in
            guard counts[place], case let center = center(place), abs(center.x) < box.max.x * 1.2, !isLeg(place, trunk.back) else { return false }
            return center.z < box.min.z || trunk.isLying && center.y > box.max.y && center.z < trunk.back?.hip.z ?? box.min.z
        }
        guard let part = parts(of: places, bridging: height * 0.025).max(by: { volume($0) < volume($1) }), let whole = self.box(part) else { return nil }
        let contact = contact(part, box), way = center(part) - (contact?.center ?? start)
        // The fin of a fish is high, but only holds on to the body in the middle.
        let isFin = abs(way.y) < abs(way.z) * 0.5 && (contact?.box.size.y ?? 0) < whole.size.y * 0.7
        // Hangs down, stands up, or points back.
        let axis = whole.size.y > whole.size.z * 1.1 && !isFin ? 1 : 2
        return limb(part, contact: contact?.box, start: start, axes: [axis], least: 0.1).flatMap { $0.length > max(height, box.size.z) * 0.05 ? $0 : nil }
    }

    // MARK: Front and back

    /// Whether what sticks out behind an animal is its head, which is larger and wider than a tail.
    func hasHeadBehind(_ trunk: Trunk) -> Bool {
        let box = trunk.box, ends = SIMD2(box.max.z, box.min.z), sign = SIMD2<Float>(1, -1)
        // Without legs, only the tail gets thin.
        guard trunk.front != nil || trunk.back != nil else {
            let layers = layers(2).filter { $0.area > 0 }, count = max(layers.count / 6, 1)
            func width(_ layers: some Sequence<Layer>) -> Float { layers.reduce(0) { $0 + $1.box!.size.x } }
            return width(layers.suffix(count)) < width(layers.prefix(count))
        }
        let hips = SIMD2(trunk.front?.hip.z ?? ends[0] - box.size.z * 0.2, trunk.back?.hip.z ?? ends[1] + box.size.z * 0.2), middle = hips.sum() / 2
        // First in front, then behind.
        var volumes = SIMD2<Float>.zero, widths = SIMD2<Float>(repeating: height * 0.03)
        for place in counts.indices where counts[place] && !isLeg(place, trunk.front) && !isLeg(place, trunk.back) {
            let center = center(place), end = center.z > middle ? 0 : 1, isAbove = center.y > box.max.y
            if isAbove || (center.z - hips[end]) * sign[end] > 0 { volumes[end] += volume(place) }
            if isAbove || (center.z - ends[end]) * sign[end] > 0 { widths[end] = max(widths[end], abs(center.x) + size(place).x / 2) }
        }
        return volumes[0] * widths[0] < volumes[1] * widths[1]
    }

    /// Whether the head of a bird sits behind the middle of its body.
    var leansBack: Bool {
        let low = legs(usual: 0.25).first?.top ?? ground, (neck, shoulder) = neckAndShoulder(above: low, legs: nil), half = shoulder?.place ?? .infinity
        guard let neck, case let head = places(where: { $0.y > neck && abs($0.x) < half }), let size = box(head)?.size.z else { return false }
        return center(head).z < center(from: low, to: neck, within: half).z - size * 0.02
    }
}
