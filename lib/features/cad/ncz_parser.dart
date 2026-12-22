/// NetCAD çizim (.ncz / .nca) okuyucu.
///
/// NetCAD'in ikili biçimi belgelenmemiştir. Bu okuyucu, açık kaynak
/// cad2geo projesinin (Yusuf Eminoğlu, GPL-2.0-or-later,
/// https://gitlab.com/geophilo1/cad2geo) "NCZ Engine v2" tersine mühendislik
/// çalışmasının Dart'a uyarlamasıdır: bloklar taranır, katman tablosu ve
/// renkler okunur, geometri kayıtları (nokta, çizgi, çember, yay, yazı,
/// sembol, çoklu çizgi, kutu, pafta, üçgen, blok, akıllı nesne) çözülür.
///
/// Koordinatlar dosyada önce kuzey (X), sonra doğu (Y) olarak durur;
/// burada [CadDrawing] düzenine (x = doğu, y = kuzey) çevrilir.
library;

import 'dart:math' as math;
import 'dart:typed_data';

import 'dxf_parser.dart';

const _coordLimit = 100000000.0;
const _rad2deg = 180 / math.pi;

const _geometryKinds = {21, 22};
const _containerKinds = {0, 5, 14, 48, 108, 111, 132, 150, 180};
const _gisShift = 28;

/// Dosya NetCAD çizimine benziyor mu? (Katman tablosu ya da sürüm bloğu
/// içeren geçerli bir blok dizisi.)
bool looksLikeNcz(Uint8List b) {
  if (b.length < 32) return false;
  final c = _Cur(b);
  var blocks = 0;
  for (final blk in _scanBlocks(c)) {
    if (blk.kind == 6 || blk.kind == 25 || _geometryKinds.contains(blk.kind)) return true;
    if (++blocks > 64) break;
  }
  return false;
}

CadDrawing parseNcz(Uint8List bytes) {
  final c = _Cur(bytes);
  final meta = _Meta();
  final records = <(int base, int size, int shift)>[];

  for (final blk in _scanBlocks(c)) {
    if (_geometryKinds.contains(blk.kind) && blk.size >= 7) {
      records.add((blk.offset, blk.size, blk.kind == 22 ? _gisShift : 0));
    } else if (_containerKinds.contains(blk.kind)) {
      for (final inner in _scanEmbedded(c, blk)) {
        records.add((inner.offset, inner.size, inner.kind == 22 ? _gisShift : 0));
      }
    } else {
      meta.apply(c, blk);
    }
  }

  final layers = <String, CadLayer>{};
  final shapes = <CadShape>[];
  final texts = <CadText>[];
  final marks = <CadMark>[];
  var hasSmart = false;
  final pending = <_Ent>[];

  for (final (base, size, shift) in records) {
    if (base + 7 >= c.size) continue;
    final r = _Rec(c, base, size, shift);
    final e = _decode(r);
    if (e == null) continue;
    if (e.kind == 'SmartObject') hasSmart = true;
    pending.add(e);
  }

  for (final e in pending) {
    // Akıllı nesnelerle birlikte gelen 0 katmanındaki "S0" sembolleri artıktır.
    if (hasSmart && e.kind == 'Symbol' && e.layerCode == 0 && e.label == 'S0') continue;
    var name = meta.layerName(e.layerCode);
    if (name.isEmpty) name = 'KATMAN_${e.layerCode}';
    final layerColor = meta.resolveColor(e.layerCode, 0) ?? 0xFFFFFFFF;
    final layer = layers.putIfAbsent(name, () => CadLayer(name, color: _visible(layerColor)));
    layer.count++;
    final color = _visible(meta.resolveColor(e.layerCode, e.colorCode) ?? layerColor);
    final pts = e.pts;

    switch (e.kind) {
      case 'Point':
        marks.add(CadMark(name, pts[0], pts[1], e.name));
        shapes.add(CadShape(name, color, _cross(pts[0], pts[1], 0.3), type: 'POINT'));
      case 'Symbol':
        marks.add(CadMark(name, pts[0], pts[1], ''));
        final r = math.min(math.max(e.height, 0.2), 5.0) / 2;
        shapes.add(CadShape(name, color, _circle(pts[0], pts[1], r, 0, 2 * math.pi), closed: true, type: 'SYMBOL'));
      case 'Block':
        marks.add(CadMark(name, pts[0], pts[1], '', block: e.label));
        shapes.add(CadShape(name, color, _cross(pts[0], pts[1], 0.5), type: 'BLOCK'));
      case 'Circle':
        if (e.radius > 0) {
          shapes.add(
            CadShape(name, color, _circle(pts[0], pts[1], e.radius, 0, 2 * math.pi), closed: true, type: 'CIRCLE'),
          );
        }
      case 'Arc':
        if (e.radius > 0) shapes.add(CadShape(name, color, _arc(pts[0], pts[1], e.radius, e.a0, e.a1), type: 'ARC'));
      case 'Text':
        texts.add(CadText(name, color, pts[0], pts[1], e.height, e.rotation, e.label, align: 7));
      default:
        if (pts.length >= 4) {
          shapes.add(CadShape(name, color, Float64List.fromList(pts), closed: e.closed, type: e.kind.toUpperCase()));
        }
    }
  }

  final d = CadDrawing(
    version: meta.version.isEmpty ? 'NetCAD' : 'NetCAD ${meta.version}',
    layers: layers,
    shapes: shapes,
    texts: texts,
    marks: marks,
    crsHint: meta.crs,
  );
  d.computeBounds();
  if (d.isEmpty) throw DxfException('NetCAD çiziminde gösterilebilir öğe bulunamadı.');
  return d;
}

