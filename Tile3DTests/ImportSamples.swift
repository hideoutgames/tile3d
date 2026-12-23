import Foundation
import simd
@testable import Tile3D

/// Small files of every kind, written by hand the way other apps write them.
enum ImportSample {
    // MARK: Pictures

    /// A crate with a frame, planks and a mark at its top left, so that it is clear which way it is turned.
    static func crate(_ size: Int = 16) -> PixelImage {
        picture(size, size) { x, y in
            if x < size / 4, y < size / 4 { return RGBA(r: 240, g: 60, b: 60, a: 255) }
            let isFrame = x == 0 || y == 0 || x == size - 1 || y == size - 1
            return isFrame ? RGBA(r: 90, g: 56, b: 37, a: 255) : y % 4 == 3 ? RGBA(r: 120, g: 78, b: 48, a: 255) : RGBA(r: 170, g: 116, b: 70, a: 255)
        }
    }

    static func picture(_ width: Int, _ height: Int, _ color: (Int, Int) -> RGBA) -> PixelImage {
        PixelImage(width: width, height: height, pixels: (0..<width * height).map { color($0 % width, $0 / width) })
    }

    /// Something without any order, like a photo.
    static func photo(_ size: Int) -> PixelImage {
        picture(size, size) { x, y in
            let noise = UInt32(truncatingIfNeeded: x &* 73856093 ^ y &* 19349663) >> 7 & 31
            return RGBA(r: UInt8(60 + x * 120 / size + Int(noise)), g: UInt8(80 + y * 100 / size + Int(noise)), b: UInt8(90 + Int(noise) * 2), a: 255)
        }
    }

    /// Plain squares, one color each.
    static func palette(_ columns: Int, _ rows: Int, square: Int) -> PixelImage {
        picture(columns * square, rows * square) { x, y in squareColor(x / square, y / square, columns, rows) }
    }

    static func squareColor(_ column: Int, _ row: Int, _ columns: Int, _ rows: Int) -> RGBA {
        RGBA(r: UInt8(30 + column * 200 / columns), g: UInt8(40 + row * 200 / rows), b: UInt8((column * 5 + row * 3) % 8 * 30), a: 255)
    }

    // MARK: Shapes

    /// The corners of a box, side by side, each counterclockwise from its lower left.
    static func box(_ low: SIMD3<Float>, _ high: SIMD3<Float>) -> [[SIMD3<Float>]] {
        BlockSide.allCases.map { side in side.corners.map { low + $0 * (high - low) } }
    }

    static let square: [SIMD2<Float>] = [SIMD2(0, 1), SIMD2(1, 1), SIMD2(1, 0), SIMD2(0, 0)]
}

/// A glTF file that is put together piece by piece.
struct GLTFSample {
    typealias JSON = [String: Any]

    var json: JSON = ["asset": ["version": "2.0", "generator": "Samples"]]
    private(set) var binary = Data()

    private mutating func append(_ item: JSON, to list: String) -> Int {
        var items = json[list] as? [JSON] ?? []
        items.append(item)
        json[list] = items
        return items.count - 1
    }

    mutating func view(_ bytes: Data) -> Int {
        while binary.count % 4 != 0 { binary.append(0) }
        let start = binary.count
        binary.append(bytes)
        return append(["buffer": 0, "byteOffset": start, "byteLength": bytes.count], to: "bufferViews")
    }

    mutating func accessor(_ values: [Float], _ type: String, _ width: Int) -> Int {
        append(["bufferView": view(values.bytes), "componentType": 5126, "count": values.count / width, "type": type], to: "accessors")
    }

    mutating func points(_ values: [SIMD3<Float>]) -> Int { accessor(values.flatMap { [$0.x, $0.y, $0.z] }, "VEC3", 3) }
    mutating func uvs(_ values: [SIMD2<Float>]) -> Int { accessor(values.flatMap { [$0.x, $0.y] }, "VEC2", 2) }
    mutating func wide(_ values: [SIMD4<Float>]) -> Int { accessor(values.flatMap { [$0.x, $0.y, $0.z, $0.w] }, "VEC4", 4) }

