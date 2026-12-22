/// DXF ve sahadwg (--3d) çiftlerinden 3B sahne kurar.
///
/// Haritanın 2B okuyucusundan (dxf_parser.dart) ayrıdır: orada her şey düzleme
/// izdüşürülür, burada yükseklik, kalınlık, öğe koordinat sistemi (OCS), çokyüzlü
/// yüzeyler ve ACIS katıları korunur.
library;

import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import '../cad/aci_colors.dart';
import '../cad/dxf_parser.dart' show CadDrawing, DxfException, cadPairs, cleanMText, cleanText;
import 'acis.dart';
import 'scene3d.dart';
import 'triangulate.dart';
import 'vec.dart';

/// DXF ya da sahadwg çıktısından sahne.
Scene3D readScene(Uint8List bytes) {
  final (codes, vals) = cadPairs(bytes);
  return _SceneReader().read(codes, vals);
}

/// Başka okuyuculardan (NCZ, NCN …) gelen 2B çizim: düz plan olarak.
Scene3D sceneFromDrawing(CadDrawing d) {
  final s = Scene3D();
  for (final l in d.layers.values) {
    s.layers[l.name] = SceneLayer(l.name, l.color, off: l.off);
  }
  for (final sh in d.shapes) {
    s.polyline(s.layer(sh.layer), sh.color, [
      for (var i = 0; i + 1 < sh.pts.length; i += 2) V3(sh.pts[i], sh.pts[i + 1], 0),
    ], closed: sh.closed);
  }
  for (final t in d.texts) {
    final a = t.rotation * math.pi / 180;
    final r = V3(math.cos(a), math.sin(a), 0) * t.height;
    s.text(s.layer(t.layer), SceneText(t.text, t.color, V3(t.x, t.y, 0), r, V3(-r.y, r.x, 0), t.align));
  }
  return _finish(s);
}

Scene3D _finish(Scene3D s) {
  s.layers.removeWhere((_, l) => l.isEmpty);
  if (s.isEmpty) throw DxfException('Çizimde gösterilebilir öğe bulunamadı.');
  return s;
}

class _E {
  _E(this.type);
  final String type;
  final codes = <int>[];
  final vals = <Object>[];
  List<_E>? kids;
  AcisMesh? acis;
  bool acisTried = false;

  Object? raw(int c) {
    final i = codes.indexOf(c);
    return i < 0 ? null : vals[i];
  }

  bool has(int c) => codes.contains(c);
  double n(int c, [double def = 0]) => _num(raw(c), def);
  int i(int c, [int def = 0]) => _num(raw(c), def.toDouble()).toInt();
  String s(int c, [String def = '']) => '${raw(c) ?? def}'.trim();

  /// 10/20/30, 11/21/31 … noktası.
  V3 p(int c) => V3(n(c), n(c + 10), n(c + 20));
  V3 get normal => V3(n(210), n(220), n(230, 1));

  /// Yinelenen noktalar (c, c+10, c+20 kodları).
  List<V3> points(int c) {
    final x = <double>[], y = <double>[], z = <double>[];
    for (var k = 0; k < codes.length; k++) {
      if (codes[k] == c) {
        x.add(_num(vals[k]));
        y.add(0);
        z.add(0);
      } else if (x.isNotEmpty && codes[k] == c + 10) {
        y.last = _num(vals[k]);
      } else if (x.isNotEmpty && codes[k] == c + 20) {
        z.last = _num(vals[k]);
      }
    }
    return [for (var k = 0; k < x.length; k++) V3(x[k], y[k], z[k])];
  }

  List<double> all(int c) => [
    for (var k = 0; k < codes.length; k++)
      if (codes[k] == c) _num(vals[k]),
  ];
}

double _num(Object? v, [double def = 0]) => switch (v) {
  double d => d,
  int i => i.toDouble(),
  String s => double.tryParse(s.trim()) ?? def,
  _ => def,
};

class _Blk {
  _Blk(this.base);
  final V3 base;
  final ents = <_E>[];
}

