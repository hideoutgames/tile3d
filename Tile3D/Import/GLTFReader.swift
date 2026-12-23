import Foundation
import simd

/// Reads glTF 2.0, as one binary file or as text with other files beside it.
nonisolated struct GLTFReader {
    private let json: JSONValue
    private var buffers: [Data] = []
    private let files: ImportFiles
    private var scene = ImportScene()
    /// Where the nodes of the file are in the scene. Those that nothing leads to are missing.
    private var nodes: [Int: Int] = [:]
    /// Meshes that were read already, because a forest may use the same tree a hundred times.
    private var meshes: [Int: ImportScene.Part] = [:]

    static func read(_ data: Data, files: ImportFiles) throws -> ImportScene {
        var reader = try GLTFReader(data, files: files)
        try reader.readScene()
        return reader.scene
    }

    // MARK: File

    private init(_ data: Data, files: ImportFiles) throws {
        self.files = files
        var text = data, binary: Data?
        if data.starts(with: Data("glTF".utf8)) {
            var bytes = ByteReader(data)
            bytes.position = 12
            text = Data()
            while let length = try? bytes.next(UInt32.self), let type = try? bytes.next(UInt32.self) {
                let content = bytes.bytes(upTo: Int(length))
                if type == 0x4E4F_534A { text = content }
                if type == 0x004E_4942, binary == nil { binary = content }
            }
            // Some apps fill the end of the text with zeros instead of spaces.
            while text.last == 0 { text.removeLast() }
        }
        guard let json = JSONValue(text), json["asset"].exists else { throw ImportError.unreadable }
        self.json = json
        let compression = ["KHR_draco_mesh_compression", "EXT_meshopt_compression", "KHR_meshopt_compression"]
        if json["extensionsRequired"].list.contains(where: { compression.contains($0.text ?? "") }) { throw ImportError.compressed }
        for (index, buffer) in json["buffers"].list.enumerated() {
            if let path = buffer["uri"].text {
                guard let content = Self.content(of: path) ?? files.data(path) else { throw ImportError.missing(ImportFiles.name(of: path)) }
                buffers.append(content)
            } else {
                buffers.append(index == 0 ? binary ?? Data() : Data())
            }
        }
    }

    /// The data that is written right into an address. Nil for the address of another file.
    private static func content(of path: String) -> Data? {
        guard path.hasPrefix("data:"), let comma = path.firstIndex(of: ",") else { return nil }
        let content = String(path[path.index(after: comma)...])
        return path[..<comma].hasSuffix(";base64") ? Data(base64Encoded: content, options: .ignoreUnknownCharacters) : content.removingPercentEncoding.map { Data($0.utf8) }
    }

    private func view(_ index: Int) -> Data? {
        let view = json["bufferViews"][index], start = view["byteOffset"].int ?? 0
        guard let buffer = view["buffer"].int, buffers.indices.contains(buffer), let length = view["byteLength"].int,
              start >= 0, length >= 0, start <= buffers[buffer].count, length <= buffers[buffer].count - start else { return nil }
        return buffers[buffer].dropFirst(start).prefix(length)
    }

    // MARK: Numbers

    private static let widths = ["SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4, "MAT4": 16]

    /// All numbers of an accessor in one row, and how many of them belong together.
    private func numbers(_ index: Int?) -> (values: [Float], width: Int)? {
        let accessor = json["accessors"][index], isNormalized = accessor["normalized"].isTrue
        guard let count = accessor["count"].int, count >= 0, count < 1 << 24, let width = Self.widths[accessor["type"].text ?? ""] else { return nil }
        var values: [Float]
        if accessor["bufferView"].exists {
            guard let found = read(accessor, count: count, width: width, isNormalized: isNormalized, type: accessor["componentType"].int) else { return nil }
            values = found
        } else {
            guard count < 1 << 20 else { return nil }
            values = [Float](repeating: 0, count: count * width)
        }
        let sparse = accessor["sparse"]
        if let changed = sparse["count"].int, changed > 0, changed <= count {
            let places = sparse["indices"]
            guard let numbers = read(places, count: changed, width: 1, isNormalized: false, type: places["componentType"].int),
                  let new = read(sparse["values"], count: changed, width: width, isNormalized: isNormalized, type: accessor["componentType"].int) else { return nil }
            for (slot, number) in numbers.enumerated() where number >= 0 && number < Float(count) {
                for part in 0..<width { values[Int(number) * width + part] = new[slot * width + part] }
            }
        }
        return (values, width)
    }

    private func read(_ source: JSONValue, count: Int, width: Int, isNormalized: Bool, type: Int?) -> [Float]? {
        guard let index = source["bufferView"].int, let bytes = view(index), let size = [5120: 1, 5121: 1, 5122: 2, 5123: 2, 5125: 4, 5126: 4][type ?? 0] else { return nil }
        let start = source["byteOffset"].int ?? 0, given = json["bufferViews"][index]["byteStride"].int ?? 0
        let step = given > 0 ? given : size * width
        guard count > 0 else { return [] }
        guard start >= 0, start <= bytes.count, step < 1 << 20, (count - 1) * step + size * width <= bytes.count - start else { return nil }
        return [Float](unsafeUninitializedCapacity: count * width) { values, filled in
            bytes.withUnsafeBytes { bytes in
                func fill<Number>(_ type: Number.Type, _ convert: (Number) -> Float) {
                    for item in 0..<count {
                        for part in 0..<width {
                            values[item * width + part] = convert(bytes.loadUnaligned(fromByteOffset: start + item * step + part * size, as: type))
                        }
                    }
                }
                switch type {
                case 5120: fill(Int8.self) { isNormalized ? max(Float($0) / 127, -1) : Float($0) }
                case 5121: fill(UInt8.self) { isNormalized ? Float($0) / 255 : Float($0) }
                case 5122: fill(Int16.self) { isNormalized ? max(Float($0) / 32767, -1) : Float($0) }
                case 5123: fill(UInt16.self) { isNormalized ? Float($0) / 65535 : Float($0) }
                case 5125: fill(UInt32.self) { Float($0) }
                default: fill(Float.self) { $0 }
                }
            }
            filled = count * width
        }
    }

    private func vectors(_ index: Int?) -> [SIMD3<Float>]? {
        guard let (values, width) = numbers(index), width == 3 else { return nil }
        return (0..<values.count / 3).map { SIMD3(values[$0 * 3], values[$0 * 3 + 1], values[$0 * 3 + 2]) }
    }

    /// Fills up what has fewer than four numbers.
    private func wide(_ index: Int?, last: Float = 0) -> [SIMD4<Float>]? {
        guard let (values, width) = numbers(index), width <= 4 else { return nil }
        return (0..<values.count / width).map { item in
            var result = SIMD4<Float>(0, 0, 0, last)
            for part in 0..<width { result[part] = values[item * width + part] }
            return result
        }
    }

    private func matrices(_ index: Int?) -> [simd_float4x4]? {
        guard let (values, width) = numbers(index), width == 16 else { return nil }
        return (0..<values.count / 16).map { simd_float4x4(Array(values[$0 * 16..<$0 * 16 + 16])) }
    }

    // MARK: Nodes

    private mutating func readScene() throws {
        scene.isFromHere = json["asset"]["generator"].text == GLTF.Asset().generator
        scene.materials = json["materials"].list.map(material)
        scene.pictures = json["images"].list.map(picture)
        let all = json["nodes"].count, children = Set(json["nodes"].list.flatMap { $0["children"].list.compactMap(\.int) })
        let free = (0..<all).filter { !children.contains($0) }
        var shown = json["scenes"][json["scene"].int ?? 0]["nodes"].list.compactMap(\.int)
        if shown.isEmpty { shown = free }
        try addNodes(shown, showsMeshes: true)
        // Another scene is better than nothing.
        if scene.parts.isEmpty { try addNodes(free.filter { nodes[$0] == nil }, showsMeshes: true) }
        // Bones may lie outside of what is shown.
        try addNodes(free, showsMeshes: false)
        addSkins()
        scene.motions = json["animations"].list.enumerated().map(motion)
    }

    /// The skin of every part that has one.
    private var skins: [Int: Int] = [:]

    /// Goes down from some nodes to everything below. No node comes twice, not even in a file where they go around in circles.
    private mutating func addNodes(_ roots: [Int], showsMeshes: Bool) throws {
        var pending = roots.reversed().map { (node: $0, parent: Int?.none, depth: 0) }
        while let (index, parent, depth) = pending.popLast() {
            let source = json["nodes"][index]
            guard source.exists, nodes[index] == nil, depth < ImportScene.deepestNode else { continue }
            let number = scene.nodes.count
            nodes[index] = number
            scene.nodes.append(ImportScene.Node(name: source["name"].text ?? "", parent: parent, place: Self.place(of: source), isObject: source["extras"]["kind"].text == "object"))
            pending += source["children"].list.compactMap(\.int).reversed().map { ($0, number, depth + 1) }
            guard showsMeshes, let mesh = source["mesh"].int else { continue }
            var part = try part(mesh)
            part.node = number
            if let name = source["name"].text, !name.isEmpty { part.name = name }
            // This app leaves a note, whatever the name is.
            let note = source["extras"]["collision"].text
            if note == "convex" || note == "mesh" { part.collider = ImportCollider(isConvex: note == "convex") }
            if let skin = source["skin"].int, part.skin != nil, !part.polygons.isEmpty { skins[scene.parts.count] = skin } else { part.skin = nil }
            try scene.add(part)
        }
    }

    private static func pose(of node: JSONValue) -> Pose {
        let rotation = node["rotation"].floats(4).map { simd_quatf(vector: SIMD4($0)) }
        return Pose(
            translation: node["translation"].floats(3).map { SIMD3($0) } ?? .zero, rotation: rotation.flatMap(\.usable) ?? Pose.rest.rotation,
            scale: node["scale"].floats(3).map { SIMD3($0) } ?? .one)
    }

    private static func place(of node: JSONValue) -> simd_float4x4 {
        node["matrix"].floats(16).map { simd_float4x4($0) } ?? simd_float4x4(pose(of: node))
    }

    // MARK: Meshes

    private mutating func part(_ index: Int) throws -> ImportScene.Part {
        if let known = meshes[index] { return known }
        let mesh = json["meshes"][index]
        var part = ImportScene.Part(name: mesh["name"].text ?? "")
        for primitive in mesh["primitives"].list { try add(primitive, to: &part) }
        meshes[index] = part
        return part
    }

    private func add(_ primitive: JSONValue, to part: inout ImportScene.Part) throws {
        let mode = primitive["mode"].int ?? 4, attributes = primitive["attributes"]
        // The others are points and lines.
        guard (4...6).contains(mode) else { return }
        guard let points = vectors(attributes["POSITION"].int) else {
            if primitive["extensions"]["KHR_draco_mesh_compression"].exists { throw ImportError.compressed }
            return
        }
        let order: [Int32]
        if primitive["indices"].exists {
            guard let numbers = numbers(primitive["indices"].int)?.values else { return }
            order = numbers.map { Int32(exactly: $0) ?? -1 }
        } else {
            order = (0..<Int32(points.count)).map { $0 }
        }
        if order.count / 3 > ImportScene.largestModel { throw ImportError.tooLarge }

        let material = primitive["material"].int.flatMap { scene.materials.indices.contains($0) ? $0 : nil } ?? -1
        let texture = Self.baseTexture(of: json["materials"][material < 0 ? nil : material])
        let turned = texture["extensions"]["KHR_texture_transform"], set = turned["texCoord"].int ?? texture["texCoord"].int ?? 0
        let uvs = wide(attributes["TEXCOORD_\(set)"].int).map { uvs in uvs.map(Self.transform(turned)) }
        let colors = wide(attributes["COLOR_0"].int, last: 1)?.map { RGBA(light: $0) }
        let normals = vectors(attributes["NORMAL"].int) ?? []

        let first = Int32(part.points.count)
        func corner(_ point: Int32) -> ImportScene.Corner? {
            let index = Int(point)
            guard points.indices.contains(index) else { return nil }
            var corner = ImportScene.Corner(point: first + point)
            if let uvs, index < uvs.count { corner.uv = uvs[index] }
            if let colors, index < colors.count { corner.color = colors[index] }
            return corner
        }
        func add(_ corners: [Int32]) {
            let known = corners.compactMap(corner)
            guard known.count == corners.count else { return }
            part.add(known, material: material, normals: corners.compactMap { Int($0) < normals.count ? normals[Int($0)] : nil })
        }
        switch mode {
        case 5: for index in order.indices.dropLast(2) { add([order[index], order[index + 1 + index % 2], order[index + 2 - index % 2]]) }
        case 6: for index in order.indices.dropFirst().dropLast() { add([order[0], order[index], order[index + 1]]) }
        default: Self.polygons(of: order, points: points, normals: normals).forEach(add)
        }
        addInfluences(attributes, to: &part, count: points.count)
        part.points += points
    }

    /// Puts quads together again. There are only triangles in these files, but the two halves of a quad usually follow each
    /// other, and share four points that nothing else uses.
    private static func polygons(of order: [Int32], points: [SIMD3<Float>], normals: [SIMD3<Float>]) -> [[Int32]] {
        var uses = [Int](repeating: 0, count: points.count), result: [[Int32]] = [], place = 0
        for point in order where points.indices.contains(Int(point)) { uses[Int(point)] += 1 }
        func isOwn(_ point: Int32, _ count: Int) -> Bool { points.indices.contains(Int(point)) && uses[Int(point)] == count }
        func quad(_ a: ArraySlice<Int32>, _ b: ArraySlice<Int32>) -> [Int32]? {
            guard let first = a.first(where: { isOwn($0, 1) }), let last = b.first(where: { isOwn($0, 1) }) else { return nil }
            // Both begin behind the corner that only one of them has.
            func rest(_ list: ArraySlice<Int32>, _ corner: Int32) -> [Int32] {
                let place = list.firstIndex(of: corner)! - list.startIndex
                return (1...2).map { list[list.startIndex + (place + $0) % 3] }
            }
            let one = rest(a, first), two = rest(b, last)
            guard one[0] == two[1], one[1] == two[0], one[0] != one[1], one.allSatisfy({ isOwn($0, 2) }) else { return nil }
            let corners = [one[1], first, one[0], last], p = corners.map { points[Int($0)] }
            let isEven = normals.count == points.count && corners.allSatisfy { simd_distance_squared(normals[Int($0)], normals[Int(first)]) < 1e-6 }
            let across = cross(p[2] - p[0], p[3] - p[1]), halves = [cross(p[1] - p[0], p[2] - p[0]), cross(p[2] - p[0], p[3] - p[0])].map(\.normalizedOrZero)
            guard isEven || dot(halves[0], halves[1]) > 0.9995 else { return nil }
            // Something with a dent stays in two halves.
            return (0..<4).allSatisfy { dot(cross(p[($0 + 1) % 4] - p[$0], p[($0 + 2) % 4] - p[($0 + 1) % 4]), across) > 0 } ? corners : nil
        }
        while place + 2 < order.count {
            if place + 5 < order.count, let quad = quad(order[place..<place + 3], order[place + 3..<place + 6]) {
                result.append(quad)
                place += 6
            } else {
                result.append(Array(order[place..<place + 3]))
                place += 3
            }
        }
        return result
    }

    /// Every point of a part has some or none of them does.
    private func addInfluences(_ attributes: JSONValue, to part: inout ImportScene.Part, count: Int) {
        let lists = (0..<2).compactMap { set -> (joints: [SIMD4<Float>], weights: [SIMD4<Float>])? in
            guard let joints = wide(attributes["JOINTS_\(set)"].int), let weights = wide(attributes["WEIGHTS_\(set)"].int),
                  joints.count >= count, weights.count >= count else { return nil }
            return (joints, weights)
        }
        guard !lists.isEmpty || part.skin != nil else { return }
        if part.skin == nil {
            let empty = [ImportScene.Influence](repeating: ImportScene.Influence(), count: part.points.count)
            part.skin = ImportScene.Skin(joints: [], inverses: [], influences: empty)
        }
        part.skin!.influences += (0..<count).map { point in
            ImportScene.Influence(lists.flatMap { list in (0..<4).map { (joint: Int(exactly: list.joints[point][$0]) ?? -1, weight: list.weights[point][$0]) } })
        }
    }

    // MARK: Skins

    private mutating func addSkins() {
        for (part, index) in skins {
            let skin = json["skins"][index], joints = skin["joints"].list.map { $0.int.flatMap { nodes[$0] } }
            let inverses = matrices(skin["inverseBindMatrices"].int) ?? []
            scene.updateSkin(of: part) { result in
                // A joint that is not there moves nothing.
                let known = joints.indices.filter { joints[$0] != nil }, places = Dictionary(uniqueKeysWithValues: known.enumerated().map { ($1, $0) })
                result.joints = known.map { joints[$0]! }
                result.inverses = known.map { $0 < inverses.count ? inverses[$0] : .identity }
                for point in result.influences.indices {
                    let old = result.influences[point]
                    result.influences[point] = ImportScene.Influence((0..<4).compactMap { slot in places[Int(old.joints[slot])].map { (joint: $0, weight: old.weights[slot]) } })
                }
            }
        }
    }

    // MARK: Looks

    private static func baseTexture(of material: JSONValue) -> JSONValue {
        let old = material["extensions"]["KHR_materials_pbrSpecularGlossiness"]["diffuseTexture"]
        return old.exists ? old : material["pbrMetallicRoughness"]["baseColorTexture"]
    }

    private func material(_ source: JSONValue) -> ImportScene.Material {
        var result = ImportScene.Material(name: source["name"].text ?? "")
        let old = source["extensions"]["KHR_materials_pbrSpecularGlossiness"], surface = source["pbrMetallicRoughness"]
        let color = old.exists ? old["diffuseFactor"] : surface["baseColorFactor"], texture = Self.baseTexture(of: source)
        if let color = color.floats(4) { result.color = RGBA(light: SIMD4(color)) }
        if let (picture, sampler) = self.texture(texture["index"].int) {
            result.picture = picture
            result.isSharp = sampler["magFilter"].int == 9728
            func wrap(_ value: Int?) -> ImportScene.Material.Wrap { value == 33071 ? .stays : value == 33648 ? .mirrors : .repeats }
            (result.across, result.down) = (wrap(sampler["wrapS"].int), wrap(sampler["wrapT"].int))
        }
        switch source["alphaMode"].text {
        case "MASK": result.alpha = .cutout(Float(source["alphaCutoff"].number ?? 0.5))
        case "BLEND": result.alpha = .clear
        default: result.color.a = 255
        }
        if let light = source["emissiveFactor"].floats(3) {
            let strength = Float(source["extensions"]["KHR_materials_emissive_strength"]["emissiveStrength"].number ?? 1)
            result.light = RGBA(light: SIMD4(light[0], light[1], light[2], 0) * strength + SIMD4(0, 0, 0, 1))
            // A second texture only fits when it lies on the surface the same way.
            let other = source["emissiveTexture"], isSame = (other["texCoord"].int ?? 0) == (texture["texCoord"].int ?? 0) || !texture.exists
            if other.exists, let (picture, _) = self.texture(other["index"].int) {
                if isSame { result.lightPicture = picture } else { result.light = .black }
            }
        }
        return result
    }

    private func texture(_ index: Int?) -> (picture: Int, sampler: JSONValue)? {
        let texture = json["textures"][index]
        let source = texture["extensions"]["EXT_texture_webp"]["source"].int ?? texture["extensions"]["EXT_texture_avif"]["source"].int ?? texture["source"].int
        guard let source, source >= 0, source < json["images"].count else { return nil }
        return (source, json["samplers"][texture["sampler"].int])
    }

    private func picture(_ source: JSONValue) -> ImportScene.Picture {
        let path = source["uri"].text ?? "", isInside = path.hasPrefix("data:")
        let data = source["bufferView"].int.flatMap(view) ?? Self.content(of: path) ?? files.data(path)
        let name = source["name"].text ?? (isInside ? "" : (ImportFiles.name(of: path) as NSString).deletingPathExtension)
        return ImportScene.Picture(name: name, data: data ?? Data(), file: isInside || path.isEmpty ? nil : ImportFiles.name(of: path))
    }

    private static func transform(_ source: JSONValue) -> (SIMD4<Float>) -> SIMD2<Float> {
        let offset = source["offset"].floats(2).map { SIMD2($0) } ?? .zero, scale = source["scale"].floats(2).map { SIMD2($0) } ?? .one
        let angle = Float(source["rotation"].number ?? 0), turn = SIMD2(cos(angle), sin(angle))
        return { uv in
            let scaled = SIMD2(uv.x, uv.y) * scale
            return offset + SIMD2(turn.x * scaled.x + turn.y * scaled.y, turn.x * scaled.y - turn.y * scaled.x)
        }
    }

    // MARK: Motion

    private func motion(_ index: Int, _ source: JSONValue) -> ImportScene.Motion {
        let note = source["extras"]
        var result = ImportScene.Motion(name: source["name"].text ?? "", loops: note["loop"].exists ? note["loop"].isTrue : nil, rate: note["frameRate"].number)
        var curves: [Int: [String: ImportCurve]] = [:]
        for channel in source["channels"].list {
            guard let node = channel["target"]["node"].int, let path = channel["target"]["path"].text, let curve = curve(source["samplers"][channel["sampler"].int]) else { continue }
            curves[node, default: [:]][path] = curve
        }
        for (node, curves) in curves {
            guard let place = nodes[node] else { continue }
            let rest = Self.pose(of: json["nodes"][node])
            result.tracks[place] = ImportScene.Track(rest: rest, translation: curves["translation"], rotation: curves["rotation"], scale: curves["scale"])
        }
        return result
    }

    private func curve(_ sampler: JSONValue) -> ImportCurve? {
        guard let times = numbers(sampler["input"].int)?.values.map(Double.init), let values = wide(sampler["output"].int) else { return nil }
        let kind: ImportCurve.Kind = switch sampler["interpolation"].text {
        case "STEP": .steps
        case "CUBICSPLINE": .splines
        default: .lines
        }
        return ImportCurve(times: times, values: values, kind: kind)
    }
}
