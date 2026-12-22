import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:latlong2/latlong.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/geo/crs.dart';
import '../../core/native_bridge.dart';
import '../cad/aci_colors.dart';
import '../cad/cad_geo.dart';
import '../map/point_export.dart' show encodeCp1254;
import '../map/point_models.dart';
import '../tkgm/tkgm_parcels.dart';

/// Haritadaki bir proje çizimi (dışa aktarma için).
class ExportDrawing {
  const ExportDrawing(this.name, this.geo, this.hidden);
  final String name;
  final GeoDrawing geo;

  /// Gizli katman sıraları (dışa aktarılmaz).
  final Set<int> hidden;
}

/// Dışa aktarılacak alan (null: hepsi). Enlem/boylam.
typedef ExportArea = ({double south, double west, double north, double east});

enum MapExportFormat { dwg, dxf }

extension MapExportFormatX on MapExportFormat {
  String get ext => name;
  String get mime => switch (this) {
    MapExportFormat.dwg => 'image/vnd.dwg',
    MapExportFormat.dxf => 'application/dxf',
  };
}

/// Dışa aktarılan içeriğin özeti.
class MapExportSummary {
  int shapes = 0, texts = 0, parcels = 0, points = 0;
  int get total => shapes + texts + parcels + points;
  @override
  String toString() => [
    if (parcels > 0) '$parcels parsel',
    if (shapes > 0) '$shapes çizgi',
    if (texts > 0) '$texts yazı',
    if (points > 0) '$points nokta',
  ].join(', ');
}

/// Harita verileri → DXF (AutoCAD R12 ASCII, Windows-1254).
///
/// Tüm öğeler tek bir ITRF96 3° TM diliminde ([zone]; verilmezse ilk çizimin
/// dilimi, o da yoksa verinin ortası): çizim X'i = Y (sağa), çizim Y'si = X
/// (yukarı). Proje çizimleri kendi katman adlarıyla ve aynı dilimdeyse
/// özgün koordinatlarıyla yazılır. TKGM parselleri TKGM_PARSEL /
/// TKGM_ADA_PARSEL, saha noktaları NOKTA_* / NOKTA_ADI katmanlarına gider.
/// [area] verilirse yalnızca o alana değen öğeler yazılır.
({String dxf, String dwgInput, MapExportSummary summary, int zone}) buildMapDxf({
  List<ExportDrawing> drawings = const [],
  List<TkgmParcel> parcels = const [],
  List<GeoPoint> points = const [],
  ExportArea? area,
  int? zone,
}) {
  final z = zone ?? _pickZone(drawings, parcels, points, area);
  final w = _DxfWriter();
  final sum = MapExportSummary();

  bool inArea(double lat, double lon) =>
      area == null || (lat >= area.south && lat <= area.north && lon >= area.west && lon <= area.east);
  (double, double) tmOf(double lat, double lon) {
    final t = Crs.toTm(lat, lon, zone: z);
    return (t.easting, t.northing);
  }

  // Alan sınırı dünya (Web Mercator) koordinatında; çizim şekilleri için.
  final (ax0, ay1) = area == null ? (0.0, 0.0) : toWorld(area.south, area.west);
  final (ax1, ay0) = area == null ? (0.0, 0.0) : toWorld(area.north, area.east);

  // --- Proje çizimleri
  for (final d in drawings) {
    final g = d.geo;
    final sameZone = g.zone == z;
    String layerName(int i) => w.layer(_cleanLayer(g.layers[i].name), _aci(g.layers[i].color));
    for (final s in g.shapes) {
      if (d.hidden.contains(s.layer) || s.length < 2) continue;
      if (area != null && (s.maxX < ax0 || s.minX > ax1 || s.maxY < ay0 || s.minY > ay1)) continue;
      final pts = <(double, double)>[];
      for (var i = 0; i < s.length; i++) {
        if (sameZone) {
          pts.add((s.tm[2 * i], s.tm[2 * i + 1]));
        } else {
          final ll = fromWorld(s.world[2 * i], s.world[2 * i + 1]);
          pts.add(tmOf(ll.latitude, ll.longitude));
        }
      }
      final ln = layerName(s.layer);
      w.polyline(ln, pts, closed: s.closed, color: _entityColor(s.color, g.layers[s.layer].color));
      sum.shapes++;
    }
    for (final t in g.texts) {
      if (d.hidden.contains(t.layer) || t.text.trim().isEmpty) continue;
      final ll = fromWorld(t.x, t.y);
      if (!inArea(ll.latitude, ll.longitude)) continue;
      final (x, y) = tmOf(ll.latitude, ll.longitude);
      // Dünya birimi → metre.
      final h = t.height * 40075016.686 * math.cos(ll.latitude * math.pi / 180);
      final ln = layerName(t.layer);
      w.text(
        ln,
        x,
        y,
        h,
        t.text,
        rotation: t.rotation,
        align: t.align,
        color: _entityColor(t.color, g.layers[t.layer].color),
      );
      sum.texts++;
    }
  }

  // --- TKGM parselleri
  if (parcels.isNotEmpty) {
    final pl = w.layer('TKGM_PARSEL', 2);
    final tl = w.layer('TKGM_ADA_PARSEL', 7);
    for (final pc in parcels) {
      if (area != null &&
          (pc.east < area.west || pc.west > area.east || pc.north < area.south || pc.south > area.north)) {
        continue;
      }
      List<(double, double)>? biggest;
      var bigA = -1.0;
      for (final r in pc.rings) {
        final ring = [for (final ll in r) tmOf(ll.latitude, ll.longitude)];
        // GeoJSON halkası ilk noktayı sonda tekrarlar; kapalı çizgide gerekmez.
        if (ring.length > 3 && _near(ring.first, ring.last)) ring.removeLast();
        w.polyline(pl, ring, closed: true);
        final a = _area(ring).abs();
        if (a > bigA) {
          bigA = a;
          biggest = ring;
        }
      }
      final (cx, cy) = _centroid(biggest!);
      w.text(tl, cx, cy, 1.5, pc.label, align: 5);
      sum.parcels++;
    }
  }

  // --- Saha noktaları
  for (final pt in points) {
    if (!inArea(pt.lat, pt.lon)) continue;
    final (x, y) = tmOf(pt.lat, pt.lon);
    final h = pt.alt ?? 0;
    w.point(w.layer('NOKTA_${pt.kind.name.toUpperCase()}', 1 + (pt.kind.index % 6)), x, y, h);
    w.text(w.layer('NOKTA_ADI', 7), x + 0.6, y + 0.6, 1.0, pt.name, z: h);
    sum.points++;
  }

  return (dxf: w.build(), dwgInput: w.buildDwgInput(), summary: sum, zone: z);
}

