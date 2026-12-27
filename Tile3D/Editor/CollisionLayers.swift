import SwiftUI
import simd

extension Collision.Hue {
    var title: LocalizedStringResource {
        switch self {
        case .green: "Green"
        case .blue: "Blue"
        case .purple: "Purple"
        case .pink: "Pink"
        case .orange: "Orange"
        case .yellow: "Yellow"
        }
    }

    var uiColor: UIColor {
        switch self {
        case .green: .systemGreen
        case .blue: .systemCyan
        case .purple: .systemPurple
        case .pink: .systemPink
        case .orange: .systemOrange
        case .yellow: .systemYellow
        }
    }
}

extension CollisionShape {
    var title: LocalizedStringResource {
        switch self {
        case .automatic: "Automatic"
        case .box: "Box"
        case .simple: "Simple Shape"
        case .exact: "Exact Shape"
        }
    }

    var symbol: String {
        switch self {
        case .automatic: "wand.and.sparkles"
        case .box: "cube"
        case .simple: "diamond"
        case .exact: "scribble.variable"
        }
    }
}

// MARK: Changing

extension Editor {
    /// Adds a collision to an object and goes on with it. One that follows the model can be changed like everything else, and one without a shape
    /// waits for the first one that is drawn.
    func addCollision(_ shape: CollisionShape? = .automatic, to id: UUID) {
        var added: UUID?
        change(StepName("Add Collision", "cube.transparent")) { added = $0.addCollision(shape, to: id) }
        guard let added else { return }
        mode = .model
        CanvasSettings.shared.showsCollisions = true
        if project.object(ofLayer: added)?.layers.first(where: { $0.id == added })?.mesh.isEmpty != false {
            activateLayer(added)
            modeling.tool = modeling.shape
        } else {
            modeling.select(layers: [added])
        }
    }

    /// Adds a ready made shape around the model to a collision, next to what is there, and takes it in hand.
    func addShape(_ shape: CollisionShape, toCollision id: UUID) {
        guard let object = project.object(ofLayer: id) else { return }
        let mesh = object.collisionMesh(shape, sheets: project.sheets)
        mode = .model
        activateLayer(id)
        guard !mesh.isEmpty, let index = project.layerIndex(id) else { return }
        let first = project.layers[index].mesh.faces.count
        modeling.clearSelection()
        changeMesh(StepName("Add Shape", "cube.transparent")) { $0.append(mesh) }
        modeling.select(parts: Set(first..<first + mesh.faces.count), of: id)
    }

    /// Goes back to the model when collisions are hidden, because nobody can work on something that cannot be seen.
    func leaveCollision() {
        guard activeLayer?.isCollision == true else { return }
        activeLayerID = project.topLayer?.id
        validate()
        modeling.clearSelection()
    }
}

// MARK: Drawing

/// The lines and the skin of a collision, ready to be drawn.
struct CollisionPicture {
    struct Style: Equatable {
        var color: SIMD4<Float>
        var isActive: Bool
    }

    let revision: Revision
    let style: Style
    /// Everything at once, because an exact shape of a large model has thousands of lines, and they are needed for every image.
    private var overlay = SceneOverlay()

    init(_ mesh: Mesh, _ style: Style) {
        (revision, self.style) = (mesh.revision, style)
        let normals = mesh.faces.indices.map { mesh.normal(of: $0) }, pairs = EdgeTable(mesh).pairs, isLarge = pairs.count > 4000
        let color = style.color, isActive = style.isActive
        for face in mesh.faces.indices { overlay.fill(mesh.positions(of: face), color.opacity(isActive ? 0.14 : 0.08)) }
        for (edge, faces) in pairs {
            // Lines between flat tiles tell nothing about the shape. With thousands of them, neither do those between tiles that are nearly flat.
            if let second = faces.1, dot(normals[faces.0], normals[second]) > (isLarge ? 0.85 : 0.9999) { continue }
            let start = mesh.position(edge.a), end = mesh.position(edge.b)
            overlay.line(start, end, color.opacity(isActive ? 1 : 0.75), width: isActive ? 2.5 : 1.5)
            // What reaches into the model shines through it.
            if !isLarge { overlay.line(start, end, color.opacity(isActive ? 0.35 : 0.18), width: isActive ? 1.5 : 1, onTop: true) }
        }
    }

