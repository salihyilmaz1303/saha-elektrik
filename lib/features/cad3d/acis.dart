/// ACIS katı/yüzey verisi (DWG/DXF 3DSOLID, REGION, BODY, SURFACE) → üçgenler
/// ve kenar çizgileri.
///
/// SAT (metin) ve SAB (ikili) biçimleri aynı kayıt listesine çevrilir. Alan
/// sıraları ACIS sürümüne göre değiştiği için bağlar, gösterdikleri kaydın
/// türünden bulunur. Düzlem, koni/silindir, küre ve simit yüzeyler tam olarak,
/// serbest (spline) yüzeyler sınır çizgisinden yaklaşık doldurulur.
library;

import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'triangulate.dart';
import 'vec.dart';

class AcisMesh {
  /// Üçgen köşeleri (üçer üçer).
  final List<V3> triangles = [];

  /// Kenar çoklu çizgileri.
  final List<List<V3>> edges = [];

  /// Yüzeyi doldurulamayan (yalnız kenarı çizilen) yüz sayısı.
  int openFaces = 0;
  int faces = 0;
}

class AcisException implements Exception {
  AcisException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Kayıttaki bağ (başka kaydın sırası).
class _Ptr {
  const _Ptr(this.i);
  final int i;
}

class _Rec {
  _Rec(this.name, this.v);
  final String name;

  /// _Ptr, double, bool veya String.
  final List<Object> v;

  int get _afterPtrs => v.lastIndexWhere((e) => e is _Ptr) + 1;

  /// Son bağdan sonraki değerler (geometri kayıtlarının verisi).
  List<Object> get data => v.sublist(_afterPtrs);
  List<double> get nums => [
    for (final e in data)
      if (e is double) e,
  ];
}

/// DXF'teki şifreli SAT satırını çözer.
String decryptSat(String s) =>
    String.fromCharCodes([for (final c in s.replaceAll('^ ', '^').codeUnits) c <= 32 || c > 126 ? c : 159 - c]);

/// [data]: çözülmüş SAT metni ya da SAB.
AcisMesh parseAcis(Uint8List data) {
  final head = latin1.decode(data.length > 15 ? Uint8List.sublistView(data, 0, 15) : data);
  final recs = head.startsWith('ACIS Binary') || head.startsWith('ASM Binary')
      ? _readSab(data, head)
      : _readSat(latin1.decode(data));
  return _Tess(recs).run();
}

// ------------------------------------------------------------------ okuma

List<_Rec> _readSat(String text) {
  // Başlık sürüme göre bir ya da üç satır: ilk kayda kadar atla.
  final start = RegExp(r'^\s*(-\d+\s+)?[A-Za-z_][\w-]*\s+\$-?\d', multiLine: true).firstMatch(text);
  if (start == null) throw AcisException('SAT kaydı yok');
  var p = start.start;
  final recs = <_Rec>[];
  var cur = <Object>[];
  String? name;
  final n = text.length;
  while (p < n) {
    final c = text.codeUnitAt(p);
    if (c <= 32) {
      p++;
      continue;
    }
    var e = p;
    while (e < n && text.codeUnitAt(e) > 32) {
      e++;
    }
    final t = text.substring(p, e);
    p = e;
    if (t == '#') {
      if (name != null) recs.add(_Rec(name, cur));
      name = null;
      cur = [];
      continue;
    }
    if (name == null) {
      if (RegExp(r'^-\d+$').hasMatch(t)) continue; // isteğe bağlı kayıt no
      if (t.startsWith('End-of-') || t.startsWith('Begin-of-')) break;
      name = t;
      continue;
    }
    if (t.startsWith(r'$')) {
      cur.add(_Ptr(int.tryParse(t.substring(1)) ?? -1));
    } else if (t.startsWith('@') && int.tryParse(t.substring(1)) != null) {
      final len = int.parse(t.substring(1));
      final end = math.min(n, p + 1 + len);
      cur.add(p + 1 <= end ? text.substring(p + 1, end) : '');
      p = end;
    } else {
      cur.add(switch (t) {
        'forward' => false,
        'reversed' => true,
        _ => double.tryParse(t) ?? t,
      });
    }
  }
  return recs;
}

List<_Rec> _readSab(Uint8List b, String head) {
  final bd = ByteData.sublistView(b);
  final wide = head.endsWith('8'); // "ASM BinaryFile8": 8 baytlık tamsayı
  int rdInt(int p) => wide ? bd.getInt64(p, Endian.little) : bd.getInt32(p, Endian.little);
  final w = wide ? 8 : 4;
  var p = 15 + 4 * w;
  final recs = <_Rec>[];
  var cur = <Object>[];
  String? name;
  var type = '';
  var first = true; // başlık değerleri (ürün, sürüm, tarih, birim, toleranslar)
  final n = b.length;
  try {
    while (p < n) {
      final tag = b[p++];
      switch (tag) {
        case 2:
          p++;
        case 3:
          cur.add(bd.getInt16(p, Endian.little).toDouble());
          p += 2;
        case 4 || 21:
          cur.add(rdInt(p).toDouble());
          p += w;
        case 5:
          cur.add(bd.getFloat32(p, Endian.little).toDouble());
          p += 4;
        case 6 || 23:
          cur.add(bd.getFloat64(p, Endian.little));
          p += 8;
        case 7 || 13 || 14:
          final len = b[p++];
          final s = latin1.decode(Uint8List.sublistView(b, p, p + len));
          p += len;
          if (tag == 7) {
            cur.add(s);
          } else if (tag == 14) {
            type += '$s-';
          } else if (name == null || first) {
            name = '$type$s';
            type = '';
            if (first) cur = [];
            first = false;
            if (name.startsWith('End-of-') || name.startsWith('Begin-of-')) return recs;
          } else {
            cur.add('$type$s');
            type = '';
          }
        case 8:
          final len = bd.getUint16(p, Endian.little);
          p += 2;
          cur.add(latin1.decode(Uint8List.sublistView(b, p, p + len)));
          p += len;
        case 9 || 18:
          final len = bd.getUint32(p, Endian.little);
          p += 4;
          cur.add(latin1.decode(Uint8List.sublistView(b, p, p + len)));
          p += len;
        case 10:
          cur.add(true);
        case 11:
          cur.add(false);
        case 12:
          cur.add(_Ptr(rdInt(p)));
          p += w;
        case 15:
          cur.add('{');
        case 16:
          cur.add('}');
        case 17:
          if (name != null) recs.add(_Rec(name, cur));
          name = null;
          cur = [];
        case 19 || 20:
          for (var k = 0; k < 3; k++) {
            cur.add(bd.getFloat64(p + 8 * k, Endian.little));
          }
          p += 24;
        case 22:
          for (var k = 0; k < 2; k++) {
            cur.add(bd.getFloat64(p + 8 * k, Endian.little));
          }
          p += 16;
        default:
          throw AcisException('Bilinmeyen SAB etiketi $tag');
      }
    }
  } on RangeError {
    // Kesik veri: okunan kayıtlarla devam.
  }
  return recs;
}

// ------------------------------------------------------------- üçgenleme

/// Parametrik yüzey: 3B ↔ (u, v).
abstract class _Surf {
  /// u/v yönünde periyot (yoksa 0).
  double get pu;
  double get pv => 0;

