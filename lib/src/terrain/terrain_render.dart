import 'dart:math' as math;

import 'package:just_game_engine/just_game_engine_3d.dart';
import 'package:just_game_engine/just_game_engine.dart';

import 'terrain_3d_component.dart';
import 'terrain_data.dart';
import 'terrain_files.dart';
import 'terrain_mesher.dart';

/// Draws a [Terrain3DComponent] in chunks, each made again only when a sample in it
/// changed: with its layered material file when it has one (the layers'
/// weights in the vertex colour), else in its layers' colours mixed.
///
/// With levels of detail ([Terrain3DComponent.lodError] above 0) each chunk
/// is its own level-of-detail group: drawn at the coarsest level whose
/// error, seen from where the camera is, stays under that many pixels,
/// cross-fading as it changes, its shadow at the level it is drawn at (the
/// ground's shadow lies on itself), and never culled.
final class TerrainRenderProvider extends RenderProvider<Terrain3DComponent> {
  TerrainRenderProvider(this.context);

  /// The engine the files are loaded for.
  final EngineContext context;

  TerrainFiles get _files => TerrainFiles.of(context);

  Material3DLibrary? _library;
  ModelUploader? _uploader;
  GpuMaterial? _plain;

  // Chunks built, by terrain and place: what they were built from, what
  // was uploaded and its levels.
  final Expando<Map<(int, int), (Object, GpuPrimitive?, ProvidedLod?, OccluderMesh?)>>
  _chunks = Expando();

  @override
  Object? revisionOf(Terrain3DComponent t) => (
    identityHashCode(t.loaded),
    t.loaded?.revision,
    t.size,
    t.material,
    Object.hashAll([for (final c in t.colors) c.toARGB32()]),
    t.chunkCells,
    t.castShadows,
    t.lodError,
    _files.revision,
    t.material.isEmpty ? null : _library?.revision,
  );

  @override
  void build(
    RenderProviderContext ctx,
    Entity entity,
    Terrain3DComponent t,
    RenderProviderOutput out,
  ) {
    t.link(_files);
    final data = t.loaded;
    if (data == null) return;
    if (!identical(_uploader, ctx.uploader)) {
      _uploader = ctx.uploader;
      _plain = null;
    }
    _library = ctx.shapes.library;
    final layered = t.material.isEmpty ? null : _library?.gpuOf(t.material);
    final material =
        layered ??
        (_plain ??= ctx.uploader.material(
          const Material3DData(metallic: 0, roughness: 0.95),
        ));
    final cells = t.chunkCells.clamp(8, 128);
    final perSide = TerrainMesher.chunksPerSide(data.resolution, cells);
    final cache = _chunks[data] ??= {};
    final levels = t.lodError > 0;
    final mode = (
      layered != null,
      t.size,
      cells,
      Object.hashAll([for (final c in t.colors) c.toARGB32()]),
      t.lodError,
    );
    for (var cz = 0; cz < perSide; cz++) {
      for (var cx = 0; cx < perSide; cx++) {
        final key = (mode, chunkRevision(data, cx, cz, cells));
        final known = cache[(cx, cz)];
        GpuPrimitive? primitive;
        ProvidedLod? lod;
        OccluderMesh? occluder;
        if (known != null && known.$1 == key) {
          (_, primitive, lod, occluder) = known;
        } else {
          // the ground hides what is behind a hill: a coarse grid of it,
          // lowered so it never stands above the ground drawn
          occluder = TerrainMesher.occluder(
            data,
            cx: cx,
            cz: cz,
            chunkCells: cells,
            size: t.size,
          );
          final mesh = TerrainMesher.chunk(
            data,
            cx: cx,
            cz: cz,
            chunkCells: cells,
            size: t.size,
            colors: layered == null ? t.colors : null,
            levels: levels,
          );
          final radius = mesh.bounds.isEmpty
              ? 1.0
              : 0.5 * (mesh.bounds.max - mesh.bounds.min).length;
          lod = mesh.lods.isEmpty
              ? null
              : ProvidedLod(
                  ModelLodInfo(
                    screenSizes: [
                      for (final e in mesh.errors) screenSizeFor(e, radius, t.lodError),
                    ],
                    fadeSeconds: 0.3,
                  ),
                  shadowLevelOffset: 0,
                  cullScreenSize: 0,
                );
          primitive = mesh.triangleCount == 0
              ? null
              : ctx.uploader.uploadPrimitive(
                  PrimitiveData(
                    vertices: mesh.vertices,
                    indices: mesh.indices,
                    material: 0,
                    bounds: mesh.bounds,
                    hasTangents: false,
                    lods: [
                      for (var k = 0; k < mesh.lods.length; k++)
                        PrimitiveLod(
                          mesh.lods[k],
                          error: mesh.errors[k] / (2 * radius),
                        ),
                    ],
                  ),
                );
          cache[(cx, cz)] = (key, primitive, lod, occluder);
        }
        if (primitive != null) {
          out.addMesh(
            primitive,
            material,
            castShadows: t.castShadows,
            lod: lod,
            occluder: occluder,
          );
        }
      }
    }
    // Bigger chunks than before: the pieces past the new last ones go.
    if (cache.length > perSide * perSide) {
      cache.removeWhere((at, _) => at.$1 >= perSide || at.$2 >= perSide);
    }
  }

  /// How many chunks it keeps for [data] — what it drew last, a piece of
  /// the ground each.
  int chunksKept(TerrainData data) => _chunks[data]?.length ?? 0;

  /// The screen size below which a level [error] metres off the ground is
  /// drawn, for a chunk whose bounding sphere is [radius] metres: where
  /// that error looks [pixels] high on a screen 1080 high. A level with no
  /// error at all (flat ground) is drawn at any size.
  ///
  /// The error looks `error · p5 / (2 · d)` of the view's height at `d`
  /// metres, the chunk `radius · p5 / d` (its screen size): so the error is
  /// under [pixels] while the screen size is under `2 · pixels / 1080 ·
  /// radius / error`.
  static double screenSizeFor(double error, double radius, double pixels) =>
      error <= 1e-6 ? double.maxFinite : 2 * (pixels / 1080) * radius / error;

  /// What chunk ([cx], [cz]) of [cells] cells is built from: its blocks'
  /// revisions.
  static int chunkRevision(TerrainData data, int cx, int cz, int cells) {
    final last = data.resolution - 1;
    final i0 = cx * cells, j0 = cz * cells;
    final i1 = math.min(i0 + cells, last), j1 = math.min(j0 + cells, last);
    var h = 17;
    for (final (bx, bz) in data.blocksIn(i0, j0, i1, j1)) {
      h = Object.hash(h, data.blockRevision(bx, bz));
    }
    return h;
  }
}
