import Foundation

/// The JSON part of a glTF 2.0 file. Only holds what Tile3D writes, with the names from the specification.
nonisolated struct GLTF: Encodable, Sendable {
    var asset = Asset()
    var extensionsUsed: [String]?
    var scene = 0
    var scenes: [Scene] = []
    var nodes: [Node] = []
    var meshes: [Mesh] = []
    var materials: [Material] = []
    var textures: [Texture] = []
    var images: [Image] = []
    var samplers = [TextureSampler()]
    var skins: [Skin]?
    var animations: [Animation]?
    var accessors: [Accessor] = []
    var bufferViews: [BufferView] = []
    var buffers: [Buffer] = []

    nonisolated struct Asset: Encodable, Sendable {
        var version = "2.0"
        var generator = "Tile3D"
    }

    nonisolated struct Scene: Encodable, Sendable {
        var name: String
        var nodes: [Int]
    }

    nonisolated struct Node: Encodable, Sendable {
        var name: String
        var translation: [Double]?
        var mesh: Int?
        var skin: Int?
        var children: [Int]?
        var extras: Extras?

        nonisolated struct Extras: Encodable, Sendable {
            /// A note for engines that make a body out of a mesh: "convex" when no connected part of it has a dent, or "mesh".
            var collision: String?
            /// A note for this app: "object" for a node that holds a whole object of a scene.
            var kind: String?
        }
    }

    nonisolated struct Mesh: Encodable, Sendable {
        var name: String
        var primitives: [Primitive]
    }

    nonisolated struct Primitive: Encodable, Sendable {
        var attributes: [String: Int]
        var indices: Int
        var material: Int?
    }

    nonisolated struct Material: Encodable, Sendable {
        var name: String
        var pbrMetallicRoughness: Surface
        var alphaMode: String
        var alphaCutoff: Double?
        var doubleSided: Bool
        var emissiveTexture: TextureReference?
        var emissiveFactor: [Double]?
        var extensions: Extensions?

        nonisolated struct Surface: Encodable, Sendable {
            var baseColorTexture: TextureReference?
            var baseColorFactor: [Double]?
            var metallicFactor = 0.0
            var roughnessFactor = 1.0
        }

        nonisolated struct Extensions: Encodable, Sendable {
            static let unlitName = "KHR_materials_unlit", strengthName = "KHR_materials_emissive_strength"

            /// The specification does not allow both on the same material.
            var unlit: Unlit?
            var strength: Strength?

            nonisolated struct Unlit: Encodable, Sendable {}
            nonisolated struct Strength: Encodable, Sendable { var emissiveStrength: Double }
            private enum CodingKeys: String, CodingKey { case unlit = "KHR_materials_unlit", strength = "KHR_materials_emissive_strength" }
        }
    }

    nonisolated struct TextureReference: Encodable, Sendable {
        var index: Int
        var extensions: Extensions?

        /// Moves the texture. Tiles that show several pictures jump from one to the next this way.
        nonisolated struct Extensions: Encodable, Sendable {
            static let transformName = "KHR_texture_transform"

            var transform = Transform()

            nonisolated struct Transform: Encodable, Sendable { var offset = [0.0, 0.0] }
            private enum CodingKeys: String, CodingKey { case transform = "KHR_texture_transform" }
        }
    }

    nonisolated struct Texture: Encodable, Sendable {
        var sampler = 0
        var source: Int
    }

    nonisolated struct Image: Encodable, Sendable {
        var name: String
        var mimeType = "image/png"
        var bufferView: Int
    }

    /// Sharp pixels that do not repeat beyond the sheet.
    nonisolated struct TextureSampler: Encodable, Sendable {
        private static let nearest = 9728, clampToEdge = 33071

        var magFilter = nearest
        var minFilter = nearest
        var wrapS = clampToEdge
        var wrapT = clampToEdge
    }

    nonisolated struct Skin: Encodable, Sendable {
        var name: String
        var inverseBindMatrices: Int
        var skeleton: Int
        var joints: [Int]
    }

    nonisolated struct Animation: Encodable, Sendable {
        var name: String
        var channels: [Channel] = []
        var samplers: [Sampler] = []
        var extras: Extras

        /// glTF has no place of its own for this, so it is a note for engines that look for one.
        nonisolated struct Extras: Encodable, Sendable {
            var loop: Bool
            var frameRate: Double
        }

        nonisolated struct Channel: Encodable, Sendable {
            var sampler: Int
            var target: Target
        }

        nonisolated struct Target: Encodable, Sendable {
            var node: Int?
            var path: String
            var extensions: Extensions?

            /// Points to a property that belongs to no node.
            nonisolated struct Extensions: Encodable, Sendable {
                static let pointerName = "KHR_animation_pointer"

                var pointer: Pointer

                nonisolated struct Pointer: Encodable, Sendable { var pointer: String }
                private enum CodingKeys: String, CodingKey { case pointer = "KHR_animation_pointer" }
            }
        }

        nonisolated struct Sampler: Encodable, Sendable {
            var input: Int
            var interpolation: String
            var output: Int
        }
    }

    nonisolated struct Accessor: Encodable, Sendable {
        var bufferView: Int
        var componentType: Component
        var count: Int
        var type: Shape
        /// Doubles, because a rounded bound may lie on the wrong side of the value it stands for.
        var min: [Double]?
        var max: [Double]?

        nonisolated enum Component: Int, Encodable, Sendable { case uint16 = 5123, uint32 = 5125, float = 5126 }

        nonisolated enum Shape: String, Encodable, Sendable {
            case scalar = "SCALAR", vector2 = "VEC2", vector3 = "VEC3", vector4 = "VEC4", matrix4 = "MAT4"

            var width: Int {
                switch self {
                case .scalar: 1
                case .vector2: 2
                case .vector3: 3
                case .vector4: 4
                case .matrix4: 16
                }
            }
        }
    }

    nonisolated struct BufferView: Encodable, Sendable {
        var buffer = 0
        var byteOffset: Int
        var byteLength: Int
        var target: Target?

        nonisolated enum Target: Int, Encodable, Sendable { case vertices = 34962, indices = 34963 }
    }

    nonisolated struct Buffer: Encodable, Sendable { var byteLength: Int }
}
