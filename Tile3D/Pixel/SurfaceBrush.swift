import Foundation
import simd

/// A sheet pixel, seen on one face of a mesh.
nonisolated struct FacePixel: Hashable, Sendable {
    var face: Int
    var pixel: PixelPoint
}

nonisolated extension FaceTree {
    /// The pixels below a brush that lies on the surface and folds around its edges.
    ///
    /// The brush keeps its shape in the pixels of the face it is centered on. Neighbors are unfolded into the same plane.
    func pixels(under tip: BrushTip, at center: FacePixel) -> [FacePixel] {
        guard tip.size > 1 else { return [center] }
        let origin = SIMD2(Float(center.pixel.x - tip.reach), Float(center.pixel.y - tip.reach))
        let start = mesh.faces[center.face]
        var result: [FacePixel] = []
        var seen: Set<Int> = [center.face]
        var queue = [FacePatch(mesh: mesh, face: center.face, places: (0..<start.count).map { start.uv(at: $0) })]
        while let patch = queue.popLast() {
            result += patch.pixels(under: tip, origin: origin)
            for corner in 0..<patch.places.count where patch.reaches(origin: origin, size: Float(tip.size), edge: corner) {
                guard let next = neighbor(of: patch.face, acrossEdgeAt: corner), seen.insert(next).inserted,
                      let unfolded = patch.unfolding(next, across: corner) else { continue }
                queue.append(unfolded)
            }
        }
        return result
    }
}

/// A face laid out flat next to the face that a brush is on.
private nonisolated struct FacePatch {
    let mesh: Mesh
    let face: Int
    /// Where the corners end up, in pixels of the first face.
    let places: [SIMD2<Float>]

    func pixels(under tip: BrushTip, origin: SIMD2<Float>) -> [FacePixel] {
        let shape = mesh.faces[face], area = shape.pixelArea, size = Float(tip.size)
        let isBox = shape.count == 4 && (0..<4).allSatisfy { corner in
            let uv = shape.uv(at: corner), bounds = shape.uvBounds
            return (uv.x == bounds.min.x || uv.x == bounds.max.x) && (uv.y == bounds.min.y || uv.y == bounds.max.y)
        }
        // Both triangles of a quad share the diagonal from the first to the third corner. Each pixel belongs to one of them.
        let start = shape.uv(at: 0), diagonal = shape.uv(at: 2) - start
        func side(_ point: SIMD2<Float>) -> Float { diagonal.x * (point.y - start.y) - diagonal.y * (point.x - start.x) }
        let firstSide = side(shape.uv(at: 1))
        var result: [FacePixel] = []
        for (index, triangle) in shape.triangles.enumerated() {
            let a = shape.uv(at: triangle.0), b = shape.uv(at: triangle.1) - a, c = shape.uv(at: triangle.2) - a
            let texture = simd_float2x2(b, c), place = simd_float2x2(places[triangle.1] - places[triangle.0], places[triangle.2] - places[triangle.0])
            guard abs(texture.determinant) > 1e-4, abs(place.determinant) > 1e-6 else { continue }
            let toBarycentric = texture.inverse, back = texture * place.inverse
            // The part of the sheet that the brush can reach on this triangle.
            let corners = [SIMD2(0, 0), SIMD2(size, 0), SIMD2(0, size), SIMD2(size, size)].map { a + back * (origin + $0 - places[triangle.0]) }
            let low = corners.reduce(corners[0], simd_min).rounded(.down), high = corners.reduce(corners[0], simd_max).rounded(.up)
            let reach = PixelRect(x: Int(max(low.x, -1e6)), y: Int(max(low.y, -1e6)), width: Int(min(high.x - low.x, 1e6)), height: Int(min(high.y - low.y, 1e6))).intersection(area)
            for y in reach.y..<max(reach.maxY, reach.y) {
                for x in reach.x..<max(reach.maxX, reach.x) {
                    let middle = SIMD2(Float(x) + 0.5, Float(y) + 0.5)
                    if shape.count == 4, (side(middle) * firstSide >= 0) != (index == 0) { continue }
                    let weights = toBarycentric * (middle - a)
                    let spot = places[triangle.0] + place * weights - origin
                    guard tip.covers(Int(spot.x.rounded(.down)), Int(spot.y.rounded(.down))) else { continue }
                    let pixel = PixelPoint(x: x, y: y)
                    if isBox || shape.shows(pixel) { result.append(FacePixel(face: face, pixel: pixel)) }
                }
            }
        }
        return result
    }

    /// Whether the brush touches one of the edges.
    func reaches(origin: SIMD2<Float>, size: Float, edge corner: Int) -> Bool {
        let a = places[corner], b = places[(corner + 1) % places.count], low = origin + 0.01, high = origin + size - 0.01
        // Cuts the edge down to what is inside of the brush.
        var from: Float = 0, to: Float = 1
        for axis in 0..<2 {
            let way = b[axis] - a[axis]
            if abs(way) < 1e-6 {
                if a[axis] < low[axis] || a[axis] > high[axis] { return false }
                continue
            }
            let first = (low[axis] - a[axis]) / way, second = (high[axis] - a[axis]) / way
            from = max(from, min(first, second))
            to = min(to, max(first, second))
        }
        return from <= to
    }

    /// Turns a neighbor around the common edge until it lies in the same plane.
    func unfolding(_ other: Int, across corner: Int) -> FacePatch? {
        let owner = mesh.faces[face], next = (corner + 1) % owner.count
        let start = mesh.position(owner[corner]), side = mesh.position(owner[next]) - start, length = simd_length(side)
        guard length > 1e-6 else { return nil }
        let along = side / length
        func away(from point: SIMD3<Float>) -> SIMD3<Float> {
            let offset = point - start
            return (offset - along * dot(offset, along)).normalizedOrZero
        }
        let outward = -away(from: mesh.center(of: face)), inward = away(from: mesh.center(of: other))
        guard outward != .zero, inward != .zero, let step = place(ofDirection: outward) else { return nil }
        let edge = (places[next] - places[corner]) / length
        return FacePatch(mesh: mesh, face: other, places: mesh.positions(of: other).map { point in
            let offset = point - start
            return places[corner] + edge * dot(offset, along) + step * dot(offset, inward)
        })
    }

    /// How far a step of one unit across this face goes in the brush plane.
    private func place(ofDirection direction: SIMD3<Float>) -> SIMD2<Float>? {
        let points = mesh.positions(of: face)
        let a = points[1] - points[0], b = points[2] - points[0]
        let aa = dot(a, a), ab = dot(a, b), bb = dot(b, b), size = aa * bb - ab * ab
        guard size > 1e-12 else { return nil }
        let da = dot(direction, a), db = dot(direction, b)
        return (places[1] - places[0]) * ((da * bb - db * ab) / size) + (places[2] - places[0]) * ((db * aa - da * ab) / size)
    }
}