  /// Eğrilik için u/v adımları (0: bölme).
  double get su;
  double get sv => 0;
  (double, double) inverse(V3 p, double lastU);
  V3 at(double u, double v);

  /// Tek sarmal halkada kapanan uç (koni tepesi, küre kutbu); yoksa null.
  /// [up]: yüz halkanın +v tarafında mı.
  double? pole(bool up) => null;

  /// Halkasız (tam) yüzeyin parametre kutusu.
  (double, double, double, double)? get whole => null;
}

const _step = 2 * math.pi / 40;

class _Cone extends _Surf {
  _Cone(this.c, this.n, this.major, double ratio, double sine, double cosine)
    : minor = n.cross(major) * ratio,
      slope = cosine.abs() < 1e-12 ? 0 : sine / cosine / math.max(major.length, 1e-300);
  final V3 c, n, major, minor;

  /// h başına yarıçap oranı değişimi.
  final double slope;
  @override
  double get pu => 2 * math.pi;
  @override
  double get su => _step;
  @override
  (double, double) inverse(V3 p, double lastU) {
    final d = p - c;
    final h = d.dot(n);
    if ((1 + h * slope).abs() < 1e-6) return (lastU, h);
    final k = 1 + h * slope < 0 ? -1.0 : 1.0;
    return (math.atan2(k * d.dot(minor) / minor.length2, k * d.dot(major) / major.length2), h);
  }

