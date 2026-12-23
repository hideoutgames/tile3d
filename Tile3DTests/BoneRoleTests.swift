import Foundation
import simd
import Testing
@testable import Tile3D

/// Skeletons the way that people and other apps build and name them. A star stands for the side.
private struct NamedRig: CustomTestStringConvertible {
    var app: String
    var sides = (left: "L", right: "R")
    /// Bones with their parents, seen on the left side and measured in heads. A person is six of them tall.
    var bones: [(name: String, parent: String?, head: SIMD3<Float>, tail: SIMD3<Float>)]

    var testDescription: String { app }

    func skeleton(turned facing: Facing = .front, at offset: SIMD3<Float> = .zero) -> Skeleton {
        var skeleton = Skeleton(), ids: [String: Int] = [:]
        func add(_ name: String, _ parent: String?, _ head: SIMD3<Float>, _ tail: SIMD3<Float>) {
            ids[name] = skeleton.add(name: name, parent: parent.flatMap { ids[$0] }, head: facing.turn.act(head) + offset, tail: facing.turn.act(tail) + offset)
        }
        for bone in bones {
            guard bone.name.contains("*") else {
                add(bone.name, bone.parent, bone.head, bone.tail)
                continue
            }
            for (side, sign) in [(sides.left, Float(1)), (sides.right, -1)] {
                add(bone.name.replacing("*", with: side), bone.parent?.replacing("*", with: side), bone.head * SIMD3(sign, 1, 1), bone.tail * SIMD3(sign, 1, 1))
            }
        }
        return skeleton
    }

    /// Stands with its arms stretched out. Empty names leave a bone out.
    static func person(
        _ app: String, _ sides: (String, String) = ("L", "R"), hips: String, spine: [String], neck: String = "", head: String, shoulder: String = "", arm: [String], leg: [String]
    ) -> NamedRig {
        var bones: [(String, String?, SIMD3<Float>, SIMD3<Float>)] = [(hips, nil, SIMD3(0, 3, 0), SIMD3(0, 3.4, 0))], last = hips
        for (index, name) in spine.enumerated() {
            let step = 1.5 / Float(spine.count), low = 3.4 + Float(index) * step
            bones.append((name, last, SIMD3(0, low, 0), SIMD3(0, low + step, 0)))
            last = name
        }
        let chest = last
        if !neck.isEmpty {
            bones.append((neck, last, SIMD3(0, 4.9, 0), SIMD3(0, 5.1, 0)))
            last = neck
        }
        bones.append((head, last, SIMD3(0, 5.1, 0), SIMD3(0, 6, 0)))
        var limb = chest
        if !shoulder.isEmpty {
            bones.append((shoulder, chest, SIMD3(0.1, 4.7, 0), SIMD3(0.5, 4.7, 0)))
            limb = shoulder
        }
        for (name, place) in zip(arm, [(0.5, 1.4), (1.4, 2.3), (2.3, 2.7)] as [(Float, Float)]) {
            bones.append((name, limb, SIMD3(place.0, 4.7, 0), SIMD3(place.1, 4.7, 0)))
            limb = name
        }
        limb = hips
        for (name, place) in zip(leg, [(3, 1.6, 0, 0), (1.6, 0.3, 0, 0), (0.3, 0, 0, 0.4), (0, 0, 0.4, 0.6)] as [(Float, Float, Float, Float)]) {
            bones.append((name, limb, SIMD3(0.35, place.0, place.2), SIMD3(0.35, place.1, place.3)))
            limb = name
        }
        return NamedRig(app: app, sides: sides, bones: bones)
    }

