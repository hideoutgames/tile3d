import CoreGraphics
import Foundation
import simd

/// A cut out part of a larger view, in the coordinates that the graphics chip uses.
nonisolated struct SceneWindow: Equatable {
    /// Width divided by height of the whole view.
    let viewAspect: Float
    let center: SIMD2<Float>
    let scale: SIMD2<Float>

    init(area: CGRect, in size: CGSize) {
        viewAspect = Float(size.width / max(size.height, 1))
        center = SIMD2(Float(area.midX / max(size.width, 1)) * 2 - 1, 1 - Float(area.midY / max(size.height, 1)) * 2)
        scale = SIMD2(Float(size.width / max(area.width, 1)), Float(size.height / max(area.height, 1)))
    }

    private init(viewAspect: Float, center: SIMD2<Float>, scale: SIMD2<Float>) {
        (self.viewAspect, self.center, self.scale) = (viewAspect, center, scale)
    }

    /// Everything.
    init(aspect: Float) { self.init(viewAspect: aspect, center: .zero, scale: .one) }

    /// Moves and enlarges the cut out part until it fills the image.
    var matrix: simd_float4x4 {
        simd_float4x4(scale: SIMD3(scale, 1)) * simd_float4x4(translation: SIMD3(-center, 0))
    }

    /// The same view with more around it. A margin of 0.1 adds a tenth on every side.
    func expanded(by margin: Float) -> SceneWindow {
        SceneWindow(viewAspect: viewAspect, center: center, scale: scale / (1 + 2 * margin))
    }

    /// A smaller part of this window, for drawing large pictures piece by piece.
    func part(_ area: CGRect, in size: CGSize) -> SceneWindow {
        let inner = SceneWindow(area: area, in: size)
        return SceneWindow(viewAspect: viewAspect, center: center + inner.center / scale, scale: scale * inner.scale)
    }
}

/// Where the sun stands and what it does.
nonisolated struct SceneLight: Equatable, Sendable {
    /// Horizontal angle. Zero shines from positive z.
    var yaw: Float = -0.49
    var pitch: Float = 0.88
    /// How wide the edge of a shadow gets for every unit between a surface and what covers it.
    var softness: Float = 0.09
    var castsShadows = true
    /// Darkens the ground below the model as well, not only the model itself.
    var shadesGround = true

    var direction: SIMD3<Float> { SIMD3(sin(yaw) * cos(pitch), sin(pitch), cos(yaw) * cos(pitch)) }

    /// A faint light from the side, so that no two sides of a block look the same.
    var fill: SIMD3<Float> { simd_normalize(SIMD3(sin(yaw + 1.46), 0.1, cos(yaw + 1.46))) }
}

/// One image of the scene, described by values only.
struct SceneFrame {
    var project: Project
    var camera: OrbitCamera
    /// The plane that tiles are drawn on. Its grid shows in addition to the floor when it is another one.
    var plane: WorkPlane
    var planeOpacity: Float = 1
    /// A plane that is on its way out.
    var fadingPlane: WorkPlane?
    var fadingPlaneOpacity: Float = 0
    var overlay = SceneOverlay()
    /// Shows every color exactly as it was painted when off.
    var isLit = true
    /// From 0 by day to 1 at night.
    var night: Float = 0
    /// Lights that somebody has put into the scene. Renders have them, and the canvas only for as long as one of them is in hand.
    var lights: [RenderLight] = []
    var light = SceneLight()
    /// Model space matrices per bone, in skeleton order. Nil at rest.
    var bones: [simd_float4x4]?
    var layerTransforms: [UUID: simd_float4x4] = [:]
    /// How other objects than the active one are posed. Those without an entry are at rest.
    var objectPoses: [UUID: (TrackTarget) -> Pose] = [:]
    /// Shows whole objects somewhere else while they are being dragged.
    var objectTransforms: [UUID: simd_float4x4] = [:]
    /// The picture that each moving tile of a sheet shows. Sheets without an entry show the first ones.
    var pictures: [UUID: [Int]] = [:]
    /// How much there is of light that gets darker and brighter by itself.
    var levels = LightLevels.full
    /// Layers other than these are dimmed when set.
    var focusedLayer: UUID?
    /// How strongly the edges of tiles are drawn, from 0 to 1.
    var edgeOpacity: Float = 0
    /// Whether smooth tiles have them as well. That is only for whoever works on single ones.
    var showsSmoothEdges = false
    /// The side of a cell of the grid.
    var gridLength: Float = 1
    var snapStep: Float = 0
    /// Adds grids that stand on the floor, from the front and from the side.
    var showsVerticalGrid = false
    /// Draws only a part of the view.
    var window: SceneWindow?
    /// Shows a finished picture in a part of the canvas.
    var picture: FramedPicture?
    /// Shows a sheet in the corner of a finished picture.
    var card: SheetCard?
    /// Blurs what is not at one distance, and lets far parts fade. Only finished pictures do that.
    var depth: PictureDepth?
    /// The air of a finished picture, which comes from its depth.
    var fog: SceneFog?
    /// Pictures to build from, with the farthest one first.
    var references: [StandingPicture] = []
    var colors: CanvasColors
}

extension WorkPlane {
    /// Whether this is the floor that every grid starts from.
    var isFloor: Bool { orientation == .floor && abs(height) < 1e-4 }
}

extension SceneFrame {
    /// Shows the model in a pose instead of at rest.
    mutating func apply(_ pose: (TrackTarget) -> Pose) {
        if project.hasRig {
            bones = project.skeleton.skinMatrices { pose(.bone($0)) }
            for index in project.layers.indices { project.layers[index].mesh = RigidParts.mesh(of: project.layers[index]) }
        }
        layerTransforms = project.layerMatrices { pose(.layer($0)) }
    }
}
