import Foundation
import simd
@testable import Tile3D

/// The bodies that people build, one after the other.
extension Specimen {
    // MARK: Boxes

    /// Low corner first, then the high one.
    static func one(_ part: Part, _ x0: Float, _ y0: Float, _ z0: Float, _ x1: Float, _ y1: Float, _ z1: Float) -> [Box] {
        [Box(low: SIMD3(x0, y0, z0), high: SIMD3(x1, y1, z1), part: part)]
    }

    /// The same on both sides.
    static func both(_ part: Part, _ x0: Float, _ y0: Float, _ z0: Float, _ x1: Float, _ y1: Float, _ z1: Float) -> [Box] {
        var box = Box(low: SIMD3(x0, y0, z0), high: SIMD3(x1, y1, z1), part: part)
        box.side = 1
        return [box, box.mirrored]
    }

    static func left(_ part: Part, _ x0: Float, _ y0: Float, _ z0: Float, _ x1: Float, _ y1: Float, _ z1: Float) -> [Box] {
        Array(both(part, x0, y0, z0, x1, y1, z1).prefix(1))
    }

    static func right(_ part: Part, _ x0: Float, _ y0: Float, _ z0: Float, _ x1: Float, _ y1: Float, _ z1: Float) -> [Box] {
        var box = Box(low: SIMD3(x0, y0, z0), high: SIMD3(x1, y1, z1), part: part)
        box.side = -1
        return [box]
    }

    static func things(_ boxes: [Box]) -> [Box] {
        boxes.map { box in
            var box = box
            box.isThing = true
            return box
        }
    }

    /// Turns boxes on both sides alike. Positive angles lift the left side.
    static func turned(_ boxes: [Box], _ degrees: Float, _ axis: SIMD3<Float> = .forward, around pivot: SIMD3<Float>) -> [Box] {
        boxes.map { box in
            var box = box
            let isRight = box.side < 0
            let angle = degrees * .pi / 180
            if isRight {
                box.pivot = pivot * SIMD3(-1, 1, 1)
                box.turn = simd_quatf(angle: angle, axis: simd_normalize(axis * SIMD3(1, -1, -1)))
            } else {
                box.pivot = pivot
                box.turn = simd_quatf(angle: angle, axis: simd_normalize(axis))
            }
            return box
        }
    }

    // MARK: People

    private static let legs = both(.leg, 0, 0, -2, 4, 12, 2), torso = one(.body, -4, 12, -2, 4, 24, 2), arms = both(.arm, 4, 12, -2, 8, 24, 2), head = one(.head, -4, 24, -4, 4, 32, 4)
    private static let figure = legs + torso + arms + head
    private static let figureJoints: [Spot: Place] = [.neck: SIMD3(0, 24, 0), .shoulder: SIMD3(6, 22, 0), .hand: SIMD3(6, 12, 0), .hip: SIMD3(2, 12, 0), .sole: SIMD3(2, 0, 0)]

    private static func person(_ name: String, _ boxes: [Box], _ joints: [Spot: Place] = figureJoints, without: Set<BoneRole> = [], hasOneArm: Bool = false) -> Specimen {
        Specimen(name: name, kind: .person, boxes: boxes, joints: joints, without: without, hasOneArm: hasOneArm)
    }

    private static func joints(neck: Float, shoulder: Place? = nil, hand: Place? = nil, hip: Place? = nil, sole: Place? = nil, z: Float = 0) -> [Spot: Place] {
        var result: [Spot: Place] = [.neck: SIMD3(0, neck, z)]
        (result[.shoulder], result[.hand], result[.hip], result[.sole]) = (shoulder, hand, hip, sole)
        return result
    }

