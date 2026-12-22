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

## Pixels

`PixelImage` remembers where its latest edits were. The merged layers of a sheet, the textures and the undo history all use this, so a stroke only costs as much as the pixels it touches. `ProjectMemory` is what an undo step keeps: the old project without the pictures, and only the changed part of each picture.

While something is drawn, the result lives in `PixelController`, not in the project. `shownProject` is what the canvas and the model show. The project changes once, when the finger lifts.

On the model, `Surface` finds the face below a finger, and the brush unfolds the faces around it into its own plane. `SurfaceStroke` keeps what was painted on each face, so the same stroke can be repeated on tiles that no other face shows.

`SheetCanvasView` picks tiles. `PixelCanvasView` is for drawing, and one shader draws everything flat.

## Export

`ExportScene` turns a project into neutral parts, joints, materials and curves. `GLBExporter` and `FBXExporter` only write it down. Pictures come from the same renderer as the canvas, drawn off screen.

## Interface rules

* Native controls and Liquid Glass. Shared pieces are in `GlassControls.swift`.
* The canvas fills the window. Tools float at the leading edge, a panel at the top trailing corner, and a bar at the bottom.
* Symbols with accessibility labels instead of text where the meaning is clear. As little text as possible.
* Text uses plain punctuation. No em dashes, emoji or dots as separators.
