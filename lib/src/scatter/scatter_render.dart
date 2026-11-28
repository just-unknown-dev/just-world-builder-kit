import 'dart:math' as math;

import 'package:just_game_engine/just_game_engine_3d.dart';
import 'package:just_game_engine/just_game_engine.dart';

import 'scatter_components.dart';

/// Draws a [Scatter3DComponent]: each layer's pieces in batches, one for each
/// square of its cells, fading out before the layer's reach. A layer with
/// no model shows its shape, in its colour.
///
/// Each piece is drawn at its own level of detail: its model's levels (a
/// model cooked with them, [ScatterLayer.lod]) picked by the piece's size
/// on screen, every part of it together, cross-fading as it changes; far
/// enough, its model's impostor ([ScatterLayer.impostorDistance]), a card
/// of pictures of it taken on the GPU the first time it is asked for.
final class ScatterRenderProvider extends RenderProvider<Scatter3DComponent> {
  ScatterRenderProvider();

  Graphics3DModels? _models;

  @override
  Object? revisionOf(Scatter3DComponent c) =>
      (c.revision, c.castShadows, c.cellSize, _modelsReady(c));

  /// How many of [c]'s layers' models are loaded: a count that changes as
  /// they arrive.
  int _modelsReady(Scatter3DComponent c) {
    final models = _models;
    if (models == null) return 0;
    var ready = 0;
    for (final l in c.layers) {
      if (l.model.isNotEmpty && models.get(l.model) != null) ready++;
    }
    return ready;
  }

  @override
  void build(
    RenderProviderContext ctx,
    Entity entity,
    Scatter3DComponent c,
    RenderProviderOutput out,
  ) {
    _models = ctx.models;
    if (c.instances.isEmpty) return;
    for (final MapEntry(key: layer, value: cells) in placements(c).entries) {
      final l = c.layers[layer];
      final parts = _partsOf(ctx, l);
      if (parts.isEmpty) continue;
      final reach = l.maxDistance <= 0 ? double.infinity : l.maxDistance;
      // The sphere a piece's parts share, in the piece's space: one level
      // for all of them.
      final box = Aabb3(), one = Aabb3();
      for (final (primitive, _, local) in parts) {
        primitive.bounds.transformInto(local ?? Matrix4.identity(), one);
        box.addBox(one);
      }
      final centre = Vector3.zero();
      box.centerInto(centre);
      final radius = math.max(0.5 * (box.max - box.min).length, 1e-3);
      final model = l.model.isEmpty ? null : ctx.models.get(l.model);
      final info = l.lod ? model?.data.lods : null;
      final impostorOf = ctx.impostorOf;
      ImpostorSlot? impostor;
      var impostorSize = 0.0;
      if (model != null && l.impostorDistance > 0 && impostorOf != null) {
        impostor = impostorOf(model, [
          for (final (primitive, material, local) in parts)
            (primitive, material, local ?? Matrix4.identity()),
        ]);
        // its size on screen that far off, through a 60° lens
        impostorSize = radius * 1.7320508 / l.impostorDistance;
      }
      BatchLod levels(Matrix4? local, {bool cards = false}) {
        // the sphere in a copy's space: the part's, for a part's batch
        var at = centre, r = radius;
        if (local != null && !cards) {
          final m = (Matrix4.copy(local)..invert()).storage;
          at = Vector3(
            m[0] * centre.x + m[4] * centre.y + m[8] * centre.z + m[12],
            m[1] * centre.x + m[5] * centre.y + m[9] * centre.z + m[13],
            m[2] * centre.x + m[6] * centre.y + m[10] * centre.z + m[14],
          );
          r = radius / math.max(local.getMaxScaleOnAxis(), 1e-6);
        }
        return BatchLod(
          centre: at,
          radius: r,
          screenSizes: info?.screenSizes ?? const [],
          cullScreenSize: info?.cullScreenSize ?? 0,
          impostor: impostor,
          impostorScreenSize: impostorSize,
          impostorBatch: cards,
        );
      }

      final lods = [for (final (_, _, local) in parts) levels(local)];
      final cards = impostor == null ? null : levels(null, cards: true);
      for (final matrices in cells.values) {
        for (var k = 0; k < parts.length; k++) {
          final (primitive, material, local) = parts[k];
          out.addBatch(
            primitive,
            material,
            [for (final m in matrices) local == null ? m : m.multiplied(local)],
            maxDistance: reach,
            castShadows: c.castShadows,
            lod: lods[k],
          );
        }
        if (cards != null) {
          out.addBatch(
            parts.first.$1,
            parts.first.$2,
            matrices,
            maxDistance: reach,
            castShadows: false,
            lod: cards,
            bounds: box,
          );
        }
      }
    }
  }

  List<(GpuPrimitive, GpuMaterial, Matrix4?)> _partsOf(
    RenderProviderContext ctx,
    ScatterLayer l,
  ) {
    if (l.model.isNotEmpty) {
      final model = ctx.models.get(l.model);
      if (model == null) return const [];
      return [
        for (final part in Render3DScene().addModel(model, Matrix4.identity()))
          (part.primitive, part.material, part.world),
      ];
    }
    final (shape, height) = shapeOf(l);
    final mesh = ctx.shapes.meshFor(shape, Vector3(1, 1, 1));
    if (mesh == null) return const [];
    // Standing on its spot: its middle half its height up (+Y is down).
    return [
      (
        mesh,
        ctx.shapes.materialFor(shape),
        Matrix4.identity()..setFromTrs(
          Vector3(0, -height / 2, 0),
          Quaternion.identity(),
          Vector3(1, 1, 1),
        ),
      ),
    ];
  }

  /// The shape [layer]'s pieces are without a model, and how tall it is.
  static (Primitive3DComponent, double) shapeOf(ScatterLayer layer) =>
      switch (layer.shape) {
        ScatterShape.cone => (
          Cone3DComponent(radius: 0.4, height: 1.2, color: layer.color),
          1.2,
        ),
        ScatterShape.cube => (
          Cube3DComponent(
            width: 0.8,
            height: 0.8,
            depth: 0.8,
            color: layer.color,
          ),
          0.8,
        ),
        ScatterShape.sphere => (
          Sphere3DComponent(radius: 0.45, color: layer.color),
          0.9,
        ),
        ScatterShape.cylinder => (
          Cylinder3DComponent(radius: 0.3, height: 1.2, color: layer.color),
          1.2,
        ),
        ScatterShape.capsule => (
          Capsule3DComponent(radius: 0.3, height: 1.2, color: layer.color),
          1.2,
        ),
      };

  /// Where [c]'s pieces are drawn, in its entity's space: by layer, then
  /// by square.
  static Map<int, Map<(int, int), List<Matrix4>>> placements(
    Scatter3DComponent c,
  ) {
    final size = c.cellSize <= 0 ? 32.0 : c.cellSize;
    final out = <int, Map<(int, int), List<Matrix4>>>{};
    for (final i in c.instances) {
      if (i.layer < 0 || i.layer >= c.layers.length) continue;
      final square = (
        (i.position.x / size).floor(),
        (i.position.z / size).floor(),
      );
      ((out[i.layer] ??= {})[square] ??= []).add(
        i.matrix(lean: c.layers[i.layer].alignToNormal),
      );
    }
    return out;
  }
}
