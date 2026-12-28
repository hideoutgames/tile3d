# Architecture

Tile3D is a SwiftUI app for iPad with a Metal canvas.

## Model

`Project` holds everything a document contains. All model types are plain values, are `nonisolated`, and carry a `Revision` where they are expensive to compare.

* `SceneObject` is one thing in the scene, with layers, bones and clips of its own. Everything in it is stored where it is in the scene. `Project.layers`, `skeleton` and `clips` are those of the active object.
* Objects with the same `ObjectLink` are linked copies. Each keeps tiles of its own, right where they are, so nothing else has to know about links. `followLinks` runs after every change and makes the others the same as the one that has changed. Layers find their twins in the other copies by `twin`.
* Folders for objects are a plain list, and each object names its folder. `sceneTree` puts both together for the list and nobody else has to know them. A folder for layers is a layer without tiles, and what is in it follows it, so moving, hiding, animating and exporting work without anything special.
* `ModelLayer` has a `Mesh` of quads and triangles. Vertices are shared, so moving one keeps the surface closed. Texture coordinates are sheet pixels with the origin at the top left.
* A layer with a `Collision` is a shape for games. `isShown` and `pictureLayers` leave it out of everything that is about how a model looks. Its shapes are parts of the mesh that share no points, so whatever welds points there keeps them apart.
* `Sheet` is a tile sheet with pixel layers. `Project.pixelsPerUnit` sets how many sheet pixels make one unit in space. `Sheet.glow` is a picture of the same size that tells how strongly each pixel shines.
* `MovingTile` is a tile that shows several pictures one after another. All of them are ordinary tiles on the same sheet. See below.
* `Skeleton` keeps bones in model space, parents first. Bone ids never change. Vertices store up to four bone ids with weights that add up to 1.
* `Clip` has one `Track` per bone or layer. A `Pose` is relative to the model at rest, along the axes of the scene.
* A layer can follow another one of its object. `Project.layerMatrices` is the only place that works out where layers end up.
* `ProjectPackage` reads and writes the `.tile3d` folder. Large files that have not changed are linked from the old folder instead of written again. `Sheet.bitmaps` are all pictures that belong to a sheet, so whatever moves or copies tiles should use `updateBitmaps`.

## Main menu

`RootView` shows the main menu and opens a project on top of it. The menu has two tabs, and both are a `HomePage`, with the same cards, menus, search and selection. What differs is the `ProjectStore` behind it. The one for projects knows those in the folder of the app, and bookmarks to those from elsewhere. An open project is a `ProjectSession`, which ties an `Editor` to a `ProjectFile`. That is a `UIDocument`, which would save by itself, but only about every ten seconds. The session saves in every pause of a few seconds, so that hardly anything is gone after a crash, and large projects a little less often. When a file cannot be saved, the session stays alive and asks people what to do, even after they left the project. While it moves to a new name, saving waits, because the system decides at the beginning of a save where that goes. It also asks to read the file again after saves of this very document, so `FileLook` tells whether anything on disk is new. Versions that another device has saved at the same time become projects of their own. Every project keeps a picture of itself for the menu and the Files app, which is drawn when the project closes.

`ProjectPictures` gets these pictures onto the cards. It begins to read those that people see first as soon as the app starts. The main thread is busy with the menu then, so a card asks the `PictureReading` whether its picture is there already, and does not have to wait for its turn. Others follow with less priority, and the next ones while somebody scrolls. After a project closes, its new picture is on the card before it is on disk. Projects that were saved without one wait in line until the app has drawn it, and `DrawnPictures` keeps that for the next start.

`ProjectWindow` opens the projects of one window. It writes down which one is open, and goes back to it when the app was gone in the meantime. The system would only do that when the app leaves the screen. A project is noted once it has been open for a moment, so one that takes the app down right away cannot do that again and again. Whoever touches the main menu before it is back stays there.

`HomeLayout` works out all sizes for a window of any shape, so tests can check them without one. The sky is a gradient, with stars at night. The system lets them twinkle without waking the app, and `SkyScroll` lets them follow the cards. No view is made again while people scroll, and no model is read for the menu. `MenuSpeedTests` measures all of that.

## Library and templates

`Shelf` has a `ProjectStore` for the templates and one for the library. Both are folders that are visible in the Files app, and what is in them are normal projects, so an object of the library opens in the editor like any other. The library is empty until people save or import something. Whatever comes from there becomes an object of its own. `adoptObjects` gives it the pixel density of the project and uses sheets again that are there already. Pasting goes the same way. `Placing.swift` decides where things land: on whatever a ray meets first, or at a free place close to where people look.

`LibraryImport` brings 3D files into the library. It belongs to no window, so it goes on while people open a project or go to another tab. A few files are read at the same time, but the objects arrive in the order of their names. Their dates put each one right behind the one before, so no card moves again once it is there. `ModelImport` is what reads the files. Whatever does not work ends up in a `Report`, which waits until the window is in front and nothing else is on top of it.

`TemporaryFolder` holds files that only exist for an import, such as dropped ones and those from ZIP files. It goes away with the last one who holds on to it, and what was left behind by an app that got closed goes away at the next start.

`ModelDrop` takes files that are dragged over from other apps, together with their textures. Drags without a model are left to others.

`TileGrid` finds out how large the tiles in a picture are, and how far apart.

New projects begin with a cube, see `FirstCube.swift`. For as long as nobody has touched it, it takes on the colors of another palette, and the first import counts as the first model.

The app comes without models that people would use. `TestModel` has plain bodies for trying out skeletons and motions by hand, and the settings put all of them into a project. Their skeletons are found at that moment, so they always show what the app can do. The tests measure the same bodies, see `Body`. `BuiltInSheet` has the plain colors and Kenney's stones. The scenes in `Tile3DTests/Samples` only exist for tests. They are built by code in `Tile3DTests/Starters` and saved as `.starter` files. `StarterTests` checks that both agree, writes the files again, and draws pictures of everything, clips included. The comment at its top tells how. `Castle` is the model in the README, and `ReadmePictures` draws it. `Sculptor` builds the meshes and counts in pixels of the sheet. Its `face` cuts a flat piece of any shape and direction along the borders of the tiles, so every pixel is a square of the same size, which the tests check as well. `Land` and `Underside` make floating ground, `Piece` holds what several scenes share, and a `Thing` becomes an object of a scene.

