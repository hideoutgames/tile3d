import Foundation
import simd

/// What the tiles of a layer are made from, as long as it is a shape. Everything that the Shape tool knows about it stays there, so it can get another
/// size or more sides at any time. A layer without it has ordinary tiles.
nonisolated struct LayerShape: Codable, Equatable, Sendable {
    /// In a space of its own, where it always stands along the axes.
    private(set) var solid: Solid
    /// Where it grows when it is pulled up.
    var side: BlockSide
    var brush: TileBrush { didSet { fitPicture() } }
    var sheet: UUID
    /// How large the tiles of the sheet were when it was made, which is what the brush counts in.
    var tileSize: Int
    /// The side of a tile in its own space.
    let tileLength: Float
    /// Where it is mirrored, in its own space as well.
    private(set) var mirror: Mirror?
    /// From its own space into the scene. It moves and turns the shape, and only makes it larger where that is not done with more tiles.
    private(set) var placement = SceneObject.Movement(.identity)

    init(_ solid: Solid, side: BlockSide = .top, brush: TileBrush, sheet: Sheet, tileLength: Float, mirror: Mirror? = nil) {
        (self.solid, self.side, self.brush, self.sheet, tileSize, self.tileLength, self.mirror) = (solid, side, brush, sheet.id, sheet.tileSize, tileLength, mirror)
    }

    // MARK: Tiles

    /// All of its tiles, where they are in the scene. The pixels of the sheet only matter for a shape that is cut out of them.
    func mesh(on sheet: Sheet?) -> Mesh {
        var builder = MeshBuilder()
        add(to: &builder, on: sheet)
        var mesh = builder.mesh
        if placement.matrix != .identity { mesh.transform(by: placement.matrix) }
        return mesh
    }

    /// Adds its tiles to others, on every side of the mirror. They grow together with what they touch, unless they stay apart.
    func add(to builder: inout MeshBuilder, on sheet: Sheet?, staysApart: Bool = false) {
        let others = mirror?.others(of: solid.origin, size: solid.size * tileLength) ?? []
        guard solid.kind != .sprite else {
            // It never melts into something else, so it can be taken as a whole later.
            if let sheet { builder.place(solid.mesh(brush: brush, sheet: sheet, tileLength: tileLength).joined(with: others.map(\.reflection))) }
            return
        }
        for (reflection, origin) in others { add(at: origin, reflection, to: &builder, staysApart) }
        add(at: solid.origin, nil, to: &builder, staysApart)
    }

    private func add(at origin: SIMD3<Float>, _ reflection: Reflection?, to builder: inout MeshBuilder, _ staysApart: Bool) {
        func isWhole(_ value: SIMD3<Float>) -> Bool { simd_distance(value, value.rounded(.toNearestOrAwayFromZero)) < 1e-3 }
        guard !staysApart, solid.kind == .box, isWhole(solid.size), isWhole(origin / tileLength) else {
            var mesh = solid.mesh(brush: brush, sheet: sheet, tileSize: tileSize, tileLength: tileLength)
            // Games know shapes and not tiles.
            if staysApart { mesh = mesh.withoutSeams() }
            if let reflection { mesh = mesh.reflected(reflection) }
            return staysApart ? builder.place(mesh) : builder.join(mesh)
        }
        // Boxes of whole tiles melt into other blocks.
        let count = SIMD3<Int>(solid.size.rounded(.toNearestOrAwayFromZero)), corner = solid.origin / tileLength
        func pattern(_ side: BlockSide, _ cell: SIMD2<Int>) -> [SIMD2<Float>] {
            let noise = brush.noise(at: SIMD3(Float(cell.x), Float(cell.y), 0) + side.direction * 100 + corner)
            return brush.corners(cell: brush.cell(cell, on: side), tileSize: tileSize, noise: noise)
        }
        builder.addBlocks(at: origin, count: count, size: tileLength, uv: { side, cell in
            reflection?.pattern(side, cell, in: count, from: pattern) ?? pattern(side, cell)
        }, sheet: sheet)
    }

    // MARK: Changing

    /// The upper end of the shape, where a flat mirror sits when it was the first thing to be built.
    private var top: Float { solid.origin.y + solid.size.y * tileLength }
    var carriesMirror: Bool { mirror.map { $0.axes.contains(1) && abs($0.place.y - top) < Mirror.reach } ?? false }

    /// Gives it another size, or whatever else belongs to the shape itself. A mirror that it carries on its top stays there.
    mutating func change(_ body: (inout Solid) -> Void) {
        let carriesMirror = carriesMirror
        body(&solid)
        if carriesMirror { mirror = mirror.map { Mirror(axes: $0.axes, place: SIMD3($0.place.x, top, $0.place.z)) } }
    }

    /// Pixels that are cut out are as many as they are, whatever they show and however that is turned.
    private mutating func fitPicture() {
        guard solid.kind == .sprite else { return }
        let across = Float(brush.columns), up = Float(brush.rows), depth = Float(solid.detail) / Float(tileSize)
        solid.size = solid.turns % 2 == 0 ? SIMD3(across, up, depth) : SIMD3(depth, up, across)
    }

    /// Shows whatever a brush would draw.
    mutating func paint(with brush: TileBrush, of sheet: Sheet) {
        (self.sheet, tileSize) = (sheet.id, sheet.tileSize)
        var brush = brush
        // It only means something when chance does.
        if !brush.isRandom { brush.seed = 0 }
        self.brush = brush
    }

    /// Shows other tiles, also those of another sheet. Counting starts over where that one ends.
    mutating func show(_ area: PixelRect, of sheet: Sheet) {
        let size = sheet.tileSize, low = SIMD2(Float(area.x), Float(area.y)) * Float(size)
        let shift = sheet.shift(for: (low, low + SIMD2(Float(area.width), Float(area.height)) * Float(size))) / Float(size)
        (self.sheet, tileSize) = (sheet.id, size)
        brush.area = PixelRect(x: area.x + Int(shift.x.rounded()), y: area.y + Int(shift.y.rounded()), width: area.width, height: area.height)
    }

    /// Lets a flat mirror sit on top of it from now on.
    mutating func carry(_ mirror: Mirror) { self.mirror = Mirror(axes: mirror.axes, place: SIMD3(mirror.place.x, top, mirror.place.z)) }

    // MARK: Moving

    /// What happens when it is made larger or smaller.
    enum Scaling {
        /// It gets more tiles or fewer.
        case grows
        /// Its tiles themselves change their size, such as in a project with smaller pixels, or in a forest of trees that are all a little different.
        case stretches
        /// It gets this many times as many tiles in its own directions, and stretching does the rest.
        case grown(SIMD3<Float>)

        /// The way from one shape to another one that has become of it.
        init(from old: LayerShape?, to new: LayerShape?) {
            guard let old = old?.solid.size, let new = new?.solid.size else { self = .grows; return }
            self = .grown((new / old).replacing(with: 1, where: old .< LayerShape.leastTiles))
        }
    }

    /// A side can have this many tiles. What is beyond that gets larger ones.
    private static let mostTiles: Float = 128
    private static let leastTiles: Float = 0.02

    /// Moves, turns or scales the shape. Returns whether its tiles have to be made anew, because there are more or fewer of them.
    mutating func transform(by matrix: simd_float4x4, _ scaling: Scaling = .grows) -> Bool {
        let old = placement.matrix, next = matrix * old, stretch = SIMD3(simd_length(old.columns.0.xyz), simd_length(old.columns.1.xyz), simd_length(old.columns.2.xyz))
        let (turn, scale) = next.turnAndScale, isFlat = solid.size .< Self.leastTiles
        var growth = switch scaling {
        // A picture that is cut out has as many pixels as it has.
        case .grows: solid.kind == .sprite ? .one : scale / stretch
        case .stretches: SIMD3<Float>.one
        case .grown(let share): share
        }
        growth.replace(with: 1, where: isFlat)
        var size = simd_clamp(solid.size * growth, simd_min(SIMD3(repeating: Self.leastTiles), solid.size), simd_max(SIMD3(repeating: Self.mostTiles), solid.size))
        // Takes away tiny errors, so that whole tiles stay whole.
        let near = (size * 1024).rounded(.toNearestOrAwayFromZero) / 1024
        size.replace(with: near, where: simd_abs(near - size) .< 1e-4)
        guard simd_distance(size, solid.size) > 1e-4 else {
            placement = SceneObject.Movement(next.settled)
            return false
        }
        growth = (size / solid.size).replacing(with: 1, where: isFlat)
        // Its middle goes where the matrix takes it. A shape cannot lean to one side, so everything else follows from there.
        let middle = next.transform(point: solid.origin + solid.size * tileLength / 2), rest = (scale / growth).replacing(with: stretch, where: isFlat)
        solid.size = size
        mirror = mirror.map { Mirror(axes: $0.axes, place: solid.origin + ($0.place - solid.origin) * growth) }
        let ways = simd_float3x3(turn.columns.0 * rest.x, turn.columns.1 * rest.y, turn.columns.2 * rest.z)
        let place = middle - ways * (solid.origin + size * tileLength / 2)
        placement = SceneObject.Movement(simd_float4x4(SIMD4(ways.columns.0, 0), SIMD4(ways.columns.1, 0), SIMD4(ways.columns.2, 0), SIMD4(place, 1)).settled)
        return true
    }
}