  @override
  V3 at(double u, double v) => c + n * v + (major * math.cos(u) + minor * math.sin(u)) * (1 + v * slope);
  @override
  double? pole(bool up) => slope == 0 ? null : -1 / slope;
}

class _Sphere extends _Surf {
  _Sphere(this.c, double r, V3 pole) : r = r.abs(), n = pole.unit(), e1 = pole.unit().perpendicular;
  final V3 c, n, e1;
  final double r;
  late final V3 e2 = n.cross(e1);
  @override
  double get pu => 2 * math.pi;
  @override
  double get su => _step;
  @override
  double get sv => _step;
  @override
  (double, double) inverse(V3 p, double lastU) {
    final d = p - c;
    final x = d.dot(e1), y = d.dot(e2), z = d.dot(n);
    final rho = math.sqrt(x * x + y * y);
    return (rho < 1e-7 * r ? lastU : math.atan2(y, x), math.atan2(z, rho));
  }

  @override
  V3 at(double u, double v) => c + (e1 * math.cos(u) + e2 * math.sin(u)) * (r * math.cos(v)) + n * (r * math.sin(v));
  @override
  double? pole(bool up) => up ? math.pi / 2 : -math.pi / 2;
  @override
  (double, double, double, double) get whole => (0, -math.pi / 2, 2 * math.pi, math.pi / 2);
}

class _Torus extends _Surf {
  _Torus(this.c, V3 n, this.rMaj, this.rMin) : n = n.unit(), e1 = n.unit().perpendicular;
  final V3 c, n, e1;
  final double rMaj, rMin;
  late final V3 e2 = n.cross(e1);
  @override
  double get pu => 2 * math.pi;
  @override
  double get pv => 2 * math.pi;
  @override
  double get su => _step;
  @override
  double get sv => 2 * _step;
  @override
  (double, double) inverse(V3 p, double lastU) {
    final d = p - c;
    final x = d.dot(e1), y = d.dot(e2), z = d.dot(n);
    final rho = math.sqrt(x * x + y * y);
    final s = rMin < 0 ? -1.0 : 1.0;
    return (rho < 1e-9 ? lastU : math.atan2(y, x), math.atan2(s * z, s * (rho - rMaj)));
  }

  @override
  V3 at(double u, double v) =>
      c + (e1 * math.cos(u) + e2 * math.sin(u)) * (rMaj + rMin * math.cos(v)) + n * (rMin * math.sin(v));
  @override
  (double, double, double, double)? get whole => rMaj > rMin.abs() ? (0, 0, 2 * math.pi, 2 * math.pi) : null;
}

/// v yönünde sarılan yüzler için u ↔ v değişimi.
class _Swapped extends _Surf {
  _Swapped(this.s);
  final _Surf s;
  @override
  double get pu => s.pv;
  @override
  double get pv => s.pu;
  @override
  double get su => s.sv;
  @override
  double get sv => s.su;
  @override
  (double, double) inverse(V3 p, double lastU) => throw UnimplementedError();
  @override
  V3 at(double u, double v) => s.at(v, u);
}

class _Tess {
  _Tess(this.r);
  final List<_Rec> r;
  final mesh = AcisMesh();
  final _edgeCache = <int, List<V3>>{};
  M3 tf = M3.identity;

  _Rec? _at(int i) => i >= 0 && i < r.length ? r[i] : null;

  /// Kaydın [test]e uyan türdeki [nth]. bağı.
  int _link(_Rec e, bool Function(String) test, [int nth = 0]) {
    for (final x in e.v) {
      if (x is! _Ptr) continue;
      final t = _at(x.i);
      if (t != null && test(t.name) && nth-- == 0) return x.i;
    }
    return -1;
  }

  int _to(_Rec e, String name, [int nth = 0]) => _link(e, (n) => n == name || n.endsWith('-$name'), nth);

  AcisMesh run() {
    // Dönüşüm gövdeye aittir. Bir öğede birden çok gövde olabilir.
    final body = r.where((e) => e.name == 'body').toList();
    if (body.isEmpty) throw AcisException('ACIS gövdesi yok');
    final faceBody = <int, _Rec>{};
    for (final b in body) {
      for (final f in _facesOf(b)) {
        faceBody[f] = b;
      }
    }
    final edgesDone = <int>{};
    for (var i = 0; i < r.length; i++) {
      if (r[i].name != 'face') continue;
      final b = faceBody[i] ?? (body.length == 1 ? body.first : null);
      if (b == null) continue;
      tf = _transform(b);
      mesh.faces++;
      var ok = false;
      final loops = _loops(r[i], edgesDone);
      try {
        ok = _face(r[i], loops);
      } catch (_) {
        ok = false;
      }
      if (!ok) mesh.openFaces++;
    }
    // Yüze bağlı olmayan tel kenarlar.
    tf = _transform(body.first);
    for (var i = 0; i < r.length; i++) {
      if ((r[i].name == 'edge' || r[i].name.endsWith('-edge')) && !edgesDone.contains(i)) _emitEdge(_edge(i));
    }
    return mesh;
  }

