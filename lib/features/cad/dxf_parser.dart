/// DXF okuyucu (ASCII DXF, R12 … R2018).
///
/// Çizimi harita için sadeleştirir: her öğe çizim koordinatında bir çoklu
/// çizgiye (yay, daire, elips, spline, bulge'lu polyline parçalara bölünür),
/// yazıya ya da işaret noktasına (blok/POINT) dönüşür. Bloklar (INSERT) açılır,
/// katman renkleri ve açık/kapalı durumları okunur. Saf Dart'tır; büyük
/// dosyalar ayrı isolate'te okunur.
library;

import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'aci_colors.dart';

/// Çizimdeki bir katman.
class CadLayer {
  CadLayer(this.name, {this.color = 0xFFFFFFFF, this.off = false});
  final String name;
  int color;

  /// CAD'de kapalı/dondurulmuş katman (haritada başlangıçta gizli).
  bool off;
  int count = 0;
}

/// Çoklu çizgi (çizim koordinatı, x/y sıralı).
class CadShape {
  CadShape(this.layer, this.color, this.pts, {this.closed = false, this.type = ''});
  final String layer;
  final int color;
  final Float64List pts;
  final bool closed;

  /// Kaynak DXF öğesi (LINE, LWPOLYLINE, CIRCLE…).
  final String type;

  int get length => pts.length ~/ 2;
}

class CadText {
  CadText(this.layer, this.color, this.x, this.y, this.height, this.rotation, this.text, {this.align = 0});
  final String layer;
  final int color;
  final double x, y, height;

  /// Derece, saat yönü tersine (CAD).
  final double rotation;
  final String text;

  /// Hizalama: 0 sol-alt, 1 orta, 2 sağ … ([textAnchor]).
  final int align;
}

/// Blok ekleme veya POINT: "en yakın" aramasında kullanılan işaretler.
class CadMark {
  CadMark(this.layer, this.x, this.y, this.name, {this.block = ''});
  final String layer;
  final double x, y;
  String name;
  final String block;
}

class CadDrawing {
  CadDrawing({
    required this.version,
    required this.layers,
    required this.shapes,
    required this.texts,
    required this.marks,
    this.crsHint,
  });
  final String version;

  /// Dosyanın bildirdiği koordinat sistemi ([CrsChoice.encode] biçiminde),
  /// ör. NCZ'nin projeksiyon kaydı.
  final String? crsHint;
  final Map<String, CadLayer> layers;
  final List<CadShape> shapes;
  final List<CadText> texts;
  final List<CadMark> marks;

  /// Çizimde 3B yüzey, katı ya da kalınlıklı (yükseltilmiş) öğe var mı?
  /// 3B görünüm bunları gösterir; harita yalnız izdüşümü kullanır.
  bool has3d = false;

  /// Çizim sınırları (öğelerden hesaplanır; $EXTMIN/$EXTMAX'e güvenilmez).
  double minX = double.infinity, minY = double.infinity;
  double maxX = double.negativeInfinity, maxY = double.negativeInfinity;
  bool get isEmpty => minX > maxX;

  void _ext(double x, double y) {
    if (!x.isFinite || !y.isFinite) return;
    if (x < minX) minX = x;
    if (x > maxX) maxX = x;
    if (y < minY) minY = y;
    if (y > maxY) maxY = y;
  }

  void computeBounds() {
    for (final s in shapes) {
      for (var i = 0; i < s.pts.length; i += 2) {
        _ext(s.pts[i], s.pts[i + 1]);
      }
    }
    for (final t in texts) {
      _ext(t.x, t.y);
    }
    for (final m in marks) {
      _ext(m.x, m.y);
    }
  }
}

