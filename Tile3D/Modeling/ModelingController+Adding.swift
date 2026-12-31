import SwiftUI
import simd

/// More of what is selected: tiles that grow out of it, points and edges in between, and tiles that close what is empty there.
extension ModelingController {
    /// The edges that new tiles hang on: selected ones, or those between selected points.
    var growingEdges: Set<Edge> {
        switch elementKind {
        case .edge: selection.edges
        case .point: linkedEdges
        case .face, .object: []
        }
    }

    /// Edges with a selected point at both ends.
    private var linkedEdges: Set<Edge> {
        guard selection.points.count > 1, let seen = seenLayer else { return [] }
        if let known = cache.linkedEdges, known.version == selectionVersion, known.revision == seen.mesh.revision { return known.edges }
        let edges = Set(cache.edges(of: seen).filter { selection.points.contains($0.a) && selection.points.contains($0.b) })
        cache.linkedEdges = (selectionVersion, seen.mesh.revision, edges)
        return edges
    }

    private func tell(_ text: LocalizedStringResource, _ symbol: String) { editor.notice = Editor.Notice(text: text, symbol: symbol, seconds: 1.8) }

    // MARK: Extrude

    static let extrudeSymbol = "arrow.up.square"

    /// Whether there is anything that can grow. Parts are pulled by their handles, if at all.
    var canExtrude: Bool { elementKind == .object ? gizmo?.pulls.isEmpty == false : !selection.isEmpty }

    var extrudeNeeds: LocalizedStringResource? {
        guard elementKind == .point, growingEdges.isEmpty else { return nil }
        return selection.points.count < 2 ? "Select two points or more" : "Select points next to each other"
    }

    /// Every way that new tiles can go from the selection.
    var ways: Growths {
        guard tool == .select, !takesWhole, !selection.isEmpty, let layer = editor.activeLayer, layer.isEditable else { return Growths() }
        if let known = cache.growths, known.version == selectionVersion, known.revision == layer.mesh.revision { return known.growths }
        let mesh = layer.mesh, table = cache.edgeTable(of: mesh)
        var ways = selection.faces.isEmpty ? mesh.ways(from: growingEdges, table) : mesh.ways(from: selection.faces.filter(mesh.faces.indices.contains), table)
        // A picture that was cut out only gets thicker.
        if takesCutouts { ways.other = ways.main.map { -$0 } }
        cache.growths = (selectionVersion, layer.mesh.revision, ways)
        return ways
    }

    /// Whether the arrows for these ways are the handles right now.
    var showsWays: Bool { extrudes && !ways.all.isEmpty }

    /// Shows an arrow for every way that new tiles can go, or the usual handles again. All around a body they have no way in common, so every side
    /// goes its own one right away.
    func toggleExtruding() {
        if showsWays { return extrudes = false }
        guard canExtrude, extrudeNeeds == nil else { return }
        extrudes = !ways.all.isEmpty
        if !extrudes { extrude() }
    }

    /// Pulls the selection out by one tile, and chooses the way: the one that is seen best, or a way of its own for every side. Points and edges get
    /// new tiles that hang on them.
    func extrude() {
        guard canExtrude, extrudeNeeds == nil, canEdit(then: { self.extrude() }), let mesh = editor.activeLayer?.mesh else { return }
        guard selection.faces.isEmpty else {
            let sides = mesh.sides(of: leading.faces)
            // The two sides of a corner could be moved together, but only at an angle.
            if sides.count == 1, let way = sides[0].way { return extrude(along: way) }
            return extrude(sides, of: mesh)
        }
        if let way = gizmo?.pulls.first { return extrude(along: way) }
        guard let way = growth(from: growingEdges, in: mesh) else { return tell("These edges have no direction in common", Self.extrudeSymbol) }
        extrude(along: way)
    }

    private var pullDepth: Float { takesCutouts ? spriteDepth : tileLength }

    /// Goes one tile along a way.
    func extrude(along way: SIMD3<Float>) {
        guard canEdit(then: { self.extrude(along: way) }), var gizmo else { return }
        gizmo.pulls = [way]
        guard var next = transformation(.pull(0), gizmo, editor.camera) else { return }
        next.change.translation = way * pullDepth
        editor.beginChange(.extrude)
        show(next)
        finishTransforming(next)
        remember()
    }

    /// Where new tiles go from some edges. Of several ways it is the one that people see best right now.
    private func growth(from edges: Set<Edge>, in mesh: Mesh) -> SIMD3<Float>? {
        let shown = edges.sorted { ($0.a, $0.b) < ($1.a, $1.b) }.prefix(64), camera = editor.camera
        func visibility(_ way: SIMD3<Float>) -> Float {
            shown.reduce(0) { sum, edge in
                let from = mesh.position(edge.a), to = mesh.position(edge.b)
                return sum + abs(dot(cross(to - from, way).normalizedOrZero, camera.directionToViewer(from: (from + to) / 2)))
            }
        }
        return mesh.growths(from: edges, cache.edgeTable(of: mesh)).map { ($0, visibility($0)) }.max { $0.1 < $1.1 }?.0
    }