private nonisolated extension simd_float4x4 {
    /// Without the tiny errors that add up when something is turned again and again, so that right angles stay right angles.
    var settled: simd_float4x4 {
        func settled(_ way: SIMD4<Float>) -> SIMD4<Float> {
            let near = way.rounded(.toNearestOrAwayFromZero)
            return way.replacing(with: near, where: simd_abs(near - way) .< 1e-6)
        }
        return simd_float4x4(settled(columns.0), settled(columns.1), settled(columns.2), SIMD4(columns.3.xyz.settled, 1))
    }

    /// How it turns things, and how much larger they get along their own axes. Something that is turned and then scaled along other axes would lean
    /// to one side. Nothing of that is in here.
    var turnAndScale: (turn: simd_float3x3, scale: SIMD3<Float>) {
        let whole = simd_float3x3(columns.0.xyz, columns.1.xyz, columns.2.xyz)
        var turn = directions
        let ways = turn.columns
        if max(abs(dot(ways.0, ways.1)), abs(dot(ways.1, ways.2)), abs(dot(ways.0, ways.2))) > 1e-4 {
            // The closest matrix that only turns. Each round gets about twice as many digits right.
            turn = whole
            for _ in 0..<40 {
                let next = (turn + turn.inverse.transpose) * 0.5, step = next - turn
                turn = next
                if max(simd_length(step.columns.0), simd_length(step.columns.1), simd_length(step.columns.2)) < 1e-6 { break }
            }
        }
        let own = turn.transpose * whole
        return (turn, SIMD3(own.columns.0.x, own.columns.1.y, own.columns.2.z))
    }
}

