/// CBS biçimleri: KML/KMZ (Google Earth), GeoJSON, GPX ve ESRI Shapefile.
///
/// Hepsi [CadDrawing]'e çevrilir; koordinatlar dosyada nasılsa öyle kalır
/// (KML/GPX enlem/boylam, GeoJSON ve SHP enlem/boylam ya da TM). Haritaya
/// oturtma [detectCrs] ile, öteki çizimlerle aynı yoldan yapılır.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';

import 'dxf_parser.dart';

const _cLine = 0xFF00E5FF; // camgöbeği
const _cArea = 0xFFFFA726; // turuncu
const _cPoint = 0xFFFFEB3B; // sarı

/// Çizim kurucusu: katmanlar, çizgiler, noktalar (artı + ad).
class _Builder {
  _Builder(this.version);
  final String version;
  final layers = <String, CadLayer>{};
  final shapes = <CadShape>[];
  final texts = <CadText>[];
  final marks = <CadMark>[];

  CadLayer _layer(String name, int color) {
    final l = layers.putIfAbsent(name.isEmpty ? '0' : name, () => CadLayer(name.isEmpty ? '0' : name, color: color));
    l.count++;
    return l;
  }

  void line(String layer, List<double> pts, {bool closed = false, int? color, String type = 'POLYLINE'}) {
    if (pts.length < 4) return;
    final c = color ?? (closed ? _cArea : _cLine);
    _layer(layer, c);
    shapes.add(CadShape(layer.isEmpty ? '0' : layer, c, Float64List.fromList(pts), closed: closed, type: type));
  }

  /// Değerler enlem/boylamsa işaret boyutları dereceye çevrilir.
  void point(String layer, double x, double y, String name, {int? color}) {
    final u = x.abs() <= 180 && y.abs() <= 180 ? 1 / 111320 : 1.0;
    final c = color ?? _cPoint;
    final ln = layer.isEmpty ? '0' : layer;
    _layer(ln, c);
    final s = 0.4 * u;
    shapes.add(CadShape(ln, c, Float64List.fromList([x - s, y, x + s, y, x, y, x, y - s, x, y + s]), type: 'POINT'));
    marks.add(CadMark(ln, x, y, name));
    if (name.isNotEmpty) texts.add(CadText(ln, c, x + 0.5 * u, y + 0.3 * u, 0.8 * u, 0, name, align: 7));
  }

  CadDrawing build(String empty) {
    final d = CadDrawing(version: version, layers: layers, shapes: shapes, texts: texts, marks: marks);
    d.computeBounds();
    if (d.isEmpty) throw DxfException(empty);
    return d;
  }
}

// ------------------------------------------------------------------ KML

/// KMZ (sıkıştırılmış KML) ya da KML.
CadDrawing parseKml(Uint8List bytes) {
  var data = bytes;
  if (bytes.length > 4 && bytes[0] == 0x50 && bytes[1] == 0x4B) {
    final zip = ZipDecoder().decodeBytes(bytes);
    final kml = zip.files.where((f) => f.isFile && f.name.toLowerCase().endsWith('.kml')).toList()
      ..sort(
        (a, b) => (a.name.toLowerCase() == 'doc.kml' ? 0 : 1).compareTo(b.name.toLowerCase() == 'doc.kml' ? 0 : 1),
      );
    if (kml.isEmpty) throw DxfException('KMZ dosyasının içinde KML bulunamadı.');
    data = kml.first.readBytes() ?? Uint8List(0);
  }
  final XmlDocument doc;
  try {
    doc = XmlDocument.parse(utf8.decode(data, allowMalformed: true));
  } on XmlException catch (e) {
    throw DxfException('KML okunamadı: ${e.message}');
  }
  final b = _Builder('KML');
  final styles = _kmlStyles(doc);

  for (final pm in doc.findAllElements('Placemark')) {
    final name = _child(pm, 'name');
    final folder = _folderName(pm);
    final style = styles[(_child(pm, 'styleUrl')).replaceFirst('#', '')];
    for (final el in pm.descendantElements) {
      final tag = el.name.local;
      if (tag == 'Point') {
        final c = _kmlCoords(_child(el, 'coordinates'));
        if (c.length >= 2) b.point(folder, c[0], c[1], name, color: style?.$1);
      } else if (tag == 'LineString') {
        b.line(folder, _kmlCoords(_child(el, 'coordinates')), color: style?.$1);
      } else if (tag == 'LinearRing') {
        b.line(folder, _kmlCoords(_child(el, 'coordinates')), closed: true, color: style?.$2 ?? style?.$1);
      } else if (tag == 'Track') {
        final pts = <double>[];
        for (final c in el.childElements.where((c) => c.name.local == 'coord')) {
          final v = c.innerText.trim().split(RegExp(r'\s+')).map(double.tryParse).toList();
          if (v.length >= 2 && v[0] != null && v[1] != null) pts.addAll([v[0]!, v[1]!]);
        }
        b.line(folder, pts, color: style?.$1);
      }
    }
  }
  return b.build('KML dosyasında çizilebilir öğe (nokta, çizgi, alan) bulunamadı.');
}

