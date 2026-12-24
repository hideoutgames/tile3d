import Testing
import simd
@testable import Tile3D

extension Specimen: CustomTestStringConvertible {
    var testDescription: String { name }
}

/// Measures bones and tiles on many bodies, built in the ways that people build them.
struct SpecimenTests {
    /// How far off a body may be: its joints as a share of its size, and its tiles as a share of all.
    private struct Limit {
        var joints: Float = 0.035
        var tiles: Float = 0.03
        /// Things that may follow two bones, such as a shield that has grown together with the arm behind it.
        var torn = 0
        var missing = 0
    }

    /// Where a body gives less away once everything has grown together.
    private static let grownLimits: [String: Limit] = [
        "wizard": Limit(tiles: 0.06), "cape": Limit(torn: 1), "backpack": Limit(tiles: 0.04), "dwarf": Limit(tiles: 0.2), "knight": Limit(tiles: 0.1, torn: 1),
        "cheering": Limit(tiles: 0.04), "one arm": Limit(tiles: 0.05), "pauldrons": Limit(joints: 0.12, tiles: 0.2, torn: 2), "three blocks": Limit(joints: 0.07, tiles: 0.18),
        "arms slanted": Limit(tiles: 0.04), "gorilla": Limit(tiles: 0.05), "staff": Limit(tiles: 0.19), "two swords": Limit(tiles: 0.13, torn: 2), "details": Limit(torn: 1),
        "frog": Limit(joints: 0.12, tiles: 0.34), "parrot": Limit(joints: 0.12, tiles: 0.28, missing: 2)
    ]
    private static let limits: [String: Limit] = ["frog": Limit(joints: 0.09, tiles: 0.05)]

    @Test(arguments: Specimen.collection) func bonesAndTilesFindTheirPlace(specimen: Specimen) throws {
        for build in Specimen.Build.allCases {
            let fitting = try #require(Fitting(specimen, build)), isGrown = build == .pulled || build == .grown
            let limit = (isGrown ? Self.grownLimits : Self.limits)[specimen.name] ?? Limit()
            #expect(fitting.error < limit.joints, "\(build), joints \(fitting.distances)")
            #expect(fitting.share <= limit.tiles, "\(build), \(fitting.wrong.count) of \(fitting.tileCount) tiles")
            #expect(fitting.torn <= limit.torn && fitting.missing.count <= limit.missing && fitting.extra.isEmpty, "\(build), \(fitting.torn) torn, \(fitting.missing), \(fitting.extra)")
        }
    }

    /// Nobody chose these, so they show whether the rules hold for others as well.
    @Test(arguments: [("people", Specimen.person(byChance:)), ("animals", Specimen.animal(byChance:)), ("birds", Specimen.bird(byChance:))] as [(String, @Sendable (Int) -> Specimen)])
    func bodiesThatNobodyChoseFitAsWell(name: String, body: @Sendable (Int) -> Specimen) {
        for (build, joints, tiles) in [(Specimen.Build.tiled, Float(0.01), Float(0.006)), (.pulled, 0.02, 0.03)] {
            let fittings = (0..<60).compactMap { Fitting(body($0), build) }
            #expect(fittings.count == 60)
            #expect(fittings.reduce(0) { $0 + $1.error } / 60 < joints, "\(name), \(build)")
            #expect(fittings.reduce(0) { $0 + $1.share } / 60 < tiles, "\(name), \(build)")
        }
    }

    /// Models stand anywhere and look anywhere. Nothing tells where somebody without feet looks, and seen from behind, left and right trade places.
    @Test(arguments: ["figure", "knight", "big shoes", "robot", "elephant", "cat", "duck", "eagle"]) func placeAndDirectionDoNotMatter(name: String) throws {
        let specimen = try #require(Specimen.collection.first { $0.name == name }), (mesh, owners) = specimen.mesh(.tiled)
        let showsFront = specimen.kind != .person || specimen.boxes.contains { $0.part == .foot }
        for degrees: Float in [30, 90, 137, 180, -90] {
            let turn = simd_quatf(angle: degrees * .pi / 180, axis: .up), way = SIMD3<Float>(40, 3, -25)
            var moved = mesh
            moved.updateVertices(moved.vertices.indices) { $1.position = turn.act($1.position) + way }
            let skeleton = try #require(Skeleton.fitted(specimen.kind, to: [moved], pixel: Figure.pixel))
            let isBehind = simd_dot(skeleton.facing.forward, turn.act(.forward)) < 0
            #expect(abs(simd_dot(skeleton.facing.forward, turn.act(.forward))) > 0.999 && !(isBehind && showsFront), "\(degrees)")
            let faces = AutoWeights(skeleton: skeleton, style: .rigid, pixel: Figure.pixel).results(for: [moved])[0].faces
            var back = Skeleton()
            for bone in skeleton.bones {
                let isLeft = bone.name.hasSuffix(".L"), name = isBehind && (isLeft || bone.name.hasSuffix(".R")) ? bone.name.dropLast() + (isLeft ? "R" : "L") : bone.name
                back.add(name: name, role: bone.role, parent: bone.parent, head: turn.inverse.act(bone.head - way), tail: turn.inverse.act(bone.tail - way))
            }
            let fitting = Fitting(specimen, mesh: mesh, owners: owners, skeleton: back, faces: faces)
            #expect(fitting.error < 0.04 && fitting.share < 0.02 && fitting.missing.isEmpty, "\(degrees), \(fitting.distances), \(fitting.share)")
        }
    }

    @Test func partsInLayersOfTheirOwnBelongTogether() throws {
        let knight = try #require(Specimen.people.first { $0.name == "knight" }), whole = knight.mesh(.tiled)
        let layers = knight.boxes.indices.map { index in
            var one = knight
            one.boxes = [knight.boxes[index]]
            return one.mesh(.tiled).mesh
        }
        let skeleton = try #require(Skeleton.fitted(.person, to: layers, pixel: Figure.pixel))
        #expect(skeleton.bones == Skeleton.fitted(.person, to: [whole.mesh], pixel: Figure.pixel)?.bones)
        let faces = AutoWeights(skeleton: skeleton, style: .rigid, pixel: Figure.pixel).results(for: layers).flatMap(\.faces)
        #expect(Fitting(knight, mesh: whole.mesh, owners: whole.owners, skeleton: skeleton, faces: faces).wrong.isEmpty)
    }
}
