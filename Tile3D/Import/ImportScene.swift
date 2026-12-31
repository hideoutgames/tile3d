import Foundation
import simd

/// What a 3D file says, in the same words for every format. A reader only translates its file into this, and `ImportBuilder`
/// makes a project from it.
nonisolated struct ImportScene: Sendable {
    /// A place that parts and bones hang from.
    nonisolated struct Node: Sendable {
        var name = ""
        /// Comes before its children.
        var parent: Int?
        /// Where it is inside of its parent while nothing moves.
        var place = simd_float4x4.identity
        /// Holds a whole object of a scene. Only files of this app say so.
        var isObject = false
    }

    /// A mesh as the file has it, with points in the space of its node.
    nonisolated struct Part: Sendable {
        var name = ""
        var node: Int?
        var points: [SIMD3<Float>] = []
        var corners: [Corner] = []
        var polygons: [Polygon] = []
        var skin: Skin?
        /// Set when the file says that things bump into it. The names tell the rest.
        var collider: ImportCollider?

        var triangleCount: Int { polygons.reduce(0) { $0 + Int($1.count) - 2 } }

        /// Adds a polygon with counterclockwise corners. Leaves out what has fewer than three.
        ///
        /// `normals` are the directions that the file gives its corners.
        mutating func add(_ new: some Collection<Corner>, material: Int, normals: [SIMD3<Float>] = []) {
            guard new.count > 2 else { return }
            var polygon = Polygon(start: Int32(corners.count), count: Int32(new.count), material: Int32(material))
            if let first = normals.first, normals.count == new.count, normals.allSatisfy({ simd_distance_squared($0, first) < 1e-6 }) { polygon.facing = first }
            polygons.append(polygon)
            corners += new
        }
    }

    nonisolated struct Corner: Sendable {
        /// From 0 to 1 across the picture, starting at its top left. Goes on beyond that where the picture repeats.
        var uv = SIMD2<Float>.zero
        var point: Int32
        var color = RGBA.white
    }

    /// Some corners in a row. The material is -1 when there is none.
    nonisolated struct Polygon: Sendable {
        var start: Int32
        var count: Int32
        var material: Int32
        /// Where all of it looks, if the file gives every corner the same direction. Both halves of a bent quad have the
        /// same one, which is how they find each other again.
        var facing = SIMD3<Float>.zero
    }

    /// What holds a part to its joints.
    nonisolated struct Skin: Sendable {
        /// Positions in `nodes`.
        var joints: [Int]
        /// Lead from the points of the part into the space of every joint, at the moment when the joints took hold of it.
        var inverses: [simd_float4x4]
        /// One for every point.
        var influences: [Influence]
    }

    /// Positions in the joints of a skin, and how strongly each of them pulls.
    nonisolated struct Influence: Sendable {
        var joints = SIMD4<Int32>.zero
        var weights = SIMD4<Float>.zero

        init() {}

        /// Keeps the strongest four.
        init(_ all: some Sequence<(joint: Int, weight: Float)>) {
            let known = all.filter { $0.weight > 0 && $0.weight.isFinite }.sorted { $0.weight > $1.weight }.prefix(4)
            let total = known.reduce(0) { $0 + $1.weight }
            for (slot, item) in known.enumerated() { (joints[slot], weights[slot]) = (Int32(clamping: item.joint), item.weight / total) }
        }
    }

    /// How a surface looks. Colors are the way people see them on a screen, not the amounts of light that many files store.
    nonisolated struct Material: Sendable {
        enum Alpha: Sendable, Equatable {
            case opaque, cutout(Float), clear
            /// The file does not say, so the picture has to tell.
            case unknown
        }
        /// What a picture does beyond its edges.
        enum Wrap: Sendable { case repeats, mirrors, stays }

        var name = ""
        /// Multiplied with the picture, or the color of the whole surface without one.
        var color = RGBA.white
        /// A position in `pictures`.
        var picture: Int?
        var alpha = Alpha.opaque
        /// What shines by itself.
        var light = RGBA.black
        var lightPicture: Int?
        var across = Wrap.repeats
        var down = Wrap.repeats
        /// The file wants to see every pixel, which is a sure sign of pixel art.
        var isSharp = false
    }

    nonisolated struct Picture: Sendable {
        var name: String
        /// PNG, JPEG or whatever else the system can read. Empty when the file was not there.
        var data = Data()
        /// What the file of the picture is called, if it is one of its own.
        var file: String?
        /// Set when it needs no reading any more.
        var image: PixelImage?
        /// Set for a picture that is a finished sheet of tiles already.
        var tileSize: Int?
        /// Whether it is a sheet of this app that was brought back.
        var isRestored = false
        /// Set when it is the texture of unwrapped faces.
        var unwrapping: Unwrapping?
    }

    nonisolated struct Motion: Sendable {
        var name: String
        /// Nil when the file does not say.
        var loops: Bool?
        /// Frames in a second, where the file says so.
        var rate: Double?
        /// The part of the time that belongs to it, in seconds. Nil for all of it.
        var range: ClosedRange<Double>?
        /// By position in `nodes`.
        var tracks: [Int: Track] = [:]
    }

    var nodes: [Node] = []
    private(set) var parts: [Part] = []
    var materials: [Material] = []
    var pictures: [Picture] = []
    var motions: [Motion] = []
    /// Turns and scales everything so that y is up, the front looks along positive z, and one unit is as long as the file means it.
    var space = simd_float4x4.identity
    /// The sizes that a whole model can have in this format. Anything else must have been made in another unit.
    var sizes: ClosedRange<Float> = 0.1...100

    /// Written by this app, whose skeletons always begin with a joint that never moves.
    var isFromHere = false
    /// Polygons that belong together have the same points in this format. Others repeat them wherever a surface has an edge.
    var sharesPoints = false

    /// More than this takes too long to draw and to edit.
    static let largestModel = 100_000
    /// Nothing sensible hangs from as many others as this.
    static let deepestNode = 200
    private var triangleCount = 0

    mutating func add(_ part: Part) throws {
        guard !part.polygons.isEmpty else { return }
        try reserve(part.triangleCount)
        parts.append(part)
    }

    /// Looks for pictures that the file does not mention, but that were chosen along with it.
    mutating func addLoosePictures(from files: ImportFiles) {
        func hasPicture(_ material: Material) -> Bool { material.picture.map { pictures.indices.contains($0) && (pictures[$0].image != nil || !pictures[$0].data.isEmpty) } ?? false }
        // Without places on a picture there is no use for one.
        guard !materials.contains(where: hasPicture), parts.contains(where: { part in part.corners.contains { $0.uv != part.corners[0].uv } }) else { return }
        let name = files.file.deletingPathExtension().lastPathComponent
        func add(_ names: [String]) -> Int? {
            guard let url = files.picture(named: names), let data = ImportFiles.read(url) else { return nil }
            let name = url.deletingPathExtension().lastPathComponent
            if let known = pictures.firstIndex(where: { $0.name == name && !$0.data.isEmpty }) { return known }
            pictures.append(Picture(name: name, data: data))
            return pictures.count - 1
        }
        if materials.isEmpty, let picture = add([name]) {
            materials = [Material(picture: picture, alpha: .unknown)]
            for part in parts.indices { for polygon in parts[part].polygons.indices { parts[part].polygons[polygon].material = 0 } }
        }
        for index in materials.indices {
            let lost = materials[index].picture.flatMap { pictures.indices.contains($0) ? pictures[$0].name : nil }
            if let picture = add([lost, materials[index].name, name].compactMap(\.self)) { (materials[index].picture, materials[index].color) = (picture, .white) }
        }
    }

    /// The files of all pictures that some part should show, but that nobody has found.
    var missingPictures: [String] {
        let used = Set(parts.flatMap { part in part.collider == nil ? Set(part.polygons.map(\.material)) : [] }).filter { materials.indices.contains(Int($0)) }.sorted()
        var result: [String] = []
        for picture in used.compactMap({ materials[Int($0)].picture }) where pictures.indices.contains(picture) {
            if let file = pictures[picture].file, pictures[picture].data.isEmpty, !file.isEmpty, !result.contains(file) { result.append(file) }
        }
        return result
    }

    /// No name needs to be longer than this, and some files have whole books in there.
    mutating func shortenNames() {
        func shorten(_ name: inout String) { if name.utf8.count > 100 { name = String(name.prefix(100)) } }
        for index in nodes.indices { shorten(&nodes[index].name) }
        for index in parts.indices { shorten(&parts[index].name) }
        for index in materials.indices { shorten(&materials[index].name) }
        for index in pictures.indices { shorten(&pictures[index].name) }
        for index in motions.indices { shorten(&motions[index].name) }
    }

    mutating func updateCorners(_ change: (inout Corner) -> Void) {
        for part in parts.indices { for corner in parts[part].corners.indices { change(&parts[part].corners[corner]) } }
    }

    mutating func updateParts(_ change: (inout Part, Int) -> Void) { for index in parts.indices { change(&parts[index], index) } }

    mutating func updateSkin(of part: Int, _ change: (inout Skin) -> Void) {
        if parts[part].skin != nil { change(&parts[part].skin!) }
    }

    /// Stops early when a file has too many triangles.
    private mutating func reserve(_ count: Int) throws {
        triangleCount += count
        if triangleCount > Self.largestModel { throw ImportError.tooLarge }
    }
}