/// A place on the model that a finger points at.
nonisolated struct SurfaceSpot: Equatable, Sendable {
    var layer: UUID
    var sheet: UUID
    var at: FacePixel
    /// In the space of the object.
    var position: SIMD3<Float>

    var face: FaceID { FaceID(layer: layer, face: at.face) }
}

/// Everything visible in all objects, ready to be painted on.
nonisolated struct Surface: Sendable {
    private struct Part {
        var layer: UUID
        var object: UUID
        /// Leads from the canvas into the space of the object. The active one is there already.
        var inward: simd_float4x4?
    }

    private(set) var trees: [UUID: FaceTree] = [:]
    private var revisions: [UUID: Revision] = [:]
    /// In the order in which they are drawn.
    private var parts: [Part] = []

    /// Only builds again what has changed.
    mutating func update(_ project: Project) {
        let shown = project.shownLayers
        parts = shown.map { Part(layer: $0.layer.id, object: $0.object, inward: $0.object == project.activeObjectID ? nil : $0.placement.inverse) }
        for (_, layer, _) in shown where revisions[layer.id] != layer.mesh.revision {
            trees[layer.id] = FaceTree(layer.mesh)
            revisions[layer.id] = layer.mesh.revision
        }
        if trees.count > shown.count {
            let known = Set(parts.map(\.layer))
            trees = trees.filter { known.contains($0.key) }
            revisions = revisions.filter { known.contains($0.key) }
        }
    }

    func spot(_ ray: Ray) -> SurfaceSpot? { nearest(in: parts) { $0.inward.map { ray.moved(by: $0) } ?? ray } }

    /// The same place on the other half of the object, if there is one.
    func reflection(_ ray: Ray) -> SurfaceSpot? {
        guard let original = spot(ray), let owner = parts.first(where: { $0.layer == original.layer }) else { return nil }
        let mirrored = (owner.inward.map { ray.moved(by: $0) } ?? ray).mirrored
        guard let other = nearest(in: parts.filter { $0.object == owner.object }, { _ in mirrored }),
              simd_distance(other.position, original.position * SIMD3(-1, 1, 1)) < 0.1 else { return nil }
        return other
    }

    private func nearest(in parts: [Part], _ ray: (Part) -> Ray) -> SurfaceSpot? {
        var best: (layer: UUID, tree: FaceTree, face: Int, distance: Float, ray: Ray)?
        for part in parts {
            let ray = ray(part)
            guard let tree = trees[part.layer], let hit = tree.hit(ray), hit.distance < (best?.distance ?? .infinity) + FaceTree.tieDistance else { continue }
            best = (part.layer, tree, hit.face, hit.distance, ray)
        }
        guard let best else { return nil }
        let position = best.ray.point(at: best.distance), face = best.tree.mesh.faces[best.face]
        guard let uv = best.tree.mesh.textureCoordinate(on: best.face, at: position) else { return nil }
        let area = face.pixelArea
        let pixel = PixelPoint(x: min(max(Int(uv.x.rounded(.down)), area.x), area.maxX - 1), y: min(max(Int(uv.y.rounded(.down)), area.y), area.maxY - 1))
        return SurfaceSpot(layer: best.layer, sheet: face.sheet, at: FacePixel(face: best.face, pixel: pixel), position: position)
    }

    /// The spots below a straight line on screen, without gaps. Nil stands for places next to the model.
    ///
    /// On one face, a straight line stays straight on the sheet. Only where faces change it has to look closer.
    func path(from a: (point: CGPoint, spot: SurfaceSpot?), to b: CGPoint, spot: (CGPoint) -> SurfaceSpot?) -> [SurfaceSpot?] {
        var result: [SurfaceSpot?] = []
        func follow(_ a: (point: CGPoint, spot: SurfaceSpot?), _ b: (point: CGPoint, spot: SurfaceSpot?)) {
            if let from = a.spot, let to = b.spot, from.face == to.face {
                for pixel in PixelImage.line(from: from.at.pixel, to: to.at.pixel).dropFirst() {
                    var spot = to
                    spot.at.pixel = pixel
                    result.append(spot)
                }
            } else if hypot(a.point.x - b.point.x, a.point.y - b.point.y) < 0.75 {
                result.append(b.spot)
            } else if a.spot != nil || b.spot != nil || hypot(a.point.x - b.point.x, a.point.y - b.point.y) > 6 {
                let point = CGPoint(x: (a.point.x + b.point.x) / 2, y: (a.point.y + b.point.y) / 2)
                let middle = (point: point, spot: spot(point))
                follow(a, middle)
                follow(middle, b)
            } else {
                result.append(nil)
            }
        }
        follow(a, (b, spot(b)))
        return result
    }
}