    mutating func indices(_ values: [Int]) -> Int {
        let isLarge = values.contains { $0 > 65_535 }, bytes = isLarge ? values.map(UInt32.init).bytes : values.map(UInt16.init).bytes
        return append(["bufferView": view(bytes), "componentType": isLarge ? 5125 : 5123, "count": values.count, "type": "SCALAR"], to: "accessors")
    }

    mutating func joints(_ values: [SIMD4<UInt8>]) -> Int {
        append(["bufferView": view(values.bytes), "componentType": 5121, "count": values.count, "type": "VEC4"], to: "accessors")
    }

    mutating func picture(_ image: PixelImage, name: String = "", isSharp: Bool = false) -> Int {
        let source = append(["bufferView": view(image.pngData), "mimeType": "image/png", "name": name], to: "images")
        let sampler = append(isSharp ? ["magFilter": 9728, "minFilter": 9728] : ["magFilter": 9729], to: "samplers")
        return append(["source": source, "sampler": sampler], to: "textures")
    }

    mutating func material(_ name: String = "", color: [Double]? = nil, texture: Int? = nil, _ more: JSON = [:]) -> Int {
        var surface: JSON = ["metallicFactor": 0]
        if let color { surface["baseColorFactor"] = color }
        if let texture { surface["baseColorTexture"] = ["index": texture] }
        return append(["name": name, "pbrMetallicRoughness": surface].merging(more) { $1 }, to: "materials")
    }

    /// Quads with corners of their own, each divided into two triangles.
    mutating func primitive(_ quads: [[SIMD3<Float>]], uv: [[SIMD2<Float>]]? = nil, material: Int? = nil, _ more: JSON = [:]) -> JSON {
        var attributes: JSON = ["POSITION": points(quads.flatMap(\.self))]
        if let uv { attributes["TEXCOORD_0"] = uvs(uv.flatMap(\.self)) }
        attributes.merge(more) { $1 }
        var primitive: JSON = ["attributes": attributes, "indices": indices(quads.indices.flatMap { quad in [0, 1, 2, 0, 2, 3].map { quad * 4 + $0 } })]
        if let material { primitive["material"] = material }
        return primitive
    }

    mutating func mesh(_ name: String, _ primitives: [JSON]) -> Int { append(["name": name, "primitives": primitives], to: "meshes") }
    mutating func node(_ node: JSON) -> Int { append(node, to: "nodes") }
    mutating func add(_ item: JSON, to list: String) -> Int { append(item, to: list) }

    /// Everything in one text file.
    var text: Data {
        var json = json
        json["buffers"] = [["byteLength": binary.count, "uri": "data:application/octet-stream;base64," + binary.base64EncodedString()]]
        return try! JSONSerialization.data(withJSONObject: json)
    }

    /// The text with the data in a file beside it.
    func text(buffer name: String) -> Data {
        var json = json
        json["buffers"] = [["byteLength": binary.count, "uri": name]]
        return try! JSONSerialization.data(withJSONObject: json)
    }

    var glb: Data {
        var json = json
        json["buffers"] = [["byteLength": binary.count]]
        var text = try! JSONSerialization.data(withJSONObject: json), content = binary, file = Data("glTF".utf8)
        while text.count % 4 != 0 { text.append(32) }
        while content.count % 4 != 0 { content.append(0) }
        for number in [2, 28 + text.count + content.count, text.count, 0x4E4F_534A] { file.append(littleEndian: UInt32(number)) }
        file.append(text)
        for number in [content.count, 0x004E_4942] { file.append(littleEndian: UInt32(number)) }
        return file + content
    }
}

extension ImportSample {
    // MARK: OBJ

    /// A box with one picture on every side.
    static func objCrate(library: String = "crate.mtl") -> Data {
        var text = "# Samples\nmtllib \(library)\no Crate\n"
        for corners in box(.zero, .one) { for p in corners { text += "v \(p.x) \(p.y) \(p.z)\n" } }
        text += "vt 0 0\nvt 1 0\nvt 1 1\nvt 0 1\nusemtl Wood\n"
        for side in 0..<6 { text += "f " + (1...4).map { "\(side * 4 + $0)/\($0)" }.joined(separator: " ") + "\n" }
        return Data(text.utf8)
    }