## Editor

`Editor` belongs to one window. Every change to the project goes through `change`, or through `beginChange` and `endChange` for drags, which makes it undoable and saves it automatically.

Everything that changes in the same moment is one step. `ProjectHistory` holds all steps, each as a `ProjectMemory`, and is saved with the project. Its pages have up to 64 steps. A full page never changes, and it is only unpacked when somebody goes back that far. A step only says what is different from the one after it, so all of them depend on the exact state of the project that they were saved with, and are ignored with any other.

Every step has a `StepName`: the words and the symbol of the button or tool that made it, which `change` and `beginChange` take along. A new action should name its step. Steps without a name tell which part of the project they have changed. A name that somebody is still typing in a list is taken over before any step is taken back, see `Editor.finishTyping`.

Somebody who goes back and does something else leaves the later steps behind. They become a branch, which the `StepNote` of the state keeps where both begin. A branch starts from exactly that state, so it can be exchanged for the steps in hand at any time. Names and branches are in the list of pages (`HistoryIndex`) and not in the pages, so `HistoryPanel` can show all steps without unpacking one. There are never more than 100 branches, because each of them has files of its own.

`ToolMemory` is how the tools of a project were left: which ones were used last, and what they are set to. `ProjectFile` saves it as `Tools.json` beside the model, so a project opens the way it was closed. Only Select is always in hand then, for whole objects and with none of them selected, so that the first tap changes nothing. Undo knows nothing about it. (The first joint of a bone is no part of the model before the second one is there. `Editor.undo` asks Rig mode for it first.) A setting that belongs to a tool and should come back has to be added there.

`Clipboard` keeps what was copied as a small project of its own, with the sheets that it needs. Its type tells whether it holds objects, layers, tiles or the cells of a level, and `ClipboardWatch` lets views follow what can be pasted. `EditButtons` are the four buttons for all of that. Every mode with a selection shows them in the same order.

Each mode has a controller and a view. The controller implements `CanvasController` to receive taps, drags and Pencil strokes from `SceneCanvasView`, and adds helper graphics in `decorate`. Fingers tap to act and drag to orbit. A drag that starts on something `canGrab` accepts edits instead, and so does any Pencil drag or a drag after a short press.

## Canvas

A `SceneFrame` describes one image with values only, and `Renderer` draws it when something has changed.

* `SceneGeometry` keeps meshes and sheets on the graphics chip. Tiles share no corners, so each knows the exact part of the sheet that it shows and never touches its neighbors. After an edit only the tiles that changed are written again. Clear pixels live in a texture of their own and are drawn last, from back to front. Tiles are sorted by sheet and by moving tile, because all tiles of one draw call show the same picture.
* Tiles that are small on the screen are read from smaller copies of their sheet, which have the same tiles in the same places. While the camera moves, the canvas may have fewer pixels, so that happens much more often. The shader works out the size of a tile in a copy in whole numbers. Chips round differently, and with one pixel less every tile would show the colors beside it, on some iPads but not in the simulator.
* `TileLevels` counts for every tile how many others are below it in the same plane, in the order of the layers and then of the tiles. The chip rounds, so without that chance would decide which one shows, and differently in every view. The shader moves a tile closer for each one below it, by just as much as rounding can make out. That depends on how flat the view is. Tiles that show their back make way for those that show their front. `TileHit` follows the same rule, so a finger always finds the tile that shows.
* `LightMaps` holds the shadow map, a map of what is close to the ground, and a map of how open every visible place is. Each is drawn again only when something it depends on has changed. The last one has half the pixels of the image. The shadow at the foot of a wall can be thinner than one of those in a flat view, so along the edges of shadows `readOcclusion` looks up the sun once more, and only there.
* A `Face` that `isSmooth` goes over into the smooth ones around it. `Mesh.smoothNormals` weighs them so that all points of a ball look away from its middle, however uneven its tiles are. A tile that is turned away from the sun shades itself, and something round must not end in a row of those. So `LightMaps` also knows where the round thing looks that a smooth tile stands for, and how far it is above that tile. The sun and all lamps go by that. Smooth tiles only show their edges to whoever works on single ones.
* `Setting.metal` draws everything behind the model in one go: the backdrop, the shadow on the floor and the grid.
* Colors are drawn exactly as painted without light, and never brighter than that with it.
* The shaders share `Scene.h`. Its structs have twins in Swift, so change both.

Older iPads have to fill many pixels with a small graphics chip, so a few rules keep the canvas fast. Tiles without holes must not blend or discard, because then the chip skips what is hidden. Shaders that run for every pixel have no loops, and leave early where nothing is to be done. `CanvasPace` measures every image. When the chip cannot keep up, images get fewer pixels while the camera moves, and all of them again a tenth of a second after it stops.

## Light

What shines keeps the color of its sheet, and `Sheet.glow` only holds a strength from 0 to 255. It belongs to `bitmaps`, so tiles that move take their light along, and undo knows about it. Selected pixels do the same in `Lift`. `dropLostGlow` follows every change of a sheet: where no color is left, there is no light either, and a sheet where nothing shines has no such picture at all. Nothing below costs anything then.

* `SceneGlow` keeps the light of each sheet as a second texture, color times strength, with the same smaller copies. The shaders mix it over the shaded color, so a shining pixel looks at night the way it was painted.
* `MeshLamps` gathers the tiles that shine into a few `Lamp`s for each layer. Tiles that touch are one lamp, and a lake of lava becomes several. `SheetLight` tells how much light a part of a sheet gives off.
* `GlowMaps` draws these lamps into a small map of what they light up. Tiles and floor read it together with the map of how open they are, so no shader for full pixels ever loops over lamps. Lamps cast no shadows. `Lamp.view` keeps them from lighting a floor that they cannot see.
* The halo is the light of the model alone, drawn small, made smaller step by step and added up again. It is measured in units of the scene, and a picture that is drawn in pieces has one halo for all of them.

`SceneFrame.night` goes from 0 by day to 1 at night. It changes the sun into a moon, and `CanvasColors.at(night:)` the sky and the floor. `Editor.isNight` decides about it: the switch in the view options, a glow tool in use, or the settings of a picture in Export. `Nightfall` lets the canvas fade from one to the other, and `NightLook` makes the interface dark along with it.