    /// Stands on four legs, each with as many bones as there are names.
    static func animal(_ app: String, _ sides: (String, String) = ("L", "R"), body: [String], head: [String], tail: [String] = [], front: [String], back: [String]) -> NamedRig {
        var bones: [(String, String?, SIMD3<Float>, SIMD3<Float>)] = [], last: String?
        for (index, name) in body.enumerated() {
            let step = 3 / Float(body.count), start = -1.5 + Float(index) * step
            bones.append((name, last, SIMD3(0, 2.2, start), SIMD3(0, 2.2, start + step)))
            last = name
        }
        let chest = last!
        for (index, name) in head.enumerated() {
            let start = SIMD3<Float>(0, 2.4, 1.6) + SIMD3(0, 0.5, 0.4) * Float(index)
            bones.append((name, last, start, start + SIMD3(0, 0.5, 0.4)))
            last = name
        }
        last = body[0]
        for (index, name) in tail.enumerated() {
            let start = SIMD3<Float>(0, 2.3, -1.6) - SIMD3(0, 0.1, 0.5) * Float(index)
            bones.append((name, last, start, start - SIMD3(0, 0.1, 0.5)))
            last = name
        }
        for (names, parent, z) in [(front, chest, Float(1.2)), (back, body[0], -1.2)] {
            last = parent
            let joints: [(SIMD3<Float>, SIMD3<Float>)] = names.count == 1
                ? [(SIMD3(0.5, 2, z), SIMD3(0.5, 0, z))]
                : [(SIMD3(0.5, 2, z), SIMD3(0.5, 1.1, z)), (SIMD3(0.5, 1.1, z), SIMD3(0.5, 0.2, z)), (SIMD3(0.5, 0.2, z), SIMD3(0.5, 0, z + 0.3))]
            for (name, joint) in zip(names, joints) {
                bones.append((name, last, joint.0, joint.1))
                last = name
            }
        }
        return NamedRig(app: app, sides: sides, bones: bones)
    }

    static func bird(_ app: String, _ sides: (String, String) = ("L", "R"), body: String, head: String, tail: String = "", wing: [String], leg: String) -> NamedRig {
        var bones: [(String, String?, SIMD3<Float>, SIMD3<Float>)] = [(body, nil, SIMD3(0, 1, -0.6), SIMD3(0, 1.6, 0.6)), (head, body, SIMD3(0, 1.7, 0.6), SIMD3(0, 2.5, 1))]
        if !tail.isEmpty { bones.append((tail, body, SIMD3(0, 1.1, -0.7), SIMD3(0, 1.1, -1.6))) }
        var last = body
        for (index, name) in wing.enumerated() {
            bones.append((name, last, SIMD3(0.5 + Float(index), 1.5, 0), SIMD3(1.5 + Float(index), 1.5, 0)))
            last = name
        }
        bones.append((leg, body, SIMD3(0.3, 0.7, 0), SIMD3(0.3, 0, 0)))
        return NamedRig(app: app, sides: sides, bones: bones)
    }

