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
    /// How it gets darker and brighter by itself.
    var motion: LightMotion?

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
    static func gathered(_ things: [[Lamp]]) -> [Lamp] {
        // Models follow a grid. A distance that is no part of it never leaves two equal choices, which would let the light flicker.
        var result = things.flatMap(alike).flatMap { divided($0, reach: 1.53) }.compactMap(joined), reach: Float = 0.53
        repeat {
            result = result.count > 100 ? sorted(result, reach: reach) : merged(result, reach: reach)
            reach *= 1.87
        } while result.count > most && reach < 1e6
        return result
    }

    /// What moves in different ways can never be one light, even when it hangs together.
    private static func alike(_ lamps: [Lamp]) -> [[Lamp]] {
        guard let first = lamps.first, !lamps.allSatisfy({ $0.motion == first.motion }) else { return [lamps] }
        return ([nil] + LightMotion.all.map(Optional.some)).map { motion in lamps.filter { $0.motion == motion } }.filter { !$0.isEmpty }
    }

    private static func merged(_ lamps: [Lamp], reach: Float) -> [Lamp] {
        var result: [Lamp] = []
        for lamp in lamps {
            if let near = result.firstIndex(where: { $0.bone == lamp.bone && $0.motion == lamp.motion && distance_squared($0.place, lamp.place) < reach * reach }) {
                result[near] = joined([result[near], lamp]) ?? lamp
            } else {
                result.append(lamp)
            }
        }
        return result
    }

    /// Does the same for very many, without comparing every one with all others.
    private static func sorted(_ lamps: [Lamp], reach: Float) -> [Lamp] {
        struct Cell: Hashable {
            var place: SIMD3<Float>
            var bone: Int32?
            var motion: LightMotion?
        }
        var places: [Cell: Int] = [:], groups: [[Lamp]] = []
        for lamp in lamps {
            let cell = Cell(place: (lamp.place / reach).rounded(.down), bone: lamp.bone, motion: lamp.motion)
            if let known = places[cell] { groups[known].append(lamp) } else {
                places[cell] = groups.count
                groups.append([lamp])
            }
        }
        return groups.compactMap(joined)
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

/// The lamps of a mesh, and what they were made from.
nonisolated struct MeshLamps: Sendable {
    /// Every face that shines, in order, with the light of what it shows.
    private let shining: [(face: Int, light: SheetLight.Part)]
    private let mesh: Mesh
    let lamps: [Lamp]
    var faces: Set<Int> { Set(shining.map(\.face)) }

    /// Most meshes have nothing that shines, so finding that out has to be quick. While somebody works on another part of the mesh, the
    /// lamps from before are still right.
    init(_ mesh: Mesh, lights: [UUID: SheetLight], after old: MeshLamps? = nil) {
        self.mesh = mesh
        shining = mesh.shiningFaces(lights)
        if let old, old.isSame(as: shining, on: mesh) { lamps = old.lamps } else { lamps = shining.isEmpty ? [] : Lamp.gathered(mesh.things(shining)) }
    }

    private func isSame(as other: [(face: Int, light: SheetLight.Part)], on newer: Mesh) -> Bool {
        guard mesh.faces.count == newer.faces.count, shining.count == other.count else { return false }
        return shining.indices.allSatisfy { index in
            let (face, light) = other[index]
            return shining[index].face == face && shining[index].light == light && newer.hasSameFace(face, as: mesh)
        }
    }
}

private nonisolated extension Mesh {
    func shiningFaces(_ lights: [UUID: SheetLight]) -> [(face: Int, light: SheetLight.Part)] {
        var result: [(face: Int, light: SheetLight.Part)] = [], known: [TileArea: SheetLight.Part?] = [:], sheet: UUID?, light: SheetLight?
        faces.withUnsafeBufferPointer { faces in
            for index in faces.indices {
                // Neighbors usually share a sheet.
                if faces[index].sheet != sheet { (sheet, light) = (faces[index].sheet, lights[faces[index].sheet]) }
                guard let light, light.isClose(to: faces[index]) else { continue }
                let tile = TileArea(faces[index]), part = known[tile] ?? light.part(tile.area)
                known[tile] = .some(part)
                if let part { result.append((index, part)) }
            }
        }
        return result
    }

    func hasSameFace(_ index: Int, as other: Mesh) -> Bool {
        let face = faces[index]
        return face == other.faces[index] && (0..<face.count).allSatisfy { vertices[face[$0]] == other.vertices[face[$0]] }
    }

    /// Everything that shines, with tiles that share a corner as one thing.
    func things(_ shining: [(face: Int, light: SheetLight.Part)]) -> [[Lamp]] {
        let table = VertexTable(self)
        var result: [[Lamp]] = [], seen: Set<Int> = [], left = Dictionary(uniqueKeysWithValues: shining.map { ($0.face, $0.light) })
        for (start, _) in shining where left[start] != nil {
            var thing: [Lamp] = [], queue = [start]
            while let index = queue.popLast() {
                guard let light = left.removeValue(forKey: index) else { continue }
                if let lamp = lamp(on: index, light, table) { thing.append(lamp) }
                for corner in 0..<faces[index].count where seen.insert(faces[index][corner]).inserted {
                    for other in table.faces(of: faces[index][corner]) where left[Int(other)] != nil { queue.append(Int(other)) }
                }
            }
            if !thing.isEmpty { result.append(thing) }
        }
        return result
    }

    /// The light of a single face. There can be thousands, so everything happens at once and without lists.
    func lamp(on index: Int, _ light: SheetLight.Part, _ table: VertexTable) -> Lamp? {
        let face = faces[index], isTriangle = face.corners.w < 0, first = vertices[face[0]]
        // The last corner of a triangle is there twice.
        let last = isTriangle ? 2 : 3, a = first.position, b = position(face[1]), c = position(face[2]), d = position(face[last])
        let start = face.uv(at: 0), right = face.uv(at: 1), corner = face.uv(at: 2), left = face.uv(at: last)
        let across = cross(c - a, d - b), area = simd_length(across) / 2, pixels = abs(cross(corner - start, left - right).z) / 2
        guard area > 0, pixels > 0.01 else { return nil }
        // How large a pixel of the sheet is in space, and how much of the rectangle around it the face covers.
        let pixel = area / pixels, size = face.uvBounds.max - face.uvBounds.min, share = min(pixels / max(size.x * size.y, 0.01), 1)

        /// The place of the light on one of the two triangles.
        func place(_ uv: SIMD2<Float>, _ other: SIMD2<Float>, _ p: SIMD3<Float>, _ q: SIMD3<Float>) -> (point: SIMD3<Float>, isInside: Bool) {
            let u = uv - start, v = other - start, way = light.middle - start, size = u.x * v.y - u.y * v.x
            guard abs(size) > 1e-4 else { return (simd_mix(a, c, SIMD3(repeating: 0.5)), false) }
            let along: Float = (way.x * v.y - way.y * v.x) / size, beside: Float = (u.x * way.y - u.y * way.x) / size
            let first = (p - a) * along, second = (q - a) * beside
            return (a + first + second, along >= 0 && beside >= 0)
        }
        let near = place(right, corner, b, c)
        let middle: SIMD3<Float> = isTriangle || near.isInside ? near.point : place(corner, left, c, d).point
        var tint = SIMD3<Float>.zero
        for corner in 0..<face.count { tint += face.isTinted ? face.tint(at: corner).linear : .one }
        tint /= Float(face.count)
        let slot = (0..<4).max { first.weights[$0] < first.weights[$1] }!
        return Lamp(
            place: middle, width: light.count * share * pixel / .pi, power: light.color * tint * share * pixel,
            // A thin tile that nothing continues at its sides, such as a flame, is seen from both sides.
            facing: isThin(index, table) ? .zero : across / (area * 2), bone: first.isWeighted ? first.bones[slot] : nil, motion: light.motion)
    }

    /// Whether most sides of a face are open.
    private func isThin(_ index: Int, _ table: VertexTable) -> Bool {
        let face = faces[index], count = face.count
        var open = 0
        for corner in 0..<count {
            let next = face.corners[(corner + 1) % count]
            if !table.faces(of: face[corner]).contains(where: { $0 != index && any(faces[Int($0)].corners .== next) }) { open += 1 }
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
