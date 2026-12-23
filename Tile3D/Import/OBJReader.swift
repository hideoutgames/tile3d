import Foundation
import simd

/// Reads OBJ files together with the materials beside them.
nonisolated struct OBJReader {
    private var scene = ImportScene()
    private let files: ImportFiles
    private var points: [SIMD3<Float>] = []
    private var colors: [RGBA] = []
    private var uvs: [SIMD2<Float>] = []
    private var normals: [SIMD3<Float>] = []
    private var materials: [String: Int] = [:]
    /// Moves and sizes the picture of every material.
    private var layouts: [(scale: SIMD2<Float>, offset: SIMD2<Float>)] = []

    /// A group goes on when its name comes up again, which happens for every material in some files.
    private var parts = [ImportScene.Part()]
    private var numbers: [String: Int] = [:]
    private var number = 0
    /// Where the points of the file are in the current part, together with the number of that part.
    private var places: [(part: Int, point: Int32)] = []

    static func read(_ data: Data, files: ImportFiles) throws -> ImportScene {
        var reader = OBJReader(files: files)
        try TextReader.read(data) { try reader.read(&$0) }
        return reader.scene
    }

    private init(files: ImportFiles) { self.files = files }

    private mutating func read(_ text: inout TextReader) throws {
        let start = text
        // Objects are the better parts. Groups only count in files without any.
        var hasObjects = false
        while !text.isAtEnd, !hasObjects {
            hasObjects = text.skip("o")
            text.skipLine()
        }
        text = start
        var material = -1, libraries: [String] = []
        while !text.isAtEnd {
            if text.skip("v") {
                readPoint(&text)
            } else if text.skip("vt") {
                if let u = text.number() { uvs.append(SIMD2(u, 1 - (text.number() ?? 0))) }
            } else if text.skip("vn") {
                normals.append(SIMD3(text.number() ?? 0, text.number() ?? 0, text.number() ?? 0))
            } else if text.skip("f") {
                readFace(&text, material: material)
                if parts[number].corners.count > ImportScene.largestModel * 6 { throw ImportError.tooLarge }
            } else if text.skip("usemtl") {
                let name = text.rest()
                if materials[name] == nil {
                    materials[name] = scene.materials.count
                    scene.materials.append(ImportScene.Material(name: name))
                    layouts.append((.one, .zero))
                }
                material = materials[name]!
            } else if text.skip("mtllib") {
                libraries.append(text.rest())
                readMaterials(libraries.last!)
            } else if text.skip("o") || !hasObjects && text.skip("g") {
                go(on: text.rest())
            }
            text.skipLine()
        }
        for part in parts { try scene.add(part) }
        if libraries.isEmpty { readMaterials(files.file.deletingPathExtension().lastPathComponent + ".mtl") }
    }

    private mutating func readPoint(_ text: inout TextReader) {
        guard let x = text.number(), let y = text.number(), let z = text.number() else { return points.append(SIMD3(repeating: .nan)) }
        points.append(SIMD3(x, y, z))
        guard let r = text.number(), let g = text.number(), let b = text.number() else { return }
        while colors.count < points.count - 1 { colors.append(.white) }
        colors.append(RGBA(shown: SIMD4(r, g, b, 1)))
    }

    private mutating func readFace(_ text: inout TextReader, material: Int) {
        var corners: [ImportScene.Corner] = [], directions: [SIMD3<Float>] = []
        let layout = material < 0 ? (scale: SIMD2<Float>.one, offset: SIMD2<Float>.zero) : layouts[material], slash = UInt8(ascii: "/")
        // Negative numbers count back from the latest.
        func index(_ number: Int, _ count: Int) -> Int? {
            let index = number < 0 ? count + number : number - 1
            return index >= 0 && index < count ? index : nil
        }
        while let number = text.integer() {
            var uv: Int?, normal: Int?
            if text.skip(byte: slash) {
                if text.skip(byte: slash) {
                    normal = text.integer()
                } else {
                    uv = text.integer()
                    if text.skip(byte: slash) { normal = text.integer() }
                }
            }
            guard let point = index(number, points.count) else { return }
            var corner = ImportScene.Corner(point: local(point))
            if let uv = uv.flatMap({ index($0, uvs.count) }) {
                // The origin is at the bottom left there.
                let place = uvs[uv] * layout.scale
                corner.uv = SIMD2(place.x + layout.offset.x, place.y - layout.offset.y + 1 - layout.scale.y)
            }
            if point < colors.count { corner.color = colors[point] }
            corners.append(corner)
            if let normal = normal.flatMap({ index($0, normals.count) }) { directions.append(normals[normal]) }
        }
        parts[number].add(corners, material: material, normals: directions)
    }

    private mutating func local(_ point: Int) -> Int32 {
        while places.count < points.count { places.append((-1, 0)) }
        if places[point].part != number {
            places[point] = (number, Int32(parts[number].points.count))
            parts[number].points.append(points[point])
        }
        return places[point].point
    }

    private mutating func go(on name: String) {
        if let known = numbers[name] { return number = known }
        parts.append(ImportScene.Part())
        number = parts.count - 1
        parts[number].name = name
        numbers[name] = number
    }

    // MARK: Materials

    private mutating func readMaterials(_ name: String) {
        guard let data = files.data(name) ?? files.data(files.file.deletingPathExtension().lastPathComponent + ".mtl") else { return }
        TextReader.read(data) { text in
            var current: Int?, isFromBlender = false, pictures: [String: Int] = [:]
            func color(_ text: inout TextReader) -> RGBA? {
                guard let r = text.number() else { return nil }
                let color = SIMD4(r, text.number() ?? r, text.number() ?? r, 1)
                // Blender writes amounts of light, while everybody else writes colors.
                return isFromBlender ? RGBA(light: color) : RGBA(shown: color)
            }
            while !text.isAtEnd {
                if text.skip("newmtl") {
                    let name = text.rest()
                    current = materials[name] ?? scene.materials.count
                    if materials[name] == nil {
                        materials[name] = scene.materials.count
                        scene.materials.append(ImportScene.Material(name: name))
                        layouts.append((.one, .zero))
                    }
                } else if text.skip("#") {
                    if text.rest().contains("Blender") { isFromBlender = true }
                } else if let current {
                    if text.skip("Kd"), let color = color(&text) {
                        (scene.materials[current].color.r, scene.materials[current].color.g, scene.materials[current].color.b) = (color.r, color.g, color.b)
                    } else if text.skip("Ke"), let color = color(&text) {
                        scene.materials[current].light = color
                    } else if text.skip("d"), let opacity = text.number(), opacity > 0, opacity < 1 {
                        scene.materials[current].color.a = UInt8(opacity * 255)
                    } else if text.skip("map_Kd") {
                        scene.materials[current].picture = picture(&text, for: current, &pictures)
                    } else if text.skip("map_Ke") {
                        scene.materials[current].lightPicture = picture(&text, for: nil, &pictures)
                    }
                }
                text.skipLine()
            }
        }
        for index in scene.materials.indices {
            scene.materials[index].alpha = .unknown
            let color = scene.materials[index].color
            // A gray below a picture is only what the app started with.
            if scene.materials[index].picture != nil, max(color.r, color.g, color.b) - min(color.r, color.g, color.b) < 8 {
                scene.materials[index].color = RGBA(r: 255, g: 255, b: 255, a: color.a)
            }
        }
    }

    private mutating func picture(_ text: inout TextReader, for material: Int?, _ known: inout [String: Int]) -> Int? {
        var words = text.rest().split(separator: " ", omittingEmptySubsequences: true)[...]
        while let option = words.first, option.first == "-", option.count > 1 {
            words.removeFirst()
            let most = ["-s", "-o", "-t"].contains(option) ? 3 : option == "-mm" ? 2 : 1
            var numbers: [Float] = []
            while numbers.count < most, let word = words.first {
                if let number = Float(word) { numbers.append(number) } else if most > 1 { break }
                words.removeFirst()
                if most == 1 {
                    if option == "-clamp", word == "on", let material { (scene.materials[material].across, scene.materials[material].down) = (.stays, .stays) }
                    break
                }
            }
            guard let material, let first = numbers.first else { continue }
            let pair = SIMD2(first, numbers.count > 1 ? numbers[1] : option == "-s" ? first : 0)
            if option == "-s", pair.x.isFinite, pair.y.isFinite { layouts[material].scale = pair }
            if option == "-o", pair.x.isFinite, pair.y.isFinite { layouts[material].offset = pair }
        }
        let path = words.joined(separator: " ")
        guard !path.isEmpty else { return nil }
        if let index = known[path] { return index }
        known[path] = scene.pictures.count
        let name = ImportFiles.name(of: path)
        scene.pictures.append(ImportScene.Picture(name: (name as NSString).deletingPathExtension, data: files.data(path) ?? Data(), file: name))
        return scene.pictures.count - 1
    }
}