class DxfException implements Exception {
  DxfException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Bayt dizisinden DXF okur. Kod sayfası: R2007+ UTF-8, öncesi
/// $DWGCODEPAGE (Türkçe çizimlerde ANSI_1254).
CadDrawing parseDxfBytes(Uint8List bytes) {
  if (isSahaDwgStream(bytes)) return parseSahaDwgStream(bytes);
  if (bytes.length > 22 && ascii.decode(bytes.sublist(0, 18), allowInvalid: true) == 'AutoCAD Binary DXF') {
    throw DxfException('İkili (binary) DXF desteklenmiyor. CAD programında ASCII DXF olarak kaydedin.');
  }
  return parseDxf(decodeDxfText(bytes));
}

String decodeDxfText(Uint8List bytes) {
  final head = latin1.decode(bytes.length > 65536 ? bytes.sublist(0, 65536) : bytes);
  final ver = RegExp(r'\$ACADVER\s*\r?\n\s*1\s*\r?\n\s*(AC\d{4})').firstMatch(head)?.group(1) ?? '';
  final cp = RegExp(r'\$DWGCODEPAGE\s*\r?\n\s*3\s*\r?\n\s*(\S+)').firstMatch(head)?.group(1)?.toUpperCase() ?? '';
  final verNum = int.tryParse(ver.length == 6 ? ver.substring(2) : '') ?? 0;
  if (verNum >= 1021) return utf8.decode(bytes, allowMalformed: true);
  // Eski sürüm: önce UTF-8 dene (bazı programlar öyle yazar), olmazsa 1254/1252.
  try {
    return utf8.decode(bytes);
  } on FormatException {
    return cp.contains('1252') ? latin1.decode(bytes) : decodeCp1254(bytes);
  }
}

String decodeCp1254(List<int> bytes) {
  final sb = StringBuffer();
  for (final b in bytes) {
    if (b < 0x80) {
      sb.writeCharCode(b);
    } else {
      sb.writeCharCode(_cp1254[b - 0x80]);
    }
  }
  return sb.toString();
}

// Windows-1254 0x80..0xFF.
const _cp1254 = <int>[
  0x20AC,
  0x81,
  0x201A,
  0x0192,
  0x201E,
  0x2026,
  0x2020,
  0x2021,
  0x02C6,
  0x2030,
  0x0160,
  0x2039,
  0x0152,
  0x8D,
  0x8E,
  0x8F, //
  0x90,
  0x2018,
  0x2019,
  0x201C,
  0x201D,
  0x2022,
  0x2013,
  0x2014,
  0x02DC,
  0x2122,
  0x0161,
  0x203A,
  0x0153,
  0x9D,
  0x9E,
  0x0178,
  0xA0,
  0xA1,
  0xA2,
  0xA3,
  0xA4,
  0xA5,
  0xA6,
  0xA7,
  0xA8,
  0xA9,
  0xAA,
  0xAB,
  0xAC,
  0xAD,
  0xAE,
  0xAF,
  0xB0,
  0xB1,
  0xB2,
  0xB3,
  0xB4,
  0xB5,
  0xB6,
  0xB7,
  0xB8,
  0xB9,
  0xBA,
  0xBB,
  0xBC,
  0xBD,
  0xBE,
  0xBF,
  0xC0,
  0xC1,
  0xC2,
  0xC3,
  0xC4,
  0xC5,
  0xC6,
  0xC7,
  0xC8,
  0xC9,
  0xCA,
  0xCB,
  0xCC,
  0xCD,
  0xCE,
  0xCF,
  0x011E,
  0xD1,
  0xD2,
  0xD3,
  0xD4,
  0xD5,
  0xD6,
  0xD7,
  0xD8,
  0xD9,
  0xDA,
  0xDB,
  0xDC,
  0x0130,
  0x015E,
  0xDF,
  0xE0,
  0xE1,
  0xE2,
  0xE3,
  0xE4,
  0xE5,
  0xE6,
  0xE7,
  0xE8,
  0xE9,
  0xEA,
  0xEB,
  0xEC,
  0xED,
  0xEE,
  0xEF,
  0x011F,
  0xF1,
  0xF2,
  0xF3,
  0xF4,
  0xF5,
  0xF6,
  0xF7,
  0xF8,
  0xF9,
  0xFA,
  0xFB,
  0xFC,
  0x0131,
  0x015F,
  0xFF,
];

/// Bir DXF öğesi: grup kodu / değer çiftleri.
class _Ent {
  _Ent(this.type);
  final String type;
  final codes = <int>[];

  /// Metin DXF'te String; doğrudan DWG okuyucusunda double/int/String.
  final vals = <Object>[];

  void add(int c, Object v) {
    codes.add(c);
    vals.add(v);
  }

  String? str(int c) {
    final i = codes.indexOf(c);
    if (i < 0) return null;
    final v = vals[i];
    return v is String ? v : '$v';
  }

  double num(int c, [double def = 0]) {
    final i = codes.indexOf(c);
    return i < 0 ? def : _dbl(vals[i], def);
  }

  int integer(int c, [int def = 0]) {
    final i = codes.indexOf(c);
    if (i < 0) return def;
    final v = vals[i];
    if (v is int) return v;
    if (v is double) return v.toInt();
    final t = (v as String).trim();
    return int.tryParse(t) ?? double.tryParse(t)?.toInt() ?? def;
  }

  bool has(int c) => codes.contains(c);

