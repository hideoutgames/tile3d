import Foundation
import simd

/// Turns the shapes that only a game needs into layers that things bump into.
nonisolated extension ImportBuilder {
    /// There are as many colors to tell them apart.
    private static let mostCollisions = Collision.Hue.allCases.count
    /// The export writes a mesh for every shape, unless there are more than this.
    private static let mostSeparateShapes = 64

    // MARK: Finding

    /// Takes everything that is there to bump into out of the model.
    mutating func findColliders() {
        let hues = scene.materials.map { ImportCollider.hue(ofMaterial: $0.name) }
        let above = inherited { name in ImportCollider(named: name).flatMap { $0.isShown ? nil : $0 } }
        var marks = parts.map { part -> ImportCollider? in
            let materials = Set(part.polygons.map(\.material)), hue = materials.count == 1 ? materials.first.flatMap { $0 < 0 ? nil : hues[Int($0)] } : nil
            var mark = ImportCollider(named: part.name) ?? part.node.flatMap { above[$0] }
            if let note = part.collider {
                // A note in the file says more than any name.
                var known = mark ?? ImportCollider(name: part.name)
                (known.isConvex, known.isDivided, known.isShown, known.needsOwner) = (note.isConvex, note.isDivided, false, false)
                mark = known
            } else if mark == nil, hue != nil || !scene.isFromHere && ImportCollider.isPlainName(part.name) {
                mark = ImportCollider(name: part.name)
            }
            mark?.hue = hue
            return mark
        }

        var meshes: [String: Int] = [:]
        for index in parts.indices where marks[index]?.isShown != false {
            let name = (marks[index]?.name ?? parts[index].name).lowercased()
            if meshes[name] == nil { meshes[name] = index }
        }
        for index in parts.indices {
            guard var mark = marks[index], let owner = mark.owner else { continue }
            let mesh = Self.names(of: owner).lazy.compactMap { meshes[$0] }.first
            mark.name = mesh.map { marks[$0]?.name ?? parts[$0].name } ?? owner
            marks[index] = mesh == nil && mark.needsOwner ? nil : mark
            // It goes wherever that mesh goes. In files from here it hangs from the right place already.
            if let mesh, !scene.isFromHere { parts[index].node = parts[mesh].node }
        }
        // Somebody who opens nothing but such a shape wants to see it.
        if !scene.isFromHere, marks.allSatisfy({ $0?.isShown == false }) { return }

        var shown: [ImportScene.Part] = []
        for (part, mark) in zip(parts, marks) {
            var part = part
            if let mark {
                part.collider = mark
                colliders.append(part)
                guard mark.isShown else { continue }
                part.name = mark.name
            }
            part.collider = nil
            shown.append(part)
        }
        parts = shown
    }

    /// What a mesh may be called that something is named after: all of it, or without the numbers at its end.
    private static func names(of owner: String) -> [String] {
        var names = [owner.lowercased()]
        for _ in 0..<3 { names.append(stem(of: names[names.count - 1])) }
        return names
    }

    // MARK: Grouping

    /// Shapes with the same name that hang from the same place become a layer together.
    func collisionGroups(_ rig: ImportRig, besides shown: [Group]) -> [Group] {
        guard !colliders.isEmpty else { return [] }
        let basics = colliders.indices.map { index in ["\(bone(of: index, rig) >= 0)", "\(rig.layerMovers[parts.count + index] ?? -1)"] }
        let names = colliders.map { Self.stem(of: $0.collider!.name).lowercased() + ($0.collider!.hue?.rawValue ?? "") }
        func joined(_ key: (Int) -> [String]) -> [[Int]] {
            var places: [[String]: Int] = [:], result: [[Int]] = []
            for index in colliders.indices {
                if let known = places[key(index)] {
                    result[known].append(index)
                } else {
                    places[key(index)] = result.count
                    result.append([index])
                }
            }
            return result
        }
        var found = joined { basics[$0] + [names[$0], "\(carrier(of: $0, rig) ?? -1)"] }, isNamed = true
        if found.count > Self.mostCollisions { found = joined { basics[$0] + [names[$0]] } }
        if found.count > Self.mostCollisions { (found, isNamed) = (joined { basics[$0] }, false) }

        var unused = Collision.Hue.allCases.filter { hue in !colliders.contains { $0.collider!.hue == hue } }, taken = UniqueNames()
        for group in shown { _ = taken.next(group.name, fallback: "") }
        let known = Set(shown.map { $0.name.lowercased() }), standard = String(localized: "Collision")
        let bases = found.map { group in
            // Within a scene, the number only tells the shapes of its objects apart.
            let name = colliders[group[0]].collider!.name, isNumbered = group.count == 1 && home == nil
            return isNamed ? (isNumbered ? name : Self.stem(of: name)).trimmingCharacters(in: .whitespacesAndNewlines) : ""
        }
        return zip(found, bases).map { group, base in
            var name = base.isEmpty ? standard : base
            if known.contains(name.lowercased()) {
                name = found.count == 1 ? standard : String(localized: "\(base) Collision")
            } else if bases.count(where: { Self.stem(of: $0).lowercased() == Self.stem(of: base).lowercased() }) > 1, let carrier = carrier(of: group[0], rig), !scene.nodes[carrier].name.isEmpty {
                // In every object of a scene they are called the same.
                name = String(localized: "\(scene.nodes[carrier].name) Collision")
            }
            let hue = colliders[group[0]].collider!.hue ?? (unused.isEmpty ? .green : unused.removeFirst())
            return Group(name: taken.next(name, fallback: standard), parts: group, mover: rig.layerMovers[parts.count + group[0]], collision: Collision(hue: hue))
        }
    }

    /// The bone that a shape hangs from as a whole, or -1. No engine bends such a shape, so any other stays with the object.
    private func bone(of collider: Int, _ rig: ImportRig) -> Int32 {
        let hold = rig.holds[parts.count + collider].main(of: colliders[collider].usedPoints)
        return hold.isAlone ? hold.bone : -1
    }

    /// The node that a shape hangs from. All bones of a skeleton count as one.
    private func carrier(of collider: Int, _ rig: ImportRig) -> Int? {
        var next = colliders[collider].node.flatMap { scene.nodes[$0].parent }
        guard bone(of: collider, rig) >= 0 else { return next }
        while let node = next, rig.bones.contains(node) { next = scene.nodes[node].parent }
        return next
    }

    // MARK: Building

    func collisionLayer(_ group: Group, on sheet: Sheet, _ rig: ImportRig) -> ModelLayer {
        var layer = ModelLayer(name: group.name)
        for index in group.parts {
            let bone = bone(of: index, rig)
            for shape in shapes(of: colliders[index], on: sheet) {
                var shape = shape
                if bone >= 0 { shape.updateVertices(shape.vertices.indices) { ($1.bones[0], $1.weights[0]) = (bone, 1) } }
                shape.updateFaces { ($1.uv, $1.bone) = (.zero, bone) }
                layer.mesh.append(shape)
            }
        }
        layer.mesh.transform(by: .identity)
        layer.collision = group.collision
        if !layer.mesh.hasWeights { layer.ignoresBones = true }
        return layer
    }

    private func shapes(of part: ImportScene.Part, on sheet: Sheet) -> [Mesh] {
        let collider = part.collider!
        var pieces = part.shapes(sharesPoints: scene.isFromHere && scene.sharesPoints)
        // The export has done this already, and a shape may touch itself.
        if scene.isFromHere, ImportCollider(named: part.name) != nil, pieces.count <= Self.mostSeparateShapes { pieces = [pieces.flatMap(\.self).sorted()] }
        let meshes = pieces.map { piece in
            var tiles = ImportTiles(paint: ImportPaint(blank: sheet), pixelsPerUnit: 1, isRigid: true)
            tiles.add(part.extracting(piece), hold: ImportRig.Hold())
            return tiles.mesh
        }.filter { !$0.isEmpty }
        guard collider.isConvex, !meshes.allSatisfy(\.isConvex) else { return meshes }
        func hull(_ meshes: [Mesh]) -> Mesh { Mesh(hullAround: meshes.flatMap { $0.vertices.map(\.position) }, sheet: sheet.id) }
        return collider.isDivided ? meshes.map { $0.isConvex ? $0 : hull([$0]) } : [hull(meshes)]
    }
}
