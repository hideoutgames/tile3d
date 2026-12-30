import SwiftUI
import simd

/// Light or shadow that is being brushed onto corners.
struct ShadeStroke {
    var layer: UUID
    var base: Mesh
    /// Tiles that nobody can see stay as they are.
    var hidden: Set<Int> = []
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
        editor.beginChange(tool.stepName)
        editor.activeLayerID = hit.layer
        moveShading(ShadeStroke(layer: hit.layer, base: hit.mesh, hidden: hiddenTiles(of: hit.mesh, layer: hit.layer)), touch)
    }

    func moveShading(_ shading: ShadeStroke, _ touch: CanvasTouch) {
        var shading = shading
        stroke = .shade(shading)
        guard let hit = hit(touch), hit.layer == shading.layer, let index = editor.project.layerIndex(shading.layer) else { return }
        // Close up, a finger is smaller than a tile. The brush reaches all corners from the middle of one even then, and at least the closest
        // one of anything that is larger.
        let face = hit.mesh.faces[hit.face], closest = (0..<face.count).map { simd_distance(hit.mesh.position(face[$0]), hit.point) }.min() ?? 0
        let radius = max(44 * touch.camera.unitsPerPoint(at: hit.point, in: touch.size), tileLength * 0.85, closest * 1.2), mesh = shading.base
        let points = [(hit.point, hit.normal)] + (mirror?.reflections ?? []).map { ($0(hit.point), $0.direction(hit.normal)) }
        var isChanged = false
        for (point, normal) in points {
            for (number, face) in mesh.faces.enumerated() where shading.hidden.isEmpty || !shading.hidden.contains(number) {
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

    /// Bakes soft shadows and light into everything that can be seen and edited. Hidden things do not cast shadows.
    func bakeShading() {
        let layers = editor.project.layers, visible = editor.visibleProject
        guard let bounds = visible.bounds, editor.canEditTiles(of: Set(layers.filter(isShadeable).map(\.id)), then: { self.bakeShading() }) else { return }
        let reach = tileLength * 2
        let tree = TriangleTree(visible.layers.filter(\.isShown).map(\.mesh) + [Self.ground(below: bounds, reach: reach)])
        let light = layers.map { isShadeable($0) ? $0.mesh.openness(among: tree, reach: reach) : [] }
        let strength = 0.3 + shadeStrength * 0.9
        editor.change(StepName("Bake", "circle.lefthalf.filled")) { project in
            for index in layers.indices where isShadeable(layers[index]) {
                project.layers[index].mesh.bake(light[index], strength: strength, of: editor.isolation.seen(layers[index]).faces)
            }
        }
    }

    private func isShadeable(_ layer: ModelLayer) -> Bool { layer.isEditable && !layer.isCollision && !editor.isolation.hides(layer.id, of: editor.project.activeObjectID) }

    /// Most models stand on something, which darkens them near the ground.
    private static func ground(below bounds: (min: SIMD3<Float>, max: SIMD3<Float>), reach: Float) -> Mesh {
        let low = bounds.min - reach * 2, high = bounds.max + reach * 2, y = bounds.min.y - reach * 0.02
        var ground = Mesh()
        ground.setFace(
            [SIMD3(low.x, y, high.z), SIMD3(high.x, y, high.z), SIMD3(high.x, y, low.z), SIMD3(low.x, y, low.z)],
            uv: [.zero, .zero, .zero, .zero], sheet: UUID())
        return ground
    }

    var isShaded: Bool { editor.visibleProject.layers.contains { $0.isEditable && $0.mesh.faces.contains(where: \.isTinted) } }

    func clearShading() {
        let layers = editor.project.layers
        editor.change(StepName("Clear Shading", "circle.slash")) { project in
            for index in layers.indices where layers[index].isEditable { project.layers[index].mesh.clearTints(of: editor.isolation.seen(layers[index]).faces) }
        }
    }
}
