import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Color;

import 'package:just_game_engine/just_game_engine_3d.dart';

import 'terrain_data.dart';

/// One piece of a terrain's surface, ready for the renderer: interleaved
/// vertices ([kVertexFloats] each) and triangles, and its box; with levels
/// of detail, each coarser level's triangles over the same vertices
/// ([lods]) and how far each is off the ground ([errors], metres).
final class TerrainChunkMesh {
  TerrainChunkMesh(
    this.vertices,
    this.indices,
    this.bounds, {
    this.lods = const [],
    this.errors = const [],
  });

  final Float32List vertices;
  final Uint32List indices;
  final Aabb3 bounds;

  /// Level 1, 2, ...: every 2nd, 4th, ... sample's triangles (and skirts).
  final List<Uint32List> lods;

  /// The most each level in [lods] is off the ground, in metres.
  final List<double> errors;

  int get triangleCount => indices.length ~/ 3;
}

/// Builds a terrain's surface a chunk at a time: a vertex per sample at
/// its height (+Y is down), its normal from its neighbours, texture
/// coordinates in metres, and in its colour either the four layers'
/// weights (for a layered material) or the layers' colours mixed. A
/// triangle with a hole at any of its corners is left out, as the height
/// field it is solid as leaves it out.
///
/// With levels of detail, level k keeps every 2^k-th sample (and a chunk's
/// last) as triangles over the same vertices: a far chunk draws a few
/// hundred triangles, lit by the fine normals still. Where two chunks at
/// different levels meet, their edges differ by at most the coarser one's
/// error: skirts — walls hung under each edge shared with another chunk —
/// fill that gap, seen from either side. A chunk with a hole keeps only its
/// own level (a coarse one would close or widen it).
abstract final class TerrainMesher {
  /// Chunk ([cx], [cz]) — [chunkCells] cells a side — of [data], for a
  /// terrain [size] metres a side about its middle. [colors] mixes the
  /// layers' colours in; null puts the weights in instead.
  ///
  /// [levels]: its levels of detail too, with skirts under its edges shared
  /// with other chunks, as deep as the most any level of those edges is off
  /// them ([edgeError]) — the most two neighbours' edges can part, whatever
  /// levels each is at (an edge is the same samples on both sides, each
  /// level a coarser line through some of them). They depend on its own
  /// samples only: an edit rebuilds the chunks it touches, no others.
  static TerrainChunkMesh chunk(
    TerrainData data, {
    required int cx,
    required int cz,
    required int chunkCells,
    required double size,
    List<Color>? colors,
    bool levels = false,
  }) {
    final n = data.resolution;
    final cell = size / (n - 1);
    final origin = -size / 2;
    final i0 = cx * chunkCells, j0 = cz * chunkCells;
    final i1 = math.min(i0 + chunkCells, n - 1),
        j1 = math.min(j0 + chunkCells, n - 1);
    final w = i1 - i0 + 1, d = j1 - j0 + 1;
    final skirt = levels
        ? edgeError(data, cx: cx, cz: cz, chunkCells: chunkCells) * 1.25 +
              cell * 0.05
        : 0.0;
    // Its edges shared with another chunk: the terrain's own border has
    // nothing beside it to part from.
    final edges = skirt <= 0
        ? const <_Edge>[]
        : [
            if (j0 > 0) _Edge.minZ,
            if (j1 < n - 1) _Edge.maxZ,
            if (i0 > 0) _Edge.minX,
            if (i1 < n - 1) _Edge.maxX,
          ];
    var skirtVertices = 0;
    final skirtBase = <_Edge, int>{};
    for (final e in edges) {
      skirtBase[e] = w * d + skirtVertices;
      skirtVertices += e.alongX ? w : d;
    }
    final vertices = Float32List((w * d + skirtVertices) * kVertexFloats);
    final bounds = Aabb3();
    final mixed = colors == null
        ? null
        : [for (final c in colors) LinearColor.of(c)];
    for (var j = j0; j <= j1; j++) {
      for (var i = i0; i <= i1; i++) {
        final o = ((j - j0) * w + (i - i0)) * kVertexFloats;
        final x = origin + i * cell,
            z = origin + j * cell,
            h = data.height(i, j);
        // Its slope from its neighbours: up is -Y.
        final dx = (data.height(i + 1, j) - data.height(i - 1, j)) / (2 * cell);
        final dz = (data.height(i, j + 1) - data.height(i, j - 1)) / (2 * cell);
        final len = math.sqrt(dx * dx + 1 + dz * dz);
        vertices
          ..[o] = x
          ..[o + 1] = -h
          ..[o + 2] = z
          ..[o + 3] = -dx / len
          ..[o + 4] = -1 / len
          ..[o + 5] = -dz / len
          ..[o + 10] = x
          ..[o + 11] = z;
        bounds.addXYZ(x, -h, z);
        final k = data.index(i, j) * 4;
        if (mixed == null) {
          for (var l = 0; l < 4; l++) {
            vertices[o + 12 + l] = data.weights[k + l] / 255;
          }
        } else {
          var r = 0.0, g = 0.0, b = 0.0;
          for (var l = 0; l < 4; l++) {
            final f = data.weights[k + l] / 255;
            r += mixed[l].$1 * f;
            g += mixed[l].$2 * f;
            b += mixed[l].$3 * f;
          }
          vertices
            ..[o + 12] = r
            ..[o + 13] = g
            ..[o + 14] = b
            ..[o + 15] = 1;
        }
      }
    }
    // Each skirt's bottom: its edge's vertices, [skirt] lower (+Y down).
    int top(int i, int j) => (j - j0) * w + (i - i0);
    for (final e in edges) {
      final base = skirtBase[e]!;
      final count = e.alongX ? w : d;
      for (var k = 0; k < count; k++) {
        final (i, j) = e.sample(k, i0, j0, i1, j1);
        final from = top(i, j) * kVertexFloats, to = (base + k) * kVertexFloats;
        vertices.setRange(to, to + kVertexFloats, vertices, from);
        vertices[to + 1] += skirt;
        bounds.addXYZ(vertices[to], vertices[to + 1], vertices[to + 2]);
      }
    }
    final holes = data.hasHoles && _holeIn(data, i0, j0, i1, j1);

    // A level's triangles: the grid every [step] samples, then its skirts.
    Uint32List level(int step) {
      final xs = _stops(i0, i1, step), zs = _stops(j0, j1, step);
      final indices = <int>[];
      for (var b = 0; b + 1 < zs.length; b++) {
        for (var a = 0; a + 1 < xs.length; a++) {
          final ia = xs[a], ib = xs[a + 1], ja = zs[b], jb = zs[b + 1];
          final p = top(ia, ja), q = top(ib, ja), r = top(ia, jb), t = top(ib, jb);
          // Facing up, wound anticlockwise seen from above; split corner q
          // to corner r, as the height field the terrain is solid as is.
          // A hole at any corner of a triangle leaves that triangle out —
          // the height field's rule — so the ground drawn is the ground
          // stood on.
          if (!holes) {
            indices.addAll([p, q, r, q, t, r]);
            continue;
          }
          final hq = data.isHole(ib, ja), hr = data.isHole(ia, jb);
          if (!hq && !hr && !data.isHole(ia, ja)) indices.addAll([p, q, r]);
          if (!hq && !hr && !data.isHole(ib, jb)) indices.addAll([q, t, r]);
        }
      }
      for (final e in edges) {
        final base = skirtBase[e]!;
        final stops = e.alongX ? xs : zs;
        final first = e.alongX ? i0 : j0;
        for (var k = 0; k + 1 < stops.length; k++) {
          final ka = stops[k] - first, kb = stops[k + 1] - first;
          final (ia, ja) = e.sample(ka, i0, j0, i1, j1);
          final (ib, jb) = e.sample(kb, i0, j0, i1, j1);
          if (holes && (data.isHole(ia, ja) || data.isHole(ib, jb))) continue;
          // Facing out of the chunk: walked one way or the other along it.
          final forward = e == _Edge.minZ || e == _Edge.maxX;
          final t0 = forward ? top(ia, ja) : top(ib, jb);
          final t1 = forward ? top(ib, jb) : top(ia, ja);
          final b0 = base + (forward ? ka : kb), b1 = base + (forward ? kb : ka);
          indices.addAll([t0, b0, t1, t1, b0, b1]);
        }
      }
      return Uint32List.fromList(indices);
    }

    final indices = level(1);
    final lods = <Uint32List>[];
    final errors = <double>[];
    if (levels && !holes) {
      final found = levelErrors(data, cx: cx, cz: cz, chunkCells: chunkCells);
      for (var k = 0; k < found.length; k++) {
        lods.add(level(2 << k));
        errors.add(found[k]);
      }
    }
    return TerrainChunkMesh(
      vertices,
      indices,
      bounds,
      lods: lods,
      errors: errors,
    );
  }