    func draw(moved matrix: simd_float4x4, into target: inout SceneOverlay) {
        guard matrix != .identity else { return target.still.append(overlay) }
        var moved = overlay
        for index in moved.solids.indices { moved.solids[index].position = matrix.transform(point: moved.solids[index].position) }
        for index in moved.lines.indices {
            (moved.lines[index].start, moved.lines[index].end) = (matrix.transform(point: moved.lines[index].start), matrix.transform(point: moved.lines[index].end))
        }
        for index in moved.topLines.indices {
            (moved.topLines[index].start, moved.topLines[index].end) = (matrix.transform(point: moved.topLines[index].start), matrix.transform(point: moved.topLines[index].end))
        }
        target.still.append(moved)
    }
}

extension Editor {
    /// Whether people can show and hide collisions right now. In a level, that goes by the tool.
    var offersCollisions: Bool { project.hasCollisions && (mode == .model || mode == .rig || mode == .animate) }

    /// Whether they can be seen. In a level they belong to the tool for them, and are out of the way for everybody who builds.
    var showsCollisions: Bool {
        switch mode {
        case .level: levels.tool.isCollision
        case .model, .rig, .animate: CanvasSettings.shared.showsCollisions
        case .pixel, .export: false
        }
    }

    /// Draws collisions over the model, wherever the model is right now. No picture that leaves the app comes through here.
    func addCollisions(to frame: inout SceneFrame) {
        guard showsCollisions else { return }
        let traits = UITraitCollection(userInterfaceStyle: frame.colors.label.x > 0.5 ? .dark : .light)
        var seen: Set<UUID> = []
        for object in frame.project.objects where object.isVisible {
            for layer in object.layers where layer.isVisible && !layer.mesh.isEmpty {
                guard let collision = layer.collision else { continue }
                seen.insert(layer.id)
                let isActive = mode == .model ? layer.id == activeLayer?.id : mode == .level && levels.tool.isCollision && !layer.isMade, isHeld = object.id == frame.project.activeObjectID
                let place = (frame.objectTransforms[object.id] ?? .identity) * ((isHeld ? frame.layerTransforms[layer.id] : nil) ?? .identity)
                let style = CollisionPicture.Style(color: collision.hue.uiColor.components(traits), isActive: isActive)
                if isHeld, let bones = frame.bones, layer.ignoresBones != true {
                    let named = Dictionary(uniqueKeysWithValues: zip(object.skeleton.bones.map { Int32($0.id) }, bones))
                    CollisionPicture(RigidParts.mesh(of: layer).posed(named, layer: place), style).draw(moved: .identity, into: &frame.overlay)
                    continue
                }
                if let known = collisionPictures[layer.id], known.revision == layer.mesh.revision, known.style == style {
                    known.draw(moved: place, into: &frame.overlay)
                } else {
                    let picture = CollisionPicture(layer.mesh, style)
                    collisionPictures[layer.id] = picture
                    picture.draw(moved: place, into: &frame.overlay)
                }
            }
        }
        if collisionPictures.count > seen.count { collisionPictures = collisionPictures.filter { seen.contains($0.key) } }
    }
}

// MARK: Menus

/// Ready made shapes for a collision. What people draw into it comes from the same tools as everything else.
struct CollisionShapeMenu: View {
    let editor: Editor
    let layer: ModelLayer

    var body: some View {
        let isEmpty = editor.project.object(ofLayer: layer.id)?.isEmpty != false
        Menu {
            ForEach(CollisionShape.allCases, id: \.self) { shape in
                Button { editor.addShape(shape, toCollision: layer.id) } label: { Label { Text(shape.title) } icon: { Image(systemName: shape.symbol) } }
            }
        } label: {
            MenuItemLabel(title: "Add Shape", symbol: "plus", needs: isEmpty ? .objectIsEmpty : nil)
        }
        .menuOrder(.fixed)
        .disabled(isEmpty)
    }
}

/// The color of the outline.
struct CollisionColorMenu: View {
    let editor: Editor
    let layer: ModelLayer

    var body: some View {
        Menu("Color", systemImage: "paintpalette") {
            Picker("Color", selection: Binding { layer.collision?.hue ?? .green } set: { hue in editor.updateLayer(layer.id, .color) { $0.collision?.hue = hue } }) {
                ForEach(Collision.Hue.allCases, id: \.self) { hue in
                    Label { Text(hue.title) } icon: {
                        Image(uiImage: UIImage(systemName: "circle.fill")!.withTintColor(hue.uiColor, renderingMode: .alwaysOriginal))
                    }
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        }
    }
}