nonisolated extension Ray {
    /// The same ray on the other side of the model.
    var mirrored: Ray { Ray(origin: origin * SIMD3(-1, 1, 1), direction: direction * SIMD3(-1, 1, 1)) }

    func moved(by matrix: simd_float4x4) -> Ray { Ray(origin: matrix.transform(point: origin), direction: matrix.transform(direction: direction)) }
}

nonisolated extension Mesh {
    /// Sheet pixels shown at a point on a face.
    func textureCoordinate(on index: Int, at point: SIMD3<Float>) -> SIMD2<Float>? {
        let face = faces[index]
        var nearest: (outside: Float, uv: SIMD2<Float>)?
        for triangle in face.triangles {
            let a = position(face[triangle.0]), b = position(face[triangle.1]), c = position(face[triangle.2])
            let normal = cross(b - a, c - a), size = dot(normal, normal)
            guard size > 1e-12 else { continue }
            let v = dot(cross(point - a, c - a), normal) / size, w = dot(cross(b - a, point - a), normal) / size
            let u = 1 - v - w
            let outside = max(-u, -v, -w, 0)
            let uv = face.uv(at: triangle.0) * u + face.uv(at: triangle.1) * v + face.uv(at: triangle.2) * w
            if outside < nearest?.outside ?? .infinity { nearest = (outside, uv) }
        }
        return nearest?.uv
    }

    /// The four corners of a sheet pixel in space.
    func corners(of pixel: PixelPoint, on index: Int) -> [SIMD3<Float>]? {
        let face = faces[index], point = SIMD2(Float(pixel.x), Float(pixel.y)), middle = point + 0.5
        for (number, triangle) in face.triangles.enumerated() {
            let origin = face.uv(at: triangle.0), texture = simd_float2x2(face.uv(at: triangle.1) - origin, face.uv(at: triangle.2) - origin)
            guard abs(texture.determinant) > 1e-4 else { continue }
            let inverse = texture.inverse, weights = inverse * (middle - origin)
            if face.count == 4, number == 0, weights.x < 0 { continue }
            let a = position(face[triangle.0]), b = position(face[triangle.1]) - a, c = position(face[triangle.2]) - a
            return [SIMD2<Float>(0, 0), SIMD2(1, 0), SIMD2(1, 1), SIMD2(0, 1)].map { corner in
                let weights = inverse * (point + corner - origin)
                return a + b * weights.x + c * weights.y
            }
        }
        return nil
    }
}