  Iterable<int> _facesOf(_Rec body) sync* {
    final seen = <int>{};
    final todo = <int>[_to(body, 'lump')];
    while (todo.isNotEmpty) {
      final i = todo.removeLast();
      if (i < 0 || !seen.add(i)) continue;
      final e = r[i];
      switch (e.name) {
        case 'lump':
          todo
            ..add(_to(e, 'lump'))
            ..add(_to(e, 'shell'));
        case 'shell' || 'subshell':
          // Üst bağlar (lump) izlenmez.
          todo
            ..add(_to(e, 'shell'))
            ..add(_to(e, 'subshell'))
            ..add(_to(e, 'subshell', 1))
            ..add(_to(e, 'face'));
        case 'face':
          yield i;
          todo.add(_to(e, 'face'));
      }
    }
  }

  M3 _transform(_Rec body) {
    final i = _to(body, 'transform');
    if (i < 0) return M3.identity;
    // SAB'de tek metin; SAT'ta sayılar (önlerinde sürüme göre kayıt no olur):
    // 9 dönme + 3 öteleme + ölçek.
    final data = r[i].data;
    var v = <double>[];
    for (final x in data) {
      if (x is! String) continue;
      final t = [for (final w in x.trim().split(RegExp(r'\s+'))) ?double.tryParse(w)];
      if (t.length >= 12) v = t;
    }
    if (v.isEmpty) {
      v = [
        for (final x in data)
          if (x is double) x,
      ];
      if (v.length > 13) v = v.sublist(v.length - 13);
    }
    if (v.length < 12) return M3.identity;
    final k = v.length > 12 && v[12] != 0 ? v[12] : 1.0;
    return M3(V3(v[0], v[1], v[2]) * k, V3(v[3], v[4], v[5]) * k, V3(v[6], v[7], v[8]) * k, V3(v[9], v[10], v[11]));
  }

  void _emitEdge(List<V3> p) {
    if (p.length >= 2) mesh.edges.add([for (final q in p) tf(q)]);
  }

  V3? _vertex(int i) {
    final e = _at(i);
    if (e == null) return null;
    final p = _at(_to(e, 'point'));
    final n = p?.nums;
    return n == null || n.length < 3 ? null : V3(n[0], n[1], n[2]);
  }

  /// Yüzün halkaları (gövde koordinatında, kapalı, son nokta tekrarsız).
  List<List<V3>> _loops(_Rec face, Set<int> edgesDone) {
    final out = <List<V3>>[];
    final seenLoop = <int>{};
    for (var li = _to(face, 'loop'); li >= 0 && seenLoop.add(li); li = _to(r[li], 'loop')) {
      final pts = <V3>[];
      final seen = <int>{};
      for (var ci = _to(r[li], 'coedge'); ci >= 0 && seen.add(ci); ci = _to(r[ci], 'coedge')) {
        final co = r[ci];
        final ei = _to(co, 'edge');
        if (ei < 0) continue;
        var p = _edge(ei);
        if (edgesDone.add(ei)) _emitEdge(p);
        if (p.isEmpty) continue;
        if (_sense(co, ei)) p = p.reversed.toList();
        if (pts.isNotEmpty && p.length > 1) {
          // Yön bayrağı güvenilmezse yakın uçtan bağla.
          final a = pts.last.distanceTo(p.first), b = pts.last.distanceTo(p.last);
          if (b < a * 0.01) p = p.reversed.toList();
        }
        pts.addAll(pts.isNotEmpty && pts.last.distanceTo(p.first) < 1e-6 ? p.skip(1) : p);
      }
      while (pts.length > 1 && pts.first.distanceTo(pts.last) < 1e-6) {
        pts.removeLast();
      }
      if (pts.isNotEmpty) out.add(pts);
    }
    return out;
  }

  /// [target] bağından sonraki yön bayrağı (eski sürümlerde 0/1).
  bool _sense(_Rec e, int target) {
    var at = e.v.lastIndexWhere((x) => x is _Ptr && x.i == target);
    for (at++; at > 0 && at < e.v.length; at++) {
      final x = e.v[at];
      if (x is bool) return x;
      if (x is double) return x == 1;
      if (x is _Ptr) return false;
    }
    return false;
  }

  List<V3> _edge(int i) => _edgeCache[i] ??= _sampleEdge(r[i]);

