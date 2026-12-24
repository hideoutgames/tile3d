import simd
@testable import Tile3D

/// Bodies with proportions and things that nobody chose, so that the rules do not only fit the ones that somebody thought of.
extension Specimen {
    /// The same number always gives the same body.
    static func person(byChance number: Int) -> Specimen {
        var dice = Dice(UInt64(number + 1))
        func roll(_ range: ClosedRange<Int>) -> Float { Float(dice.roll(range)) }
        func happens(_ percent: Int) -> Bool { dice.roll(0...99) < percent }

        let legWidth = roll(2...6), gap = happens(50) ? 0 : roll(1...2), hips = roll(4...22), legDepth = roll(2...6)
        let half = max(legWidth + gap + roll(0...3), 3), shoulders = hips + roll(8...18), depth = legDepth + roll(0...3), neck = happens(30) ? roll(1...3) : 0
        let isBig = happens(25), headHalf = isBig ? roll(6...11) : roll(3...5), headDepth = headHalf + roll(-1...1), low = shoulders + neck, top = low + (isBig ? roll(10...15) : roll(6...9))
        let front = depth / 2, leg = legDepth / 2
        var boxes = both(.leg, gap, 0, -leg, gap + legWidth, hips, leg) + one(.body, -half, hips, -front, half, shoulders, front) + one(.head, -headHalf, low, -headDepth, headHalf, top, headDepth)
        if neck > 0 { boxes += one(.neck, -1, shoulders, -1, 1, low, 1) }
        var joints: [Spot: Place] = [.neck: SIMD3(0, shoulders + neck / 2, 0), .hip: SIMD3(gap + legWidth / 2, hips, 0), .sole: SIMD3(gap + legWidth / 2, 0, 0)]

        let thick = roll(2...4), arm = min(roll(2...4), depth) / 2, length = ((shoulders - hips) * roll(70...120) / 100).rounded(), y = shoulders - 1 - thick / 2, pose = dice.roll(0...9)
        let shoulder: Place, hand: Place
        switch pose {
        case 0, 1:
            // To the sides.
            boxes += both(.arm, half, shoulders - thick - 1, -arm, half + length, shoulders - 1, arm)
            (shoulder, hand) = (SIMD3(half, y, 0), SIMD3(half + length, y, 0))
        case 2:
            // Forward.
            boxes += both(.arm, half, shoulders - thick - 1, -arm, half + thick, shoulders - 1, arm + length)
            (shoulder, hand) = (SIMD3(half + thick / 2, y, 0), SIMD3(half + thick / 2, y, arm + length))
        case 3 where headHalf <= half:
            // Up, beside the head.
            boxes += both(.arm, half, shoulders - thick, -arm, half + thick, shoulders - thick + length, arm)
            (shoulder, hand) = (SIMD3(half + thick / 2, shoulders - thick / 2, 0), SIMD3(half + thick / 2, shoulders - thick + length, 0))
        default:
            // Down, with or without a gap.
            let space: Float = happens(25) ? 1 : 0, x = half + space
            boxes += both(.arm, x, shoulders - length, -arm, x + thick, shoulders, arm)
            if space > 0 { boxes += both(.arm, half, shoulders - 2, -arm, x, shoulders, arm) }
            (shoulder, hand) = (SIMD3(x + thick / 2, shoulders - min(thick, length / 2) / 2, 0), SIMD3(x + thick / 2, shoulders - length, 0))
        }
        (joints[.shoulder], joints[.hand]) = (shoulder, hand)

        if happens(20) { boxes += things(one(.head, -headHalf - 3, top - 1, -headDepth - 3, headHalf + 3, top, headDepth + 3) + one(.head, -headHalf + 1, top, -headDepth + 1, headHalf - 1, top + 4, headDepth - 1)) }
        if happens(15) { boxes += things(one(.body, -half, happens(50) ? 2 : hips, -front - 2, half, shoulders, -front)) }
        if happens(15) { boxes += things(one(.body, -half + 1, hips + 2, -front - 4, half - 1, shoulders - 1, -front)) }
        if happens(20) { boxes += things(right(.hand, -hand.x - 1, hand.y, hand.z + (pose == 2 ? 0 : arm), -hand.x + 1, hand.y + 2, hand.z + arm + roll(10...20))) }
        if happens(15), pose > 3 { boxes += things(left(.hand, hand.x + thick / 2, hand.y - 2, -5, hand.x + thick / 2 + 1, hand.y + (shoulders - hips) * 0.6, 5)) }
        if happens(20) { boxes += both(.foot, gap, 0, leg, gap + legWidth, min(3, (hips / 2).rounded()), leg + roll(1...5)) }
        if happens(15) { boxes += things(both(.head, headHalf - 2, top, -1, headHalf - 1, top + 3, 1)) }
        return Specimen(name: "person \(number)", kind: .person, boxes: boxes, joints: joints).standing(onPlate: happens(10))
    }

