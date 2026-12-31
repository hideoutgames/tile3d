import Foundation
import simd

/// What can be seen of a project, in a few numbers. Two states with the same ones look the same, and nobody has to draw them to find that out.
nonisolated struct StateLook: Sendable {
    /// The model and the lights, without the pixels of the sheets.
    var model: UInt64 = 0
    /// What everything together looks like.
    var whole: UInt64 = 0
    /// Everything that is there, whether it is hidden or not. Names, bones and animations do not count.
    var content: UInt64 = 0
    /// A few points that tell how much room everything needs, seen from any side. None when there is nothing to see.
    var points: [SIMD3<Float>] = []
    /// The sheets that are a part of it. Nil when all of them are.
    var sheets: Set<UUID>?
}

/// Reads the looks of states that follow each other. Only what has changed in between takes any time.
nonisolated struct LookReader {
    /// What counts of the scene.
    let subject: TimelapseSubject
    /// What a layer or a folder shows in the end, because somebody may have drawn on it before the first tile was there. Nil for the whole scene.
    private let sheets: Set<UUID>?
    private var meshes: [UUID: (revision: Revision, look: UInt64, points: [SIMD3<Float>], sheets: Set<UUID>)] = [:]
    private var pictures: [UUID: (revision: Revision, look: UInt64)] = [:]
    private var last: (model: UInt64, points: [SIMD3<Float>])?

    init(_ subject: TimelapseSubject, of present: Project) { (self.subject, sheets) = (subject, subject == .scene ? nil : subject.part(of: present).usedSheets) }

    mutating func look(of project: Project) -> StateLook {
        /// The first number is about what can be seen, and the second one about everything.
        var hashes = [LookHash(), LookHash()], used: Set<UUID> = [], parts: [[SIMD3<Float>]] = [], sheets = sheets
        func add(_ words: [UInt64], isShown: Bool) { for index in isShown ? 0..<2 : 1..<2 { for word in words { hashes[index].add(word) } } }
        for object in subject.objects(in: project) {
            for layer in object.layers where !layer.isCollision && !layer.mesh.isEmpty {
                used.insert(layer.id)
                if meshes[layer.id]?.revision != layer.mesh.revision { meshes[layer.id] = (layer.mesh.revision, layer.mesh.look, layer.mesh.outerPoints, layer.mesh.sheets) }
                guard let mesh = meshes[layer.id] else { continue }
                sheets?.formUnion(mesh.sheets)
                let isShown = object.isVisible && layer.isVisible, modifiers = layer.modifiers ?? Modifiers()
                add([mesh.look] + (modifiers.isEmpty ? [] : [modifiers.smooth, modifiers.bevel, modifiers.segments, modifiers.rounds].map(UInt64.init)), isShown: isShown)
                if isShown { parts.append(mesh.points) }
            }
        }
        for light in project.lights {
            let numbers = [light.place.x, light.place.y, light.place.z, light.direction.x, light.direction.y, light.direction.z, light.reach, light.cone ?? 0]
            add(numbers.map { UInt64($0.bitPattern) } + [UInt64(light.color.r) << 16 | UInt64(light.color.g) << 8 | UInt64(light.color.b)], isShown: light.isVisible)
        }
        if meshes.count > used.count { meshes = meshes.filter { used.contains($0.key) } }
        let model = hashes[0].value
        // Most steps in a row leave the shape alone.
        if last?.model != model { last = (model, parts.count == 1 ? parts[0] : SIMD3.outermost(of: parts.joined())) }

        used = []
        for sheet in project.sheets where sheets?.contains(sheet.id) ?? true {
            add([UInt64(sheet.width) << 32 | UInt64(sheet.height)], isShown: true)
            for layer in sheet.bitmaps {
                used.insert(layer.id)
                if pictures[layer.id]?.revision != layer.image.revision { pictures[layer.id] = (layer.image.revision, layer.image.look) }
                let isShown = layer.isVisible && layer.opacity > 0
                add([pictures[layer.id]?.look ?? 0], isShown: isShown)
                if isShown { hashes[0].add(layer.opacity) }
            }
        }
        if pictures.count > used.count { pictures = pictures.filter { used.contains($0.key) } }
        return StateLook(model: model, whole: hashes[0].value, content: hashes[1].value, points: last?.points ?? [], sheets: sheets)
    }

    private func shownLayers(of project: Project) -> [ModelLayer] { subject.objects(in: project).filter(\.isVisible).flatMap(\.layers).filter { $0.isShown && !$0.mesh.isEmpty } }

    /// Whether an area of a sheet shows somewhere on the model.
    func shows(_ area: PixelRect, of sheet: UUID, on project: Project) -> Bool {
        guard !area.isEmpty else { return false }
        let low = SIMD2(Float(area.x), Float(area.y)), high = SIMD2(Float(area.maxX), Float(area.maxY))
        return shownLayers(of: project).contains { layer in
            layer.mesh.faces.contains { face in
                guard face.sheet == sheet else { return false }
                let (from, to) = face.uvBounds
                return all(from .< high - 0.01) && all(to .> low + 0.01)
            }
        }
    }
}

