import Foundation
import simd
@testable import Tile3D

/// Models that are built the way the big free kits build theirs.
enum KitSample {
    /// Hundreds of small boxes, all colored by one picture with a color per square. Every tile only points at the middle of one.
    static func hut(isSharp: Bool = false) -> GLTFSample {
        var file = GLTFSample()
        let picture = file.picture(ImportSample.palette(16, 16, square: 64), name: "colormap", isSharp: isSharp), material = file.material("colormap", texture: picture)
        var children: [Int] = []
        func add(_ name: String?, _ low: SIMD3<Float>, _ high: SIMD3<Float>, color: SIMD2<Int>, mirrored: Bool = false) {
            let middle = (low + high) / 2, uv = (SIMD2(Float(color.x), Float(color.y)) + 0.5) / 16
            let sides = ImportSample.box(low - middle, high - middle), primitive = file.primitive(sides, uv: sides.map { _ in Array(repeating: uv, count: 4) }, material: material)
            let mesh = file.mesh("", [primitive])
            var node: GLTFSample.JSON = ["mesh": mesh, "translation": [Double(middle.x), Double(middle.y), Double(middle.z)]]
            if let name { node["name"] = name }
            if mirrored { node["scale"] = [-1, 1, 1] }
            children.append(file.node(node))
        }
        for plank in 0..<12 { add("Floor.\(String(format: "%03d", plank))", SIMD3(Float(plank) * 0.25 - 1.5, 0, -1.5), SIMD3(Float(plank) * 0.25 - 1.27, 0.1, 1.5), color: SIMD2(6, 2 + plank % 3)) }
        for row in 0..<8 {
            for column in 0..<6 {
                let x = Float(column) * 0.5 - 1.5 + (row % 2 == 0 ? 0 : 0.1), y = 0.1 + Float(row) * 0.25
                add("Brick_\(row * 6 + column)", SIMD3(x, y, -1.5), SIMD3(x + 0.46, y + 0.22, -1.3), color: SIMD2(2 + (row + column) % 3, 9))
                if column != 2 || row > 5 { add("Brick_\(100 + row * 6 + column)", SIMD3(x, y, 1.3), SIMD3(x + 0.46, y + 0.22, 1.5), color: SIMD2(2 + (row * 3 + column) % 3, 9), mirrored: column % 2 == 0) }
            }
        }
        for row in 0..<8 {
            for side in [Float(-1), 1] {
                let y = 2.1 + Float(row) * 0.14, z = side * (1.7 - Float(row) * 0.21)
                add(nil, SIMD3(-1.8, y, min(z, z - side * 0.3)), SIMD3(1.8, y + 0.12, max(z, z - side * 0.3)), color: SIMD2(12, 4 + row % 2))
            }
        }
        add("Door", SIMD3(-0.4, 0.1, 1.35), SIMD3(0, 1.5, 1.42), color: SIMD2(9, 12))
        let root = file.node(["children": children])
        // The first scene is not the one that counts.
        file.json["scenes"] = [["nodes": [children[0]]], ["nodes": [root]]]
        file.json["scene"] = 1
        return file
    }