  /// How far each coarser level of chunk ([cx], [cz]) is off the ground at
  /// worst, in metres (level 1 first): the height at each sample left out
  /// against the coarse triangle over it, never less than the level before.
  /// None for a chunk with a hole (it keeps its own level only).
  static List<double> levelErrors(
    TerrainData data, {
    required int cx,
    required int cz,
    required int chunkCells,
  }) {
    final n = data.resolution;
    final i0 = cx * chunkCells, j0 = cz * chunkCells;
    final i1 = math.min(i0 + chunkCells, n - 1),
        j1 = math.min(j0 + chunkCells, n - 1);
    if (data.hasHoles && _holeIn(data, i0, j0, i1, j1)) return const [];
    final errors = <double>[];
    var worst = 0.0;
    for (var step = 2; ; step *= 2) {
      final xs = _stops(i0, i1, step), zs = _stops(j0, j1, step);
      for (var b = 0; b + 1 < zs.length; b++) {
        for (var a = 0; a + 1 < xs.length; a++) {
          final ia = xs[a], ib = xs[a + 1], ja = zs[b], jb = zs[b + 1];
          final hp = data.height(ia, ja), hq = data.height(ib, ja);
          final hr = data.height(ia, jb), ht = data.height(ib, jb);
          for (var j = ja; j <= jb; j++) {
            final v = (j - ja) / (jb - ja);
            for (var i = ia; i <= ib; i++) {
              final u = (i - ia) / (ib - ia);
              // the coarse quad's triangles, split q to r as the fine ones
              final h = u + v <= 1
                  ? hp + u * (hq - hp) + v * (hr - hp)
                  : ht + (1 - u) * (hr - ht) + (1 - v) * (hq - ht);
              final e = (data.height(i, j) - h).abs();
              if (e > worst) worst = e;
            }
          }
        }
      }
      errors.add(worst);
      // the coarsest: one quad
      if (xs.length <= 2 && zs.length <= 2) break;
    }
    return errors;
  }

