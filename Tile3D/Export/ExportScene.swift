import Foundation
import simd

/// The part of a project that ends up in a file, in a form that every format can write down directly.
///
/// All positions are already multiplied with the export scale.
nonisolated struct ExportScene: Sendable {
    /// A layer. Its vertices are relative to `origin`.
    nonisolated struct Part: Sendable {
        var name: String
        var origin: SIMD3<Float>
        var mesh: Mesh
        /// One per face, always of length 1.
        var normals: [SIMD3<Float>]
        /// The joints that move each vertex. Empty when the rig does not touch this layer.
        var influences: [[Influence]]

        var isSkinned: Bool { !influences.isEmpty }
    }

    nonisolated struct Influence: Sendable {
        var joint: Int
        var weight: Float
    }

    /// Joints are never rotated or scaled at rest, just like bones in the app.
    nonisolated struct Joint: Sendable {
        var name: String
        var parent: Int?
        /// In model space.
        var head: SIMD3<Float>
    }

    nonisolated struct Material: Sendable {
        var name: String
        var image: PixelImage
        var alpha: Alpha
    }

    nonisolated enum Alpha: Sendable { case opaque, mask, blend }

    nonisolated enum Target: Hashable, Sendable { case part(Int), joint(Int) }

    nonisolated struct Animation: Sendable {
        var name: String
        var framesPerSecond: Double
        var frameCount: Int
        /// Never empty.
        var channels: [(target: Target, path: ExportCurve.Path, curve: ExportCurve)]

        func seconds(at frame: Double) -> Double { frame / framesPerSecond }
        var duration: Double { seconds(at: Double(frameCount)) }
    }

    private(set) var parts: [Part] = []
    /// Parents first. The first joint stays still and holds everything that no bone moves.
    private(set) var joints: [Joint] = []
    private(set) var materials: [Material] = []
    private(set) var animations: [Animation] = []

    /// Positions of sheets in `materials`.
    private var materialIndices: [UUID: Int] = [:]
    private var jointNames = UniqueNames()
    /// Everything that a track has to move.
    private var targets: [TrackTarget: [Target]] = [:]

    init(_ project: Project, options: ExportOptions, rotation: ExportCurve.RotationStyle) throws {
        let known = Set(project.sheets.map(\.id))
        let layers = project.layers.filter(\.isVisible).compactMap { layer -> (layer: ModelLayer, mesh: Mesh)? in
            // The canvas does not show faces that lost their sheet either.
            let mesh = layer.mesh.extracting(layer.mesh.faces.indices.filter { known.contains(layer.mesh.faces[$0].sheet) })
            return mesh.isEmpty ? nil : (layer, mesh)
        }
        guard !layers.isEmpty else { throw ExportError.nothingVisible }

        let clips = options.includesAnimations ? project.clips : []
        let moving = Set(clips.flatMap(\.tracks).filter { !$0.keys.allSatisfy(\.pose.isRest) }.map(\.target))
        let skeleton = options.includesRig ? project.skeleton : Skeleton()

        addMaterials(project.sheets, faces: layers.flatMap(\.mesh.faces))
        let bones = addJoints(for: skeleton, scale: options.scale)
        var names = UniqueNames()
        for (layer, mesh) in layers {
            let name = names.next(layer.name, fallback: "Layer")
            add(layer, mesh: mesh, name: name, isMoving: moving.contains(.layer(layer.id)),
                skeleton: skeleton, bones: bones, scale: options.scale)
        }
        addAnimations(clips, scale: options.scale, rotation: rotation)
    }

    func material(of sheet: UUID) -> Int { materialIndices[sheet]! }

    /// Where a joint sits inside its parent.
    func offset(ofJoint index: Int) -> SIMD3<Float> {
        joints[index].head - (joints[index].parent.map { joints[$0].head } ?? .zero)
    }

    private func restTranslation(of target: Target) -> SIMD3<Float> {
        switch target {
        case .part(let index): parts[index].origin
        case .joint(let index): offset(ofJoint: index)
        }
    }

    // MARK: Rig

    /// Adds the still root and all bones. Returns the joint of each bone id.
    private mutating func addJoints(for skeleton: Skeleton, scale: Float) -> [Int: Int] {
        guard !skeleton.isEmpty else { return [:] }
        // Bones pick their names first, so that a bone called Root keeps its name.
        let names = skeleton.bones.map { jointNames.next($0.name, fallback: "Bone") }
        joints.append(Joint(name: jointNames.next("Root", fallback: "Root"), parent: nil, head: .zero))
        var result: [Int: Int] = [:]
        for (bone, name) in zip(skeleton.bones, names) {
            result[bone.id] = joints.count
            targets[.bone(bone.id), default: []].append(.joint(joints.count))
            joints.append(Joint(name: name, parent: bone.parent.flatMap { result[$0] } ?? 0, head: bone.head * scale))
        }
        return result
    }

    /// Repeats the bones that a layer uses below a joint for the layer itself.
    ///
    /// Files ignore the place of a skinned mesh in the scene, so a layer that moves on top of its bones needs this.
    private mutating func addJoints(for layer: ModelLayer, name: String, used: Set<Int>, skeleton: Skeleton, scale: Float) -> (base: Int, bones: [Int: Int]) {
        let base = joints.count
        targets[.layer(layer.id), default: []].append(.joint(base))
        joints.append(Joint(name: jointNames.next("\(name) Root", fallback: "Root"), parent: 0, head: layer.pivotPoint * scale))
        var needed = used
        for bone in skeleton.bones.reversed() where needed.contains(bone.id) {
            if let parent = bone.parent { needed.insert(parent) }
        }
        var result: [Int: Int] = [:]
        for bone in skeleton.bones where needed.contains(bone.id) {
            result[bone.id] = joints.count
            targets[.bone(bone.id), default: []].append(.joint(joints.count))
            joints.append(Joint(
                name: jointNames.next("\(name) \(bone.name)", fallback: "Bone"),
                parent: bone.parent.flatMap { result[$0] } ?? base, head: bone.head * scale))
        }
        return (base, result)
    }

    /// The joints of a vertex with weights that add up to 1. Vertices without weights hold on to `base`.
    private static func influences(of vertex: Vertex, bones: [Int: Int], base: Int) -> [Influence] {
        var result: [Influence] = []
        for slot in 0..<4 where vertex.weights[slot] > 0 {
            guard let joint = bones[Int(vertex.bones[slot])] else { continue }
            if let same = result.firstIndex(where: { $0.joint == joint }) {
                result[same].weight += vertex.weights[slot]
            } else {
                result.append(Influence(joint: joint, weight: vertex.weights[slot]))
            }
        }
        guard !result.isEmpty else { return [Influence(joint: base, weight: 1)] }
        result.sort { $0.weight > $1.weight }
        let total = result.reduce(0) { $0 + $1.weight }
        for index in result.indices { result[index].weight /= total }
        // Validators are strict about the sum, so the largest weight takes up the rounding.
        result[0].weight = 1 - result.dropFirst().reduce(0) { $0 + $1.weight }
        return result
    }

    // MARK: Layers

    private mutating func add(_ layer: ModelLayer, mesh: Mesh, name: String, isMoving: Bool,
                              skeleton: Skeleton, bones: [Int: Int], scale: Float) {
        let used = Set(mesh.vertices.flatMap { vertex in
            (0..<4).filter { vertex.weights[$0] > 0 }.map { Int(vertex.bones[$0]) }
        }).filter { bones[$0] != nil }

        var origin = SIMD3<Float>.zero
        var influences: [[Influence]] = []
        if !used.isEmpty {
            let rig = isMoving
                ? addJoints(for: layer, name: name, used: used, skeleton: skeleton, scale: scale)
                : (base: 0, bones: bones)
            influences = mesh.vertices.map { Self.influences(of: $0, bones: rig.bones, base: rig.base) }
        } else if isMoving {
            // Turning a node around its origin is what turning a layer around its pivot means.
            origin = layer.pivotPoint
            targets[.layer(layer.id), default: []].append(.part(parts.count))
        }

        let normals = mesh.faces.indices.map { face in
            let normal = mesh.normal(of: face)
            return normal == .zero ? .up : normal
        }
        var placed = mesh
        placed.updateVertices(placed.vertices.indices) { $1.position = ($1.position - origin) * scale }
        parts.append(Part(name: name, origin: origin * scale, mesh: placed, normals: normals, influences: influences))
    }

    // MARK: Materials

    private mutating func addMaterials(_ sheets: [Sheet], faces: [Face]) {
        var names = UniqueNames()
        let bySheet = Dictionary(grouping: faces, by: \.sheet)
        for sheet in sheets {
            guard let faces = bySheet[sheet.id] else { continue }
            let image = sheet.composite
            materialIndices[sheet.id] = materials.count
            materials.append(Material(
                name: names.next(sheet.name, fallback: "Sheet"), image: image, alpha: Self.alpha(of: image, shownBy: faces)))
        }
    }

    /// Only looks at pixels that some face shows, because the empty tiles of a sheet do not matter.
    private static func alpha(of image: PixelImage, shownBy faces: [Face]) -> Alpha {
        let size = SIMD2(Float(image.width), Float(image.height))
        var result = Alpha.opaque
        var seen: Set<[SIMD2<Float>]> = []
        for face in faces {
            let corners = (0..<face.count).map { simd_clamp(face.uv(at: $0), .zero, size) }
            guard seen.insert(corners).inserted else { continue }
            for (a, b, c) in face.triangles {
                let area = PixelTriangle(a: corners[a], b: corners[b], c: corners[c])
                for y in area.rows(in: image) {
                    for x in area.columns(in: image) where area.touches(x: x, y: y) {
                        switch image[x, y].a {
                        case 255: break
                        case 0: result = .mask
                        default: return .blend
                        }
                    }
                }
            }
        }
        return result
    }

    // MARK: Animations

    private mutating func addAnimations(_ clips: [Clip], scale: Float, rotation: ExportCurve.RotationStyle) {
        var names = UniqueNames()
        for clip in clips {
            var animation = Animation(
                name: names.next(clip.name, fallback: "Clip"),
                framesPerSecond: Double(max(1, clip.framesPerSecond)), frameCount: max(1, clip.frameCount), channels: [])
            for track in clip.tracks {
                for target in targets[track.target] ?? [] {
                    let curves = ExportCurve.curves(
                        of: track, frameCount: animation.frameCount,
                        rest: restTranslation(of: target), scale: scale, rotation: rotation)
                    animation.channels += curves.map { (target, $0.path, $0.curve) }
                }
            }
            if !animation.channels.isEmpty { animations.append(animation) }
        }
    }
}