    static func mtl(_ name: String = "Wood", picture: String? = "crate.png", color: String = "0.8 0.8 0.8") -> Data {
        Data("newmtl \(name)\nKd \(color)\nd 1.0\n\(picture.map { "map_Kd \($0)\n" } ?? "")".utf8)
    }

    // MARK: STL

    static func triangles(_ sides: [[SIMD3<Float>]]) -> [[SIMD3<Float>]] { sides.flatMap { [[$0[0], $0[1], $0[2]], [$0[0], $0[2], $0[3]]] } }

    static func stl(_ sides: [[SIMD3<Float>]]) -> Data {
        let triangles = triangles(sides)
        var data = Data("solid that is binary anyway".utf8)
        data.append(Data(count: 80 - data.count))
        data.append(littleEndian: UInt32(triangles.count))
        for triangle in triangles {
            for number in [SIMD3<Float>.zero] + triangle { for part in [number.x, number.y, number.z] { data.append(littleEndian: part.bitPattern) } }
            data.append(littleEndian: UInt16(0))
        }
        return data
    }

    static func stlText(_ sides: [[SIMD3<Float>]]) -> Data {
        let facets = triangles(sides).map { "facet normal 0 0 0\n outer loop\n" + $0.map { "  vertex \($0.x) \($0.y) \($0.z)\n" }.joined() + " endloop\nendfacet\n" }
        return Data("solid Part\n\(facets.joined())endsolid Part\n".utf8)
    }

    // MARK: PLY

    /// Quads with a color for each.
    static func ply(_ sides: [[SIMD3<Float>]], colors: [RGBA], format: String = "ascii") -> Data {
        var data = Data("""
            ply
            format \(format) 1.0
            comment made by hand
            element vertex \(sides.count * 4)
            property float x
            property float y
            property float z
            property uchar red
            property uchar green
            property uchar blue
            element face \(sides.count)
            property list uchar int vertex_indices
            end_header

            """.utf8)
        func add(_ value: some FixedWidthInteger) {
            var value = format == "binary_big_endian" ? value.bigEndian : value.littleEndian
            withUnsafeBytes(of: &value) { data.append(contentsOf: $0) }
        }
        for (side, color) in zip(sides, colors) {
            for p in side {
                if format == "ascii" { data.append(contentsOf: "\(p.x) \(p.y) \(p.z) \(color.r) \(color.g) \(color.b)\n".utf8) } else {
                    for number in [p.x, p.y, p.z] { add(number.bitPattern) }
                    for number in [color.r, color.g, color.b] { add(number) }
                }
            }
        }
        for side in sides.indices {
            if format == "ascii" { data.append(contentsOf: "4 \((0..<4).map { "\(side * 4 + $0)" }.joined(separator: " "))\n".utf8) } else {
                add(UInt8(4))
                for corner in 0..<4 { add(Int32(side * 4 + corner)) }
            }
        }
        return data
    }

    // MARK: VOX

    static func chunk(_ name: String, _ content: Data, children: Data = Data()) -> Data {
        var data = Data(name.utf8)
        data.append(littleEndian: UInt32(content.count))
        data.append(littleEndian: UInt32(children.count))
        return data + content + children
    }

    static func numbers(_ values: Int...) -> Data {
        var data = Data()
        for value in values { data.append(littleEndian: Int32(value)) }
        return data
    }

    static func dictionary(_ entries: KeyValuePairs<String, String>) -> Data {
        entries.reduce(numbers(entries.count)) { data, entry in
            [entry.key, entry.value].reduce(data) { $0 + numbers($1.utf8.count) + Data($1.utf8) }
        }
    }

    /// Voxels as their place and the number of their color.
    static func voxels(_ size: SIMD3<Int>, _ color: (SIMD3<Int>) -> UInt8) -> Data {
        var cells = Data(), count = 0
        for z in 0..<size.z {
            for y in 0..<size.y {
                for x in 0..<size.x where color(SIMD3(x, y, z)) != 0 {
                    cells.append(contentsOf: [UInt8(x), UInt8(y), UInt8(z), color(SIMD3(x, y, z))])
                    count += 1
                }
            }
        }
        return chunk("SIZE", numbers(size.x, size.y, size.z)) + chunk("XYZI", numbers(count) + cells)
    }