    static let people: [Specimen] = [
        person("figure", figure),
        person("wizard", one(.body, -5, 8, -3, 5, 22, 3) + one(.body, -6, 0, -4, 6, 8, 4) + both(.arm, 5, 12, -2, 8, 21, 2) + one(.head, -4, 22, -4, 4, 30, 4)
            + things(one(.head, -3, 17, 3, 3, 24, 5) + one(.head, -7, 30, -7, 7, 31, 7) + one(.head, -4, 31, -4, 4, 35, 4) + one(.head, -2, 35, -2, 2, 40, 2)),
            joints(neck: 22, shoulder: SIMD3(6.5, 19.5, 0), hand: SIMD3(6.5, 12, 0)), without: [.thigh, .shin, .foot]),
        person("dress", both(.leg, 1, 0, -2, 4, 8, 2) + one(.body, -6, 8, -4, 6, 16, 4) + one(.body, -4, 16, -2, 4, 24, 2) + both(.arm, 4, 14, -1, 6, 24, 1) + head
            + things(one(.head, -4, 18, -5, 4, 32, -4)),
            joints(neck: 24, shoulder: SIMD3(5, 23, 0), hand: SIMD3(5, 14, 0), hip: SIMD3(2.5, 8, 0), sole: SIMD3(2.5, 0, 0))),
        person("coat", both(.leg, 1, 0, -2, 4, 13, 2) + one(.body, -5, 5, -3, 5, 24, 3) + both(.arm, 5, 12, -2, 8, 24, 2) + head,
            joints(neck: 24, shoulder: SIMD3(6.5, 22.5, 0), hand: SIMD3(6.5, 12, 0), hip: SIMD3(2.5, 10, 0), sole: SIMD3(2.5, 0, 0))),
        person("cape", figure + things(one(.body, -5, 3, -4, 5, 24, -2))),
        person("loose cape", figure + things(one(.body, -6, 2, -6, 6, 24, -5))),
        person("backpack", figure + things(one(.body, -3, 14, -6, 3, 23, -2))),
        person("sombrero", figure + things(one(.head, -10, 31, -10, 10, 32, 10) + one(.head, -4, 32, -4, 4, 36, 4))),
        person("viking", figure + things(one(.head, -5, 28, -5, 5, 34, 5) + both(.head, 5, 30, -1, 8, 32, 1) + both(.head, 7, 32, -1, 9, 37, 1))),
        person("long hair", figure + things(one(.head, -5, 14, -6, 5, 33, -4) + both(.head, 4, 22, -4, 5, 33, 2))),
        person("dwarf", both(.leg, 1, 0, -3, 5, 6, 3) + one(.body, -7, 6, -4, 7, 18, 4) + both(.arm, 7, 7, -2, 11, 18, 2) + one(.head, -5, 18, -4, 5, 27, 5)
            + things(one(.head, -4, 10, 4, 4, 20, 6) + one(.head, -6, 25, -5, 6, 30, 6) + right(.hand, -10, 2, 2, -8, 22, 4) + right(.hand, -13, 18, 2, -5, 23, 4)),
            joints(neck: 18, shoulder: SIMD3(9, 16, 0), hand: SIMD3(9, 7, 0), hip: SIMD3(3, 6, 0), sole: SIMD3(3, 0, 0))),
        person("knight", figure + things(left(.hand, 8, 8, -5, 9, 24, 5) + right(.hand, -7, 11, 2, -5, 13, 20) + one(.head, -1, 32, -5, 1, 36, 3))),
        person("zombie", legs + torso + head + both(.arm, 4, 20, -2, 8, 24, 14),
            joints(neck: 24, shoulder: SIMD3(6, 22, 0), hand: SIMD3(6, 22, 14), hip: SIMD3(2, 12, 0), sole: SIMD3(2, 0, 0))),
        person("cheering", legs + torso + both(.arm, 4, 21, -2, 8, 36, 2) + one(.head, -3, 25, -3, 3, 32, 3) + one(.neck, -1, 24, -1, 1, 25, 1),
            joints(neck: 24.5, shoulder: SIMD3(6, 22.5, 0), hand: SIMD3(6, 36, 0), hip: SIMD3(2, 12, 0), sole: SIMD3(2, 0, 0))),
        person("one arm", legs + torso + head + left(.arm, 4, 12, -2, 8, 24, 2), hasOneArm: true),
        person("no neck", both(.leg, 1, 0, -3, 5, 6, 3) + one(.trunk, -6, 6, -4, 6, 28, 4) + both(.arm, 6, 9, -2, 8, 16, 2) + things(one(.trunk, -4, 19, 4, 4, 24, 5)),
            joints(neck: 17.5, shoulder: SIMD3(7, 15, 0), hand: SIMD3(7, 9, 0), hip: SIMD3(3, 6, 0), sole: SIMD3(3, 0, 0))),
        person("long neck", legs + torso + arms + one(.neck, -1, 24, -1, 1, 32, 1) + one(.head, -3, 32, -3, 3, 38, 3),
            joints(neck: 28, shoulder: SIMD3(6, 22, 0), hand: SIMD3(6, 12, 0), hip: SIMD3(2, 12, 0), sole: SIMD3(2, 0, 0))),
        person("big shoes", figure + things(both(.foot, 0, 0, 2, 4, 3, 10))),
        person("devil", figure + things(one(.body, -1, 12, -12, 1, 14, -2) + both(.head, 1, 32, -1, 3, 35, 1))),
        person("stubby", both(.leg, 1, 0, -2, 4, 2, 3) + one(.trunk, -7, 2, -6, 7, 16, 6) + both(.arm, 7, 7, -2, 10, 11, 2),
            [.hip: SIMD3(2.5, 2, 0), .shoulder: SIMD3(8.5, 10, 0), .hand: SIMD3(8.5, 7, 0)]),
        person("long legs", both(.leg, 1, 0, -1, 3, 20, 1) + one(.body, -3, 20, -2, 3, 28, 2) + both(.arm, 3, 16, -1, 5, 28, 1) + one(.head, -3, 28, -3, 3, 34, 3),
            joints(neck: 28, shoulder: SIMD3(4, 27, 0), hand: SIMD3(4, 16, 0), hip: SIMD3(2, 20, 0), sole: SIMD3(2, 0, 0))),
        person("pauldrons", figure + things(both(.shoulder, 3, 21, -3, 10, 26, 3))),
        person("big head", both(.leg, 1, 0, -2, 4, 5, 2) + one(.body, -4, 5, -3, 4, 13, 3) + both(.arm, 4, 7, -1, 6, 13, 1) + one(.head, -9, 13, -8, 9, 31, 8) + things(both(.head, 9, 20, -2, 11, 25, 2)),
            joints(neck: 13, shoulder: SIMD3(5, 12, 0), hand: SIMD3(5, 7, 0), hip: SIMD3(2.5, 5, 0), sole: SIMD3(2.5, 0, 0))),
        person("three blocks", both(.leg, 0, 0, -4, 8, 8, 4) + one(.body, -8, 8, -4, 8, 24, 4) + one(.head, -6, 24, -6, 6, 36, 6),
            joints(neck: 24, hip: SIMD3(4, 8, 0), sole: SIMD3(4, 0, 0)), without: [.upperArm, .forearm]),
        person("floating hands", both(.foot, 1, 0, -2, 5, 3, 5) + one(.body, -4, 8, -3, 4, 19, 3) + one(.head, -4, 22, -4, 4, 30, 4) + both(.hand, 8, 9, -2, 12, 13, 2),
            joints(neck: 20.5, shoulder: SIMD3(9, 17, 0), hand: SIMD3(10, 9, 0), hip: SIMD3(3, 7, 0), sole: SIMD3(3, 0, 1.5))),
        person("on a plate", lifted(figure, 2) + one(.ground, -10, 0, -10, 10, 2, 10), figureJoints.mapValues { $0 + SIMD3(0, 2, 0) }),
        person("on a floor", lifted(figure, 1) + one(.ground, -24, 0, -24, 24, 1, 24), figureJoints.mapValues { $0 + SIMD3(0, 1, 0) }),
        person("tiny", both(.leg, 0, 0, -1, 2, 5, 1) + one(.body, -2, 5, -1, 2, 11, 1) + both(.arm, 2, 5, -1, 3, 11, 1) + one(.head, -2, 11, -2, 2, 16, 2),
            joints(neck: 11, shoulder: SIMD3(2.5, 10.5, 0), hand: SIMD3(2.5, 5, 0), hip: SIMD3(1, 5, 0), sole: SIMD3(1, 0, 0))),
        person("robot", robot, joints(neck: 122, shoulder: SIMD3(38, 116, 0), hand: SIMD3(38, 44, 0), hip: SIMD3(14, 70, 0), sole: SIMD3(14, 0, 0))),
        person("arms out", legs + torso + head + both(.arm, 4, 20, -2, 17, 24, 2),
            joints(neck: 24, shoulder: SIMD3(4, 22, 0), hand: SIMD3(17, 22, 0), hip: SIMD3(2, 12, 0), sole: SIMD3(2, 0, 0))),
        person("arms slanted", legs + torso + head + turned(both(.arm, 4, 11, -2, 8, 24, 2), 45, around: SIMD3(4, 24, 0)),
            joints(neck: 24, shoulder: SIMD3(6, 23, 0), hand: SIMD3(14.6, 16.2, 0), hip: SIMD3(2, 12, 0), sole: SIMD3(2, 0, 0))),
        person("arms up", legs + torso + head + turned(both(.arm, 4, 20, -2, 17, 24, 2), 45, around: SIMD3(4, 20, 0)),
            joints(neck: 24, shoulder: SIMD3(3.5, 22, 0), hand: SIMD3(11.8, 30.6, 0), hip: SIMD3(2, 12, 0), sole: SIMD3(2, 0, 0))),
        person("gorilla", both(.leg, 1, 0, -3, 6, 9, 3) + one(.body, -8, 9, -5, 8, 26, 5) + both(.arm, 8, 0, -3, 13, 24, 4) + one(.head, -4, 24, 1, 4, 33, 9),
            joints(neck: 26, shoulder: SIMD3(10.5, 21.5, 0.5), hand: SIMD3(10.5, 0, 0.5), hip: SIMD3(3.5, 9, 0), sole: SIMD3(3.5, 0, 0), z: 2)),
        person("staff", figure + things(right(.hand, -7, 0, 2, -5, 38, 4))),
        person("spear", figure + things(right(.hand, -7, 14, -16, -5, 16, 20))),
        person("angel", figure + things(both(.body, 1, 18, -5, 4, 22, -2) + both(.body, 4, 12, -5, 18, 32, -4))),
        person("skeleton", both(.leg, 1, 0, -1, 3, 12, 1) + one(.body, -3, 12, -1, 3, 14, 1) + one(.body, -1, 14, -1, 1, 24, 1) + one(.body, -4, 16, -2, 4, 17, 2) + one(.body, -4, 19, -2, 4, 20, 2)
            + one(.body, -6, 22, -1, 6, 23, 1) + both(.arm, 5, 10, -1, 7, 23, 1) + head,
            joints(neck: 24, shoulder: SIMD3(6, 22, 0), hand: SIMD3(6, 10, 0), hip: SIMD3(2, 12, 0), sole: SIMD3(2, 0, 0))),
        person("snowman", one(.body, -7, 0, -7, 7, 12, 7) + one(.body, -5, 12, -5, 5, 21, 5) + one(.head, -4, 21, -4, 4, 28, 4) + things(one(.head, -5, 28, -5, 5, 29, 5) + one(.head, -3, 29, -3, 3, 34, 3) + one(.head, -1, 24, 4, 1, 25, 8))
            + both(.arm, 5, 16, -1, 14, 17, 1),
            joints(neck: 21, shoulder: SIMD3(5, 16.5, 0), hand: SIMD3(14, 16.5, 0)), without: [.thigh, .shin, .foot]),
        person("king", both(.leg, 2, 0, -3, 7, 6, 3) + one(.body, -9, 6, -8, 9, 22, 8) + both(.arm, 9, 10, -2, 12, 21, 2) + one(.head, -4, 22, -4, 4, 30, 4)
            + things(one(.head, -4, 30, -4, 4, 33, 4) + one(.body, -9, 1, -10, 9, 22, -8)),
            joints(neck: 22, shoulder: SIMD3(10.5, 19.5, 0), hand: SIMD3(10.5, 10, 0), hip: SIMD3(4.5, 6, 0), sole: SIMD3(4.5, 0, 0))),
        person("pony tail", figure + things(one(.head, -1, 16, -8, 1, 30, -4))),
        person("two swords", figure + things(both(.hand, 5, 12, 2, 7, 30, 4))),
        person("hood", figure + things(one(.head, -5, 22, -5, 5, 34, 5))),
        person("details", figure + things(one(.body, -5, 12, -3, 5, 14, 3) + one(.body, -1, 12, 3, 1, 14, 4) + both(.head, 1, 27, 4, 3, 29, 5) + one(.head, -1, 25, 4, 1, 27, 6) + both(.leg, 0, 5, 2, 4, 8, 3)
            + both(.arm, 4, 13, 2, 8, 15, 3) + both(.head, 4, 26, -1, 5, 29, 1) + one(.head, -4, 32, -4, 4, 33, 4)))
    ]

