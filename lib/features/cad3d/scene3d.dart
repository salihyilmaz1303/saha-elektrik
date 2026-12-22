/// 3B sahne: katmanlara ayrılmış üçgenler, çizgiler ve yazılar.
library;

import 'dart:math' as math;
import 'dart:typed_data';

import 'vec.dart';

class SceneLayer {
  SceneLayer(this.name, this.color, {this.off = false});
  final String name;
  final int color;

  /// CAD'de kapalı katman: gizli başlar.
  final bool off;

  /// Köşeler: x, y, z (sahne merkezine göre) ve ABGR renk; üçgenlerde üçer,
  /// çizgilerde ikişer. Çizgi renginde alfa 0 ise yüzey kenarıdır (yüzeyler
  /// açıkken koyu çizilir).
  final tris = _VertexBuf();
  final lines = _VertexBuf();
  final texts = <SceneText>[];

  bool get isEmpty => tris.count == 0 && lines.count == 0 && texts.isEmpty;
}

class SceneText {
  SceneText(this.text, this.color, this.pos, this.right, this.up, this.align);
  final String text;
  final int color;

  /// Yazı noktası; [right] ve [up] uzunluğu yazı yüksekliği kadardır.
  final V3 pos, right, up;

  /// MTEXT ekleme noktası (1 sol üst … 9 sağ alt).
  final int align;
}

class _VertexBuf {
  Float32List _p = Float32List(3 * 256);
  Uint32List _c = Uint32List(256);
  int count = 0;

  void add(double x, double y, double z, int abgr) {
    if (count == _c.length) {
      _p = Float32List(_p.length * 2)..setAll(0, _p);
      _c = Uint32List(_c.length * 2)..setAll(0, _c);
    }
    _p[3 * count] = x;
    _p[3 * count + 1] = y;
    _p[3 * count + 2] = z;
    _c[count++] = abgr;
  }

  Float32List get positions => Float32List.sublistView(_p, 0, 3 * count);
  Uint32List get colors => Uint32List.sublistView(_c, 0, count);
}

/// ARGB → bellekte R, G, B, A sırası (küçük uçlu).
int _abgr(int argb, int alpha) => (alpha << 24) | ((argb & 0xFF) << 16) | (argb & 0xFF00) | ((argb >> 16) & 0xFF);

/// Telefonda bellek taşmasın diye köşe sınırı.
const maxSceneVertices = 9000000;

class Scene3D {
  final Map<String, SceneLayer> layers = {};

  /// Sahne köşeleri bu noktaya göredir (büyük koordinatlarda duyarlılık için).
  V3? origin;

  /// Okunamayan öğeler: tür → sayı.
  final Map<String, int> skipped = {};

  /// Yüzeyi yaklaşık doldurulamayan ACIS yüzleri.
  int openFaces = 0;
  int vertices = 0;
  bool truncated = false;

  double minZ = double.infinity, maxZ = double.negativeInfinity;

  bool get isEmpty => layers.values.every((l) => l.isEmpty);
  int get triangleCount => layers.values.fold(0, (s, l) => s + l.tris.count ~/ 3);
  int get lineCount => layers.values.fold(0, (s, l) => s + l.lines.count ~/ 2);

  /// Yükseklik ya da yüzey içeriyor mu (yoksa düz plan).
  bool get is3d => triangleCount > 0 && maxZ - minZ > 1e-6 || maxZ - minZ > 1e-6;

  SceneLayer layer(String name) => layers.putIfAbsent(name, () => SceneLayer(name, 0xFFFFFFFF));

  bool _room(int n) {
    if (vertices + n > maxSceneVertices) {
      truncated = true;
      return false;
    }
    vertices += n;
    return true;
  }

  void _put(_VertexBuf b, V3 p, int c) {
    final o = origin!;
    if (p.z < minZ) minZ = p.z;
    if (p.z > maxZ) maxZ = p.z;
    b.add(p.x - o.x, p.y - o.y, p.z - o.z, c);
  }

  void triangle(SceneLayer l, int color, V3 a, V3 b, V3 c) {
    if (!a.isFinite || !b.isFinite || !c.isFinite || !_room(3)) return;
    origin ??= a;
    final k = _abgr(color, 255);
    _put(l.tris, a, k);
    _put(l.tris, b, k);
    _put(l.tris, c, k);
  }

  /// [edge]: yüzey kenarı.
  void line(SceneLayer l, int color, V3 a, V3 b, {bool edge = false}) {
    if (!a.isFinite || !b.isFinite || !_room(2)) return;
    origin ??= a;
    final k = _abgr(color, edge ? 0 : 255);
    _put(l.lines, a, k);
    _put(l.lines, b, k);
  }

  void polyline(SceneLayer l, int color, List<V3> p, {bool closed = false, bool edge = false}) {
    for (var i = 1; i < p.length; i++) {
      line(l, color, p[i - 1], p[i], edge: edge);
    }
    if (closed && p.length > 2) line(l, color, p.last, p.first, edge: edge);
  }

  void text(SceneLayer l, SceneText t) {
    if (!t.pos.isFinite || !t.right.isFinite || !t.up.isFinite) return;
    origin ??= t.pos;
    l.texts.add(t);
  }

  void skip(String type) => skipped[type] = (skipped[type] ?? 0) + 1;

  double get height => math.max(0, maxZ - minZ);
}