class _SceneReader {
  final scene = Scene3D();
  final blocks = <String, _Blk>{};
  final colors = <String, int>{};

  /// DXF 2013+: katı verisi ayrı bölümde, öğe tutamacına bağlı.
  final ds = <String, BytesBuilder>{};

  Scene3D read(List<int> codes, List<Object> vals) {
    final entities = <_E>[];
    String? section, table;
    _Blk? blk;
    _E? cur, parent;
    String? dsHandle;

    void add(List<_E>? list, _E e) {
      if (list == null) return;
      if (e.type == 'VERTEX' || e.type == 'ATTRIB') {
        parent?.kids?.add(e);
        return;
      }
      parent = null;
      if (e.type == 'SEQEND') return;
      list.add(e);
      if (e.type == 'POLYLINE' || (e.type == 'INSERT' && e.i(66) == 1)) {
        e.kids = [];
        parent = e;
      }
    }

    void flush() {
      final e = cur;
      cur = null;
      if (e == null) return;
      switch (section) {
        case 'TABLES':
          if (table != 'LAYER' || e.type != 'LAYER') return;
          final name = e.s(2);
          if (name.isEmpty) return;
          final aci = e.i(62, 7);
          scene.layers[name] = SceneLayer(
            name,
            e.has(420) ? 0xFF000000 | (e.i(420) & 0xFFFFFF) : aciColor(aci.abs()),
            off: aci < 0 || (e.i(70) & 1) != 0,
          );
        case 'BLOCKS':
          if (e.type == 'BLOCK') {
            blk = blocks[e.s(2)] = _Blk(e.p(10));
          } else if (e.type == 'ENDBLK') {
            blk = null;
          } else {
            add(blk?.ents, e);
          }
        case 'ENTITIES':
          add(entities, e);
      }
    }

    for (var k = 0; k < codes.length; k++) {
      final c = codes[k];
      if (section == 'ACDSDATA' && c != 0) {
        if (c == 320) dsHandle = '${vals[k]}'.trim().toUpperCase();
        if (c == 310 && dsHandle != null) (ds[dsHandle] ??= BytesBuilder()).add(_hex(vals[k]));
        continue;
      }
      if (c != 0) {
        cur?.codes.add(c);
        cur?.vals.add(vals[k]);
        continue;
      }
      flush();
      final t = '${vals[k]}'.trim();
      switch (t) {
        case 'SECTION':
          if (k + 1 < codes.length && codes[k + 1] == 2) section = '${vals[++k]}'.trim();
          parent = null;
        case 'ENDSEC':
          section = null;
          parent = null;
        case 'TABLE':
          if (k + 1 < codes.length && codes[k + 1] == 2) table = '${vals[++k]}'.trim();
        case 'ENDTAB':
          table = null;
        case 'EOF':
          k = codes.length;
        default:
          dsHandle = null;
          if (section != null && section != 'ACDSDATA') cur = _E(t);
      }
    }
    flush();

    for (final e in entities) {
      if (e.i(67) == 1) continue; // kağıt alanı
      _entity(e, M3.identity, null, null, 0);
    }
    return _finish(scene);
  }

  static Uint8List _hex(Object v) {
    if (v is Uint8List) return v;
    final s = '$v'.trim();
    final out = Uint8List(s.length ~/ 2);
    for (var i = 0; i < out.length; i++) {
      out[i] = int.tryParse(s.substring(2 * i, 2 * i + 2), radix: 16) ?? 0;
    }
    return out;
  }

