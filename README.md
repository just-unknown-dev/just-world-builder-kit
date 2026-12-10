# just_world_builder_kit

World building for [just_game_engine](https://engine.justunknown.com/) in 3D:
the pieces a level is built from — and, in the editor, the Level Designer
tools that make them. The kit owns its pieces whole: their components, what
draws them, what makes them solid and the files they keep.

| Piece | Component | Drawn | Solid |
| --- | --- | --- | --- |
| Blockout | the engine's 3-D shapes | as shapes | as shapes |
| Splines | `Spline3DComponent`, `SplineSweep3DComponent`, `SplineInstances3DComponent`, `PathFollower3DComponent` | a swept mesh; copies in one batch | the swept mesh |
| Grid tiles | `GridTiles3DComponent` + a mesh library (`.meshlib.json`) | batches per piece and block of cells | boxes merged along rows, or each piece's shape |
| Terrain | `Terrain3DComponent` + a `.jterrain` file | in chunks, rebuilt only where it changed, each at its own level of detail | a height field, holes and all |
| Scatter | `Scatter3DComponent` | batches per layer and square, each piece at its own level of detail, impostors far off, fading out at the layer's reach | opt-in boxes or capsules per layer |

What is solid is solid through a `Collider3DComponent` set to **Match shape** on a
static body (a platform on a route: a kinematic one); the editor's tools add
both. Scatter layers are solid only where they say so, and copies along a
spline (`SplineInstances3DComponent`) are only drawn. +Y is down in the engine:
heights are measured up, towards −Y.

## The pieces

- **Blockout.** Draw a box on any surface and pull it up to its height,
  outline a floor, drag a ramp or a flight of stairs from its foot to its
  top. Blockout makes the engine's own 3-D shapes, so a blocked-out level
  plays at once and can be dressed later.
- **Splines.** A `Spline3DComponent` is a path of points (Catmull–Rom, Bézier or
  straight; open or closed; each point with a roll). Lay a road, a wall, a
  pipe or a rail along it (`SplineSweep3DComponent`), copies of a model every few
  metres (`SplineInstances3DComponent`, which the editor can bake into entities), or
  move an entity along it with `PathFollower3DComponent` — loop, back and forth, or
  once, resting at the ends. A kinematic body on a route carries whoever
  stands on it. Looping an open spline jumps back to its start, and that
  jump flings whoever rides it: give a ridden loop a closed spline, or go
  back and forth.
- **Grid tiles.** A mesh library lists pieces — a model, or one of the
  engine's shapes — sized to its cells, each solid as its cell, as its own
  shape, or not at all (a new library's floors and walls are solid as their
  slabs). A piece's number is never given to another, so tiles of a piece
  taken out stay empty. A `GridTiles3DComponent` holds which piece is in each cell
  and how it is turned (any of the 24 quarter turns of a cube), packed small
  in the scene.
- **Terrain.** A `Terrain3DComponent` is ground shaped by hand: heights, four layers'
  weights and holes, kept in a `.jterrain` file beside the scene. It shows the
  four layers of a layered material file, or four colours. Its collision is
  rebuilt when a stroke ends, not at every dab. Each chunk is drawn at the
  coarsest level (every 2nd, 4th, ... sample) whose error stays under
  **LOD error** pixels on a screen 1080 high (2 by default; 0 draws every
  chunk whole), cross-fading as it changes; skirts under the edges chunks
  share hide where neighbours at different levels part.
- **Scatter.** A `Scatter3DComponent` holds layers — grass, rocks, trees, each a
  model or one of the engine's shapes in its colour — and the pieces
  painted of each, kept a layer's spacing apart. A model layer draws each
  piece at the level of detail its size picks (a model cooked with levels:
  **Levels of detail**), and beyond **Impostor beyond** metres as its model's
  impostor — a card of pictures of the model taken from all round on the
  GPU when first needed, lit like the model. Every layer fades out over the
  last tenth of its **Reach**. A model layer can draw with material files
  in place of the model's own (`ScatterLayer.materials`, by material name,
  `#<index>` or `*`), the entity's `MaterialOverrides3DComponent` on top:
  two layers of one model, two looks.

## Use

Give the engine the kit's extension and its systems (the Asset Store's
generated `storeExtensions` and the setup snippet do this for an installed
kit):

```dart
final engine = Engine(config: EngineConfig(
  extensions: [WorldBuilderKit.extension],
  services: [Graphics3D(), Physics3D()],
));
await engine.initialize();
WorldBuilderKit.registerSystems(engine.world);

await SceneLoader.loadAsset(engine.world, 'assets/scenes/level_01.scene.json');
// The level's terrains and tile libraries read: solid from the first step.
await WorldBuilderKit.ready(engine.world);
engine.start();
```

(A game that lists its systems itself adds `...WorldBuilderKit.systems()` to
the list instead of calling `registerSystems`.)

The systems tie sweeps, tiles and terrains to their splines and files before
physics runs — so they are solid even where nothing draws them — and move
path followers.

`WorldBuilderKit.ready(world)` reads the files a level's terrains and tiles
use, and lets go of those the last level used. Await it after loading each
level, before the game runs: without it the files are read in the background
once the game runs, and the ground is not solid until they arrive.

List the folders the kit's files live in among the game's assets, as a
scene uses them: `assets/tiles/`, `assets/terrain/<scene>/`.

## In the editor

Add `WorldBuilderModule()` from `package:just_world_builder_kit/editor.dart`
to the editor's modules (the generated `storeModules()` does this). It
appears as **World Builder** in the Level Designer's switch in 3-D scenes:

- **BLOCKOUT**: Block, Floor, Ramp — each solid as it is made.
- **SPLINES**: Spline — click points along any surface; Enter, a double-click
  or the first point finishes. It makes a path, a road, a wall, a pipe, a
  rail, posts, or a platform with its route. Drag a selected spline's points,
  raise them on their diamonds, add points on the "+"s, Alt-click to remove.
  The inspector lays the rest of the selection along a spline, and bakes
  copies into entities.
- **TILES**: Tiles — paint, erase, fill a box; on the floor level (Page Up /
  Page Down) or stacked on what is under the pointer — a drag stays on the
  level it began on; Z turns the piece, X and C tip it, Shift the other way;
  Alt-click picks one up. Selected tiles are painted from their own library.
  The Tiles panel chooses the library and the piece and makes a new library;
  a library opens in its own workspace.
- **TERRAIN**: Terrain — raise, lower, smooth, flatten, roughen, paint a
  layer, cut holes; Shift lowers what raises and fills holes back, `[` `]`
  the brush's size. The
  Terrain panel names the terrain being shaped, holds the brush (what it
  does, its size and strength, the layer it paints), makes a new terrain
  (its size, and its detail: coarse, medium or fine) and gives a shared one
  a file of its own. A new terrain's file is never another's: a name taken
  by a terrain renamed or removed, or by a file on disk, gets `_2`, `_3`….
  Terrain files are written when the scene is saved; one that cannot be
  written fails the save and stays to be written.
- **SCATTER**: Scatter — drag over the ground (terrain, tiles, shapes,
  models) for the chosen layer's pieces, each set down on what is under it;
  Shift erases. The Scatter panel names the scatter being painted, holds the
  brush, lists the layers with their pieces and edits the chosen one; the
  inspector edits every setting of every layer.

The side panel's TILES, TERRAIN and SCATTER sections open with their own
tools. The project's mesh libraries and models are listed once, off the UI
thread, and listed again when one changes.

Each stroke is one undo step.

`lib/just_world_builder_kit.dart` never imports the editor: a release build
ships the runtime only.
