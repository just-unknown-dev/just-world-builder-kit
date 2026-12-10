// Scattered pieces' levels of detail: a model layer's batches each piece
// at its model's level (every part sharing the model's sphere), with an
// impostor batch when the layer asks for one — its pictures taken at the
// start of the next frame — and far pieces drawn as impostors after.
@Tags(['graphics3d'])
library;

import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_game_engine/just_game_engine.dart';
import 'package:just_game_engine/just_game_engine_3d.dart';
import 'package:just_graphics_engine/just_graphics_engine.dart'
    show NullGpuDevice, rendererNullShaders;
import 'package:just_world_builder_kit/just_world_builder_kit.dart';

const _rifle = 'assets/models/rifle.glb';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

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
    // The workspace's rifle, cooked with two levels.
    service.sceneRenderer.models.readOverride = (path) async {
      final file = File('../../$path');
      return file.existsSync() ? file.readAsBytesSync() : null;
    };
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

  Future<void> draw(FrameView view) async {
    final recorder = ui.PictureRecorder();
    service.sceneRenderer.render(ui.Canvas(recorder), view);
    recorder.endRecording();
    await service.sceneRenderer.lastFrame;
  }

  test('a model layer: each piece at its own level, far ones as impostors', () async {
    final model = await service.sceneRenderer.models.load(_rifle);
    expect(model.data.lods?.levelCount, 3, reason: 'cooked with two levels');
    engine.world.createEntityWithComponents([
      TransformComponent(),
      Scatter3DComponent(
        cellSize: 1000,
        layers: [ScatterLayer(name: 'Rifles', model: _rifle, maxDistance: 0, impostorDistance: 15)],
        instances: [
          // 2, 8, 30 and 60 m from the camera (beyond about 90 m its cull
          // size takes it)
          for (final z in <double>[2, 8, 30, 60])
            ScatterInstance(layer: 0, position: Vector3(0, 0, z)),
        ],
      ),
    ]);
    final view = viewFrom(Vector3(0, -0.5, 0), Vector3(0, -0.5, 100));
    final renderer = service.sceneRenderer;
    renderer.update(view);
    final batches = renderer.scene.batches;
    final parts = model.data.meshes.fold<int>(0, (n, m) => n + m.primitives.length);
    expect(batches, hasLength(parts + 1), reason: 'a batch a part, and the impostor\'s');
    final cards = batches.where((b) => b.lod!.impostorBatch).single;
    final slot = cards.lod!.impostor!;
    // every part's sphere is the model's: the same in the world
    // ignore: invalid_use_of_internal_member
    final first = batches.first.spheres, last = batches[parts - 1].spheres;
    for (var k = 0; k < 4; k++) {
      expect(first[k], closeTo(last[k], 1e-4));
    }
    expect(slot.impostor, isNull, reason: 'its pictures are taken at the start of a frame');

    await draw(view);
    expect(slot.impostor, isNotNull);
    expect(slot.impostor!.frames, ImpostorSettings.desktop.frames);
    await draw(view);
    final stats = renderer.renderer.stats;
    expect(stats.impostors, 2, reason: 'the pieces 30 and 60 m off');
    expect(stats.lodBatchesSplit, greaterThan(0));
  });

  test('a model layer drawn with material files, its entity\'s overrides on top', () async {
    final model = await service.sceneRenderer.models.load(_rifle);
    final renderer = service.sceneRenderer;
    const red = 'test/red.material.json', blue = 'test/blue.material.json';
    renderer.materials
      ..preview(red, const Material3DFile(color: 0xFFFF0000, emission: 0xFFFFFFFF, emissionStrength: 0))
      ..preview(blue, const Material3DFile(color: 0xFF0000FF));
    final first = model.data.materials.first.name!;
    final overrides = MaterialOverrides3DComponent();
    final scatter = Scatter3DComponent(
      cellSize: 1000,
      layers: [
        ScatterLayer(name: 'Own', model: _rifle, maxDistance: 0, lod: false),
        ScatterLayer(name: 'Red', model: _rifle, maxDistance: 0, lod: false, materials: {'*': red}),
        // by name before the rest
        ScatterLayer(name: 'Blue', model: _rifle, maxDistance: 0, lod: false, materials: {first: blue, '*': red}),
      ],
      instances: [
        for (var layer = 0; layer < 3; layer++) ScatterInstance(layer: layer, position: Vector3(layer * 5.0, 0, 4)),
      ],
    );
    engine.world.createEntityWithComponents([TransformComponent(), overrides, scatter]);
    final view = viewFrom(Vector3(0, -0.5, 0), Vector3(0, -0.5, 100));
    renderer.update(view);
    final parts = Render3DScene().addModel(model, Matrix4.identity()).toList();
    List<GpuMaterial> drawn(int layer) => [
      for (final b in renderer.scene.batches)
        if (b.count == 1 && ((b.bounds.min.x + b.bounds.max.x) / 2 - layer * 5).abs() < 2) b.material,
    ];
    expect(drawn(0), [for (final p in parts) p.material], reason: 'the model\'s own');
    final redGpu = renderer.materials.gpuOf(red)!, blueGpu = renderer.materials.gpuOf(blue)!;
    expect(drawn(1), everyElement(same(redGpu)));
    expect(drawn(2), [
      for (final p in parts) model.data.materials[p.primitive.material!].name == first ? blueGpu : redGpu,
    ]);

    // Night: the entity's own values on top, built again.
    overrides.set('emissionStrength', 2.0);
    renderer.update(view);
    final lit = drawn(1).first;
    expect(lit, isNot(same(redGpu)));
    expect(lit.data.emissiveStrength, 2.0);
    expect(drawn(1), everyElement(same(lit)));
    expect(drawn(0), [for (final p in parts) p.material], reason: 'no file: no overrides');

    // Saved and read back.
    final back = ScatterLayer.fromJson(scatter.layers[2].toJson());
    expect(back.materials, {first: blue, '*': red});
    expect(ScatterLayer(name: 'Plain').toJson().containsKey('materials'), isFalse);
  });

  test('a shape layer fades out before its reach', () async {
    engine.world.createEntityWithComponents([
      TransformComponent(),
      Scatter3DComponent(
        layers: [ScatterLayer(name: 'Grass', maxDistance: 50)],
        instances: [
          for (final z in <double>[5, 47, 60]) ScatterInstance(layer: 0, position: Vector3(0, 0, z)),
        ],
      ),
    ]);
    final view = viewFrom(Vector3(0, -1, 0), Vector3(0, -1, 100));
    await draw(view);
    await draw(view);
    final stats = service.sceneRenderer.renderer.stats;
    expect(stats.instances, 2, reason: 'the one beyond 50 m gone');
    expect(stats.lodFading, 1, reason: 'the one at 47 of 50 m fading');
  });
}
