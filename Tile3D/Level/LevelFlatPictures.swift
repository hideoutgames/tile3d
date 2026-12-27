import Foundation
import simd

/// Trees and other pictures that stand up are as thin as paper from above. On a map they lie on their back, with their foot in the cell that
/// they belong to, the way every map for a flat game shows them.
nonisolated struct LevelFlatPictures {
    private struct Known {
        var id = UUID()
        var revisions: [Revision]
        var place: simd_float4x4
        var mesh: Mesh
    }

    /// By the layer that they are on.
    private var known: [UUID: Known] = [:]

    /// Adds them to everything that a map shows.
    mutating func add(to project: inout Project) {
        for index in project.objects.indices where project.objects[index].isVisible && project.objects[index].isLevel {
            let object = project.objects[index]
            for indices in object.levelStacks {
                let stack = object.levelStack(indices), revisions = stack.maps.map(\.revision), place = stack.maps[0].placement.matrix
                for (number, layer) in indices.enumerated() where object.layers[layer].isVisible {
                    let id = object.layers[layer].id
                    if known[id]?.revisions != revisions || known[id]?.place != place {
                        known[id] = Known(id: known[id]?.id ?? UUID(), revisions: revisions, place: place, mesh: Self.mesh(of: number, in: stack))
                    }
                    guard let pictures = known[id], !pictures.mesh.isEmpty else { continue }
                    var added = ModelLayer(id: pictures.id, name: "")
                    added.mesh = pictures.mesh
                    project.objects[index].layers.append(added)
                }
            }
        }
    }

    /// The pictures of one layer.
    private static func mesh(of number: Int, in stack: LevelStack) -> Mesh {
        let map = stack.maps[number]
        var pictures: [(place: SIMD2<Int>, paint: LevelPaint)] = []
        map.forEachCell { place, cell in if let paint = map.paint(cell.picture) { pictures.append((place, paint)) } }
        guard !pictures.isEmpty else { return Mesh() }
        // Whatever is farther down on the map is in front, and all of them are above the walls.
        return flat(pictures.sorted { ($0.place.y, $0.place.x) < ($1.place.y, $1.place.x) }, on: Float(highest(of: stack)) + 0.5 + Float(number) * 0.1, in: stack)
    }

    /// No wall of any layer is higher than this, in steps.
    static func highest(of stack: LevelStack) -> Int {
        var result = 0
        for map in stack.maps {
            var own = 0
            // Every corner counts, and layers below may have some as well.
            map.forEachCell { own = max(own, $1.height + 1 + Int((Float(Int($1.rise.max()) + Int($1.lift)) / Float(LevelCell.parts)).rounded(.up))) }
            result = max(result, (map.elevation ?? result) + own)
        }
        return result
    }

    /// Pictures that lie at a height, in steps.
    static func flat(_ pictures: [(place: SIMD2<Int>, paint: LevelPaint)], on height: Float, in stack: LevelStack) -> Mesh {
        var vertices: [Vertex] = [], faces: [Face] = []
        for (index, picture) in pictures.enumerated() {
            let left = Float(picture.place.x), front = Float(picture.place.y + 1), width = Float(picture.paint.columns), depth = Float(picture.paint.rows), level = height + Float(index) / Float(pictures.count) * 0.09
            let first = Int32(vertices.count)
            for corner in [SIMD3(left, level, front), SIMD3(left + width, level, front), SIMD3(left + width, level, front - depth), SIMD3(left, level, front - depth)] {
                vertices.append(Vertex(position: corner * SIMD3(stack.cellLength, stack.stepLength, stack.cellLength)))
            }
            var face = Face(corners: SIMD4(first, first + 1, first + 2, first + 3), uv: .zero, sheet: picture.paint.sheet)
            for (slot, corner) in picture.paint.corners.enumerated() { face.setUV(corner, at: slot) }
            faces.append(face)
        }
        var mesh = Mesh(vertices: vertices, faces: faces)
        if stack.maps[0].placement.matrix != .identity { mesh.transform(by: stack.maps[0].placement.matrix) }
        return mesh
    }
}