    static let people = [
        person(
            "Mixamo", ("Left", "Right"), hips: "mixamorig:Hips", spine: ["mixamorig:Spine", "mixamorig:Spine1", "mixamorig:Spine2"], neck: "mixamorig:Neck", head: "mixamorig:Head",
            shoulder: "mixamorig:*Shoulder", arm: ["mixamorig:*Arm", "mixamorig:*ForeArm", "mixamorig:*Hand"],
            leg: ["mixamorig:*UpLeg", "mixamorig:*Leg", "mixamorig:*Foot", "mixamorig:*ToeBase"]),
        person(
            "Unreal", ("l", "r"), hips: "pelvis", spine: ["spine_01", "spine_02", "spine_03"], neck: "neck_01", head: "head", shoulder: "clavicle_*",
            arm: ["upperarm_*", "lowerarm_*", "hand_*"], leg: ["thigh_*", "calf_*", "foot_*", "ball_*"]),
        person(
            "Rigify", hips: "spine", spine: ["spine.001", "spine.002", "spine.003"], neck: "spine.004", head: "spine.005", shoulder: "shoulder.*",
            arm: ["upper_arm.*", "forearm.*", "hand.*"], leg: ["thigh.*", "shin.*", "foot.*", "toe.*"]),
        person(
            "3ds Max", hips: "Bip001 Pelvis", spine: ["Bip001 Spine", "Bip001 Spine1"], neck: "Bip001 Neck", head: "Bip001 Head", shoulder: "Bip001 * Clavicle",
            arm: ["Bip001 * UpperArm", "Bip001 * Forearm", "Bip001 * Hand"], leg: ["Bip001 * Thigh", "Bip001 * Calf", "Bip001 * Foot", "Bip001 * Toe0"]),
        person(
            "VRM", hips: "J_Bip_C_Hips", spine: ["J_Bip_C_Spine", "J_Bip_C_Chest", "J_Bip_C_UpperChest"], neck: "J_Bip_C_Neck", head: "J_Bip_C_Head",
            shoulder: "J_Bip_*_Shoulder", arm: ["J_Bip_*_UpperArm", "J_Bip_*_LowerArm", "J_Bip_*_Hand"],
            leg: ["J_Bip_*_UpperLeg", "J_Bip_*_LowerLeg", "J_Bip_*_Foot", "J_Bip_*_ToeBase"]),
        person(
            "Roblox", ("Left", "Right"), hips: "LowerTorso", spine: ["UpperTorso"], head: "Head", arm: ["*UpperArm", "*LowerArm", "*Hand"], leg: ["*UpperLeg", "*LowerLeg", "*Foot"]),
        person(
            "Source", hips: "bip_pelvis", spine: ["bip_spine_0", "bip_spine_1"], neck: "bip_neck", head: "bip_head", shoulder: "bip_collar_*",
            arm: ["bip_upperArm_*", "bip_lowerArm_*", "bip_hand_*"], leg: ["bip_hip_*", "bip_knee_*", "bip_foot_*"]),
        person(
            "Named by joints", ("Left", "Right"), hips: "Hips", spine: ["Chest"], neck: "Neck", head: "Head", arm: ["*Shoulder", "*Elbow", "*Wrist"], leg: ["*Hip", "*Knee", "*Ankle"]),
        person(
            "Quaternius", hips: "Hips", spine: ["Abdomen", "Torso"], neck: "Neck", head: "Head", shoulder: "Shoulder.*", arm: ["UpperArm.*", "LowerArm.*", "Palm.*"],
            leg: ["UpperLeg.*", "LowerLeg.*", "Foot.*"]),
        person("Kit", ("left", "right"), hips: "root", spine: ["torso"], head: "head", arm: ["arm-*"], leg: ["leg-*"]),
        person(
            "Small letters", ("left", "right"), hips: "hips", spine: ["spine"], neck: "neck", head: "head", shoulder: "*shoulder", arm: ["*arm", "*forearm", "*hand"],
            leg: ["*upleg", "*leg", "*foot"]),
        person(
            "Numbered", hips: "torso_joint_1", spine: ["torso_joint_2"], neck: "neck_joint_1", head: "neck_joint_2", arm: ["arm_joint_*_1", "arm_joint_*_2", "arm_joint_*_3"],
            leg: ["leg_joint_*_1", "leg_joint_*_2", "leg_joint_*_3"]),
        person("Hero prefix", hips: "Head Hunter Hips", spine: ["Head Hunter Spine"], head: "Head Hunter Head", arm: ["Head Hunter Arm.*"], leg: ["Head Hunter Leg.*"])
    ]

