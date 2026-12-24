import Foundation
import simd
@testable import Tile3D

/// A model whose parts are known, so that bones can be measured against it.
///
/// Everything is in pixels, stands on y = 0 and looks along positive z. Limbs are listed once and are there on both sides.
struct Specimen: Sendable {
    typealias Place = SIMD3<Float>

    /// What a box belongs to.
    enum Part: String, Sendable {
        case head, neck, body, arm, hand, leg, foot, foreleg, wing, tail, link
        /// Can follow the arm or the body.
        case shoulder
        /// Has no border, such as a head that goes over into the body.
        case trunk
        /// What the model stands on.
        case ground
    }

    struct Box: Sendable {
        var low: Place
        var high: Place
        var part: Part
        /// 1 on the left, -1 on the right, and 0 in the middle.
        var side: Float = 0
        /// Something that is held or worn stays in one piece.
        var isThing = false
        /// Turned around a point, for limbs that stand at an angle.
        var turn = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
        var pivot = Place.zero

        func place(_ point: Place) -> Place { pivot + turn.act(point - pivot) }

        func contains(_ point: Place, margin: Float = 0) -> Bool {
            let own = pivot + turn.inverse.act(point - pivot)
            return all(own .>= low - margin) && all(own .<= high + margin)
        }

        var mirrored: Box {
            var other = self
            (other.low.x, other.high.x, other.side, other.pivot.x) = (-high.x, -low.x, -side, -pivot.x)
            other.turn = simd_quatf(ix: turn.imag.x, iy: -turn.imag.y, iz: -turn.imag.z, r: turn.real)
            return other
        }
    }

    /// A joint that has a right place.
    enum Spot: String, Sendable {
        case neck, shoulder, hand, hip, sole
        case foreHip, tail, tailTip
    }

    /// How people build it.
    enum Build: String, CaseIterable, Sendable {
        /// Boxes of their own, stretched until they fit.
        case stretched
        /// The same boxes with many small tiles.
        case tiled
        /// Everything was pulled out of one block, so all of it hangs together.
        case pulled
        /// Many small blocks that have grown together.
        case grown
    }

    var name: String
    var kind: SkeletonKind
    var boxes: [Box]
    /// Where joints belong. Those of limbs are on the left side.
    var joints: [Spot: Place] = [:]
    /// Bones that make no sense here.
    var without: Set<BoneRole> = []
    /// Only the left arm is there.
    var hasOneArm = false
    /// The line that a chain follows, from its first bone to its last.
    var course: [Place] = []

    var size: Float {
        let points = boxes.filter { $0.part != .ground }.flatMap { box in Self.corners(box.low, box.high).map(box.place) }
        return ModelShape.Box(points)!.size.max()
    }
    var hasSlantedBoxes: Bool { boxes.contains { $0.turn.real < 0.9999 } }

    // MARK: Building

    static func corners(_ low: Place, _ high: Place) -> [Place] {
        [low.x, high.x].flatMap { x in [low.y, high.y].flatMap { y in [low.z, high.z].map { SIMD3(x, y, $0) } } }
    }

    /// The model with the boxes that each of its tiles belongs to.
    func mesh(_ build: Build, tile: Float = 4) -> (mesh: Mesh, owners: [[Int]]) {
        switch build {
        case .stretched: separate(tile: .infinity)
        case .tiled: separate(tile: tile)
        case .pulled: joined(tile: .infinity)
        case .grown: joined(tile: tile / 2)
        }
    }

    private static let sheet = UUID()

    private func separate(tile: Float) -> (mesh: Mesh, owners: [[Int]]) {
        var mesh = Mesh(), owners: [[Int]] = []
        for (index, box) in boxes.enumerated() {
            let size = box.high - box.low, count = SIMD3<Int>((size / tile).rounded(.up)).clamped(lowerBound: .one, upperBound: SIMD3(repeating: 64))
            var part = TileSkin()
            for side in BlockSide.allCases {
                let c = side.corners, right = c[1] - c[0], up = c[3] - c[0]
                let columns = Int(dot(simd_abs(right), SIMD3<Float>(count))), rows = Int(dot(simd_abs(up), SIMD3<Float>(count)))
                for row in 0..<rows {
                    for column in 0..<columns {
                        func corner(_ x: Int, _ y: Int) -> Place {
                            let unit = c[0] + right * (Float(x) / Float(columns)) + up * (Float(y) / Float(rows))
                            return box.place(box.low + unit * size) * Figure.pixel
                        }
                        part.add([corner(column, row), corner(column + 1, row), corner(column + 1, row + 1), corner(column, row + 1)], box.part, Self.sheet)
                    }
                }
            }
            mesh.append(part.mesh)
            owners += Array(repeating: [index], count: part.mesh.faces.count)
        }
        return (mesh, owners)
    }