    private static func lifted(_ boxes: [Box], _ height: Float) -> [Box] {
        boxes.map { box in
            var box = box
            (box.low.y, box.high.y, box.pivot.y) = (box.low.y + height, box.high.y + height, box.pivot.y + height)
            return box
        }
    }

    /// Parts with gaps between them, 160 pixels tall.
    private static var robot: [Box] {
        both(.leg, 6, 44, -8, 22, 70, 8) + both(.leg, 9, 40, -5, 19, 44, 5) + both(.leg, 5, 10, -9, 23, 39, 9) + both(.foot, 4, 0, -11, 24, 9, 19)
            + one(.body, -24, 71, -10, 24, 80, 10) + one(.body, -14, 81, -8, 14, 88, 8) + one(.body, -30, 89, -14, 30, 122, 14)
            + both(.arm, 31, 104, -10, 47, 122, 10) + both(.arm, 33, 84, -6, 43, 103, 6) + both(.arm, 35, 80, -4, 41, 84, 4) + both(.arm, 31, 54, -8, 45, 80, 8) + both(.hand, 33, 44, -5, 43, 53, 5)
            + one(.neck, -8, 122, -8, 8, 127, 8) + one(.head, -14, 128, -14, 14, 150, 14) + things(one(.head, -1, 150, -1, 1, 160, 1) + one(.body, -18, 92, -28, 18, 118, -14))
    }