nonisolated extension RGBA {
    /// Takes amounts of light, which is how most files store colors, and gives the color that people see.
    init(light: SIMD4<Float>) {
        func byte(_ value: Float) -> UInt8 {
            guard value > 0 else { return 0 }
            return RGBA.byte(value <= 0.0031308 ? value * 12.92 : 1.055 * pow(value, 1 / 2.4) - 0.055)
        }
        self.init(r: byte(light.x), g: byte(light.y), b: byte(light.z), a: RGBA.byte(light.w))
    }

    /// Takes a color as it looks, with values from 0 to 1.
    init(shown: SIMD4<Float>) { self.init(r: RGBA.byte(shown.x), g: RGBA.byte(shown.y), b: RGBA.byte(shown.z), a: RGBA.byte(shown.w)) }

    /// Anything that is no number at all becomes zero.
    private static func byte(_ value: Float) -> UInt8 { value > 0 ? UInt8((min(value, 1) * 255).rounded()) : 0 }

    static func * (a: RGBA, b: RGBA) -> RGBA {
        if a == .white { return b }
        if b == .white { return a }
        func mix(_ a: UInt8, _ b: UInt8) -> UInt8 { UInt8((Int(a) * Int(b) + 127) / 255) }
        return RGBA(r: mix(a.r, b.r), g: mix(a.g, b.g), b: mix(a.b, b.b), a: mix(a.a, b.a))
    }

    var brightest: UInt8 { max(r, g, b) }
}
