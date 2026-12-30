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

    /// What a finger has come to, one inside of the other.
    private enum Level: Equatable { case folder(UUID), object(UUID), layer(UUID), part }

    /// Everything that something on the canvas is inside of, the outermost first. Levels with only one thing in them are left out. So is whatever
    /// is only there in part, because it cannot be taken as a whole.
    private func levels(of hit: Hit) -> [Level] {
        let project = editor.project, isolation = editor.isolation!
        guard let object = project.objects.first(where: { $0.id == hit.object }) else { return [] }
        var result: [Level] = [], count = 1
        // From the inside, because a folder with nothing but another one in it says nothing new.
        for id in project.folders(around: object.id) {
            let inside = project.contents(ofFolder: id)
            guard inside.count > count, inside.allSatisfy(isolation.showsAll(ofObject:)) else { continue }
            (count, result) = (inside.count, [.folder(id)] + result)
        }
        if isolation.showsAll(ofObject: object.id) { result.append(.object(object.id)) }
        let view = project.alone(object), only = object.onlyLayer?.id, pictures = object.layers.filter { $0.isReachable && !$0.isCollision && !$0.mesh.isEmpty }
        for id in view.ancestors(ofLayer: hit.layer).reversed() where id != only && object.layers.contains(where: { $0.id == id && $0.isFolder }) {
            let inside = view.followers(ofLayer: id)
            if pictures.count(where: { inside.contains($0.id) }) > 1, inside.allSatisfy(isolation.showsAll(ofLayer:)) { result.append(.layer(id)) }
        }
        if hit.layer != only, !hit.seen.isPart, pictures.count > 1 || result.isEmpty { result.append(.layer(hit.layer)) }
        // Levels and shapes have no parts, because the next change makes all of their tiles anew.
        let isMade = object.layers.first { $0.id == hit.layer }.map { $0.isMade || $0.shape != nil } == true
        if !isMade, part(under: hit).count < hit.mesh.faces.count || result.isEmpty { result.append(.part) }
        return result
    }

    private func part(under hit: Hit) -> Set<Int> { hit.seen.connected(to: hit.face) }

    /// Whether everything that is selected is in something, or is all of it.
    private func holds(_ level: Level, _ hit: Hit) -> Bool {
        guard !selection.isEmpty else { return false }
        let project = editor.project, owners = selection.objects.union(takesParts ? [project.activeObjectID] : project.owners(of: selection.layers).map(\.id))
        switch level {
        case .folder(let id): return owners.isSubset(of: project.contents(ofFolder: id))
        case .object(let id): return owners == [id]
        case .layer(let id):
            guard selection.objects.isEmpty, owners == [hit.object] else { return false }
            let family = project.family(of: [id])
            return takesParts ? editor.activeLayer.map { family.contains($0.id) } ?? false : selection.layers.isSubset(of: family)
        case .part: return false
        }
    }

    /// Goes one level deeper with every tap on the same thing: a folder, the layer under the finger in there, and the part under the finger. Whoever
    /// is inside of a folder already goes on with the things in there.
    func goInside(_ hit: Hit) {
        let levels = levels(of: hit)
        guard let level = levels.lastIndex(where: { holds($0, hit) }).map({ levels[min($0 + 1, levels.count - 1)] }) ?? levels.first else { return }
        switch level {
        case .folder(let id):
            select(objects: editor.project.contents(ofFolder: id))
            editor.heldFolder = id
            editor.tellAboutFolder()
        case .object(let id): select(objects: [id])
        case .layer(let id): select(layers: [id])
        case .part: select(parts: part(under: hit), of: hit.layer)
        }
    }

    /// Parts that are mostly inside of a box on the screen.
    func parts(of seen: SeenMesh, in mesh: Mesh, _ area: CGRect, _ touch: CanvasTouch) -> Set<Int> {
        let isInside = mesh.vertices.map { touch.camera.project($0.position, in: touch.size).map(area.contains) ?? false }
        return Set(seen.pieces.filter { part in
            let points = mesh.vertices(of: Set(part))
            return points.count { isInside[$0] } * 2 >= points.count
        }.joined())
    }

    /// Outlines what is in hand, the same way as whole objects.
    func drawParts(of mesh: Mesh, into frame: inout SceneFrame) {
        guard !selection.faces.isEmpty else { return }
        let colors = frame.colors, revision = seenLayer?.mesh.revision ?? mesh.revision
        if cache.parts?.revision != revision || cache.parts?.version != selectionVersion {
            cache.parts = (selectionVersion, revision, [selection.faces, seen(twins).faces].map { Contour(mesh.extracting($0)) })
        }
        // Shapes of a collision have no picture that would show which one it is.
        if editsCollision { for face in selection.faces where face < mesh.faces.count { frame.overlay.fill(mesh.positions(of: face), colors.selection.opacity(0.18)) } }
        for (contour, share) in zip(cache.parts!.contours, [Float(1), 0.6]) {
            let paths = contour.paths(frame.camera, in: canvasSize, moved: .identity)
            for path in paths { frame.overlay.path(path, colors.halo.opacity(0.7 * share), width: 6 * share) }
            for path in paths {
                frame.overlay.path(path, colors.selection.opacity(share), width: 3.5 * share)
                frame.overlay.path(path, colors.selection.opacity(0.3 * share), width: 2 * share, onTop: true)
            }
        }
    }
}