    // MARK: Animals

    private static func animal(_ name: String, _ boxes: [Box], fore: Place? = nil, back: Place? = nil, neck: Place? = nil, tail: Place? = nil, tip: Place? = nil, without: Set<BoneRole> = []) -> Specimen {
        var joints: [Spot: Place] = [:]
        (joints[.foreHip], joints[.hip], joints[.neck], joints[.tail], joints[.tailTip]) = (fore, back, neck, tail, tip)
        return Specimen(name: name, kind: .animal, boxes: boxes, joints: joints, without: without)
    }

    static let animals: [Specimen] = [
        animal("dog", both(.foreleg, 1, 0, 6, 4, 7, 9) + both(.leg, 1, 0, -8, 4, 7, -5) + one(.body, -4, 7, -9, 4, 14, 9) + one(.head, -3, 11, 9, 3, 18, 15)
            + things(one(.head, -1, 11, 15, 1, 14, 18) + both(.head, 2, 18, 10, 3, 20, 12)) + one(.tail, -1, 12, -16, 1, 14, -9),
            fore: SIMD3(2.5, 7, 7.5), back: SIMD3(2.5, 7, -6.5), neck: SIMD3(0, 12.5, 9), tail: SIMD3(0, 13, -9), tip: SIMD3(0, 13, -16)),
        animal("horse", both(.foreleg, 1, 0, 7, 4, 13, 10) + both(.leg, 1, 0, -10, 4, 13, -7) + one(.body, -5, 13, -11, 5, 22, 11) + one(.neck, -2, 20, 8, 2, 32, 12) + one(.head, -3, 30, 8, 3, 36, 18)
            + one(.tail, -1, 10, -14, 1, 21, -11),
            fore: SIMD3(2.5, 13, 8.5), back: SIMD3(2.5, 13, -8.5), neck: SIMD3(0, 31, 10), tail: SIMD3(0, 21, -12), tip: SIMD3(0, 10, -13)),
        animal("dachshund", both(.foreleg, 1, 0, 10, 3, 3, 13) + both(.leg, 1, 0, -13, 3, 3, -10) + one(.body, -3, 3, -15, 3, 9, 15) + one(.head, -3, 7, 15, 3, 13, 21)
            + things(one(.head, -1, 7, 21, 1, 9, 24) + both(.head, 3, 6, 16, 4, 12, 19)) + one(.tail, -1, 7, -21, 1, 9, -15),
            fore: SIMD3(2, 3, 11.5), back: SIMD3(2, 3, -11.5), neck: SIMD3(0, 8.5, 15), tail: SIMD3(0, 8, -15), tip: SIMD3(0, 8, -21)),
        animal("giraffe", both(.foreleg, 1, 0, 5, 3, 20, 7) + both(.leg, 1, 0, -7, 3, 20, -5) + one(.body, -4, 20, -8, 4, 28, 8) + one(.neck, -1, 26, 6, 1, 48, 8) + one(.head, -2, 46, 6, 2, 51, 15)
            + things(both(.head, 1, 51, 6, 2, 54, 7)) + one(.tail, -1, 14, -9, 1, 26, -8),
            fore: SIMD3(2, 20, 6), back: SIMD3(2, 20, -6), neck: SIMD3(0, 47, 7), tail: SIMD3(0, 26, -8.5), tip: SIMD3(0, 14, -8.5)),
        animal("grazing cow", both(.foreleg, 2, 0, 6, 5, 9, 9) + both(.leg, 2, 0, -10, 5, 9, -7) + one(.body, -5, 9, -11, 5, 20, 11) + one(.neck, -2, 7, 11, 2, 16, 14) + one(.head, -3, 1, 12, 3, 8, 18)
            + things(both(.head, 3, 7, 13, 5, 8, 14) + one(.body, -2, 7, -7, 2, 9, -3)) + one(.tail, -1, 5, -12, 0, 19, -11),
            fore: SIMD3(3.5, 9, 7.5), back: SIMD3(3.5, 9, -8.5), neck: SIMD3(0, 11, 12), tail: SIMD3(0, 19, -11.5), tip: SIMD3(0, 5, -11.5)),
        animal("crocodile", both(.foreleg, 5, 0, 5, 8, 3, 8) + both(.leg, 5, 0, -8, 8, 3, -5) + one(.body, -5, 1, -10, 5, 7, 10) + one(.head, -4, 2, 10, 4, 6, 22) + things(both(.head, 1, 6, 11, 3, 8, 13))
            + one(.tail, -3, 1, -20, 3, 6, -10) + one(.tail, -2, 1, -30, 2, 4, -20) + one(.tail, -1, 1, -38, 1, 3, -30),
            fore: SIMD3(6, 3, 6.5), back: SIMD3(6, 3, -6.5), neck: SIMD3(0, 4, 10), tail: SIMD3(0, 3.5, -10), tip: SIMD3(0, 2, -38)),
        animal("frog", both(.leg, 5, 0, -6, 8, 5, 2) + both(.foreleg, 3, 0, 5, 5, 3, 8) + one(.body, -5, 1, -5, 5, 8, 5) + one(.head, -5, 5, 4, 5, 10, 9) + things(both(.head, 2, 10, 5, 5, 12, 8)),
            fore: SIMD3(4, 3, 6.5), back: SIMD3(6.5, 4, -1), neck: SIMD3(0, 7, 4.5)),
        animal("mouse", both(.foreleg, 1, 0, 2, 3, 2, 5) + both(.leg, 1, 0, -5, 3, 2, -2) + one(.body, -4, 2, -6, 4, 9, 5) + one(.head, -3, 4, 5, 3, 10, 10) + things(both(.head, 1, 9, 6, 7, 16, 7) + one(.head, -1, 5, 10, 1, 7, 12))
            + one(.tail, -1, 3, -18, 0, 4, -6),
            fore: SIMD3(2, 2, 3.5), back: SIMD3(2, 2, -3.5), neck: SIMD3(0, 6, 5), tail: SIMD3(0, 3.5, -6), tip: SIMD3(0, 3.5, -18)),
        animal("elephant", both(.foreleg, 1, 0, 5, 7, 12, 11) + both(.leg, 1, 0, -11, 7, 12, -5) + one(.body, -8, 10, -12, 8, 27, 12) + one(.head, -6, 15, 12, 6, 29, 22)
            + things(one(.head, -2, 3, 22, 2, 22, 26) + both(.head, 6, 13, 13, 12, 27, 15) + both(.head, 3, 13, 20, 5, 15, 27)) + one(.tail, -1, 10, -14, 1, 23, -12),
            fore: SIMD3(4, 11, 8), back: SIMD3(4, 11, -8), neck: SIMD3(0, 20, 12), tail: SIMD3(0, 23, -13), tip: SIMD3(0, 10, -13)),
        animal("legs together", both(.foreleg, 0, 0, 5, 3, 8, 8) + both(.leg, 0, 0, -8, 3, 8, -5) + one(.body, -4, 8, -9, 4, 15, 9) + one(.head, -3, 13, 8, 3, 20, 15) + one(.tail, -1, 13, -14, 1, 15, -9),
            fore: SIMD3(1.5, 8, 6.5), back: SIMD3(1.5, 8, -6.5), neck: SIMD3(0, 14.5, 9), tail: SIMD3(0, 14, -9), tip: SIMD3(0, 14, -14)),
        animal("saddle", both(.foreleg, 1, 0, 7, 4, 13, 10) + both(.leg, 1, 0, -10, 4, 13, -7) + one(.body, -5, 13, -11, 5, 22, 11) + one(.neck, -2, 20, 8, 2, 32, 12) + one(.head, -3, 30, 8, 3, 36, 18)
            + things(one(.body, -6, 15, -3, 6, 23, 4) + one(.body, -3, 23, -4, 3, 25, -2)) + one(.tail, -1, 10, -14, 1, 21, -11),
            fore: SIMD3(2.5, 13, 8.5), back: SIMD3(2.5, 13, -8.5), neck: SIMD3(0, 31, 10), tail: SIMD3(0, 21, -12), tip: SIMD3(0, 10, -13)),
        animal("cat", both(.foreleg, 1, 0, 4, 3, 6, 6) + both(.leg, 1, 0, -7, 3, 6, -5) + one(.body, -3, 6, -8, 3, 12, 7) + one(.head, -4, 10, 6, 4, 17, 12) + things(both(.head, 2, 17, 8, 4, 19, 10))
            + one(.tail, -1, 10, -10, 1, 22, -8),
            fore: SIMD3(2, 6, 5), back: SIMD3(2, 6, -6), neck: SIMD3(0, 12, 7), tail: SIMD3(0, 11, -8.5), tip: SIMD3(0, 22, -9)),
        animal("pig", both(.foreleg, 1, 0, 4, 4, 3, 7) + both(.leg, 1, 0, -7, 4, 3, -4) + one(.body, -5, 3, -8, 5, 13, 8) + one(.head, -4, 5, 8, 4, 13, 13) + things(one(.head, -2, 6, 13, 2, 9, 15) + both(.head, 2, 13, 9, 4, 15, 10))
            + one(.tail, -1, 9, -10, 1, 11, -8),
            fore: SIMD3(2.5, 3, 5.5), back: SIMD3(2.5, 3, -5.5), neck: SIMD3(0, 8, 8), tail: SIMD3(0, 10, -8), tip: SIMD3(0, 10, -10)),
        animal("turtle", both(.foreleg, 5, 0, 3, 9, 2, 6) + both(.leg, 5, 0, -6, 9, 2, -3) + one(.body, -6, 1, -7, 6, 8, 7) + one(.head, -2, 2, 7, 2, 6, 12) + one(.tail, -1, 1, -9, 1, 2, -7),
            fore: SIMD3(6, 1.5, 4.5), back: SIMD3(6, 1.5, -4.5), neck: SIMD3(0, 4, 7), tail: SIMD3(0, 1.5, -7), tip: SIMD3(0, 1.5, -9)),
        animal("fox", both(.foreleg, 1, 0, 4, 3, 7, 6) + both(.leg, 1, 0, -6, 3, 7, -4) + one(.body, -3, 7, -7, 3, 13, 7) + one(.head, -4, 10, 7, 4, 17, 12) + things(one(.head, -1, 10, 12, 1, 12, 16) + both(.head, 2, 17, 8, 4, 20, 9))
            + one(.tail, -1, 9, -9, 1, 11, -7) + one(.tail, -3, 7, -20, 3, 12, -9),
            fore: SIMD3(2, 7, 5), back: SIMD3(2, 7, -5), neck: SIMD3(0, 12, 7), tail: SIMD3(0, 10, -7), tip: SIMD3(0, 9.5, -20)),
        animal("lion", both(.foreleg, 1, 0, 5, 4, 8, 8) + both(.leg, 1, 0, -9, 4, 8, -6) + one(.body, -4, 8, -10, 4, 16, 9) + things(one(.head, -7, 8, 7, 7, 22, 11)) + one(.head, -4, 11, 11, 4, 19, 17)
            + one(.tail, -1, 13, -20, 1, 14, -10) + one(.tail, -2, 12, -23, 2, 15, -20),
            fore: SIMD3(2.5, 8, 6.5), back: SIMD3(2.5, 8, -7.5), neck: SIMD3(0, 13, 8), tail: SIMD3(0, 13.5, -10), tip: SIMD3(0, 13.5, -23)),
        animal("fish", one(.trunk, -3, 4, -10, 3, 12, 10) + one(.trunk, -1, 12, -4, 1, 15, 4) + both(.trunk, 3, 6, 0, 6, 7, 4) + one(.tail, -1, 5, -12, 1, 11, -10) + one(.tail, -1, 2, -17, 1, 14, -12),
            tail: SIMD3(0, 8, -10), tip: SIMD3(0, 8, -17), without: [.thigh, .shin, .frontThigh, .frontShin]),
        animal("bull", both(.foreleg, 2, 0, 5, 6, 10, 9) + both(.leg, 1, 0, -11, 4, 10, -8) + one(.body, -7, 10, 1, 7, 26, 11) + one(.body, -5, 10, -12, 5, 21, 1) + one(.head, -4, 14, 11, 4, 22, 18)
            + things(both(.head, 4, 20, 13, 8, 22, 15) + both(.head, 7, 22, 13, 8, 25, 15)) + one(.tail, -1, 7, -13, 1, 20, -12),
            fore: SIMD3(4, 10, 7), back: SIMD3(2.5, 10, -9.5), neck: SIMD3(0, 18, 11), tail: SIMD3(0, 20, -12.5), tip: SIMD3(0, 7, -12.5)),
        animal("camel", both(.foreleg, 1, 0, 6, 4, 15, 9) + both(.leg, 1, 0, -9, 4, 15, -6) + one(.body, -5, 15, -10, 5, 25, 10) + one(.body, -3, 25, -7, 3, 30, -2) + one(.body, -3, 25, 1, 3, 30, 6)
            + one(.neck, -2, 17, 10, 2, 21, 16) + one(.neck, -2, 19, 13, 2, 33, 16) + one(.head, -3, 31, 13, 3, 36, 21) + one(.tail, -1, 13, -12, 1, 24, -10),
            fore: SIMD3(2.5, 15, 7.5), back: SIMD3(2.5, 15, -7.5), neck: SIMD3(0, 32, 14.5), tail: SIMD3(0, 24, -11), tip: SIMD3(0, 13, -11)),
        animal("sheep", both(.foreleg, 1, 0, 3, 3, 4, 5) + both(.leg, 1, 0, -6, 3, 4, -4) + one(.body, -5, 4, -8, 5, 14, 7) + one(.head, -2, 8, 7, 2, 14, 12) + things(one(.head, -3, 14, 6, 3, 16, 10) + both(.head, 2, 11, 8, 5, 12, 10)),
            fore: SIMD3(2, 4, 4), back: SIMD3(2, 4, -5), neck: SIMD3(0, 11, 7)),
        animal("blocky dog", both(.foreleg, 0, 0, 8, 8, 8, 16) + both(.leg, 0, 0, -16, 8, 8, -8) + one(.body, -8, 8, -16, 8, 24, 16) + one(.head, -8, 16, 16, 8, 32, 32),
            fore: SIMD3(4, 8, 12), back: SIMD3(4, 8, -12), neck: SIMD3(0, 20, 16))
    ]