nonisolated extension Mesh {
    /// Whether both have the same tiles in the same places. What moves with which bone does not count.
    func hasSameTiles(as other: Mesh) -> Bool {
        guard revision != other.revision else { return true }
        return vertices.count == other.vertices.count && faces.count == other.faces.count && zip(vertices, other.vertices).allSatisfy { $0.position == $1.position }
            && zip(faces, other.faces).allSatisfy { face, other in
                var face = face
                face.bone = other.bone
                return face == other
            }
    }
}

nonisolated extension Project {
    /// Makes ordinary tiles out of shapes. They look the same as before.
    mutating func convertShapes(_ ids: Set<UUID>) {
        for object in objects.indices { for layer in objects[object].layers.indices where ids.contains(objects[object].layers[layer].id) { objects[object].layers[layer].shape = nil } }
    }

    /// Tiles that were changed in any other way than through their shape do not come from it any more. Returns whether there are such.
    mutating func dropLostShapes(since past: Project) -> Bool {
        var hasLost = false
        for object in objects.indices where objects[object].layers.contains(where: { $0.shape != nil }) {
            let id = objects[object].id
            // Most of the time, nothing has moved in the list.
            guard let old = past.objects.indices.contains(object) && past.objects[object].id == id ? past.objects[object] : past.objects.first(where: { $0.id == id }) else { continue }
            for layer in objects[object].layers.indices {
                let now = objects[object].layers[layer]
                guard let shape = now.shape, let before = old.layers.first(where: { $0.id == now.id }), before.shape == shape, !now.mesh.hasSameTiles(as: before.mesh) else { continue }
                objects[object].layers[layer].shape = nil
                hasLost = true
            }
        }
        return hasLost
    }
}