    /// A blocky figure of separate boxes that hang from each other. Its limbs move without any bones.
    static func figure() -> GLTFSample {
        var file = GLTFSample()
        func part(_ name: String, _ low: SIMD3<Float>, _ high: SIMD3<Float>, at place: SIMD3<Double>, color: [Double], children: [Int] = []) -> Int {
            let mesh = file.mesh(name, [file.primitive(ImportSample.box(low, high), material: file.material(name, color: color))])
            var node: GLTFSample.JSON = ["name": name, "mesh": mesh, "translation": [place.x, place.y, place.z]]
            if !children.isEmpty { node["children"] = children }
            return file.node(node)
        }
        let armL = part("arm-left", SIMD3(0, -0.6, -0.1), SIMD3(0.2, 0.05, 0.1), at: SIMD3(0.25, 0.6, 0), color: [0.8, 0.5, 0.3, 1])
        let armR = part("arm-right", SIMD3(-0.2, -0.6, -0.1), SIMD3(0, 0.05, 0.1), at: SIMD3(-0.25, 0.6, 0), color: [0.8, 0.5, 0.3, 1])
        let head = part("head", SIMD3(-0.25, 0, -0.25), SIMD3(0.25, 0.5, 0.25), at: SIMD3(0, 0.65, 0), color: [0.9, 0.6, 0.4, 1])
        let torso = part("torso", SIMD3(-0.25, 0, -0.15), SIMD3(0.25, 0.65, 0.15), at: SIMD3(0, 0.6, 0), color: [0.1, 0.3, 0.8, 1], children: [armL, armR, head])
        let legL = part("leg-left", SIMD3(-0.1, -0.6, -0.12), SIMD3(0.12, 0, 0.12), at: SIMD3(0.13, 0.6, 0), color: [0.2, 0.2, 0.25, 1])
        let legR = part("leg-right", SIMD3(-0.12, -0.6, -0.12), SIMD3(0.1, 0, 0.12), at: SIMD3(-0.13, 0.6, 0), color: [0.2, 0.2, 0.25, 1])
        let root = file.node(["name": "character", "children": [legL, legR, torso]])
        file.json["scenes"] = [["nodes": [root]]]

        func turn(_ degrees: Float, _ axis: SIMD3<Float> = .right) -> SIMD4<Float> { simd_quatf(angle: degrees * .pi / 180, axis: axis).vector }
        var channels: [GLTFSample.JSON] = [], samplers: [GLTFSample.JSON] = []
        func move(_ node: Int, _ path: String, _ times: [Float], _ output: Int) {
            samplers.append(["input": file.accessor(times, "SCALAR", 1), "output": output, "interpolation": "LINEAR"])
            channels.append(["sampler": samplers.count - 1, "target": ["node": node, "path": path]])
        }
        let quarter: [Float] = [0, 0.25, 0.75, 1]
        for (node, angle) in [(legL, Float(35)), (legR, -35), (armL, -40), (armR, 40)] { move(node, "rotation", quarter, file.wide([turn(0), turn(angle), turn(-angle), turn(0)])) }
        move(torso, "translation", [0, 0.25, 0.5, 0.75, 1], file.points([0, 0.05, 0, 0.05, 0].map { SIMD3(0, 0.6 + $0, 0) }))
        _ = file.add(["name": "walk", "channels": channels, "samplers": samplers], to: "animations")
        return file
    }

