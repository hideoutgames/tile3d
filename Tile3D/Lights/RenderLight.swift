import Foundation
import simd

/// A light that somebody has put into the scene. It only shines in renders: games light models themselves, so no file of a model has it.
nonisolated struct RenderLight: Equatable, Identifiable, Sendable {
    var id = UUID()
    var name: String
    var isVisible = true
    var place: SIMD3<Float>
    /// Where the middle of its cone points.
    var direction = SIMD3<Float>(0, -1, 0)
    /// How wide the cone is, in degrees. Nil for a light that shines everywhere.
    var cone: Float?
    var color = RenderLight.colors[0]
    /// How far away things still look bright, in units of the scene. A light that is stronger gets farther.
    var reach: Float = 4
    /// How it gets darker and brighter by itself.
    var motion: LightMotion?

    static let cones: ClosedRange<Float> = 10...150
    static let reaches: ClosedRange<Float> = 0.25...128
    /// Warm and cool light, which go well together.
    static let colors = [RGBA(r: 255, g: 216, b: 164, a: 255), RGBA(r: 150, g: 190, b: 255, a: 255)]

    /// The radius of the lamp itself. Shadows get softer the larger it is.
    var radius: Float { min(max(reach * 0.05, 0.04), 0.6) }

    /// Points the cone at a place.
    mutating func aim(at target: SIMD3<Float>) {
        let way = target - place, length = simd_length(way)
        if length > 1e-3 { direction = way / length }
    }
}

nonisolated extension RenderLight: Codable {
    private enum CodingKeys: String, CodingKey { case id, name, isVisible, place, direction, cone, color, reach, motion }

    /// A light from a newer version may miss something, or have something else in its place. The rest of it is still worth keeping.
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try container.decode(UUID.self, forKey: .id), name: try container.decode(String.self, forKey: .name), place: try container.decode(SIMD3<Float>.self, forKey: .place))
        isVisible = (try? container.decode(Bool.self, forKey: .isVisible)) ?? isVisible
        if let way = try? container.decode(SIMD3<Float>.self, forKey: .direction), simd_length(way) > 1e-3 { direction = simd_normalize(way) }
        cone = (try? container.decode(Float.self, forKey: .cone)).map { min(max($0, Self.cones.lowerBound), Self.cones.upperBound) }
        color = (try? container.decode(RGBA.self, forKey: .color)) ?? color
        reach = (try? container.decode(Float.self, forKey: .reach)).map { min(max($0, Self.reaches.lowerBound), Self.reaches.upperBound) } ?? reach
        motion = try? container.decode(LightMotion.self, forKey: .motion)
    }
}

nonisolated extension Project {
    func light(_ id: UUID?) -> RenderLight? { lights.first { $0.id == id } }

    mutating func updateLight(_ id: UUID, _ change: (inout RenderLight) -> Void) {
        if let index = lights.firstIndex(where: { $0.id == id }) { change(&lights[index]) }
    }

    /// The next free name.
    var nameForLight: String {
        let used = Set(lights.map(\.name))
        var number = lights.count + 1
        while used.contains(String(localized: "Light \(number)")) { number += 1 }
        return String(localized: "Light \(number)")
    }
}