    static let animals = [
        animal("Kit", ("left", "right"), body: ["body"], head: ["head"], tail: ["tail"], front: ["leg-front-*"], back: ["leg-back-*"]),
        animal("Block game", ("left", "right"), body: ["body"], head: ["head"], front: ["*_front_leg"], back: ["*_hind_leg"]),
        animal("Letters", body: ["Body"], head: ["Neck", "Head"], tail: ["Tail"], front: ["Leg_F*"], back: ["Leg_B*"]),
        animal(
            "Rigify", body: ["spine.001", "spine.002"], head: ["neck", "head"], tail: ["tail.001", "tail.002"], front: ["front_thigh.*", "front_shin.*", "front_foot.*"],
            back: ["thigh.*", "shin.*", "foot.*"]),
        animal("Quaternius", body: ["Body"], head: ["Neck", "Head"], tail: ["Tail1", "Tail2"], front: ["FrontUpperLeg.*", "FrontLowerLeg.*"], back: ["BackUpperLeg.*", "BackLowerLeg.*"]),
        animal(
            "Arms in front", body: ["Bip01 Pelvis", "Bip01 Spine"], head: ["Bip01 Neck", "Bip01 Head"], tail: ["Bip01 Tail"],
            front: ["Bip01 * UpperArm", "Bip01 * Forearm", "Bip01 * Hand"], back: ["Bip01 * Thigh", "Bip01 * Calf", "Bip01 * Foot"]),
        animal(
            "Fox", ("Left", "Right"), body: ["b_Hip_01", "b_Spine01_02"], head: ["b_Neck_04", "b_Head_05"], tail: ["b_Tail01_012"],
            front: ["b_*UpperArm_06", "b_*ForeArm_07", "b_*Hand_08"], back: ["b_*Leg01_015", "b_*Leg02_016", "b_*Foot01_017"]),
        animal("Same names", body: ["Body"], head: ["Head"], tail: ["Tail"], front: ["Leg.*"], back: ["Leg 2.*"])
    ]

    static let birds = [
        bird("By hand", body: "Body", head: "Head", tail: "Tail", wing: ["Wing.*", "Wing Tip.*"], leg: "Leg.*"),
        bird("Block game", ("left", "right"), body: "body", head: "head", wing: ["*_wing"], leg: "*_leg"),
        bird("Joined words", ("Left", "Right"), body: "Spine", head: "Head", tail: "Tail", wing: ["*Wing1", "*Wing2"], leg: "*Leg")
    ]

    /// The same rigs without names that tell anything, the way that bones are placed by tapping.
    var unnamed: NamedRig {
        var names: [String: String] = [:]
        for (index, bone) in bones.enumerated() { names[bone.name] = "Bone \(index + 1)" + (bone.name.contains("*") ? ".*" : "") }
        return NamedRig(app: app, bones: bones.map { (names[$0.name]!, $0.parent.map { names[$0]! }, $0.head, $0.tail) })
    }
}

struct BoneRoleTests {
    private func expect(_ role: BoneRole, _ name: String, isLeft: Bool? = nil, in skeleton: Skeleton, _ rig: NamedRig) {
        let wanted = name.replacing("*", with: isLeft == false ? rig.sides.right : rig.sides.left)
        #expect(skeleton.bone(role, isLeft: isLeft)?.name == wanted, "\(rig.app)")
    }

    @Test(arguments: NamedRig.people) private func peopleFromOtherApps(rig: NamedRig) {
        for facing in [Facing.front, .right, .back] {
            let skeleton = rig.skeleton(turned: facing, at: SIMD3(3, 0, -2)).withRoles
            #expect(skeleton.kind == .person && skeleton.facing == facing, "\(rig.app)")
            #expect(abs(skeleton.middle - dot(SIMD3(3, 0, -2), facing.side)) < 1e-3, "\(rig.app)")
            let arm = rig.bones.first { $0.head == SIMD3(0.5, 4.7, 0) }!.name, leg = rig.bones.first { $0.head == SIMD3(0.35, 3, 0) }!.name
            for isLeft in [true, false] {
                expect(.upperArm, arm, isLeft: isLeft, in: skeleton, rig)
                expect(.thigh, leg, isLeft: isLeft, in: skeleton, rig)
                if let lower = rig.bones.first(where: { $0.parent == leg })?.name {
                    expect(.shin, lower, isLeft: isLeft, in: skeleton, rig)
                    if let foot = rig.bones.first(where: { $0.parent == lower })?.name { expect(.foot, foot, isLeft: isLeft, in: skeleton, rig) }
                }
                if let lower = rig.bones.first(where: { $0.parent == arm })?.name { expect(.forearm, lower, isLeft: isLeft, in: skeleton, rig) }
            }
            expect(.head, rig.bones.first { $0.head == SIMD3(0, 5.1, 0) }!.name, in: skeleton, rig)
            expect(.spine, rig.bones.first { $0.head == SIMD3(0, 3.4, 0) }!.name, in: skeleton, rig)
        }
    }