  List<V3> _sampleEdge(_Rec e) {
    final v0i = _to(e, 'vertex');
    final a = _vertex(v0i), b = _vertex(_to(e, 'vertex', 1)) ?? a;
    if (a == null || b == null) return const [];
    final ci = _link(e, (n) => n.endsWith('-curve'));
    if (ci < 0) return a.distanceTo(b) < 1e-9 ? [a] : [a, b];
    final c = r[ci];
    final closed = a.distanceTo(b) < 1e-9;
    if (c.name == 'ellipse-curve') {
      final n = c.nums;
      if (n.length < 10) return [a, b];
      final o = V3(n[0], n[1], n[2]), nn = V3(n[3], n[4], n[5]).unit(), mj = V3(n[6], n[7], n[8]);
      final mn = nn.cross(mj) * n[9];
      if (mj.length2 == 0 || mn.length2 == 0) return [a, b];
      double ang(V3 p) => math.atan2((p - o).dot(mn) / mn.length2, (p - o).dot(mj) / mj.length2);
      final a0 = ang(a);
      final dir = _sense(e, ci) ? -1.0 : 1.0;
      var sw = closed ? 2 * math.pi : (ang(b) - a0) * dir;
      while (sw <= 1e-9) {
        sw += 2 * math.pi;
      }
      while (sw > 2 * math.pi + 1e-9) {
        sw -= 2 * math.pi;
      }
      final seg = math.max(2, (sw / _step).ceil());
      return [
        a,
        for (var k = 1; k < seg; k++)
          o + mj * math.cos(a0 + dir * sw * k / seg) + mn * math.sin(a0 + dir * sw * k / seg),
        b,
      ];
    }
    if (c.name == 'intcurve-curve') {
      final s = _nurbs(c);
      if (s != null) return _clip(s, a, b, closed, _sense(e, ci));
    }
    return closed ? [a] : [a, b];
  }

  /// intcurve içindeki yaklaşık B-spline eğrisini örnekler.
  List<V3>? _nurbs(_Rec c) {
    var d = c.v;
    var at = d.indexWhere((x) => x == 'nubs' || x == 'nurbs');
    if (at < 0) {
      // Ortak alt tür ("{ ref n }"): başka kayıtta tanımlı.
      final ref = d.indexOf('ref');
      if (ref < 0 || ref + 1 >= d.length || d[ref + 1] is! double) return null;
      final defs = [
        for (final e in r)
          if (e.v.contains('{') && !e.v.contains('ref')) e,
      ];
      final k = (d[ref + 1] as double).toInt();
      if (k < 0 || k >= defs.length) return null;
      d = defs[k].v;
      at = d.indexWhere((x) => x == 'nubs' || x == 'nurbs');
      if (at < 0) return null;
    }
    final rational = d[at] == 'nurbs';
    double? num(int i) => i < d.length && d[i] is double ? d[i] as double : null;
    final deg = num(at + 1)?.toInt();
    if (deg == null || deg < 1 || deg > 25) return null;
    var p = at + 3; // arada kapalılık bilgisi ("open" ya da SAB numarası)
    final nk = num(p)?.toInt();
    if (nk == null || nk < 2 || nk > 100000) return null;
    p++;
    final knots = <double>[];
    for (var k = 0; k < nk; k++, p += 2) {
      final t = num(p), m = num(p + 1)?.toInt();
      if (t == null || m == null || m < 1 || m > deg + 1) return null;
      final mult = (k == 0 || k == nk - 1) && m == deg ? m + 1 : m;
      knots.addAll(List.filled(mult, t));
    }
    final nc = knots.length - deg - 1;
    final dim = rational ? 4 : 3;
    if (nc < 2) return null;
    final cp = <double>[];
    for (var k = 0; k < nc * dim; k++) {
      final x = num(p + k);
      if (x == null) return null;
      cp.add(x);
    }
    return sampleBSpline(
      deg,
      knots,
      [for (var k = 0; k < nc; k++) V3(cp[k * dim], cp[k * dim + 1], cp[k * dim + 2])],
      [for (var k = 0; k < nc; k++) rational ? cp[k * dim + 3] : 1],
    );
  }

  /// Eğrinin [a]–[b] arasındaki parçası.
  List<V3> _clip(List<V3> s, V3 a, V3 b, bool closed, bool rev) {
    if (rev) s = s.reversed.toList();
    if (closed) return [a, ...s.where((p) => p.distanceTo(a) > 1e-9), b];
    int near(V3 p) {
      var k = 0;
      for (var i = 1; i < s.length; i++) {
        if (s[i].distanceTo(p) < s[k].distanceTo(p)) k = i;
      }
      return k;
    }

    var i = near(a), j = near(b);
    if (i > j) {
      s = s.reversed.toList();
      i = s.length - 1 - i;
      j = s.length - 1 - j;
    }
    return [a, if (j - i > 1) ...s.sublist(i + 1, j), b];
  }

