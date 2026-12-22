![A cottage, a tropical island and a tower, floating between clouds](docs/Banner.png)

# Tile3D

A 3D modeler for iPad that builds low poly pixel art models out of tiles.

Every project starts with a sheet of tiles, or with one of your own. Place tiles and blocks on a grid, pull them into shape, paint on them, and bring the result to life with bones and animations. Finished models go to other programs as GLB or FBX files, or become pictures with a transparent background.

## Modes

* **Model** places tiles and blocks from a tile sheet, and edits tiles, edges and points. Movements snap to the pixels of the sheet.
* **Pixel** draws tile sheets, with layers, a palette and a live view of the model. It can also paint right on the model.
* **Rig** adds bones and paints weights. Models work without a rig.
* **Animate** poses the model and sets keyframes on a timeline.
* **Export** writes GLB and FBX files for Blender, Godot, Unity, Unreal Engine and Haptic, and renders pictures, videos, GIFs and sprite sheets.

## Starting

New projects begin empty, with one of the finished models, with a template you saved, or with a picture of tiles from Photos or Files. The size of the tiles and the gaps between them are recognized.

The library holds doors, trees, crates and other small objects for any model, next to the ones you save yourself. Tap an object to place it, or pull it out to where it belongs.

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

Projects are `.tile3d` packages that save automatically. They are kept in the Tile3D folder in the Files app, together with templates and library objects, and can be shared like any other file.

## Building

Open `Tile3D.xcodeproj` in Xcode 27 or later and run it on an iPad or simulator with iPadOS 27. [docs/Architecture.md](docs/Architecture.md) explains how the code is organized.

## Credits

The tile set, the starter models and the library objects were made for Tile3D.

The Blocks template uses [Pixel Platformer Blocks](https://kenney.nl/assets/pixel-platformer-blocks) by Kenney, released under CC0.
