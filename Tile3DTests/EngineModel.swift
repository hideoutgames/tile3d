import Foundation
import simd
@testable import Tile3D

/// A GLB file the way a game engine sees it. It knows nothing about tiles, only triangles and pictures.
struct EngineModel {
    struct Corner {
        var place: SIMD3<Float>
        /// From 0 to 1 across the picture.
        var uv: SIMD2<Float>
    }

    struct Triangle {
        var a, b, c: Corner
        var normal: SIMD3<Float>
        var material: Int
    }

    struct Material {
        var picture: Int
        /// Pixels that are clearer than this are left out.
        var cutoff: Float?
        var isDoubleSided: Bool
        var light: Int?
        /// How far the texture is away from where it starts, for every step of its animation.
        var steps: [SIMD2<Float>] = []
        var lightSteps: [SIMD2<Float>] = []
    }

    struct Problem: Error { var text: String }

    private(set) var triangles: [Triangle] = []
    private(set) var pictures: [EnginePicture] = []
    private(set) var materials: [Material] = []

    private typealias JSON = [String: Any]

    /// Reads a file at rest, where nothing is turned.
    init(_ data: Data) throws {
        func number(_ at: Int) -> Int { data.withUnsafeBytes { Int($0.loadUnaligned(fromByteOffset: at, as: UInt32.self)) } }
        guard data.count > 28, number(16) == 0x4E4F_534A else { throw Problem(text: "header") }
        let length = number(12), binary = Data(data[(28 + length)...])
        guard let json = try JSONSerialization.jsonObject(with: data[20..<20 + length]) as? JSON else { throw Problem(text: "text") }
        func list(_ key: String) -> [JSON] { json[key] as? [JSON] ?? [] }
        let views = list("bufferViews"), accessors = list("accessors"), nodes = list("nodes")
        func bytes(_ view: Int) -> Data {
            let start = views[view]["byteOffset"] as? Int ?? 0
            return Data(binary[start..<start + (views[view]["byteLength"] as! Int)])
        }
        func numbers(_ index: Int) -> [Float] {
            let content = bytes(accessors[index]["bufferView"] as! Int)
            return switch accessors[index]["componentType"] as! Int {
            case 5123: [UInt16](bytes: content).map(Float.init)
            case 5125: [UInt32](bytes: content).map(Float.init)
            default: [Float](bytes: content)
            }
        }
        func vector(_ node: JSON) -> SIMD3<Float> {
            let way = (node["translation"] as? [NSNumber])?.map(\.floatValue) ?? [0, 0, 0]
            return SIMD3(way[0], way[1], way[2])
        }

        pictures = try list("images").map { image in
            guard let picture = PixelImage(data: bytes(image["bufferView"] as! Int)) else { throw Problem(text: "picture") }
            return EnginePicture(picture)
        }
        func picture(_ texture: Any?) -> Int? { ((texture as? JSON)?["index"] as? Int).map { list("textures")[$0]["source"] as! Int } }
        materials = list("materials").map { material in
            let mode = material["alphaMode"] as? String
            return Material(
                picture: picture((material["pbrMetallicRoughness"] as? JSON)?["baseColorTexture"]) ?? -1, cutoff: mode == "MASK" ? 0.5 : mode == "BLEND" ? 0.02 : nil,
                isDoubleSided: material["doubleSided"] as? Bool ?? false, light: picture(material["emissiveTexture"]))
        }
        for animation in list("animations") {
            for channel in animation["channels"] as? [JSON] ?? [] {
                guard let target = channel["target"] as? JSON, target["path"] as? String == "pointer",
                      let pointer = ((target["extensions"] as? JSON)?["KHR_animation_pointer"] as? JSON)?["pointer"] as? String,
                      let sampler = (animation["samplers"] as? [JSON])?[channel["sampler"] as! Int] else { continue }
                let words = pointer.split(separator: "/"), values = numbers(sampler["output"] as! Int)
                let steps = stride(from: 0, to: values.count, by: 2).map { SIMD2(values[$0], values[$0 + 1]) }
                if words[2] == "emissiveTexture" { materials[Int(words[1])!].lightSteps = steps } else { materials[Int(words[1])!].steps = steps }
            }
        }

        var places = [SIMD3<Float>](repeating: .zero, count: nodes.count)
        func place(_ node: Int, _ parent: SIMD3<Float>) {
            places[node] = parent + vector(nodes[node])
            for child in nodes[node]["children"] as? [Int] ?? [] { place(child, places[node]) }
        }
        for root in list("scenes")[0]["nodes"] as! [Int] { place(root, .zero) }
        for (index, node) in nodes.enumerated() {
            guard let mesh = node["mesh"] as? Int else { continue }
            let skin = (node["skin"] as? Int).map { list("skins")[$0] }, joints = skin?["joints"] as? [Int] ?? []
            let back = (skin?["inverseBindMatrices"] as? Int).map(numbers) ?? []
            for primitive in list("meshes")[mesh]["primitives"] as! [JSON] {
                // Shapes that things bump into have no picture.
                guard let material = primitive["material"] as? Int, materials[material].picture >= 0 else { continue }
                let attributes = primitive["attributes"] as! [String: Int], points = numbers(attributes["POSITION"]!), directions = numbers(attributes["NORMAL"]!), uvs = numbers(attributes["TEXCOORD_0"]!)
                let holds = attributes["JOINTS_0"].map(numbers), weights = attributes["WEIGHTS_0"].map(numbers)
                func corner(_ number: Float) -> Corner {
                    let item = Int(number), point = SIMD3(points[item * 3], points[item * 3 + 1], points[item * 3 + 2]), uv = SIMD2(uvs[item * 2], uvs[item * 2 + 1])
                    guard let holds, let weights else { return Corner(place: point + places[index], uv: uv) }
                    let way = (0..<4).reduce(SIMD3<Float>.zero) { sum, slot in
                        let joint = Int(holds[item * 4 + slot])
                        return sum + (places[joints[joint]] + SIMD3(back[joint * 16 + 12], back[joint * 16 + 13], back[joint * 16 + 14])) * weights[item * 4 + slot]
                    }
                    return Corner(place: point + way, uv: uv)
                }
                let order = numbers(primitive["indices"] as! Int)
                for start in stride(from: 0, to: order.count, by: 3) {
                    let first = Int(order[start]) * 3
                    triangles.append(Triangle(
                        a: corner(order[start]), b: corner(order[start + 1]), c: corner(order[start + 2]),
                        normal: SIMD3(directions[first], directions[first + 1], directions[first + 2]), material: material))
                }
            }
        }
    }
}

