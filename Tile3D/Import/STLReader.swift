import Foundation
import simd

/// Reads STL files, which only know triangles. They come from the world of 3D printing, where z is up and the front looks along
/// negative y.
nonisolated enum STLReader {
    static func read(_ data: Data) throws -> ImportScene {
        var scene = ImportScene()
        scene.space = .zUp
        // Printed things are measured in millimeters.
        scene.sizes = 0.1...20
        let count = data.count >= 84 ? Int(data.withUnsafeBytes { UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: 80, as: UInt32.self)) }) : 0
        // Binary files may begin with the word that text files begin with, so only the size tells.
        if count > 0, data.count >= 84 + count * 50, data.count - 84 - count * 50 < 1024 || !data.starts(with: Data("solid".utf8)) {
            try readTriangles(data, count: count, into: &scene)
        } else {
            try TextReader.read(data) { try readText(&$0, into: &scene) }
        }
        return scene
    }

    private static func readTriangles(_ data: Data, count: Int, into scene: inout ImportScene) throws {
        guard count <= ImportScene.largestModel else { throw ImportError.tooLarge }
        var part = ImportScene.Part()
        part.points.reserveCapacity(count * 3)
        data.withUnsafeBytes { bytes in
            for triangle in 0..<count {
                for corner in 0..<3 {
                    // The direction comes first, which nobody needs.
                    let start = 84 + triangle * 50 + 12 + corner * 12
                    func number(_ index: Int) -> Float { Float(bitPattern: UInt32(littleEndian: bytes.loadUnaligned(fromByteOffset: start + index * 4, as: UInt32.self))) }
                    part.points.append(SIMD3(number(0), number(1), number(2)))
                }
                let first = Int32(triangle * 3)
                part.add((first..<first + 3).map { ImportScene.Corner(point: $0) }, material: -1)
            }
        }
        try scene.add(part)
    }

    private static func readText(_ text: inout TextReader, into scene: inout ImportScene) throws {
        guard text.skip("solid") else { throw ImportError.unreadable }
        var part = ImportScene.Part(name: text.rest())
        while !text.isAtEnd {
            text.skipLine()
            if text.skip("vertex") {
                part.points.append(SIMD3(text.number() ?? .nan, text.number() ?? .nan, text.number() ?? .nan))
                let count = Int32(part.points.count)
                if count % 3 == 0 { part.add((count - 3..<count).map { ImportScene.Corner(point: $0) }, material: -1) }
                if part.polygons.count > ImportScene.largestModel { throw ImportError.tooLarge }
            } else if text.skip("solid") {
                try scene.add(part)
                part = ImportScene.Part(name: text.rest())
            }
        }
        try scene.add(part)
    }
}

nonisolated extension simd_float4x4 {
    /// Turns a space where z is up so that y is. What looked along negative y looks at the viewer then.
    static let zUp = simd_float4x4(SIMD4(1, 0, 0, 0), SIMD4(0, 0, -1, 0), SIMD4(0, 1, 0, 0), SIMD4(0, 0, 0, 1))
}
