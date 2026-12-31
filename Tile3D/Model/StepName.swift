import Foundation

/// What a step is called in the list of all steps: the words and the symbol of whatever made it.
nonisolated struct StepName: Codable, Hashable, Sendable {
    /// The words in English. Translations are found with them.
    let text: String
    let symbol: String

    init(_ title: LocalizedStringResource, _ symbol: String) { (text, self.symbol) = (title.key, symbol) }

    var title: LocalizedStringResource { LocalizedStringResource(String.LocalizationValue(text)) }
}

// MARK: Names that several places use

nonisolated extension StepName {
    static let delete = StepName("Delete", "trash")
    static let goBack = StepName("Go Back", "clock.arrow.trianglehead.counterclockwise.rotate.90")
    static let duplicate = StepName("Duplicate", "plus.square.on.square")
    static let paste = StepName("Paste", "doc.on.clipboard")
    static let rename = StepName("Rename", "pencil")
    static let show = StepName("Show or Hide", "eye")
    static let lock = StepName("Lock", "lock")
    static let color = StepName("Color", "paintpalette")
    static let flip = StepName("Flip", "arrow.left.arrow.right")
    static let turn = StepName("Turn", "rotate.right")
    static let merge = StepName("Merge", "arrow.triangle.merge")
    static let group = StepName("Group", "folder.badge.plus")
    static let ungroup = StepName("Ungroup", "folder.badge.minus")
    static let reorder = StepName("Change Order", "arrow.up.arrow.down")

    static let move = StepName("Move", "arrow.up.and.down.and.arrow.left.and.right")
    static let stretch = StepName("Stretch", "arrow.left.and.line.vertical.and.arrow.right")
    static let scale = StepName("Scale", "arrow.up.left.and.arrow.down.right")
    static let extrude = StepName("Extrude", "arrow.up.square")
    static let texture = StepName("Texture", "square.dashed")

    static let mirror = StepName("Mirror", "arrow.left.and.right.righttriangle.left.righttriangle.right")
    static let moveMirror = StepName("Move Mirror", "arrow.left.and.right.righttriangle.left.righttriangle.right")
    static let newLayer = StepName("Move to New Layer", "square.3.layers.3d.top.filled")
    static let addLayer = StepName("Add Layer", "square.3.layers.3d")
    static let addSheet = StepName("Add Sheet", "square.grid.3x3")
    static let exchangeSheet = StepName("Exchange Sheet", "square.grid.3x3.square")
    static let replacePicture = StepName("Replace Picture", "photo.badge.arrow.down")
    static let glow = StepName("Glow", "lightbulb")
    static let camera = StepName("Move Camera", "camera")
    static let modifiers = StepName("Modifiers", "wrench.adjustable")
    static let convert = StepName("Convert to Tiles", "square.grid.2x2")
    static let movingTile = StepName("Moving Tile", "film")
    static let pose = StepName("Pose", "figure.walk")
    static let moveKeys = StepName("Move Keys", "diamond")
    static let speed = StepName("Speed", "gauge.with.dots.needle.67percent")
    static let addBone = StepName("Add Bones", "point.bottomleft.forward.to.point.topright.scurvepath")
    static let weights = StepName("Weights", "paintbrush")

    static let model = StepName("Model", "cube")
    static let sheet = StepName("Sheet", "square.grid.3x3")
    static let scene = StepName("Scene", "square.3.layers.3d")
    static let animation = StepName("Animation", "play.rectangle")
    static let bones = StepName("Bones", "point.3.connected.trianglepath.dotted")
    static let light = StepName("Light", "lightbulb")
    static let level = StepName("Level", "map")
}

// MARK: Finding one

nonisolated extension StepName {
    /// The part of a project that has changed, for steps that nobody has named.
    init(from old: Project, to new: Project) {
        func bitmaps(_ project: Project) -> [Revision] { project.sheets.flatMap(\.bitmaps).map(\.image.revision) }
        func shapes(_ project: Project) -> [Revision] { project.allLayers.map(\.mesh.revision) }
        self = if old.sheets.count != new.sheets.count || bitmaps(old) != bitmaps(new) {
            .sheet
        } else if shapes(old) != shapes(new) {
            new.allLayers.contains { $0.level != nil } && !old.allLayers.elementsEqual(new.allLayers) { $0.level?.revision == $1.level?.revision } ? .level : .model
        } else if old.lights.count != new.lights.count {
            .light
        } else {
            .scene
        }
    }

    /// The same for steps that come out of a file without a name. Only the part that has changed was kept.
    init(_ step: ProjectMemory) { self = step.pixelCount > 0 ? .sheet : step.shapeCount > 0 ? .model : .scene }
}
