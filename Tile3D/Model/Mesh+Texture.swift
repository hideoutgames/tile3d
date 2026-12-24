import Foundation
import simd

/// A part of a sheet in pixels.
nonisolated struct TextureArea: Sendable, Equatable {
    var min: SIMD2<Float>
    var max: SIMD2<Float>

    var size: SIMD2<Float> { max - min }
    var center: SIMD2<Float> { (min + max) / 2 }

    /// The same place seen from another area of any size.
    func map(_ point: SIMD2<Float>, to other: TextureArea) -> SIMD2<Float> {
        other.min + (point - min) / simd_max(size, SIMD2(repeating: 1e-4)) * other.size
    }
}

nonisolated extension Mesh {
    /// The part of the sheet that faces show together.
    func textureArea(of selected: some Sequence<Int>) -> TextureArea? {
        var result: TextureArea?
        for index in selected where faces.indices.contains(index) {
            let area = faces[index].uvBounds
            result = TextureArea(min: simd_min(result?.min ?? area.min, area.min), max: simd_max(result?.max ?? area.max, area.max))
        }
        return result
    }

    private mutating func updateTextures(of selected: some Sequence<Int>, _ change: (Int, inout Face) -> Void) {
        edit { _, faces in
            for index in selected where faces.indices.contains(index) { change(index, &faces[index]) }
        }
    }

    /// Moves and stretches what faces show from one part of the sheet to another.
    mutating func moveTexture(of selected: some Sequence<Int>, from old: TextureArea, to new: TextureArea) {
        updateTextures(of: selected) { _, face in
            for corner in 0..<face.count { face.setUV(old.map(face.uv(at: corner), to: new), at: corner) }
        }
    }

    /// Moves every corner that shows one place of the sheet to another one. Where a tile has two of them there, only one leaves, so that both can be
    /// pulled apart again.
    mutating func moveTextureCorners(of selected: some Sequence<Int>, at old: SIMD2<Float>, to new: SIMD2<Float>) {
        updateTextures(of: selected) { _, face in
            let choices = (0..<face.count).filter { simd_distance(face.uv(at: $0), old) < 0.02 }.map { corner in
                var moved = face
                moved.setUV(new, at: corner)
                return moved
            }
            if let widest = choices.max(by: { $0.shownArea < $1.shownArea }) { face = widest }
        }
    }

    /// Mirrors the texture the way it looks on the face: left and right, or top and bottom.
    mutating func mirrorTexture(of selected: some Sequence<Int>, vertically: Bool) {
        let mesh = self
        updateTextures(of: selected) { index, face in
            let old = face
            let axes = Self.surfaceAxes(normal: mesh.normal(of: index))
            let side = mesh.position(face[1]) - mesh.position(face[0])
            let runsAcross = abs(dot(side, axes.right)) >= abs(dot(side, axes.up))
            if face.count == 4 {
                let partner = runsAcross != vertically ? [1, 0, 3, 2] : [3, 2, 1, 0]
                for corner in 0..<4 { face.setUV(old.uv(at: partner[corner]), at: corner) }
            } else {
                let map = mesh.textureTurn(of: index)
                let across = vertically ? map.columns.1 : map.columns.0
                let center = (old.uvBounds.min + old.uvBounds.max) / 2
                for corner in 0..<3 {
                    let offset = old.uv(at: corner) - center
                    face.setUV(center + offset - 2 * across * dot(offset, across), at: corner)
                }
            }
        }
    }

    /// Stretches the texture so that each face shows whole tiles.
    mutating func fitTexture(of selected: some Sequence<Int>, tileSize: Int) {
        let tile = Float(tileSize)
        updateTextures(of: selected) { _, face in
            let bounds = face.uvBounds, old = TextureArea(min: bounds.min, max: bounds.max)
            let count = simd_max((old.size / tile).rounded(.toNearestOrAwayFromZero), .one)
            let low = ((old.center - count * tile / 2) / tile).rounded(.toNearestOrAwayFromZero)
            let new = TextureArea(min: simd_max(low, .zero) * tile, max: (simd_max(low, .zero) + count) * tile)
            for corner in 0..<face.count { face.setUV(old.map(face.uv(at: corner), to: new), at: corner) }
        }
    }

    /// Lays the texture flat on each face with the right number of pixels per unit. How it is turned stays the same.
    mutating func matchPixels(of selected: some Sequence<Int>, pixelsPerUnit: Float, sheetSize: (UUID) -> SIMD2<Float>?) {
        let mesh = self
        updateTextures(of: selected) { index, face in
            let axes = Self.surfaceAxes(normal: mesh.normal(of: index))
            let turn = mesh.textureTurn(of: index)
            let points = mesh.positions(of: index).map { turn * SIMD2(dot($0, axes.right), dot($0, axes.up)) * pixelsPerUnit }
            let low = points.dropFirst().reduce(points[0], simd_min), high = points.dropFirst().reduce(points[0], simd_max)
            var start = face.uvBounds.min.rounded(.toNearestOrAwayFromZero)
            if let size = sheetSize(face.sheet) { start = simd_max(simd_min(start, size - (high - low)), .zero) }
            for corner in 0..<face.count { face.setUV(start + points[corner] - low, at: corner) }
        }
    }

    /// Which way the texture lies on a face, as quarter turns and mirroring from surface to sheet.
    private func textureTurn(of index: Int) -> simd_float2x2 {
        let face = faces[index]
        let axes = Self.surfaceAxes(normal: normal(of: index))
        func flat(_ corner: Int) -> SIMD2<Float> {
            let point = position(face[corner])
            return SIMD2(dot(point, axes.right), dot(point, axes.up))
        }
        let upright = simd_float2x2(columns: (SIMD2(1, 0), SIMD2(0, -1)))
        let last = face.count - 1
        let sides = simd_float2x2(columns: (flat(1) - flat(0), flat(last) - flat(0)))
        guard abs(sides.determinant) > 1e-9 else { return upright }
        let map = simd_float2x2(columns: (face.uv(at: 1) - face.uv(at: 0), face.uv(at: last) - face.uv(at: 0))) * sides.inverse
        guard abs(map.determinant) > 1e-9 else { return upright }
        let mirrors: Float = map.determinant < 0 ? -1 : 1
        let (a, b) = (map.columns.0, map.columns.1)
        if abs(a.x) + abs(b.y) >= abs(a.y) + abs(b.x) {
            let x: Float = abs(a.x) >= abs(b.y) ? (a.x < 0 ? -1 : 1) : (b.y < 0 ? -mirrors : mirrors)
            return simd_float2x2(columns: (SIMD2(x, 0), SIMD2(0, x * mirrors)))
        }
        let y: Float = abs(a.y) >= abs(b.x) ? (a.y < 0 ? -1 : 1) : (b.x < 0 ? mirrors : -mirrors)
        return simd_float2x2(columns: (SIMD2(0, y), SIMD2(-y * mirrors, 0)))
    }

    // MARK: Uneven quads

    /// Every quad is drawn and exported as two triangles that meet between its first and third corner. This turns the
    /// corners of quads so that the cut lies where it bends the texture and the shading least.
    mutating func chooseDiagonals(of selected: some Sequence<Int>) {
        let turned = selected.filter { faces.indices.contains($0) && prefersOtherDiagonal(faces[$0]) }
        guard !turned.isEmpty else { return }
        edit { _, faces in
            for index in turned {
                let old = faces[index]
                for corner in 0..<4 { faces[index].set(old.corner((corner + 1) % 4), at: corner) }
            }
        }
    }

    /// Faces that use some of these points.
    func faces(using points: Set<Int>) -> [Int] {
        var isUsed = [Bool](repeating: false, count: vertices.count)
        for point in points where point < isUsed.count { isUsed[point] = true }
        return faces.indices.filter { index in
            let corners = faces[index].corners
            return isUsed[Int(corners.x)] || isUsed[Int(corners.y)] || isUsed[Int(corners.z)] || corners.w >= 0 && isUsed[Int(corners.w)]
        }
    }

    private func prefersOtherDiagonal(_ face: Face) -> Bool {
        guard face.count == 4 else { return false }
        let points = face.indices.map { position($0) }
        let bend = simd_distance(points[0] + points[2], points[1] + points[3])
        let stretch = simd_distance(face.uv(at: 0) + face.uv(at: 2), face.uv(at: 1) + face.uv(at: 3))
        // Parallelograms only differ in their shading. Joining the corners that are most alike keeps shadows soft.
        guard bend > 1e-4 || stretch > 1e-3 else {
            func difference(_ a: Int, _ b: Int) -> Int {
                let a = face.tint(at: a), b = face.tint(at: b)
                return abs(Int(a.r) - Int(b.r)) + abs(Int(a.g) - Int(b.g)) + abs(Int(a.b) - Int(b.b))
            }
            return face.isTinted && difference(0, 2) > difference(1, 3) + 3
        }
        let normal = cross(points[2] - points[0], points[3] - points[1]).normalizedOrZero
        func strain(_ triangles: [[Int]]) -> Float {
            triangles.reduce(0) { $0 + Self.strain($1.map { points[$0] }, $1.map { face.uv(at: $0) }, facing: normal) }
        }
        return strain([[1, 2, 3], [1, 3, 0]]) < strain([[0, 1, 2], [0, 2, 3]]) * 0.99
    }

    /// How far the pixels on a triangle are from square, weighted by how many there are.
    static func strain(_ points: [SIMD3<Float>], _ uvs: [SIMD2<Float>], facing normal: SIMD3<Float>? = nil) -> Float {
        let (a, b, c) = (points[0], points[1], points[2]), across = cross(b - a, c - a), area = simd_length(across)
        // Triangles that turn away from the rest of the face fold over it.
        guard area > 1e-7, normal.map({ dot(across, $0) > 0 }) ?? true else { return 1e6 }
        let uv = simd_float2x2(columns: (uvs[1] - uvs[0], uvs[2] - uvs[0])), pixels = abs(uv.determinant)
        guard pixels > 1e-6 else { return simd_distance_squared(a, c) }
        let right = (b - a) / simd_length(b - a), up = cross(across / area, right)
        let shape = simd_float2x2(columns: (SIMD2(simd_length(b - a), 0), SIMD2(dot(c - a, right), dot(c - a, up))))
        let map = shape * uv.inverse
        let squares = simd_length_squared(map.columns.0) + simd_length_squared(map.columns.1)
        return pixels * squares / (2 * abs(map.determinant))
    }
}