The glow tool is an extension of `PixelController`, and in Model mode one of `ModelingController`. A tap lights everything that looks like one thing. `PixelMask(connectedShadesOf:)` goes by how similar colors look, because lamps and flames are painted in several shades. Something that moves is lit in all of its pictures at once, and strokes on the model reach all of them as well. Its halo changes with the picture that shows, but its lamp has the average of all pictures, so that a fire does not let the whole room flicker.

## Moving tiles

A `MovingTile` lists the places of its pictures on the sheet. Its first picture is the tile itself, and the tiles of the model always point there. Showing another one only takes an offset for the texture, `MeshUniforms.shift`, which engines can do as well. A tile moves when its texture lies inside of the first picture.

* `TileMotion` has the ready made motions. `TileShape` looks at a tile, such as whether it is painted from edge to edge or stands on the ground, and says for every pixel of a picture where it comes from and how many steps lighter it gets. Nothing else can happen, so pixels stay whole. `TileColors` finds these steps, in the tile itself first and then in the palette. As the first picture never changes, movement is measured from there, and light that is added comes after it and is gone before it returns.
* `MovingTiles` puts pictures on the sheet and keeps them together. New ones go to free places, and the sheet grows by as many rows as they need. `Sheet.ownHeight` remembers how tall it was, so that it shrinks again when nothing is left there. Moving pictures around never changes a mesh, because the first place stays the same and only its content changes.
* Every change goes through `Project.updatePictures`. Pictures of a ready made motion follow when somebody draws on their tile. Once somebody draws on one of the others, all pictures are theirs, and `MovingTile.motion` is nil.
* `TileMotionTrial` is open for as long as the gallery is. Every try starts from the project before, so all of them together are one step for undo.
* On the flat sheet, every picture shows where its tile is, and the sheet around it is the one around the tile. `PixelCanvasView.wayHome` is the way between both. So nothing but the picture changes from one to the next, no matter where it is on the sheet.
* All moving tiles go by the same clock, on the model, in the gallery and in the Tiles panel, where the system plays them. `Editor.movesTiles` says when they rest, for example while somebody paints on the model.

`SceneCanvasView` sleeps until the next picture of a tile that it shows. Such an image has the same detail as the one before and says nothing about the speed of the chip, so `CanvasPace` never hears of it. Shadows are only drawn again when a moving tile has holes.

## Modeling

`ModelingController` holds the state and hands touches to the active tool. Each group of tools is an extension in a file of its own.

* A drag prepares what it needs once, when it begins. `MeshBuilder` adds tiles and shapes to a mesh, and `MeshPull` moves tiles out of it. Both give back a whole new mesh for every step, and only touch what changes.
* A shape stays a `SolidDraft` for as long as it can be adjusted. It keeps the mesh from before, so the shape can be made again with another size.
* `TransformGizmo` has the handles of a selection. Its mode leaves some of them out, and the others make use of the room. The knobs for scaling go to where the arrows would be, so `knobSide` tells which side of the selection stays.
* `Transformation` is what a handle does: move, turn, stretch, scale or pull. It starts from how things were, which is why its amount can still be typed after the drag. The typed one replaces the drag and stays one step for undo. Nothing goes farther than `Transformation.reach`, whatever somebody types.
* Whole objects and whole layers are only shown somewhere else while they are dragged. `Editor.transformObjects` and `Editor.transformLayers` change them once, at the end, together with their bones, motion and the points they turn around. Copies remember how they were moved in `sinceCopy`, so the next copy can go on the same way.
* `ObjectStamp` is what the object brush paints with. A file from the library joins the project with its first copy, and all others are made from that one.
* Tools reach either the model or the collision in hand, never both. In a collision, whole things are its shapes, see `takesParts`, and `CollisionPicture` draws them over the model.
* `ConvexParts` makes a collision out of a model. A coarse grid knows where the model is solid, and parts are cut in two for as long as the convex shape around them would be too hollow. `Hull` finds that shape.
* `Editor.gridSize` is saved with the project and counts in tiles, but a cell always has whole pixels. `BuildGrid` finds the cell, the line or the tile around a place. On a fine grid, a tile goes where the finger is in its middle.
* `DrawingPlane` decides what new things are drawn on. It follows the view only when that rests or is far past the border between two planes. Each grid that somebody has moved is still there when it is used again, and is saved with the project. How close the camera is and what it shows moves none of them. The part of a grid that can be seen follows the view, see `WorkPlane.middle(of:)`, because a grid has no end.
* `ModelMirror` is the mirror that people see and move. It finds the middle of every object by itself. `Mirror` is its geometry, with one `Reflection` for each way from a side to another. A tool changes the side that was touched, and the others follow: `Twins` finds the same point, edge or tile there, `PointMove` and `MirroredPull` take it along, and whatever adds tiles adds their reflections too.
* Both sides have to stay exact counterparts, because the next change finds twins by the places of their corners. Whoever has to choose between equals, such as where to divide a tile, goes by `Mirror.rank`, which is the same on every side.
* Quads are always split from their first to their third corner. `chooseDiagonals` turns the corners so that a bent tile looks best, which makes the canvas and every export agree.
* Parts are tiles that share no point with any others (`Mesh.pieces`). They have no identity of their own, and taking one selects its tiles, see `takesParts`. After a change, only the points that were touched are joined with what they meet, and parts that were moved as a whole stay apart.
* Moved points stretch the texture, or clip it when people prefer that. `Mesh.clipTextures` folds the changed tile onto the plane of the old one and reads the texture there, but never beyond the tiles of the sheet that it showed before.
* `TextureNet` lays selected tiles side by side on their sheet. It begins at the front and goes from tile to tile: flat parts first, then the walls around a corner, and at last what is above and below them. Tiles keep the shape that they show, and one that would cover another one becomes a piece of its own. A drag of a single corner on the sheet moves the corners of all selected tiles that are at that place, and only one of each tile, or two that met could never be told apart again.
* Selections belong to a version of the mesh. That is how undo brings them back.
* `obstacle` says why the layer in hand cannot be changed: it is locked or hidden, or its object is. Tools ask `canChange` before they do anything, which shows that as a note. Parts can only be selected where they can be changed. Tools for surfaces go by what is seen under the finger, see `meetsLocked`.
* `Isolation` hides everything but a part of the scene for Model and Pixel, and knows what is hidden instead of what is shown, so new things always show up. `visibleProject` is the project without the rest, for drawing and for finding places. Tools change whole meshes all the same, so they look for tiles in a `SeenMesh`, which leads back to the numbers in the whole one. A new tool has to look there as well.
* Hidden tiles have no identity either. `HiddenTiles.following` finds them again after every single change: by the places of their corners, by the numbers of their corners when only points have moved, or as pieces after a cut. A tool that knows better says so with `Isolation.tell` before it shows a mesh.
* `Mesh.joiningOverlaps` lets points meet where the one of them was that is closest to the pixel grid. Tiles that look into opposite directions only vanish when the model goes on around both of them, so leaves and walls between two rooms stay. `OverlapMerge` keeps what was there before, and is done again with another distance like a `Transformation`.

