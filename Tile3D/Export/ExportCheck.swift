import Foundation
import simd

/// Something in a model that people would rather know before it goes to another app.
nonisolated struct Finding: Identifiable, Equatable, Sendable {
    enum Kind: String, CaseIterable, Sendable {
        /// Two tiles in the same place. Other apps cannot tell which one is in front, so it flickers there.
        case doubled
        /// A gap that a single tile would close.
        case missing
        /// Objects with nothing in them.
        case empty
    }

    struct Spot: Equatable, Sendable {
        /// The layer, or the object when that is empty.
        var owner: UUID
        /// The tiles that nobody can see, or the corners around a gap.
        var numbers: [Int] = []
        /// Edges around a gap, the way the tiles beside it have them.
        var edges: [Edge] = []
        var place = SIMD3<Float>.zero

        /// The same for as long as it is still there, whatever else changes.
        func name(_ kind: Kind) -> String {
            let steps = (place * 32).rounded(.toNearestOrAwayFromZero)
            return "\(kind.rawValue) \(owner) \(Int(steps.x)) \(Int(steps.y)) \(Int(steps.z))"
        }
    }

    let kind: Kind
    var spots: [Spot]
    var id: Kind { kind }
}

nonisolated extension Project {
    /// Looks through some objects for what may be wrong with them. Layers that are out of sight are no part of a file, and those of a level are made
    /// anew all the time.
    func findings(in objects: [SceneObject], beside ignored: Set<String> = []) -> [Finding] {
        var spots: [Finding.Kind: [Finding.Spot]] = [:], known: [PictureKey: Bool] = [:]
        func covers(_ face: Face) -> Bool {
            let key = PictureKey(sheet: face.sheet, uv: face.uv)
            if let isFull = known[key] { return isFull }
            known[key] = sheet(face.sheet)?.isFull(below: face) ?? false
            return known[key]!
        }
        // Built only when there is a gap somewhere, because most models have none.
        lazy var tree = TriangleTree(objects.flatMap(\.layers).filter { $0.isShown && !$0.isCollision }.map(\.mesh))
        for object in objects {
            for layer in object.layers where layer.isShown && !layer.isCollision && !layer.isMade && !layer.mesh.isEmpty {
                let mesh = layer.mesh, places = mesh.sharedPlaces, stacks = mesh.stacks(places)
                spots[.doubled, default: []] += mesh.coveredTiles(in: stacks, places, covers: covers).sorted().map { Finding.Spot(owner: layer.id, numbers: [$0], place: mesh.center(of: $0)) }
                spots[.missing, default: []] += mesh.missingTiles(places, countingOnce: stacks).filter { mesh.view(through: $0, among: tree) > Self.leastView }.map { gap in
                    Finding.Spot(owner: layer.id, numbers: gap.corners, edges: gap.edges, place: gap.corners.reduce(.zero) { $0 + mesh.position($1) } / Float(gap.corners.count))
                }
            }
            if object.layers.allSatisfy({ $0.mesh.isEmpty && $0.level?.isEmpty ?? true }) { spots[.empty, default: []].append(Finding.Spot(owner: object.id)) }
        }
        return Finding.Kind.allCases.compactMap { kind in
            let left = (spots[kind] ?? []).filter { !ignored.contains($0.name(kind)) }
            return left.isEmpty ? nil : Finding(kind: kind, spots: left)
        }
    }

    /// Puts right what was found, for as long as it is still there.
    mutating func fix(_ finding: Finding) {
        switch finding.kind {
        case .doubled:
            for (id, spots) in Dictionary(grouping: finding.spots, by: \.owner) { updateMesh(ofLayer: id) { $0.removeFaces(Set(spots.flatMap(\.numbers))) } }
        case .missing:
            let lengths = Dictionary(uniqueKeysWithValues: sheets.map { ($0.id, tileLength(of: $0)) })
            for spot in finding.spots {
                updateMesh(ofLayer: spot.owner) { mesh in
                    let beside = EdgeTable(mesh).uses(of: Edge(spot.numbers[0], spot.numbers[1])).first
                    mesh.fill(spot.numbers, tile: beside.flatMap { lengths[mesh.faces[$0.face].sheet] } ?? 1)
                }
            }
        case .empty:
            // A project always has an object.
            for spot in finding.spots where objects.count > 1 { objects.removeAll { $0.id == spot.owner } }
            if !objects.contains(where: { $0.id == activeObjectID }) { activeObjectID = objects.last!.id }
        }
    }

    private mutating func updateMesh(ofLayer id: UUID, _ change: (inout Mesh) -> Void) {
        guard let place = place(ofLayer: id) else { return }
        change(&objects[place.object].layers[place.layer].mesh)
    }

    /// Parts are often open where they touch another one, and nobody can see that.
    private static let leastView: Float = 0.4

    private struct PictureKey: Hashable {
        var sheet: UUID
        var uv: SIMD8<Float>
    }
}