String _child(XmlElement e, String tag) =>
    e.childElements.where((c) => c.name.local == tag).firstOrNull?.innerText.trim() ?? '';

String _folderName(XmlElement pm) {
  for (var p = pm.parentElement; p != null; p = p.parentElement) {
    if (p.name.local == 'Folder' || p.name.local == 'Document') {
      final n = _child(p, 'name');
      if (n.isNotEmpty) return n;
    }
  }
  return 'KML';
}

List<double> _kmlCoords(String s) {
  final out = <double>[];
  for (final tuple in s.split(RegExp(r'\s+'))) {
    final v = tuple.split(',');
    if (v.length < 2) continue;
    final x = double.tryParse(v[0]), y = double.tryParse(v[1]);
    if (x != null && y != null) out.addAll([x, y]);
  }
  return out;
}

/// Stil kimliği → (çizgi rengi, alan rengi). KML rengi aabbggrr.
Map<String, (int?, int?)> _kmlStyles(XmlDocument doc) {
  int? color(XmlElement? e) {
    final s = e == null ? '' : _child(e, 'color');
    if (s.length != 8) return null;
    final v = int.tryParse(s, radix: 16);
    if (v == null) return null;
    final r = v & 0xFF, g = (v >> 8) & 0xFF, bl = (v >> 16) & 0xFF;
    return 0xFF000000 | (r << 16) | (g << 8) | bl;
  }

  final out = <String, (int?, int?)>{};
  for (final st in doc.findAllElements('Style')) {
    final id = st.getAttribute('id');
    if (id == null) continue;
    final line = st.childElements.where((c) => c.name.local == 'LineStyle').firstOrNull;
    final poly = st.childElements.where((c) => c.name.local == 'PolyStyle').firstOrNull;
    final icon = st.childElements.where((c) => c.name.local == 'IconStyle').firstOrNull;
    out[id] = (color(line) ?? color(icon), color(line) ?? color(poly));
  }
  // StyleMap: "normal" stilini kullan.
  for (final sm in doc.findAllElements('StyleMap')) {
    final id = sm.getAttribute('id');
    if (id == null) continue;
    for (final pair in sm.childElements.where((c) => c.name.local == 'Pair')) {
      if (_child(pair, 'key') == 'normal') {
        final ref = _child(pair, 'styleUrl').replaceFirst('#', '');
        if (out[ref] != null) out[id] = out[ref]!;
      }
    }
  }
  return out;
}

// ------------------------------------------------------------------ GPX

CadDrawing parseGpx(Uint8List bytes) {
  final XmlDocument doc;
  try {
    doc = XmlDocument.parse(utf8.decode(bytes, allowMalformed: true));
  } on XmlException catch (e) {
    throw DxfException('GPX okunamadı: ${e.message}');
  }
  final b = _Builder('GPX');
  (double, double)? ll(XmlElement e) {
    final lat = double.tryParse(e.getAttribute('lat') ?? ''), lon = double.tryParse(e.getAttribute('lon') ?? '');
    return lat == null || lon == null ? null : (lon, lat);
  }

  for (final w in doc.findAllElements('wpt')) {
    final p = ll(w);
    if (p != null) b.point('GPX_NOKTA', p.$1, p.$2, _child(w, 'name'));
  }
  for (final trk in doc.findAllElements('trk')) {
    final name = _child(trk, 'name');
    for (final seg in trk.findAllElements('trkseg')) {
      final pts = <double>[];
      for (final p in seg.findElements('trkpt').map(ll).nonNulls) {
        pts.addAll([p.$1, p.$2]);
      }
      b.line(name.isEmpty ? 'GPX_IZ' : name, pts);
    }
  }
  for (final rte in doc.findAllElements('rte')) {
    final pts = <double>[];
    for (final p in rte.findElements('rtept').map(ll).nonNulls) {
      pts.addAll([p.$1, p.$2]);
    }
    final name = _child(rte, 'name');
    b.line(name.isEmpty ? 'GPX_ROTA' : name, pts);
  }
  return b.build('GPX dosyasında nokta ya da iz bulunamadı.');
}

// -------------------------------------------------------------- GeoJSON