## Levels

A `ModelLayer` with a `level` belongs to a level. Its tiles are made from that grid after every change, by `Project.updateLevels`, so the rest of the app sees ordinary tiles. Nobody else may change them, see `isMade`. Several layers of one object with the same grid lie on each other, see `LevelStack`.

* `LevelMap` keeps its cells in pieces of 16 by 16, and only those that something is in. A step of the history only holds the pieces that have changed, and the tiles are left out of it, because making them again takes a moment.
* `LevelCell` has 32 bytes, which are saved as they are. The second half came later and is only saved for pieces that use it, so files open in both directions. Tiles are numbers of a `LevelPaint`, which is a place on a sheet with one of 8 ways to turn it. What is solid above the ground is one bit per step, so an opening is a gap, and a wall that gets higher or lower keeps its doors.
* A step has 960 parts, and all heights between two steps count in those, so nothing is ever rounded twice. `cut` is how much is missing from the last step, `rise` moves the four corners of the upper side, and `lift` is where a wall begins that stands on a hill. `start`, `top` and `foot` of a cell put that together, and everything that has to know how high something is asks one of them.
* `LevelRelief` holds four corners and knows how a bent cell folds. The ground slopes up in `LevelMap.lean`: whatever is as high at a corner goes along, no matter which cell it belongs to. Walls keep standing where they are and get higher.
* `LevelTiles` hangs the rows of a wall from its upper side, and `Strip` takes away what the cell beside it hides. Where a slope crosses a row, that is cut exactly. Tests send thousands of rays through random levels, to see that tiles, fingers and collisions agree.
* Levels follow the Grid Size. A cell is as small as anybody has needed so far, and `LevelMap.tile` says how large a whole tile is. `LevelController.ground` shows the level in cells that are small enough for the grid, and the first real change divides them in the project, see `LevelRefining`. Tools work on `Pieces`: cells of the grid, or whole tiles from where a finger came down. `LevelTileParts` puts parts together that still show one whole tile, so a finer grid only costs something where it was used.
* `LevelMesher` makes the tiles piece by piece and remembers them, together with everything around them that matters. Drawing in a large level costs as much as in a small one. `LevelTiles` counts places in whole numbers, so tiles that meet share their corners exactly. Corners get darker where something stands beside them, as shades like those of Model mode.
* `LevelCollision` looks at all layers at once and grows boxes from what is solid. Floors go on below walls, and a ramp takes in what is under it, which keeps both in one piece. Columns with other heights than whole steps become slabs, one for everything in the same plane. It waits for the end of a drag.
* `LevelStack.hit` follows a ray from cell to cell. Tools never look at tiles, so they also find empty ground.
* When something else gives a single tile another texture, such as painting with a copy of its own, `takeTiles` finds out where that tile is in the grid and writes it down there.
* `LevelController` has two cameras, and `CanvasStageView` shows both views. Pixel mode uses the same stage. A map slides and zooms where 3D turns, see `SceneCanvasView.Home`.
* A map shows more than the tiles: `LevelFlatPictures` lays trees on their back, because they are as thin as paper from above, and `LevelContour` draws steps, doors, windows and ramps like a floor plan. Slopes are brighter or darker, as if the light came from the upper left. Every tile that lies higher or lower than the ground has a small number, and `LevelHeightMark` finds the place for it. `CanvasDigits` has pictures of the digits, which the canvas always draws in the same size. Where there is no room for a number, the shader leaves it out.
* `LevelLift` holds cells that were taken out. What they cover comes back when they move on.
* `LevelController+Shapes` draws shapes into an ordinary collision layer of the level, next to the one that follows the tiles. A shape is a part of that layer, so Model mode can change it too. The one in hand is `heldShape`, while the level stays the layer in hand. A level only shows collisions with that tool, whatever people have chosen for models, see `Editor.showsCollisions`. A tool that is gone can still be in files, see `SavedLevelTool`.
* A model beside the level can be in hand while the level stays ready, so `LevelController.layer` is not always the active layer. `held` is always the one that the list marks. When undo takes away what was in hand, something else becomes active, but nobody has chosen that, so it is not held.

## Sprites

Everything that is cut out of a picture is an ordinary mesh in the end, so all tools, files and motions work with it.

