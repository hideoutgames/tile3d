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

    /// The share of the floor around the lamp that nothing hides from it. Floor below the model does not count, because nobody sees it.
    /// The tree has everything that does not shine.
    func view(of floor: Float, within reach: Float, past tree: TriangleTree) -> Float {
        guard place.y - floor > 0.01 else { return 1 }
        let count = 40
        var seen: Float = 0, lit: Float = 0
        for index in 0..<count {
            let turn = Float(index) * 2.399963, away = reach * 0.8 * (Float(index) + 0.5) / Float(count)
            let spot = SIMD3(place.x + cos(turn) * away, floor + 0.01, place.z + sin(turn) * away), way = spot - place, length = simd_length(way)
            guard tree.hit(Ray(origin: spot, direction: .up), within: 1000) == nil else { continue }
            seen += 1
            if tree.hit(Ray(origin: place, direction: way / length), within: length) == nil { lit += 1 }
        }
        return seen > 0 ? lit * lit / (seen * seen) : 0
    }

    // MARK: Gathering

    /// More than these from one layer would not look any different.
    private static let most = 16

    /// Turns everything that is connected into one light. Large areas such as a lake of lava become several, and lamps that are almost in
    /// the same place, such as the flames of a fire, only one.
    static func gathered(_ things: [[Lamp]], reach: Float = 1.5) -> [Lamp] {
        var result: [Lamp] = []
        for part in things.flatMap({ divided($0, reach: reach) }) {
            guard let lamp = joined(part) else { continue }
            if let near = result.firstIndex(where: { $0.bone == lamp.bone && distance_squared($0.place, lamp.place) < reach * reach / 9 }) {
                result[near] = joined([result[near], lamp]) ?? lamp
            } else {
                result.append(lamp)
            }
        }
        return result.count > most ? gathered(things, reach: reach * 1.5) : result
    }

    /// Cuts something large into even pieces.
    private static func divided(_ lamps: [Lamp], reach: Float) -> [[Lamp]] {
        guard lamps.count > 1 else { return [lamps] }
        var low = lamps[0].place, high = low
        for lamp in lamps { (low, high) = (simd_min(low, lamp.place), simd_max(high, lamp.place)) }
        let count = ((high - low) / reach).rounded(.up).clamped(lowerBound: .one, upperBound: SIMD3(repeating: 1000)), piece = simd_max((high - low) / count, SIMD3(repeating: 1e-3))
        var places: [SIMD3<Float>: Int] = [:], pieces: [[Lamp]] = []
        for lamp in lamps {
            let place = simd_min(((lamp.place - low) / piece).rounded(.down), count - 1)
            if let known = places[place] { pieces[known].append(lamp) } else {
                places[place] = pieces.count
                pieces.append([lamp])
            }
        }
        return pieces
    }
}

nonisolated extension Mesh {
    /// Everything that shines on this mesh, and the faces that do. Most meshes have nothing of that kind, so finding that out has to be quick.
    func lamps(_ lights: [UUID: SheetLight]) -> (lamps: [Lamp], faces: Set<Int>) {
        var shining: [(face: Int, light: SheetLight.Part)] = [], known: [TileArea: SheetLight.Part?] = [:], sheet: UUID?, light: SheetLight?
        for (index, face) in faces.enumerated() {
            // Neighbors usually share a sheet.
            if face.sheet != sheet { (sheet, light) = (face.sheet, lights[face.sheet]) }
            guard let light, light.isClose(to: face) else { continue }
            let tile = TileArea(face), part = known[tile] ?? light.part(tile.area)
            known[tile] = .some(part)
            if let part { shining.append((index, part)) }
        }
        guard !shining.isEmpty else { return ([], []) }
        let table = VertexTable(self)
        // Tiles that share a corner belong to the same thing.
        var things: [[Lamp]] = [], thingOfVertex: [Int: Int] = [:], thingOfFace = [Int: SheetLight.Part](uniqueKeysWithValues: shining.map { ($0.face, $0.light) })
        for (start, _) in shining where thingOfFace[start] != nil {
            var thing: [Lamp] = [], queue = [start]
            while let index = queue.popLast() {
                guard let light = thingOfFace.removeValue(forKey: index) else { continue }
                if let lamp = lamp(on: index, light, table) { thing.append(lamp) }
                for corner in faces[index].indices where thingOfVertex.updateValue(things.count, forKey: corner) == nil {
                    queue += table.faces(of: corner).lazy.map(Int.init).filter { thingOfFace[$0] != nil }
                }
            }
            if !thing.isEmpty { things.append(thing) }
        }
        return (Lamp.gathered(things), Set(shining.map(\.face)))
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
        let middle = light.middle.rounded(.down), inside = light.middle - middle
        let place = corners(of: PixelPoint(x: Int(middle.x), y: Int(middle.y)), on: index).map { $0[0] + ($0[1] - $0[0]) * inside.x + ($0[3] - $0[0]) * inside.y } ?? center(of: index)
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
