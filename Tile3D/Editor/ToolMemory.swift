import SwiftUI
import simd

/// How the tools of a project were left: the ones that were used last, and what they are set to.
///
/// It is saved next to the project, so that work goes on where it stopped. It is no part of the model, and undo knows
/// nothing about it.
struct ToolMemory: Codable, Equatable {
    /// Which tool was in hand is not part of it, because every project opens with the one for selecting.
    struct Modeling: Codable, Equatable {
        /// Newest first. Each one stands for its group in the palette.
        var latest: [ModelTool]
        var shape: ModelTool
        var solids: [SolidKind: SolidOptions]
        var direction: DrawingPlane.Direction
        var brush: TileBrush
        var recentTiles: [RecentTile]
        /// Only older versions of the app go on with this. Every project opens with whole objects.
        var elementKind: ElementKind
        var selectsThrough: Bool
        /// The same for points and edges. Nil when they are reached, and in files from before there was a choice.
        var reachesHiddenLines: Bool?
        var shadeStrength: Float
        var shadeColor: RGBA
        var stamp: ObjectStamp?
        /// Nil in files from before there was a choice.
        var handles: TransformGizmo.Mode?
        /// Where somebody has put the grids for drawing. Nil in files from before they stayed there.
        var grids: [WorkPlane.Orientation: SIMD3<Float>]?
    }

    struct Pixels: Codable, Equatable {
        var tool: PixelTool
        var pencilTool: PixelTool
        var latest: [PixelTool]
        var brushSize: Int
        var isRound: Bool
        var usesPressure: Bool
        var ditherLevel: Int
        var isShapeFilled: Bool
        var isGradientDithered: Bool
        var wandStaysConnected: Bool
        var staysInTile: Bool
        var makesUnique: Bool
        var mirror: SheetMirror
        var color: RGBA
        var secondColor: RGBA
        var recentColors: [RGBA]
        /// Nil in files from before anything could shine.
        var glowStrength: Float?
        var glowMotion: LightMotion?
    }

    struct Rigging: Codable, Equatable {
        var tool: RigTool
        var brushMode: WeightBrush.Mode
        var tileScope: TileScope
        var brushSize: Double
        var brushStrength: Double
    }

    struct Mirror: Codable, Equatable {
        var isOn: Bool
        var axes: Set<Int>
        /// Where it was put, by object, seen from the origin of the object.
        var places: [UUID: SIMD3<Float>]
    }

    var modeling: Modeling
    var pixels: Pixels
    var rigging: Rigging
    var poseTool: PoseTool
    var mirror: Mirror
    /// The sheet that tiles are chosen from, and the layer that is worked on.
    var sheet: UUID?
    var layer: UUID?
    /// The sheet that tiles were chosen from last, when a texture is in hand instead.
    var tileSheet: UUID?
    /// The place that is sharp in pictures, when somebody has chosen one.
    var focus: SIMD3<Float>?
    /// Nil in projects without a level.
    var levels: Levels?
    /// Pictures to build from are out of sight. Nil in most projects, and in all that were saved before there were any.
    var hidesReferences: Bool?
    /// Which version of its file each sheet knows. Whoever takes an update back does not want to get it once more, so undo has to leave this alone.
    var sheetVersions: [UUID: String]?
    /// What somebody does not want to hear about before an export.
    var ignoredFindings: Set<String>?
    /// The folder for exports. Only this device knows where that is.
    var exportPlace: UUID?
    /// The side of a cell of the grid, in tiles. Nil for one tile.
    var gridSize: Double?
    /// How the last picture became a body. Nil when nobody has changed that.
    var bodyDepth: BodyDepth?
    /// Linked copies that share one row in the list of the scene. Nil when all of them have their own.
    var sharedLinks: Set<UUID>?
}