* `Silhouette` is the shape of some pixels: the points where their outline turns, and few large pieces that fill it. `PieceMaker` divides the shape without adding any point, because a corner in the middle of somebody else's edge may show as a gap in an engine. The box around every piece is full of solid pixels as well. That way a face never touches a clear pixel, and `SceneGeometry` draws it like a tile without holes, see `OpaquePixels`.
* `Mesh.thickened` gives flat tiles a back and walls. Pixels that only touch at a corner share it in front, so they stay one part, but have separate corners behind it, because no more than two sides may ever meet at an edge.
* All pictures of a moving tile share one shape, and no piece goes beyond the tile, or it would not move.
* A sprite in the gallery is a `Solid` like any other shape, but it is placed as a part of its own and only its depth can be changed. `SilhouetteCache` remembers the last shapes, since a drag asks for one with every step.
* `Mesh.makeSolid` works on tiles that are already in a model. A `TilePatch` is what several of them show together when they go on with each other on the sheet, so there is no seam between them.
* `Mesh.trim` only takes clear pixels away, so its result looks exactly the same. Tiles beside a trimmed one get a corner wherever it has one on their common edge, and `CutoutPull` lets a trimmed picture grow a body when it is pulled. Exports with `trimsClearAreas` trim everything right before it is written down. Their materials are opaque then, and the empty parts of the texture only hold borders.
* `SoftOutline` is the outline of some pixels without its stairs. The corners of the steps move until they are in one line, by half a pixel at most, so no pixel changes its place or its picture. Only steps of one pixel become a slope, or those of two by two. Whatever has long sides keeps its sharp corners. Two pixels that only touch at a corner hang together there.
* `CarvedBody` is what pictures from several sides agree on, with a bit for each pixel in space. Its surface is divided layer by layer with the same `Silhouette`, after the corners of all layers are known, so every corner is one for all sides that meet there. Each side shows the view that looks at it. Where there is none, it stretches the pixel at its edge like the side of a sprite does. When it is smooth, its corners move with the `SoftOutline` of every view, and a slope shows the view that it can be seen from.
* `DepthField` makes a body out of a single picture, the way `BodyDepth` says. It knows how far the front is from the middle: for every pixel with steps, and for every corner of one with slopes. Inflate is all the largest balls together that fit into the outline, from exact distances to the clear pixels. Steps are cells of a `CarvedBody`. Slopes go with a `SoftOutline`. They have a tile for all pixels in one plane, and otherwise for a square of pixels, which is larger in a large picture and smaller toward the outline. Every tile bends between the two corners that are closer in height, so that something round looks the same from all sides. The outline always has all of its pixels.
* `CarvedModel` is everything that comes out of the chosen pictures, and `CarvingRoom` shows it: the pictures are on the walls the way the shadows of the body would fall, with the pixels in red that it does not have. `ViewsDraft` makes a new one in the background with every change, but never more than one at a time. While somebody drags a slider, it leaves out what is already over.
* `PixelLattice` finds the pixels that an enlarged picture was drawn with, whatever has enlarged it. It tries out sizes: only with the right one, everything between the middles of the cells follows from them, always in the same way and the same to both sides. One cell more or less on the whole width does not fit at all, and that is how a real size is told from one that any smooth picture has. For hard pixels, all edges have to be on its lines. Then each cell gives one color, and colors that are nearly the same become one again. A `LoosePicture` is a picture from elsewhere with its real pixels, or with fewer ones when it was not drawn with any.
* `PlainBackground` is the color around a thing in a picture without any clear pixels. It goes from the edge inward and stops at every outline. A picture by itself has to be plain at most of its edge and show a thing, not only loose details. A tile goes by its whole sheet, because tiles for the ground are plain at their edge as well. That sheet never changes, the pixels just do not count in a `ThingView`. A picture from elsewhere gets clear pixels before it comes onto a sheet. In photos and in anything else with a soft edge, colors only have to be similar, and every pixel at the edge becomes what it has more of, background or thing. It is a guess, so `ViewsDraft` remembers what somebody has said about each picture.
* `StudioSprite` is a picture in Import Studio, with the line around the thing and between its parts. `SpriteOutline` finds that line, whatever color it has. It goes all around and is as wide everywhere, with something brighter right behind it, or it has the same color everywhere. Whatever is thicker, such as dark hair and boots, is no line. Shade gets darker toward the edge as well, but it has more colors, and there are more pixels inside that are as dark. A frame around a crate looks just like an outline. When it is not sure, `isOutlineLikely` is false: the line stays then and tells nothing about the parts, until somebody turns Keep Outline off.
* `PartFinder` divides a sprite the way somebody would build it: a figure from the front, something on legs from the side, or a thing. Lines say where a part ends, and without them the colors and the narrow places do. The same sprite always falls into the same parts. All of it is only a guess that a `StudioRecipe` begins with. It says which part every pixel belongs to and what each part is like, and everything in it can be changed.
* `StudioPaint` takes the line away and paints what nobody has drawn. Behind, a part only has what reaches its sides, such as hair or a belt, so there is no second face. What another part covers goes on with the colors beside it.
* `PartBody` is the body of one piece of a part. Block and Round go from row to row, or from column to column when it lies. Each row is as deep as it is wide, compared to the widest one, so the outline alone tells a cone from a cylinder. Round has slopes wherever the outline goes on step by step. They go through the middle of the steps, so a ball is round and a cone is straight. What sticks out far, such as the brim of a hat, still has a ledge. Soft is a `DepthField` with the heights of a `SoftSkin`, and Flat has the same walls as other sprites. Sides and ends have pixels of their own, which are folded over from the back.
* `SoftSkin` is a skin that air blows up over some pixels. Every corner settles a little above those around it until nothing moves anymore, and the square root of that is its height. So a thing is thicker where it has more room, and it has no edge anywhere. Its `DepthField` has a tile for every pixel instead of large facets, because nobody sees them on something smooth. For this, `SoftOutline` also rounds off the corners that are left, by a quarter of a pixel more at most. Where parts touch, both reach a little into each other, or there would be a gap between them.
* `StudioModel` puts all pieces into a project, with a layer for each and one sheet that begins with the front and the back. `StudioDraft` holds the recipe and its Undo while somebody works on it, and makes the model again with every change, the way `ViewsDraft` does. The screen is a place of its own and no mode, because an import happens once. Nothing gets into a project or the library before Done.
* `PictureImport` decides what becomes of picture files. One that shows a single thing becomes an object, and anything else a sheet.

## Pixels

`PixelImage` remembers where its latest edits were. The merged layers of a sheet, the textures and the undo history all use this, so a stroke only costs as much as the pixels it touches. `ProjectMemory` is what an undo step keeps: the old project, with only the changed parts of its pictures and meshes.

`Sheet.take` brings in a picture of the sheet that another app has changed. A file has no layers, so each pixel that differs goes onto the topmost layer that showed something there, and what would cover it gives way. Files in the colors of a screen come back with slightly other numbers, and `looks(like:)` knows how far those can be off. An enlarged picture shrinks again, a larger one makes room for itself, and the sheet never gets smaller. `SheetFiles` remembers on this device which file a sheet came from. A project says nothing about that, because it may be given away.

`Editor.followFiles` takes over what is new in these files. What that is can only be told beside the version from before, so `FileVersions` keeps copies, and `ToolMemory` knows which version a project has seen. Undo leaves that alone, or an update would come back as soon as somebody has taken it back. `SheetCut` remembers how a picture with gaps became a sheet, and `isWholePicture` refuses files that are still being written. `FileFollowing` looks for news whenever the project comes to the front, and `FileWatch` hears of files that are saved while it is there.

