import Foundation
import simd

/// Writes a project as a binary glTF 2.0 file. Space, units and texture origin are the same as in the app.
nonisolated enum GLBExporter {
    static func data(for project: Project, name: String, options: ExportOptions) throws -> Data {
        let scene = try ExportScene(project, options: options, rotation: .quaternion)
        var file = GLBFile()
        for image in scene.images { file.add(image) }
        for material in scene.materials { file.add(material, options: options) }
        for index in scene.parts.indices { file.addPart(index, of: scene) }
        file.addJoints(of: scene)
        let loose = file.addColliders(of: scene)
        for animation in scene.animations { file.add(animation, of: scene) }
        for motion in scene.motions { file.add(motion, of: scene) }
        for change in scene.lightChanges { file.add(change) }

        let roots = scene.parts.indices.filter { scene.parts[$0].parent == nil }
            + scene.rigs.filter { $0.part == nil }.map { scene.parts.count + $0.joints.lowerBound } + loose
        file.document.scenes = [GLTF.Scene(name: name, nodes: roots)]
        let extensions = (options.isUnlit ? [GLTF.Material.Extensions.unlitName] : [])
            + (scene.materials.contains { $0.glow != nil } ? [GLTF.Material.Extensions.strengthName] : [])
            + (scene.motions.isEmpty ? [] : [GLTF.TextureReference.Extensions.transformName])
            + (scene.motions.isEmpty && scene.lightChanges.isEmpty ? [] : [GLTF.Animation.Target.Extensions.pointerName])
        if !extensions.isEmpty { file.document.extensionsUsed = extensions }
        return try file.encoded()
    }
}