/// Koyu harita altlığında kaybolmasın: saf siyah beyaz gösterilir (CAD'deki gibi).
int _visible(int argb) => (argb & 0xFFFFFF) == 0 ? 0xFFFFFFFF : argb;

Float64List _cross(double x, double y, double r) =>
    Float64List.fromList([x - r, y, x + r, y, x, y, x, y - r, x, y + r]);

Float64List _circle(double cx, double cy, double r, double a0, double a1) {
  final seg = r < 1 ? 16 : (r < 10 ? 32 : 64);
  final out = Float64List((seg + 1) * 2);
  for (var k = 0; k <= seg; k++) {
    final a = a0 + (a1 - a0) * k / seg;
    out[2 * k] = cx + r * math.cos(a);
    out[2 * k + 1] = cy + r * math.sin(a);
  }
  return out;
}

/// NetCAD yayı: açılar saklanan (kuzey, doğu) düzleminde, kuzeyden doğuya
/// doğru ölçülür (jeodezik yön). Radyan görünmüyorsa grad kabul edilir.
Float64List _arc(double cx, double cy, double r, double s, double e) {
  final rad = s.abs() <= 2 * math.pi + 0.01 && e.abs() <= 2 * math.pi + 0.01;
  final k = rad ? 1.0 : math.pi / 200;
  var a0 = s * k, a1 = e * k;
  while (a1 <= a0) {
    a1 += 2 * math.pi;
  }
  final sweep = a1 - a0;
  final seg = math.max(4, ((r < 10 ? 32 : 64) * sweep / (2 * math.pi)).ceil());
  final out = Float64List((seg + 1) * 2);
  for (var i = 0; i <= seg; i++) {
    final a = a0 + sweep * i / seg;
    out[2 * i] = cx + r * math.sin(a); // doğu
    out[2 * i + 1] = cy + r * math.cos(a); // kuzey
  }
  return out;
}

// ---------------------------------------------------------------- okuma

class _Cur {
  _Cur(this.b) : size = b.length, bd = ByteData.sublistView(b);
  final Uint8List b;
  final ByteData bd;
  final int size;

  int u8(int o) => o >= 0 && o < size ? b[o] : 0;
  int u16(int o) => o >= 0 && o + 2 <= size ? bd.getUint16(o, Endian.little) : 0;
  int u32(int o) => o >= 0 && o + 4 <= size ? bd.getUint32(o, Endian.little) : 0;
  double f32(int o) => o >= 0 && o + 4 <= size ? bd.getFloat32(o, Endian.little) : 0.0;
  double f64(int o) => o >= 0 && o + 8 <= size ? bd.getFloat64(o, Endian.little) : 0.0;

  /// Windows-1254 (Türkçe) metin, sondaki NUL'lar atılır.
  String text(int o, int len) {
    if (len <= 0 || o < 0 || o >= size) return '';
    final end = math.min(o + len, size);
    var s = decodeCp1254(b.sublist(o, end));
    final z = s.indexOf('\u0000');
    if (z >= 0) s = s.substring(0, z);
    return s;
  }