While something is drawn, the result lives in `PixelController`, not in the project. `shownProject` is what the canvas and the model show. The project changes once, when the finger lifts. `tool` is what a finger does, and `drawingTool` is what the Pencil draws with. They differ while the move tool is active, because then fingers never change a pixel.

On the flat sheet, `Symmetry` repeats strokes across the lines of the `SheetMirror`. They go through the middle of every tile until somebody moves them. Painting on the model goes by the `ModelMirror` instead.

`PixelStageView` holds two canvases of the same size, the flat sheet and the model. The one in the corner is only shown smaller, so both can trade places at any time. Both look through the camera of the editor.

On the model, `Surface` finds the face below a finger in any object, and the brush unfolds the faces around it into its own plane. `SurfaceStroke` keeps what was painted on each face, so the same stroke can be repeated on tiles that no other face shows.

`PixelCanvasView` is for drawing, and one shader draws everything flat.

## Pictures to build from

A `Reference` belongs to the document and not to the `Project`. That is why undo, exports and the picture of a project know nothing about it. `ReferenceController` holds what people do with them. Pictures with up to 2048 pixels are saved exactly as they came in, and larger ones get smaller. Photos that tell where they were taken are written anew without that, because projects are shared. `ReferencePicture` unpacks them in the background, in the colors of the app, so the magnifier picks the color that people see.

A card remembers its place as a share of the window, so it stays in its corner in a window of any shape. Where it shows is worked out by `CardLayout` every time, and is another place for as long as something covers the first one. Panels, bars and tools tell where they are with `coversCanvas`. Everything that uses `glassPanel` or `glassBar` does that already.

`PictureStand` is the place of a picture in the scene, along its axes. Touches go through it to whatever is being built. Only while its controls show, `ReferenceController` takes the touches instead of the mode, and a `PictureGrip` turns them into another place or size. With `isTwoSided` turned off, only an outline shows from behind, so the back never hides the model.

## Motion

`SolidGrid` is a model as solid cells. Its lines lie where tiles end, so no tile is ever divided, and everything right behind a tile is one block. It knows how much holds two blocks together, and that pieces which only touch hold together less. `ModelShape` turns the grid so that it faces forward and finds the plane between left and right. `Facing` keeps how a model stands. Mirroring, both sides at once, knees and ready made motion all start from it, so they work at any angle.

* `BodyScan` goes through the cells in layers and finds out where parts come off. Legs grow up from the ground until they meet the body, the neck is the narrowest place above it, and arms, wings, heads and tails stick out. Something on one side only, such as a sword, does not count, and neither does a floor below the body. `Centerline` is the way through something long, such as a snake, around every bend.
* `SkeletonFitter` puts the joints there. They prefer the seams between tiles, because blocks can only bend there.
* `BoneRegions` divides a model among its bones. `BoneSeeds` knows what each bone runs through, and between two bones, `NarrowestCut` cuts where the least holds the model together. So a leg ends where the belly begins, a hat goes with the head that it sits on, and a shield with the arm that holds it.
* What a figure stands on follows no bone and stays where it is. Its tiles are `Face.still`, and motions leave them out.
* `Specimens` in the tests are bodies whose parts are known, and `Fitting` measures how far joints are off and how many tiles follow the wrong bone. Whatever goes wrong in a real model belongs there first.

By default every tile follows one bone as a whole, which is `Face.bone`. Models that bend softly blend between two bones around the joint that connects them. The mesh that people edit stays closed. Only on the canvas while it moves, and in files, `takenApart` cuts it where two bones meet and covers the open sides. `RigController.updateWeights` works the bones of all tiles out again in the background after every change, until somebody paints. These results are not steps of the history, so they are checked after undo.

Ready made motion goes by what the bones are for, no matter where they come from. `Skeleton.withRoles` finds that out again whenever a bone has changed, and nothing of it is saved. `BoneName` takes a name apart into words, because every app writes them in its own way. Where names say nothing, the shape of the skeleton does: legs come in pairs and reach the ground, and what is left in the middle is the body, a head or a tail. `Skeleton.kind` follows from the roles, and only motions that the bones can do are offered.

`Motion` poses a `Puppet` at every frame of a clip, and `KeyFinder` keeps the few keys that describe the same motion. After that it is a clip like any other. `PersonMotion`, `AnimalMotion` and `BirdMotion` say what happens, in shares of the length of a leg or the size of the body.

Bones do not end where a model touches the ground, so the puppet also knows the outermost points of the tiles that follow each bone. A head that eats, a dog that sits and somebody who falls go on until these points meet the floor. A short head on a large body, such as that of a sheep, would pull the chest down with it, so it glides down along the chest instead. In the end, `clearGround` lifts whatever would still go through it, such as a sword or a tail. A leg without a knee cannot get shorter, so it moves up into the body instead.

`Skeleton.reach` and `bend` pose limbs that are pulled, and pinned feet are pulled back to where they were.

All objects play at the same time. `AnimationController.sceneTime` counts seconds, and every object finds the frame in the clip that it showed last. `Clip.rate` is how many frames really pass in a second. It includes the speed of the clip, so everything that turns frames into seconds has to use it. `Clip.loops` decides whether an object starts over or stays at its end, and playback stops when the clip in hand does. Videos and sprites always show whole rounds.

Dragging in the timeline always starts from the clip as it was when the finger came down. `ClipStretching` moves keys in proportion. Keys on the same frame stay together, and where they crowd, they make room for each other by a frame at most, so no key ever disappears. `RestedDragRecognizer` waits for a finger that rests and then moves, next to the menu of the system, which opens when the finger stays.

## Export

`ExportScene` turns a project into neutral parts, joints, materials and curves. `GLBExporter` and `FBXExporter` only write it down. Smooth tiles have a direction for each corner in both, and all others one for the whole tile. An object on its own stands in the middle. In a scene, every object is a part that holds its layers and its skeleton.

`Project.findings` looks for mistakes that only show up in other apps: tiles below others in the same place, gaps as large as one tile, and empty objects. It must not cry wolf, so a covered tile only counts when nothing can be seen through the one above it. A gap only counts when the surface goes on around it, and when somebody can look into it from outside, which `TriangleTree.isOpen` tells. Parts are often open where they touch another one. A finding holds the numbers of tiles, so `ExportController` only fixes it while the model is still the one that was checked.