    /// A smooth arm on three joints, with a helper for the elbow that moves nothing. Everything is baked on every frame.
    static func arm() -> GLTFSample {
        var file = GLTFSample()
        let rings = 13, sides = 8, material = file.material("Skin", color: [0.7, 0.35, 0.2, 1])
        var points: [SIMD3<Float>] = [], joints: [SIMD4<UInt8>] = [], weights: [SIMD4<Float>] = [], order: [Int] = []
        for ring in 0..<rings {
            let y = Float(ring) / Float(rings - 1) * 3
            for side in 0..<sides {
                let angle = Float(side) / Float(sides) * 2 * .pi, radius: Float = 0.3 - y * 0.05
                points.append(SIMD3(cos(angle) * radius, y, sin(angle) * radius))
                let place = min(max(y - 0.5, 0), 1.999), first = Int(place), share = min(max((place - Float(first)) * 2 - 0.5, 0), 1)
                joints.append(SIMD4(UInt8(first + 1), UInt8(first + 2), 0, 0))
                weights.append(SIMD4(1 - share, share, 0, 0))
                guard ring + 1 < rings else { continue }
                let a = ring * sides + side, b = ring * sides + (side + 1) % sides
                order += [a, a + sides, b + sides, a, b + sides, b]
            }
        }
        let primitive: GLTFSample.JSON = [
            "attributes": ["POSITION": file.points(points), "JOINTS_0": file.joints(joints), "WEIGHTS_0": file.wide(weights)], "indices": file.indices(order), "material": material
        ]
        let mesh = file.mesh("Arm", [primitive])
        // Bones of other apps point along their own y, so they are turned at rest.
        let hand = file.node(["name": "hand", "translation": [0, 1, 0]]), pole = file.node(["name": "elbowIK", "translation": [0, 0.2, -1]])
        let lower = file.node(["name": "lowerarm", "translation": [0, 1, 0], "rotation": [0, 0.7071068, 0, 0.7071068], "children": [hand, pole]])
        let upper = file.node(["name": "upperarm", "translation": [0, 0.5, 0], "rotation": [0, 0, 0, 1], "children": [lower]])
        let root = file.node(["name": "root", "children": [upper]])
        let model = file.node(["name": "Arm", "mesh": mesh, "skin": 0])
        let armature = file.node(["name": "Armature", "children": [root, model]])
        func back(_ matrix: simd_float4x4) -> [Float] { let m = matrix.inverse; return (0..<4).flatMap { [m[$0].x, m[$0].y, m[$0].z, m[$0].w] } }
        let turned = simd_float4x4(simd_quatf(angle: .pi / 2, axis: .up))
        let binds = [simd_float4x4.identity, .init(translation: SIMD3(0, 0.5, 0)), .init(translation: SIMD3(0, 1.5, 0)) * turned, .init(translation: SIMD3(0, 2.5, 0)) * turned, .init(translation: SIMD3(0, 1.7, -1))]
        _ = file.add(["joints": [root, upper, lower, hand, pole], "inverseBindMatrices": file.accessor(binds.flatMap(back), "MAT4", 16)], to: "skins")
        file.json["scenes"] = [["nodes": [armature]]]

        let times = (0...30).map { Float($0) / 30 }
        let input = file.accessor(times, "SCALAR", 1)
        func curve(_ rotation: (Float) -> simd_quatf) -> GLTFSample.JSON { ["input": input, "output": file.wide(times.map { rotation($0).vector })] }
        let rest = simd_quatf(angle: .pi / 2, axis: .up)
        let samplers = [
            curve { simd_quatf(angle: 0.5 * sin($0 * 2 * .pi), axis: .forward) },
            curve { rest * simd_quatf(angle: 0.9 - 0.9 * cos($0 * 2 * .pi), axis: .right) },
            curve { simd_quatf(angle: 0.6 * sin($0 * 2 * .pi), axis: .right) }
        ]
        let channels = zip([upper, lower, pole], samplers.indices).map { ["sampler": $1, "target": ["node": $0, "path": "rotation"]] as GLTFSample.JSON }
        _ = file.add(["name": "Armature|Wave", "channels": channels, "samplers": samplers], to: "animations")
        return file
    }

    /// A wall and a floor whose pictures repeat, one of them reaching over the border by half.
    static func wall() -> GLTFSample {
        var file = GLTFSample()
        let bricks = file.material("Bricks", texture: file.picture(ImportSample.crate(), name: "bricks", isSharp: true))
        let quads: [[SIMD3<Float>]] = [
            [SIMD3(0, 0, 0), SIMD3(4, 0, 0), SIMD3(4, 3, 0), SIMD3(0, 3, 0)], [SIMD3(0, 0, 3), SIMD3(4, 0, 3), SIMD3(4, 0, 0), SIMD3(0, 0, 0)],
            [SIMD3(4, 0, 0), SIMD3(4, 0, 2), SIMD3(4, 2, 1), SIMD3(4, 2, 0)]
        ]
        let uv: [[SIMD2<Float>]] = [
            [SIMD2(0, 3), SIMD2(4, 3), SIMD2(4, 0), SIMD2(0, 0)], [SIMD2(-1.5, 3), SIMD2(2.5, 3), SIMD2(2.5, 0), SIMD2(-1.5, 0)],
            [SIMD2(7, -3), SIMD2(5, -3), SIMD2(6, -5), SIMD2(7, -5)]
        ]
        file.json["scenes"] = [["nodes": [file.node(["name": "Wall", "mesh": file.mesh("Wall", [file.primitive(quads, uv: uv, material: bricks)])])]]]
        return file
    }