  /// The most any coarser level of chunk ([cx], [cz])'s four edges is off
  /// them, in metres: each edge's samples against the line through every
  /// 2nd, 4th, ... of them.
  static double edgeError(
    TerrainData data, {
    required int cx,
    required int cz,
    required int chunkCells,
  }) {
    final n = data.resolution;
    final i0 = cx * chunkCells, j0 = cz * chunkCells;
    final i1 = math.min(i0 + chunkCells, n - 1),
        j1 = math.min(j0 + chunkCells, n - 1);
    var worst = 0.0;
    void along(int from, int to, double Function(int k) h) {
      for (var step = 2; ; step *= 2) {
        final stops = _stops(from, to, step);
        for (var k = 0; k + 1 < stops.length; k++) {
          final a = stops[k], b = stops[k + 1];
          final ha = h(a), hb = h(b);
          for (var m = a + 1; m < b; m++) {
            final e = (h(m) - (ha + (hb - ha) * (m - a) / (b - a))).abs();
            if (e > worst) worst = e;
          }
        }
        if (stops.length <= 2) break;
      }
    }

    along(i0, i1, (i) => data.height(i, j0));
    along(i0, i1, (i) => data.height(i, j1));
    along(j0, j1, (j) => data.height(i0, j));
    along(j0, j1, (j) => data.height(i1, j));
    return worst;
  }