/// A triangle on a sheet, used to find the pixels it shows.
private nonisolated struct PixelTriangle {
    let a, b, c: SIMD2<Float>

    /// Overlaps that are thinner than this are rounding, not intent.
    private static let slack: Float = 1e-3

    func columns(in image: PixelImage) -> ClosedRange<Int> { range(min(a.x, b.x, c.x), max(a.x, b.x, c.x), count: image.width) }
    func rows(in image: PixelImage) -> ClosedRange<Int> { range(min(a.y, b.y, c.y), max(a.y, b.y, c.y), count: image.height) }

    private func range(_ low: Float, _ high: Float, count: Int) -> ClosedRange<Int> {
        let first = min(Int(low + Self.slack), count - 1)
        return first...max(first, Int((high - Self.slack).rounded(.up)) - 1)
    }

    func touches(x: Int, y: Int) -> Bool {
        let area = cross(b - a, c - a).z
        guard abs(area) > Self.slack else { return true }
        let left = Float(x), top = Float(y)
        return [(a, b), (b, c), (c, a)].allSatisfy { start, end in
            // The pixel is outside when even its innermost corner is beyond one side.
            let side = area > 0 ? end - start : start - end
            let corner = SIMD2(side.y > 0 ? left : left + 1, side.x > 0 ? top + 1 : top)
            return cross(side, corner - start).z > Self.slack * simd_length(side)
        }
    }
}

/// Hands out names that are never empty and never repeat, not even with different capitals.
nonisolated struct UniqueNames: Sendable {
    private var used: Set<String> = []

    mutating func next(_ wanted: String, fallback: String) -> String {
        let clean = wanted.components(separatedBy: .controlCharacters).joined().trimmingCharacters(in: .whitespaces)
        let base = clean.isEmpty ? fallback : clean
        var name = base, number = 2
        while !used.insert(name.lowercased()).inserted {
            name = "\(base) \(number)"
            number += 1
        }
        return name
    }
}