  bool _face(_Rec face, List<List<V3>> loops) {
    final si = _link(face, (n) => n.endsWith('-surface'));
    if (si < 0) return false;
    final s = r[si];
    final n = s.nums;
    if (s.name == 'plane-surface') {
      if (n.length < 6) return false;
      return _planar(loops, V3(n[3], n[4], n[5]).unit());
    }
    _Surf? sf;
    var inward = false;
    if (s.name == 'cone-surface' && n.length >= 10) {
      final (sine, cosine) = _coneAngles(s);
      sf = _Cone(V3(n[0], n[1], n[2]), V3(n[3], n[4], n[5]).unit(), V3(n[6], n[7], n[8]), n[9], sine, cosine);
    } else if (s.name == 'sphere-surface' && n.length >= 4) {
      sf = _Sphere(V3(n[0], n[1], n[2]), n[3], n.length >= 10 ? V3(n[7], n[8], n[9]) : V3.unitZ);
      inward = n[3] < 0;
    } else if (s.name == 'torus-surface' && n.length >= 8) {
      sf = _Torus(V3(n[0], n[1], n[2]), V3(n[3], n[4], n[5]), n[6], n[7]);
    }
    if (sf == null) return _approx(loops);
    return _curved(sf, loops, _sense(face, si) != inward);
  }

  /// Koni: 10 sayıdan sonra iki aralık (sonsuz ya da sınırlı), sonra sin, cos.
  (double, double) _coneAngles(_Rec s) {
    final d = s.data;
    var i = 0, seen = 0;
    for (; i < d.length && seen < 10; i++) {
      if (d[i] is double) seen++;
    }
    for (var k = 0; k < 2 && i < d.length && d[i] is! double; k++) {
      final finite = d[i] == true || d[i] == 'F';
      i += finite ? 2 : 1;
    }
    if (i + 1 < d.length && d[i] is double && d[i + 1] is double) return (d[i] as double, d[i + 1] as double);
    return (0, 1);
  }

  bool _planar(List<List<V3>> loops, V3 n) {
    final ls = loops.where((l) => l.length >= 3).toList();
    if (ls.isEmpty) return false;
    final o = ls.first.first, e1 = n.perpendicular, e2 = n.cross(e1);
    final rings = [
      for (final l in ls)
        [
          for (final p in l) ...[(p - o).dot(e1), (p - o).dot(e2)],
        ],
    ];
    _outerFirst(rings, ls);
    final all = [for (final l in ls) ...l];
    final t = triangulate(rings);
    for (final i in t) {
      mesh.triangles.add(tf(all[i]));
    }
    return t.isNotEmpty;
  }

  /// En büyük halkayı başa alır (dış sınır).
  void _outerFirst(List<List<double>> rings, List<List<V3>>? pts) {
    var big = 0;
    var best = -1.0;
    for (var i = 0; i < rings.length; i++) {
      final a = _area(rings[i]).abs();
      if (a > best) {
        best = a;
        big = i;
      }
    }
    if (big == 0) return;
    rings.insert(0, rings.removeAt(big));
    if (pts != null) pts.insert(0, pts.removeAt(big));
  }

  static double _area(List<double> p) {
    var a = 0.0;
    for (var i = 0, j = p.length - 2; i < p.length; j = i, i += 2) {
      a += p[j] * p[i + 1] - p[i] * p[j + 1];
    }
    return a / 2;
  }

  /// Serbest yüzey: sınır, en uygun düzleme izdüşürülerek doldurulur.
  bool _approx(List<List<V3>> loops) {
    final ls = loops.where((l) => l.length >= 3).toList();
    if (ls.isEmpty) return false;
    var n = V3.zero;
    for (final l in ls) {
      var m = V3.zero;
      for (var i = 0, j = l.length - 1; i < l.length; j = i++) {
        m = m + (l[j] - l.first).cross(l[i] - l.first);
      }
      if (m.length2 > n.length2) n = m;
    }
    if (n.length2 < 1e-18) return false;
    return _planar(ls, n.unit());
  }

