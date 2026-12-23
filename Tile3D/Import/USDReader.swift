import Foundation
import ModelIO
import simd

/// Reads USD files in all their forms with the help of the system.
nonisolated struct USDReader {
    private var scene = ImportScene()
    private var materials: [ObjectIdentifier: Int] = [:]
    private var pictures: [ObjectIdentifier: Int] = [:]

    static func read(_ url: URL) throws -> ImportScene {
        var problem: NSError?, reader = USDReader()
        // Polygons stay whole that way.
        let asset = MDLAsset(url: url, vertexDescriptor: nil, bufferAllocator: nil, preserveTopology: true, error: &problem)
        guard problem == nil else { throw ImportError.unreadable }
        asset.loadTextures()
        if asset.upAxis.z > 0.5 { reader.scene.space = .zUp }
        // Some count in meters and some in centimeters, and nobody tells.
        reader.scene.sizes = 0.1...20
        for index in 0..<asset.count { try reader.add(asset.object(at: index)) }
        return reader.scene
    }

    // MARK: Objects

    private mutating func add(_ root: MDLObject) throws {
        var pending = [(object: root, parent: Int?.none, depth: 0)]
        while let (object, parent, depth) = pending.popLast() {
            guard !object.hidden, depth < ImportScene.deepestNode, scene.nodes.count < 100_000 else { continue }
            let number = scene.nodes.count
            scene.nodes.append(ImportScene.Node(name: object.name, parent: parent, place: object.transform?.matrix ?? .identity))
            if let mesh = object as? MDLMesh { try add(mesh, node: number) }
            // An instance shows what hangs from another object.
            let children = object.instance.map { [$0] } ?? object.children.objects
            pending += children.reversed().map { ($0, number, depth + 1) }
        }
    }

    private mutating func add(_ mesh: MDLMesh, node: Int) throws {
        guard let points = Self.values(of: mesh, MDLVertexAttributePosition, as: .float3) else { return }
        let uvs = Self.values(of: mesh, MDLVertexAttributeTextureCoordinate, as: .float2), colors = Self.values(of: mesh, MDLVertexAttributeColor, as: .float3)
        let normals = Self.values(of: mesh, MDLVertexAttributeNormal, as: .float3)
        var part = ImportScene.Part(name: mesh.name, node: node, points: points.map(\.xyz))
        for case let piece as MDLSubmesh in mesh.submeshes ?? [] {
            let material = piece.material.map { self.material($0) } ?? -1, count = piece.indexCount
            let map = piece.indexBuffer(asIndexType: .uInt32).map(), numbers = map.bytes.assumingMemoryBound(to: UInt32.self)
            func add(_ places: [Int]) {
                let corners = places.compactMap { place -> ImportScene.Corner? in
                    let point = Int(numbers[place])
                    guard points.indices.contains(point) else { return nil }
                    var corner = ImportScene.Corner(point: Int32(point))
                    // The origin is at the bottom left there.
                    if let uvs { corner.uv = SIMD2(uvs[point].x, 1 - uvs[point].y) }
                    if let colors { corner.color = RGBA(light: SIMD4(colors[point].xyz, 1)) }
                    return corner
                }
                guard corners.count == places.count else { return }
                part.add(corners, material: material, normals: normals.map { normals in corners.map { normals[Int($0.point)].xyz } } ?? [])
            }
            switch piece.geometryType {
            case .triangles: for first in stride(from: 0, to: count - 2, by: 3) { add([first, first + 1, first + 2]) }
            case .triangleStrips: for first in 0..<max(count - 2, 0) { add(first % 2 == 0 ? [first, first + 1, first + 2] : [first + 1, first, first + 2]) }
            case .quads: for first in stride(from: 0, to: count - 3, by: 4) { add([first, first + 1, first + 2, first + 3]) }
            case .variableTopology:
                guard let topology = piece.topology, let sizes = topology.faceTopology, topology.faceCount > 0 else { continue }
                let bytes = sizes.map().bytes, width = sizes.length / topology.faceCount
                var first = 0
                for face in 0..<topology.faceCount {
                    let size = width >= 4 ? Int(bytes.load(fromByteOffset: face * 4, as: UInt32.self)) : Int(bytes.load(fromByteOffset: face, as: UInt8.self))
                    guard first + size <= count else { break }
                    add(Array(first..<first + size))
                    first += size
                }
            default: continue
            }
        }
        try scene.add(part)
    }

    /// One value for every point of a mesh, with zeros for what it does not have.
    private static func values(of mesh: MDLMesh, _ name: String, as standard: MDLVertexFormat) -> [SIMD4<Float>]? {
        let widths: [MDLVertexFormat: Int] = [.float2: 2, .float3: 3, .float4: 4]
        // The system cannot make a vector longer, so it has to be read as it is.
        guard mesh.vertexCount > 0, let known = mesh.vertexAttributeData(forAttributeNamed: name),
              let found = widths[known.format] == nil ? mesh.vertexAttributeData(forAttributeNamed: name, as: standard) : known,
              let width = widths[found.format], found.bufferSize >= (mesh.vertexCount - 1) * found.stride + width * 4 else { return nil }
        return withExtendedLifetime(found.map) {
            (0..<mesh.vertexCount).map { index in
                var value = SIMD4<Float>.zero
                for part in 0..<width { value[part] = found.dataStart.loadUnaligned(fromByteOffset: index * found.stride + part * 4, as: Float.self) }
                return value
            }
        }
    }

    // MARK: Looks

    private mutating func material(_ source: MDLMaterial) -> Int {
        if let known = materials[ObjectIdentifier(source)] { return known }
        let properties = (0..<source.count).compactMap { source[$0] }
        // The system puts values of its own in front of those from the file.
        func property(_ name: String, _ semantic: MDLMaterialSemantic) -> MDLMaterialProperty? { properties.last { $0.name == name } ?? properties.last { $0.semantic == semantic } }
        func color(_ property: MDLMaterialProperty) -> RGBA? {
            switch property.type {
            case .float3: RGBA(light: SIMD4(property.float3Value, 1))
            case .float4: RGBA(light: SIMD4(property.float4Value.xyz, 1))
            case .color: property.color.map { RGBA($0) }
            default: nil
            }
        }
        var result = ImportScene.Material(name: source.name, alpha: .unknown)
        if let base = property("diffuseColor", .baseColor) {
            if let picture = picture(base) {
                result.picture = picture
                let filter = base.textureSamplerValue?.hardwareFilter
                func wrap(_ mode: MDLMaterialTextureWrapMode?) -> ImportScene.Material.Wrap { mode == .clamp ? .stays : mode == .mirror ? .mirrors : .repeats }
                (result.across, result.down) = (wrap(filter?.sWrapMode), wrap(filter?.tWrapMode))
                result.isSharp = filter?.magFilter == .nearest
            } else if let color = color(base) {
                result.color = color
            }
        }
        if let light = property("emissiveColor", .emission) {
            result.lightPicture = picture(light)
            result.light = result.lightPicture != nil ? .white : color(light) ?? .black
        }
        if let opacity = property("opacity", .opacity), opacity.type == .float, opacity.floatValue > 0, opacity.floatValue < 1 { result.color.a = UInt8(opacity.floatValue * 255) }
        materials[ObjectIdentifier(source)] = scene.materials.count
        scene.materials.append(result)
        return scene.materials.count - 1
    }

    private mutating func picture(_ property: MDLMaterialProperty) -> Int? {
        guard property.type == .texture, let texture = property.textureSamplerValue?.texture else { return nil }
        if let known = pictures[ObjectIdentifier(texture)] { return known }
        guard let image = texture.imageFromTexture()?.takeUnretainedValue() else { return nil }
        pictures[ObjectIdentifier(texture)] = scene.pictures.count
        scene.pictures.append(ImportScene.Picture(name: (ImportFiles.name(of: texture.name) as NSString).deletingPathExtension, image: PixelImage(image)))
        return scene.pictures.count - 1
    }
}
