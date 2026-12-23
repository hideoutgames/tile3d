import Foundation
import simd

/// Something that shines on a model: many pixels that are close to each other, as one light.
nonisolated struct Lamp: Equatable, Sendable {
    var place: SIMD3<Float>
    /// The square of how wide it is.
    var width: Float
    /// Red, green and blue in linear light, multiplied with the area that gives them off.
    var power: SIMD3<Float>
    /// Where the light goes. A tile shines to its front, and a block with light on all sides everywhere, which makes this zero.
    var facing: SIMD3<Float>
    /// The bone that it follows most.
    var bone: Int32?

    var brightness: Float { dot(power, SIMD3(0.3, 0.59, 0.11)) }

    func moved(by matrix: simd_float4x4) -> Lamp {
        var result = self
        let turned = simd_float3x3(matrix.columns.0.xyz, matrix.columns.1.xyz, matrix.columns.2.xyz), scale = pow(abs(turned.determinant), 1 / 3)
        result.place = matrix.transform(point: place)
        result.facing = scale > 0 ? turned * facing / scale : .zero
        result.width *= scale * scale
        result.power *= scale * scale
        return result
    }

    /// As one light with others. Everything is weighed by how bright it is.
    static func joined(_ lamps: [Lamp]) -> Lamp? {
        let total = lamps.reduce(0) { $0 + $1.brightness }
        guard total > 0, var result = lamps.first else { return nil }
        func average(_ value: (Lamp) -> SIMD3<Float>) -> SIMD3<Float> { lamps.reduce(.zero) { $0 + value($1) * $1.brightness } / total }
        result.place = average(\.place)
        result.facing = average(\.facing)
        result.power = lamps.reduce(.zero) { $0 + $1.power }
        result.width = lamps.reduce(0) { $0 + ($1.width + distance_squared($1.place, result.place)) * $1.brightness } / total
        return result
    }

    /// The share of the floor around the lamp that nothing hides from it.
    func view(of floor: Float, past tree: TriangleTree) -> Float {
        let height = place.y - floor
        guard height > 0.01 else { return 1 }
        // Whatever holds the lamp is no obstacle.
        let start = width.squareRoot() * 1.5 + 0.05, count = 24
        let open = (0..<count).count { index in
            let tilt = 0.35 + 0.95 * (Float(index) + 0.5) / Float(count), turn = Float(index) * 2.399963
            let way = SIMD3(sin(tilt) * cos(turn), -cos(tilt), sin(tilt) * sin(turn)), length = height / cos(tilt)
            return length <= start || tree.hit(Ray(origin: place + way * start, direction: way), within: length - start) == nil
        }
        let share = Float(open) / Float(count)
        return share * share
    }

    // MARK: Finding

    /// More than these from one layer would not look any different.
    private static let most = 16

    /// Joins lamps that are close to each other, in larger and larger cells until few are left.
    static func gathered(_ lamps: [Lamp], cell: Float = 0.75) -> [Lamp] {
        struct Cell: Hashable {
            var place: SIMD3<Int32>
            var bone: Int32?
        }
        guard lamps.count > 1 else { return lamps }
        var cells: [Cell: [Lamp]] = [:]
        for lamp in lamps { cells[Cell(place: SIMD3<Int32>((lamp.place / cell).rounded(.down)), bone: lamp.bone), default: []].append(lamp) }
        guard cells.count <= most || cell > 1000 else { return gathered(cells.values.compactMap(joined), cell: cell * 2) }
        // Dictionaries have another order every time, and nothing on screen may depend on that.
        return cells.values.compactMap(joined).sorted { ($0.brightness, $0.place.x, $0.place.z) > ($1.brightness, $1.place.x, $1.place.z) }
    }
}

nonisolated extension Mesh {
    /// Everything that shines on this mesh. Most meshes have nothing of that kind, so finding that out has to be quick.
    func lamps(_ lights: [UUID: SheetLight]) -> [Lamp] {
        var shining: [(face: Int, light: SheetLight.Part)] = [], known: [TileArea: SheetLight.Part?] = [:], sheet: UUID?, light: SheetLight?
        for (index, face) in faces.enumerated() {
            // Neighbors usually share a sheet.
            if face.sheet != sheet { (sheet, light) = (face.sheet, lights[face.sheet]) }
            guard let light, light.isClose(to: face) else { continue }
            let tile = TileArea(face), part = known[tile] ?? light.part(tile.area)
            known[tile] = .some(part)
            if let part { shining.append((index, part)) }
        }
        guard !shining.isEmpty else { return [] }
        let table = VertexTable(self)
        return Lamp.gathered(shining.compactMap { lamp(on: $0.face, $0.light, table) })
    }

    private func lamp(on index: Int, _ light: SheetLight.Part, _ table: VertexTable) -> Lamp? {
        let face = faces[index]
        // How large a pixel of the sheet is in space.
        var area: Float = 0, pixels: Float = 0
        for (a, b, c) in face.triangles {
            area += simd_length(cross(position(face[b]) - position(face[a]), position(face[c]) - position(face[a]))) / 2
            pixels += abs(cross(face.uv(at: b) - face.uv(at: a), face.uv(at: c) - face.uv(at: a)).z) / 2
        }
        guard area > 0, pixels > 0.01 else { return nil }
        let size = face.uvBounds.max - face.uvBounds.min, share = min(pixels / max(size.x * size.y, 0.01), 1), pixel = area / pixels
        var tint = SIMD3<Float>.zero
        for corner in 0..<face.count { tint += face.tint(at: corner).linear / Float(face.count) }
        let middle = PixelPoint(x: Int(light.middle.x), y: Int(light.middle.y))
        let place = corners(of: middle, on: index).map { $0.reduce(.zero, +) / 4 } ?? center(of: index)
        let vertex = vertices[face[0]], slot = (0..<4).max { vertex.weights[$0] < vertex.weights[$1] }!
        return Lamp(
            place: place, width: light.count * share * pixel / .pi, power: light.color * tint * share * pixel,
            // A thin tile that nothing continues at its sides, such as a flame, is seen from both sides.
            facing: isThin(index, table) ? .zero : normal(of: index), bone: vertex.isWeighted ? vertex.bones[slot] : nil)
    }

    private func isThin(_ index: Int, _ table: VertexTable) -> Bool {
        let face = faces[index]
        let open = (0..<face.count).count { corner in
            let next = face[(corner + 1) % face.count]
            return !table.faces(of: face[corner]).contains { $0 != Int32(index) && faces[Int($0)].indices.contains(next) }
        }
        return open > 1
    }
}

nonisolated extension RGBA {
    /// How much light there is. On screen, half of it looks much brighter than half.
    var linear: SIMD3<Float> {
        func part(_ value: UInt8) -> Float { pow(Float(value) / 255, 2.2) }
        return SIMD3(part(r), part(g), part(b))
    }

    /// The light that something of this color gives off. People paint a lamp almost white where it is brightest, but its light has more color.
    var light: SIMD3<Float> {
        let light = linear, most = light.max()
        guard most > 0 else { return .zero }
        func part(_ value: Float) -> Float { pow(value / most, 1.5) * most }
        return SIMD3(part(light.x), part(light.y), part(light.z))
    }
}