    static func vox(_ content: Data) -> Data { Data("VOX ".utf8) + numbers(200) + chunk("MAIN", Data(), children: content) }
}

extension ImportSample {
    // MARK: FBX as text

    /// The text form of a binary FBX file.
    static func fbxText(_ binary: Data) throws -> Data {
        func write(_ record: FBXRecord, _ depth: Int, into text: inout String) {
            let space = String(repeating: "\t", count: depth)
            var values: [String] = [], list: [Double]?
            for value in record.values {
                switch value {
                case .integer(let number): values.append("\(number)")
                case .number(let number): values.append("\(number)")
                case .text(let string):
                    let parts = string.components(separatedBy: "\0\u{1}")
                    values.append("\"\(parts.count > 1 ? "\(parts[1])::\(parts[0])" : string)\"")
                case .data(let data): values.append("\"\(data.base64EncodedString())\"")
                case .numbers(let numbers): list = numbers
                }
            }
            text += "\(space)\(record.name): \(values.joined(separator: ","))"
            if let list {
                text += "*\(list.count) {\n\(space)\ta: "
                // Long lists go on in the next line.
                for (index, number) in list.enumerated() { text += (index == 0 ? "" : index % 20 == 0 ? ",\n" : ",") + (number == number.rounded() && abs(number) < 1e15 ? "\(Int64(number))" : "\(number)") }
                text += "\n\(space)}\n"
            } else if !record.children.isEmpty {
                text += " {\n"
                for child in record.children { write(child, depth + 1, into: &text) }
                text += "\(space)}\n"
            } else {
                text += "\n"
            }
        }
        var text = "; FBX 7.4.0 project file\n; ----------------------------------------------------\n\n"
        for record in try FBXRecord.read(binary).children { write(record, 0, into: &text) }
        return Data(text.utf8)
    }
}

extension ImportSample {
    // MARK: More crates

    /// The crate as glTF, any number of times as large.
    static func glbCrate(size: Float = 1, picture: PixelImage = crate(), isSharp: Bool = true, _ more: GLTFSample.JSON = [:]) -> GLTFSample {
        var file = GLTFSample()
        let material = file.material("Wood", texture: file.picture(picture, name: "crate", isSharp: isSharp), more), sides = box(.zero, SIMD3(repeating: size))
        file.json["scenes"] = [["nodes": [file.node(["name": "Crate", "mesh": file.mesh("Crate", [file.primitive(sides, uv: sides.map { _ in square }, material: material)])])]]]
        return file
    }

    /// The crate as USD, in centimeters and with z up. It needs crate.png beside it.
    static let usdCrate = Data("""
        #usda 1.0
        (
            defaultPrim = "Root"
            metersPerUnit = 0.01
            upAxis = "Z"
        )
        def Xform "Root"
        {
            def Mesh "Crate"
            {
                int[] faceVertexCounts = [4, 4, 4, 4, 4, 4]
                int[] faceVertexIndices = [0, 1, 5, 4, 1, 2, 6, 5, 2, 3, 7, 6, 3, 0, 4, 7, 4, 5, 6, 7, 3, 2, 1, 0]
                point3f[] points = [(-50, -50, 0), (50, -50, 0), (50, 50, 0), (-50, 50, 0), (-50, -50, 100), (50, -50, 100), (50, 50, 100), (-50, 50, 100)]
                texCoord2f[] primvars:st = [\((0..<6).map { _ in "(0, 0), (1, 0), (1, 1), (0, 1)" }.joined(separator: ", "))] (
                    interpolation = "faceVarying"
                )
                rel material:binding = </Root/Wood>
            }
            def Material "Wood"
            {
                token outputs:surface.connect = </Root/Wood/Surface.outputs:surface>
                def Shader "Surface"
                {
                    uniform token info:id = "UsdPreviewSurface"
                    color3f inputs:diffuseColor.connect = </Root/Wood/Texture.outputs:rgb>
                    token outputs:surface
                }
                def Shader "Texture"
                {
                    uniform token info:id = "UsdUVTexture"
                    asset inputs:file = @crate.png@
                    float2 inputs:st.connect = </Root/Wood/Reader.outputs:result>
                    float3 outputs:rgb
                }
                def Shader "Reader"
                {
                    uniform token info:id = "UsdPrimvarReader_float2"
                    token inputs:varname = "st"
                    float2 outputs:result
                }
            }
        }

        """.utf8)

