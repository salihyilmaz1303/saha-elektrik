/// STL ve OBJ 3B model dosyaları.
library;

import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import '../cad/dxf_parser.dart' show DxfException;
import 'scene3d.dart';
import 'triangulate.dart';
import 'vec.dart';

/// Haritaya oturmayan, yalnız 3B ekranda açılan dosyalar.
const mesh3dExtensions = {'.stl', '.obj'};

const _color = 0xFFB9C4D6;

Scene3D readStl(Uint8List b) {
  final s = Scene3D();
  final l = s.layers['STL'] = SceneLayer('STL', _color);
  final bd = ByteData.sublistView(b);
  final n = b.length >= 84 ? bd.getUint32(80, Endian.little) : -1;
  final edges = _Edges();
  if (n > 0 && b.length >= 84 + 50 * n) {
    V3 at(int p) =>
        V3(bd.getFloat32(p, Endian.little), bd.getFloat32(p + 4, Endian.little), bd.getFloat32(p + 8, Endian.little));
    for (var i = 0; i < n; i++) {
      final p = 84 + 50 * i + 12;
      edges.face(s, l, [at(p), at(p + 12), at(p + 24)]);
    }
  } else {
    final p = <V3>[];
    for (final m in RegExp(r'vertex\s+(\S+)\s+(\S+)\s+(\S+)').allMatches(latin1.decode(b))) {
      p.add(V3(double.tryParse(m[1]!) ?? 0, double.tryParse(m[2]!) ?? 0, double.tryParse(m[3]!) ?? 0));
      if (p.length == 3) {
        edges.face(s, l, [...p]);
        p.clear();
      }
    }
  }
  edges.finish(s, l);
  if (s.isEmpty) throw DxfException('STL dosyasında yüzey bulunamadı.');
  return s;
}

Scene3D readObj(Uint8List b) {
  final s = Scene3D();
  final v = <V3>[];
  final edges = <String, _Edges>{};
  var name = 'Model';
  for (final line in const LineSplitter().convert(utf8.decode(b, allowMalformed: true))) {
    final t = line.trim().split(RegExp(r'\s+'));
    switch (t.first) {
      case 'v' when t.length >= 4:
        v.add(V3(double.tryParse(t[1]) ?? 0, double.tryParse(t[2]) ?? 0, double.tryParse(t[3]) ?? 0));
      case 'o' || 'g' when t.length > 1:
        name = t.skip(1).join(' ');
      case 'f' || 'l' when t.length >= 3:
        final p = <V3>[];
        for (final x in t.skip(1)) {
          final i = int.tryParse(x.split('/').first) ?? 0;
          final k = i > 0 ? i - 1 : v.length + i;
          if (i != 0 && k >= 0 && k < v.length) p.add(v[k]);
        }
        final l = s.layers.putIfAbsent(name, () => SceneLayer(name, _color));
        if (t.first == 'l') {
          s.polyline(l, _color, p);
        } else if (p.length >= 3) {
          (edges[name] ??= _Edges()).face(s, l, p);
        }
    }
  }
  edges.forEach((k, e) => e.finish(s, s.layers[k]!));
  s.layers.removeWhere((_, l) => l.isEmpty);
  if (s.isEmpty) throw DxfException('OBJ dosyasında yüzey bulunamadı.');
  return s;
}

/// Yüzeyleri ekler ve yalnız belirgin kenarları (kırık açı ya da açık sınır)
/// çizgi yapar; düz yüzeyin iç üçgen çizgileri görünmez.
class _Edges {
  final _m = <(V3K, V3K), (V3, V3, V3, bool)>{};

  void face(Scene3D s, SceneLayer l, List<V3> p) {
    var n = V3.zero;
    for (var i = 1; i + 1 < p.length; i++) {
      n = n + (p[i] - p[0]).cross(p[i + 1] - p[0]);
    }
    if (n.length2 == 0) return;
    n = n.unit();
    if (p.length == 3) {
      s.triangle(l, _color, p[0], p[1], p[2]);
    } else {
      final u = n.perpendicular, w = n.cross(u);
      final t = triangulate([
        [
          for (final q in p) ...[(q - p[0]).dot(u), (q - p[0]).dot(w)],
        ],
      ]);
      for (var i = 0; i + 2 < t.length; i += 3) {
        s.triangle(l, _color, p[t[i]], p[t[i + 1]], p[t[i + 2]]);
      }
    }
    if (_m.length > 1500000) return; // çok büyük ağ: kenarsız
    for (var i = 0; i < p.length; i++) {
      final a = p[i], b = p[(i + 1) % p.length];
      final ka = _k(a), kb = _k(b);
      final key = _less(ka, kb) ? (ka, kb) : (kb, ka);
      final old = _m[key];
      // Komşu yüzle açı 25°'den azsa kenar gizlenir.
      _m[key] = (a, b, n, old == null || old.$4 && old.$3.dot(n).abs() < math.cos(25 * math.pi / 180));
    }
  }

  void finish(Scene3D s, SceneLayer l) {
    for (final (a, b, _, show) in _m.values) {
      if (show) s.line(l, _color, a, b, edge: true);
    }
    _m.clear();
  }

  static V3K _k(V3 p) => (p.x, p.y, p.z);
  static bool _less(V3K a, V3K b) => a.$1 != b.$1 ? a.$1 < b.$1 : (a.$2 != b.$2 ? a.$2 < b.$2 : a.$3 < b.$3);
}

typedef V3K = (double, double, double);