  List<_Ent>? children; // POLYLINE → VERTEX, INSERT → ATTRIB
}

class _Block {
  _Block(this.name, this.bx, this.by);
  final String name;
  final double bx, by;
  final ents = <_Ent>[];
}

/// 2B afin dönüşüm: x' = a x + c y + e, y' = b x + d y + f.
class _Tf {
  const _Tf(this.a, this.b, this.c, this.d, this.e, this.f);
  static const identity = _Tf(1, 0, 0, 1, 0, 0);
  final double a, b, c, d, e, f;

  double x(double px, double py) => a * px + c * py + e;
  double y(double px, double py) => b * px + d * py + f;

  /// this ∘ o (önce o, sonra this).
  _Tf mul(_Tf o) => _Tf(
    a * o.a + c * o.b,
    b * o.a + d * o.b,
    a * o.c + c * o.d,
    b * o.c + d * o.d,
    a * o.e + c * o.f + e,
    b * o.e + d * o.f + f,
  );

  double get scale => math.sqrt((a * a + b * b + c * c + d * d) / 2);

  /// Dönüşümün açısı (derece).
  double get angle => math.atan2(b, a) * 180 / math.pi;

  bool get mirrored => a * d - b * c < 0;
}

CadDrawing parseDxf(String text) {
  final (codes, vals) = dxfPairs(text);
  return _parsePairs(codes, vals);
}

/// Dosyanın grup kodu / değer çiftleri (3B sahne okuyucusu da kullanır).
(List<int>, List<Object>) cadPairs(Uint8List bytes) =>
    isSahaDwgStream(bytes) ? sahaDwgPairs(bytes) : dxfPairs(decodeDxfText(bytes));

(List<int>, List<Object>) dxfPairs(String text) {
  final lines = const LineSplitter().convert(text);
  final codes = <int>[];
  final vals = <Object>[];
  final n = lines.length - 1;
  for (var i = 0; i < n; i += 2) {
    final code = int.tryParse(lines[i].trim());
    if (code == null) continue;
    codes.add(code);
    vals.add(lines[i + 1]);
  }
  return (codes, vals);
}

double _dbl(Object v, [double def = 0]) {
  if (v is double) return v;
  if (v is int) return v.toDouble();
  return double.tryParse((v as String).trim()) ?? def;
}

/// Grup kodu / değer çiftlerinden çizim kurar (metin DXF ve doğrudan DWG).
CadDrawing _parsePairs(List<int> codes, List<Object> vals) {
  final layers = <String, CadLayer>{};
  final blocks = <String, _Block>{};
  final entities = <_Ent>[];
  var version = '';

  var i = 0;
  final n = codes.length;
  String? section;
  _Block? curBlock;
  _Ent? cur;
  _Ent? parent; // POLYLINE / INSERT (alt öğe bekleyen)
  String? tableName;
  String sv(int k) => '${vals[k]}'.trim();

  void flush() {
    final e = cur;
    cur = null;
    if (e == null) return;
    switch (section) {
      case 'TABLES':
        if (tableName == 'LAYER' && e.type == 'LAYER') {
          final name = e.str(2) ?? '';
          if (name.isEmpty) return;
          final aci = e.integer(62, 7);
          final color = e.has(420) ? (0xFF000000 | (e.integer(420, 0xFFFFFF) & 0xFFFFFF)) : aciColor(aci.abs());
          final frozen = (e.integer(70) & 1) != 0;
          layers[name] = CadLayer(name, color: color, off: aci < 0 || frozen);
        }
      case 'BLOCKS':
        if (e.type == 'BLOCK') {
          final name = e.str(2) ?? '';
          curBlock = _Block(name, e.num(10), e.num(20));
          blocks[name] = curBlock!;
        } else if (e.type == 'ENDBLK') {
          curBlock = null;
        } else {
          _addEnt(curBlock?.ents, e, parent, (p) => parent = p);
        }
      case 'ENTITIES':
        _addEnt(entities, e, parent, (p) => parent = p);
    }
  }

  while (i < n) {
    final code = codes[i];
    final val = vals[i];
    i++;
    if (code == 0) {
      flush();
      final t = '$val'.trim();
      if (t == 'SECTION') {
        // sonraki çift: 2 / ad
        if (i < n && codes[i] == 2) {
          section = sv(i);
          i++;
        }
        continue;
      }
      if (t == 'ENDSEC') {
        section = null;
        parent = null;
        continue;
      }
      if (t == 'EOF') break;
      if (section == 'TABLES' && t == 'TABLE') {
        if (i < n && codes[i] == 2) {
          tableName = sv(i);
          i++;
        }
        continue;
      }
      if (section == 'TABLES' && t == 'ENDTAB') {
        tableName = null;
        continue;
      }
      cur = _Ent(t);
      continue;
    }
    if (section == 'HEADER') {
      if (code == 9 && '$val'.trim() == r'$ACADVER' && i < n) version = sv(i);
      continue;
    }
    cur?.add(code, val);
  }
  flush();

  final d = CadDrawing(version: version, layers: layers, shapes: [], texts: [], marks: []);
  final b = _Builder(d, blocks);
  for (final e in entities) {
    if (e.integer(67) == 1) continue; // kağıt alanı
    b.entity(e, _Tf.identity, null, 0, null);
  }
  b.finish();
  d.computeBounds();
  if (d.isEmpty) throw DxfException('Çizimde gösterilebilir öğe bulunamadı.');
  return d;
}

/// Doğrudan DWG okuyucusunun (tool/dwg/sahadwg.c) ikili akışı mı?
bool isSahaDwgStream(Uint8List b) => b.length >= 10 && ascii.decode(b.sublist(0, 8), allowInvalid: true) == 'SAHADWG1';

/// sahadwg akışı: "SAHADWG1", sonra (u16 kod, u8 tür, değer)*, 0xFFFF.
CadDrawing parseSahaDwgStream(Uint8List b) {
  final (codes, vals) = sahaDwgPairs(b);
  return _parsePairs(codes, vals);
}

(List<int>, List<Object>) sahaDwgPairs(Uint8List b) {
  final bd = ByteData.sublistView(b);
  final codes = <int>[];
  final vals = <Object>[];
  // Katman/öğe adları binlerce kez tekrarlanır: aynı nesneyi paylaş.
  final interned = <int, String>{};
  var p = 8;
  final n = b.length;
  while (p + 3 <= n) {
    final code = bd.getUint16(p, Endian.little);
    if (code == 0xFFFF) break;
    final kind = b[p + 2];
    p += 3;
    switch (kind) {
      case 1:
        if (p + 8 > n) throw DxfException('DWG okuma çıktısı eksik.');
        vals.add(bd.getFloat64(p, Endian.little));
        p += 8;
      case 2:
        if (p + 4 > n) throw DxfException('DWG okuma çıktısı eksik.');
        vals.add(bd.getInt32(p, Endian.little));
        p += 4;
      case 0:
        if (p + 4 > n) throw DxfException('DWG okuma çıktısı eksik.');
        final len = bd.getUint32(p, Endian.little);
        p += 4;
        if (p + len > n) throw DxfException('DWG okuma çıktısı eksik.');
        String s;
        if (len <= 48) {
          var h = len;
          var ascii7 = true;
          for (var k = p; k < p + len; k++) {
            final c = b[k];
            h = (h * 31 + c) & 0x3FFFFFFF;
            if (c >= 0x80) ascii7 = false;
          }
          final hit = interned[h];
          if (hit != null && hit.length == len && ascii7 && _same(hit, b, p)) {
            s = hit;
          } else {
            s = ascii7 ? String.fromCharCodes(b, p, p + len) : utf8.decode(b.sublist(p, p + len), allowMalformed: true);
            if (ascii7) interned[h] = s;
          }
        } else {
          s = utf8.decode(Uint8List.sublistView(b, p, p + len), allowMalformed: true);
        }
        vals.add(s);
        p += len;
      case 3:
        if (p + 4 > n) throw DxfException('DWG okuma çıktısı eksik.');
        final len = bd.getUint32(p, Endian.little);
        p += 4;
        if (p + len > n) throw DxfException('DWG okuma çıktısı eksik.');
        vals.add(Uint8List.sublistView(b, p, p + len));
        p += len;
      default:
        throw DxfException('DWG okuma çıktısı bozuk.');
    }
    codes.add(code);
  }
  return (codes, vals);
}

bool _same(String s, Uint8List b, int p) {
  for (var k = 0; k < s.length; k++) {
    if (s.codeUnitAt(k) != b[p + k]) return false;
  }
  return true;
}

/// Öğeyi listeye ekler; POLYLINE→VERTEX ve INSERT→ATTRIB bağlarını kurar.
void _addEnt(List<_Ent>? list, _Ent e, _Ent? parent, void Function(_Ent?) setParent) {
  if (list == null) return;
  switch (e.type) {
    case 'VERTEX' || 'ATTRIB':
      parent?.children?.add(e);
      return;
    case 'SEQEND':
      setParent(null);
      return;
  }
  list.add(e);
  if (e.type == 'POLYLINE' || (e.type == 'INSERT' && e.integer(66) == 1)) {
    e.children = [];
    setParent(e);
  } else {
    setParent(null);
  }
}

class _Builder {
  _Builder(this.d, this.blocks);
  final CadDrawing d;
  final Map<String, _Block> blocks;

