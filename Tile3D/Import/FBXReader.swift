import Foundation
import simd

/// Reads what an FBX file says about models, their looks, their bones and how they move.
nonisolated struct FBXReader {
    private struct Link {
        var id: Int64
        /// The property that is connected. Nil when whole objects are.
        var property: String?
    }

    private let root: FBXRecord
    private let files: ImportFiles
    private var objects: [Int64: FBXRecord] = [:]
    /// The order in which objects come in the file.
    private var order: [Int64] = []
    /// What hangs from every object.
    private var links: [Int64: [Link]] = [:]
    /// Values that a file leaves out because most of its objects share them.
    private var defaults: [String: FBXRecord] = [:]
    /// Blender writes amounts of light, while everybody else writes colors.
    private let isFromBlender: Bool

    private var scene = ImportScene()
    private var nodes: [Int64: Int] = [:]
    private var materials: [Int64: Int] = [:]
    private var pictures: [Int64: Int] = [:]

    static func read(_ data: Data, files: ImportFiles) throws -> ImportScene {
        var reader = FBXReader(try FBXRecord.read(data), files: files)
        try reader.readScene()
        return reader.scene
    }

    private init(_ root: FBXRecord, files: ImportFiles) {
        (self.root, self.files) = (root, files)
        let creator = [root["Creator"]?.text(0), root["FBXHeaderExtension"]?["Creator"]?.text(0)].compactMap(\.self).joined()
        isFromBlender = creator.contains("Blender")
        scene.isFromHere = creator.contains(GLTF.Asset().generator)
        scene.sharesPoints = true
        for object in root["Objects"]?.children ?? [] {
            guard let id = object.integer(0), objects[id] == nil else { continue }
            objects[id] = object
            order.append(id)
        }
        for link in root["Connections"]?.children ?? [] {
            guard let child = link.integer(1), let parent = link.integer(2) else { continue }
            links[parent, default: []].append(Link(id: child, property: link.text(0) == "OO" ? nil : link.text(3)))
        }
        for type in root["Definitions"]?.children ?? [] {
            if let name = type.text(0), let template = type["PropertyTemplate"] { defaults[name] = template }
        }
    }

    // MARK: Objects

    /// Everything of a kind that hangs from an object.
    private func children(of id: Int64, _ kind: String) -> [(id: Int64, object: FBXRecord, property: String?)] {
        (links[id] ?? []).compactMap { link in objects[link.id].flatMap { $0.name == kind ? (link.id, $0, link.property) : nil } }
    }

    /// Binary files write "Name, zero, one, Kind", and text files "Kind::Name".
    private static func name(of object: FBXRecord) -> String {
        let text = object.text(1) ?? ""
        if let end = text.firstIndex(of: "\0") { return String(text[..<end]) }
        return text.range(of: "::").map { String(text[$0.upperBound...]) } ?? text
    }

    private func property(_ name: String, of object: FBXRecord) -> [Double]? {
        for source in [object, defaults[object.name]] {
            let entry = source?["Properties70"]?.children.first { $0.text(0) == name }
            if let entry, entry.values.count > 4 { return (4..<entry.values.count).compactMap(entry.number) }
        }
        return nil
    }

    private func vector(_ name: String, of object: FBXRecord, _ standard: SIMD3<Float> = .zero) -> SIMD3<Float> {
        guard let values = property(name, of: object), values.count >= 3 else { return standard }
        let result = SIMD3(Float(values[0]), Float(values[1]), Float(values[2]))
        return result.isFinite ? result : standard
    }

    private func number(_ name: String, of object: FBXRecord) -> Double? { property(name, of: object)?.first }
    private func whole(_ name: String, of object: FBXRecord) -> Int? { number(name, of: object).flatMap { Int(exactly: $0.rounded()) } }

    // MARK: Scene

    private mutating func readScene() throws {
        readSpace()
        // Everything hangs from zero. No model comes twice, not even in a file where they go around in circles.
        var pending = [(id: Int64(0), parent: Int?.none, depth: 0)]
        while let (id, parent, depth) = pending.popLast() {
            guard depth < ImportScene.deepestNode else { continue }
            var number = parent
            if id != 0, let object = objects[id] {
                guard nodes[id] == nil else { continue }
                number = scene.nodes.count
                nodes[id] = number
                let kind = object["Properties70"]?.children.first { $0.text(0) == "Kind" }?.text(4)
                scene.nodes.append(ImportScene.Node(name: Self.name(of: object), parent: parent, place: Placement(object, self).matrix, isObject: kind == "object"))
            }
            pending += children(of: id, "Model").reversed().map { ($0.id, number, depth + 1) }
        }
        for (id, node) in nodes.sorted(by: { $0.value < $1.value }) {
            guard let object = objects[id], number("Show", of: object) != 0, number("Visibility", of: object) != 0 else { continue }
            for (geometry, shape, _) in children(of: id, "Geometry") where shape.text(2) == "Mesh" { try add(geometry, shape, of: id, object, node: node) }
        }
        let rate = frameRate, owners = owners
        for id in order where objects[id]?.name == "AnimationStack" { scene.motions.append(motion(id, objects[id]!, owners: owners, rate: rate)) }
    }

    /// Finds out which way is up, and how long a unit is.
    private mutating func readSpace() {
        guard let settings = root["GlobalSettings"] else { return }
        func axis(_ name: String, _ standard: Int) -> SIMD3<Float> {
            var result = SIMD3<Float>.zero
            result[min(max(whole("\(name)Axis", of: settings) ?? standard, 0), 2)] = (number("\(name)AxisSign", of: settings) ?? 1) < 0 ? -1 : 1
            return result
        }
        let right = axis("Coord", 0), up = axis("Up", 1), front = axis("Front", 2)
        // Files count in centimeters.
        let unit = Float(number("UnitScaleFactor", of: settings) ?? 1) / 100, size = unit.isFinite && unit > 0 ? unit : 0.01
        let turn = simd_float3x3(rows: [right, up, front]), isWhole = abs(turn.determinant) > 0.5
        let axes = isWhole ? turn : simd_float3x3(1)
        scene.space = simd_float4x4(SIMD4(axes[0], 0), SIMD4(axes[1], 0), SIMD4(axes[2], 0), SIMD4(0, 0, 0, 1)) * simd_float4x4(scale: SIMD3(repeating: size))
    }

    private var frameRate: Double? {
        guard let settings = root["GlobalSettings"], let mode = whole("TimeMode", of: settings) else { return nil }
        if mode == 14 { return number("CustomFrameRate", of: settings).flatMap { $0 >= 1 && $0 <= 1000 ? $0 : nil } }
        return [1: 120, 2: 100, 3: 60, 4: 50, 5: 48, 6: 30, 7: 30, 8: 30, 9: 30, 10: 25, 11: 24, 13: 24][mode]
    }

    // MARK: Places

    /// Everything that decides where a model is inside of its parent.
    private struct Placement {
        var translation: SIMD3<Float>
        /// In degrees.
        var rotation: SIMD3<Float>
        var scale: SIMD3<Float>
        /// The axes in the order in which they turn.
        private var axes = [0, 1, 2]
        private var before = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
        private var after = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
        private let turnOffset: SIMD3<Float>
        private let turnPivot: SIMD3<Float>
        private let scaleOffset: SIMD3<Float>
        private let scalePivot: SIMD3<Float>

        init(_ model: FBXRecord, _ reader: FBXReader) {
            translation = reader.vector("Lcl Translation", of: model)
            rotation = reader.vector("Lcl Rotation", of: model)
            scale = reader.vector("Lcl Scaling", of: model, .one)
            (turnOffset, turnPivot) = (reader.vector("RotationOffset", of: model), reader.vector("RotationPivot", of: model))
            (scaleOffset, scalePivot) = (reader.vector("ScalingOffset", of: model), reader.vector("ScalingPivot", of: model))
            guard reader.number("RotationActive", of: model) == 1 else { return }
            before = Self.turn(reader.vector("PreRotation", of: model), [0, 1, 2])
            after = Self.turn(reader.vector("PostRotation", of: model), [0, 1, 2]).inverse
            let orders = [[0, 1, 2], [0, 2, 1], [1, 2, 0], [1, 0, 2], [2, 0, 1], [2, 1, 0]], order = reader.whole("RotationOrder", of: model) ?? 0
            if orders.indices.contains(order) { axes = orders[order] }
        }

        static func turn(_ degrees: SIMD3<Float>, _ axes: [Int]) -> simd_quatf {
            axes.reduce(simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)) { result, axis in
                var way = SIMD3<Float>.zero
                way[axis] = 1
                return simd_quatf(angle: degrees[axis] * .pi / 180, axis: way) * result
            }
        }

        var matrix: simd_float4x4 {
            simd_float4x4(translation: translation + turnOffset + turnPivot, rotation: before * Self.turn(rotation, axes) * after)
                * simd_float4x4(translation: scaleOffset + scalePivot - turnPivot, rotation: simd_quatf(ix: 0, iy: 0, iz: 0, r: 1), scale: scale)
                * simd_float4x4(translation: -scalePivot)
        }
    }

    // MARK: Shapes

    /// A list of values that belong to corners, points or whole polygons.
    private struct Layer {
        private let values: [Double]
        private let indices: [Double]?
        private let mapping: String
        private let width: Int

        init?(_ layer: FBXRecord?, _ name: String, _ indexNames: [String], width: Int) {
            guard let layer, let values = layer[name]?.numbers, values.count >= width else { return nil }
            (self.values, self.width) = (values, width)
            mapping = layer["MappingInformationType"]?.text(0) ?? "ByPolygonVertex"
            indices = layer["ReferenceInformationType"]?.text(0) == "Direct" ? nil : indexNames.lazy.compactMap { layer[$0]?.numbers }.first
        }

        func value(corner: Int, point: Int, polygon: Int) -> ArraySlice<Double>? {
            let place = switch mapping {
            case "ByVertice", "ByVertex": point
            case "ByPolygon": polygon
            case "AllSame": 0
            default: corner
            }
            var index = place
            if let indices {
                guard indices.indices.contains(place), let known = Int(exactly: indices[place]) else { return nil }
                index = known
            }
            guard index >= 0, index < values.count / width else { return nil }
            return values[index * width..<index * width + width]
        }
    }

    private mutating func add(_ id: Int64, _ shape: FBXRecord, of modelID: Int64, _ model: FBXRecord, node: Int) throws {
        guard let numbers = shape["Vertices"]?.numbers, let order = shape["PolygonVertexIndex"]?.numbers else { return }
        if order.count > ImportScene.largestModel * 6 { throw ImportError.tooLarge }
        // Some apps move the shape once more, without its children.
        let own = simd_float4x4(
            translation: vector("GeometricTranslation", of: model), rotation: Placement.turn(vector("GeometricRotation", of: model), [0, 1, 2]), scale: vector("GeometricScaling", of: model, .one))
        var part = ImportScene.Part(name: scene.nodes[node].name, node: node)
        part.points = (0..<numbers.count / 3).map { own.transform(point: SIMD3(Float(numbers[$0 * 3]), Float(numbers[$0 * 3 + 1]), Float(numbers[$0 * 3 + 2]))) }

        let looks = children(of: modelID, "Material").map { look(of: $0.id, $0.object) }
        let wanted = looks.lazy.compactMap(\.uvSet).first, sheets = shape.children.filter { $0.name == "LayerElementUV" }
        let uvs = Layer(sheets.first { $0["Name"]?.text(0) == wanted } ?? sheets.first, "UV", ["UVIndex"], width: 2)
        let slots = Layer(shape["LayerElementMaterial"], "Materials", [], width: 1)
        var colors = Layer(shape["LayerElementColor"], "Colors", ["ColorIndex"], width: 4)
        // Apps that know no colors write black.
        if shape["LayerElementColor"]?["Colors"]?.numbers.enumerated().allSatisfy({ $0.offset % 4 == 3 || $0.element == 0 }) == true { colors = nil }

        let directions = Layer(shape["LayerElementNormal"], "Normals", ["NormalsIndex", "NormalIndex"], width: 3)

        var corners: [ImportScene.Corner] = [], normals: [SIMD3<Float>] = [], polygon = 0
        for (place, number) in order.enumerated() {
            guard let number = Int32(exactly: number) else { continue }
            // The last corner of a polygon has its bits turned around.
            let point = number < 0 ? ~number : number
            var corner = ImportScene.Corner(point: point)
            let slot = slots?.value(corner: place, point: Int(point), polygon: polygon)?.first.flatMap { Int(exactly: $0) } ?? 0
            let look = looks.indices.contains(slot) ? looks[slot] : nil
            if let uv = uvs?.value(corner: place, point: Int(point), polygon: polygon) {
                // The origin is at the bottom left there.
                let place = SIMD2(Float(uv[uv.startIndex]), Float(uv[uv.startIndex + 1])) * (look?.scale ?? .one) + (look?.offset ?? .zero)
                corner.uv = SIMD2(place.x, 1 - place.y)
            }
            if let color = colors?.value(corner: place, point: Int(point), polygon: polygon) {
                corner.color = RGBA(shown: SIMD4(Float(color[color.startIndex]), Float(color[color.startIndex + 1]), Float(color[color.startIndex + 2]), 1))
            }
            corners.append(corner)
            if let normal = directions?.value(corner: place, point: Int(point), polygon: polygon) {
                normals.append(SIMD3(Float(normal[normal.startIndex]), Float(normal[normal.startIndex + 1]), Float(normal[normal.startIndex + 2])))
            }
            guard number < 0 else { continue }
            part.add(corners, material: look?.material ?? -1, normals: normals)
            corners.removeAll(keepingCapacity: true)
            normals.removeAll(keepingCapacity: true)
            polygon += 1
        }
        addSkin(of: id, to: &part)
        try scene.add(part)
    }

    private func addSkin(of shape: Int64, to part: inout ImportScene.Part) {
        var skin = ImportScene.Skin(joints: [], inverses: [], influences: []), all = [[(joint: Int, weight: Float)]](repeating: [], count: part.points.count)
        for deformer in children(of: shape, "Deformer") {
            for cluster in children(of: deformer.id, "Deformer") {
                guard let bone = children(of: cluster.id, "Model").first.flatMap({ nodes[$0.id] }), let indices = cluster.object["Indexes"]?.numbers,
                      let weights = cluster.object["Weights"]?.numbers, let place = cluster.object["Transform"]?.numbers, place.count == 16 else { continue }
                for (index, weight) in zip(indices, weights) {
                    if let index = Int(exactly: index), all.indices.contains(index) { all[index].append((skin.joints.count, Float(weight))) }
                }
                skin.joints.append(bone)
                skin.inverses.append(simd_float4x4(place.map(Float.init)))
            }
        }
        guard !skin.joints.isEmpty else { return }
        skin.influences = all.map { ImportScene.Influence($0) }
        part.skin = skin
    }

    // MARK: Looks

    private struct Look {
        var material: Int
        var scale = SIMD2<Float>.one
        var offset = SIMD2<Float>.zero
        var uvSet: String?
    }

    private mutating func look(of id: Int64, _ object: FBXRecord) -> Look {
        let textures = children(of: id, "Texture") + children(of: id, "LayeredTexture").flatMap { layered in
            children(of: layered.id, "Texture").map { ($0.id, $0.object, layered.property) }
        }
        func texture(_ names: [String]) -> (id: Int64, object: FBXRecord)? {
            textures.first { texture in names.contains { texture.property?.lowercased().replacing("_", with: "").contains($0) ?? false } }.map { ($0.id, $0.object) }
        }
        let base = texture(["diffusecolor", "basecolor", "texcolor", "albedo"])
        var look = Look(material: materials[id] ?? scene.materials.count)
        if let base {
            func pair(_ name: String, _ record: String, _ standard: Float) -> SIMD2<Float> {
                let values = property(name, of: base.object) ?? base.object[record]?.numbers ?? []
                let result = values.count > 1 ? SIMD2(Float(values[0]), Float(values[1])) : SIMD2(repeating: standard)
                return result.x.isFinite && result.y.isFinite ? result : SIMD2(repeating: standard)
            }
            (look.scale, look.offset) = (pair("Scaling", "ModelUVScaling", 1), pair("Translation", "ModelUVTranslation", 0))
            look.uvSet = base.object["Properties70"]?.children.first { $0.text(0) == "UVSet" }?.text(4)
        }
        guard materials[id] == nil else { return look }
        materials[id] = look.material

        func color(_ name: String, _ factor: String) -> RGBA {
            let color = vector(name, of: object, name == "EmissiveColor" ? .zero : SIMD3(repeating: 0.8)) * Float(number(factor, of: object) ?? 1)
            return isFromBlender ? RGBA(light: SIMD4(color, 1)) : RGBA(shown: SIMD4(color, 1))
        }
        var material = ImportScene.Material(name: Self.name(of: object), color: color("DiffuseColor", "DiffuseFactor"), alpha: .unknown, light: color("EmissiveColor", "EmissiveFactor"))
        if let base, let picture = picture(base.id, base.object) {
            material.picture = picture
            // A picture takes the place of the color.
            material.color = .white
            func wrap(_ name: String) -> ImportScene.Material.Wrap { number(name, of: base.object) == 1 ? .stays : .repeats }
            (material.across, material.down) = (wrap("WrapModeU"), wrap("WrapModeV"))
        }
        if let light = texture(["emissi"]) {
            material.lightPicture = picture(light.id, light.object)
            if material.lightPicture != nil, material.light.brightest < 3 { material.light = .white }
        }
        // There are many ways to say this, and some files mean the opposite. Nobody makes a model that cannot be seen.
        var opacity = 1 - (number("TransparencyFactor", of: object) ?? 0)
        if opacity >= 1 || opacity <= 0 { opacity = number("Opacity", of: object) ?? 1 }
        if opacity > 0, opacity < 1 { material.color.a = UInt8(opacity * 255) }
        scene.materials.append(material)
        return look
    }

    /// The picture of a texture, from inside of the file or from beside it.
    private mutating func picture(_ id: Int64, _ texture: FBXRecord) -> Int? {
        let video = children(of: id, "Video").first, key = video?.id ?? id
        if let known = pictures[key] { return known }
        let content = video?.object["Content"], inside = content?.data(0) ?? content?.text(0).flatMap { Data(base64Encoded: $0, options: .ignoreUnknownCharacters) }
        let paths = [texture, video?.object].flatMap { [$0?["RelativeFilename"]?.text(0), $0?["FileName"]?.text(0), $0?["Filename"]?.text(0)] }.compactMap(\.self).filter { !$0.isEmpty }
        let data = inside.flatMap { $0.count > 16 ? $0 : nil } ?? paths.lazy.compactMap(files.data).first
        let name = paths.first.map { (ImportFiles.name(of: $0) as NSString).deletingPathExtension } ?? Self.name(of: texture)
        pictures[key] = scene.pictures.count
        scene.pictures.append(ImportScene.Picture(name: name, data: data ?? Data(), file: paths.first.map(ImportFiles.name)))
        return pictures[key]
    }

    // MARK: Motion

    /// Files count time in tiny steps.
    private static let ticks = 46_186_158_000.0

    /// How one number changes.
    private struct Curve {
        let times: [Double]
        private let values: [Double]
        /// How the curve goes on from every key, and how steeply it leaves this key and arrives at the next one.
        private let ways: [(flags: Int, leave: Double, arrive: Double)]

        init?(_ curve: FBXRecord) {
            guard let times = curve["KeyTime"]?.numbers, let values = curve["KeyValueFloat"]?.numbers, !times.isEmpty, times.count == values.count,
                  zip(times, times.dropFirst()).allSatisfy({ $0 < $1 }), times.allSatisfy({ abs($0) < 86_400 * FBXReader.ticks }) else { return nil }
            self.times = times.map { $0 / FBXReader.ticks }
            self.values = values.map { $0.isFinite ? $0 : 0 }
            let flags = curve["KeyAttrFlags"]?.numbers ?? [], slopes = curve["KeyAttrDataFloat"]?.numbers ?? [], counts = curve["KeyAttrRefCount"]?.numbers ?? []
            var ways: [(flags: Int, leave: Double, arrive: Double)] = []
            for (index, count) in counts.enumerated() where index < flags.count {
                let way = index * 4 + 1 < slopes.count ? (Int(exactly: flags[index]) ?? 4, slopes[index * 4], slopes[index * 4 + 1]) : (4, 0, 0)
                ways += repeatElement(way, count: min(max(Int(exactly: count) ?? 0, 0), times.count - ways.count))
            }
            while ways.count < times.count { ways.append((4, 0, 0)) }
            self.ways = ways
        }

        func isStepped(_ index: Int) -> Bool { ways[index].flags & 2 != 0 }
        var isStepped: Bool { times.indices.dropLast().allSatisfy(isStepped) }

        /// The number of the key at or before a moment.
        func index(at time: Double) -> Int {
            var low = 0, high = times.count
            while high - low > 1 {
                let middle = (low + high) / 2
                if times[middle] <= time + 1e-7 { low = middle } else { high = middle }
            }
            return low
        }

        /// Whether the way after a key is more than a straight line.
        func isCurved(after index: Int) -> Bool { index + 1 < times.count && ways[index].flags & 8 != 0 && (values[index] != values[index + 1] || ways[index].leave != 0) }

        func value(at time: Double) -> Double {
            let index = index(at: time)
            guard time > times[index], index + 1 < times.count else { return values[index] }
            let (flags, leave, arrive) = ways[index], length = times[index + 1] - times[index], a = values[index], b = values[index + 1]
            let t = min((time - times[index]) / length, 1)
            if flags & 2 != 0 { return t < 1 ? a : b }
            guard flags & 8 != 0, leave.isFinite, arrive.isFinite else { return a + (b - a) * t }
            let t2 = t * t, t3 = t2 * t
            return a * (2 * t3 - 3 * t2 + 1) + leave * length * (t3 - 2 * t2 + t) + b * (3 * t2 - 2 * t3) + arrive * length * (t3 - t2)
        }
    }

    /// The models that curves move, and what they change about them.
    private var owners: [Int64: (model: Int64, property: String)] {
        var result: [Int64: (model: Int64, property: String)] = [:]
        for (parent, links) in links where nodes[parent] != nil {
            for link in links { if let property = link.property { result[link.id] = (parent, property) } }
        }
        return result
    }

    private func motion(_ id: Int64, _ stack: FBXRecord, owners: [Int64: (model: Int64, property: String)], rate: Double?) -> ImportScene.Motion {
        var result = ImportScene.Motion(name: Self.name(of: stack), rate: rate)
        if let start = number("LocalStart", of: stack), let stop = number("LocalStop", of: stack), stop > start, abs(start) + abs(stop) < 86_400 * Self.ticks {
            result.range = start / Self.ticks...stop / Self.ticks
        }
        // More layers only add small corrections.
        guard let layer = children(of: id, "AnimationLayer").first else { return result }
        var curves: [Int64: [String: [Curve?]]] = [:]
        for node in children(of: layer.id, "AnimationCurveNode") {
            guard let (model, property) = owners[node.id] else { continue }
            let axes = children(of: node.id, "AnimationCurve")
            curves[model, default: [:]][property] = ["d|X", "d|Y", "d|Z"].map { axis in axes.first { $0.property == axis }.flatMap { Curve($0.object) } }
        }
        for (model, curves) in curves {
            guard let object = objects[model], let track = track(Placement(object, self), curves, rate: rate ?? 30) else { continue }
            result.tracks[nodes[model]!] = track
        }
        return result
    }

    /// Works out where a model is at every key, and in between where the way is no straight line.
    private func track(_ rest: Placement, _ curves: [String: [Curve?]], rate: Double) -> ImportScene.Track? {
        let all = curves.values.flatMap { $0.compactMap(\.self) }, turns = curves["Lcl Rotation"] ?? []
        let keys = Set(all.flatMap(\.times)).sorted(), isStepped = all.allSatisfy(\.isStepped)
        guard let first = keys.first, let last = keys.last else { return nil }
        var times = [first]
        for (time, next) in zip(keys, keys.dropFirst()) where !isStepped && next - time > 1e-6 && times.count < 100_000 {
            // Angles do not turn evenly, so larger turns need more keys.
            let isCurved = all.contains { $0.isCurved(after: $0.index(at: time)) } || turns.contains { $0.map { abs($0.value(at: next) - $0.value(at: time)) > 5 } ?? false }
            let steps = isCurved ? max(Int(min((next - time) * rate, 1000).rounded()), 1) : 1
            for step in 1..<max(steps, 1) { times.append(time + (next - time) * Double(step) / Double(steps)) }
            times.append(next)
        }
        if isStepped { times = keys }
        if times.last != last { times.append(last) }
        func pose(_ time: Double) -> Pose {
            var place = rest
            func change(_ name: String, _ value: inout SIMD3<Float>) {
                for (axis, curve) in (curves[name] ?? []).enumerated() { if let curve { value[axis] = Float(curve.value(at: time)) } }
            }
            change("Lcl Translation", &place.translation)
            change("Lcl Rotation", &place.rotation)
            change("Lcl Scaling", &place.scale)
            return Pose(taking: place.matrix)
        }
        let isKey = Set(keys)
        var poses = times.map(pose)
        if !isStepped, times.count > keys.count {
            // Around a single axis, angles turn evenly after all.
            var kept = [0], before = 0
            for index in times.indices.dropFirst() where isKey.contains(times[index]) {
                let between = before + 1..<index, isEven = between.allSatisfy { place in
                    let even = Pose.blend(poses[before], poses[index], Float((times[place] - times[before]) / (times[index] - times[before]))), real = poses[place]
                    return abs(dot(even.rotation.vector, real.rotation.vector)) > 1 - 1e-6 && simd_distance(even.translation, real.translation) < 1e-3 * max(simd_length(real.translation), 1)
                        && simd_distance(even.scale, real.scale) < 1e-3
                }
                kept += isEven ? [index] : Array(between) + [index]
                before = index
            }
            (times, poses) = (kept.map { times[$0] }, kept.map { poses[$0] })
        }
        let kind: ImportCurve.Kind = isStepped ? .steps : .lines
        return ImportScene.Track(
            rest: Pose(taking: rest.matrix), translation: ImportCurve(times: times, values: poses.map { SIMD4($0.translation, 0) }, kind: kind),
            rotation: ImportCurve(times: times, values: poses.map(\.rotation.vector), kind: kind), scale: ImportCurve(times: times, values: poses.map { SIMD4($0.scale, 0) }, kind: kind))
    }
}

nonisolated extension Pose {
    /// Takes a matrix apart. It has to come from moving, turning and scaling along the axes.
    init(taking matrix: simd_float4x4) {
        var scale = SIMD3(simd_length(matrix.columns.0), simd_length(matrix.columns.1), simd_length(matrix.columns.2)), axes = matrix.directions
        if simd_determinant(axes) < 0 { (scale.x, axes[0]) = (-scale.x, -axes[0]) }
        self.init(translation: matrix.translation, rotation: simd_quatf(axes).usable ?? Pose.rest.rotation, scale: scale)
    }
}