  String lengthPrefixed(int lenAt, int textAt, {int max = 240}) {
    if (lenAt < 0 || lenAt >= size || textAt < 0 || textAt >= size) return '';
    final n = b[lenAt];
    if (n <= 0 || n > max || textAt + n > size) return '';
    return text(textAt, n).trim();
  }

  double? positiveF32(int o, [double upper = 100000]) {
    if (o < 0 || o + 4 > size) return null;
    final v = f32(o);
    if (!v.isFinite || v <= 0 || v > upper) return null;
    return v;
  }
}

class _Blk {
  const _Blk(this.kind, this.offset, this.size);
  final int kind, offset;

  /// Kapsayıcı kuralı: toplam bayt - 1.
  final int size;
  int get end => offset + size + 1;
}

Iterable<_Blk> _scanBlocks(_Cur c) sync* {
  var p = 0;
  final limit = c.size;
  while (p + 5 < limit) {
    final size = c.u32(p + 1) + 4;
    if (p + size + 1 > limit) {
      p++;
      continue;
    }
    yield _Blk(c.u8(p), p, size);
    p += size + 1;
  }
}

Iterable<_Blk> _scanEmbedded(_Cur c, _Blk box) sync* {
  var p = box.offset + 5;
  final end = box.end;
  while (p + 6 < end) {
    if (!_geometryKinds.contains(c.u8(p)) || c.u8(p + 5) != c.u8(p + 6)) {
      p++;
      continue;
    }
    final inner = c.u32(p + 1) + 4;
    if (inner < 7 || p + inner + 1 > end) {
      p++;
      continue;
    }
    yield _Blk(c.u8(p), p, inner);
    p += inner + 1;
  }
}

class _Meta {
  final layerNames = <String>[];
  final layerColors = <int>[];
  String version = '';

  /// MPROJ kaydından koordinat sistemi ("itrf96Tm3:33" biçiminde).
  String? crs;

  String layerName(int code) {
    for (final i in [code, code - 1]) {
      if (i >= 0 && i < layerNames.length) return layerNames[i];
    }
    return '';
  }

  int? layerColor(int code) {
    for (final i in [code, code - 1]) {
      if (i >= 0 && i < layerColors.length) return _normalize(layerColors[i]);
    }
    return null;
  }

  /// NetCAD'in iki ayrılmış kalem rengi (1 kırmızı, 255 mavi) katman
  /// renginden önce gelir; diğer sıfırdan farklı kodlar bilinmiyor.
  int? resolveColor(int layer, int code) {
    if (code == 1) return _argb(0, 0, 255);
    if (code == 255) return _argb(255, 0, 0);
    if (code != 0) return null;
    return layerColor(layer);
  }

  void apply(_Cur c, _Blk blk) {
    final base = blk.offset;
    switch (blk.kind) {
      case 25:
        if (version.isEmpty) version = c.text(base + 6, c.u8(base + 5)).trim();
      case 6:
        if (base + 17 >= c.size) return;
        final count = c.u16(base + 16);
        for (var i = 0; i < count; i++) {
          final item = base + 18 + i * 29;
          if (item + 29 > c.size) break;
          final name = c.text(item + 5, c.u8(item + 4));
          if (name.trim().isNotEmpty) layerNames.add(name);
        }
      case 28:
        final name = c.text(base + 6, c.u8(base + 5));
        if (name == 'MPROJ' && base + 21 < c.size) {
          crs = nczProjection(c.u8(base + 16), c.u8(base + 17), c.u8(base + 21));
        }
        if (name == 'LEX.ST2' && base + 20 < c.size) {
          final count = c.u8(base + 20);
          for (var i = 0; i < count; i++) {
            final item = base + 23 + i * 256 + 56;
            if (item + 2 >= c.size) break;
            layerColors.add(_argb(c.u8(item), c.u8(item + 1), c.u8(item + 2)));
          }
        }
    }
  }
}

/// NetCAD MPROJ: projeksiyon (1 coğrafi, 2 = 6°, 3 = 3°), datum (0 WGS84,
/// 1 ITRF, 4 ED50, 254 ED50-HGK) ve dilim (orta meridyen ya da UTM dilimi).
/// Dilim tanınmazsa yalnız sistem yazılır ("ed50Tm3").
String? nczProjection(int proj, int datum, int zone) {
  final ed50 = datum == 4 || datum == 254;
  switch (proj) {
    case 1:
      return 'geographic:0';
    case 2:
      final sys = ed50 ? 'utmEd50' : 'utmWgs84';
      if (zone >= 35 && zone <= 38) return '$sys:$zone';
      if (const [27, 33, 39, 45].contains(zone)) return '$sys:${(zone + 183) ~/ 6}';
      return sys;
    case 3:
      final sys = ed50 ? 'ed50Tm3' : 'itrf96Tm3';
      if (zone >= 27 && zone <= 45 && zone % 3 == 0) return '$sys:$zone';
      return sys;
  }
  return null;
}