    /// A person the way services for animations deliver one: in centimeters, with z up, below an armature that is turned and
    /// scaled, and with joints that are turned any way. It may already stand in the first pose of its animation.
    static func person(isPosed: Bool = false) -> GLTFSample {
        struct Joint {
            var name: String
            var parent: Int?
            var head: SIMD3<Float>
            /// What it holds.
            var box: (low: SIMD3<Float>, high: SIMD3<Float>)?
        }
        var joints = [
            Joint(name: "Hips", head: SIMD3(0, 0.95, 0), box: (SIMD3(-0.18, 0.88, -0.1), SIMD3(0.18, 1.08, 0.1))),
            Joint(name: "Spine", parent: 0, head: SIMD3(0, 1.08, 0), box: (SIMD3(-0.18, 1.08, -0.1), SIMD3(0.18, 1.5, 0.1))),
            Joint(name: "Head", parent: 1, head: SIMD3(0, 1.5, 0), box: (SIMD3(-0.13, 1.5, -0.13), SIMD3(0.13, 1.8, 0.13))),
            Joint(name: "HeadTop_End", parent: 2, head: SIMD3(0, 1.8, 0))
        ]
        for (side, sign) in [("Left", Float(1)), ("Right", -1)] {
            func box(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> (SIMD3<Float>, SIMD3<Float>) { let m = SIMD3<Float>(sign, 1, 1); return (simd_min(a * m, b * m), simd_max(a * m, b * m)) }
            let leg = joints.count
            joints += [
                Joint(name: "\(side)UpLeg", parent: 0, head: SIMD3(0.1 * sign, 0.88, 0), box: box(SIMD3(0.02, 0.48, -0.08), SIMD3(0.18, 0.88, 0.08))),
                Joint(name: "\(side)Leg", parent: leg, head: SIMD3(0.1 * sign, 0.48, 0), box: box(SIMD3(0.03, 0.08, -0.07), SIMD3(0.17, 0.48, 0.07))),
                Joint(name: "\(side)Foot", parent: leg + 1, head: SIMD3(0.1 * sign, 0.08, 0), box: box(SIMD3(0.03, 0, -0.07), SIMD3(0.17, 0.08, 0.18))),
                Joint(name: "\(side)Arm", parent: 1, head: SIMD3(0.18 * sign, 1.43, 0), box: box(SIMD3(0.18, 1.37, -0.06), SIMD3(0.45, 1.49, 0.06))),
                Joint(name: "\(side)ForeArm", parent: leg + 3, head: SIMD3(0.45 * sign, 1.43, 0), box: box(SIMD3(0.45, 1.38, -0.05), SIMD3(0.8, 1.48, 0.05)))
            ]
        }
        let armature = simd_float4x4(simd_quatf(angle: -.pi / 2, axis: .right)) * simd_float4x4(scale: SIMD3(repeating: 0.01))
        // Any turn will do, because the file has to cancel it out.
        let places = joints.enumerated().map { index, joint in
            simd_float4x4(translation: joint.head, rotation: simd_quatf(angle: Float(index) * 0.7, axis: simd_normalize(SIMD3(1, 2, Float(index % 3)))), scale: SIMD3(repeating: 0.01))
        }
        let locals = joints.indices.map { index in (joints[index].parent.map { places[$0] } ?? armature).inverse * places[index] }

        var file = GLTFSample()
        var points: [SIMD3<Float>] = [], holds: [SIMD4<UInt8>] = [], colors: [SIMD4<Float>] = [], quads = 0
        for (index, joint) in joints.enumerated() {
            guard let box = joint.box else { continue }
            for side in ImportSample.box(box.low, box.high) {
                points += side.map(armature.inverse.transform(point:))
                holds += Array(repeating: SIMD4(UInt8(index), 0, 0, 0), count: 4)
                colors += Array(repeating: SIMD4(index < 3 ? 0.8 : 0.1, Float(index) / 20, 0.3, 1), count: 4)
                quads += 1
            }
        }
        var primitive: GLTFSample.JSON = ["attributes": [
            "POSITION": file.points(points), "JOINTS_0": file.joints(holds), "WEIGHTS_0": file.wide(Array(repeating: SIMD4(1, 0, 0, 0), count: points.count)), "COLOR_0": file.wide(colors)
        ]]
        primitive["indices"] = file.indices((0..<quads).flatMap { quad in [0, 1, 2, 0, 2, 3].map { quad * 4 + $0 } })
        let mesh = file.mesh("Body", [primitive])

        /// How a joint turns at a moment, around the axes of the scene.
        func turn(_ index: Int, _ time: Float) -> simd_quatf {
            let swing = sin(time * 2 * .pi)
            return switch joints[index].name {
            case "LeftArm": simd_quatf(angle: -1.3, axis: .forward) * simd_quatf(angle: swing * 0.5, axis: .up)
            case "RightArm": simd_quatf(angle: 1.3, axis: .forward) * simd_quatf(angle: swing * 0.5, axis: .up)
            case "LeftUpLeg": simd_quatf(angle: -swing * 0.6, axis: .right)
            case "RightUpLeg": simd_quatf(angle: swing * 0.6, axis: .right)
            case "LeftLeg": simd_quatf(angle: max(swing, 0) * 0.8, axis: .right)
            case "RightLeg": simd_quatf(angle: max(-swing, 0) * 0.8, axis: .right)
            default: simd_quatf(angle: 0, axis: .up)
            }
        }
        func local(_ index: Int, _ time: Float) -> Pose {
            let parent = joints[index].parent.map { simd_quatf(places[$0].directions) } ?? simd_quatf(armature.directions)
            var pose = Pose(taking: locals[index])
            pose.rotation = parent.inverse * turn(index, time) * parent * pose.rotation
            return pose
        }
        let first = joints.indices.map { index in
            let pose = isPosed ? local(index, 0) : Pose(taking: locals[index]), q = pose.rotation.vector
            return file.node([
                "name": "mixamorig:\(joints[index].name)", "translation": [pose.translation.x, pose.translation.y, pose.translation.z].map(Double.init),
                "rotation": [q.x, q.y, q.z, q.w].map(Double.init), "scale": [pose.scale.x, pose.scale.y, pose.scale.z].map(Double.init)
            ])
        }[0]
        var nodes = file.json["nodes"] as! [GLTFSample.JSON]
        for (index, joint) in joints.enumerated() { if let parent = joint.parent { nodes[parent]["children"] = (nodes[parent]["children"] as? [Int] ?? []) + [index] } }
        file.json["nodes"] = nodes
        let body = file.node(["name": "Body", "mesh": mesh, "skin": 0]), q = simd_quatf(angle: -.pi / 2, axis: .right).vector
        let root = file.node(["name": "Armature", "children": [body, first], "rotation": [q.x, q.y, q.z, q.w].map(Double.init), "scale": [0.01, 0.01, 0.01]])
        file.json["scenes"] = [["nodes": [root]]]
        let binds = places.flatMap { place in let m = place.inverse * armature; return (0..<4).flatMap { [m[$0].x, m[$0].y, m[$0].z, m[$0].w] } }
        _ = file.add(["joints": Array(joints.indices), "inverseBindMatrices": file.accessor(binds, "MAT4", 16)], to: "skins")

        let times = (0...30).map { Float($0) / 30 }, input = file.accessor(times, "SCALAR", 1)
        let samplers = joints.indices.map { index in ["input": input, "output": file.wide(times.map { local(index, $0).rotation.vector })] as GLTFSample.JSON }
        let channels = joints.indices.map { ["sampler": $0, "target": ["node": $0, "path": "rotation"]] as GLTFSample.JSON }
        _ = file.add(["name": "Armature|mixamo.com|Walking", "samplers": samplers, "channels": channels], to: "animations")
        return file
    }
}