  // Haritada bir şey çizen öğe türleri: katmandaki öğe sayısı bunlardan.
  static const _drawn = {
    'LINE',
    'LWPOLYLINE',
    'POLYLINE',
    'CIRCLE',
    'ARC',
    'ELLIPSE',
    'SPLINE',
    'SOLID',
    'TRACE', //
    '3DFACE',
    'LEADER',
    'POINT',
    'TEXT',
    'ATTRIB',
    'MTEXT',
    'INSERT',
    'DIMENSION',
  };

  CadLayer _layer(String name, String type) {
    final l = d.layers.putIfAbsent(name, () => CadLayer(name));
    if (_drawn.contains(type)) l.count++;
    return l;
  }

  static bool _is3d(_Ent e) => switch (e.type) {
    '3DSOLID' || 'BODY' || 'MESH' || 'SURFACE' => true,
    'EXTRUDEDSURFACE' || 'LOFTEDSURFACE' || 'REVOLVEDSURFACE' || 'SWEPTSURFACE' || 'PLANESURFACE' => true,
    'POLYLINE' => (e.integer(70) & (16 | 64)) != 0 || e.num(39) != 0,
    '3DFACE' => [30, 31, 32, 33].any((c) => (e.num(c) - e.num(30)).abs() > 1e-6),
    'LINE' || 'LWPOLYLINE' || 'CIRCLE' || 'ARC' || 'SOLID' || 'TRACE' => e.has(39) && e.num(39) != 0,
    _ => false,
  };

