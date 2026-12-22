# Tile3D

A 3D modeler for iPad that builds low poly pixel art models out of tiles.

## Modes

* **Model** places tiles and blocks from a tile sheet, and edits tiles, edges and points. Movements snap to the pixels of the sheet.
* **Pixel** draws tile sheets, with layers, a palette and a live view of the model. It can also paint right on the model.
* **Rig** adds bones and paints weights. Models work without a rig.
* **Animate** poses the model and sets keyframes on a timeline.
* **Export** writes GLB and FBX files for Blender, Godot, Unity, Unreal Engine and Haptic, and renders pictures, videos, GIFs and sprite sheets.

## Touch

| Gesture | Result |
| --- | --- |
| Tap | Place, select or paint |
| Drag | Turn the camera |
| Press, then drag | Draw several tiles, or select an area |
| Drag with Apple Pencil | Draw or edit |
| Pinch | Zoom |
| Drag with three fingers | Move the camera |
| Tap with two or three fingers | Undo or redo |
| Press on a tile | Pick its texture, or draw on its plane |

A joystick for moving the camera can be turned on in the view options.

## Files

Models are `.tile3d` packages that save automatically. They can live on the iPad, in iCloud Drive or with any other provider in the Files app. Templates and library objects are kept in the Tile3D folder, where they can be shared like any other file.

## Building

Open `Tile3D.xcodeproj` in Xcode 27 or later and run it on an iPad or simulator with iPadOS 27. [docs/Architecture.md](docs/Architecture.md) explains how the code is organized.

## Credits

The Blocks template uses [Pixel Platformer Blocks](https://kenney.nl/assets/pixel-platformer-blocks) by Kenney, released under CC0.