int _pickZone(List<ExportDrawing> drawings, List<TkgmParcel> parcels, List<GeoPoint> points, ExportArea? area) {
  if (drawings.isNotEmpty) return drawings.first.geo.zone;
  if (area != null) return Crs.autoZone((area.west + area.east) / 2);
  if (parcels.isNotEmpty) return Crs.autoZone(parcels.first.center.longitude);
  if (points.isNotEmpty) return Crs.autoZone(points.first.lon);
  return 33;
}

/// DXF R12 katman adında kullanılamayan karakterleri temizler.
String _cleanLayer(String s) {
  final t = s.trim().replaceAll(RegExp(r'[<>/\\":;?*|=,`\r\n]'), '_');
  return t.isEmpty ? '0' : t;
}

bool _near((double, double) a, (double, double) b) => (a.$1 - b.$1).abs() < 1e-4 && (a.$2 - b.$2).abs() < 1e-4;

/// ARGB → en yakın AutoCAD renk dizini (1..255).
int _aci(int argb) {
  final r = (argb >> 16) & 0xFF, g = (argb >> 8) & 0xFF, b = argb & 0xFF;
  if (r == 255 && g == 255 && b == 255) return 7;
  var best = 7, bd = 1 << 30;
  for (var i = 1; i < 256; i++) {
    final c = aciColor(i);
    final dr = ((c >> 16) & 0xFF) - r, dg = ((c >> 8) & 0xFF) - g, db = (c & 0xFF) - b;
    final d = dr * dr + dg * dg + db * db;
    if (d < bd) {
      bd = d;
      best = i;
      if (d == 0) break;
    }
  }
  return best;
}