    /// The skin around all boxes together. The grid has lines wherever a box begins or ends, and more where cells would get too large.
    private func joined(tile: Float) -> (mesh: Mesh, owners: [[Int]]) {
        let points = boxes.flatMap { box in Self.corners(box.low, box.high).map(box.place) }, slanted = hasSlantedBoxes
        let lines = (0..<3).map { axis -> [Float] in
            let stops = Set(points.map { slanted ? $0[axis].rounded() : $0[axis] }).sorted()
            let tile = slanted ? min(tile, 1) : tile
            return stops.isEmpty ? [] : [stops[0]] + zip(stops, stops.dropFirst()).flatMap { low, high -> [Float] in
                let count = max(Int(((high - low) / tile).rounded(.up)), 1)
                return (1...count).map { low + (high - low) * Float($0) / Float(count) }
            }
        }
        let count = SIMD3(lines[0].count - 1, lines[1].count - 1, lines[2].count - 1)
        var filled = [[Int]](repeating: [], count: count.x * count.y * count.z)
        func number(_ cell: SIMD3<Int>) -> Int { (cell.z * count.y + cell.y) * count.x + cell.x }
        func place(_ cell: SIMD3<Int>) -> Place { SIMD3(lines[0][cell.x], lines[1][cell.y], lines[2][cell.z]) }
        for z in 0..<count.z {
            for y in 0..<count.y {
                for x in 0..<count.x {
                    let cell = SIMD3(x, y, z), middle = (place(cell) + place(cell &+ 1)) / 2
                    filled[number(cell)] = boxes.indices.filter { boxes[$0].contains(middle) }
                }
            }
        }
        var skin = TileSkin(), owners: [[Int]] = []
        for z in 0..<count.z {
            for y in 0..<count.y {
                for x in 0..<count.x {
                    let cell = SIMD3(x, y, z), own = filled[number(cell)]
                    guard !own.isEmpty else { continue }
                    for side in BlockSide.allCases {
                        let next = cell &+ side.step
                        if all(next .>= 0), all(next .< count), !filled[number(next)].isEmpty { continue }
                        let corners = side.corners.map { place(cell &+ SIMD3<Int>($0)) * Figure.pixel }
                        skin.add(corners, boxes[own.last!].part, Self.sheet)
                        owners.append(own)
                    }
                }
            }
        }
        return (skin.mesh, owners)
    }
}

/// Adds tiles that share their corners.
private struct TileSkin {
    private var vertices: [Vertex] = []
    private var faces: [Face] = []
    private var known: [SIMD3<Int32>: Int32] = [:]

    var mesh: Mesh { Mesh(vertices: vertices, faces: faces) }

    mutating func add(_ corners: [SIMD3<Float>], _ part: Specimen.Part, _ sheet: UUID) {
        let numbers = corners.map { corner -> Int32 in
            let key = SIMD3<Int32>((corner * 4096).rounded(.toNearestOrAwayFromZero))
            if let index = known[key] { return index }
            known[key] = Int32(vertices.count)
            vertices.append(Vertex(position: corner))
            return known[key]!
        }
        var face = Face(corners: SIMD4(numbers[0], numbers[1], numbers[2], numbers[3]), uv: .zero, sheet: sheet)
        for (slot, uv) in Figure.tile(part.tile % 8, part.tile / 8).enumerated() { face.setUV(uv, at: slot) }
        faces.append(face)
    }
}

extension Specimen.Part {
    /// The tile of the first sheet that shows it.
    var tile: Int {
        switch self {
        case .head: 3
        case .neck: 11
        case .body, .trunk: 16
        case .arm: 19
        case .hand, .shoulder: 45
        case .leg: 24
        case .foot: 41
        case .foreleg: 26
        case .wing: 13
        case .tail: 42
        case .link: 14
        case .ground: 5
        }
    }
}