nonisolated extension Sheet {
    /// Where its pixels are different from before. All of it when that is hard to tell.
    func change(since old: Sheet) -> PixelRect {
        guard old.width == width, old.height == height, old.layers.map(\.id) == layers.map(\.id), old.glow?.id == glow?.id,
              zip(old.layers, layers).allSatisfy({ $0.isVisible == $1.isVisible && $0.opacity == $1.opacity }) else { return bounds }
        return zip(old.bitmaps, bitmaps).filter { $1.isVisible && $0.image.revision != $1.image.revision }.reduce(PixelRect(x: 0, y: 0, width: 0, height: 0)) { $0.union($1.1.image.difference(from: $1.0.image)) }
    }
}

// MARK: Numbers

/// Makes one number out of many. It is not meant to keep a secret, only to be quick.
nonisolated struct LookHash {
    private(set) var value: UInt64 = 0xCBF2_9CE4_8422_2325

    mutating func add(_ word: UInt64) {
        value = (value ^ word) &* 0x9E37_79B9_7F4A_7C15
        value ^= value >> 32
    }

    mutating func add(_ number: Float) { add(UInt64(number.bitPattern)) }

    fileprivate mutating func add(_ place: SIMD3<Float>) {
        add(UInt64(place.x.bitPattern) << 32 | UInt64(place.y.bitPattern))
        add(place.z)
    }

    mutating func add(_ id: UUID) { withUnsafeBytes(of: id.uuid) { add($0) } }

    /// Eight bytes at a time.
    mutating func add(_ bytes: UnsafeRawBufferPointer) {
        let words = bytes.count / 8
        for index in 0..<words { add(bytes.loadUnaligned(fromByteOffset: index * 8, as: UInt64.self)) }
        for index in words * 8..<bytes.count { add(UInt64(bytes[index])) }
    }
}

private nonisolated extension Mesh {
    /// Those that its tiles show. Most tiles have the same one as the tile before.
    var sheets: Set<UUID> {
        var result: Set<UUID> = [], last: UUID?
        for face in faces where face.sheet != last {
            result.insert(face.sheet)
            last = face.sheet
        }
        return result
    }

    /// The same for two that look the same at rest. What bones do with them does not count.
    var look: UInt64 {
        var hash = LookHash()
        for vertex in vertices { hash.add(vertex.position) }
        for face in faces {
            let corners = unsafeBitCast(face.corners, to: SIMD2<UInt64>.self), uv = unsafeBitCast(face.uv, to: SIMD4<UInt64>.self), tints = unsafeBitCast(face.tints, to: SIMD2<UInt64>.self)
            hash.add(corners.x)
            hash.add(corners.y)
            for index in 0..<4 { hash.add(uv[index]) }
            hash.add(tints.x)
            hash.add(tints.y)
            hash.add(face.sheet)
            hash.add(face.isSmooth ? 1 : 0 as UInt64)
        }
        return hash.value
    }
}

private nonisolated extension PixelImage {
    var look: UInt64 {
        var hash = LookHash()
        pixels.withUnsafeBytes { hash.add($0) }
        return hash.value
    }
}