  bool _curved(_Surf s, List<List<V3>> loops, bool reversed) {
    final wraps = <List<double>>[], rings = <List<double>>[];
    var ls = loops.where((l) => l.length > 1).toList();
    if (ls.isEmpty) {
      final w = s.whole;
      if (w == null) return false;
      _fill(s, [
        [w.$1, w.$2, w.$3, w.$2, w.$3, w.$4, w.$1, w.$4],
      ]);
      return true;
    }
    final uv = <(List<double>, double, double)>[];
    for (final l in ls) {
      final p = <double>[];
      var lu = 0.0, lv = 0.0;
      // Belirsiz u (kutup/tepe) için ilk belirli değerden başla.
      for (final q in l) {
        final (u, _) = s.inverse(q, double.nan);
        if (!u.isNaN) {
          lu = u;
          break;
        }
      }
      (double, double) next(V3 q, bool start) {
        var (u, v) = s.inverse(q, lu);
        if (!start || s.pu > 0) u += s.pu * ((lu - u) / s.pu).roundToDouble();
        if (!start && s.pv > 0) v += s.pv * ((lv - v) / s.pv).roundToDouble();
        lu = u;
        lv = v;
        return (u, v);
      }

      for (var i = 0; i < l.length; i++) {
        final (u, v) = next(l[i], i == 0);
        p
          ..add(u)
          ..add(v);
      }
      final (cu, cv) = next(l.first, false);
      final du = cu - p[0], dv = cv - p[1];
      uv.add((p, du, dv));
    }
    var sf = s;
    if (s.pv > 0 && uv.any((e) => e.$3.abs() > 1) && uv.every((e) => e.$2.abs() < 1)) {
      sf = _Swapped(s);
      for (var i = 0; i < uv.length; i++) {
        final p = uv[i].$1;
        uv[i] = (
          [
            for (var k = 0; k < p.length; k += 2) ...[p[k + 1], p[k]],
          ],
          uv[i].$3,
          uv[i].$2,
        );
      }
    }
    var dir = 0.0;
    for (final (p, du, dv) in uv) {
      if (dv.abs() > 1) return _approx(loops);
      if (du.abs() < 1) {
        rings.add(p);
        continue;
      }
      if (wraps.isEmpty) dir = du;
      // Sarmal halka: +u yönünde, kapanış noktasıyla.
      var q = [...p, p[0] + du, p[1]];
      if (du < 0) q = _reversePairs(q);
      wraps.add(q);
    }
    if (wraps.length > 2) return _approx(loops);
    if (wraps.length == 1) {
      // Sınır yönü: yüz, dış normale göre halkanın solundadır.
      final pole = sf.pole((dir > 0) != reversed);
      if (pole == null) return false;
      final a = wraps.first;
      wraps.add([a[0], pole, a[a.length - 2], pole]);
    }
    if (wraps.length == 2) {
      final a = wraps[0];
      var b = wraps[1];
      // İkinci halkayı aynı u'dan başlat.
      b = _startAt(b, a[0], sf.pu);
      rings.insert(0, [...a, ..._reversePairs(b)]);
      final lo = a[0];
      for (var i = 1; i < rings.length; i++) {
        var minU = double.infinity;
        for (var k = 0; k < rings[i].length; k += 2) {
          minU = math.min(minU, rings[i][k]);
        }
        final sh = -sf.pu * ((minU - lo) / sf.pu).floorToDouble();
        rings[i] = [for (var k = 0; k < rings[i].length; k++) rings[i][k] + (k.isEven ? sh : 0)];
      }
    } else {
      _outerFirst(rings, null);
      // Delikleri dış sınırla aynı periyoda getir.
      double mid(List<double> p) {
        var lo = double.infinity, hi = double.negativeInfinity;
        for (var k = 0; k < p.length; k += 2) {
          lo = math.min(lo, p[k]);
          hi = math.max(hi, p[k]);
        }
        return (lo + hi) / 2;
      }

      final m = mid(rings.first);
      for (var i = 1; i < rings.length; i++) {
        final sh = sf.pu * ((m - mid(rings[i])) / sf.pu).roundToDouble();
        rings[i] = [for (var k = 0; k < rings[i].length; k++) rings[i][k] + (k.isEven ? sh : 0)];
      }
    }
    return _fill(sf, rings);
  }

  static List<double> _reversePairs(List<double> p) => [
    for (var k = p.length - 2; k >= 0; k -= 2) ...[p[k], p[k + 1]],
  ];

  /// +u yönlü tam sarmalı [u0]'dan başlayacak biçimde döndürür.
  static List<double> _startAt(List<double> p, double u0, double period) {
    final n = p.length ~/ 2 - 1; // son nokta ilkin tekrarı
    final base = p[0];
    // u0'ı [base, base+period) aralığına getir.
    final t = u0 - period * ((u0 - base) / period).floorToDouble();
    final sh = u0 - t;
    var k = 0;
    while (k < n && p[2 * (k + 1)] <= t) {
      k++;
    }
    final ua = p[2 * k], ub = p[2 * math.min(k + 1, n)];
    final f = ub > ua ? ((t - ua) / (ub - ua)).clamp(0.0, 1.0) : 0.0;
    final va = p[2 * k + 1], vb = p[2 * math.min(k + 1, n).toInt() + 1];
    final v = va + f * (vb - va);
    return [
      u0,
      v,
      for (var i = k + 1; i <= n; i++) ...[p[2 * i] + sh, p[2 * i + 1]],
      for (var i = 1; i <= k; i++) ...[p[2 * i] + sh + period, p[2 * i + 1]],
      u0 + period,
      v,
    ];
  }

