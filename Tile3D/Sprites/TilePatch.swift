import Foundation
import simd

/// What is left of a part of a sheet without its clear pixels.
nonisolated struct Cutout: Sendable {
    let shape: Silhouette
    /// Whether there is anything to cut away.
    let hasClearPixels: Bool

    /// Nil when some of the outlines do not follow the lines between pixels, like that of a tile that was cut from corner to corner.
    ///
    /// `stops` are places on the outline that need a point, because another tile has one there. `least` is how much a pixel has to show at least.
    init?(_ outlines: [[SIMD2<Float>]], of sheet: Sheet, least: UInt8?, stops: [SIMD2<Float>] = []) {
        let all = outlines.joined(), low = all.reduce(all.first!, simd_min), high = all.reduce(all.first!, simd_max)
        func lines(_ axis: Int) -> [Float] {
            let whole = (Int(low[axis].rounded(.up))...max(Int(high[axis].rounded(.down)), Int(low[axis].rounded(.up)))).map(Float.init).filter { $0 >= low[axis] && $0 <= high[axis] }
            return Set(whole + all.map { $0[axis] } + stops.map { $0[axis] }).sorted()
        }
        let x = lines(0), y = lines(1), columns = x.count - 1, rows = y.count - 1
        guard columns > 0, rows > 0, columns * rows < 1 << 24 else { return nil }
        let places = (x: Dictionary(uniqueKeysWithValues: zip(x, x.indices)), y: Dictionary(uniqueKeysWithValues: zip(y, y.indices)))
        func middle(_ lines: [Float], _ index: Int) -> Float { (lines[index] + lines[index + 1]) / 2 }

        var isCovered = [Bool](repeating: false, count: columns * rows), area: Float = 0, covered: Float = 0
        for outline in outlines {
            let left = outline.map { places.x[$0.x]! }.min()!, right = outline.map { places.x[$0.x]! }.max()!, top = outline.map { places.y[$0.y]! }.min()!, bottom = outline.map { places.y[$0.y]! }.max()!
            area += abs(outline.indices.reduce(0) { $0 + cross(outline[$1], outline[($1 + 1) % outline.count]).z }) / 2
            for row in top..<bottom {
                for column in left..<right where !isCovered[row * columns + column] && Mesh.contains(SIMD2(middle(x, column), middle(y, row)), in: outline) {
                    isCovered[row * columns + column] = true
                    covered += (x[column + 1] - x[column]) * (y[row + 1] - y[row])
                }
            }
        }
        guard abs(area - covered) < 0.01 + area * 1e-4 else { return nil }

        let first = PixelPoint(x: Int(low.x.rounded(.down)), y: Int(low.y.rounded(.down))), pixels = PixelRect(
            x: first.x, y: first.y, width: max(Int(high.x.rounded(.up)) - first.x, 1), height: max(Int(high.y.rounded(.up)) - first.y, 1))
        let solid = sheet.solidParts(of: pixels, least: least)
        var parts = [UInt8](repeating: 0, count: columns * rows), hasClearPixels = false
        for row in 0..<rows {
            for column in 0..<columns where isCovered[row * columns + column] {
                let part = solid[(Int(middle(y, row).rounded(.down)) - first.y) * pixels.width + Int(middle(x, column).rounded(.down)) - first.x]
                parts[row * columns + column] = part
                if part == 0 { hasClearPixels = true }
            }
        }
        let crossings = Set(stops.map { places.y[$0.y]! * (columns + 1) + places.x[$0.x]! })
        shape = Silhouette(parts: parts, x: x, y: y, isStop: crossings.contains)
        self.hasClearPixels = hasClearPixels
    }
}

/// Remembers what was cut out already, because many tiles of a model show the same.
nonisolated final class CutoutTable {
    private struct Key: Hashable {
        var sheet: UUID
        var outlines: [[SIMD2<Float>]]
        var least: UInt8?
        var stops: Set<SIMD2<Float>>
    }

    private let sheets: [UUID: Sheet]
    private var known: [Key: Cutout?] = [:]

    init(_ sheets: [Sheet]) { self.sheets = Dictionary(sheets.map { ($0.id, $0) }) { first, _ in first } }

    func cutout(_ outlines: [[SIMD2<Float>]], of sheet: UUID, least: UInt8?, stops: [SIMD2<Float>]) -> Cutout? {
        guard let source = sheets[sheet] else { return nil }
        let key = Key(sheet: sheet, outlines: outlines, least: least, stops: Set(stops))
        if let known = known[key] { return known }
        let cutout = Cutout(outlines, of: source, least: least, stops: stops)
        known[key] = .some(cutout)
        return cutout
    }
}