  void _entity(_E e, M3 tf, String? inhLayer, int? inhColor, int depth) {
    if (e.i(60) == 1 || scene.truncated) return;
    var ln = e.s(8, '0');
    if (inhLayer != null && ln == '0') ln = inhLayer;
    final layer = scene.layer(ln);
    final aci = e.i(62, 256);
    final color = e.has(420)
        ? 0xFF000000 | (e.i(420) & 0xFFFFFF)
        : aci == 0
        ? inhColor ?? layer.color
        : aci < 0 || aci > 255
        ? layer.color
        : aciColor(aci);

    // OCS öğelerinde koordinatlar normale göre döner.
    late final ocs = tf.mul(M3.ocs(e.normal));
    late final thick = V3(0, 0, e.n(39));

    /// Çizgi + kalınlık: duvar yüzeyi.
    void path(M3 m, List<V3> p, {bool closed = false, bool cap = false}) {
      if (p.length < 2) return;
      final a = [for (final q in p) m(q)];
      if (thick.z == 0) {
        scene.polyline(layer, color, a, closed: closed);
        return;
      }
      final b = [for (final q in p) m(q + thick)];
      final n = p.length;
      for (var i = 0; i < (closed ? n : n - 1); i++) {
        final j = (i + 1) % n;
        _quad(layer, color, a[i], a[j], b[j], b[i]);
      }
      scene
        ..polyline(layer, color, a, closed: closed, edge: true)
        ..polyline(layer, color, b, closed: closed, edge: true);
      // Dik kenarlar yalnız gerçek köşelerde (yay parçalarında değil).
      for (var i = 0; i < n; i++) {
        final u = p[i] - p[(i - 1 + n) % n], v = p[(i + 1) % n] - p[i];
        final end = !closed && (i == 0 || i == n - 1);
        if (end || u.dot(v) < 0.94 * u.length * v.length) scene.line(layer, color, a[i], b[i], edge: true);
      }
      if (cap && closed) {
        final t = triangulate([
          [
            for (final q in p) ...[q.x, q.y],
          ],
        ]);
        for (final s in [a, b]) {
          for (var i = 0; i + 2 < t.length; i += 3) {
            scene.triangle(layer, color, s[t[i]], s[t[i + 1]], s[t[i + 2]]);
          }
        }
      }
    }

    switch (e.type) {
      case 'LINE':
        // Uçlar WCS'de, kalınlık normal yönünde.
        final a = tf(e.p(10)), b = tf(e.p(11));
        if (thick.z == 0) {
          scene.line(layer, color, a, b);
        } else {
          final t = tf.dir(e.normal.unit() * thick.z);
          _quad(layer, color, a, b, b + t, a + t);
          scene.polyline(layer, color, [a, b, b + t, a + t], closed: true, edge: true);
        }
      case 'LWPOLYLINE':
        final z = e.n(38);
        final p = <V3>[], bulge = <double>[];
        for (var k = 0; k < e.codes.length; k++) {
          switch (e.codes[k]) {
            case 10:
              p.add(V3(_num(e.vals[k]), 0, z));
              bulge.add(0);
            case 20 when p.isNotEmpty:
              p.last = V3(p.last.x, _num(e.vals[k]), z);
            case 42 when bulge.isNotEmpty:
              bulge.last = _num(e.vals[k]);
          }
        }
        final closed = (e.i(70) & 1) != 0;
        path(ocs, _bulges(p, bulge, closed), closed: closed);
      case 'POLYLINE':
        _polyline(e, tf, ocs, layer, color, path);
      case 'CIRCLE':
        path(ocs, _arc(e.p(10), e.n(40), 0, 2 * math.pi)..removeLast(), closed: true, cap: true);
      case 'ARC':
        final a0 = e.n(50) * math.pi / 180, a1 = e.n(51) * math.pi / 180;
        path(ocs, _arc(e.p(10), e.n(40), a0, _sweep(a0, a1)));
      case 'ELLIPSE':
        // Merkez ve büyük eksen WCS'dedir.
        final c = e.p(10), mj = e.p(11);
        final mn = e.normal.unit().cross(mj) * e.n(40, 1);
        final t0 = e.n(41), sw = _sweep(t0, e.n(42, 2 * math.pi));
        final seg = math.max(4, (sw / _arcStep).ceil());
        scene.polyline(layer, color, [
          for (var k = 0; k <= seg; k++) tf(c + mj * math.cos(t0 + sw * k / seg) + mn * math.sin(t0 + sw * k / seg)),
        ]);
      case 'SPLINE':
        final ctrl = e.points(10), fit = e.points(11), knots = e.all(40), w = e.all(41);
        final deg = e.i(71, 3);
        final ok = deg >= 1 && ctrl.length > deg && knots.length == ctrl.length + deg + 1;
        final p = ok
            ? sampleBSpline(deg, knots, ctrl, w.length == ctrl.length ? w : List.filled(ctrl.length, 1))
            : (fit.length > 1 ? fit : ctrl);
        scene.polyline(layer, color, [for (final q in p) tf(q)]);
      case 'SOLID' || 'TRACE':
        final z = e.n(30);
        V3 at(int c) => V3(e.n(c), e.n(c + 10), z);
        final p = [at(10), at(11), e.has(13) ? at(13) : at(12), at(12)];
        if (thick.z != 0) path(ocs, p, closed: true);
        for (final t in thick.z == 0 ? [V3.zero] : [V3.zero, thick]) {
          _quad(layer, color, ocs(p[0] + t), ocs(p[1] + t), ocs(p[2] + t), ocs(p[3] + t));
        }
      case '3DFACE':
        final p = [tf(e.p(10)), tf(e.p(11)), tf(e.p(12)), tf(e.has(13) ? e.p(13) : e.p(12))];
        _quad(layer, color, p[0], p[1], p[2], p[3]);
        final hidden = e.i(70);
        for (var k = 0; k < 4; k++) {
          if (hidden & (1 << k) == 0 && p[k].distanceTo(p[(k + 1) % 4]) > 0) {
            scene.line(layer, color, p[k], p[(k + 1) % 4], edge: true);
          }
        }
      case 'MESH':
        _mesh(e, tf, layer, color);
      case '3DSOLID' ||
          'REGION' ||
          'BODY' ||
          'SURFACE' ||
          'PLANESURFACE' ||
          'EXTRUDEDSURFACE' ||
          'LOFTEDSURFACE' ||
          'REVOLVEDSURFACE' ||
          'SWEPTSURFACE':
        _acis(e, tf, layer, color);
      case 'LEADER':
        scene.polyline(layer, color, [for (final q in e.points(10)) tf(q)]);
      case 'TEXT' || 'ATTRIB':
        if (e.type == 'ATTRIB' && (e.i(70) & 1) != 0) return;
        final txt = cleanText(e.s(1));
        if (txt.isEmpty) return;
        final h = e.i(72), v = e.type == 'ATTRIB' && e.has(74) ? e.i(74) : e.i(73);
        final at = (h != 0 || v != 0) && e.has(11) ? V3(e.n(11), e.n(21), e.n(30)) : e.p(10);
        final row = switch (h == 4 ? 2 : v) {
          3 => 0,
          2 => 1,
          _ => 2,
        };
        _text(
          layer,
          color,
          ocs,
          at,
          e.n(50) * math.pi / 180,
          e.n(40, 1),
          txt,
          row * 3 + (h >= 3 ? 1 : h.clamp(0, 2)) + 1,
        );
      case 'MTEXT':
        final sb = StringBuffer();
        for (var k = 0; k < e.codes.length; k++) {
          if (e.codes[k] == 3) sb.write(e.vals[k]);
        }
        final txt = cleanMText('$sb${e.raw(1) ?? ''}');
        if (txt.isEmpty) return;
        // Yazı yönü WCS vektörü ya da açı.
        final n = e.normal.unit();
        final dir = e.has(11) && e.p(11).length2 > 0
            ? e.p(11).unit()
            : M3.ocs(n).dir(V3(math.cos(e.n(50) * math.pi / 180), math.sin(e.n(50) * math.pi / 180), 0));
        final h = e.n(40, 1);
        scene.text(
          layer,
          SceneText(txt, color, tf(e.p(10)), tf.dir(dir * h), tf.dir(n.cross(dir) * h), e.i(71, 1).clamp(1, 9)),
        );
      case 'DIMENSION' || 'ARC_DIMENSION' || 'ACAD_TABLE':
        final b = blocks[e.s(2)];
        if (b == null || depth > 8) return;
        final m = e.type == 'ACAD_TABLE' ? tf.mul(M3.translate(e.p(10))) : tf;
        for (final c in b.ents) {
          _entity(c, m, ln, color, depth + 1);
        }
      case 'INSERT':
        _insert(e, tf, ocs, ln, color, depth);
      default:
        // AutoCAD Architecture/Civil nesneleri ve vekiller okunamaz; söylenir.
        if (e.type.startsWith('AEC') || e.type.startsWith('ACAD_PROXY') || e.type.startsWith('UNKNOWN')) {
          scene.skip(e.type);
        }
    }
  }

