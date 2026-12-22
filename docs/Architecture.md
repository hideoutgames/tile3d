# Architecture

Tile3D is a document based SwiftUI app for iPad with a Metal canvas.

## Model

`Project` holds everything a document contains. All model types are plain values, are `nonisolated`, and carry a `Revision` where they are expensive to compare.

* `ModelLayer` has a `Mesh` of quads and triangles. Vertices are shared, so moving one keeps the surface closed. Texture coordinates are sheet pixels with the origin at the top left.
* `Sheet` is a tile sheet with pixel layers. `Project.pixelsPerUnit` sets how many sheet pixels make one unit in space.
* `Skeleton` keeps bones in model space, parents first. Bone ids never change. Vertices store up to four bone ids with weights that add up to 1.
* `Clip` has one `Track` per bone or layer. A `Pose` is relative to the rest pose.
* `ProjectPackage` reads and writes the `.tile3d` folder.

## Editor

`Editor` belongs to one window. Every change to the project goes through `change`, or through `beginChange` and `endChange` for drags, which makes it undoable and saves it automatically.

Each mode has a controller and a view. The controller implements `CanvasController` to receive taps, drags and Pencil strokes from `SceneCanvasView`, and adds helper graphics in `decorate`. Fingers tap to act and drag to orbit. A drag that starts on something `canGrab` accepts edits instead, and so does any Pencil drag or a drag after a short press.

## Export

`ExportScene` turns a project into neutral parts, joints, materials and curves. `GLBExporter` and `FBXExporter` only write it down. Pictures come from the same renderer as the canvas, drawn off screen.

## Interface rules

* Native controls and Liquid Glass. Shared pieces are in `GlassControls.swift`.
* The canvas fills the window. Tools float at the leading edge, a panel at the top trailing corner, and a bar at the bottom.
* Symbols with accessibility labels instead of text where the meaning is clear. As little text as possible.
* Text uses plain punctuation. No em dashes, emoji or dots as separators.
