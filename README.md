![A castle out of stone tiles, by day and with lit windows at night](docs/Castle.png)

# Tile3D

A 3D modeler for iPad that builds low poly pixel art out of tiles.

Tiles, blocks and shapes take their texture from a tile sheet and snap to its pixels. Pull them into form, paint on them, and move them with bones and keyframes. A scene is made of layers and folders, as many as you like, and each of them can have a skeleton and clips of its own.

## Modes

* **Model** places tiles, blocks and shapes such as planes, stairs and spheres. It edits points, edges, faces, and whole layers and folders.
* **Pixel** draws tile sheets, with layers and a palette, next to a live view of the model. It also paints right on the model, tile by tile or on an [unwrapped texture](#unwrapped-textures).
* **Level** builds floors, walls and whole houses on a grid, on a map from above and in 3D at the same time. Collisions for games follow by themselves. It is new, and has to be turned on under Modes in the settings. Opening a map from another editor turns it on as well.
* **Rig** fits a skeleton into people, animals and birds, or adds single bones, with a mirror for the other side. With several layers, a line shows which one gets them, and a folder gets them for everything in it. In the list, a bone that is dragged onto another one hangs from it. What each bone moves is worked out by the app and can be painted by hand, and Auto Weights starts over. Hats, capes and whatever is in a hand go with the part that they belong to, and the base below a figure stays where it is. Models work without a rig.
* **Animate** poses bones and layers and sets keys on a timeline. Motions such as walking or jumping are ready to use for rigged models. Animals walk and gallop, and birds fly.
* **Export** writes a whole scene, or single layers and folders, as GLB or FBX, with settings for Blender, Godot, Unity, Unreal Engine and Haptic. Every layer or every folder can also go into a file of its own. Tiles get a border in the texture and stand out a tiny bit where they lie on others, so that engines show no lines between them and nothing flickers. Models that should share a texture can keep the whole sheet instead, with a switch under Details. It also renders pictures, videos, GIFs and sprite sheets. A video goes around the model, unless Turntable is off. Sheets saves the tile sheets as PNG files, pixel by pixel, for going on with them in a drawing app. Before a model leaves the app, tiles that lie on top of each other, gaps that one tile would close and empty layers are listed above the button. A tap shows them or fixes them, and you can tell it to ignore some. Models and sheets can always go into the same folder, for example the one of a game. A button at the top does the last export again from any mode then, and an app that has the file only sees that it is newer.

In Model and Pixel, a mirror repeats everything on the other side: left and right, front and back, up and down, or any of them together. It shows where it stands, and a handle moves it. That is a step like any other, so Undo brings it back.

Tiles can lie on others, such as a window on a wall. Whatever was placed last is on top, from everywhere and however flat the view is. Layers that are locked stay as they are, and are still something to build on: start on one of them and drag over its rim, and new tiles go on right beside it.

When points move, their tiles either stretch the texture or show more or less of it, like a window that is made larger. The button Texture switches between Stretch and Clip.

Selected tiles show their place on the sheet, which can be dragged and stretched there. Corners moves every corner on its own. Unfold lays the tiles side by side like a box of paper that is folded open, so that one picture runs around the edges between them. A sheet that is too small for that grows, and every tile takes its picture along, so the model looks the same and each of them can be painted on its own. With whole layers selected, Paint opens the sheet for all of their tiles at once, so a house gets another color with a single tap.

Handles move, rotate and scale the selection. All of them can be there at once, or only those for one of the three. On a keyboard, Q, W, E and R switch between them. The button with the numbers beside them opens what is behind that: where the selection is, how far it is turned and how large it is. Each of them can be typed, and the link beside the size keeps its proportions. Layers remember how far they were turned and scaled, so 0° always brings them back. A small label above the bar tells how much is selected, such as 36 Faces.

Points and edges that the model covers shine through, and a finger reaches them as well, unless Select Through is off. Without a point, the ones around it are joined, so deleting one leaves no hole behind. Add Point, next to the two ways to cut, puts a new one on a side of a tile or somewhere inside of it, right between two pixels. The new points are in hand as soon as Select is back.

More can grow out of whatever is selected. Extrude shows an arrow for every way that new tiles can go from faces, edges or points: a tap on one adds a tile there, a drag as many as you like, and the arrows come along to the new end. With Extrude Outward, sides that look in different directions each go their own way. Divide puts a point in the middle of every edge and makes four tiles out of one. Fill closes what is empty in between, such as missing tiles in a wall, a hole, or the gap between two houses, and Bridge joins two edges.

Every shape from the gallery is a layer of its own and stays a shape. Take the Shape tool, and its handles are back: pull its sides, turn it, or give it more sides, wherever it has been moved or turned since. A shape that gets larger shows more tiles instead of stretching them, also with the handles and the numbers for whole layers. A small sign in the scene list tells which layers are shapes. Convert to Tiles makes an ordinary layer out of one, and so does everything that changes single points, edges or faces. The app asks before that, unless you never want to be asked again, and a switch in the settings brings the question back. Layers that are merged are ordinary ones as well.

Modifiers change how whole layers look, and leave their tiles alone. Smooth lets neighbors go over into each other, up to the angle that you choose, so a round tower looks round and its edge stays sharp. Bevel takes the place of sharp edges, with as many segments as you like, and Round turns blocks into pebbles. While you work on points, edges or faces, you see the tiles as they are. Everywhere else, and in every file, you see the finished shape. Apply makes ordinary tiles out of it.

Isolate hides everything but the selection, which makes it easy to work on places that something else covers. Show All at the top of the canvas, or Escape on a keyboard, brings everything back. It is only a way of looking, so nothing of it is saved or exported, and Pixel keeps it for painting on the model. The eye of a single part in the list of the scene works the same way.

Merge Overlapping makes one part out of several that touch. It joins points that lie on top of each other and removes tiles that are there twice or hidden between two parts. How far apart the points may be can be changed right after it.

Flat pictures can become solid. The first shape in the gallery is the chosen tile itself, cut out along its pixels and as many pixels thick as you like, which suits swords, signs, fences and flowers. The sides show the pixels along the edge. Make Solid does the same with tiles that are selected in the model, Make 3D with a tile or a few selected pixels in Pixel, and Import in the menu of the scene list with picture files, which stand in the scene as solid layers right away.

From Views in the same menu makes a body out of what something looks like from the front, the side and above, with the colors already on it. The pictures come from the tiles of a sheet or from Photos and Files, and one of them is enough. Pixel art that somebody has enlarged gets its real pixels back, also from a blurry photo or a screenshot, and any other picture is drawn with as many pixels as you like. A plain background, such as white paper, goes away by itself, and a button on the picture brings it back. Extrude makes it as deep everywhere, Inflate round like a balloon, and Revolve round like something from a lathe. Depth, Bevel and Roundness change that shape, Relief puts dark pixels behind bright ones, and with Flat Back only the front has a shape. Out of two or three pictures comes a body that all of them agree on. Everything is low poly, with slopes where the pixels have stairs. Without Smooth, it is made of blocks. A preview shows it in a room with the pictures on its walls, and whatever does not fit together is red there.

Import Studio makes a figure out of a single sprite, part by part. It is new, and has to be turned on under Modes in the settings. Then it opens from the same menu, or from the library without any project. The sprite falls into head, body, arms, legs and whatever somebody carries by itself, and each part is a Block, Round, Soft or Flat, with its own depth. Soft parts are round on all sides, and the light goes over them without any edges. New parts are drawn on the sprite with a finger, or filled with a tap. A plain background and the outline go away, whatever color and width that has, and nobody has a second face on the back. Crates, dice and blocks of ground from an isometric game become real boxes instead, with a picture on each side, and a switch turns that on or off. What comes out is a folder with a layer for each part, so a skeleton fits right away, and a sheet with the front, the back and all sides for painting on it.

Trim to Shape leaves out the clear pixels of selected tiles. They look the same as before, but nothing around them is there anymore, and they can be pulled into depth as a whole. Exports have a switch for this under Details, which only changes the file: it has more triangles then, and an engine has much less to draw that nobody can see.

A project can have any number of tile sheets, with tiles of any size. The menu at the name of the sheet adds an empty one, or one from Photos, Files or the clipboard. It finds the tile size and the gaps between the tiles by itself. In a ZIP file, all pictures can be chosen from. The menu of a layer or a folder in the scene list exchanges the sheets that it shows for others.

A color palette has a tile for each of its colors. It can be a sheet of its own, or go onto a layer of one in Pixel, where it finds room beside everything else. With Replace Picture in the menu of a sheet, it takes the place of that, and every tile of the model turns into the color that comes closest to it.

Sheets that were changed in another app come back with Replace Picture in the same menu, from Files or Photos, and everything that uses them shows it at once. Several files find their sheets by their names. Only the pixels that differ change, so layers, light and moving tiles stay.

A sheet that came from Files follows its file. Whatever somebody saves there in a drawing app is on the model a moment later, side by side or when you come back, and one step takes it back. What was painted here meanwhile stays, because only what is new in the file changes. Update Automatically in the menu of the sheet turns that off, and Reload shows the file exactly the way it is.

Tiles can move. Water flows, fire flickers and grass sways: the Motion button shows the chosen tile in every ready made motion, and one tap lets all of these tiles in the model do the same. Tiles that lie side by side on a sheet can play in turn, and Pixel mode has a strip for drawing the pictures by hand. Videos, GIFs, sprites and GLB files keep the motion.

## Unwrapped textures

Tiles share their pixels, so a dot on one of them is on all others that show the same tile. Unwrap, in the menu of a layer or a folder, gives everything in there a texture of its own instead. The model looks the same as before, but every face has its own pixels, so you can paint each spot of it by itself, right on the model or flat in Pixel. Whatever is unwrapped together shares one texture. With faces selected, only these get one, so a painted door can be in a wall of tiles.

The app finds a place for every face. A side stays in one piece, those that touch each other lie side by side wherever a picture can run on, all of them stand upright, and nothing is stretched. You choose how many pixels a tile has: as many as on your sheets, or up to eight times that. This can be changed later as well.

When the model changes, its texture keeps up. New faces get room and look like the tile that they come from, larger ones get more pixels, and nothing that you have painted is lost. Tiles that are added to an unwrapped layer become a part of its texture. Linked copies share theirs, and any other copy can get one of its own as soon as you paint on it.

On the model, the brush goes on around every edge, and is as wide on ordinary tiles as on a finer texture. Fill paints a whole side up to its edges, and Replace Color does that everywhere on the layer. On the flat texture, thin lines show where each piece ends, and nothing can be painted beside them. Fine textures have larger brushes. Exported models bring the same texture along, ready for a drawing app, and come back with it.

## Levels

![The same small village as a map from above and in 3D](docs/Level.png)

Choose a tile and draw the floor on the map, the way every map editor works. The card in the corner shows the level in 3D, and a tap on it changes places. All tools work on both sides.

* Walls are drawn as a line, or all around a room, which gets its floor right away. A side and an upper side can have tiles of their own. Tiles that lie above each other on the sheet make a wall whose top and bottom stay in place, while the middle repeats.
* Raise pulls ground up: a single cell, an area, everything connected, or every cell with the same tile. It gets walls, or with Slopes the ground around it goes up as well and stays in one piece, for hills and valleys. With a height below zero, the same tool digs, such as for water.
* Heights do not have to be whole numbers. A tap on one opens keys for any other, such as 0.5. On the map, a small number in its corner tells how high a tile is, wherever there is room for it.
* A tap on a wall makes a door or a window. In 3D, a drag on the wall decides how large the hole gets. A second tap closes it.
* Ramps and stairs lead up to whatever is higher beside them, and get less steep the longer they are drawn.
* Trees and other whole models come out of the library, or from the scene with the object brush. They stand in the cells, on whatever is there.
* Selected cells can be moved, raised, turned and copied together. The ground below a wall stays where it is.

Layers lie on top of each other, so flowers follow a hill when it grows. A layer can also float at a height of its own, as the floor of an upper story.

Collisions tell a game where people cannot go. They only show while the Collision tool is in hand. Its switch Auto Collision makes them from the level and follows every change, with as few shapes as possible: one for a floor, one for each straight piece of a wall, nothing where a door is, and a wedge for a whole ramp. A drag draws a box, a ramp, a cylinder or a ball by hand, on the map or in 3D. A tap takes a shape in hand, to move it, to pull its sides or to delete it. Edit Shapes does that with the automatic ones as well. From then on they stay the way they are.

A level stands in the scene next to everything else, so it can be painted on, rendered and exported like that. It keeps its grid when it is saved. Turn into Model makes ordinary tiles out of it.

## Light

Tap a lamp with the glow tool, and it shines. Tap it again, and it stops. A drag paints light with the brush, and a slider sets how bright it is. This works on tile sheets and right on the model.

The button beside the slider lets light flicker, pulse or blink, slow or fast, and everything around it gets darker and brighter as well. Videos and GIFs of the night loop with it, and GLB files take it along.

It gets dark while the tool is in use, and the view options have a switch for the night as well. Things that shine have a halo then, and light up what is around them. Pictures, videos and sprites can show the night too. Exported models take their light along as emissive materials.

## Pictures and videos

The canvas shows a picture or a video exactly the way it will be saved. Turn the model, move the sun, add an outline or turn everything into pixel art.

Every project has a camera, which begins right beside the model and keeps all of it in the picture. Tap it in the scene or in the list, and you can drag it to another place, or choose what it looks at, while a small picture shows what it sees. A tap on that picture opens Export. The project remembers where you leave it, and the eye in the list hides it.

In Export you look through the camera. One finger turns it around the model, two fingers move the picture and zoom at once, and the joystick beside the compass goes through larger scenes. A tap on Camera in the list steps out of the picture, so that the camera can be dragged from outside there as well.

Lights go into the scene like anything else, with Light in the menu of the scene list. Each has a color and a brightness, casts soft shadows, and shines everywhere or like a spotlight on whatever you point it at. It can flicker, pulse or blink too. The model shows what a light does while it is in hand, and it works right in the picture too. Lights are saved with the project, but only pictures, videos and sprites have them. Exported models do not.

Blur makes a scene look like a tiny model on a table. The model is sharp where people look first, or wherever you tap. Fog lets far parts fade into the background, or into a color that you choose.

Behind the model there is nothing at all, a color, a gradient or a picture of your own. A photo fills everything, and a small drawing repeats like tiles, as large as you like. The last few pictures stay in the panel.

A timelapse is a video of how the model came to be, from the first tile to the last. Turn it on for a video, or tap the film in History, and choose how long it takes. The camera goes around the model once, follows from where you looked while you worked, or stays where it is. A sheet shows in the corner while you were drawing on it. Whatever you have taken back is left out, and the finished model stays for a moment at the end. Single layers and folders can have a timelapse of their own.

## Starting

A new project starts with a cube in the middle, which is a shape like any other. It comes with a palette of plain colors, with stone tiles by Kenney, or with your own picture of tiles from Photos or Files. The size of the tiles and the gaps between them are recognized. The app brings no models of its own, and every project can become a template to start from.

For trying out skeletons and motions, Add Test Models in the settings makes a project with plain figures, animals, a bird, a snake and a crate. All of them have a skeleton already, and New Skeleton in Rig fits another one.

The scene is a list of layers and folders. Below a layer are others that hang on it, and the parts of it that stand on their own. Folders are only there when you make them: Group in Folder puts everything that is selected into one, and from then on it acts as one thing with an origin of its own, until Ungroup takes it apart again. Focus moves the camera to anything in the list, without coming closer. With points, edges or faces in hand, a tap on a layer selects all of those in it. A swipe to the side adds a row to the selection or takes it out again, and a tap with two fingers selects everything from the closest selected row to that one, wherever it is. Rows that are selected together also move together, and Merge makes one layer out of them, or out of a folder. Any row can be dragged into a folder, out of it, or onto another layer to hang on that. On the canvas, every tap on the same thing goes one level deeper: the folder, the layer, the part. Once you are inside of a folder, a tap on a neighbor takes that one right away. Level, Rig and Animate begin with the folder as well, so a house does not fall apart when it moves in a level. With Points, Edges or Faces, a tap on a part takes only those of this part in hand, in the list as well as on the canvas. Whatever is built goes into the layer in hand, also on top of something else.

Copy, Paste, Duplicate and Delete are always side by side in the bar, for single tiles, layers, folders, the cells of a level and pixels. The copy of a folder is another folder. Move a copy and duplicate it again, and the next one goes on the same way for as long as it stays selected, which makes stairs, fences and flowers. Copies can go into other projects and bring the pictures along that they need.

Linked copies always look the same: change one tree, and all of them change. Duplicate makes them out of layers and folders, as often as you like, and Unlink lets one of them go its own way, or all at once. A small link in the list and in the bar shows what is linked. A tap on it selects all copies, or lets them share one row. A painted forest does that from the start, and the project remembers it. The object brush paints with whole layers and folders, from the scene or the library, and turns and scales every copy a little, which makes a forest out of one tree.

A collision is a layer inside of another one that games bump into and that no picture ever shows. The app makes one that follows the model with a few simple shapes, or you begin with an empty one. Every shape in it can be moved, cut and pulled like anything else, new ones come from the same tools, and each layer has an outline in its own color. Exported models bring them along, named the way Godot and Unreal Engine expect it.

## Library

The library keeps models for use in all of your projects. It has a tab in the main menu, and a panel in Model and Level mode.

* Save layers and folders from your projects, or import 3D files and tile maps from other apps. Several files, whole folders and ZIP files can be imported at once. They can also be dropped onto the library, or opened with Tile3D from Files and other apps.
* In the panel, tap a model to place it, pull it out to where it belongs, or paint with it. Hold it for its menu, where Edit opens it for changes. Closing it leads back to your project.
* In the main menu, tap a model to look at it from all sides and to change it. Its menu starts a project with a copy of it.

Models can go right into a scene as well, with Import in the menu of the scene list, or by dropping them there. Whole kits go into the library.

Models from other apps become layers like any other, in a folder with the name of the file when there are several: GLB, glTF, FBX, OBJ, USDZ, STL, PLY and VOX files, alone, or as a folder or ZIP file with everything that belongs to them. They stand upright in a sensible size, the parts of a kit fit together when they are imported all at once, and they bring their textures, colors, lights, bones, motions and collisions along. Triangles that were a quad once are one again, textures that repeat are cut into tiles, and groups become folders, so all of it can be edited and painted as if it had been made here. A scene that was exported from here comes back with all of its layers and folders. Only USDZ files leave their bones and motions behind.

Maps from Tiled (TMX and TMJ) and LDtk come in the same way and become levels. Every tileset is a sheet, every layer of tiles is a layer, and groups are folders. Tiles stay flipped and turned the way they were and keep their place to the pixel, animated ones move, and trees and everything else that is larger than a cell stands up. What a map says about walls and collisions becomes a collision. Each level of an LDtk world stands at its place in the world. Isometric and hexagonal maps cannot be opened.

## Pictures to build from

Sketches, photos and sprites can stay in sight while you build, in every mode. They come from Photos, Files, the camera or the clipboard, or are dropped on the canvas. One finger moves a picture, two make it larger or smaller, and a tap shows what else can be done with it.

For tracing, a picture stands in the scene behind the model, seen exactly from the front, the side or above. It shows from both sides, and its menu has a switch for that. In Pixel mode, a finger that rests on a picture takes a color from it.

## Touch

| Gesture | Result |
| --- | --- |
| Tap | Place, select or paint |
| Drag | Turn the view |
| Press, then drag | Draw several tiles, or select an area |
| Drag with Apple Pencil | Draw or edit |
| Pinch | Zoom |
| Drag with three fingers | Move the view |
| Tap with two or three fingers | Undo or redo |
| Press | Show what can be done there |

The map of a level never turns. One finger draws there, and two fingers move and zoom it.

The grid for new tiles follows the view, or stays on the floor, the front or the side when you choose one. Plus and minus move it, and it stays where you put it. Grid Size, under View in the bar at the top, makes its cells smaller or larger than a tile, such as half of one. New things land on it and tiles keep their size. In a level, walls get as thin as that, and everything can be moved and raised by as little. View also has Zoom to Fit for the whole model, and Reset Camera Focus, which lets the view turn around the middle of the world again.

The button at the end of the bar at the top turns on Focus Mode. Everything goes away but the canvas and this button, and the tool in hand goes on working. A second tap at the same place brings it all back.

A button that is greyed out says what is missing when you tap it.

In portrait, panels without room fold up to their titles. A tap on a title opens one instead of another.

With Draw with Finger turned on, one finger draws, and two fingers turn and zoom. A joystick can move the view as well, as fast as you like. Both are in the settings, and under View in the bar at the top, together with Gestures, which shows all of them.

## History

The clock in the bar at the top shows everything that was done to the project, back to the very beginning. Every few minutes of work are a row with the time and a small picture of the model, or of the sheet in Pixel, and each row opens up into its single steps.

A tap shows what the model looked like then, and changes nothing. Turn it, look at it from all sides, and compare it with others. Back to Now leads back to the project, and Go Back makes the earlier state the present one. That is a step like any other, so a single Undo brings back everything that came later.

In Model, undo takes back selections too. A face that you have selected by mistake is gone with one tap, and what you have lost with a tap beside the model is back. The list leaves these out, because they change nothing.

Nothing ever gets lost. Steps that you have taken back stay in the list, in a lighter color, even when you have done something else since then.

The film at the top of the list turns all of it into a timelapse, see [Pictures and videos](#pictures-and-videos).

## Files

Projects are `.tile3d` packages that save automatically, together with every step that led to them. Undo still works after a project was closed. They are kept in the Tile3D folder in the Files app, together with templates and the library. Projects from other places, such as iCloud Drive, stay where they are.

Pictures to build from are saved with the project, but they never show in anything that you export.

## Building

Open `Tile3D.xcodeproj` in Xcode 27 or later and run it on an iPad or simulator with iPadOS 27. [docs/Architecture.md](docs/Architecture.md) explains how the code is organized.

## License

The code is here to be read. All rights are reserved, see [LICENSE](LICENSE). Whatever you make with the app is yours.

## Credits

The palettes PICO-8 by Lexaloffle, Sweetie 16 by GrafxKid, Endesga 32 and Endesga 64 by ENDESGA, DawnBringer 32 by DawnBringer, Resurrect 64 by Kerrie Lake, AAP-64 by Adigun A. Polack and Apollo by AdamCYounis are shared by their authors on [Lospec](https://lospec.com/palette-list).

The sheets Stone, Sand, Marble and Rock are [Pixel Platformer Blocks](https://kenney.nl/assets/pixel-platformer-blocks) by Kenney, released under CC0.