int _argb(int r, int g, int b) => 0xFF000000 | (r << 16) | (g << 8) | b;

int _normalize(int argb) {
  final r = (argb >> 16) & 0xFF, g = (argb >> 8) & 0xFF, b = argb & 0xFF;
  return r == 0 && g == 0 && b <= 1 ? _argb(0, 0, 0) : argb;
}

// ---------------------------------------------------------------- kayıtlar

class _Rec {
  _Rec(this.c, this.base, this.size, this.shift);
  final _Cur c;
  final int base, size, shift;
  int get type => c.u8(base + 6);
  int get layer => c.u8(base + 7);
  int get colorCode => c.u8(base + 37);
  int get end => base + size + 1;
  int get shifted => base + shift;
}

class _Ent {
  _Ent(this.kind, this.r, this.pts);
  final String kind;
  final _Rec r;

  /// x (doğu), y (kuzey) sıralı.
  final List<double> pts;
  int get layerCode => r.layer;
  int get colorCode => r.colorCode;
  String name = '';
  String label = '';
  double height = 0, rotation = 0, radius = 0, a0 = 0, a1 = 0;
  bool closed = false;
}

bool _ok(double a, double b) => a.isFinite && b.isFinite && a.abs() <= _coordLimit && b.abs() <= _coordLimit;
double _fin(double v) => v.isFinite ? v : 0;

/// Saklanan (kuzey, doğu) → [doğu, kuzey].
List<double> _pt(double first, double second) => [second, first];

_Ent? _decode(_Rec r) {
  switch (r.type) {
    case 1:
      return _point(r);
    case 2:
      return _line(r);
    case 3:
      return _circleRec(r);
    case 4:
      return _arcRec(r);
    case 5:
      return _text(r);
    case 6:
      return _symbol(r);
    case 7:
      return _polyline(r);
    case 9:
      return _compressed(r);
    case 10:
      return _box(r);
    case 11:
      return _mapSheet(r);
    case 12:
      return _triangle(r);
    case 13:
      return _blockRef(r);
    case 15:
      return _smart(r);
  }
  return null;
}

(double, double) _first(_Rec r) => (r.c.f64(r.base + 8), r.c.f64(r.base + 16));

_Ent? _point(_Rec r) {
  final (a, b) = _first(r);
  if (!_ok(a, b)) return null;
  final n = r.shifted + 86;
  return _Ent('Point', r, _pt(a, b))..name = r.c.text(n + 1, r.c.u8(n)).trim();
}

_Ent? _line(_Rec r) {
  final (a, b) = _first(r);
  final tail = r.base + r.size;
  final a2 = r.c.f64(tail - 19), b2 = r.c.f64(tail - 11);
  if (!_ok(a, b) || !_ok(a2, b2)) return null;
  return _Ent('Line', r, [..._pt(a, b), ..._pt(a2, b2)]);
}

_Ent? _circleRec(_Rec r) {
  final (a, b) = _first(r);
  if (!_ok(a, b)) return null;
  final dia = (r.c.f64(r.base + 50) - r.c.f64(r.base + 66)).abs();
  return _Ent('Circle', r, _pt(a, b))..radius = _fin(dia / 2);
}

_Ent? _arcRec(_Rec r) {
  final (a, b) = _first(r);
  if (!_ok(a, b)) return null;
  final s = r.shifted;
  return _Ent('Arc', r, _pt(a, b))
    ..radius = _fin(r.c.f64(s + 86))
    ..a0 = _fin(r.c.f64(s + 104))
    ..a1 = _fin(r.c.f64(s + 112));
}

String _textPayload(_Rec r) {
  final s = r.shifted;
  for (final (l, t) in [(s + 97, s + 98), (s + 86, s + 87), (r.base + 97, r.base + 98), (r.base + 86, r.base + 87)]) {
    final v = r.c.lengthPrefixed(l, t);
    if (v.isNotEmpty) return v;
  }
  return '';
}