private nonisolated extension Sheet {
    /// Whether nothing can be seen through a tile.
    func isFull(below face: Face) -> Bool {
        let area = face.pixelArea, outline = (0..<face.count).map { face.uv(at: $0) }, picture = composite
        guard area.intersection(bounds) == area else { return false }
        for y in area.y..<area.maxY {
            for x in area.x..<area.maxX where picture[x, y].a < 255 && Mesh.contains(SIMD2(Float(x) + 0.5, Float(y) + 0.5), in: outline) { return false }
        }
        return true
    }
}

nonisolated extension Mesh {
    /// For every point the first one at the same place, because parts that only touch each other have points of their own.
    var sharedPlaces: [Int] {
        var known = PointIndex(capacity: vertices.count)
        return vertices.indices.map { index in
            if let first = known.find(position(index)) { return first }
            known.insert(index, at: position(index))
            return index
        }
    }

    /// Tiles that lie in the same place and look into the same direction, from the lowest to the one on top.
    func stacks(_ places: [Int]) -> [[Int]] {
        var groups: [SIMD4<Int32>: [Int]] = [:]
        groups.reserveCapacity(faces.count)
        for (index, face) in faces.enumerated() {
            var corners = SIMD4<Int32>(repeating: -1)
            for corner in 0..<face.count { corners[corner] = Int32(places[face[corner]]) }
            groups[MeshBuilder.place(of: Face(corners: corners, uv: .zero, sheet: face.sheet)), default: []].append(index)
        }
        return groups.values.filter { $0.count > 1 }.flatMap { group in
            let normal = normal(of: group[0])
            return [group.filter { dot(self.normal(of: $0), normal) > 0 }, group.filter { dot(self.normal(of: $0), normal) <= 0 }].filter { $0.count > 1 }
        }
    }

    /// Tiles that cannot be seen, because one above them covers them or looks the same.
    func coveredTiles(in stacks: [[Int]], _ places: [Int], covers: (Face) -> Bool) -> Set<Int> {
        /// Whether both show the same pixels at each of their corners.
        func looksLike(_ one: Face, _ other: Face) -> Bool {
            one.sheet == other.sheet && (0..<one.count).allSatisfy { a in
                (0..<other.count).contains { places[other[$0]] == places[one[a]] && simd_distance(other.uv(at: $0), one.uv(at: a)) < 0.01 }
            }
        }
        var result: Set<Int> = []
        for stack in stacks {
            for (place, lower) in stack.enumerated() where stack[(place + 1)...].contains(where: { covers(faces[$0]) || looksLike(faces[$0], faces[lower]) }) { result.insert(lower) }
        }
        return result
    }

    /// A gap that a tile would close. Its corners are in the order of that tile.
    struct Gap {
        var corners: [Int]
        var edges: [Edge]
        fileprivate var places: Set<Int>
    }

    /// Gaps as large as one tile where the surface goes on all around, or that are the only ones in something closed. Things that stand on the
    /// ground are often open below, and larger openings are doors. Tiles in the same place count as one, or a gap beside them would have a border
    /// with two of them.
    func missingTiles(_ places: [Int], countingOnce stacks: [[Int]]) -> [Gap] {
        let others = Set(stacks.flatMap { $0.dropFirst() })
        struct Side { var from: Int, to: Int, face: Int }
        struct Key: Hashable {
            var a: Int, b: Int
            init(_ one: Int, _ other: Int) { (a, b) = (min(one, other), max(one, other)) }
        }
        // A tile that closes a gap goes around it the other way than those beside it.
        var sides: [Key: [Side]] = [:]
        for (index, face) in faces.enumerated() where !others.contains(index) {
            for corner in 0..<face.count {
                let from = face[(corner + 1) % face.count], to = face[corner]
                if places[from] != places[to] { sides[Key(places[from], places[to]), default: []].append(Side(from: from, to: to, face: index)) }
            }
        }
        let borders = sides.values.filter { $0.count == 1 }.map { $0[0] }
        guard !borders.isEmpty else { return [] }
        let ways = Dictionary(grouping: borders) { places[$0.from] }

        // Every loop is found once, from the corner with the lowest number.
        var loops: [[Side]] = []
        func follow(_ loop: [Side]) {
            let start = places[loop[0].from]
            for side in ways[places[loop.last!.to]] ?? [] {
                let end = places[side.to]
                if end == start, loop.count > 1 { loops.append(loop + [side]) }
                if end > start, loop.count < 3, !loop.contains(where: { places[$0.from] == end || places[$0.to] == end }) { follow(loop + [side]) }
            }
        }
        for side in borders where places[side.to] > places[side.from] { follow([side]) }

        let parts = parts(places), lowest = Dictionary(places.indices.map { (parts[places[$0]], position($0).y) }) { min($0, $1) }
        var gaps: [(gap: Gap, part: Int, isInside: Bool)] = [], open: [Int: Set<Key>] = [:]
        for side in borders {
            let part = parts[places[side.from]], ground = lowest[part]! + 0.01
            if position(side.from).y > ground || position(side.to).y > ground { open[part, default: []].insert(Key(places[side.from], places[side.to])) }
        }
        for loop in loops {
            let points = loop.map { position($0.from) }, middle = points.reduce(.zero, +) / Float(points.count)
            let across = points.indices.reduce(SIMD3<Float>.zero) { $0 + cross(points[$1] - middle, points[($1 + 1) % points.count] - middle) }, length = simd_length(across)
            let longest = points.indices.map { simd_distance(points[$0], points[($0 + 1) % points.count]) }.max()!
            // Edges that lie on each other enclose nothing, and a bent loop is no tile.
            guard length > longest * longest * 0.1 else { continue }
            let normal = across / length
            guard normal.y > -0.7, points.allSatisfy({ abs(dot($0 - middle, normal)) < longest * 0.25 }) else { continue }
            // The outer edge of a flat piece looks the same from below.
            let likeness = loop.map { dot(self.normal(of: $0.face), normal) }
            guard likeness.allSatisfy({ $0 > -0.5 }), Set(loop.map(\.face)).count > 1 else { continue }
            let gap = Gap(corners: loop.map(\.from), edges: loop.map { Edge($0.from, $0.to) }, places: Set(loop.map { places[$0.from] }))
            gaps.append((gap, parts[places[loop[0].from]], likeness.count { $0 > 0.9 } >= 3))
        }
        for (gap, part, _) in gaps {
            let corners = gap.corners.map { places[$0] }
            for index in corners.indices { open[part]?.remove(Key(corners[index], corners[(index + 1) % corners.count])) }
        }
        return gaps.filter { $0.isInside || open[$0.part]?.isEmpty ?? true }.map(\.gap).sorted { $0.corners.min()! < $1.corners.min()! }
    }

    /// From how many of all sides somebody can look into a gap, from 0 to 1. Something that lies right on it leaves none.
    func view(through gap: Gap, among tree: TriangleTree) -> Float {
        let points = gap.corners.map { position($0) }, middle = points.reduce(.zero, +) / Float(points.count)
        let normal = points.indices.reduce(SIMD3<Float>.zero) { $0 + cross(points[$1] - middle, points[($1 + 1) % points.count] - middle) }.normalizedOrZero
        let length = points.indices.map { simd_distance(points[$0], points[($0 + 1) % points.count]) }.max()!, directions = Self.directions(48).filter { dot($0, normal) > 0.35 }
        var open = 0, all = 0
        for place in [middle] + points.map({ simd_mix(middle, $0, SIMD3(repeating: 0.6)) }) {
            // From just behind it, because a wall may be right in its plane.
            let origin = place - normal * length * 0.02
            for direction in directions {
                all += 1
                if tree.isOpen(Ray(origin: origin, direction: direction), beyond: length * 4) { open += 1 }
            }
        }
        return all > 0 ? Float(open) / Float(all) : 0
    }

    /// A number for every place that all places have in common that hang together.
    private func parts(_ places: [Int]) -> [Int] {
        var parent = Array(vertices.indices)
        func root(_ index: Int) -> Int {
            var index = index
            while parent[index] != index {
                parent[index] = parent[parent[index]]
                index = parent[index]
            }
            return index
        }
        for face in faces { for corner in 1..<face.count { parent[root(places[face[corner]])] = root(places[face[0]]) } }
        return vertices.indices.map(root)
    }
}