    /// Pulls out tiles that look into several directions, one side after the other.
    private func extrude(_ sides: [(faces: Set<Int>, way: SIMD3<Float>?)], of mesh: Mesh) {
        let mirror = mirror, depth = pullDepth, tile = tileLength, cutouts = mesh.cutouts(among: selection.faces, on: editor.project.sheets)
        // Numbers change with every side, but the places of those that come later stay the same.
        let sides = sides.map { (corners: $0.faces.sorted().map(mesh.positions), cutouts: $0.faces.intersection(cutouts).map(mesh.positions), way: $0.way) }
        var result = mesh, ends: [[SIMD3<Float>]] = []
        for side in sides {
            let places = MeshBuilder(result), faces = Set(side.corners.compactMap(places.face(at:)))
            guard !faces.isEmpty else { continue }
            if let way = side.way {
                let pull = MirroredPull(result, faces: faces, edges: [], along: way, tile: tile, mirror: mirror, cutouts: Set(side.cutouts.compactMap(places.face(at:))))
                let next = pull.moved(by: pull.held(way * depth))
                result = next.mesh
                ends += next.faces.map(result.positions)
            } else {
                let twins = mirror.map { Twins(result, $0) }, all = faces.union(twins?.others(of: faces, twins!.face) ?? [])
                result = result.thickened(all, by: depth).mesh
                ends += faces.map(result.positions)
            }
        }
        inOneStep(.extrude) {
            editor.changeMesh { $0 = result }
            let places = MeshBuilder(result)
            selection = ModelSelection(faces: Set(ends.compactMap(places.face(at:))))
        }
    }

    // MARK: Divide

    static let divide = StepName("Divide", "square.split.2x2")

    var divideNeeds: LocalizedStringResource? { elementKind == .point && selection.points.count < 2 ? "Select two points or more" : nil }

    /// Puts new points in the middle of the selected edges, or of those between the selected points, and divides the tiles there. Selected tiles
    /// become four each. Points across from each other on a tile get an edge between them.
    func divideSelection() {
        guard divideNeeds == nil, canEdit(then: { self.divideSelection() }), let layer = editor.activeLayer, case let mesh = layer.mesh else { return }
        let old = selection, mirror = mirror, own = selection.faces.isEmpty ? growingEdges : Set(selection.faces.filter { $0 < mesh.faces.count }.flatMap { mesh.faces[$0].edges })
        let table = mirror.map { cache.twinTable(of: mesh, $0) }, all = own.union(table?.others(of: own, table!.edge) ?? [])
        guard let division = own.isEmpty ? mesh.linked(everywhere.points) : mesh.divided(at: all, mirror: mirror) else { return tell("Select points on the same tile", Self.divide.symbol) }
        // Every piece of a hidden tile is hidden as well.
        for isolation in [editor.isolation!, scope!] {
            let isHidden = isolation.hiddenTiles(of: layer.id, mesh)
            if !isHidden.isEmpty { isolation.tell(division.origins.map { isHidden[$0] }, about: division.mesh) }
        }
        inOneStep(Self.divide) {
            editor.changeMesh { $0 = division.mesh }
            switch elementKind {
            case .point: if !own.isEmpty { selection = ModelSelection(points: Set(own.compactMap { division.middles[$0] })) }
            case .edge: selection = ModelSelection(edges: Set(own.flatMap { edge in division.middles[edge].map { [Edge(edge.a, $0), Edge($0, edge.b)] } ?? [edge] }))
            case .face, .object: selection = ModelSelection(faces: Set(division.origins.indices.filter { old.faces.contains(division.origins[$0]) }))
            }
        }
        // Whoever divides twice wants the same things divided again.
        isSelectionUsed = false
    }

    // MARK: Fill

    static let fill = StepName("Fill", "square.fill")

    var fillNeeds: LocalizedStringResource? {
        switch elementKind {
        case .point: selection.points.count < 3 ? "Select three points or more" : nil
        case .edge: canFill ? nil : "Select edges at a hole"
        case .face, .object: selection.faces.count < 2 ? "Select tiles with a gap in between" : nil
        }
    }

    /// Closes what is open between the selected things: the hole that some edges are at, what is missing between some tiles, or the space between
    /// some points.
    func fillSelection() {
        guard fillNeeds == nil, canEdit(then: { self.fillSelection() }) else { return }
        if elementKind == .edge { return fillHoles() }
        let faces = leading.faces, points = leading.points, tile = tileLength, mirror = mirror, viewer = editor.camera.directionToViewer(from: selectionBounds.map { ($0.min + $0.max) / 2 } ?? .zero)
        var made: Set<Int> = []
        inOneStep(Self.fill) {
            editor.changeMesh { mesh in
                made = faces.isEmpty ? mesh.fill(points: points, tile: tile, toward: viewer) : mesh.fill(between: faces, tile: tile)
                if let mirror, !made.isEmpty { _ = mesh.addTwins(of: made, across: mirror, bones: bones) }
            }
        }
        if made.isEmpty { tell("Nothing to fill in between", Self.fill.symbol) } else { select(new: made) }
    }

    /// Whether the selected edges have a tile on one side only.
    var canFill: Bool { !borderEdges.isEmpty }
}
