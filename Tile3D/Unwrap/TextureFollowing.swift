import Foundation
import simd

/// Whatever happens to a model, its unwrapped faces keep their own pixels.
nonisolated extension Project {
    /// Runs after every change. New faces get a place of their own, with what they show right now, and larger ones get more pixels. All others stay
    /// where they are, so nothing that somebody has painted is ever lost. Returns false when a texture has no room left.
    ///
    /// A copy in another layer goes on showing the same pixels, like tiles do. In the middle of a drag, nothing of this has to happen.
    @discardableResult
    mutating func followTextures(since past: Project) -> Bool {
        let own = Set(sheets.filter(\.isUnwrapped).map(\.id))
        guard !own.isEmpty || objects.contains(where: { $0.layers.contains { $0.texture != nil } }) else { return true }
        let before = Dictionary(past.allLayers.map { ($0.id, $0) }) { first, _ in first }
        var jobs: [UUID: [UnwrapJob]] = [:], left: [UUID: [[SIMD2<Double>]]] = [:], twins: Set<UUID> = [], hasChanged = before.count != allLayers.count
        lazy var sources = TextureSources(sheets)
        let homes = Dictionary(past.objects.map { ($0.id, $0) }) { first, _ in first }
        for object in objects.indices {
            // A linked copy that is new, or that has only been moved or scaled as a whole, tells the others nothing. So it has to stay the way they are.
            let isMoved = objects[object].link.map { link in homes[objects[object].id]?.link?.placement.matrix != link.placement.matrix && objects.contains { $0.id != objects[object].id && $0.link?.group == link.group } } ?? false
            for layer in objects[object].layers.indices {
                // A sheet can also become an ordinary one, or go away.
                if let texture = objects[object].layers[layer].texture, !own.contains(texture) { objects[object].layers[layer].texture = nil }
                let now = objects[object].layers[layer], old = before[now.id]
                if let old, old.mesh.revision == now.mesh.revision, old.texture == now.texture { continue }
                hasChanged = true
                if isMoved { continue }
                guard now.canUnwrap, now.texture != nil || now.mesh.faces.contains(where: { own.contains($0.sheet) }) || old?.mesh.faces.contains(where: { own.contains($0.sheet) }) == true else { continue }
                let news = news(of: now, since: old, on: own) { sources.moves($0) }
                for (sheet, outlines) in news.left { left[sheet, default: []] += outlines }
                guard !news.faces.isEmpty else { continue }
                if objects[object].link != nil, let twin = now.twin, !twins.insert(twin).inserted { continue }
                for (sheet, faces) in news.faces { jobs[sheet, default: []].append(UnwrapJob(object: object, layer: layer, faces: faces, places: Self.places(of: faces, in: now.mesh, since: old?.mesh, on: sheet))) }
            }
        }
        var isDone = true
        for (sheet, jobs) in jobs.sorted(by: { $0.key.uuidString < $1.key.uuidString }) {
            guard let index = sheetIndex(sheet) else { continue }
            // When all of its faces need another place, the texture begins from scratch.
            let isComplete = unwrappedSheets(of: jobs).first { $0.sheet == sheet }?.isComplete ?? false
            if !lay(jobs, onSheet: index, startsOver: isComplete, keepsPixels: true, TextureSources(sheets)) { isDone = false }
        }
        for (sheet, outlines) in left { if let index = sheetIndex(sheet) { clear(outlines, onSheet: index) } }
        if hasChanged { dropLostTextures() }
        return isDone
    }

    /// Where faces that have got another picture were on a texture before. A tile that somebody sets on a painted model goes to the same place.
    private static func places(of faces: [Int], in mesh: Mesh, since old: Mesh?, on texture: UUID) -> [Int: [SIMD2<Double>]] {
        let news = faces.filter { mesh.faces[$0].sheet != texture }
        guard let old, !news.isEmpty else { return [:] }
        func key(_ mesh: Mesh, _ face: Int) -> SIMD3<Int32> { SIMD3<Int32>((mesh.center(of: face) * 256 + 0.37).rounded(.down)) }
        var known: [SIMD3<Int32>: [Int]] = [:], result: [Int: [SIMD2<Double>]] = [:]
        for face in old.faces.indices where old.faces[face].sheet == texture { known[key(old, face), default: []].append(face) }
        for face in news {
            let points = mesh.positions(of: face)
            result[face] = known[key(mesh, face)]?.lazy.compactMap { other in
                let corners = old.positions(of: other), outline = old.faces[other].outline
                let place = points.compactMap { point in corners.firstIndex { simd_distance($0, point) < 1e-3 }.map { outline[$0] } }
                return corners.count == points.count && place.count == points.count ? place : nil
            }.first
        }
        return result
    }

    /// A texture belongs to its faces, and is gone together with the last of them.
    private mutating func dropLostTextures() {
        guard sheets.count > 1 else { return }
        var lost = Set(sheets.filter(\.isUnwrapped).map(\.id)).subtracting(allLayers.compactMap(\.texture))
        for layer in allLayers where !lost.isEmpty { for face in layer.mesh.faces { lost.remove(face.sheet) } }
        if !lost.isEmpty, lost.count < sheets.count { sheets.removeAll { lost.contains($0.id) } }
    }

    /// Which faces of a layer need a place, by the texture that they go to, and what nobody shows any more.
    private func news(of now: ModelLayer, since old: ModelLayer?, on own: Set<UUID>, moves: (Face) -> Bool) -> (faces: [UUID: [Int]], left: [UUID: [[SIMD2<Double>]]]) {
        struct Place: Hashable {
            var sheet: UUID
            var uv: SIMD8<Float>
        }
        var known: [Place: Int] = [:], faces: [UUID: [Int]] = [:], settled: [Int] = [], pending: [Int] = []
        for face in old?.mesh.faces ?? [] where own.contains(face.sheet) { known[Place(sheet: face.sheet, uv: face.uv), default: 0] += 1 }
        let sheets = Dictionary(uniqueKeysWithValues: self.sheets.filter(\.isUnwrapped).map { ($0.id, (size: SIMD2(Double($0.width), Double($0.height)), density: pixelsPerUnit(of: $0))) })
        for (index, face) in now.mesh.faces.enumerated() {
            guard let sheet = sheets[face.sheet] else {
                if let texture = now.texture, !moves(face) { faces[texture, default: []].append(index) }
                continue
            }
            let outline = face.outline
            if !outline.allSatisfy({ all($0 .>= -0.01) && all($0 .<= sheet.size + 0.01) }) || now.mesh.isTooCoarse(index, density: sheet.density) {
                faces[face.sheet, default: []].append(index)
            } else if let count = known[Place(sheet: face.sheet, uv: face.uv)], count > 0 {
                known[Place(sheet: face.sheet, uv: face.uv)] = count - 1
                settled.append(index)
            } else {
                pending.append(index)
            }
        }
        if !pending.isEmpty {
            var grids: [UUID: OutlineGrid] = [:]
            func add(_ index: Int) { grids[now.mesh.faces[index].sheet, default: OutlineGrid(cell: 24)].add(now.mesh.faces[index].outline, number: index) }
            for index in settled { add(index) }
            for index in pending {
                let face = now.mesh.faces[index]
                if grids[face.sheet]?.isTaken(face.outline) == true { faces[face.sheet, default: []].append(index) } else { add(index) }
            }
        }
        var left: [UUID: [[SIMD2<Double>]]] = [:]
        for (place, count) in known where count > 0 {
            var face = Face(corners: SIMD4(0, 1, 2, 3), uv: place.uv, sheet: place.sheet)
            // The last corner of a triangle shows nothing.
            if place.uv[6] == 0, place.uv[7] == 0 { face.corners.w = -1 }
            left[place.sheet, default: []].append(face.outline)
        }
        return (faces, left)
    }
}

