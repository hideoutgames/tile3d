import Foundation
import simd
import Testing
@testable import Tile3D

/// What makes a ready made motion believable, in numbers: feet that stay, a floor that nothing goes through, and loops without a hitch.
struct ReadyMotionTests {
    private static let bodies: [(name: String, kind: SkeletonKind, project: Project)] = [
        ("figure", .person, Figure.project(rows: 3)), ("small", .person, Body.small), ("armed", .person, Body.armed()), ("reaching", .person, Body.reaching),
        ("humanoid", .person, Humanoid.project(isRigged: false)), ("dog", .animal, Body.dog()), ("horse", .animal, Body.horse), ("bird", .bird, Body.bird),
        // With a shield, a sword, and a scarf that he falls on.
        ("hero", .person, StarterScene.hero.open()!)
    ]

    private struct Scene {
        let project: Project
        let clip: Clip
        let puppet: Puppet

        /// How tall the model is.
        var size: Float { puppet.height }

        init(_ body: (name: String, kind: SkeletonKind, project: Project), _ motion: Motion, _ style: WeightStyle = .rigid) throws {
            var project = body.project
            if !project.hasRig {
                project.skeleton = Body.fitted(body.kind, project)
                project.skeleton.weightStyle = style
                project.addMissingWeights()
            }
            let meshes = project.layers.map(\.mesh)
            self.project = project
            clip = try #require(motion.clip(named: "", skeleton: project.skeleton, meshes: meshes))
            puppet = Puppet(skeleton: project.skeleton, meshes: meshes)
        }

        func matrices(_ time: Double) -> [Int: simd_float4x4] {
            Dictionary(uniqueKeysWithValues: zip(project.skeleton.bones.map(\.id), project.skeleton.skinMatrices { clip.pose(of: .bone($0), at: time) }))
        }

        /// The model at a moment.
        func mesh(_ time: Double) -> [Mesh] {
            let bones = Dictionary(uniqueKeysWithValues: matrices(time).map { (Int32($0.key), $0.value) })
            return project.layers.map { $0.mesh.takenApart().posed(bones, layer: .identity) }
        }

        func lowest(_ time: Double) -> Float { mesh(time).compactMap { $0.bounds?.min.y }.min()! }

        /// The corners of all soles at a moment, and which leg they belong to.
        func soles(_ time: Double) -> [[SIMD3<Float>]] {
            let bones = matrices(time)
            return (puppet.legs + puppet.frontLegs).map { leg in leg.sole.map { bones[(leg.foot ?? leg.bones.last!).id]!.transform(point: $0) } }
        }
    }