    // MARK: FBX by hand

    /// A text file with whatever objects, the way apps for modeling write it.
    static func fbx(up: Int = 1, unit: Double = 1, objects: String, connections: [(String, Int, Int, String)]) -> Data {
        // The front is y in files where z is up, and there it looks the other way.
        let front = up == 2 ? 1 : 2
        return Data("""
            ; FBX 7.4.0 project file
            FBXHeaderExtension:  {
            	FBXVersion: 7400
            	Creator: "Some App"
            }
            GlobalSettings:  {
            	Properties70:  {
            		P: "UpAxis", "int", "Integer", "",\(up)
            		P: "UpAxisSign", "int", "Integer", "",1
            		P: "FrontAxis", "int", "Integer", "",\(front)
            		P: "FrontAxisSign", "int", "Integer", "",\(up == 2 ? -1 : 1)
            		P: "CoordAxis", "int", "Integer", "",0
            		P: "CoordAxisSign", "int", "Integer", "",1
            		P: "UnitScaleFactor", "double", "Number", "",\(unit)
            		P: "TimeMode", "enum", "", "",11
            	}
            }
            Objects:  {
            \(objects)
            }
            Connections:  {
            \(connections.map { "\t;Some, thing\n\tC: \"\($0.0)\",\($0.1),\($0.2)\($0.3.isEmpty ? "" : ", \"\($0.3)\"")" }.joined(separator: "\n"))
            }

            """.utf8)
    }

    static func fbxList(_ name: String, _ values: [Double]) -> String { "\t\t\(name): *\(values.count) {\n\t\t\ta: \(values.map { "\($0)" }.joined(separator: ","))\n\t\t}\n" }

    static func fbxBox(_ id: Int, _ low: SIMD3<Float>, _ high: SIMD3<Float>) -> String {
        let sides = box(low, high), points = Array(Set(sides.joined())), order = sides.flatMap { side in side.map { points.firstIndex(of: $0)! }.enumerated().map { $0 == 3 ? ~$1 : $1 } }
        return "\tGeometry: \(id), \"Geometry::\", \"Mesh\" {\n" + fbxList("Vertices", points.flatMap { [Double($0.x), Double($0.y), Double($0.z)] }) + fbxList("PolygonVertexIndex", order.map(Double.init)) + "\t}\n"
    }

    static func fbxModel(_ id: Int, _ name: String, _ properties: KeyValuePairs<String, SIMD3<Float>>) -> String {
        let list = properties.map { "\t\t\tP: \"\($0.key)\", \"Vector3D\", \"Vector\", \"\",\($0.value.x),\($0.value.y),\($0.value.z)" }
        return "\tModel: \(id), \"Model::\(name)\", \"Mesh\" {\n\t\tVersion: 232\n\t\tProperties70:  {\n\t\t\tP: \"RotationActive\", \"bool\", \"\", \"\",1\n\(list.joined(separator: "\n"))\n\t\t}\n\t}\n"
    }

    /// A curve with a slope at both ends of every step. Flags tell how it goes on from each key: 2 holds it, 4 is a line, 8 a curve.
    static func fbxCurve(_ id: Int, _ keys: [(time: Double, value: Double, flags: Int, leave: Double, arrive: Double)]) -> String {
        "\tAnimationCurve: \(id), \"AnimCurve::\", \"\" {\n\t\tDefault: 0\n\t\tKeyVer: 4008\n" + fbxList("KeyTime", keys.map { ($0.time * 46_186_158_000).rounded() }) + fbxList("KeyValueFloat", keys.map(\.value))
            + fbxList("KeyAttrFlags", keys.map { Double($0.flags) }) + fbxList("KeyAttrDataFloat", keys.flatMap { [$0.leave, $0.arrive, 0, 0] }) + fbxList("KeyAttrRefCount", keys.map { _ in 1 }) + "\t}\n"
    }
}