    static func animal(byChance number: Int) -> Specimen {
        var dice = Dice(UInt64(number + 5001))
        func roll(_ range: ClosedRange<Int>) -> Float { Float(dice.roll(range)) }
        func happens(_ percent: Int) -> Bool { dice.roll(0...99) < percent }

        let legWidth = roll(2...5), gap = happens(30) ? 0 : roll(1...3), belly = roll(3...16), half = max(gap + legWidth + roll(-1...2), 3), back = belly + roll(6...12), length = roll(9...20)
        let front = length - roll(0...2)
        var boxes = both(.foreleg, gap, 0, front - legWidth, gap + legWidth, belly, front) + both(.leg, gap, 0, -front, gap + legWidth, belly, -front + legWidth) + one(.body, -half, belly, -length, half, back, length)
        var joints: [Spot: Place] = [.foreHip: SIMD3(gap + legWidth / 2, belly, front - legWidth / 2), .hip: SIMD3(gap + legWidth / 2, belly, -front + legWidth / 2)]

        let headHalf = roll(2...Int(half) + 1), size = roll(5...9), snout = roll(5...9), low: Place
        if happens(35) {
            let neck = roll(5...18), thin = max(min(headHalf - 1, 3), 1)
            boxes += one(.neck, -thin, back - 2, length - 4, thin, back + neck, length)
            low = SIMD3(0, back + neck - 1, length - 4)
            joints[.neck] = SIMD3(0, low.y, length - 2)
        } else {
            low = SIMD3(0, back - ((back - belly) * (happens(50) ? 0.4 : 0.7)).rounded(.down) - roll(1...4), length)
            joints[.neck] = SIMD3(0, (low.y + min(back, low.y + size)) / 2, length)
        }
        boxes += one(.head, -headHalf, low.y, low.z, headHalf, low.y + size, low.z + snout)
        if happens(50) { boxes += things(both(.head, max(headHalf - 2, 0), low.y + size, low.z + 1, headHalf, low.y + size + roll(1...4), low.z + 2)) }
        if happens(40) { boxes += things(one(.head, -1, low.y, low.z + snout, 1, low.y + 3, low.z + snout + 3)) }

        switch dice.roll(0...3) {
        case 0:
            let long = roll(4...16)
            boxes += one(.tail, -1, back - 3, -length - long, 1, back - 1, -length)
            (joints[.tail], joints[.tailTip]) = (SIMD3(0, back - 2, -length), SIMD3(0, back - 2, -length - long))
        case 1:
            let long = roll(4...12)
            boxes += one(.tail, -1, back - 2, -length - 2, 1, back - 2 + long, -length)
            (joints[.tail], joints[.tailTip]) = (SIMD3(0, back - 1, -length), SIMD3(0, back - 2 + long, -length - 1))
        case 2:
            let long = roll(5...Int(back) - 2)
            boxes += one(.tail, -1, back - 1 - long, -length - 2, 1, back - 1, -length)
            (joints[.tail], joints[.tailTip]) = (SIMD3(0, back - 1.5, -length - 1), SIMD3(0, back - 1 - long, -length - 1))
        default: break
        }
        if happens(20) { boxes += things(one(.body, -half - 1, back - 4, -4, half + 1, back + 1, 3)) }
        return Specimen(name: "animal \(number)", kind: .animal, boxes: boxes, joints: joints).standing(onPlate: happens(10))
    }