  void _quad(SceneLayer l, int color, V3 a, V3 b, V3 c, V3 d) {
    if (a.distanceTo(b) > 0 && b.distanceTo(c) > 0) scene.triangle(l, color, a, b, c);
    if (c.distanceTo(d) > 0 && d.distanceTo(a) > 0) scene.triangle(l, color, a, c, d);
  }

  void _polyline(
    _E e,
    M3 tf,
    M3 ocs,
    SceneLayer layer,
    int color,
    void Function(M3, List<V3>, {bool closed, bool cap}) path,
  ) {
    final flags = e.i(70);
    final kids = e.kids ?? const <_E>[];
    if ((flags & 64) != 0) {
      // Çokyüzlü: önce köşeler, sonra 1'den başlayan sıralarla yüzler.
      final p = [
        for (final v in kids)
          if ((v.i(70) & 64) != 0) tf(v.p(10)),
      ];
      for (final f in kids) {
        if ((f.i(70) & 128) == 0 || (f.i(70) & 64) != 0) continue;
        final ix = [
          for (var c = 71; c <= 74; c++)
            if (f.i(c) != 0) f.i(c),
        ];
        if (ix.length < 2 || ix.any((k) => k.abs() > p.length)) continue;
        final q = [for (final k in ix) p[k.abs() - 1]];
        if (q.length >= 3) _quad(layer, color, q[0], q[1], q[2], q.length > 3 ? q[3] : q[2]);
        for (var k = 0; k < q.length; k++) {
          // Eksi sıra: görünmez kenar.
          if (ix[k] > 0) scene.line(layer, color, q[k], q[(k + 1) % q.length], edge: true);
        }
      }
      return;
    }
    if ((flags & 16) != 0) {
      // M × N ağ. Yumuşatılmışsa yüzey köşeleri (16: denetim noktası değil).
      final smooth = (flags & 4) != 0;
      final p = [
        for (final v in kids)
          if (!smooth || (v.i(70) & 16) == 0) tf(v.p(10)),
      ];
      final m = smooth && e.i(73) > 1 ? e.i(73) : e.i(71), n = smooth && e.i(74) > 1 ? e.i(74) : e.i(72);
      if (m < 2 || n < 2 || m * n > p.length) {
        scene.polyline(layer, color, p);
        return;
      }
      final cm = (flags & 1) != 0, cn = (flags & 32) != 0;
      V3 at(int i, int j) => p[(i % m) * n + j % n];
      for (var i = 0; i < m; i++) {
        for (var j = 0; j < n; j++) {
          final iu = cm || i < m - 1, jv = cn || j < n - 1;
          if (iu && jv) _quad(layer, color, at(i, j), at(i + 1, j), at(i + 1, j + 1), at(i, j + 1));
          if (iu) scene.line(layer, color, at(i, j), at(i + 1, j), edge: true);
          if (jv) scene.line(layer, color, at(i, j), at(i, j + 1), edge: true);
        }
      }
      return;
    }
    final p = <V3>[], bulge = <double>[];
    final is3d = (flags & 8) != 0;
    for (final v in kids) {
      if ((flags & 4) != 0 && (v.i(70) & 16) != 0) continue; // denetim noktası
      p.add(is3d ? v.p(10) : V3(v.n(10), v.n(20), e.n(30)));
      bulge.add(v.n(42));
    }
    final closed = (flags & 1) != 0;
    if (is3d) {
      scene.polyline(layer, color, [for (final q in p) tf(q)], closed: closed);
    } else {
      path(ocs, _bulges(p, bulge, closed), closed: closed);
    }
  }