    @Test func everyKindHasItsOwnMotions() {
        #expect(Motion.all(for: .person) == [.idle, .walk, .run, .jump, .wave, .dance, .attack, .hurt, .fall])
        #expect(Motion.all(for: .animal) == [.idle, .walk, .run, .jump, .eat, .sit, .attack])
        #expect(Motion.all(for: .bird) == [.idle, .walk, .fly, .glide, .flap, .jump, .peck])
        // Whoever has no wings is not asked to fly.
        var chick = Body.fitted(.bird, Body.bird)
        for bone in chick.bones where bone.role == .wing || bone.role == .wingTip { chick.remove(bone.id) }
        #expect(chick.kind == .bird && Motion.all(for: chick) == [.idle, .walk, .jump, .peck])
        #expect(Motion.fly.clip(named: "", skeleton: chick, meshes: Body.bird.layers.map(\.mesh)) == nil)
        for body in Self.bodies { for motion in Motion.all(for: body.kind) { #expect(throws: Never.self) { try Scene(body, motion) } } }
    }

    @Test(arguments: bodies.indices) func nothingGoesThroughTheFloor(index: Int) throws {
        let body = Self.bodies[index]
        for style in [WeightStyle.rigid, .smooth] {
            for motion in Motion.all(for: body.kind) {
                let scene = try Scene(body, motion, style)
                let worst = (0...scene.clip.frameCount * 2).map { (time: Double($0) / 2, low: scene.lowest(Double($0) / 2) / scene.size) }.min { $0.low < $1.low }!
                #expect(worst.low > -0.032, "\(body.name) \(motion) \(style) at \(worst.time)")
            }
        }
    }

    /// While a foot is on the ground it stays there. In a walk or a run, the ground goes by at one pace for all of them.
    @Test(arguments: bodies.indices) func feetStayWhereTheyArePut(index: Int) throws {
        let body = Self.bodies[index]
        for motion in Motion.all(for: body.kind) where ![.fall, .fly, .glide].contains(motion) {
            let scene = try Scene(body, motion), slide = slide(scene, motion)
            // Runners without knees swing their legs like pendulums, and nobody sees how the ground goes by below them.
            guard motion != .run || scene.puppet.legs[0].canBend || body.kind != .person else { continue }
            #expect(slide.way < 0.08, "\(body.name) \(motion) at \(slide.time): \(slide.way)")
        }
    }

    /// The farthest that a foot goes over the ground while it stands, as a share of the height, and when that is.
    private func slide(_ scene: Scene, _ motion: Motion) -> (way: Float, time: Double) {
        let times = (0..<scene.clip.frameCount * 2).map { Double($0) / 2 }, soles = (times + [Double(scene.clip.frameCount)]).map(scene.soles)
        /// How far the corner that carries the weight moves from one moment to the next. Nil in the air.
        func slip(_ moment: Int, _ leg: Int) -> SIMD3<Float>? {
            let now = soles[moment][leg], next = soles[moment + 1][leg], corner = now.indices.min { now[$0].y + next[$0].y < now[$1].y + next[$1].y }!
            return max(now[corner].y, next[corner].y) < scene.size * 0.006 ? next[corner] - now[corner] : nil
        }
        let legs = soles[0].indices, all = times.indices.flatMap { moment in legs.compactMap { slip(moment, $0)?.z } }.sorted()
        let pace = [.walk, .run].contains(motion) && !all.isEmpty ? all[all.count / 2] : 0
        var worst: (way: Float, time: Double) = (0, 0)
        for leg in legs {
            var drift = SIMD3<Float>.zero
            for moment in times.indices {
                guard let slip = slip(moment, leg) else {
                    drift = .zero
                    continue
                }
                drift += slip * SIMD3(1, 0, 1) - SIMD3(0, 0, pace)
                if simd_length(drift) / scene.size > worst.way { worst = (simd_length(drift) / scene.size, times[moment]) }
            }
        }
        return worst
    }

    /// Nothing changes its way suddenly where a loop begins again.
    @Test(arguments: bodies.indices) func loopsHaveNoHitch(index: Int) throws {
        let body = Self.bodies[index]
        for motion in Motion.all(for: body.kind) {
            let scene = try Scene(body, motion), count = scene.clip.frameCount
            guard scene.clip.loops else { continue }
            /// How far the end of a bone is from the middle between shortly before and shortly after the first frame.
            func bend(_ bone: Bone, _ time: Double) -> Float {
                let places = [Double(count) - time, 0, time].map { scene.matrices($0)[bone.id]!.transform(point: bone.tail) }
                return simd_distance(places[1], (places[0] + places[2]) / 2)
            }
            for bone in scene.project.skeleton.bones {
                // A curve is four times as flat at half the distance. At a corner it is only half.
                let near = bend(bone, 0.125), far = bend(bone, 0.25)
                #expect(near < far * 0.4 + scene.size * 0.002, "\(body.name) \(motion) \(bone.name): \(near) and \(far)")
            }
        }
    }

    // MARK: Gallery

    /// Rows are as full as they can be, and none is ever cut.
    @Test func cardsStandInWholeRows() {
        func grid(_ count: Int, _ width: CGFloat, _ height: CGFloat) -> [Int] {
            let grid = MotionGrid(count: count, room: CGSize(width: width, height: height))
            return [grid.columns, grid.rows, grid.shown]
        }
        // An iPad mini in both directions, less the timeline.
        for (width, height) in [(CGFloat(712), CGFloat(880)), (1100, 540)] {
            #expect(grid(9, width, height) == [3, 3, 3] && grid(7, width, height) == [4, 2, 2])
            #expect(grid(5, width, height) == [3, 2, 2] && grid(4, width, height) == [4, 1, 1] && grid(2, width, height) == [2, 1, 1])
        }
        // Above the large timeline there is only room for two rows, so they get longer.
        #expect(grid(9, 1100, 340) == [5, 2, 2] && grid(7, 1100, 340) == [4, 2, 2])
        // Small windows have fewer columns, and scroll only when there is no other way.
        #expect(grid(7, 420, 600) == [3, 3, 3] && grid(9, 320, 700) == [2, 5, 4] && grid(9, 420, 330) == [3, 3, 2] && grid(9, 200, 100) == [2, 5, 1])
        for count in 1...12 {
            for width in stride(from: CGFloat(300), to: 1200, by: 70) {
                let grid = MotionGrid(count: count, room: CGSize(width: width, height: 500))
                #expect(grid.columns * grid.rows >= count && grid.columns * (grid.rows - 1) < count && (1...grid.rows).contains(grid.shown))
                #expect(grid.size.width + 2 * MotionGrid.padding <= max(width, 280))
            }
        }
    }

    // MARK: Animals

    /// Which paws are on the ground: back left, front left, back right, front right.
    private func paws(_ scene: Scene, at time: Double) -> [Bool] {
        let soles = scene.soles(time), legs = scene.puppet.legs + scene.puppet.frontLegs, back = scene.puppet.legs.count
        func stands(isLeft: Bool, isFront: Bool) -> Bool {
            let index = legs.indices.first { legs[$0].isLeft == isLeft && ($0 >= back) == isFront }!
            return soles[index].map(\.y).min()! < scene.size * 0.012
        }
        return [stands(isLeft: true, isFront: false), stands(isLeft: true, isFront: true), stands(isLeft: false, isFront: false), stands(isLeft: false, isFront: true)]
    }

    @Test(arguments: ["dog", "horse"]) func animalsWalkInFourBeats(name: String) throws {
        let scene = try Scene(Self.bodies.first { $0.name == name }!, .walk), count = scene.clip.frameCount * 2
        let steps = (0..<count).map { paws(scene, at: Double($0) / 2) }
        // One after the other, a quarter of the round apart.
        let landings = (0..<4).map { paw in Double((0..<count).first { steps[$0][paw] && !steps[($0 + count - 1) % count][paw] }!) / Double(count) }
        for (landing, wanted) in zip(landings, [0, 0.25, 0.5, 0.75]) {
            let gap = abs(landing - wanted)
            #expect(min(gap, 1 - gap) < 0.09, "\(landings)")
        }
        let standing = steps.map { $0.count(where: { $0 }) }
        #expect(standing.allSatisfy { $0 >= 2 } && standing.count(where: { $0 >= 3 }) > count * 6 / 10, "\(standing)")
    }

    @Test(arguments: ["dog", "horse"]) func animalsGallop(name: String) throws {
        let scene = try Scene(Self.bodies.first { $0.name == name }!, .run), count = scene.clip.frameCount * 2, legs = scene.puppet.legs.count
        let steps = (0..<count).map { paws(scene, at: Double($0) / 2) }
        #expect(steps.count { !$0.contains(true) } > count / 8, "Nobody is in the air")
        // The legs reach out from each other, and gather below the body.
        let spans = (0..<count).map { moment -> Float in
            let feet = scene.soles(Double(moment) / 2).map { $0.reduce(0) { $0 + $1.z } / Float($0.count) }
            return (feet[legs...].reduce(0, +) - feet[..<legs].reduce(0, +)) / Float(legs)
        }
        let rest = scene.puppet.frontLegs[0].ankle.z - scene.puppet.legs[0].ankle.z
        #expect(spans.max()! > rest * 1.35 && spans.min()! < rest * 0.65, "\(spans.min()! / rest) to \(spans.max()! / rest)")
        // The back legs push together, and so do the front legs.
        #expect(steps.contains { $0[0] && $0[2] } && steps.contains { $0[1] && $0[3] })
    }

    @Test(arguments: ["dog", "horse"]) func animalsReachTheirFoodAndSitOnTheGround(name: String) throws {
        let body = Self.bodies.first { $0.name == name }!
        func lowest(_ scene: Scene, _ role: BoneRole, _ time: Double) -> Float {
            let bones = scene.matrices(time), mesh = scene.project.layers[0].mesh, bone = scene.project.skeleton.bone(role)!.id
            return mesh.faces.filter { $0.bone == Int32(bone) }.flatMap(\.indices).map { bones[bone]!.transform(point: mesh.position($0)).y }.min()! / scene.size
        }
        let eat = try Scene(body, .eat), sit = try Scene(body, .sit)
        #expect(abs(lowest(eat, .head, 22)) < 0.03 && lowest(eat, .head, 0) > 0.4)
        #expect(lowest(sit, .hips, 48) < 0.05 && lowest(sit, .hips, 0) > 0.3 && lowest(sit, .head, 48) > 0.4)
    }

    /// Sheep, pigs and bulls have a short head on a large body. Nobody lies down to eat, and nobody slides over the grass for it.
    @Test(arguments: Specimen.animals.filter { $0.boxes.contains { $0.part == .foreleg } }.map(\.name), [Specimen.Build.tiled, .grown]) func everyAnimalEatsStanding(name: String, build: Specimen.Build) throws {
        var project = Project.starter()
        project.layers[0].mesh = try #require(Specimen.animals.first { $0.name == name }).mesh(build).mesh
        for style in [WeightStyle.rigid, .smooth] {
            let scene = try Scene((name, .animal, project), .eat, style), slide = slide(scene, .eat)
            #expect(slide.way < 0.08, "\(style) at \(slide.time): \(slide.way)")
            #expect(scene.lowest(22) > -0.035 * scene.size, "\(style): \(scene.lowest(22) / scene.size)")
            guard style == .rigid else { continue }
            let skeleton = scene.project.skeleton, head = scene.puppet.part(skeleton.bone(.neck) ?? skeleton.bone(.head)), mesh = scene.project.layers[0].mesh
            func lowest(_ bones: Set<Int>) -> Float {
                let matrices = scene.matrices(22)
                return mesh.faces.filter { bones.contains(Int($0.bone)) }.flatMap { face in face.indices.map { matrices[Int(face.bone)]!.transform(point: mesh.position($0)).y } }.min()! / scene.size
            }
            #expect(abs(lowest(head)) < 0.04 && lowest(scene.puppet.core) > 0.02, "\(lowest(head)) \(lowest(scene.puppet.core))")
        }
    }

    // MARK: Birds

    @Test func wingsPushDownFasterThanTheyRise() throws {
        for motion in [Motion.fly, .flap] {
            let scene = try Scene(Self.bodies.first { $0.name == "bird" }!, motion), count = scene.clip.frameCount * 2, wing = try #require(scene.project.skeleton.bone(.wing, isLeft: true))
            let tips = (0..<count).map { moment -> Float in
                let bone = scene.matrices(Double(moment) / 2)[wing.id]!
                return bone.transform(point: wing.tail).y - bone.transform(point: wing.head).y
            }
            let ways = tips.indices.map { tips[($0 + 1) % count] - tips[$0] }
            #expect(ways.count { $0 < 0 } < ways.count { $0 > 0 } * 3 / 4 && -ways.min()! > ways.max()! * 1.2, "\(motion)")
        }
        // The body rises with every stroke.
        let fly = try Scene(Self.bodies.first { $0.name == "bird" }!, .fly), body = fly.puppet.root!
        let heights = (0..<fly.clip.frameCount).map { fly.matrices(Double($0))[body.id]!.transform(point: body.head).y / fly.size }
        #expect(heights.max()! - heights.min()! > 0.1 && heights.firstIndex(of: heights.min()!)! < heights.firstIndex(of: heights.max()!)!)
    }

    // MARK: Falling

    @Test(arguments: bodies.indices.filter { bodies[$0].kind == .person }) func whoeverFallsLiesOnTheGround(index: Int) throws {
        let body = Self.bodies[index]
        for style in [WeightStyle.rigid, .smooth] {
            let scene = try Scene(body, .fall, style), end = Double(scene.clip.frameCount), bones = scene.matrices(end), skeleton = scene.project.skeleton
            #expect(!scene.clip.loops && abs(scene.lowest(end)) < scene.size * 0.012, "\(body.name)")
            // Nothing moves anymore, and the body is as flat as it is thick.
            let head = skeleton.bone(.head)!.id, before = scene.matrices(end - 4)[head]!
            #expect(simd_distance(bones[head]!.transform(point: .up), before.transform(point: .up)) < scene.size * 0.01)
            let bounds = scene.mesh(end)[0].bounds!, depth = scene.project.bounds!.max.z - scene.project.bounds!.min.z
            #expect(bounds.max.y < max(depth * 1.15, scene.size * 0.3), "\(body.name)")
            guard style == .rigid else { continue }
            // Head, legs and the body itself all touch the ground. Short arms may hang beside a large head.
            let limbs = skeleton.bones.filter { [.head, .thigh].contains($0.role) }.map { [$0.id] + skeleton.descendants(of: $0.id) }
            for part in limbs + [skeleton.bones.filter { [.hips, .spine].contains($0.role) }.map(\.id)] {
                let faces = scene.project.layers.flatMap { layer in
                    layer.mesh.faces.filter { part.contains(Int($0.bone)) }.flatMap { face in face.indices.map { bones[Int(face.bone)]!.transform(point: layer.mesh.position($0)).y } }
                }
                guard let low = faces.min() else { continue }
                #expect(low < scene.size * 0.03, "\(body.name) \(skeleton.bone(part[0])!.name): \(low / scene.size)")
            }
        }
    }
}