  /// Chunk ([cx], [cz]) as an occluder — what hides what lies behind the
  /// ground from the camera: about [quads] × [quads] quads of it (every
  /// few samples), lowered by how far that is off the ground (and a little
  /// more), so it never stands above the ground drawn. Null for a chunk
  /// with a hole.
  static OccluderMesh? occluder(
    TerrainData data, {
    required int cx,
    required int cz,
    required int chunkCells,
    required double size,
    int quads = 8,
  }) {
    final n = data.resolution;
    final cell = size / (n - 1);
    final origin = -size / 2;
    final i0 = cx * chunkCells, j0 = cz * chunkCells;
    final i1 = math.min(i0 + chunkCells, n - 1),
        j1 = math.min(j0 + chunkCells, n - 1);
    if (data.hasHoles && _holeIn(data, i0, j0, i1, j1)) return null;
    var step = 1;
    while (chunkCells ~/ (step * 2) >= quads) {
      step *= 2;
    }
    // how far that grid is off the ground: the level of every step-th sample
    var lowered = cell * 0.02;
    if (step > 1) {
      final errors = levelErrors(data, cx: cx, cz: cz, chunkCells: chunkCells);
      var k = 0;
      for (var s = 2; s < step; s *= 2) {
        k++;
      }
      if (k < errors.length) lowered += errors[k];
    }
    final xs = _stops(i0, i1, step), zs = _stops(j0, j1, step);
    final positions = Float32List(xs.length * zs.length * 3);
    final bounds = Aabb3();
    var o = 0;
    for (final j in zs) {
      for (final i in xs) {
        final x = origin + i * cell, z = origin + j * cell;
        // +Y is down: lowered is further down
        final y = -data.height(i, j) + lowered;
        positions
          ..[o++] = x
          ..[o++] = y
          ..[o++] = z;
        bounds.addXYZ(x, y, z);
      }
    }
    final w = xs.length;
    final indices = <int>[];
    for (var b = 0; b + 1 < zs.length; b++) {
      for (var a = 0; a + 1 < w; a++) {
        final p = b * w + a, q = p + 1, r = p + w, t = r + 1;
        indices.addAll([p, q, r, q, t, r]);
      }
    }
    return OccluderMesh(positions, Uint32List.fromList(indices), bounds);
  }

  /// Chunks a side, for a terrain of [resolution] samples cut into
  /// [chunkCells]-cell pieces.
  static int chunksPerSide(int resolution, int chunkCells) =>
      ((resolution - 1) + chunkCells - 1) ~/ chunkCells;

  /// [from], every [step] after it, and [to].
  static List<int> _stops(int from, int to, int step) => [
    for (var i = from; i < to; i += step) i,
    to,
  ];

  static bool _holeIn(TerrainData data, int i0, int j0, int i1, int j1) {
    for (var j = j0; j <= j1; j++) {
      for (var i = i0; i <= i1; i++) {
        if (data.isHole(i, j)) return true;
      }
    }
    return false;
  }
}

/// A side of a chunk a skirt hangs from.
enum _Edge {
  minZ(true),
  maxZ(true),
  minX(false),
  maxX(false);

  const _Edge(this.alongX);

  /// Whether it runs along x (its samples are a row).
  final bool alongX;

  /// Its [k]th sample, from the low end, of a chunk from (i0, j0) to (i1, j1).
  (int, int) sample(int k, int i0, int j0, int i1, int j1) => switch (this) {
    minZ => (i0 + k, j0),
    maxZ => (i0 + k, j1),
    minX => (i0, j0 + k),
    maxX => (i1, j0 + k),
  };
}