  /// MESH: 92 köşe sayısı + noktalar, 93 liste boyu + (adet, sıralar…).
  void _mesh(_E e, M3 tf, SceneLayer layer, int color) {
    final nv = e.i(92);
    final at = e.codes.indexOf(92);
    if (at < 0 || nv <= 0) return;
    final p = <V3>[];
    double x = 0, y = 0;
    var k = at + 1;
    for (; k < e.codes.length && p.length < nv; k++) {
      switch (e.codes[k]) {
        case 10:
          x = _num(e.vals[k]);
        case 20:
          y = _num(e.vals[k]);
        case 30:
          p.add(tf(V3(x, y, _num(e.vals[k]))));
      }
    }
    while (k < e.codes.length && e.codes[k] != 93) {
      k++;
    }
    if (k >= e.codes.length) return;
    final size = _num(e.vals[k]).toInt();
    final list = <int>[];
    for (k++; k < e.codes.length && list.length < size && e.codes[k] == 90; k++) {
      list.add(_num(e.vals[k]).toInt());
    }
    final drawn = <(int, int)>{};
    for (var i = 0; i < list.length;) {
      final c = list[i++];
      if (c < 3 || i + c > list.length) break;
      final f = list.sublist(i, i + c);
      i += c;
      if (f.any((v) => v < 0 || v >= p.length)) continue;
      _polygon(layer, color, [for (final v in f) p[v]]);
      for (var j = 0; j < c; j++) {
        final a = f[j], b = f[(j + 1) % c];
        if (drawn.add(a < b ? (a, b) : (b, a))) scene.line(layer, color, p[a], p[b], edge: true);
      }
    }
  }