final _aciCache = <int, int>{};

/// Öğe rengi katmanınkiyle aynıysa null (BYLAYER), değilse en yakın ACI.
int? _entityColor(int argb, int layerArgb) => argb == layerArgb ? null : _aciCache.putIfAbsent(argb, () => _aci(argb));

double _area(List<(double, double)> r) {
  if (r.length < 3) return 0;
  final (ox, oy) = r.first;
  var s = 0.0;
  for (var i = 0; i < r.length; i++) {
    final x1 = r[i].$1 - ox, y1 = r[i].$2 - oy;
    final x2 = r[(i + 1) % r.length].$1 - ox, y2 = r[(i + 1) % r.length].$2 - oy;
    s += x1 * y2 - x2 * y1;
  }
  return s / 2;
}

(double, double) _centroid(List<(double, double)> r) {
  final (ox, oy) = r.first;
  var a = 0.0, cx = 0.0, cy = 0.0;
  for (var i = 0; i < r.length; i++) {
    final x1 = r[i].$1 - ox, y1 = r[i].$2 - oy;
    final x2 = r[(i + 1) % r.length].$1 - ox, y2 = r[(i + 1) % r.length].$2 - oy;
    final k = x1 * y2 - x2 * y1;
    a += k;
    cx += (x1 + x2) * k;
    cy += (y1 + y2) * k;
  }
  if (a.abs() < 1e-9) {
    var sx = 0.0, sy = 0.0;
    for (final (x, y) in r) {
      sx += x;
      sy += y;
    }
    return (sx / r.length, sy / r.length);
  }
  return (ox + cx / (3 * a), oy + cy / (3 * a));
}

/// Basit DXF R12 yazıcı: katman tablosu + POLYLINE/TEXT/POINT.
class _DxfWriter {
  final _layers = <String, int>{};
  final _ent = StringBuffer();

  /// Aynı öğeler, DWG yazıcısının (sahadwgx) girdisi olarak.
  final _dwg = StringBuffer();
  final _layerIdx = <String, int>{'0': 0};
  int _li(String layer) => _layerIdx[layer] ?? 0;
  static String _t(String s) => s.replaceAll(RegExp(r'[\t\r\n]+'), ' ');
  var _minX = double.infinity, _minY = double.infinity, _maxX = -double.infinity, _maxY = -double.infinity;

  String layer(String name, int aci) {
    _layers.putIfAbsent(name, () => aci);
    _layerIdx.putIfAbsent(name, () => _layerIdx.length);
    return name;
  }

  void _g(StringBuffer b, int code, Object v) => b
    ..write(code)
    ..write('\r\n')
    ..write(v is double ? _f(v) : v)
    ..write('\r\n');

  static String _f(double v) => v.toStringAsFixed(4);

  void _ext(double x, double y) {
    if (x < _minX) _minX = x;
    if (x > _maxX) _maxX = x;
    if (y < _minY) _minY = y;
    if (y > _maxY) _maxY = y;
  }

  void polyline(String layer, List<(double, double)> pts, {bool closed = false, int? color}) {
    final b = _ent;
    _g(b, 0, 'POLYLINE');
    _g(b, 8, layer);
    if (color != null) _g(b, 62, color);
    _g(b, 66, 1);
    _g(b, 10, 0.0);
    _g(b, 20, 0.0);
    _g(b, 30, 0.0);
    _g(b, 70, closed ? 1 : 0);
    for (final (x, y) in pts) {
      _g(b, 0, 'VERTEX');
      _g(b, 8, layer);
      _g(b, 10, x);
      _g(b, 20, y);
      _g(b, 30, 0.0);
      _ext(x, y);
    }
    _g(b, 0, 'SEQEND');
    _g(b, 8, layer);
    _dwg.write('P\t${_li(layer)}\t${color ?? 256}\t${closed ? 1 : 0}\t${pts.length}');
    for (final (x, y) in pts) {
      _dwg.write('\t${_f(x)}\t${_f(y)}');
    }
    _dwg.write('\n');
  }