  void finish() {
    // Hiç öğesi olmayan katmanları listeden çıkar.
    d.layers.removeWhere((_, l) => l.count == 0);
  }

  /// [inhLayer]/[inhColor]: blok içinde "0" katmanı ve ByBlock renk için.
  void entity(_Ent e, _Tf tf, String? inhLayer, int depth, int? inhColor) {
    if (e.integer(60) == 1) return; // görünmez öğe
    if (!d.has3d) d.has3d = _is3d(e);
    var layerName = e.str(8)?.trim() ?? '0';
    if (inhLayer != null && layerName == '0') layerName = inhLayer;
    final layer = _layer(layerName, e.type);
    final aci = e.integer(62, 256);
    final int color;
    if (e.has(420)) {
      color = 0xFF000000 | (e.integer(420, 0xFFFFFF) & 0xFFFFFF);
    } else if (aci == 0) {
      color = inhColor ?? layer.color;
    } else if (aci == 256 || aci < 0 || aci > 255) {
      color = layer.color;
    } else {
      color = aciColor(aci);
    }

    void shape(List<double> local, {bool closed = false}) {
      if (local.length < 4) return;
      final out = Float64List(local.length);
      for (var k = 0; k < local.length; k += 2) {
        out[k] = tf.x(local[k], local[k + 1]);
        out[k + 1] = tf.y(local[k], local[k + 1]);
      }
      d.shapes.add(CadShape(layerName, color, out, closed: closed, type: e.type));
    }

    switch (e.type) {
      case 'LINE':
        shape([e.num(10), e.num(20), e.num(11), e.num(21)]);
      case 'LWPOLYLINE':
        final pts = <double>[];
        final bulges = <double>[];
        for (var k = 0; k < e.codes.length; k++) {
          final c = e.codes[k];
          if (c == 10) {
            pts.add(_dbl(e.vals[k]));
            bulges.add(0);
          } else if (c == 20) {
            pts.add(_dbl(e.vals[k]));
          } else if (c == 42 && bulges.isNotEmpty) {
            bulges[bulges.length - 1] = _dbl(e.vals[k]);
          }
        }
        final closed = (e.integer(70) & 1) != 0;
        final out = _bulgePolyline(pts, bulges, closed);
        if (e.num(230, 1) < 0) _mirrorX(out); // ters ekstrüzyon (OCS)
        shape(out, closed: closed);
      case 'POLYLINE':
        final flags = e.integer(70);
        final splineFit = (flags & 4) != 0;
        final pts = <double>[];
        final bulges = <double>[];
        for (final v in e.children ?? const <_Ent>[]) {
          final vf = v.integer(70);
          if (splineFit && (vf & 16) != 0) continue; // kontrol noktası
          if ((vf & 128) != 0 && !v.has(10)) continue; // yüz kaydı
          if ((flags & 64) != 0 && (vf & 64) == 0) continue;
          pts
            ..add(v.num(10))
            ..add(v.num(20));
          bulges.add(v.num(42));
        }
        final closed = (flags & 1) != 0;
        shape(_bulgePolyline(pts, bulges, closed), closed: closed);
      case 'CIRCLE':
        final r = e.num(40);
        final pts = _arc(e.num(10), e.num(20), r, 0, 2 * math.pi, tf.scale);
        if (e.num(230, 1) < 0) _mirrorX(pts);
        shape(pts, closed: true);
      case 'ARC':
        final a0 = e.num(50) * math.pi / 180, a1 = e.num(51) * math.pi / 180;
        if (e.num(230, 1) < 0) {
          // Ters ekstrüzyon: x aynalanır.
          final t0 = math.pi - a1, t1 = math.pi - a0;
          final pts = _arc(-e.num(10), e.num(20), e.num(40), t0, _sweep(t0, t1), tf.scale);
          for (var k = 0; k < pts.length; k += 2) {
            pts[k] = -pts[k];
          }
          shape(pts);
        } else {
          shape(_arc(e.num(10), e.num(20), e.num(40), a0, _sweep(a0, a1), tf.scale));
        }
      case 'ELLIPSE':
        final cx = e.num(10), cy = e.num(20), mx = e.num(11), my = e.num(21);
        final ratio = e.num(40, 1);
        final p0 = e.num(41), p1 = e.num(42, 2 * math.pi);
        final sweep = _sweep(p0, p1);
        final full = (sweep - 2 * math.pi).abs() < 1e-6;
        final majR = math.sqrt(mx * mx + my * my);
        final seg = _segments(sweep, majR * tf.scale);
        final pts = <double>[];
        for (var k = 0; k <= seg; k++) {
          final t = p0 + sweep * k / seg;
          final ct = math.cos(t), st = math.sin(t);
          pts
            ..add(cx + mx * ct - my * ratio * st)
            ..add(cy + my * ct + mx * ratio * st);
        }
        shape(pts, closed: full);
      case 'SPLINE':
        shape(_spline(e), closed: (e.integer(70) & 1) != 0);
      case 'SOLID' || 'TRACE' || '3DFACE':
        final p = [e.num(10), e.num(20), e.num(11), e.num(21)];
        final hasFourth = e.has(13);
        final q = hasFourth
            ? [e.num(12), e.num(22), e.num(13), e.num(23)]
            : [e.num(12), e.num(22), e.num(12), e.num(22)];
        // SOLID köşe sırası 1-2-4-3.
        shape(e.type == '3DFACE' ? [...p, ...q] : [...p, q[2], q[3], q[0], q[1]], closed: true);
      case 'LEADER':
        final pts = <double>[];
        for (var k = 0; k < e.codes.length; k++) {
          if (e.codes[k] == 10) pts.add(_dbl(e.vals[k]));
          if (e.codes[k] == 20) pts.add(_dbl(e.vals[k]));
        }
        shape(pts);
      case 'POINT':
        final x = e.num(10), y = e.num(20);
        d.marks.add(CadMark(layerName, tf.x(x, y), tf.y(x, y), ''));
      case 'TEXT' || 'ATTRIB':
        if (e.type == 'ATTRIB' && (e.integer(70) & 1) != 0) return; // görünmez öznitelik
        // ATTRIB'de dikey hizalama DXF'te 74'tedir.
        final h = e.integer(72), v = e.type == 'ATTRIB' && e.has(74) ? e.integer(74) : e.integer(73);
        final aligned = (h != 0 || v != 0) && e.has(11);
        final x = aligned ? e.num(11) : e.num(10);
        final y = aligned ? e.num(21) : e.num(20);
        final txt = cleanText(e.str(1) ?? '');
        if (txt.isEmpty) return;
        // Hizalama → MTEXT ekleme noktası numarası (1..9).
        final hh = h >= 3 ? 1 : h.clamp(0, 2); // aligned/fit/middle → orta
        final vv = h == 4 ? 2 : v; // "middle"
        final row = switch (vv) {
          3 => 0,
          2 => 1,
          _ => 2,
        };
        final align = row * 3 + hh + 1;
        _text(layerName, color, tf, x, y, e.num(40, 1), e.num(50), txt, align);
      case 'MTEXT':
        final sb = StringBuffer();
        for (var k = 0; k < e.codes.length; k++) {
          if (e.codes[k] == 3) sb.write(e.vals[k]);
        }
        sb.write(e.str(1) ?? '');
        final txt = cleanMText(sb.toString());
        if (txt.isEmpty) return;
        var rot = e.num(50);
        if (e.has(11)) rot = math.atan2(e.num(21), e.num(11)) * 180 / math.pi;
        _text(layerName, color, tf, e.num(10), e.num(20), e.num(40, 1), rot, txt, e.integer(71, 1));
      case 'INSERT' || 'DIMENSION':
        if (depth > 8) return;
        final name = e.str(2) ?? '';
        final blk = blocks[name];
        if (e.type == 'DIMENSION') {
          if (blk != null) {
            for (final c in blk.ents) {
              entity(c, tf, layerName, depth + 1, color);
            }
          }
          return;
        }
        final sx = e.num(41, 1), sy = e.num(42, sx);
        final rot = e.num(50) * math.pi / 180;
        final cols = math.max(1, e.integer(70, 1)), rows = math.max(1, e.integer(71, 1));
        final cdx = e.num(44), rdy = e.num(45);
        final ix = e.num(10), iy = e.num(20);
        final cr = math.cos(rot), sr = math.sin(rot);
        for (var r = 0; r < math.min(rows, 50); r++) {
          for (var c = 0; c < math.min(cols, 50); c++) {
            // ekleme = T(ins) R(rot) [dizi kaydırma] S(sx,sy) T(-base)
            final ox = c * cdx, oy = r * rdy;
            final local = _Tf(
              cr * sx,
              sr * sx,
              -sr * sy,
              cr * sy,
              ix + cr * ox - sr * oy - (cr * sx * (blk?.bx ?? 0) - sr * sy * (blk?.by ?? 0)),
              iy + sr * ox + cr * oy - (sr * sx * (blk?.bx ?? 0) + cr * sy * (blk?.by ?? 0)),
            );
            final t = tf.mul(local);
            if (blk != null) {
              for (final ch in blk.ents) {
                if (ch.type == 'ATTDEF') continue;
                entity(ch, t, layerName, depth + 1, color);
              }
            }
            if (depth == 0 || blk == null || blk.ents.isEmpty) {
              final names = <String>[
                for (final a in e.children ?? const <_Ent>[])
                  if ((a.integer(70) & 1) == 0) cleanText(a.str(1) ?? ''),
              ]..removeWhere((s) => s.isEmpty);
              d.marks.add(CadMark(layerName, tf.x(ix, iy), tf.y(ix, iy), names.join(' '), block: name));
            }
          }
        }
        // Öznitelik yazıları (ATTRIB) çizim koordinatında durur.
        for (final a in e.children ?? const <_Ent>[]) {
          entity(a, tf, layerName, depth + 1, color);
        }
    }
  }