extension Editor {
    var toolMemory: ToolMemory {
        get {
            ToolMemory(
                modeling: modeling.memory, pixels: pixels.memory, rigging: rigging.memory, poseTool: animation.tool, mirror: mirror.memory,
                sheet: activeSheet?.id, layer: activeLayer?.id, tileSheet: activeSheet?.isUnwrapped == true ? tileSheetID : nil, focus: export.focus, levels: levels.isUsed ? levels.memory : nil,
                hidesReferences: references.isHidden ? true : nil, sheetVersions: sheetVersions.isEmpty ? nil : sheetVersions,
                ignoredFindings: export.ignoredFindings.isEmpty ? nil : export.ignoredFindings, exportPlace: exportPlace, gridSize: gridSize == 1 ? nil : gridSize,
                bodyDepth: bodyDepth == BodyDepth() ? nil : bodyDepth, sharedLinks: sharedLinks.isEmpty ? nil : sharedLinks)
        }
        set {
            // Whatever is gone by now is left out.
            if case let sheet = newValue.tileSheet ?? newValue.sheet, project.sheetIndex(sheet) != nil { activeSheetID = sheet }
            if project.layerIndex(newValue.layer) != nil { activeLayerID = newValue.layer }
            // Collisions may have been hidden meanwhile, in another project.
            if !CanvasSettings.shared.showsCollisions { leaveCollision() }
            modeling.memory = newValue.modeling
            // Tools for building go by a sheet with tiles, so a texture comes after them.
            if project.sheetIndex(newValue.sheet) != nil { activeSheetID = newValue.sheet }
            pixels.memory = newValue.pixels
            rigging.memory = newValue.rigging
            if animation.tools.contains(newValue.poseTool) { animation.tool = newValue.poseTool }
            mirror.memory = newValue.mirror
            export.focus = newValue.focus
            references.isHidden = newValue.hidesReferences ?? false
            sheetVersions = newValue.sheetVersions ?? [:]
            export.ignoredFindings = newValue.ignoredFindings ?? []
            exportPlace = newValue.exportPlace
            setGridSize(newValue.gridSize ?? 1)
            bodyDepth = newValue.bodyDepth ?? BodyDepth()
            // Those with very many copies share one in any case, or they would fill the whole list.
            sharedLinks = project.crowdedLinks.union(Set(project.objects.compactMap(\.link?.group)).intersection(newValue.sharedLinks ?? []))
            if let known = newValue.levels {
                levels.memory = known
                if known.isOpen == true, CanvasSettings.shared.showsLevels, levels.takeLevel() { mode = .level }
            }
        }
    }
}

extension ModelingController {
    fileprivate var memory: ToolMemory.Modeling {
        get {
            ToolMemory.Modeling(
                latest: latestTools, shape: shape, solids: solidOptions, direction: drawingPlane.direction == .surface ? .automatic : drawingPlane.direction,
                brush: brush, recentTiles: recentTiles, elementKind: elementKind, selectsThrough: reachesHiddenTiles, reachesHiddenLines: reachesHiddenLines ? nil : false, shadeStrength: shadeStrength, shadeColor: shadeColor, stamp: freeStamp,
                handles: handleMode, grids: drawingPlane.places)
        }
        set {
            // The last shape is the one that the palette offers.
            tool = newValue.shape
            tool = .select
            (latestTools, solidOptions) = (newValue.latest, newValue.solids)
            drawingPlane.places = newValue.grids ?? [:]
            if newValue.direction != .automatic { choose(newValue.direction) }
            if let sheet = editor.tileSheetID.flatMap(editor.project.sheet) ?? editor.activeSheet, newValue.brush.area.maxX <= sheet.columns, newValue.brush.area.maxY <= sheet.rows { brush = newValue.brush }
            recentTiles = newValue.recentTiles.filter { editor.project.sheet($0.sheet) != nil }
            (reachesHiddenTiles, reachesHiddenLines) = (newValue.selectsThrough, newValue.reachesHiddenLines ?? true)
            (shadeStrength, shadeColor) = (newValue.shadeStrength, newValue.shadeColor)
            freeStamp = newValue.stamp ?? ObjectStamp()
            handleMode = newValue.handles ?? .all
        }
    }
}

extension PixelController {
    fileprivate var memory: ToolMemory.Pixels {
        get {
            ToolMemory.Pixels(
                tool: tool, pencilTool: pencilTool, latest: latestTools, brushSize: brushSize, isRound: isRound, usesPressure: usesPressure, ditherLevel: ditherLevel,
                isShapeFilled: isShapeFilled, isGradientDithered: isGradientDithered, wandStaysConnected: wandStaysConnected, staysInTile: staysInTile,
                makesUnique: makesUnique, mirror: sheetMirror, color: color, secondColor: secondColor, recentColors: recentColors, glowStrength: glowStrength, glowMotion: glowMotion)
        }
        set {
            tool = newValue.pencilTool
            tool = newValue.tool
            latestTools = newValue.latest
            (brushSize, isRound, usesPressure) = (min(max(newValue.brushSize, 1), largestBrush), newValue.isRound, newValue.usesPressure)
            (ditherLevel, isGradientDithered, isShapeFilled) = (newValue.ditherLevel, newValue.isGradientDithered, newValue.isShapeFilled)
            (wandStaysConnected, staysInTile, makesUnique) = (newValue.wandStaysConnected, newValue.staysInTile, newValue.makesUnique)
            sheetMirror = newValue.mirror
            (color, secondColor, recentColors) = (newValue.color, newValue.secondColor, newValue.recentColors)
            (glowStrength, glowMotion) = (newValue.glowStrength ?? 1, newValue.glowMotion)
        }
    }
}

extension RigController {
    fileprivate var memory: ToolMemory.Rigging {
        get { ToolMemory.Rigging(tool: tool, brushMode: brushMode, tileScope: tileScope, brushSize: brushSize, brushStrength: brushStrength) }
        set {
            // Trying out bones is over when the project is closed.
            tool = newValue.tool == .test ? .select : newValue.tool
            (brushMode, tileScope, brushSize, brushStrength) = (newValue.brushMode, newValue.tileScope, newValue.brushSize, newValue.brushStrength)
        }
    }
}