  /// [align]: MTEXT ekleme noktası (1 sol-üst … 5 orta … 7 sol-alt … 9).
  void text(
    String layer,
    double x,
    double y,
    double height,
    String text, {
    double rotation = 0,
    int align = 7,
    int? color,
    double z = 0,
  }) {
    final b = _ent;
    final a = align.clamp(1, 9) - 1;
    final h72 = a % 3; // 0 sol, 1 orta, 2 sağ
    final v73 = 3 - a ~/ 3; // 3 üst, 2 orta, 1 alt
    final plain = h72 == 0 && v73 == 1;
    _g(b, 0, 'TEXT');
    _g(b, 8, layer);
    if (color != null) _g(b, 62, color);
    _g(b, 10, x);
    _g(b, 20, y);
    _g(b, 30, z);
    _g(b, 40, height > 0 ? height : 1.0);
    _g(b, 1, text.replaceAll(RegExp('[\r\n]+'), ' '));
    if (rotation != 0) _g(b, 50, rotation);
    if (!plain) {
      _g(b, 72, h72);
      _g(b, 11, x);
      _g(b, 21, y);
      _g(b, 31, z);
      _g(b, 73, v73);
    }
    _ext(x, y);
    _dwg.write(
      'T\t${_li(layer)}\t${color ?? 256}\t${_f(x)}\t${_f(y)}\t${_f(z)}\t${_f(height > 0 ? height : 1.0)}'
      '\t${_f(rotation)}\t${plain ? 0 : h72}\t${plain ? 0 : v73}\t${_t(text)}\n',
    );
  }

  void point(String layer, double x, double y, double z) {
    final b = _ent;
    _g(b, 0, 'POINT');
    _g(b, 8, layer);
    _g(b, 10, x);
    _g(b, 20, y);
    _g(b, 30, z);
    _ext(x, y);
    _dwg.write('O\t${_li(layer)}\t256\t${_f(x)}\t${_f(y)}\t${_f(z)}\n');
  }

  /// sahadwgx girdisi: kapsam, katmanlar (sırasıyla), öğeler.
  String buildDwgInput() {
    final b = StringBuffer();
    if (_minX.isFinite) b.write('E\t${_f(_minX)}\t${_f(_minY)}\t${_f(_maxX)}\t${_f(_maxY)}\n');
    for (final e in _layerIdx.entries) {
      b.write('L\t${_t(e.key)}\t${_layers[e.key] ?? 7}\n');
    }
    b.write(_dwg);
    return b.toString();
  }

  String build() {
    final b = StringBuffer();
    if (!_minX.isFinite) _minX = _minY = _maxX = _maxY = 0;
    _g(b, 0, 'SECTION');
    _g(b, 2, 'HEADER');
    _g(b, 9, r'$ACADVER');
    _g(b, 1, 'AC1009');
    _g(b, 9, r'$DWGCODEPAGE');
    _g(b, 3, 'ANSI_1254');
    _g(b, 9, r'$INSUNITS');
    _g(b, 70, 6);
    _g(b, 9, r'$EXTMIN');
    _g(b, 10, _minX);
    _g(b, 20, _minY);
    _g(b, 30, 0.0);
    _g(b, 9, r'$EXTMAX');
    _g(b, 10, _maxX);
    _g(b, 20, _maxY);
    _g(b, 30, 0.0);
    _g(b, 0, 'ENDSEC');

    _g(b, 0, 'SECTION');
    _g(b, 2, 'TABLES');
    _g(b, 0, 'TABLE');
    _g(b, 2, 'LTYPE');
    _g(b, 70, 1);
    _g(b, 0, 'LTYPE');
    _g(b, 2, 'CONTINUOUS');
    _g(b, 70, 0);
    _g(b, 3, 'Solid line');
    _g(b, 72, 65);
    _g(b, 73, 0);
    _g(b, 40, 0.0);
    _g(b, 0, 'ENDTAB');
    _g(b, 0, 'TABLE');
    _g(b, 2, 'LAYER');
    _g(b, 70, _layers.length + 1);
    for (final e in {'0': 7, ..._layers}.entries) {
      _g(b, 0, 'LAYER');
      _g(b, 2, e.key);
      _g(b, 70, 0);
      _g(b, 62, e.value);
      _g(b, 6, 'CONTINUOUS');
    }
    _g(b, 0, 'ENDTAB');
    _g(b, 0, 'ENDSEC');

    _g(b, 0, 'SECTION');
    _g(b, 2, 'ENTITIES');
    b.write(_ent);
    _g(b, 0, 'ENDSEC');
    _g(b, 0, 'EOF');
    return b.toString();
  }
}