  void _polygon(SceneLayer l, int color, List<V3> p) {
    if (p.length <= 4) {
      _quad(l, color, p[0], p[1], p[2], p.length > 3 ? p[3] : p[2]);
      return;
    }
    var n = V3.zero;
    for (var i = 1; i + 1 < p.length; i++) {
      n = n + (p[i] - p[0]).cross(p[i + 1] - p[0]);
    }
    final u = n.unit().perpendicular, v = n.unit().cross(u);
    final t = triangulate([
      [
        for (final q in p) ...[(q - p[0]).dot(u), (q - p[0]).dot(v)],
      ],
    ]);
    for (var i = 0; i + 2 < t.length; i += 3) {
      scene.triangle(l, color, p[t[i]], p[t[i + 1]], p[t[i + 2]]);
    }
  }

  void _acis(_E e, M3 tf, SceneLayer layer, int color) {
    if (!e.acisTried) {
      e.acisTried = true;
      try {
        final data = _acisData(e);
        if (data != null) e.acis = parseAcis(data);
      } catch (_) {
        // Aşağıda "okunamadı" sayılır.
      }
    }
    final m = e.acis;
    if (m == null || (m.triangles.isEmpty && m.edges.isEmpty)) {
      scene.skip(e.type);
      return;
    }
    scene.openFaces += m.openFaces;
    final t = m.triangles;
    for (var i = 0; i + 2 < t.length; i += 3) {
      scene.triangle(layer, color, tf(t[i]), tf(t[i + 1]), tf(t[i + 2]));
    }
    for (final p in m.edges) {
      scene.polyline(layer, color, [for (final q in p) tf(q)], edge: t.isNotEmpty);
    }
  }