CadDrawing parseGeoJson(Uint8List bytes) {
  final Object? root;
  try {
    root = jsonDecode(utf8.decode(bytes, allowMalformed: true));
  } on FormatException catch (e) {
    throw DxfException('GeoJSON okunamadı: ${e.message}');
  }
  final b = _Builder('GeoJSON');

  String nameOf(Map? props) {
    if (props == null) return '';
    for (final k in const ['name', 'Name', 'NAME', 'ad', 'AD', 'ADI', 'label', 'id', 'parselNo', 'ParselNo']) {
      final v = props[k];
      if (v != null && '$v'.trim().isNotEmpty) return '$v';
    }
    return '';
  }

  String layerOf(Map? props) {
    if (props == null) return 'GeoJSON';
    for (final k in const ['layer', 'Layer', 'LAYER', 'katman', 'KATMAN']) {
      final v = props[k];
      if (v != null && '$v'.trim().isNotEmpty) return '$v';
    }
    return 'GeoJSON';
  }

  List<double> ring(Object? c) {
    final out = <double>[];
    if (c is! List) return out;
    for (final p in c) {
      if (p is List && p.length >= 2 && p[0] is num && p[1] is num) {
        out.addAll([(p[0] as num).toDouble(), (p[1] as num).toDouble()]);
      }
    }
    return out;
  }

  void geom(Object? g, String layer, String name) {
    if (g is! Map) return;
    final c = g['coordinates'];
    switch (g['type']) {
      case 'Point':
        if (c is List && c.length >= 2 && c[0] is num && c[1] is num) {
          b.point(layer, (c[0] as num).toDouble(), (c[1] as num).toDouble(), name);
        }
      case 'MultiPoint':
        final r = ring(c);
        for (var i = 0; i + 1 < r.length; i += 2) {
          b.point(layer, r[i], r[i + 1], name);
        }
      case 'LineString':
        b.line(layer, ring(c));
      case 'MultiLineString':
        if (c is List) {
          for (final l in c) {
            b.line(layer, ring(l));
          }
        }
      case 'Polygon':
        if (c is List) {
          for (final l in c) {
            b.line(layer, ring(l), closed: true);
          }
        }
      case 'MultiPolygon':
        if (c is List) {
          for (final poly in c) {
            if (poly is! List) continue;
            for (final l in poly) {
              b.line(layer, ring(l), closed: true);
            }
          }
        }
      case 'GeometryCollection':
        final gs = g['geometries'];
        if (gs is List) {
          for (final x in gs) {
            geom(x, layer, name);
          }
        }
    }
  }

  void feature(Object? f) {
    if (f is! Map) return;
    switch (f['type']) {
      case 'FeatureCollection':
        final fs = f['features'];
        if (fs is List) fs.forEach(feature);
      case 'Feature':
        final props = f['properties'] is Map ? f['properties'] as Map : null;
        geom(f['geometry'], layerOf(props), nameOf(props));
      default:
        geom(f, 'GeoJSON', '');
    }
  }

  feature(root);
  return b.build('GeoJSON dosyasında geometri bulunamadı.');
}

// ------------------------------------------------------------ Shapefile

/// ESRI Shapefile (.shp). Öznitelik (.dbf) ve projeksiyon (.prj) dosyaları
/// tek dosya açılırken gelmez; koordinat sistemi değerlerden bulunur.
CadDrawing parseShp(Uint8List bytes) {
  if (bytes.length < 100) throw DxfException('Shapefile çok kısa.');
  final bd = ByteData.sublistView(bytes);
  if (bd.getInt32(0, Endian.big) != 9994) throw DxfException('Bu dosya bir ESRI Shapefile (.shp) değil.');
  final b = _Builder('SHP');
  var p = 100;
  var n = 0;
  while (p + 12 <= bytes.length) {
    final len = bd.getInt32(p + 4, Endian.big) * 2;
    final start = p + 8;
    final end = start + len;
    if (len < 4 || end > bytes.length) break;
    n++;
    final type = bd.getInt32(start, Endian.little);
    switch (type) {
      case 1 || 11 || 21: // nokta
        if (start + 20 <= end) {
          b.point('SHP', bd.getFloat64(start + 4, Endian.little), bd.getFloat64(start + 12, Endian.little), '$n');
        }
      case 8 || 18 || 28: // çoklu nokta
        final np = bd.getInt32(start + 36, Endian.little);
        for (var i = 0; i < np; i++) {
          final o = start + 40 + i * 16;
          if (o + 16 > end) break;
          b.point('SHP', bd.getFloat64(o, Endian.little), bd.getFloat64(o + 8, Endian.little), '');
        }
      case 3 || 13 || 23 || 5 || 15 || 25: // çizgi / alan
        final closed = type % 10 == 5;
        final parts = bd.getInt32(start + 36, Endian.little);
        final np = bd.getInt32(start + 40, Endian.little);
        final ptsAt = start + 44 + parts * 4;
        if (parts < 0 || np < 0 || ptsAt + np * 16 > end) break;
        for (var k = 0; k < parts; k++) {
          final s0 = bd.getInt32(start + 44 + k * 4, Endian.little);
          final s1 = k + 1 < parts ? bd.getInt32(start + 44 + (k + 1) * 4, Endian.little) : np;
          final pts = <double>[];
          for (var i = s0; i < s1 && i < np; i++) {
            pts.add(bd.getFloat64(ptsAt + i * 16, Endian.little));
            pts.add(bd.getFloat64(ptsAt + i * 16 + 8, Endian.little));
          }
          b.line('SHP', pts, closed: closed, type: closed ? 'POLYGON' : 'POLYLINE');
        }
    }
    p = end;
  }
  return b.build('Shapefile içinde geometri bulunamadı.');
}