    static func bird(byChance number: Int) -> Specimen {
        var dice = Dice(UInt64(number + 9001))
        func roll(_ range: ClosedRange<Int>) -> Float { Float(dice.roll(range)) }
        func happens(_ percent: Int) -> Bool { dice.roll(0...99) < percent }

        let gap = roll(1...2), legWidth = roll(1...2), low = roll(1...14), half = gap + legWidth + roll(1...3), top = low + roll(6...12), long = roll(4...9)
        var boxes = both(.leg, gap, 0, -1, gap + legWidth, low, 1) + one(.body, -half, low, -long, half, top, long)
        var joints: [Spot: Place] = [.hip: SIMD3(gap + legWidth / 2, low, 0)]

        let headHalf = roll(2...Int(half)), size = roll(5...7), front = long + roll(0...3)
        if happens(30) {
            let neck = roll(4...14)
            boxes += one(.neck, -1, top - 1, long - 3, 1, top + neck, long - 1) + one(.head, -headHalf, top + neck - 1, long - 4, headHalf, top + neck - 1 + size, long + 2)
            boxes += things(one(.head, -1, top + neck + 1, long + 2, 1, top + neck + 3, long + 5))
            joints[.neck] = SIMD3(0, top, long - 2)
        } else {
            boxes += one(.head, -headHalf, top, front - 6, headHalf, top + size, front) + things(one(.head, -1, top + 2, front, 1, top + 4, front + 3))
            joints[.neck] = SIMD3(0, top, (front - 6 + long) / 2)
        }

        switch dice.roll(0...2) {
        case 0:
            let span = roll(6...16), wide = roll(3...Int(long))
            boxes += both(.wing, half, top - 3, -wide, half + span, top - 2, wide)
            (joints[.shoulder], joints[.hand]) = (SIMD3(half, top - 2.5, 0), SIMD3(half + span, top - 2.5, 0))
        case 1:
            let deep = roll(3...Int(top - low) - 2)
            boxes += both(.wing, half, top - 1 - deep, -long - 1, half + 1, top - 1, long - 3)
            (joints[.shoulder], joints[.hand]) = (SIMD3(half + 0.5, top - 1.5, -2), SIMD3(half + 0.5, top - 1 - deep, -2))
        default:
            let tall = roll(8...16)
            boxes += both(.wing, half, top - 2, -3, half + 1, top - 2 + tall, 3)
            (joints[.shoulder], joints[.hand]) = (SIMD3(half + 0.5, top - 1.5, 0), SIMD3(half + 0.5, top - 2 + tall, 0))
        }
        if happens(80) {
            boxes += one(.tail, -2, top - 3, -long - roll(3...9), 2, top - 1, -long)
            joints[.tail] = SIMD3(0, top - 2, -long)
        }
        return Specimen(name: "bird \(number)", kind: .bird, boxes: boxes, joints: joints)
    }

    /// The same body on a wide plate, two pixels higher.
    private func standing(onPlate isOnPlate: Bool) -> Specimen {
        guard isOnPlate else { return self }
        var result = self
        let size = ModelShape.Box(boxes.flatMap { [$0.low, $0.high] })!.size, reach = max(size.x, size.z) / 2 + 8, up = Place(0, 2, 0)
        result.boxes = boxes.map { box in
            var box = box
            (box.low, box.high, box.pivot) = (box.low + up, box.high + up, box.pivot + up)
            return box
        } + Self.one(.ground, -reach, 0, -reach, reach, 2, reach)
        result.joints = joints.mapValues { $0 + up }
        return result
    }
}