    // MARK: Birds

    private static func bird(_ name: String, _ boxes: [Box], neck: Place, wing: Place? = nil, tip: Place? = nil, hip: Place? = nil, tail: Place? = nil, without: Set<BoneRole> = []) -> Specimen {
        var joints: [Spot: Place] = [.neck: neck]
        (joints[.shoulder], joints[.hand], joints[.hip], joints[.tail]) = (wing, tip, hip, tail)
        return Specimen(name: name, kind: .bird, boxes: boxes, joints: joints, without: without)
    }

    static let birds: [Specimen] = [
        bird("bird", both(.leg, 1, 0, -1, 2, 4, 1) + one(.body, -4, 4, -5, 4, 11, 5) + one(.head, -3, 11, 0, 3, 17, 6) + things(one(.head, -1, 13, 6, 1, 15, 9)) + both(.wing, 4, 8, -4, 12, 9, 4) + both(.wing, 12, 8, -3, 18, 9, 2)
            + one(.tail, -2, 8, -10, 2, 9, -5),
            neck: SIMD3(0, 11, 2), wing: SIMD3(4, 8.5, 0), tip: SIMD3(18, 8.5, 0), hip: SIMD3(1.5, 4, 0), tail: SIMD3(0, 8.5, -5)),
        bird("folded wings", both(.leg, 1, 0, -1, 2, 4, 1) + one(.body, -4, 4, -6, 4, 11, 6) + one(.head, -3, 10, 3, 3, 16, 9) + things(one(.head, -1, 12, 9, 1, 14, 12)) + both(.wing, 4, 5, -7, 5, 10, 4) + one(.tail, -2, 8, -11, 2, 10, -6),
            neck: SIMD3(0, 10.5, 5), wing: SIMD3(4.5, 9.5, -1.5), tip: SIMD3(4.5, 5, -1.5), hip: SIMD3(1.5, 4, 0), tail: SIMD3(0, 9, -6)),
        bird("wings up", both(.leg, 1, 0, -1, 2, 4, 1) + one(.body, -4, 4, -6, 4, 11, 6) + one(.head, -3, 10, 3, 3, 16, 9) + things(one(.head, -1, 12, 9, 1, 14, 12)) + both(.wing, 4, 9, -4, 5, 24, 4) + one(.tail, -2, 8, -11, 2, 10, -6),
            neck: SIMD3(0, 10.5, 5), wing: SIMD3(4.5, 10, 0), tip: SIMD3(4.5, 24, 0), hip: SIMD3(1.5, 4, 0), tail: SIMD3(0, 9, -6)),
        bird("duck", both(.foot, 1, 0, -2, 4, 1, 3) + both(.leg, 2, 1, -1, 3, 2, 0) + one(.body, -4, 2, -7, 4, 9, 7) + one(.neck, -1, 9, 3, 1, 14, 6) + one(.head, -2, 13, 2, 2, 19, 7) + things(one(.head, -2, 14, 7, 2, 15, 11))
            + both(.wing, 4, 4, -5, 5, 8, 4) + one(.tail, -2, 8, -10, 2, 10, -7),
            neck: SIMD3(0, 9, 4.5), wing: SIMD3(4.5, 7.5, -0.5), tip: SIMD3(4.5, 4, -0.5), hip: SIMD3(2.5, 2, 0), tail: SIMD3(0, 9, -7)),
        bird("ostrich", both(.leg, 1, 0, -1, 3, 18, 1) + both(.foot, 1, 0, 1, 3, 1, 4) + one(.body, -5, 18, -7, 5, 26, 7) + one(.neck, -1, 24, 5, 1, 42, 7) + one(.head, -2, 40, 4, 2, 45, 9) + things(one(.head, -1, 41, 9, 1, 43, 12))
            + both(.wing, 5, 20, -6, 6, 25, 4) + one(.tail, -3, 22, -11, 3, 26, -7),
            neck: SIMD3(0, 26, 6), wing: SIMD3(5.5, 24.5, -1), tip: SIMD3(5.5, 20, -1), hip: SIMD3(2, 18, 0), tail: SIMD3(0, 24, -7)),
        bird("owl", both(.foot, 1, 0, 0, 4, 2, 4) + one(.trunk, -5, 2, -4, 5, 18, 4) + things(both(.trunk, 1, 12, 4, 4, 15, 5) + one(.trunk, -1, 10, 4, 1, 12, 6) + both(.trunk, 3, 18, -1, 5, 20, 1)) + both(.wing, 5, 4, -3, 6, 13, 3),
            neck: SIMD3(0, 13, 0), wing: SIMD3(5.5, 12, 0), tip: SIMD3(5.5, 4, 0), hip: SIMD3(2.5, 2, 1)),
        bird("in the air", lifted(one(.body, -3, 4, -6, 3, 9, 6) + one(.head, -2, 7, 6, 2, 12, 11) + things(one(.head, -1, 8, 11, 1, 10, 13)) + both(.wing, 3, 7, -3, 11, 8, 4) + both(.wing, 11, 7, -2, 19, 8, 2) + one(.tail, -2, 7, -12, 2, 8, -6), 30),
            neck: SIMD3(0, 38.5, 6), wing: SIMD3(3, 37.5, 0), tip: SIMD3(19, 37.5, 0), tail: SIMD3(0, 37.5, -6), without: [.thigh, .shin]),
        bird("penguin", both(.foot, 1, 0, -1, 4, 1, 4) + one(.body, -5, 1, -4, 5, 14, 4) + one(.head, -4, 14, -4, 4, 21, 4) + things(one(.head, -1, 16, 4, 1, 18, 8)) + both(.wing, 5, 4, -2, 6, 13, 2) + one(.tail, -2, 1, -6, 2, 3, -4),
            neck: SIMD3(0, 14, 0), wing: SIMD3(5.5, 12, 0), tip: SIMD3(5.5, 4, 0), hip: SIMD3(2.5, 1, 0), tail: SIMD3(0, 2, -4)),
        bird("chicken", both(.leg, 1, 0, -1, 2, 5, 0) + one(.body, -4, 5, -6, 4, 13, 5) + one(.head, -2, 11, 3, 2, 20, 8) + things(one(.head, -1, 20, 3, 1, 23, 7) + one(.head, -1, 15, 8, 1, 17, 10) + one(.head, -1, 12, 8, 1, 15, 9))
            + both(.wing, 4, 7, -4, 5, 12, 3) + one(.tail, -1, 11, -10, 1, 19, -6),
            neck: SIMD3(0, 13, 5), wing: SIMD3(4.5, 11.5, -0.5), tip: SIMD3(4.5, 7, -0.5), hip: SIMD3(1.5, 5, -0.5), tail: SIMD3(0, 13, -6)),
        bird("eagle", both(.leg, 1, 0, -2, 3, 3, 0) + one(.body, -4, 3, -8, 4, 10, 7) + one(.head, -3, 9, 6, 3, 15, 12) + things(one(.head, -1, 10, 12, 1, 13, 15)) + both(.wing, 4, 8, -4, 14, 10, 5) + both(.wing, 14, 8, -5, 24, 9, 4)
            + both(.wing, 24, 8, -7, 34, 9, 1) + one(.tail, -3, 7, -16, 3, 8, -8),
            neck: SIMD3(0, 10, 7), wing: SIMD3(4, 9, 0), tip: SIMD3(34, 8.5, -3), hip: SIMD3(2, 3, -1), tail: SIMD3(0, 7.5, -8)),
        bird("parrot", both(.foot, 1, 0, -1, 3, 1, 2) + one(.body, -3, 1, -3, 3, 11, 3) + one(.head, -3, 11, -3, 3, 17, 4) + things(one(.head, -1, 12, 4, 1, 15, 6)) + both(.wing, 3, 1, -3, 4, 10, 2) + one(.tail, -1, -9, -4, 1, 2, -3),
            neck: SIMD3(0, 11, 0), wing: SIMD3(3.5, 9, 0), tip: SIMD3(3.5, 1, 0), hip: SIMD3(2, 1, 0), tail: SIMD3(0, 1.5, -3.5)),
        bird("blocky bird", both(.leg, 0, 0, -4, 4, 4, 4) + one(.body, -8, 4, -8, 8, 16, 8) + one(.head, -4, 16, 0, 4, 24, 8) + both(.wing, 8, 12, -8, 24, 16, 8),
            neck: SIMD3(0, 16, 2), wing: SIMD3(8, 14, 0), tip: SIMD3(24, 14, 0), hip: SIMD3(2, 4, 0))
    ]

