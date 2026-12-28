import Foundation
import simd

/// Writes a project as a binary FBX file.
///
/// Positions are stored in centimetres with a unit scale of 1, the native unit of the format. The other way would be
/// metres with a unit scale of 100, but readers that ignore the unit would then show models at a hundredth of their size.
nonisolated enum FBXExporter {
    private static let centimetresPerUnit: Float = 100

    static func data(for project: Project, name: String, options: ExportOptions) throws -> Data {
        var options = options
        options.scale *= centimetresPerUnit
        options.isUnlit = false
        let scene = try ExportScene(project, options: options, rotation: .euler)
        var file = FBXFile()
        let materials = file.addMaterials(of: scene)
        let joints = file.addJoints(of: scene)
        let parts = file.addParts(of: scene, materials: materials, joints: joints)
        file.addRigs(of: scene, parts: parts, joints: joints)
        file.addColliders(of: scene, parts: parts, joints: joints)
        for animation in scene.animations { file.add(animation, parts: parts, joints: joints) }
        return file.encoded(name: name, animations: scene.animations)
    }
}

/// Collects objects and the connections between them.
private nonisolated struct FBXFile {
    private var objects: [FBXNode] = []
    private var connections: [FBXNode] = []
    private var lastID: Int64 = 1_000_000

    /// Connections to this id place an object directly in the scene.
    private static let sceneID: Int64 = 0

    private mutating func add(_ record: String, name: String, kind: String, type: String = "", _ children: [FBXNode]) -> Int64 {
        lastID += 1
        objects.append(FBXNode(record, .int64(lastID), .string("\(name)\0\u{1}\(kind)"), .string(type), children: children))
        return lastID
    }

    private mutating func connect(_ child: Int64, to parent: Int64) {
        connections.append(FBXNode("C", .string("OO"), .int64(child), .int64(parent)))
    }

    private mutating func connect(_ child: Int64, to parent: Int64, property: String) {
        connections.append(FBXNode("C", .string("OP"), .int64(child), .int64(parent), .string(property)))
    }

    // MARK: Materials

    mutating func addMaterials(of scene: ExportScene) -> [Int64] {
        var fileNames = UniqueNames()
        let videos = scene.images.map { picture in
            let fileName = fileNames.next(Self.fileName(for: picture.name), fallback: "Sheet") + ".png"
            let id = add("Video", name: picture.name, kind: "Video", type: "Clip", [
                FBXNode("Type", .string("Clip")),
                .properties([.property("Path", "KString", "XRefUrl", "", .string(fileName))]),
                FBXNode("UseMipMap", .int32(0)),
                FBXNode("Filename", .string(fileName)),
                FBXNode("RelativeFilename", .string(fileName)),
                FBXNode("Content", .raw(picture.pngData))
            ])
            return (id: id, fileName: fileName)
        }
        return scene.materials.map { material in
            let video = videos[material.image], isOpaque = material.alpha == .opaque
            let white = FBXNode.Value.double(1), black = FBXNode.Value.double(0)
            let tint = isOpaque ? black : white, light = material.glow == nil ? black : white
            let id = add("Material", name: material.name, kind: "Material", [
                FBXNode("Version", .int32(102)),
                FBXNode("ShadingModel", .string("phong")),
                FBXNode("MultiLayer", .int32(0)),
                .properties([
                    .property("DiffuseColor", "Color", "", "A", white, white, white),
                    .animatable("DiffuseFactor", 1),
                    .property("AmbientColor", "Color", "", "A", black, black, black),
                    .property("EmissiveColor", "Color", "", "A", light, light, light)
                ] + (material.glow == nil ? [] : [.animatable("EmissiveFactor", 1)]) + [
                    .property("SpecularColor", "Color", "", "A", black, black, black),
                    .animatable("SpecularFactor", 0),
                    .animatable("Shininess", 0),
                    .animatable("ShininessExponent", 0),
                    .animatable("ReflectionFactor", 0),
                    // The texture below says where a sheet is transparent. The opacity as a whole stays at 1.
                    .property("TransparentColor", "Color", "", "A", tint, tint, tint),
                    .animatable("TransparencyFactor", isOpaque ? 0 : 1),
                    .animatable("Opacity", 1)
                ])
            ])
            let texture = addTexture(material.name, picture: scene.images[material.image].name, video: video, isOpaque: isOpaque)
            connect(texture, to: id, property: "DiffuseColor")
            if !isOpaque { connect(texture, to: id, property: "TransparentColor") }
            if let glow = material.glow {
                connect(addTexture("\(material.name) Glow", picture: scene.images[glow].name, video: videos[glow], isOpaque: true), to: id, property: "EmissiveColor")
            }
            return id
        }
    }

    private mutating func addTexture(_ name: String, picture: String, video: (id: Int64, fileName: String), isOpaque: Bool) -> Int64 {
        let texture = add("Texture", name: name, kind: "Texture", [
            FBXNode("Type", .string("TextureVideoClip")),
            FBXNode("Version", .int32(202)),
            FBXNode("TextureName", .string("\(name)\0\u{1}Texture")),
            FBXNode("Media", .string("\(picture)\0\u{1}Video")),
            FBXNode("FileName", .string(video.fileName)),
            FBXNode("RelativeFilename", .string(video.fileName)),
            FBXNode("ModelUVTranslation", .double(0), .double(0)),
            FBXNode("ModelUVScaling", .double(1), .double(1)),
            FBXNode("Texture_Alpha_Source", .string(isOpaque ? "None" : "Alpha_Black")),
            FBXNode("Cropping", .int32(0), .int32(0), .int32(0), .int32(0)),
            .properties([
                .text("UVSet", Self.uvSet),
                .property("UseMaterial", "bool", "", "", .int32(1)),
                // 1 keeps the pixels at the edge of the sheet from repeating.
                .choice("WrapModeU", 1),
                .choice("WrapModeV", 1)
            ])
        ])
        connect(video.id, to: texture)
        return texture
    }

    private static let uvSet = "UVMap"

    /// Readers unpack textures next to the file, so only characters that work everywhere stay.
    private static func fileName(for name: String) -> String {
        String(name.map { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") ? $0 : "_" })
    }

    // MARK: Models

    private mutating func addModel(_ name: String, type: String, translation: SIMD3<Float>, kind: String? = nil) -> Int64 {
        add("Model", name: name, kind: "Model", type: type, [
            FBXNode("Version", .int32(232)),
            .properties([
                // Children take on rotation and scale of their parent in full, like nodes in the app do.
                .choice("InheritType", 1),
                .integer("DefaultAttributeIndex", 0),
                Self.transform("Lcl Translation", SIMD3<Double>(translation)),
                Self.transform("Lcl Rotation", .zero),
                Self.transform("Lcl Scaling", .one)
            ] + (kind.map { [.property("Kind", "KString", "", "U", .string($0))] } ?? [])),
            FBXNode("MultiLayer", .int32(0)),
            FBXNode("MultiTake", .int32(0)),
            FBXNode("Shading", .bool(true)),
            FBXNode("Culling", .string("CullingOff"))
        ])
    }

    private static func transform(_ name: String, _ value: SIMD3<Double>) -> FBXNode {
        .property(name, name, "", "A", .double(value.x), .double(value.y), .double(value.z))
    }

    /// Adds all objects and layers, and returns the ids of their models.
    mutating func addParts(of scene: ExportScene, materials: [Int64], joints: [Int64]) -> [Int64] {
        var models: [Int64] = []
        for (index, part) in scene.parts.enumerated() {
            let model = addModel(part.name, type: part.mesh == nil ? "Null" : "Mesh", translation: scene.offset(ofPart: index), kind: part.isObject ? "object" : nil)
            connect(model, to: part.parent.map { models[$0] } ?? Self.sceneID)
            models.append(model)
            guard let mesh = part.mesh else {
                let attribute = add("NodeAttribute", name: part.name, kind: "NodeAttribute", type: "Null", [
                    .properties([.number("Size", 10)]), FBXNode("TypeFlags", .string("Null"))
                ])
                connect(attribute, to: model)
                continue
            }
            let used = Set(part.materials).sorted()
            let geometry = addGeometry(of: part, mesh: mesh, scene: scene, materials: used)
            connect(geometry, to: model)
            for material in used { connect(materials[material], to: model) }
            if part.rig != nil { addSkin(of: part, geometry: geometry, scene: scene, joints: joints) }
        }
        return models
    }

    private mutating func addGeometry(of part: ExportScene.Part, mesh: Mesh, scene: ExportScene, materials: [Int]) -> Int64 {
        var polygons: [Int32] = [], slots: [Int32] = [], uvIndices: [Int32] = [], smooth: [Int32] = []
        var normals: [Double] = [], uvs: [Double] = [], tints: [Double] = []
        let isTinted = mesh.faces.contains(where: \.isTinted)
        for (index, face) in mesh.faces.enumerated() {
            let material = part.materials[index], image = scene.images[scene.materials[material].image].image
            for corners in Self.polygons(of: index, in: part.original ?? mesh) {
                for corner in corners {
                    let normal = SIMD3<Double>(part.normal(of: index, at: corner)), uv = face.uv(at: corner)
                    polygons.append(Int32(face[corner]))
                    normals += [normal.x, normal.y, normal.z]
                    if isTinted {
                        let tint = face.tint(at: corner)
                        tints += [tint.r, tint.g, tint.b].map { Double($0) / 255 } + [1]
                    }
                    uvIndices.append(Int32(uvs.count / 2))
                    // The origin of textures is at the bottom left.
                    uvs += [Double(uv.x) / Double(image.width), 1 - Double(uv.y) / Double(image.height)]
                }
                // The last corner of a polygon is marked by flipping its bits.
                polygons[polygons.count - 1] = ~polygons[polygons.count - 1]
                slots.append(Int32(materials.firstIndex(of: material)!))
                smooth.append(face.isSmooth ? 1 : 0)
            }
        }
        let points = mesh.vertices.flatMap { [Double($0.position.x), Double($0.position.y), Double($0.position.z)] }

        func element(_ name: String, version: Int32, title: String = "", mapping: String, reference: String, _ data: [FBXNode]) -> FBXNode {
            FBXNode(name, .int32(0), children: [
                FBXNode("Version", .int32(version)),
                FBXNode("Name", .string(title)),
                FBXNode("MappingInformationType", .string(mapping)),
                FBXNode("ReferenceInformationType", .string(reference))
            ] + data)
        }
        var elements = [
            element("LayerElementNormal", version: 101, mapping: "ByPolygonVertex", reference: "Direct", [
                FBXNode("Normals", .doubles(normals))
            ]),
            element("LayerElementUV", version: 101, title: Self.uvSet, mapping: "ByPolygonVertex", reference: "IndexToDirect", [
                FBXNode("UV", .doubles(uvs)), FBXNode("UVIndex", .int32s(uvIndices))
            ]),
            // Only smooth faces are in a group, so readers that work out their own normals keep all other edges hard too.
            element("LayerElementSmoothing", version: 102, mapping: "ByPolygon", reference: "Direct", [
                FBXNode("Smoothing", .int32s(smooth))
            ]),
            element("LayerElementMaterial", version: 101, mapping: materials.count == 1 ? "AllSame" : "ByPolygon", reference: "IndexToDirect", [
                FBXNode("Materials", .int32s(materials.count == 1 ? [0] : slots))
            ])
        ]
        if isTinted {
            elements.append(element("LayerElementColor", version: 101, title: "Color", mapping: "ByPolygonVertex", reference: "IndexToDirect", [
                FBXNode("Colors", .doubles(tints)), FBXNode("ColorIndex", .int32s((0..<Int32(tints.count / 4)).map { $0 }))
            ]))
        }
        return add("Geometry", name: part.name, kind: "Geometry", type: "Mesh", [
            .properties([]),
            FBXNode("GeometryVersion", .int32(124)),
            FBXNode("Vertices", .doubles(points)),
            FBXNode("PolygonVertexIndex", .int32s(polygons))
        ] + elements + [
            FBXNode("Layer", .int32(0), children: [FBXNode("Version", .int32(100))] + elements.map {
                FBXNode("LayerElement", children: [FBXNode("Type", .string($0.name)), FBXNode("TypedIndex", .int32(0))])
            })
        ])
    }

    /// Keeps a quad whole if it looks the same no matter which way a reader cuts it in two.
    private static func polygons(of index: Int, in mesh: Mesh) -> [[Int]] {
        let face = mesh.faces[index]
        guard face.count == 4 else { return [[0, 1, 2]] }
        let points = face.indices.map { mesh.position($0) }
        let bend = simd_distance(points[0] + points[2], points[1] + points[3])
        let stretch = simd_distance(face.uv(at: 0) + face.uv(at: 2), face.uv(at: 1) + face.uv(at: 3))
        let isEven = bend <= 1e-4 * simd_distance(points[0], points[2]) && stretch <= 1e-3
        return isEven ? [[0, 1, 2, 3]] : face.triangles.map { [$0.0, $0.1, $0.2] }
    }

    /// Shapes that things bump into are plain meshes. Engines recognize them by their names.
    mutating func addColliders(of scene: ExportScene, parts: [Int64], joints: [Int64]) {
        var materials: [Collision.Hue: Int64] = [:]
        for collider in scene.colliders {
            let model = addModel(collider.name, type: "Mesh", translation: .zero), mesh = collider.mesh
            let polygons = mesh.faces.flatMap { face -> [Int32] in
                let corners = face.indices.map(Int32.init)
                return corners.dropLast() + [~corners.last!]
            }
            let normals = mesh.faces.indices.flatMap { index -> [Double] in
                let normal = mesh.normal(of: index)
                return mesh.faces[index].indices.flatMap { _ in [Double(normal.x), Double(normal.y), Double(normal.z)] }
            }
            connect(add("Geometry", name: collider.name, kind: "Geometry", type: "Mesh", [
                .properties([]),
                FBXNode("GeometryVersion", .int32(124)),
                FBXNode("Vertices", .doubles(mesh.vertices.flatMap { [Double($0.position.x), Double($0.position.y), Double($0.position.z)] })),
                FBXNode("PolygonVertexIndex", .int32s(polygons)),
                FBXNode("LayerElementNormal", .int32(0), children: [
                    FBXNode("Version", .int32(101)),
                    FBXNode("Name", .string("")),
                    FBXNode("MappingInformationType", .string("ByPolygonVertex")),
                    FBXNode("ReferenceInformationType", .string("Direct")),
                    FBXNode("Normals", .doubles(normals))
                ]),
                FBXNode("LayerElementMaterial", .int32(0), children: [
                    FBXNode("Version", .int32(101)),
                    FBXNode("Name", .string("")),
                    FBXNode("MappingInformationType", .string("AllSame")),
                    FBXNode("ReferenceInformationType", .string("IndexToDirect")),
                    FBXNode("Materials", .int32s([0]))
                ]),
                FBXNode("Layer", .int32(0), children: [FBXNode("Version", .int32(100))] + ["LayerElementNormal", "LayerElementMaterial"].map {
                    FBXNode("LayerElement", children: [FBXNode("Type", .string($0)), FBXNode("TypedIndex", .int32(0))])
                })
            ]), to: model)
            if collider.isShown {
                let material = materials[collider.hue] ?? addMaterial(for: collider.hue)
                materials[collider.hue] = material
                connect(material, to: model)
            }
            switch collider.parent {
            case .part(let index): connect(model, to: parts[index])
            case .joint(let index): connect(model, to: joints[index])
            case nil: connect(model, to: Self.sceneID)
            }
        }
    }

    /// See-through, in the color of the outline.
    private mutating func addMaterial(for hue: Collision.Hue) -> Int64 {
        let color = hue.color, one = FBXNode.Value.double(1), none = FBXNode.Value.double(0)
        return add("Material", name: "Collision \(hue.rawValue.capitalized)", kind: "Material", [
            FBXNode("Version", .int32(102)),
            FBXNode("ShadingModel", .string("phong")),
            FBXNode("MultiLayer", .int32(0)),
            .properties([
                .property("DiffuseColor", "Color", "", "A", .double(color.x), .double(color.y), .double(color.z)),
                .animatable("DiffuseFactor", 1),
                .property("SpecularColor", "Color", "", "A", none, none, none),
                .animatable("SpecularFactor", 0),
                .property("TransparentColor", "Color", "", "A", one, one, one),
                .animatable("TransparencyFactor", 1 - Collision.Hue.opacity),
                .animatable("Opacity", Collision.Hue.opacity)
            ])
        ])
    }

    // MARK: Rig

    mutating func addJoints(of scene: ExportScene) -> [Int64] {
        var models: [Int64] = []
        for (index, joint) in scene.joints.enumerated() {
            let model = addModel(joint.name, type: "LimbNode", translation: scene.offset(ofJoint: index))
            let attribute = add("NodeAttribute", name: joint.name, kind: "NodeAttribute", type: "LimbNode", [
                .properties([.number("Size", 10)]),
                FBXNode("TypeFlags", .string("Skeleton"))
            ])
            if let parent = joint.parent { connect(model, to: models[parent]) }
            connect(attribute, to: model)
            models.append(model)
        }
        return models
    }

    private mutating func addSkin(of part: ExportScene.Part, geometry: Int64, scene: ExportScene, joints: [Int64]) {
        let skin = add("Deformer", name: part.name, kind: "Deformer", type: "Skin", [
            FBXNode("Version", .int32(101)),
            FBXNode("Link_DeformAcuracy", .double(50))
        ])
        connect(skin, to: geometry)

        var members: [Int: (vertices: [Int32], weights: [Double])] = [:]
        for (vertex, influences) in part.influences.enumerated() {
            for influence in influences {
                members[influence.joint, default: ([], [])].vertices.append(Int32(vertex))
                members[influence.joint]!.weights.append(Double(influence.weight))
            }
        }
        for (joint, member) in members.sorted(by: { $0.key < $1.key }) {
            let head = scene.joints[joint].head
            let cluster = add("Deformer", name: "\(part.name) \(scene.joints[joint].name)", kind: "SubDeformer", type: "Cluster", [
                FBXNode("Version", .int32(100)),
                FBXNode("UserData", .string(""), .string("")),
                FBXNode("Indexes", .int32s(member.vertices)),
                FBXNode("Weights", .doubles(member.weights)),
                // Files hold the mesh as seen from the bone here, not its place in the scene as the name suggests.
                FBXNode("Transform", .doubles(Self.matrix(translation: part.origin - head))),
                FBXNode("TransformLink", .doubles(Self.matrix(translation: head)))
            ])
            connect(cluster, to: skin)
            connect(joints[joint], to: cluster)
        }
    }

    /// Puts every skeleton into its object, and writes down where everything was when the bones took hold of it.
    mutating func addRigs(of scene: ExportScene, parts: [Int64], joints: [Int64]) {
        for (index, rig) in scene.rigs.enumerated() {
            connect(joints[rig.joints.lowerBound], to: rig.part.map { parts[$0] } ?? Self.sceneID)
            // Readers also look for everything that the bones hang from.
            let places = scene.parts.indices.filter { $0 == rig.part || scene.parts[$0].rig == index }.map { (parts[$0], scene.parts[$0].origin) }
                + rig.joints.map { (joints[$0], scene.joints[$0].head) }
            _ = add("Pose", name: rig.part == nil ? "Bind Pose" : "\(rig.name) Bind Pose", kind: "Pose", type: "BindPose", [
                FBXNode("Type", .string("BindPose")),
                FBXNode("Version", .int32(100)),
                FBXNode("NbPoseNodes", .int32(Int32(places.count)))
            ] + places.map { model, position in
                FBXNode("PoseNode", children: [
                    FBXNode("Node", .int64(model)),
                    FBXNode("Matrix", .doubles(Self.matrix(translation: position)))
                ])
            })
        }
    }

    private static func matrix(translation t: SIMD3<Float>) -> [Double] {
        [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, Double(t.x), Double(t.y), Double(t.z), 1]
    }

    // MARK: Animations

    private static func ticks(_ seconds: Double) -> Int64 { Int64((seconds * 46_186_158_000).rounded()) }

    mutating func add(_ animation: ExportScene.Animation, parts: [Int64], joints: [Int64]) {
        let stop = Self.ticks(animation.duration)
        let stack = add("AnimationStack", name: animation.name, kind: "AnimStack", [.properties([
            .time("LocalStart", 0), .time("LocalStop", stop), .time("ReferenceStart", 0), .time("ReferenceStop", stop)
        ])])
        let layer = add("AnimationLayer", name: animation.name, kind: "AnimLayer", [])
        connect(layer, to: stack)

        for (target, path, curve) in animation.channels {
            let model = switch target {
            case .part(let index): parts[index]
            case .joint(let index): joints[index]
            }
            let (name, property) = switch path {
            case .translation: ("T", "Lcl Translation")
            case .rotation: ("R", "Lcl Rotation")
            case .scale: ("S", "Lcl Scaling")
            }
            let axes = ["d|X", "d|Y", "d|Z"]
            let node = add("AnimationCurveNode", name: name, kind: "AnimCurveNode", [
                .properties(axes.indices.map { .animatable(axes[$0], Double(curve.values[0][$0])) })
            ])
            connect(node, to: layer)
            connect(node, to: model, property: property)
            let times = curve.frames.map { Self.ticks(animation.seconds(at: $0)) }
            for (axis, axisName) in axes.enumerated() {
                let id = addCurve(times: times, values: curve.values.map { $0[axis] })
                connect(id, to: node, property: axisName)
            }
        }
    }

    private mutating func addCurve(times: [Int64], values: [Float]) -> Int64 {
        add("AnimationCurve", name: "", kind: "AnimCurve", [
            FBXNode("Default", .double(Double(values[0]))),
            FBXNode("KeyVer", .int32(4009)),
            FBXNode("KeyTime", .int64s(times)),
            FBXNode("KeyValueFloat", .floats(values)),
            // One set of attributes for all keys: straight lines with the usual tangent flags and weights.
            FBXNode("KeyAttrFlags", .int32s([0x6104])),
            FBXNode("KeyAttrDataFloat", .floats([0, 0, Float(bitPattern: 0x0D05_0D05), 0])),
            FBXNode("KeyAttrRefCount", .int32s([Int32(times.count)]))
        ])
    }

    // MARK: File

    func encoded(name: String, animations: [ExportScene.Animation]) -> Data {
        // The id and this date belong together. Some readers reject files where they do not match.
        let fileID = Data([0x28, 0xB3, 0x2A, 0xEB, 0xB6, 0x24, 0xCC, 0xC2, 0xBF, 0xC8, 0xB0, 0x2A, 0xA9, 0x2B, 0xFC, 0xF1])
        let date: [(String, Int32)] = [
            ("Version", 1000), ("Year", 1970), ("Month", 1), ("Day", 1), ("Hour", 10), ("Minute", 0), ("Second", 0), ("Millisecond", 0)
        ]
        let creator = "Tile3D"
        let header = FBXNode("FBXHeaderExtension", children: [
            FBXNode("FBXHeaderVersion", .int32(1003)),
            FBXNode("FBXVersion", .int32(7400)),
            FBXNode("EncryptionType", .int32(0)),
            FBXNode("CreationTimeStamp", children: date.map { FBXNode($0.0, .int32($0.1)) }),
            FBXNode("Creator", .string(creator)),
            FBXNode("SceneInfo", .string("GlobalInfo\0\u{1}SceneInfo"), .string("UserData"), children: [
                FBXNode("Type", .string("UserData")),
                FBXNode("Version", .int32(100)),
                FBXNode("MetaData", children: [FBXNode("Version", .int32(100))]
                    + ["Title", "Subject", "Author", "Keywords", "Revision", "Comment"].map {
                        FBXNode($0, .string($0 == "Title" ? name : ""))
                    }),
                .properties([
                    .property("Original", "Compound"),
                    .text("Original|ApplicationVendor", creator),
                    .text("Original|ApplicationName", creator),
                    .property("LastSaved", "Compound"),
                    .text("LastSaved|ApplicationVendor", creator),
                    .text("LastSaved|ApplicationName", creator)
                ])
            ])
        ])

        let duration = Self.ticks(animations.map(\.duration).max() ?? 1)
        let settings = FBXNode("GlobalSettings", children: [
            FBXNode("Version", .int32(1000)),
            .properties([
                .integer("UpAxis", 1), .integer("UpAxisSign", 1),
                .integer("FrontAxis", 2), .integer("FrontAxisSign", 1),
                .integer("CoordAxis", 0), .integer("CoordAxisSign", 1),
                .integer("OriginalUpAxis", 1), .integer("OriginalUpAxisSign", 1),
                .number("UnitScaleFactor", 1), .number("OriginalUnitScaleFactor", 1),
                // 14 stands for the custom rate below.
                .choice("TimeMode", 14),
                .number("CustomFrameRate", animations.map(\.framesPerSecond).max() ?? 24),
                .time("TimeSpanStart", 0), .time("TimeSpanStop", duration)
            ])
        ])

        let documents = FBXNode("Documents", children: [
            FBXNode("Count", .int32(1)),
            FBXNode("Document", .int64(lastID + 1), .string(name), .string("Scene"), children: [
                .properties([
                    .property("SourceObject", "object"),
                    .text("ActiveAnimStackName", animations.first?.name ?? "")
                ]),
                FBXNode("RootNode", .int64(Self.sceneID))
            ])
        ])

        let counts = Dictionary(grouping: objects, by: \.name).mapValues(\.count).sorted { $0.key < $1.key }
        let definitions = FBXNode("Definitions", children: [
            FBXNode("Version", .int32(100)),
            FBXNode("Count", .int32(Int32(objects.count + 1))),
            FBXNode("ObjectType", .string("GlobalSettings"), children: [FBXNode("Count", .int32(1))])
        ] + counts.map { FBXNode("ObjectType", .string($0.key), children: [FBXNode("Count", .int32(Int32($0.value)))]) })

        let takes = FBXNode("Takes", children: [FBXNode("Current", .string(animations.first?.name ?? ""))] + animations.map {
            let span: [FBXNode.Value] = [.int64(0), .int64(Self.ticks($0.duration))]
            return FBXNode("Take", .string($0.name), children: [
                FBXNode("FileName", .string("\($0.name).tak")),
                FBXNode("LocalTime", span[0], span[1]),
                FBXNode("ReferenceTime", span[0], span[1])
            ])
        })

        return FBXNode.file([
            header,
            FBXNode("FileId", .raw(fileID)),
            FBXNode("CreationTime", .string("1970-01-01 10:00:00:000")),
            FBXNode("Creator", .string(creator)),
            settings,
            documents,
            FBXNode("References"),
            definitions,
            FBXNode("Objects", children: objects),
            FBXNode("Connections", children: connections),
            takes
        ])
    }
}