    @Test(arguments: NamedRig.animals) private func animalsFromOtherApps(rig: NamedRig) {
        for facing in [Facing.front, .back, .left] {
            let skeleton = rig.skeleton(turned: facing).withRoles
            #expect(skeleton.kind == .animal && skeleton.facing == facing, "\(rig.app)")
            for isLeft in [true, false] {
                expect(.frontThigh, rig.bones.first { $0.head == SIMD3(0.5, 2, 1.2) }!.name, isLeft: isLeft, in: skeleton, rig)
                expect(.thigh, rig.bones.first { $0.head == SIMD3(0.5, 2, -1.2) }!.name, isLeft: isLeft, in: skeleton, rig)
                if let shin = rig.bones.first(where: { $0.head == SIMD3(0.5, 1.1, 1.2) })?.name { expect(.frontShin, shin, isLeft: isLeft, in: skeleton, rig) }
            }
            #expect(skeleton.bone(.head)?.name == rig.bones.first { $0.tail.y == rig.bones.map(\.tail.y).max() }!.name, "\(rig.app)")
        }
    }

    @Test(arguments: NamedRig.birds) private func birdsFromOtherApps(rig: NamedRig) {
        let skeleton = rig.skeleton().withRoles
        #expect(skeleton.kind == .bird)
        for isLeft in [true, false] {
            expect(.wing, rig.bones.first { $0.head.x == 0.5 }!.name, isLeft: isLeft, in: skeleton, rig)
            if let tip = rig.bones.first(where: { $0.head.x == 1.5 })?.name { expect(.wingTip, tip, isLeft: isLeft, in: skeleton, rig) }
            expect(.thigh, rig.bones.last!.name, isLeft: isLeft, in: skeleton, rig)
        }
    }

    /// Bones that somebody places by tapping are called Bone 1, Bone 2 and so on.
    @Test func bonesWithoutNamesAreKnownByTheirShape() {
        for (rigs, kind) in [(NamedRig.people, SkeletonKind.person), (NamedRig.animals, .animal), (NamedRig.birds, .bird)] {
            for rig in rigs {
                let named = rig.skeleton().withRoles, plain = rig.unnamed.skeleton().withRoles
                #expect(plain.kind == kind, "\(rig.app)")
                #expect(plain.facing == .front, "\(rig.app)")
                for (bone, other) in zip(plain.bones, named.bones) where [.upperArm, .thigh, .frontThigh, .wing, .head].contains(other.role) {
                    #expect(bone.role == other.role, "\(rig.app) \(other.name): \(bone.role?.rawValue ?? "none")")
                }
            }
        }
    }

    /// A model that looks to the side keeps its bones, and motion goes where the head is.
    @Test(arguments: [Facing.right, .back, .left]) func theHeadTellsWhereTheFrontIs(facing: Facing) {
        for rig in NamedRig.animals {
            var skeleton = Skeleton()
            for bone in rig.unnamed.skeleton(turned: facing).bones { skeleton.add(name: "Bone \(bone.id)", parent: bone.parent, head: bone.head, tail: bone.tail) }
            #expect(skeleton.withRoles.facing == facing && skeleton.withRoles.kind == .animal, "\(rig.app)")
        }
    }