A material whose tiles shine gets a second image, black wherever there is no light. GLB files also say that this light is twice as bright as white, because engines draw a halo only around what is brighter than that. Files without light have none of this, and neither do unlit ones, which show their full colors anyway.

A moving tile has a material of its own in both. GLB files move its texture from picture to picture, and its light with it, with `KHR_texture_transform` and `KHR_animation_pointer`. FBX has no way to say that and shows the first picture.

Engines read a little beyond the edge of a tile, most of all with smooth filtering and from far away. On a sheet that is where the next tile begins. So everything that some face shows gets a border in the file that repeats its outermost pixels. Whatever takes time is done once for each `Look`, because most faces show the same few tiles.

* `JoinedAreas` puts parts of the sheet together that overlap, and `joinPieces` does the same with pieces of a tile that continue each other on the model. Everything else is kept apart. All pictures of a moving tile stay whole, so each of them is as far away from the first one for every face.
* `TextureLayout` finds a place for all of them. People open these pictures in drawing apps, so it prefers what is easy to read: everything stays where it was when there is room for borders, or else the whole sheet, its rows and columns, or one tile after the other, each in a cell of the same size. Sides are powers of two, because some engines resize everything else. No picture grows as long as there is a way around it, and none gets sides that are more than twice as long. Plain colors have enough of the same color around them, so a sheet of colors never changes.
* `TexturePainting` treats alpha like a color. Clear pixels that nothing shows are filled, and those that can be seen take on the color next to them but stay clear. A border ends with a clear rim, so that people can tell the tiles apart, but only where enough of it comes before that. Otherwise solid tiles would get holes at their edges from far away.
* A `SheetNote` is a text inside of the PNG that says where everything was. The import brings the sheet back with it, and every other app skips it.

`TileStack` goes through all tiles in the order in which the canvas draws them. One that lies in the same plane as an earlier one and overlaps it moves a fiftieth of a pixel to the front, together with the points that it shares with its neighbors. Blocks that touch stay where they are. It finds them with `FlatTile` and `TileCells`, the same way as `TileLevels` does for the canvas.

`ExportOptions.hasCleanEdges` turns both off, for models that share a texture. Files are exactly what the project says then, which is also what tests compare with. `EngineModel` in the tests reads and draws GLB files like an engine does.

Collisions become a `Collider` for each shape, and `CollisionNaming` says how an engine recognizes them. Unreal Engine only takes convex shapes, so others are divided for it. Engines without any rule get see-through meshes with a note in `extras`.

`ExportKind.sheets` writes `Sheet.composite` of every chosen sheet the way it is, without the borders that sheets get inside of model files.

`ExportPlaces` remembers folders for exports on this device. A project only has the number of its folder, in `ToolMemory`. For every project it knows by name what was written there and the last `ExportOrder`, which holds everything that an export depends on. `Editor.exportAgain` gives that to an `ExportController` of its own, so the Export panel can show something else. A file is only written when its contents are new, because apps that watch it would take it in again for nothing. One that the project has not written itself is never replaced without asking. Exported sheets follow their files from then on, see `SheetFiles`.

Pictures come from the same renderer as the canvas. A `RenderPlan` says what is shown at every moment and how it looks. It plays whole rounds of every clip and every moving tile, so that everything is back at the start when a video repeats. The canvas draws it inside the frame, and `RenderWriter` writes a copy of it as a picture, video, GIF or sprite sheet, so both always match. That goes on while people work in another mode. The file waits for them in Export then, and a note says so.

Pictures and videos can have a `PictureDepth`. Nothing else in the app knows about it.

* `FocusFinder` finds out what people look at. The middle of a model is somewhere inside of it, so rays from all sides tell how far in front of it the surface is. The answer does not depend on the view, or the blur would come and go while the model turns. A place that somebody has tapped is saved in `ToolMemory`.
* Fog belongs to the shaders of tiles, glass, light and ground, so that every edge fades the right way. Unless it has a color of its own, it takes the one of the background right behind each pixel, and far parts dissolve in it. Without a background they fade away. An outline only fades where the part that it goes around is nearly lost. Pixel art takes neither fog nor blur.
* Blur is worked out in `Depth.metal`, from an image of the model and its depth. Every pixel gets a width: how far a point spreads that is this much out of focus. In front of the sharp place it is below zero, so the same number tells what covers what. Whatever is nearer than a pixel covers it as far as it is wide itself, and whatever is farther away only shows as far as the pixel is wide. Nothing spills over the edge of something sharp that way.
* Wide blurs look at few places in smaller copies of the image. A pixel of such a copy never mixes sharp and blurred things. There is no chance in any of this, so the images of a video do not flicker.
* Colors add up as light, and what shines is brighter than white there. That turns lamps into bright discs.

A `RenderLight` belongs to `Project.lights`, but only `RenderPlan` puts it into a frame. `LightController` works like the one for pictures in the scene: while a light is in hand, it takes the touches from the mode, and the canvas gets the lights as well, at night. `LightShadows` draws what each light sees all around itself, and only draws that again when the light or something solid has moved. `Lights.metal` adds the light to the map that `GlowMaps` has for shining tiles, so tiles, glass and the floor know nothing about where light comes from. Shadows look for what is in the way first, and get softer the farther that is from what it shades. A surface is flat, so the place where a ray meets it is known exactly, and it never shades itself.

Large pictures are drawn in pieces. With blur, each piece has a margin wider than the widest blur, and all of them share one grid for their smaller copies. So every pixel is the same as if the picture had been drawn in one go.

## Import

`ModelImport` finds the models among files that were chosen together, and makes a project of each. Every format has a reader, which translates its file into an `ImportScene` and does nothing else. `ImportBuilder` does the rest, the same way for all of them, so whatever is improved there helps every format.

`ImportScale` decides how large a model becomes. The size in the file counts, unless its unit or its pixels make no sense. Everything that is chosen at once shares one scale, because the parts of a kit have to fit together. `ModelImport` looks at a few of the models for that before it reads all of them.

`ZipArchive` unpacks ZIP files into a folder with the same name, and everything goes on as if somebody had chosen that folder. Nothing in an archive is trusted: names that lead out of the folder are left out, and so are links. Sizes and checksums have to be right, and there is a limit for how much may come out. `PackedPictures` offers the pictures of an archive as sheets, and guesses which of them are whole sheets.