  Uint8List? _acisData(_E e) {
    final direct = e.raw(310);
    if (direct is Uint8List) return direct;
    final d = ds[e.s(5).toUpperCase()];
    if (d != null) return d.toBytes();
    // DXF: şifreli SAT; 1 yeni satır, 3 önceki satırın devamı.
    final sb = StringBuffer();
    for (var k = 0; k < e.codes.length; k++) {
      if (e.codes[k] == 1 || e.codes[k] == 3) {
        if (e.codes[k] == 1 && sb.isNotEmpty) sb.write('\n');
        sb.write(decryptSat('${e.vals[k]}'));
      }
    }
    return sb.isEmpty ? null : latin1.encode(sb.toString());
  }

  void _text(SceneLayer l, int color, M3 m, V3 at, double rot, double h, String txt, int align) {
    final r = V3(math.cos(rot), math.sin(rot), 0) * h;
    scene.text(l, SceneText(txt, color, m(at), m.dir(r), m.dir(V3(-r.y, r.x, 0)), align));
  }

  void _insert(_E e, M3 tf, M3 ocs, String ln, int color, int depth) {
    if (depth > 8) return;
    final b = blocks[e.s(2)];
    if (b != null) {
      final sx = e.n(41, 1), sy = e.n(42, sx), sz = e.n(43, sx);
      final rot = e.n(50) * math.pi / 180;
      final c = math.cos(rot), s = math.sin(rot);
      final cols = e.i(70, 1).clamp(1, 100), rows = e.i(71, 1).clamp(1, 100);
      final ins = e.p(10);
      for (var i = 0; i < rows; i++) {
        for (var j = 0; j < cols; j++) {
          final ox = j * e.n(44), oy = i * e.n(45);
          final local = M3(
            V3(c * sx, s * sx, 0),
            V3(-s * sy, c * sy, 0),
            V3(0, 0, sz),
            ins + V3(c * ox - s * oy, s * ox + c * oy, 0),
          ).mul(M3.translate(b.base * -1));
          final m = ocs.mul(local);
          for (final ch in b.ents) {
            if (ch.type != 'ATTDEF') _entity(ch, m, ln, color, depth + 1);
          }
        }
      }
    }
    for (final a in e.kids ?? const <_E>[]) {
      _entity(a, tf, ln, color, depth + 1);
    }
  }
}

const _arcStep = 2 * math.pi / 48;

double _sweep(double a0, double a1) {
  var s = a1 - a0;
  while (s <= 1e-12) {
    s += 2 * math.pi;
  }
  while (s > 2 * math.pi + 1e-9) {
    s -= 2 * math.pi;
  }
  return s;
}

List<V3> _arc(V3 c, double r, double a0, double sw) {
  final seg = math.max(3, (sw / _arcStep - 1e-9).ceil());
  return [for (var k = 0; k <= seg; k++) c + V3(r * math.cos(a0 + sw * k / seg), r * math.sin(a0 + sw * k / seg), 0)];
}

/// Bulge'lu (yaylı) kenarları parçalara açar.
List<V3> _bulges(List<V3> p, List<double> bulge, bool closed) {
  if (!bulge.any((b) => b != 0)) return p;
  final out = <V3>[];
  final n = p.length;
  for (var k = 0; k < n; k++) {
    final a = p[k];
    out.add(a);
    if (k >= (closed ? n : n - 1)) break;
    final b = p[(k + 1) % n], g = bulge[k];
    final d = b - a;
    final chord = d.length;
    if (g == 0 || chord < 1e-12) continue;
    final th = 4 * math.atan(g);
    final r = chord / (2 * math.sin(th / 2));
    final h = r * math.cos(th / 2);
    final c = (a + b) * 0.5 + V3(-d.y, d.x, 0) * (h / chord);
    final a0 = math.atan2(a.y - c.y, a.x - c.x);
    final seg = math.max(2, (th.abs() / _arcStep).ceil());
    for (var s = 1; s < seg; s++) {
      out.add(c + V3(math.cos(a0 + th * s / seg), math.sin(a0 + th * s / seg), 0) * r.abs());
    }
  }
  return out;
}