/// A picture together with copies of it that are half as large each, which engines use for everything far away.
struct EnginePicture {
    let image: PixelImage
    private(set) var levels: [(width: Int, height: Int, colors: [SIMD4<Float>])]

    var size: SIMD2<Float> { SIMD2(Float(image.width), Float(image.height)) }

    init(_ image: PixelImage) {
        self.image = image
        levels = [(image.width, image.height, image.pixels.map { SIMD4(Float($0.r), Float($0.g), Float($0.b), Float($0.a)) / 255 })]
        while let last = levels.last, max(last.width, last.height) > 1 {
            let width = max(last.width / 2, 1), height = max(last.height / 2, 1)
            levels.append((width, height, (0..<width * height).map { index in
                let x = index % width * 2, y = index / width * 2, right = min(x + 1, last.width - 1), below = min(y + 1, last.height - 1)
                return (last.colors[y * last.width + x] + last.colors[y * last.width + right] + last.colors[below * last.width + x] + last.colors[below * last.width + right]) / 4
            }))
        }
    }

    /// The color at a place from 0 to 1, from one of the copies.
    func color(at uv: SIMD2<Float>, level: Int = 0, isSmooth: Bool) -> SIMD4<Float> {
        let level = levels[min(max(level, 0), levels.count - 1)], place = uv * SIMD2(Float(level.width), Float(level.height))
        func pixel(_ x: Float, _ y: Float) -> SIMD4<Float> { level.colors[min(max(Int(y), 0), level.height - 1) * level.width + min(max(Int(x), 0), level.width - 1)] }
        guard isSmooth else { return pixel(place.x.rounded(.down), place.y.rounded(.down)) }
        let low = (place - 0.5).rounded(.down), share = place - 0.5 - low
        let above = simd_mix(pixel(low.x, low.y), pixel(low.x + 1, low.y), SIMD4(repeating: share.x))
        return simd_mix(above, simd_mix(pixel(low.x, low.y + 1), pixel(low.x + 1, low.y + 1), SIMD4(repeating: share.x)), SIMD4(repeating: share.y))
    }
}

/// How an engine looks at its pictures.
struct EngineFilter: Hashable, CaseIterable, CustomStringConvertible {
    var isSmooth: Bool
    var hasCopies: Bool

    static let allCases = [false, true].flatMap { isSmooth in [false, true].map { EngineFilter(isSmooth: isSmooth, hasCopies: $0) } }
    var description: String { "\(isSmooth ? "smooth" : "nearest")\(hasCopies ? " with mipmaps" : "")" }
}

// MARK: Drawing

/// What an engine has drawn.
struct EngineImage {
    let width: Int
    let height: Int
    var picture: PixelImage
    /// The number of the triangle that shows in the middle of every pixel, or -1.
    var triangles: [Int32]
    /// What was read from the texture there, before any light.
    var colors: [SIMD4<Float>]
}

