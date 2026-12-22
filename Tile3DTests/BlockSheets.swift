@testable import Tile3D

extension Project {
    /// An empty model with four sheets whose tiles measure 18 pixels.
    static func blocks() -> Project {
        var project = Project(layers: [ModelLayer(name: "Layer 1")], sheets: [BuiltInSheet.stone, .sand, .marble, .rock].compactMap { $0.open() }, palette: Palette.standard)
        project.pixelsPerUnit = 18
        return project
    }
}