_Ent? _text(_Rec r) {
  final (a, b) = _first(r);
  if (!_ok(a, b)) return null;
  final txt = _textPayload(r);
  if (txt.isEmpty) return null;
  final s = r.shifted;
  final h = r.c.positiveF32(s + 86) ?? r.c.positiveF32(r.base + 86);
  if (h == null) return null;
  return _Ent('Text', r, _pt(a, b))
    ..label = txt
    ..height = h
    ..rotation = (_fin(r.c.f32(s + 90) * _rad2deg)) % 360;
}

_Ent? _symbol(_Rec r) {
  final (a, b) = _first(r);
  if (!_ok(a, b)) return null;
  final s = r.shifted;
  var codeAt = s + 94;
  if (codeAt < r.base || codeAt >= r.c.size) codeAt = r.base + 94;
  final size = r.c.positiveF32(s + 86) ?? r.c.positiveF32(r.base + 86) ?? 5.0;
  return _Ent('Symbol', r, _pt(a, b))
    ..label = 'S${r.c.u8(codeAt)}'
    ..height = size
    ..rotation = (_fin(r.c.f32(s + 90) * _rad2deg)) % 360;
}

bool _eq(List<double> p, int i, int j) =>
    (p[2 * i] - p[2 * j]).abs() < 0.001 && (p[2 * i + 1] - p[2 * j + 1]).abs() < 0.001;

double _d(List<double> p, int i, int j) {
  final dx = p[2 * i] - p[2 * j], dy = p[2 * i + 1] - p[2 * j + 1];
  return math.sqrt(dx * dx + dy * dy);
}

bool _ringClosed(List<double> p) {
  final n = p.length ~/ 2;
  if (n < 4) return false;
  if (_eq(p, 0, n - 1)) return true;
  if (n < 5) return false;
  final ref = math.min(_d(p, 0, 1), _d(p, n - 2, n - 1));
  if (ref <= 0.001) return false;
  return _d(p, 0, n - 1) <= math.max(ref * 0.2, 0.05);
}

_Ent? _polyline(_Rec r) {
  final s = r.shifted;
  final label = r.c.text(s + 87, r.c.u8(s + 86)).trim();
  final count = (r.size + 1 - 113 - r.shift) ~/ 24;
  if (count < 2) return null;
  final pts = <double>[];
  for (var i = 0; i < count; i++) {
    final v = s + 113 + i * 24;
    if (v + 24 > r.c.size) break;
    final a = r.c.f64(v), b = r.c.f64(v + 8);
    if (!a.isFinite || !b.isFinite) continue;
    pts.addAll(_pt(a, b));
  }
  if (pts.length < 4) return null;
  final closed = _ringClosed(pts);
  if (closed && !_eq(pts, 0, pts.length ~/ 2 - 1)) pts.addAll([pts[0], pts[1]]);
  return _Ent(closed ? 'Polygon' : 'Polyline', r, pts)
    ..label = label
    ..closed = closed;
}

_Ent? _compressed(_Rec r) {
  final oa = r.c.f64(r.base + 8), ob = r.c.f64(r.base + 16);
  if (!_ok(oa, ob)) return null;
  final start = r.shifted + 122;
  if (start + 8 > r.end) return null;
  final pts = <double>[];
  var bad = 0;
  for (var p = start; p < r.end - 7; p += 18) {
    final da = r.c.f32(p), db = r.c.f32(p + 4);
    if (!da.isFinite || !db.isFinite) {
      bad++;
      if (pts.isNotEmpty && bad >= 4) break;
      continue;
    }
    final a = oa + da, b = ob + db;
    if (!_ok(a, b)) {
      bad++;
      if (pts.isNotEmpty && bad >= 4) break;
      continue;
    }
    bad = 0;
    final x = b, y = a;
    final dup = pts.isNotEmpty && (pts[pts.length - 2] - x).abs() < 0.0001 && (pts[pts.length - 1] - y).abs() < 0.0001;
    if (dup) continue;
    pts.addAll([x, y]);
  }
  if (pts.length < 4) return null;
  return _Ent('Polyline', r, pts);
}