  void _text(String layer, int color, _Tf tf, double x, double y, double h, double rot, String txt, int align) {
    d.texts.add(
      CadText(layer, color, tf.x(x, y), tf.y(x, y), h * tf.scale, rot + tf.angle, txt, align: align.clamp(1, 9)),
    );
  }
}

void _mirrorX(List<double> pts) {
  for (var k = 0; k < pts.length; k += 2) {
    pts[k] = -pts[k];
  }
}

double _sweep(double a0, double a1) {
  var s = a1 - a0;
  while (s <= 0) {
    s += 2 * math.pi;
  }
  while (s > 2 * math.pi + 1e-9) {
    s -= 2 * math.pi;
  }
  return s;
}

/// Yay için parça sayısı: ekranda düzgün görünecek kadar, gereğinden fazla değil.
int _segments(double sweep, double radius) {
  final full = radius < 1 ? 16 : (radius < 10 ? 32 : (radius < 100 ? 64 : 128));
  return math.max(4, (full * sweep / (2 * math.pi)).ceil());
}

List<double> _arc(double cx, double cy, double r, double a0, double sweep, double scale) {
  final seg = _segments(sweep, r * scale);
  final pts = <double>[];
  for (var k = 0; k <= seg; k++) {
    final a = a0 + sweep * k / seg;
    pts
      ..add(cx + r * math.cos(a))
      ..add(cy + r * math.sin(a));
  }
  return pts;
}

/// Bulge (yay) içeren polyline'ı düz parçalara açar.
List<double> _bulgePolyline(List<double> pts, List<double> bulges, bool closed) {
  final nv = pts.length ~/ 2;
  if (!bulges.any((b) => b != 0)) return pts;
  final out = <double>[];
  final segs = closed ? nv : nv - 1;
  for (var k = 0; k < nv; k++) {
    final x1 = pts[2 * k], y1 = pts[2 * k + 1];
    out
      ..add(x1)
      ..add(y1);
    if (k >= segs) break;
    final b = bulges[k];
    if (b == 0) continue;
    final j = (k + 1) % nv;
    final x2 = pts[2 * j], y2 = pts[2 * j + 1];
    final dx = x2 - x1, dy = y2 - y1;
    final chord = math.sqrt(dx * dx + dy * dy);
    if (chord < 1e-12) continue;
    final theta = 4 * math.atan(b); // işaretli merkez açı
    final r = chord / (2 * math.sin(theta / 2));
    // Merkez: kirişin ortasından dik yönde.
    final mx = (x1 + x2) / 2, my = (y1 + y2) / 2;
    final hd = r * math.cos(theta / 2); // merkeze uzaklık (işaretli)
    final cx = mx - hd * dy / chord, cy = my + hd * dx / chord;
    final a0 = math.atan2(y1 - cy, x1 - cx);
    final seg = _segments(theta.abs(), r.abs());
    for (var s = 1; s < seg; s++) {
      final a = a0 + theta * s / seg;
      out
        ..add(cx + r.abs() * math.cos(a))
        ..add(cy + r.abs() * math.sin(a));
    }
  }
  return out;
}

/// SPLINE: kontrol noktaları + düğüm vektörü (de Boor); yoksa uydurma noktaları.
List<double> _spline(_Ent e) {
  final ctrl = <double>[], fit = <double>[], knots = <double>[], weights = <double>[];
  for (var k = 0; k < e.codes.length; k++) {
    final v = _dbl(e.vals[k]);
    switch (e.codes[k]) {
      case 10 || 20:
        ctrl.add(v);
      case 11 || 21:
        fit.add(v);
      case 40:
        knots.add(v);
      case 41:
        weights.add(v);
    }
  }
  final deg = e.integer(71, 3);
  final nc = ctrl.length ~/ 2;
  if (nc < 2 || knots.length != nc + deg + 1) return fit.length >= 4 ? fit : ctrl;
  final w = weights.length == nc ? weights : List<double>.filled(nc, 1);
  final t0 = knots[deg], t1 = knots[nc];
  final seg = math.min(400, nc * 8);
  final out = <double>[];
  for (var s = 0; s <= seg; s++) {
    var t = t0 + (t1 - t0) * s / seg;
    if (s == seg) t = t1 - 1e-10 * (t1 - t0);
    var span = deg;
    while (span < nc - 1 && t >= knots[span + 1]) {
      span++;
    }
    final dx = List<double>.generate(deg + 1, (j) => ctrl[2 * (span - deg + j)] * w[span - deg + j]);
    final dy = List<double>.generate(deg + 1, (j) => ctrl[2 * (span - deg + j) + 1] * w[span - deg + j]);
    final dw = List<double>.generate(deg + 1, (j) => w[span - deg + j]);
    for (var r = 1; r <= deg; r++) {
      for (var j = deg; j >= r; j--) {
        final i = span - deg + j;
        final den = knots[i + deg - r + 1] - knots[i];
        final a = den == 0 ? 0.0 : (t - knots[i]) / den;
        dx[j] = (1 - a) * dx[j - 1] + a * dx[j];
        dy[j] = (1 - a) * dy[j - 1] + a * dy[j];
        dw[j] = (1 - a) * dw[j - 1] + a * dw[j];
      }
    }
    out
      ..add(dx[deg] / dw[deg])
      ..add(dy[deg] / dw[deg]);
  }
  return out;
}

/// TEXT özel kodları: %%c → Ø, %%d → °, %%p → ±, \U+XXXX.
String cleanText(String s) {
  var t = s.replaceAllMapped(RegExp(r'\\U\+([0-9A-Fa-f]{4})'), (m) => String.fromCharCode(int.parse(m[1]!, radix: 16)));
  t = t.replaceAllMapped(RegExp('%%([cCdDpPuUoO%])'), (m) {
    return switch (m[1]!.toLowerCase()) {
      'c' => 'Ø',
      'd' => '°',
      'p' => '±',
      '%' => '%',
      _ => '',
    };
  });
  return t.trim();
}

/// MTEXT biçim kodlarını temizler (\P satır, {\fArial;…}, \H2x; …).
String cleanMText(String s) {
  var t = cleanText(s);
  t = t.replaceAll(RegExp(r'\\[Pp]'), '\n');
  t = t.replaceAll(RegExp(r'\\[ACFHQTWfcpLlOoKk][^;\\{}]*;'), '');
  t = t.replaceAll(RegExp(r'\\[LlOoKk]'), '');
  t = t.replaceAllMapped(RegExp(r'\\S([^;]*);'), (m) => m[1]!.replaceAll(RegExp(r'[\^/#]'), '/'));
  t = t.replaceAll(r'\~', ' ');
  t = t.replaceAllMapped(RegExp(r'\\([\\{}])'), (m) => m[1]!);
  t = t.replaceAll(RegExp(r'(?<!\\)[{}]'), '');
  return t.trim();
}