extension EngineModel {
    /// Draws like a graphics chip does: four samples for every pixel, colors from the middle of it even when that lies beside the triangle, and
    /// depths that are rounded to 24 bits. Whatever comes first stays when two things are at the same depth.
    func draw(_ camera: OrbitCamera, width: Int, height: Int, filter: EngineFilter, near: Float = 0.1, far: Float = 1000) -> EngineImage {
        let aspect = Float(width) / Float(height), view = simd_float4x4.perspective(fovY: OrbitCamera.fieldOfView, aspect: aspect, near: near, far: far) * camera.viewMatrix
        let spots: [SIMD2<Float>] = [SIMD2(-0.125, -0.375), SIMD2(0.375, -0.125), SIMD2(-0.375, 0.125), SIMD2(0.125, 0.375)], size = SIMD2(Float(width), Float(height))
        var depths = [Float](repeating: 1, count: width * height * 4), samples = [SIMD4<Float>](repeating: SIMD4(0.87, 0.88, 0.9, 1), count: width * height * 4)
        var result = EngineImage(width: width, height: height, picture: PixelImage(width: width, height: height), triangles: Array(repeating: -1, count: width * height), colors: Array(repeating: .zero, count: width * height))
        for (number, triangle) in triangles.enumerated() {
            let clip = [triangle.a, triangle.b, triangle.c].map { view * SIMD4($0.place, 1) }
            guard clip.allSatisfy({ $0.w > near }) else { continue }
            let points = clip.map { SIMD2(($0.x / $0.w + 1) / 2, (1 - $0.y / $0.w) / 2) * size }, z = clip.map { $0.z / $0.w }
            let area = cross(points[1] - points[0], points[2] - points[0]).z, material = materials[triangle.material]
            // On the screen, y goes down, so what faces the viewer turns the other way.
            guard abs(area) > 1e-9, material.isDoubleSided || area < 0 else { continue }
            let low = simd_max(points.reduce(points[0], simd_min) - 1, .zero), high = simd_min(points.reduce(points[0], simd_max) + 1, size - 1)
            guard low.x <= high.x, low.y <= high.y else { continue }
            /// The share of every corner at a place on the screen, before perspective.
            func shares(_ at: SIMD2<Float>) -> SIMD3<Float> {
                let b = cross(at - points[0], points[2] - points[0]).z / area, c = cross(points[1] - points[0], at - points[0]).z / area
                return SIMD3(1 - b - c, b, c)
            }
            func uv(_ at: SIMD2<Float>) -> SIMD2<Float> {
                let share = shares(at) / SIMD3(clip[0].w, clip[1].w, clip[2].w), sum = share.sum()
                return (triangle.a.uv * share.x + triangle.b.uv * share.y + triangle.c.uv * share.z) / sum
            }
            let texture = pictures[material.picture], light = 0.72 + 0.28 * abs(dot(triangle.normal, simd_normalize(SIMD3(0.45, 0.8, 0.4))))
            for y in Int(low.y)...Int(high.y) {
                for x in Int(low.x)...Int(high.x) {
                    let middle = SIMD2(Float(x), Float(y)) + 0.5
                    var covered: [(slot: Int, depth: Float)] = []
                    for (slot, spot) in spots.enumerated() {
                        let share = shares(middle + spot)
                        guard share.min() >= 0 else { continue }
                        // This is where flicker comes from: two triangles in one plane give almost the same depth, but not quite.
                        let depth = ((z[0] + (z[1] - z[0]) * share.y + (z[2] - z[0]) * share.z) * 16_777_215).rounded() / 16_777_215
                        if depth < depths[(y * width + x) * 4 + slot] { covered.append((slot, depth)) }
                    }
                    guard !covered.isEmpty else { continue }
                    let place = uv(middle), across = (uv(middle + SIMD2(1, 0)) - place) * texture.size, down = (uv(middle + SIMD2(0, 1)) - place) * texture.size
                    let level = filter.hasCopies ? Int(max(log2(max(simd_length(across), simd_length(down), 1e-6)), 0).rounded()) : 0
                    let color = texture.color(at: place, level: level, isSmooth: filter.isSmooth)
                    if let cutoff = material.cutoff, color.w < cutoff { continue }
                    for (slot, depth) in covered {
                        depths[(y * width + x) * 4 + slot] = depth
                        samples[(y * width + x) * 4 + slot] = SIMD4(color.xyz * light, 1)
                    }
                    if shares(middle).min() >= 0 || result.triangles[y * width + x] < 0 { (result.triangles[y * width + x], result.colors[y * width + x]) = (Int32(number), color) }
                }
            }
        }
        result.picture.edit { pixels in
            for index in pixels.indices {
                let color = (samples[index * 4] + samples[index * 4 + 1] + samples[index * 4 + 2] + samples[index * 4 + 3]) / 4
                func byte(_ value: Float) -> UInt8 { UInt8((min(max(value, 0), 1) * 255).rounded()) }
                pixels[index] = RGBA(r: byte(color.x), g: byte(color.y), b: byte(color.z), a: 255)
            }
        }
        return result
    }
}
