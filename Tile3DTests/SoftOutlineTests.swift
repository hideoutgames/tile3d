import Foundation
import simd
import Testing
@testable import Tile3D

/// Slopes where an outline has stairs.
@MainActor struct SoftOutlineTests {
    /// Every letter is a solid pixel.
    private static func outline(_ rows: [String]) -> (outline: SoftOutline, width: Int, height: Int) {
        (SoftOutline(rows.flatMap { $0.map { $0 != "." } }, width: rows[0].count), rows[0].count, rows.count)
    }

    private static func image(_ rows: [String]) -> PixelImage { SpriteSample.image(rows) }

    private static func mesh(_ image: PixelImage, _ kind: BodyDepth.Kind = .extrude) -> Mesh {
        CarvedModel([.front: .picture(image)], turned: [:], depth: BodyDepth(kind: kind), pixelsPerUnit: 1).mesh
    }

    /// A crate stays a crate, and so does everything else that has long sides.
    @Test(arguments: [
        ["######", "######", "######"], ["#"], ["#####"], ["###...", "###...", "###...", "######", "######", "######"], ["..##..", "..##..", "..##..", "######", "######", "######", "..##..", "..##..", "..##.."],
        ["#######", "#######", "##...##", "##...##", "##...##", "#######", "#######"]
    ])
    func sharpCornersStay(_ rows: [String]) {
        let (outline, _, _) = Self.outline(rows)
        #expect(outline.moves.allSatisfy { $0 == .zero } && outline.others.isEmpty)
    }

    /// Steps of the same size end up in one straight line, whether it is steep or not.
    @Test func stairsBecomeStraight() {
        for (across, down) in [(1, 1), (2, 1), (1, 2), (2, 2)] {
            let steps = 8, width = across * steps, height = down * steps, solid = (0..<width * height).map { $0 % width / across <= $0 / width / down }
            let outline = SoftOutline(solid, width: width)
            // The corners between the steps, without those at both ends.
            let places = (2..<steps - 2).flatMap { step in [SIMD2(step * across, step * down), SIMD2((step + 1) * across, step * down)] }.map { SIMD2<Float>($0) + outline.moves[$0.y * (width + 1) + $0.x] }
            let way = simd_normalize(places.last! - places[0])
            #expect(places.allSatisfy { abs(cross($0 - places[0], way).z) < 1e-4 }, "\(across) \(down) \(places)")
            #expect(places != places.map { $0.rounded(.toNearestOrAwayFromZero) })
        }
    }

    /// Whatever the picture is, nothing moves far, every pixel is still there, and a mirror shows the same.
    @Test func everyPixelKeepsItsPlace() {
        var dice = Dice(3)
        for round in 0..<400 {
            let image = dice.sheet().composite, solid = image.pixels.map { $0.a > 0 }, outline = SoftOutline(solid, width: image.width), wide = image.width + 1
            #expect(outline.moves.allSatisfy { simd_reduce_max(simd_abs($0)) <= 0.5 } && outline.others.values.allSatisfy { simd_reduce_max(simd_abs($0)) <= 0.5 }, "round \(round)")
            let mirrored = SoftOutline(solid.indices.map { solid[$0 / image.width * image.width + image.width - 1 - $0 % image.width] }, width: image.width)
            for (crossing, move) in outline.moves.enumerated() where outline.others[crossing] == nil {
                let other = crossing / wide * wide + image.width - crossing % wide
                #expect(simd_distance(mirrored.moves[other], SIMD2(-move.x, move.y)) < 1e-5, "round \(round) \(crossing)")
            }
            guard solid.contains(true) else { continue }
            let mesh = Self.mesh(image)
            #expect(mesh.isClosed && mesh.strayCorners == 0, "round \(round)")
            // No tile of the front is turned over or squeezed to nothing.
            let front = mesh.faces.indices.filter { mesh.normal(of: $0).z > 0.5 }, shown = Set(front.flatMap { index in mesh.faces[index].triangles.map { (index, $0) } }.compactMap { index, corners -> Int? in
                let places = [corners.0, corners.1, corners.2].map { mesh.position(mesh.faces[index][$0]) }
                return cross(places[1] - places[0], places[2] - places[0]).z > 1e-3 ? index : nil
            })
            #expect(shown.count == front.count, "round \(round)")
        }
    }

    /// Pixels that only touch at a corner make a line, which is as wide everywhere as one of them.
    @Test func diagonalLinesHangTogether() throws {
        let image = Self.image((0..<8).map { row in (0..<8).map { $0 == row ? "K" : "." }.joined() }), mesh = Self.mesh(image)
        #expect(mesh.isClosed && mesh.strayCorners == 0)
        // One body, and not eight.
        var seen: Set<Int> = [0], open = [0], neighbors: [Int: Set<Int>] = [:]
        for edge in mesh.uniqueEdges { neighbors[edge.a, default: []].insert(edge.b); neighbors[edge.b, default: []].insert(edge.a) }
        while let next = open.popLast() { for other in neighbors[next]! where seen.insert(other).inserted { open.append(other) } }
        #expect(seen.count == mesh.vertices.count)
        // Across its middle, one pixel to the right is as far as it goes.
        for height: Float in [2.1, 3.5, 4.8] {
            let hits = stride(from: Float(-4), to: 4, by: 0.05).filter { mesh.hit(Ray(origin: SIMD3($0, height, 50), direction: SIMD3(0, 0, -1))) != nil }
            #expect(abs(try #require(hits.last) - #require(hits.first) - 1) < 0.12, "\(height)")
        }
    }

    /// Long flat sides and slopes have a few large tiles, however many pixels they show.
    @Test func whatLiesInOnePlaneIsOneTile() {
        let bar = PixelImage(width: 8, height: 40, fill: .white)
        #expect(Self.mesh(bar).faces.count == 6)
        // Four slopes along each side, and what is needed at both ends.
        #expect(Self.mesh(bar, .inflate).triangleCount < 400)
        // Larger pictures have larger facets, and not more of them.
        var counts: [Int] = []
        for size in [24, 48, 96] {
            var disc = PixelImage(width: size, height: size)
            for y in 0..<size { for x in 0..<size where hypot(Float(x) - Float(size - 1) / 2, Float(y) - Float(size - 1) / 2) < Float(size) / 2 { disc[x, y] = .white } }
            counts.append(Self.mesh(disc, .inflate).triangleCount)
        }
        #expect(counts[2] < counts[0] * 5, "\(counts)")
    }
}
