import SwiftUI
import simd

/// Parts that stand on their own in a layer: tiles that hang together and share no point with any others, such as one of several crates.
///
/// They are the smallest things that are taken as a whole. What is selected is still a set of tiles, so everything that works on tiles works on
/// parts as well.
extension ModelingController {
    /// Whether parts are in hand. In a collision these are its shapes, and nothing else can be taken there.
    var takesParts: Bool { elementKind == .object && selection.layers.isEmpty && selection.objects.isEmpty && (editsCollision || !selection.faces.isEmpty) }
    /// Whether whole objects or layers are in hand, and not something inside of one layer.
    var takesWhole: Bool { elementKind == .object && !takesParts }

    /// Takes parts of a layer, whatever tool was active before.
    func select(parts faces: Set<Int>, of layer: UUID) {
        if layer != editor.activeLayer?.id { editor.activateLayer(layer) }
        select(faces: faces)
        elementKind = .object
        selection = ModelSelection(faces: faces)
    }

    /// Goes one level deeper with every tap on the same thing: the object, the layer under the finger, and the part under the finger. Levels
    /// with only one thing in them are left out.
    func goInside(_ hit: Hit) {
        let isInside = hit.object == editor.project.activeObjectID && (!selection.layers.isEmpty || !selection.faces.isEmpty || selection.objects == [hit.object])
        guard isInside else { return select(objects: [hit.object]) }
        let hasLayers = editor.project.layers.count { $0.isEditable && !$0.isCollision && !$0.mesh.isEmpty } > 1
        if hasLayers, selection.faces.isEmpty, !selection.layers.contains(hit.layer) { return select(layers: [hit.layer]) }
        let part = hit.mesh.connected(to: hit.face)
        if part.count < hit.mesh.faces.count { select(parts: part, of: hit.layer) } else if hasLayers { select(layers: [hit.layer]) } else { select(objects: [hit.object]) }
    }

    /// Parts that are mostly inside of a box on the screen.
    func parts(of mesh: Mesh, in area: CGRect, _ touch: CanvasTouch) -> Set<Int> {
        let isInside = mesh.vertices.map { touch.camera.project($0.position, in: touch.size).map(area.contains) ?? false }
        return Set(mesh.pieces.filter { part in
            let points = mesh.vertices(of: Set(part))
            return points.count { isInside[$0] } * 2 >= points.count
        }.joined())
    }

    /// Outlines what is in hand, the same way as whole objects.
    func drawParts(of mesh: Mesh, into frame: inout SceneFrame) {
        guard !selection.faces.isEmpty else { return }
        let colors = frame.colors
        if cache.parts?.revision != mesh.revision || cache.parts?.version != selectionVersion {
            cache.parts = (selectionVersion, mesh.revision, [selection.faces, twins.faces].map { Contour(mesh.extracting($0)) })
        }
        // Shapes of a collision have no picture that would show which one it is.
        if editsCollision { for face in selection.faces where face < mesh.faces.count { frame.overlay.fill(mesh.positions(of: face), colors.selection.opacity(0.18)) } }
        for (contour, share) in zip(cache.parts!.contours, [Float(1), 0.6]) {
            let lines = contour.lines(frame.camera, moved: .identity)
            for (start, end) in lines { frame.overlay.line(start, end, colors.halo.opacity(0.7 * share), width: 6 * share) }
            for (start, end) in lines {
                frame.overlay.line(start, end, colors.selection.opacity(share), width: 3.5 * share)
                frame.overlay.line(start, end, colors.selection.opacity(0.3 * share), width: 2 * share, onTop: true)
            }
        }
    }
}