class MapExportException implements Exception {
  MapExportException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// DWG yazar. Asıl yol: ACadSharp ile AutoCAD 2004 (AC1018) belgesi
/// (tool/dwg/sahadwgx, libsahadwgx.so); AutoCAD 2004-2026, NetCAD, DWG
/// FastView vb. uyarısız açar. O yoksa veya çalışmazsa LibreDWG yazıcısı
/// (libsahadwgw.so, AC1015) yedek olarak denenir.
Future<void> writeDwg(String input, String dwg) async {
  final dir = await NativeBridge.nativeLibDir();
  if (dir == null) throw MapExportException('DWG yazıcı bu sürümde yok; DXF olarak kaydedin.');
  final out = File(dwg);
  String? last;
  for (final name in const ['libsahadwgx.so', 'libsahadwgw.so']) {
    final tool = File(p.join(dir, name));
    if (!await tool.exists()) continue;
    try {
      if (await out.exists()) await out.delete();
      final r = await Process.run(tool.path, [input, dwg]).timeout(const Duration(minutes: 3));
      if (r.exitCode == 0 && await out.exists() && await out.length() >= 100) return;
      last = 'çıkış kodu ${r.exitCode}';
    } catch (e) {
      last = '$e';
    }
  }
  throw MapExportException(
    last == null ? 'DWG yazıcı bu sürümde yok; DXF olarak kaydedin.' : 'DWG yazılamadı ($last); DXF olarak kaydedin.',
  );
}

/// Dosyayı oluşturur. Döner: geçici dosya ve özet.
Future<({File file, MapExportSummary summary})> writeMapExport({
  required MapExportFormat format,
  required String baseName,
  List<ExportDrawing> drawings = const [],
  List<TkgmParcel> parcels = const [],
  List<GeoPoint> points = const [],
  ExportArea? area,
}) async {
  final res = buildMapDxf(drawings: drawings, parcels: parcels, points: points, area: area);
  if (res.summary.total == 0) throw MapExportException('Bu alanda dışa aktarılacak bir şey yok.');
  final dir = await getTemporaryDirectory();
  final stamp = DateTime.now().toIso8601String().substring(0, 16).replaceAll(RegExp('[:T-]'), '');
  final safe = baseName.replaceAll(RegExp(r'[^\w\-ğüşöçıİĞÜŞÖÇ]+'), '_');
  if (format == MapExportFormat.dxf) {
    final dxf = File(p.join(dir.path, '${safe}_$stamp.dxf'));
    await dxf.writeAsBytes(encodeCp1254(res.dxf));
    return (file: dxf, summary: res.summary);
  }
  final input = File(p.join(dir.path, '${safe}_$stamp.sdwi'));
  await input.writeAsString(res.dwgInput); // UTF-8
  final dwg = File(p.join(dir.path, '${safe}_$stamp.dwg'));
  try {
    await writeDwg(input.path, dwg.path);
  } finally {
    if (await input.exists()) await input.delete();
  }
  return (file: dwg, summary: res.summary);
}

/// Android "Kaydet" penceresi (İndirilenler, Drive…). Vazgeçilirse false.
Future<bool> saveExportedFile(File f, MapExportFormat format) async {
  final uri = await FilePicker.saveFile(
    fileName: p.basename(f.path),
    bytes: Uint8List.fromList(await f.readAsBytes()),
    mimeType: format.mime,
    dialogTitle: 'Çizimi kaydet',
  );
  return uri != null;
}

Future<void> shareExportedFile(File f, MapExportFormat format, String subject) => SharePlus.instance.share(
  ShareParams(
    files: [XFile(f.path, mimeType: format.mime)],
    subject: subject,
  ),
);

/// Kolaylık: enlem/boylam sınırı.
ExportArea areaOf(LatLng sw, LatLng ne) =>
    (south: sw.latitude, west: sw.longitude, north: ne.latitude, east: ne.longitude);