  /// Parametre çokgenini u/v ızgarasında bölüp üçgenler, 3B'ye taşır.
  bool _fill(_Surf s, List<List<double>> rings) {
    var parts = <List<double>>[];
    final simple = rings.length == 1;
    if (simple) {
      parts = [rings.first];
    } else {
      // Delikli yüz: önce üçgenle, sonra üçgenleri böl.
      final flat = [for (final l in rings) ...l];
      final t = triangulate(rings);
      for (var i = 0; i + 2 < t.length; i += 3) {
        parts.add([
          for (var k = 0; k < 3; k++) ...[flat[2 * t[i + k]], flat[2 * t[i + k] + 1]],
        ]);
      }
    }
    if (s.su > 0) parts = [for (final p in parts) ..._slice(p, 0, s.su)];
    if (s.sv > 0) parts = [for (final p in parts) ..._slice(p, 1, s.sv)];
    final before = mesh.triangles.length;
    for (final p in parts) {
      final q = [for (var k = 0; k < p.length; k += 2) tf(s.at(p[k], p[k + 1]))];
      if (simple) {
        for (final i in triangulate([p])) {
          mesh.triangles.add(q[i]);
        }
      } else {
        for (var k = 1; k + 1 < q.length; k++) {
          mesh.triangles.addAll([q[0], q[k], q[k + 1]]);
        }
      }
    }
    return mesh.triangles.length > before;
  }

  /// Çokgeni eksen ızgarasıyla şeritlere böler.
  static List<List<double>> _slice(List<double> p, int axis, double step) {
    var lo = double.infinity, hi = double.negativeInfinity;
    for (var k = axis; k < p.length; k += 2) {
      lo = math.min(lo, p[k]);
      hi = math.max(hi, p[k]);
    }
    final out = <List<double>>[];
    var rest = p;
    for (var g = (lo / step).floor() + 1; g * step < hi - 1e-9 && rest.length >= 6; g++) {
      final c = g * step;
      final a = <double>[], b = <double>[];
      for (var k = 0; k < rest.length; k += 2) {
        final j = (k + 2) % rest.length;
        final x = rest[k + axis], y = rest[j + axis];
        if (x <= c) a.addAll([rest[k], rest[k + 1]]);
        if (x >= c) b.addAll([rest[k], rest[k + 1]]);
        if ((x < c && y > c) || (x > c && y < c)) {
          final f = (c - x) / (y - x);
          final q = [rest[k] + f * (rest[j] - rest[k]), rest[k + 1] + f * (rest[j + 1] - rest[k + 1])];
          a.addAll(q);
          b.addAll(q);
        }
      }
      if (a.length >= 6) out.add(a);
      rest = b;
    }
    if (rest.length >= 6) out.add(rest);
    return out;
  }
}

/// B-spline / NURBS eğrisini örnekler (de Boor).
List<V3> sampleBSpline(int deg, List<double> knots, List<V3> ctrl, List<double> w) {
  final nc = ctrl.length;
  final t0 = knots[deg], t1 = knots[nc];
  final seg = math.min(400, math.max(8, (nc - deg) * 8));
  final out = <V3>[];
  for (var s = 0; s <= seg; s++) {
    final t = s == seg ? t1 : t0 + (t1 - t0) * s / seg;
    var span = deg;
    while (span < nc - 1 && t >= knots[span + 1]) {
      span++;
    }
    final d = [for (var j = 0; j <= deg; j++) ctrl[span - deg + j] * w[span - deg + j]];
    final dw = [for (var j = 0; j <= deg; j++) w[span - deg + j]];
    for (var r = 1; r <= deg; r++) {
      for (var j = deg; j >= r; j--) {
        final i = span - deg + j;
        final den = knots[i + deg - r + 1] - knots[i];
        final a = den == 0 ? 0.0 : (t - knots[i]) / den;
        d[j] = d[j - 1] * (1 - a) + d[j] * a;
        dw[j] = (1 - a) * dw[j - 1] + a * dw[j];
      }
    }
    out.add(d[deg] * (1 / dw[deg]));
  }
  return out;
}