/// Saklanan düzlemde köşe halkası → [doğu, kuzey] dizisi.
List<double> _ring(double a0, double b0, double w, double h, (double, double) bottom, (double, double) side) {
  final p0 = (a0, b0);
  final p1 = (p0.$1 + bottom.$1 * w, p0.$2 + bottom.$2 * w);
  final p2 = (p1.$1 + side.$1 * h, p1.$2 + side.$2 * h);
  final p3 = (p0.$1 + side.$1 * h, p0.$2 + side.$2 * h);
  return [
    for (final q in [p0, p1, p2, p3, p0]) ..._pt(q.$1, q.$2),
  ];
}

_Ent? _box(_Rec r) {
  final a = r.c.f64(r.base + 8), b = r.c.f64(r.base + 16);
  final s = r.shifted;
  final a2 = r.c.f64(s + 104), b2 = r.c.f64(s + 112);
  if (!_ok(a, b) || !_ok(a2, b2)) return null;
  final w = (a2 - a).abs(), h = (b2 - b).abs();
  final rot = (_fin(r.c.f32(s + 120) * _rad2deg)) % 360;
  final t = rot * math.pi / 180;
  return _Ent('Box', r, _ring(a, b, w, h, (math.cos(t), -math.sin(t)), (math.sin(t), math.cos(t))))..closed = true;
}

_Ent? _mapSheet(_Rec r) {
  final a = r.c.f64(r.base + 50), b = r.c.f64(r.base + 58);
  final a2 = r.c.f64(r.base + 66), b2 = r.c.f64(r.base + 74);
  if (!_ok(a, b) || !_ok(a2, b2)) return null;
  final loA = math.min(a, a2), hiA = math.max(a, a2), loB = math.min(b, b2), hiB = math.max(b, b2);
  if (hiA - loA < 0.001 || hiB - loB < 0.001) return null;
  return _Ent('MapSheet', r, [..._pt(loA, loB), ..._pt(hiA, loB), ..._pt(hiA, hiB), ..._pt(loA, hiB), ..._pt(loA, loB)])
    ..closed = true;
}

_Ent? _triangle(_Rec r) {
  List<double>? v(int fa, int fb) {
    if (r.base + fa + 8 > r.c.size || r.base + fb + 8 > r.c.size) return null;
    final a = r.c.f64(r.base + fa), b = r.c.f64(r.base + fb);
    return _ok(a, b) ? _pt(a, b) : null;
  }

  final p = v(8, 16), q = v(86, 94), s = v(106, 114);
  if (p == null || q == null || s == null) return null;
  final area = ((q[0] - p[0]) * (s[1] - p[1]) - (q[1] - p[1]) * (s[0] - p[0])).abs();
  if (area <= 0.0001) return null;
  return _Ent('Triangle', r, [...p, ...q, ...s, ...p])..closed = true;
}

String _printablePrefixed(_Cur c, int start, int end) {
  final bounded = math.min(end, c.size);
  for (var i = math.max(0, start); i < math.max(0, bounded - 2); i++) {
    final n = c.u8(i);
    if (n <= 0 || n > 64 || i + 1 + n > bounded) continue;
    final v = c.text(i + 1, n).trim();
    if (v.isNotEmpty && v.codeUnits.every((u) => u >= 32 || u == 9)) return v;
  }
  return '';
}

_Ent? _blockRef(_Rec r) {
  final (a, b) = _first(r);
  if (!_ok(a, b)) return null;
  final s = r.shifted;
  return _Ent('Block', r, _pt(a, b))
    ..label = _printablePrefixed(r.c, s + 86, r.end)
    ..rotation = (_fin(r.c.f32(s + 118) * _rad2deg)) % 360;
}

_Ent? _smart(_Rec r) {
  final a = r.c.f64(r.base + 8), b = r.c.f64(r.base + 16);
  if (!_ok(a, b)) return null;
  double f(int o) => r.base + o + 8 <= r.c.size ? _fin(r.c.f64(r.base + o)) : 0;
  var w = f(169), h = f(177);
  if (w <= 0 || h <= 0) {
    final a2 = r.c.f64(r.base + 66), b2 = r.c.f64(r.base + 74);
    if (!_ok(a2, b2)) return null;
    w = (a2 - a).abs();
    h = (b2 - b).abs();
  }
  if (w < 0.001 || h < 0.001) return null;
  final g = r.c.f32(r.base + 82);
  final rot = g.isFinite ? (g * 0.9) % 360 : 0.0;
  final t = rot * math.pi / 180;
  return _Ent('SmartObject', r, _ring(a, b, w, h, (math.sin(t), math.cos(t)), (math.cos(t), -math.sin(t))))
    ..closed = true;
}