`RealFiles` in the tests runs whole kits from the web through the import, and draws every model. Set TILE3D_MODELS to a folder that holds them, and TILE3D_PICTURES to a folder for the results. No such file belongs into this repository.

* Parts find their place first. The model at rest is the one that its joints took hold of, because many files begin in the middle of a motion. Then it gets a size: pixel art goes by the size of its pixels, and everything else keeps its own unless that makes no sense.
* `ImportLayers` decides what becomes a layer. Kits consist of hundreds of small parts, which are joined by what they hang from or by their names. `ImportFolders` lets layers follow each other and makes folders of nodes that only hold others.
* A scene from this app comes back with all of its objects. The export leaves a note on their nodes, so whatever is above one of them is a folder of the scene. Every object is built on its own then, and only sheets are shared. Any other file becomes a single object. `restoreSheets` takes the borders out of the pictures again, as long as everything in them is still where their note says.
* `ImportPaint` makes sheets. A picture that only holds a color per square, and materials without a picture, become sheets with a tile for every color. What multiplies a picture goes into the tints of the tiles.
* `ImportTiles` puts two triangles together again when they were a quad, shares points, and cuts tiles where a picture repeats, because sheets never do.
* `ImportRig` keeps the joints that hold something or move others, and lets each bone end where the next one begins. `ImportClips` works every motion out on the frames of a clip. It keeps the keys of the file, or finds fewer when there is one on every frame.
* `ImportCollider` knows what engines call the shapes that things bump into. Files repeat points wherever a surface has an edge, so it finds out which polygons surround the same solid.

Nothing in a file can be trusted. `ByteReader`, `TextReader` and `JSONValue` never read beyond the end, numbers that are too large or no numbers at all are dropped, and nodes may lead around in circles. What is missing but not needed, such as a texture, is told by `ImportedModel.note`. A new reader has to go the same way, and a sample of its format belongs into the test that damages files. All samples are made by code in `ImportSamples` and `ImportKits`.

Maps from Tiled and LDtk are no models, so `ModelImport` hands them to `MapImport`. From there it goes the same way: `TiledReader` and `LDtkReader` translate their files into a `MapScene` and do nothing else, and `MapBuilder` makes a project with levels from that. Level mode is hidden until somebody turns it on, so `LibraryImport` does that for whoever brings a map. The samples are in `MapSamples`.

* `TiledNode` is an element of a file from Tiled. Its XML and its JSON say the same in slightly other words, so JSON is put into the words of the XML, and one reader is enough.
* `MapSheets` makes a sheet out of every tileset that is in use, without gaps between the tiles. It looks like the original picture, unless that would be too large. A layer that is tinted or lets others shine through gets a sheet with only its own tiles, because levels know nothing about colors.
* `MapBuilder` decides what there is to see. A layer that is only there for collisions shows nothing, and numbers without tiles are hidden, unless there is nothing else. Tiles that lie on each other in one layer get layers of their own, but only as far as something of them can be seen.
* `MapPiles` sorts the tiles of a layer into these grids. Rules in LDtk may move a tile by some pixels. No grid has a place for it, so such tiles go into one more layer without a level, together with whatever lies on them. That layer is above all grids of its own, because the canvas and `lift` both go by the order of the list. A layer that was moved as a whole is still a grid, only beside the others.
* `MapWord` knows what people call walls. `MapCover` puts everything together that says where nobody can walk: names, notes, shapes, and numbers with a finer grid than the tiles. It looks at 64 spots of every cell, and those that are covered by more than a third get a mark. Where nothing is drawn, such as around the edge, the lowest layer has it, but only right beside the map, because nobody gets past the first wall.
* In LDtk, the layers of a level can have cells of different sizes. Those that differ from most others cannot lie on them, so `lift` leaves a little room in between.

## Interface rules

* Native controls and Liquid Glass. Shared pieces are in `GlassControls.swift`.
* The canvas fills the window. Tools float at the leading edge, a panel at the top trailing corner, and a bar at the bottom.
* `PanelLayout` stacks the other panels below that one, and beside it when they need more room. In a narrow window, such as in portrait, there is only one column. What has no room there folds up to its title, and a tap on the title opens it instead of another one. The model and the map of a level move into the part of the canvas that stays free, see `Editor.moveAside`. Nothing moves for the history, because people only glance at it.
* What changes together changes in one `withAnimation`. When something else has changed right before it, SwiftUI looks at everything again while the next change is only announced, and a view that reads both never hears that it has happened.
* Panels may move several times before the next image. `onChange` and `task(id:)` can miss the last time, so `ValueWatch` tells the editor where they end up. Notes and the camera give way to them.
* The switches in the bar at the top open popovers instead of menus. A menu there would take the place of all of them. In windows under 600 points the system would leave them out, so they stand below its bar there, beside a menu with the modes.
* The system shows one menu, popover, sheet or alert at a time. Another one either never comes up, or closes the first one together with what somebody has done there. Whatever comes by itself waits until there is nothing else: the share sheet of a video that is finished in `ShareAnchor`, and everything that did not work in `alertInTurn`. An alert that only follows a tap needs none of that.
* Whatever stays at the top of the canvas for a while goes into `TopBars`, and notes appear below it. In small windows there is no room for that beside the panels, so these begin farther down (`Editor.panelInset`).
* Symbols with accessibility labels instead of text where the meaning is clear. As little text as possible.
* Whatever is greyed out says why, unless that is plain to see. `needs` takes the reason for buttons and shows it as a note when somebody taps, and a `MenuItem` has it below its name.
* Notes are written the way people talk: a few plain words with only the first one in upper case, which say what is missing or what to do. "No keyframes yet" is one, and anything that sounds like a riddle is not.
* Shortcuts for Copy, Undo and the like belong to the text field while somebody types, so they are disabled for as long as `Editor.isTyping`.
* `EditorCommands` has the menus and shortcuts for a keyboard. SwiftUI only lets them see what the root of the window says about itself, and nothing from a view that covers it, so `RootView` tells them about the open project.
* The system gives a small button also the fingers that come down close to it. Where something else is meant there, such as the row that the button is in, that needs a tap area of its own.
* Text uses plain punctuation. No em dashes, emoji or dots as separators.