    private func bones(_ list: [(String, Int?, SIMD3<Float>, SIMD3<Float>)]) -> Skeleton {
        var skeleton = Skeleton()
        for (name, parent, head, tail) in list { skeleton.add(name: name, parent: parent, head: head, tail: tail) }
        return skeleton
    }

    @Test func thingsAreNoPeople() {
        #expect(bones([("Chest", nil, .zero, .up), ("Lid", 0, .up, SIMD3(0, 1, 1))]).withRoles.kind == .object)
        #expect(bones([("Swing", nil, .up, .zero)]).withRoles.kind == .object)
        #expect(bones([("Ship", nil, .zero, .up), ("Headlight", 0, .up, SIMD3(0, 1, 1)), ("Armor", 0, .up, SIMD3(1, 1, 0))]).withRoles.kind == .object)
        #expect(bones([("Tentacle 1", nil, .zero, .up), ("Tentacle 2", 0, .up, SIMD3(0, 2, 0))]).withRoles.kind == .chain)
        var row = Skeleton()
        for index in 0..<4 { row.add(parent: index == 0 ? nil : index - 1, head: .up * Float(index), tail: .up * Float(index + 1)) }
        #expect(row.withRoles.kind == .chain)
        // Wheels are no arms.
        var car = bones([("Bone 1", nil, SIMD3(0, 1, 0), SIMD3(0, 2, 0))])
        for wheel in [SIMD3<Float>(1, 0.3, 1), SIMD3(-1, 0.3, 1), SIMD3(1, 0.3, -1), SIMD3(-1, 0.3, -1)] { car.add(parent: 0, head: wheel, tail: wheel * SIMD3(1.4, 1, 1)) }
        #expect(car.withRoles.kind == .object)
    }

    /// Whoever begins with the head must not turn the whole animal with it.
    @Test func aHeadNeverCarriesTheBody() {
        let skeleton = bones([
            ("Head", nil, SIMD3(0, 3, 2), SIMD3(0, 2, 1.5)), ("Body", 0, SIMD3(0, 2, 1.5), SIMD3(0, 2, -1.5)),
            ("Leg.L", 1, SIMD3(0.5, 2, 0), SIMD3(0.5, 0, 0)), ("Leg.R", 1, SIMD3(-0.5, 2, 0), SIMD3(-0.5, 0, 0))
        ]).withRoles
        #expect(skeleton.bone(.head) == nil && skeleton.bone(.thigh, isLeft: true)?.name == "Leg.L")
    }

    /// People pick a kind when they rig a model. It stays that kind when a part could not be found.
    @Test func readyMadeSkeletonsKeepTheirKind() {
        for body in Body.all {
            for kind in SkeletonKind.allCases {
                let fitted = Body.fitted(kind, body.project)
                #expect(fitted.withRoles == fitted, "\(body.name) as \(kind)")
                if fitted.bones.count > 1 || kind == .object { #expect(fitted.kind == kind, "\(body.name) as \(kind)") }
            }
        }
    }

    @Test func aNewNameGivesAnotherRole() {
        var skeleton = Body.fitted(.person, Body.armed())
        for bone in skeleton.bones where bone.role == .upperArm { skeleton.update(bone.id) { $0.name = $0.name.replacing("Arm", with: "Wing") } }
        #expect(skeleton.withRoles.kind == .bird && skeleton.withRoles.bone(.wing, isLeft: true)?.name == "Wing.L")
        // Bones that are added later take part as well.
        var dog = Body.fitted(.animal, Body.dog())
        for bone in dog.bones where bone.role == .tail { dog.remove(bone.id) }
        dog.add(name: "Tail", parent: dog.bones[0].id, head: SIMD3(0, 0.8, -0.6), tail: SIMD3(0, 0.8, -1))
        #expect(dog.withRoles.bones.last?.role == .tail && dog.withRoles.kind == .animal)
    }
}
