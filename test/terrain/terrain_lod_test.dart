// Terrain levels of detail: each chunk's coarser levels (every 2nd, 4th,
// ... sample over the same vertices) and how far each is off the ground;
// skirts under the edges chunks share, deep enough to hide where two
// neighbours at different levels part; and the runtime drawing a far chunk
// coarse, a near one fine.
@Tags(['graphics3d'])
library;

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_game_engine/just_game_engine.dart';
import 'package:just_game_engine/just_game_engine_3d.dart';
import 'package:just_graphics_engine/just_graphics_engine.dart'
    show NullGpuDevice, rendererNullShaders;
import 'package:just_world_builder_kit/just_world_builder_kit.dart';

/// Rolling hills, [n] samples a side.
TerrainData _hills(int n) {
  final data = TerrainData(n);
  for (var j = 0; j < n; j++) {
    for (var i = 0; i < n; i++) {
      data.heights[data.index(i, j)] =
          3 * math.sin(i * 0.15) + 2 * math.cos(j * 0.11) + 0.3 * math.sin(i * 0.9 + j * 0.7);
    }
  }
  return data;
}

Vector3 _at(TerrainChunkMesh m, int v) => Vector3(
  m.vertices[v * kVertexFloats],
  m.vertices[v * kVertexFloats + 1],
  m.vertices[v * kVertexFloats + 2],
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('levels', () {
    test('each coarser level a quarter the triangles, further off the ground', () {
      final data = _hills(65);
      final mesh = TerrainMesher.chunk(
        data,
        cx: 1,
        cz: 0,
        chunkCells: 32,
        size: 64,
        levels: true,
      );
      // every 2nd, 4th, 8th, 16th, 32nd sample
      expect(mesh.lods, hasLength(5));
      expect(mesh.errors, hasLength(5));
      final grid = [for (final l in [mesh.indices, ...mesh.lods]) l.length ~/ 3];
      // the grid's triangles, then the skirts' (two inner edges: x = 32
      // and z = 32)
      expect(grid.first, 32 * 32 * 2 + 2 * 32 * 2);
      expect(grid[1], 16 * 16 * 2 + 2 * 16 * 2);
      expect(grid.last, 2 + 2 * 2, reason: 'one quad and its skirts');
      for (var k = 1; k < mesh.errors.length; k++) {
        expect(mesh.errors[k], greaterThanOrEqualTo(mesh.errors[k - 1]));
      }
      expect(mesh.errors.first, greaterThan(0));
      // each level's triangles face up and index the same vertices
      for (final l in mesh.lods) {
        for (final i in l) {
          expect(i, lessThan(mesh.vertices.length ~/ kVertexFloats));
        }
      }
    });

    test('flat ground: no error at any level; a hole: no levels', () {
      final flat = TerrainMesher.chunk(
        TerrainData(33),
        cx: 0,
        cz: 0,
        chunkCells: 32,
        size: 32,
        levels: true,
      );
      expect(flat.errors, everyElement(0));
      expect(
        TerrainRenderProvider.screenSizeFor(0, 20, 2),
        double.maxFinite,
        reason: 'drawn coarsest at any size',
      );
      final holed = TerrainMesher.chunk(
        _hills(33)..setHole(5, 5, true),
        cx: 0,
        cz: 0,
        chunkCells: 32,
        size: 32,
        levels: true,
      );
      expect(holed.lods, isEmpty, reason: 'a coarse level would close it');
    });

    test('the screen size a level is drawn under keeps its error under the pixels asked', () {
      // A chunk of radius 23 m, a level 0.5 m off: drawn below the size
      // where 0.5 m is 2 px of 1080.
      final s = TerrainRenderProvider.screenSizeFor(0.5, 23, 2);
      const p5 = 1.7320508; // 60°
      final d = 23 * p5 / s; // where the chunk is that size
      final pixels = 0.5 * p5 / (2 * d) * 1080;
      expect(pixels, closeTo(2, 1e-6));
    });
  });

  group('skirts', () {
    test('only under edges shared with another chunk, facing out of it', () {
      final data = _hills(65);
      final corner = TerrainMesher.chunk(
        data,
        cx: 0,
        cz: 0,
        chunkCells: 32,
        size: 64,
        levels: true,
      );
      final w = 33;
      final skirtVertices = corner.vertices.length ~/ kVertexFloats - w * w;
      expect(skirtVertices, 2 * w, reason: 'two inner edges: x = 32 and z = 32');
      final centre = Vector3(-16, 0, -16);
      var walls = 0;
      for (var t = 0; t < corner.indices.length; t += 3) {
        final a = _at(corner, corner.indices[t]),
            b = _at(corner, corner.indices[t + 1]),
            c = _at(corner, corner.indices[t + 2]);
        final face = (b - a).cross(c - a);
        if (face.y.abs() > 1e-6) continue; // the ground's
        walls++;
        final out = (a + b + c) / 3 - centre;
        out.y = 0;
        expect(face.dot(out), greaterThan(0), reason: 'faces out of its chunk');
      }
      expect(walls, 2 * 32 * 2);
      // no skirts without levels
      final plain = TerrainMesher.chunk(data, cx: 0, cz: 0, chunkCells: 32, size: 64);
      expect(plain.vertices.length ~/ kVertexFloats, w * w);
    });

    test('deep enough for any two levels of neighbours to meet in them', () {
      final data = _hills(65);
      final a = TerrainMesher.chunk(data, cx: 0, cz: 0, chunkCells: 32, size: 64, levels: true);
      final depth = TerrainMesher.edgeError(data, cx: 0, cz: 0, chunkCells: 32);
      expect(depth, greaterThan(0));
      // The shared edge x = 32 (i = 32): this chunk at its own level, the
      // neighbour at each coarser one: where they part, never more than
      // the skirt hangs.
      double line(int step, int j) {
        final a0 = (j ~/ step) * step, b0 = math.min(a0 + step, 32);
        if (a0 == b0) return data.height(32, a0);
        final t = (j - a0) / (b0 - a0);
        return data.height(32, a0) + (data.height(32, b0) - data.height(32, a0)) * t;
      }

      final skirt = a.bounds.max.y - (-data.heightRange.$1);
      for (var step = 2; step <= 32; step *= 2) {
        for (var j = 0; j <= 32; j++) {
          final gap = (line(step, j) - data.height(32, j)).abs();
          expect(gap, lessThanOrEqualTo(depth + 1e-9));
        }
      }
      expect(skirt, greaterThan(0));
    });
  });

  group('drawn', () {
    late Engine engine;
    late Graphics3D service;

    setUp(() async {
      service = Graphics3D(device: NullGpuDevice(shaders: rendererNullShaders));
      engine = Engine(
        config: EngineConfig(
          extensions: [WorldBuilderKit.extension],
          services: [service],
        ),
      );
      await engine.initialize();
    });
    tearDown(() => engine.dispose());

    FrameView viewFrom(Vector3 eye, Vector3 target) {
      final camera = Render3DView()..lookAt(eye, target);
      final view = FrameView()
        ..viewportSize = const Size(640, 360)
        ..isPlanar = false;
      view.view.setFrom(camera.view);
      view.projection.setPerspectiveYDown(math.pi / 3, 16 / 9, 0.1, 3000);
      view.viewProjection.setProduct(view.projection, view.view);
      view.cameraPosition.setFrom(eye);
      return view;
    }

    // One frame drawn and done (the next is skipped while the GPU is busy).
    Future<void> draw(FrameView view) async {
      final recorder = ui.PictureRecorder();
      service.sceneRenderer.render(ui.Canvas(recorder), view);
      recorder.endRecording();
      await service.sceneRenderer.lastFrame;
    }

    test('a far chunk coarse, a near one fine; 0 draws every chunk whole', () async {
      final data = _hills(257);
      TerrainFiles.of(engine.world.context).put('assets/terrain/h.jterrain', data);
      final entity = engine.world.createEntityWithComponents([
        TransformComponent(),
        Terrain3DComponent(data: 'assets/terrain/h.jterrain', size: 512),
      ]);
      // low over one corner, looking across the whole terrain
      final view = viewFrom(Vector3(-240, -20, -240), Vector3(256, 0, 256));
      final renderer = service.sceneRenderer;
      await draw(view);
      await draw(view);
      final chunks = renderer.scene.instances.where((i) => i.lod != null).toList();
      expect(chunks, hasLength(64));
      final levels = [for (final c in chunks) c.lod!.level];
      expect(levels.reduce(math.min), 0, reason: 'the chunk under the camera');
      expect(levels.reduce(math.max), greaterThanOrEqualTo(3), reason: 'the far corner');
      for (final c in chunks) {
        expect(c.lod!.culled, isFalse, reason: 'ground is never culled');
        expect(c.lod!.shadowLevelOffset, 0);
      }
      final withLevels = renderer.renderer.stats.triangles;

      entity.getComponent<Terrain3DComponent>()!.lodError = 0;
      await draw(view);
      await draw(view);
      expect(renderer.scene.instances.where((i) => i.lod != null), isEmpty);
      final whole = renderer.renderer.stats.triangles;
      expect(withLevels, lessThan(whole / 3), reason: 'far fewer triangles');
    });
  });
}
