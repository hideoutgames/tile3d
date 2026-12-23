import SwiftUI
import simd

/// Light or shadow that is being brushed onto corners.
struct ShadeStroke {
    var layer: UUID
    var base: Mesh
    /// How much of the color each corner of a face got so far.
    var amounts: [Int: SIMD4<Float>] = [:]
}

extension ModelingController {
    private static let shadow = RGBA(r: 58, g: 60, b: 92, a: 255)

    private var shade: RGBA {
        switch tool {
        case .shade(.shadow): Self.shadow
        case .shade(.color): shadeColor
        default: .white
        }
    }

    func beginShading(_ touch: CanvasTouch) {
        guard let hit = hit(touch) else { return }
        editor.beginChange()
        editor.activeLayerID = hit.layer
        moveShading(ShadeStroke(layer: hit.layer, base: hit.mesh), touch)
    }

    func moveShading(_ shading: ShadeStroke, _ touch: CanvasTouch) {
        var shading = shading
        stroke = .shade(shading)
        guard let hit = hit(touch), hit.layer == shading.layer, let index = editor.project.layerIndex(shading.layer) else { return }
        let radius = max(44 * touch.camera.unitsPerPoint(at: hit.point, in: touch.size), tileLength * 0.6), mesh = shading.base
        let points = [(hit.point, hit.normal)] + (mirror?.reflections ?? []).map { ($0(hit.point), $0.direction(hit.normal)) }
        var isChanged = false
        for (point, normal) in points {
            for (number, face) in mesh.faces.enumerated() {
                let corners = face.corners
                // Most faces are far away, so this has to be quick.
                guard distance_squared(mesh.vertices[Int(corners.x)].position, point) < 16 * (radius + tileLength) * (radius + tileLength) else { continue }
                var amount = SIMD4<Float>.zero
                for corner in 0..<face.count {
                    let gap = simd_distance(mesh.position(face[corner]), point) / radius
                    if gap < 1 { amount[corner] = (1 - gap * gap) * shadeStrength }
                }
                // Light on one side does not leak around a sharp edge.
                guard amount.max() > 0, dot(mesh.normal(of: number), normal) > 0.3 else { continue }
                let old = shading.amounts[number] ?? .zero, new = simd_max(old, amount)
                if new != old {
                    shading.amounts[number] = new
                    isChanged = true
                }
            }
        }
        guard isChanged else { return }
        stroke = .shade(shading)
        let color = shade
        editor.change { $0.layers[index].mesh.tint(color, amounts: shading.amounts, over: shading.base) }
    }

    // MARK: Whole model

    /// Bakes soft shadows and light into everything that can be edited. Hidden layers do not cast shadows.
    func bakeShading() {
        let layers = editor.project.layers, visible = layers.filter(\.isShown)
        guard let bounds = editor.project.bounds else { return }
        let reach = tileLength * 2
        let tree = TriangleTree(visible.map(\.mesh) + [Self.ground(below: bounds, reach: reach)])
        let light = layers.map { $0.isEditable && !$0.isCollision ? $0.mesh.openness(among: tree, reach: reach) : [] }
        let strength = 0.3 + shadeStrength * 0.9
        editor.change { project in
            for index in layers.indices where layers[index].isEditable && !layers[index].isCollision {
                project.layers[index].mesh.bake(light[index], strength: strength, of: layers[index].mesh.faces.indices)
            }
        }
    }

    /// Most models stand on something, which darkens them near the ground.
    private static func ground(below bounds: (min: SIMD3<Float>, max: SIMD3<Float>), reach: Float) -> Mesh {
        let low = bounds.min - reach * 2, high = bounds.max + reach * 2, y = bounds.min.y - reach * 0.02
        var ground = Mesh()
        ground.setFace(
            [SIMD3(low.x, y, high.z), SIMD3(high.x, y, high.z), SIMD3(high.x, y, low.z), SIMD3(low.x, y, low.z)],
            uv: [.zero, .zero, .zero, .zero], sheet: UUID())
        return ground
    }

    var isShaded: Bool { editor.project.layers.contains { $0.isEditable && $0.mesh.faces.contains(where: \.isTinted) } }

    func clearShading() {
        editor.change { project in
            for index in project.layers.indices where project.layers[index].isEditable {
                project.layers[index].mesh.clearTints(of: project.layers[index].mesh.faces.indices)
            }
        }
    }
}