    // MARK: Chains

    private static func chain(_ name: String, _ boxes: [Box], _ course: [Place]) -> Specimen { Specimen(name: name, kind: .chain, boxes: boxes, course: course) }

    static let chains: [Specimen] = [
        chain("snake", (0..<7).flatMap { index in
            let z = Float(index) * -4, half: Float = index == 0 ? 3 : index < 4 ? 2 : 1
            return one(.link, -half, 0, z - 4, half, half + 1, z)
        }, [SIMD3(0, 1.5, 0), SIMD3(0, 1, -28)]),
        chain("winding snake", (0..<13).flatMap { index in
            let x = (7 * sin(Float(index) * 0.55)).rounded(), z = Float(index) * -4, half: Float = index == 0 ? 4 : index < 9 ? 3 : 2
            return one(.link, x - half, 0, z - 4, x + half, half, z + 1)
        }, (0..<13).map { SIMD3((7 * sin(Float($0) * 0.55)).rounded(), 1.5, Float($0) * -4 - 1.5) }),
        chain("rope", one(.link, -3, 40, -3, 3, 43, 3) + (0..<5).flatMap { one(.link, -1, Float($0) * 7 + 5, -1, 1, Float($0) * 7 + 12, 1) } + one(.link, -2, 0, -2, 2, 5, 2), [SIMD3(0, 42, 0), .zero]),
        chain("crane", one(.link, -8, 0, -8, 8, 4, 8) + one(.link, -2, 4, -2, 2, 38, 2) + one(.link, -2, 38, -2, 2, 42, 34), [.zero, SIMD3(0, 40, 0), SIMD3(0, 40, 34)]),
        chain("tentacle", one(.link, -4, 0, -4, 4, 8, 4) + one(.link, -3, 8, -2, 3, 15, 4) + one(.link, -2, 15, 1, 2, 21, 6) + one(.link, -2, 19, 6, 2, 23, 13) + one(.link, -1, 18, 13, 1, 20, 20),
            [SIMD3(0, 0, 0), SIMD3(0, 11, 1), SIMD3(0, 19, 3.5), SIMD3(0, 21, 9.5), SIMD3(0, 19, 20)]),
        chain("curled tail", one(.link, -2, 4, -12, 2, 8, 0) + one(.link, -2, 5, -16, 2, 16, -12) + one(.link, -1, 13, -12, 1, 16, -5), [SIMD3(0, 6, 0), SIMD3(0, 6, -14), SIMD3(0, 14.5, -14), SIMD3(0, 14.5, -5)]),
        chain("arch", one(.link, -10, 0, -2, -6, 20, 2) + one(.link, -10, 20, -2, 10, 24, 2) + one(.link, 6, 0, -2, 10, 20, 2), [SIMD3(8, 0, 0), SIMD3(8, 22, 0), SIMD3(-8, 22, 0), SIMD3(-8, 0, 0)]),
        chain("loose links", (0..<8).flatMap { index in
            let y = Float(index) * 5
            return index % 2 == 0 ? one(.link, -2, y, -1, 2, y + 4, 1) : one(.link, -1, y, -2, 1, y + 4, 2)
        }, [SIMD3(0, 39, 0), .zero]),
        chain("train", one(.link, -4, 0, 0, 4, 9, 14) + (0..<4).flatMap { one(.link, -4, 0, Float($0) * -12 - 11, 4, 7, Float($0) * -12 - 1) }, [SIMD3(0, 4, 14), SIMD3(0, 3.5, -47)]),
        chain("tree", one(.link, -2, 0, -2, 2, 16, 2) + one(.link, -8, 16, -8, 8, 28, 8) + one(.link, -5, 28, -5, 5, 34, 5), [.zero, SIMD3(0, 34, 0)]),
        chain("worm", (0..<10).flatMap { one(.link, -2, 0, Float($0) * 4 - 20, 2, 4, Float($0) * 4 - 16) }, [SIMD3(0, 2, 20), SIMD3(0, 2, -20)])
    ]

    static let collection = people + animals + birds + chains
}
