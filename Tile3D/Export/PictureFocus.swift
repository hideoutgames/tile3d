import CoreGraphics
import Foundation
import simd

/// What is sharp in a picture that blurs everything else.
nonisolated struct PictureFocus: Equatable, Sendable {
    /// A place in the scene.
    var place: SIMD3<Float>
    /// How far in front of it the surface is that people see. Zero for a place on the surface itself.
    var front: Float = 0
}

/// Finds out what people look at when nobody has chosen a place.
///
/// The middle of a model is somewhere inside of it, or in the air of a room. So this looks at it from all sides, and remembers how far away its
/// surface usually is from there. The answer does not depend on the view, or the blur would come and go while the model turns.
final class FocusFinder {
    private var surface = Surface()
    private var known: (meshes: [Revision], focus: PictureFocus?)?

    func focus(of project: Project) -> PictureFocus? {
        let meshes = project.shownLayers.map(\.layer.mesh.revision)
        if let known, known.meshes == meshes { return known.focus }
        surface.update(project)
        let focus = Self.focus(of: project, on: surface)
        known = (meshes, focus)
        return focus
    }

    private static func focus(of project: Project, on surface: Surface) -> PictureFocus? {
        guard let bounds = project.sceneBounds else { return nil }
        // Something thin that sticks out does not move the middle.
        var sum = SIMD3<Float>.zero, total: Float = 0
        for (_, layer) in project.shownLayers {
            for face in layer.mesh.faces.indices {
                let corners = layer.mesh.positions(of: face), last = corners[corners.count - 1]
                let area = simd_length(cross(corners[2] - corners[0], last - corners[1]))
                sum += corners.reduce(.zero, +) / Float(corners.count) * area
                total += area
            }
        }
        let middle = total > 0 ? sum / total : (bounds.min + bounds.max) / 2, size = (bounds.max - bounds.min) / 2
        let wide = simd_length(SIMD2(size.x, size.z)), far = simd_length(size) * 4 + 1
        var fronts: [Float] = []
        for step in 0..<8 {
            let camera = OrbitCamera(target: middle, yaw: (Float(step) + 0.5) / 8 * 2 * .pi, pitch: 0.4)
            for (x, y) in [(Float(0), Float(0)), (-0.25, -0.2), (0.25, -0.2), (-0.25, 0.2), (0.25, 0.2)] {
                let start = middle + camera.right * (x * wide) + camera.up * (y * (wide * sin(camera.pitch) + size.y * cos(camera.pitch)))
                guard let place = surface.place(Ray(origin: start + camera.back * far, direction: -camera.back), in: project) else { continue }
                fronts.append(dot(place - middle, camera.back))
            }
        }
        return PictureFocus(place: middle, front: fronts.isEmpty ? 0 : fronts.sorted()[fronts.count / 2])
    }
}

nonisolated extension Surface {
    /// The first place that a ray meets where a tile has a pixel. Holes and clear pixels let it through.
    func place(_ ray: Ray, in project: Project) -> SIMD3<Float>? {
        var ray = ray
        for _ in 0..<32 {
            guard let spot = spot(ray) else { return nil }
            if let color = project.sheet(spot.sheet)?.composite[spot.at.pixel.x, spot.at.pixel.y], color.a > 127 { return spot.position }
            ray.origin = spot.position + ray.direction * 1e-3
        }
        return nil
    }
}

extension SceneFrame {
    /// The place on the model at a point of the view, with everything where it is at this moment.
    func place(at point: CGPoint, in size: CGSize) -> SIMD3<Float>? {
        var posed = project
        for body in bodies {
            guard let object = posed.objects.firstIndex(where: { $0.id == body.object }) else { continue }
            let joints = Dictionary(zip(body.bones, body.joints)) { first, _ in first }
            for layer in body.layers {
                guard let index = posed.objects[object].layers.firstIndex(where: { $0.id == layer.id }) else { continue }
                var mesh = layer.mesh
                let move = body.moves[layer.id]
                if move != nil || !joints.isEmpty {
                    mesh.updateVertices(mesh.vertices.indices) { _, vertex in
                        var place = SIMD3<Float>.zero, total: Float = 0
                        for slot in 0..<4 where vertex.weights[slot] > 0 {
                            guard let joint = joints[Int(vertex.bones[slot])] else { continue }
                            place += joint.transform(point: vertex.position) * vertex.weights[slot]
                            total += vertex.weights[slot]
                        }
                        if total > 0 { vertex.position = place / total }
                        if let move { vertex.position = move.transform(point: vertex.position) }
                    }
                }
                posed.objects[object].layers[index].mesh = mesh
            }
        }
        var surface = Surface()
        surface.update(posed)
        return surface.place(camera.ray(through: point, in: size), in: posed)
    }
}