/// Tiles of a mesh that show one picture together: they lie in one plane, and the picture runs on from each of them to the next.
nonisolated struct TilePatch {
    let faces: [Int]
    /// Where the sheet lies in space.
    let plane: PicturePlane
    let cutout: Cutout
    /// Without any shading or bones.
    let isPlain: Bool
    /// Where the corners of its tiles are on the sheet.
    let corners: [SIMD2<Float>: Int]
    /// The edges around it, and where they are on the sheet. The first place belongs to the first point of the edge.
    let borders: [(edge: Edge, from: SIMD2<Float>, to: SIMD2<Float>)]

    /// Nil when nothing can be cut out of these tiles, see `Cutout`.
    init?(_ faces: [Int], of mesh: Mesh, in table: CutoutTable, least: UInt8?, stops: [SIMD2<Float>] = []) {
        guard let plane = mesh.picturePlane(of: faces[0]) else { return nil }
        let outlines = faces.map { face in (0..<mesh.faces[face].count).map { Self.settled(mesh.faces[face].uv(at: $0)) } }
        guard let cutout = table.cutout(outlines, of: mesh.faces[faces[0]].sheet, least: least, stops: stops) else { return nil }
        var corners: [SIMD2<Float>: Int] = [:], edges: [Edge: (count: Int, from: SIMD2<Float>, to: SIMD2<Float>)] = [:]
        for (face, outline) in zip(faces, outlines) {
            for corner in outline.indices {
                let next = (corner + 1) % outline.count, from = mesh.faces[face][corner], to = mesh.faces[face][next]
                corners[outline[corner]] = from
                edges[Edge(from, to), default: (0, from < to ? outline[corner] : outline[next], from < to ? outline[next] : outline[corner])].count += 1
            }
        }
        borders = edges.filter { $0.value.count == 1 }.map { ($0.key, $0.value.from, $0.value.to) }.sorted { ($0.edge.a, $0.edge.b) < ($1.edge.a, $1.edge.b) }
        isPlain = faces.allSatisfy { index in !mesh.faces[index].isTinted && mesh.faces[index].indices.allSatisfy { !mesh.vertices[$0].isWeighted } }
        (self.faces, self.plane, self.cutout, self.corners) = (faces, plane, cutout, corners)
    }

    var shape: Silhouette { cutout.shape }

    /// The points of the mesh that its shape reaches.
    var points: [Int] { shape.points.compactMap { corners[$0] } }

    /// Takes away what rounding has left behind, so that equal places are the same.
    static func settled(_ place: SIMD2<Float>) -> SIMD2<Float> {
        let whole = place.rounded(.toNearestOrAwayFromZero), fine = (place * 1024).rounded(.toNearestOrAwayFromZero) / 1024
        return fine.replacing(with: whole, where: simd_abs(whole - place) .< 0.01)
    }

    /// Where a place on the sheet lies on an edge, from 0 at its first point to 1 at its second. Nil when it is somewhere else or right at an end.
    static func share(of place: SIMD2<Float>, from start: SIMD2<Float>, to end: SIMD2<Float>) -> Float? {
        let way = end - start, share = dot(place - start, way) / dot(way, way)
        return share > 1e-4 && share < 1 - 1e-4 && simd_distance(place, start + way * share) < 1e-3 ? share : nil
    }
}

nonisolated extension Mesh {
    /// How the picture of a tile lies in space. Nil when the tile is bent, or when it shows its picture stretched unevenly.
    func picturePlane(of index: Int) -> PicturePlane? {
        let face = faces[index], start = face.uv(at: 0), a = face.uv(at: 1) - start, b = face.uv(at: 2) - start, area = cross(a, b).z
        guard abs(area) > 1e-3 else { return nil }
        let first = position(face[1]) - position(face[0]), second = position(face[2]) - position(face[0])
        let right = (first * b.y - second * a.y) / area, down = (second * a.x - first * b.x) / area
        let plane = PicturePlane(origin: position(face[0]) - right * start.x - down * start.y, right: right, down: down)
        return face.count == 3 || simd_distance(plane(face.uv(at: 3)), position(face[3])) < Self.weldDistance ? plane : nil
    }

    /// Whether the picture of a tile runs on into another one that shares an edge with it.
    private func continues(_ first: Int, _ plane: PicturePlane, into second: Int) -> Bool {
        let a = faces[first], b = faces[second]
        // Shading goes from corner to corner, so it would look different on larger pieces.
        func isEven(_ face: Face) -> Bool { !face.isTinted || (1..<face.count).allSatisfy { face.tint(at: $0) == face.tint(at: 0) } }
        guard a.sheet == b.sheet, a.bone == b.bone, a.tint(at: 0) == b.tint(at: 0), isEven(a), isEven(b), dot(normal(of: first), normal(of: second)) > 0 else { return false }
        return (0..<b.count).allSatisfy { simd_distance(plane(b.uv(at: $0)), position(b[$0])) < Self.weldDistance }
    }

    /// Groups tiles that show one picture together. Those that show it bent or stretched have no plane, and are left out.
    func continuousTiles(among selected: [Int], _ table: EdgeTable) -> [[Int]] {
        let planes = Dictionary(uniqueKeysWithValues: selected.compactMap { face in picturePlane(of: face).map { (face, $0) } })
        var seen: Set<Int> = [], result: [[Int]] = []
        for start in selected where planes[start] != nil && seen.insert(start).inserted {
            var group = [start], next = 0
            while next < group.count {
                let face = group[next]
                next += 1
                for edge in faces[face].edges {
                    for use in table.uses(of: edge) where planes[use.face] != nil && !seen.contains(use.face) && continues(face, planes[face]!, into: use.face) {
                        seen.insert(use.face)
                        group.append(use.face)
                    }
                }
            }
            result.append(group.sorted())
        }
        return result
    }
}