/// The document together with the binary data it points into.
private nonisolated struct GLBFile {
    var document = GLTF()
    private var binary = Data()

    // MARK: Data

    private mutating func addView(_ bytes: Data, target: GLTF.BufferView.Target? = nil) -> Int {
        // No value is wider than four bytes, so this alignment suits all of them.
        binary.pad(with: 0)
        document.bufferViews.append(GLTF.BufferView(byteOffset: binary.count, byteLength: bytes.count, target: target))
        binary.append(bytes)
        return document.bufferViews.count - 1
    }

    private mutating func addAccessor(_ bytes: Data, _ component: GLTF.Accessor.Component, _ type: GLTF.Accessor.Shape,
                                      count: Int, target: GLTF.BufferView.Target? = nil) -> Int {
        document.accessors.append(GLTF.Accessor(
            bufferView: addView(bytes, target: target), componentType: component, count: count, type: type))
        return document.accessors.count - 1
    }

    private mutating func addFloats(_ values: [Float], _ type: GLTF.Accessor.Shape, hasBounds: Bool = false,
                                    target: GLTF.BufferView.Target? = nil) -> Int {
        let index = addAccessor(values.bytes, .float, type, count: values.count / type.width, target: target)
        if hasBounds {
            let columns = (0..<type.width).map { stride(from: $0, to: values.count, by: type.width).map { Double(values[$0]) } }
            document.accessors[index].min = columns.map { $0.min()! }
            document.accessors[index].max = columns.map { $0.max()! }
        }
        return index
    }

    // MARK: Model

    /// Engines draw a halo around everything that is brighter than white, so what shines has to be brighter than its color.
    private static let glowStrength = 2.0

    /// An image and its texture share one index.
    mutating func add(_ image: ExportScene.Picture) {
        document.images.append(GLTF.Image(name: image.name, bufferView: addView(image.pngData)))
        document.textures.append(GLTF.Texture(source: document.images.count - 1))
    }

    mutating func add(_ material: ExportScene.Material, options: ExportOptions) {
        let mode = switch material.alpha {
        case .opaque: "OPAQUE"
        case .mask: "MASK"
        case .blend: "BLEND"
        }
        // The light of a moving tile moves together with its color.
        func texture(_ image: Int) -> GLTF.TextureReference { .init(index: image, extensions: material.moving == nil ? nil : .init()) }
        var extensions = options.isUnlit ? GLTF.Material.Extensions(unlit: .init()) : nil
        if material.glow != nil { extensions = .init(strength: .init(emissiveStrength: Self.glowStrength)) }
        document.materials.append(GLTF.Material(
            name: material.name, pbrMetallicRoughness: .init(baseColorTexture: texture(material.image)),
            alphaMode: mode, alphaCutoff: material.alpha == .mask ? 0.5 : nil, doubleSided: options.isDoubleSided,
            emissiveTexture: material.glow.map(texture), emissiveFactor: material.glow.map { _ in [1, 1, 1] }, extensions: extensions))
    }

    /// A part and its node share one index. The nodes of joints come after them.
    mutating func addPart(_ index: Int, of scene: ExportScene) {
        let part = scene.parts[index], offset = scene.offset(ofPart: index)
        let children = scene.parts.indices.filter { scene.parts[$0].parent == index }
            + scene.rigs.filter { $0.part == index }.map { scene.parts.count + $0.joints.lowerBound }
        var node = GLTF.Node(name: part.name, translation: offset == .zero ? nil : offset.numbers, children: children.isEmpty ? nil : children)
        if part.isObject { node.extras = GLTF.Node.Extras(kind: "object") }
        if let mesh = part.mesh {
            let groups = Dictionary(grouping: mesh.faces.indices) { part.materials[$0] }
            let primitives = groups.sorted { $0.key < $1.key }.map { material, faces in
                addPrimitive(
                    faces, of: part, mesh: mesh, firstJoint: part.rig.map { scene.rigs[$0].joints.lowerBound }, material: material,
                    image: scene.images[scene.materials[material].image].image)
            }
            document.meshes.append(GLTF.Mesh(name: part.name, primitives: primitives))
            node.mesh = document.meshes.count - 1
            node.skin = part.rig
        }
        document.nodes.append(node)
    }

    /// Skins number their joints on their own, so `firstJoint` is the one that they call zero.
    private mutating func addPrimitive(
        _ faces: [Int], of part: ExportScene.Part, mesh: Mesh, firstJoint: Int?, material: Int, image: PixelImage
    ) -> GLTF.Primitive {
        var positions: [Float] = [], normals: [Float] = [], uvs: [Float] = [], weights: [Float] = []
        var joints: [UInt16] = [], tints: [Float] = []
        let isTinted = faces.contains { mesh.faces[$0].isTinted }
        var indices: [UInt32] = []
        for index in faces {
            let face = mesh.faces[index]
            let first = UInt32(positions.count / 3)
            for corner in 0..<face.count {
                let position = mesh.position(face[corner]), normal = part.normal(of: index, at: corner), uv = face.uv(at: corner)
                positions += [position.x, position.y, position.z]
                normals += [normal.x, normal.y, normal.z]
                uvs += [uv.x / Float(image.width), uv.y / Float(image.height)]
                if isTinted {
                    // Unlike textures, vertex colors are stored in linear light.
                    let tint = face.tint(at: corner)
                    tints += [tint.r, tint.g, tint.b].map { Self.linear(Float($0) / 255) } + [1]
                }
                guard let firstJoint else { continue }
                let influences = part.influences[face[corner]]
                for slot in 0..<4 {
                    joints.append(slot < influences.count ? UInt16(influences[slot].joint - firstJoint) : 0)
                    weights.append(slot < influences.count ? influences[slot].weight : 0)
                }
            }
            for (a, b, c) in face.triangles { indices += [first + UInt32(a), first + UInt32(b), first + UInt32(c)] }
        }

        var attributes = [
            "POSITION": addFloats(positions, .vector3, hasBounds: true, target: .vertices),
            "NORMAL": addFloats(normals, .vector3, target: .vertices),
            "TEXCOORD_0": addFloats(uvs, .vector2, target: .vertices)
        ]
        if isTinted { attributes["COLOR_0"] = addFloats(tints, .vector4, target: .vertices) }
        if firstJoint != nil {
            attributes["JOINTS_0"] = addAccessor(joints.bytes, .uint16, .vector4, count: joints.count / 4, target: .vertices)
            attributes["WEIGHTS_0"] = addFloats(weights, .vector4, target: .vertices)
        }
        // The highest short index is reserved, so it cannot name a vertex.
        let isShort = positions.count / 3 <= Int(UInt16.max)
        let indexAccessor = addAccessor(
            isShort ? indices.map(UInt16.init).bytes : indices.bytes, isShort ? .uint16 : .uint32, .scalar,
            count: indices.count, target: .indices)
        return GLTF.Primitive(attributes: attributes, indices: indexAccessor, material: material)
    }

    private static func linear(_ value: Float) -> Float {
        value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
    }

    // MARK: Rig

    /// Adds a node for every joint, and a skin for every object with bones.
    mutating func addJoints(of scene: ExportScene) {
        let first = scene.parts.count
        for (index, joint) in scene.joints.enumerated() {
            let offset = scene.offset(ofJoint: index)
            let children = scene.joints.indices.filter { scene.joints[$0].parent == index }.map { first + $0 }
            document.nodes.append(GLTF.Node(
                name: joint.name, translation: offset == .zero ? nil : offset.numbers, children: children.isEmpty ? nil : children))
        }
        guard !scene.rigs.isEmpty else { return }
        document.skins = scene.rigs.map { rig in
            let origin = scene.joints[rig.joints.lowerBound].head
            let matrices = scene.joints[rig.joints].flatMap { joint -> [Float] in
                let back = origin - joint.head
                return [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, back.x, back.y, back.z, 1]
            }
            return GLTF.Skin(
                name: rig.name, inverseBindMatrices: addFloats(matrices, .matrix4),
                skeleton: first + rig.joints.lowerBound, joints: rig.joints.map { first + $0 })
        }
    }

    // MARK: Collisions

    /// Adds a node for every shape that things bump into, after all others. Returns those that belong to no other node.
    mutating func addColliders(of scene: ExportScene) -> [Int] {
        var materials: [Collision.Hue: Int] = [:]
        return scene.colliders.compactMap { collider in
            let mesh = collider.mesh, normals = mesh.faces.indices.map { mesh.normal(of: $0) }
            var positions: [Float] = [], directions: [Float] = [], indices: [UInt32] = []
            for (index, face) in mesh.faces.enumerated() {
                let first = UInt32(positions.count / 3)
                for corner in face.indices {
                    positions += [mesh.position(corner).x, mesh.position(corner).y, mesh.position(corner).z]
                    directions += [normals[index].x, normals[index].y, normals[index].z]
                }
                for (a, b, c) in face.triangles { indices += [first + UInt32(a), first + UInt32(b), first + UInt32(c)] }
            }
            let attributes = ["POSITION": addFloats(positions, .vector3, hasBounds: true, target: .vertices), "NORMAL": addFloats(directions, .vector3, target: .vertices)]
            let order = addAccessor(indices.bytes, .uint32, .scalar, count: indices.count, target: .indices)
            document.meshes.append(GLTF.Mesh(name: collider.name, primitives: [GLTF.Primitive(attributes: attributes, indices: order, material: material(for: collider, in: &materials))]))
            var node = GLTF.Node(name: collider.name, mesh: document.meshes.count - 1)
            node.extras = GLTF.Node.Extras(collision: collider.isConvex ? "convex" : "mesh")
            document.nodes.append(node)
            let id = document.nodes.count - 1
            let parent: Int? = switch collider.parent {
            case .part(let index): index
            case .joint(let index): scene.parts.count + index
            case nil: nil
            }
            guard let parent else { return id }
            document.nodes[parent].children = (document.nodes[parent].children ?? []) + [id]
            return nil
        }
    }

    /// See-through, in the color of its outline. Shapes that nobody ever sees have none.
    private mutating func material(for collider: ExportScene.Collider, in known: inout [Collision.Hue: Int]) -> Int? {
        guard collider.isShown else { return nil }
        if let index = known[collider.hue] { return index }
        // Colors are stored in linear light, unlike those of textures.
        let color = collider.hue.color, linear = [color.x, color.y, color.z].map { Double(Self.linear(Float($0))) }
        document.materials.append(GLTF.Material(
            name: "Collision \(collider.hue.rawValue.capitalized)", pbrMetallicRoughness: .init(baseColorFactor: linear + [Collision.Hue.opacity]), alphaMode: "BLEND", doubleSided: false))
        known[collider.hue] = document.materials.count - 1
        return known[collider.hue]
    }

    // MARK: Animations

    mutating func add(_ animation: ExportScene.Animation, of scene: ExportScene) {
        var result = GLTF.Animation(name: animation.name, extras: .init(loop: animation.loops, frameRate: animation.framesPerSecond))
        var inputs: [[Float]: Int] = [:]
        for (target, path, curve) in animation.channels {
            let times = curve.frames.map { Float(animation.seconds(at: $0)) }
            let input = inputs[times] ?? addFloats(times, .scalar, hasBounds: true)
            inputs[times] = input
            let output = switch path {
            case .rotation: addFloats(curve.values.flatMap { [$0.x, $0.y, $0.z, $0.w] }, .vector4)
            case .translation, .scale: addFloats(curve.values.flatMap { [$0.x, $0.y, $0.z] }, .vector3)
            }
            let node = switch target {
            case .part(let index): index
            case .joint(let index): scene.parts.count + index
            }
            let name = switch path {
            case .translation: "translation"
            case .rotation: "rotation"
            case .scale: "scale"
            }
            result.channels.append(.init(sampler: result.samplers.count, target: .init(node: node, path: name)))
            result.samplers.append(.init(input: input, interpolation: curve.isStepped ? "STEP" : "LINEAR", output: output))
        }
        document.animations = (document.animations ?? []) + [result]
    }

    /// Moves the texture from picture to picture in all materials of a tile.
    mutating func add(_ motion: ExportScene.Motion, of scene: ExportScene) {
        let tile = motion.tile, image = scene.images[scene.materials[motion.materials[0]].image].image
        let steps = 0...tile.count, size = SIMD2(Float(image.width), Float(image.height))
        let input = addFloats(steps.map { Float(Double($0) / tile.rate) }, .scalar, hasBounds: true)
        let output = addFloats(steps.flatMap { step in
            let offset = tile.offset(to: tile.frame(atStep: step)) / size
            return [offset.x, offset.y]
        }, .vector2)
        var result = GLTF.Animation(name: motion.name, extras: .init(loop: true, frameRate: tile.rate))
        result.samplers = [.init(input: input, interpolation: "STEP", output: output)]
        result.channels = motion.materials.flatMap { material in
            (["pbrMetallicRoughness/baseColorTexture"] + (scene.materials[material].glow == nil ? [] : ["emissiveTexture"])).map { texture in
                let place = "/materials/\(material)/\(texture)/extensions/\(GLTF.TextureReference.Extensions.transformName)/offset"
                return .init(sampler: 0, target: .init(path: "pointer", extensions: .init(pointer: .init(pointer: place))))
            }
        }
        document.animations = (document.animations ?? []) + [result]
    }

    /// Lets the light of materials get darker and brighter.
    mutating func add(_ change: ExportScene.LightChange) {
        let motion = change.motion, keys = motion.keys
        let input = addFloats(keys.map { Float($0 * motion.duration) }, .scalar, hasBounds: true)
        let output = addFloats(keys.map { Float(Self.glowStrength) * motion.level(at: $0) }, .scalar)
        var result = GLTF.Animation(name: change.name, extras: .init(loop: true, frameRate: Double(LightMotion.rate)))
        result.samplers = [.init(input: input, interpolation: motion.isStepped ? "STEP" : "LINEAR", output: output)]
        result.channels = change.materials.map { material in
            let place = "/materials/\(material)/extensions/\(GLTF.Material.Extensions.strengthName)/emissiveStrength"
            return .init(sampler: 0, target: .init(path: "pointer", extensions: .init(pointer: .init(pointer: place))))
        }
        document.animations = (document.animations ?? []) + [result]
    }

    // MARK: File

    func encoded() throws -> Data {
        var document = document
        document.buffers = [GLTF.Buffer(byteLength: binary.count)]
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        var json = try encoder.encode(document)
        json.pad(with: UInt8(ascii: " "))
        var chunk = binary
        chunk.pad(with: 0)

        var data = Data("glTF".utf8)
        data.append(littleEndian: UInt32(2))
        data.append(littleEndian: UInt32(12 + 8 + json.count + 8 + chunk.count))
        for (type, content) in [("JSON", json), ("BIN\0", chunk)] {
            data.append(littleEndian: UInt32(content.count))
            data.append(contentsOf: type.utf8)
            data.append(content)
        }
        return data
    }
}

private nonisolated extension Data {
    /// Fills up to a multiple of four bytes.
    mutating func pad(with byte: UInt8) { append(contentsOf: repeatElement(byte, count: -count & 3)) }
}

private nonisolated extension SIMD3 where Scalar == Float {
    var numbers: [Double] { [Double(x), Double(y), Double(z)] }
}