private nonisolated extension Mesh {
    /// Whether a face has grown so much that its pixels are a lot larger than all others.
    func isTooCoarse(_ index: Int, density: Float) -> Bool {
        let face = faces[index]
        return face.triangles.contains { triangle in
            let start = position(face[triangle.0]), across = position(face[triangle.1]) - start, along = position(face[triangle.2]) - start
            let place = face.uv(at: triangle.0), a = face.uv(at: triangle.1) - place, b = face.uv(at: triangle.2) - place, size = a.x * b.y - a.y * b.x
            let wanted = max(simd_length(across), simd_length(along)) * density
            guard simd_length(cross(across, along)) * density * density > 1 else { return false }
            guard abs(size) > 1e-3 else { return true }
            // How far one pixel reaches at most, in any direction.
            let right = (across * b.y - along * a.y) / size, down = (along * a.x - across * b.x) / size, c = dot(right, down)
            let (first, second) = (simd_length_squared(right), simd_length_squared(down)), most = (first + second) / 2 + ((first - second) * (first - second) / 4 + c * c).squareRoot()
            let share = 1 / (most.squareRoot() * density)
            return share < FlatFace.least - 0.03 && wanted * (1 - share) > 1.5
        }
    }
}

nonisolated extension Project {
    /// Files do not say whether a whole layer was unwrapped. When all of its faces are on one texture, it was.
    mutating func noteTextures() {
        let own = Set(sheets.filter(\.isUnwrapped).map(\.id))
        guard !own.isEmpty else { return }
        for object in objects.indices {
            for layer in objects[object].layers.indices {
                guard let first = objects[object].layers[layer].mesh.faces.first?.sheet, own.contains(first), objects[object].layers[layer].mesh.faces.allSatisfy({ $0.sheet == first }) else { continue }
                objects[object].layers[layer].texture = first
            }
        }
    }
}
