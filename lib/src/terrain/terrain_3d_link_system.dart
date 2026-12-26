import 'package:just_game_engine/just_game_engine.dart';
import 'package:just_game_engine/just_game_engine_3d.dart';

import 'terrain_3d_component.dart';
import 'terrain_data.dart';
import 'terrain_files.dart';

/// Ties each [Terrain3DComponent] to its file, before physics, so it is
/// solid even where nothing draws it; and, whenever the files the world's
/// terrains use change (a level unloaded, another loaded), lets go of the
/// ones none uses any more ([TerrainFiles.releaseUnused]). Writes only the
/// terrains' runtime links.
///
/// Grass ([Grass3DComponent]) on a terrain's own entity stands on it, but
/// not in its holes or on its steep sides.
class Terrain3DLinkSystem extends System {
  @override
  int get priority => SystemPriorities.movingPlatform + 1;

  @override
  List<Type> get requiredComponents => const [Terrain3DComponent];

  // What the terrains used last step: their files' hashes folded
  // together, with how many there were.
  int? _used;

  @override
  void update(double deltaTime) {
    final files = TerrainFiles.of(world.context);
    var used = 17;
    var count = 0;
    for (final entity in entities) {
      final terrain = entity.getComponent<Terrain3DComponent>()!..link(files);
      final grass = entity.getComponent<Grass3DComponent>();
      if (grass != null) _plant(entity, terrain, grass);
      used = (used * 31 + terrain.data.hashCode) & 0x3FFFFFFF;
      count++;
    }
    used = (used * 31 + count) & 0x3FFFFFFF;
    if (used == _used) return;
    _used = used;
    files.releaseUnused([
      for (final e in entities) e.getComponent<Terrain3DComponent>()!.data,
    ]);
  }

  /// What each terrain's grass was last grown on.
  final Expando<(TerrainData, int, double, double, double, double)> _grown =
      Expando();

  /// The steepest ground grass grows on: a metre up over a metre.
  static const double _steepest = 1;

  /// Has [grass] stand on [terrain], of [entity], again once it changed.
  void _plant(
    Entity entity,
    Terrain3DComponent terrain,
    Grass3DComponent grass,
  ) {
    final data = terrain.loaded;
    final at = entity.getComponent<TransformComponent>()?.position;
    if (data == null || at == null || data.resolution < 2) return;
    // As it is once a change is done, not at each dab of a brush.
    final now = (
      data,
      data.solidRevision,
      terrain.size,
      at.x,
      at.y,
      at.z,
    );
    if (_grown[grass] == now) return;
    _grown[grass] = now;
    final cell = terrain.cellSize, last = data.resolution - 1;
    final x0 = at.x + terrain.origin, z0 = at.z + terrain.origin;
    final y = at.y;
    grass.ground = (x, z) {
      final i = (x - x0) / cell, j = (z - z0) / cell;
      if (i < 0 || j < 0 || i > last || j > last) return null;
      if (data.isHole(i.round(), j.round())) return null;
      final up = data.heightAt(i, j);
      final dx = (data.heightAt(i + 0.5, j) - up) * 2 / cell;
      final dz = (data.heightAt(i, j + 0.5) - up) * 2 / cell;
      if (dx * dx + dz * dz > _steepest * _steepest) return null;
      return y - up;
    };
  }
}
