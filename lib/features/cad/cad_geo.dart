/// Çizimi haritaya oturtma.
///
/// [CadDrawing] çizim koordinatındadır. Koordinat sistemi [detectCrs] ile
/// bulunur (ITRF96/ED50 3°, UTM, enlem/boylam…); her köşe → WGS84 →
/// Web Mercator "dünya" koordinatına (0..1) çevrilir; harita katmanı bu
/// değerleri yalnızca ölçekleyip kaydırarak çizer, her karede dönüşüm yapmaz.
library;

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:latlong2/latlong.dart';

import '../../core/geo/crs.dart';
import 'cad_crs.dart';
import 'dxf_parser.dart';

export 'cad_crs.dart';

class GeoLayer {
  GeoLayer(this.name, this.color, this.count, {this.offInCad = false});
  final String name;
  final int color;
  final int count;
  final bool offInCad;
}

/// Haritada çizilecek şekil.
class GeoShape {
  GeoShape({
    required this.layer,
    required this.color,
    required this.world,
    required this.tm,
    required this.closed,
    required this.type,
    required this.minX,
    required this.minY,
    required this.maxX,
    required this.maxY,
  });

  /// [GeoDrawing.layers] içindeki sıra.
  final int layer;
  final int color;

  /// Web Mercator dünya koordinatı (0..1), x/y sıralı.
  final Float64List world;

  /// ITRF96 3° TM koordinatı (Y, X), [GeoDrawing.zone] diliminde —
  /// uzunluk/alan hesabı ve dışa aktarım için.
  final Float64List tm;
  final bool closed;
  final String type;
  final double minX, minY, maxX, maxY;

  int get length => world.length ~/ 2;

  /// Uzunluk (m, çizim birimi).
  double get lengthM {
    var s = 0.0;
    final n = tm.length ~/ 2;
    for (var i = 1; i < n; i++) {
      s += _dist(tm[2 * i - 2], tm[2 * i - 1], tm[2 * i], tm[2 * i + 1]);
    }
    if (closed && n > 2) s += _dist(tm[2 * n - 2], tm[2 * n - 1], tm[0], tm[1]);
    return s;
  }

  /// Kapalı şeklin alanı (m²).
  double get areaM2 {
    final n = tm.length ~/ 2;
    if (n < 3) return 0;
    var a = 0.0;
    for (var i = 0; i < n; i++) {
      final j = (i + 1) % n;
      a += tm[2 * i] * tm[2 * j + 1] - tm[2 * j] * tm[2 * i + 1];
    }
    return a.abs() / 2;
  }
}

double _dist(double x1, double y1, double x2, double y2) => math.sqrt((x2 - x1) * (x2 - x1) + (y2 - y1) * (y2 - y1));

class GeoText {
  GeoText({
    required this.layer,
    required this.color,
    required this.x,
    required this.y,
    required this.height,
    required this.rotation,
    required this.text,
    required this.align,
  });
  final int layer;
  final int color;

  /// Dünya koordinatı.
  final double x, y;

  /// Yazı yüksekliği (dünya birimi).
  final double height;

  /// Derece, saat yönü tersine.
  final double rotation;
  final String text;
  final int align;
}

/// "En yakın" aramasına giren öğe (direk, trafo, blok…).
class GeoMark {
  GeoMark(this.name, this.kind, this.point, this.layer);
  final String name;

  /// Katman adı (direk, trafo…).
  final String kind;
  final LatLng point;
  final int layer;
}

class GeoDrawing {
  GeoDrawing({
    required this.layers,
    required this.shapes,
    required this.texts,
    required this.marks,
    required this.zone,
    required this.crs,
    required this.south,
    required this.west,
    required this.north,
    required this.east,
    required this.version,
    this.skipped = 0,
  });

  /// Türkiye dışına düştüğü için gösterilmeyen öğe sayısı (antet vb.).
  final int skipped;
  final List<GeoLayer> layers;
  final List<GeoShape> shapes;
  final List<GeoText> texts;
  final List<GeoMark> marks;

  /// Çizimde 3B yüzey/katı var ("3B" düğmesi önerilir).
  bool has3d = false;

  /// [GeoShape.tm] değerlerinin ITRF96 3° dilimi.
  final int zone;

  /// Çizimin bulunan / seçilen koordinat sistemi.
  final CrsFit crs;
  final double south, west, north, east;
  final String version;

  LatLng get center => LatLng((south + north) / 2, (west + east) / 2);
}

/// Web Mercator: enlem/boylam → dünya (0..1).
(double, double) toWorld(double lat, double lon) {
  final x = (lon + 180) / 360;
  final s = math.sin(lat * math.pi / 180).clamp(-0.9999, 0.9999);
  final y = 0.5 - math.log((1 + s) / (1 - s)) / (4 * math.pi);
  return (x, y);
}

LatLng fromWorld(double x, double y) {
  final lon = x * 360 - 180;
  final n = math.pi - 2 * math.pi * y;
  final lat = 180 / math.pi * math.atan(0.5 * (math.exp(n) - math.exp(-n)));
  return LatLng(lat, lon);
}

/// Ekipman katmanları: direk, trafo vb. öğeleri "en yakın" listesine girer.
final equipmentLayer = RegExp(
  r'D[İI]REK|POLE|TRAFO|TR_|P[O0]STA|PANO|KOFRE|K[ÖO]Ş?K|MENHOL|NODE|BOX|ARMAT|AYDINLATMA|SDK|DAĞITIM|DAGITIM',
  caseSensitive: false,
);

/// [d] çizimini haritaya oturtur. Koordinat sistemi [forced] verilmezse
/// kendiliğinden bulunur ([detectCrs]); [zoneHint] işin dilimidir.
GeoDrawing georeference(CadDrawing d, {CrsChoice? forced, int? zoneHint, double? gpsLat, double? gpsLon}) {
  final fit = detectCrs(d, forced: forced, zoneHint: zoneHint, gpsLat: gpsLat, gpsLon: gpsLon);
  return georeferenceWith(d, fit);
}

/// [fit] sistemiyle haritaya oturtur.
GeoDrawing georeferenceWith(CadDrawing d, CrsFit fit) {
  final swap = fit.swap;
  final c = fit.choice;
  // tm dizisi her zaman ITRF96 3°: aynı sistemse çizim değeri doğrudan.
  final int zone;
  switch (c.system) {
    case CrsSystem.itrf96Tm3 || CrsSystem.ed50Tm3:
      zone = c.zone;
    case CrsSystem.utmWgs84 || CrsSystem.utmEd50:
      zone = utmCentralMeridian(c.zone).clamp(27, 45);
    case CrsSystem.geographic:
      final pts = samplePoints(d, max: 2000);
      final lons = [for (final p in pts) swap ? p.$2 : p.$1]..sort();
      zone = Crs.autoZone(lons.isEmpty ? 33 : lons[lons.length ~/ 2]);
  }
  final direct = c.system == CrsSystem.itrf96Tm3;
  final proj = Crs.projection(zone);
  // Çizim birimi → metre (yazı yüksekliği, işaret mesafeleri).
  final unitM = c.system == CrsSystem.geographic ? 111320.0 : fit.scale;

  final layerIndex = <String, int>{};
  final layers = <GeoLayer>[];
  final names = d.layers.keys.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  for (final n in names) {
    final l = d.layers[n]!;
    layerIndex[n] = layers.length;
    layers.add(GeoLayer(n, l.color, l.count, offInCad: l.off));
  }
  int li(String n) => layerIndex.putIfAbsent(n, () {
    layers.add(GeoLayer(n, 0xFFFFFFFF, 0));
    return layers.length - 1;
  });

  var south = 90.0, north = -90.0, west = 180.0, east = -180.0;
  // Sınırlar: Türkiye dışına düşen tek tük öğeler (ör. 0,0'daki bir blok)
  // "çizime git"i bütün dünyaya yaymasın.
  var aS = 90.0, aN = -90.0, aW = 180.0, aE = -180.0;
  (double, double) track(double lat, double lon) {
    if (lat < aS) aS = lat;
    if (lat > aN) aN = lat;
    if (lon < aW) aW = lon;
    if (lon > aE) aE = lon;
    if (!inTurkey(lat, lon)) return toWorld(lat, lon);
    if (lat < south) south = lat;
    if (lat > north) north = lat;
    if (lon < west) west = lon;
    if (lon > east) east = lon;
    return toWorld(lat, lon);
  }

  (double, double) w(double a, double b) {
    final ll = fit.toWgs84(a, b);
    return track(ll.lat, ll.lon);
  }

  // Çizimin çoğu Türkiye'deyse, çok uzağa düşen öğeler (ör. 0,0'da çizilmiş
  // antet, ölçek çubuğu) haritada gösterilmez; sayıları [GeoDrawing.skipped].
  final mid = _medianPoint(d);
  final dropFar = mid != null && inTurkey(fit.toWgs84(mid.$1, mid.$2).lat, fit.toWgs84(mid.$1, mid.$2).lon);
  bool far(double lat, double lon) => dropFar && !(lat > 30 && lat < 48 && lon > 18 && lon < 52);
  var skipped = 0;

  final shapes = <GeoShape>[];
  for (final s in d.shapes) {
    final n = s.length;
    var near = !dropFar;
    final world = Float64List(n * 2);
    final tm = Float64List(n * 2);
    var minX = double.infinity, minY = double.infinity, maxX = -double.infinity, maxY = -double.infinity;
    for (var i = 0; i < n; i++) {
      final a = s.pts[2 * i], b = s.pts[2 * i + 1];
      final ll = fit.toWgs84(a, b);
      if (direct) {
        final (e, n) = fit.normalize(a, b);
        tm[2 * i] = e;
        tm[2 * i + 1] = n;
      } else {
        final t = proj.forward(ll.lat, ll.lon);
        tm[2 * i] = t.easting;
        tm[2 * i + 1] = t.northing;
      }
      if (!near && !far(ll.lat, ll.lon)) near = true;
      final (x, y) = track(ll.lat, ll.lon);
      world[2 * i] = x;
      world[2 * i + 1] = y;
      if (x < minX) minX = x;
      if (x > maxX) maxX = x;
      if (y < minY) minY = y;
      if (y > maxY) maxY = y;
    }
    if (!minX.isFinite) continue;
    if (!near) {
      skipped++;
      continue;
    }
    shapes.add(
      GeoShape(
        layer: li(s.layer),
        color: s.color,
        world: world,
        tm: tm,
        closed: s.closed,
        type: s.type,
        minX: minX,
        minY: minY,
        maxX: maxX,
        maxY: maxY,
      ),
    );
  }

  // Metre → dünya birimi (enleme bağlı).
  const earth = 40075016.686;
  final texts = <GeoText>[];
  for (final t in d.texts) {
    final ll = fit.toWgs84(t.x, t.y);
    if (far(ll.lat, ll.lon)) {
      skipped++;
      continue;
    }
    final (x, y) = track(ll.lat, ll.lon);
    final lat = fromWorld(x, y).latitude;
    texts.add(
      GeoText(
        layer: li(t.layer),
        color: t.color,
        x: x,
        y: y,
        height: t.height * unitM / (earth * math.cos(lat * math.pi / 180)),
        rotation: swap ? 90 - t.rotation : t.rotation,
        text: t.text,
        align: t.align,
      ),
    );
  }

  final marks = _buildMarks(d, 1 / unitM, w, li)..removeWhere((m) => far(m.point.latitude, m.point.longitude));

  if (south > north) {
    (south, north, west, east) = (aS, aN, aW, aE);
  }

  return GeoDrawing(
    layers: layers,
    shapes: shapes,
    texts: texts,
    marks: marks,
    zone: zone,
    crs: fit,
    south: south,
    west: west,
    north: north,
    east: east,
    version: d.version,
    skipped: skipped,
  );
}

(double, double)? _medianPoint(CadDrawing d) {
  final pts = samplePoints(d, max: 3000);
  if (pts.isEmpty) return null;
  final xs = [for (final p in pts) p.$1]..sort();
  final ys = [for (final p in pts) p.$2]..sort();
  return (xs[xs.length ~/ 2], ys[ys.length ~/ 2]);
}

/// Direk/trafo gibi öğeleri bulur ve adlandırır.
///
/// - Blok eklemeleri ve POINT'ler doğrudan işarettir.
/// - Ekipman katmanlarındaki küçük şekiller (ör. direk "X" işareti) 6 m,
///   yazılar 12 m içindeyse tek öğe sayılır.
/// - Adı yoksa 8 m içindeki en yakın yazı ad olur.
List<GeoMark> _buildMarks(
  CadDrawing d,
  double u, // metre → çizim birimi
  (double, double) Function(double, double) w,
  int Function(String) li,
) {
  final out = <GeoMark>[];

  // Yazılar için basit ızgara indeksi (8 m hücre).
  final cell = 8.0 * u;
  final grid = <int, List<CadText>>{};
  int key(double x, double y) => ((x / cell).floor() * 73856093) ^ ((y / cell).floor() * 19349663);
  for (final t in d.texts) {
    if (t.text.length > 40) continue;
    (grid[key(t.x, t.y)] ??= []).add(t);
  }
  String? nearText(double x, double y, {double? maxD, String? layer}) {
    CadText? best;
    final lim = maxD ?? 8 * u;
    var bd = lim;
    for (var gx = -1; gx <= 1; gx++) {
      for (var gy = -1; gy <= 1; gy++) {
        for (final t in grid[key(x + gx * cell, y + gy * cell)] ?? const <CadText>[]) {
          if (t.text.trim().length < 2) continue;
          final dd = _dist(x, y, t.x, t.y);
          if (dd < bd || (layer != null && t.layer == layer && dd < lim && best?.layer != layer)) {
            bd = dd;
            best = t;
          }
        }
      }
    }
    return best?.text.replaceAll('\n', ' ');
  }

  void add(String name, String layer, double x, double y) {
    final (wx, wy) = w(x, y);
    out.add(GeoMark(name, layer, fromWorld(wx, wy), li(layer)));
  }

  for (final m in d.marks) {
    var name = m.name;
    if (name.isEmpty) name = nearText(m.x, m.y) ?? (m.block.isEmpty || m.block.startsWith('*') ? m.layer : m.block);
    add(name, m.layer, m.x, m.y);
  }

  // Ekipman katmanları: küçük şekil ve yazıları kümele.
  final items = <(String layer, double x, double y, String? text)>[];
  for (final s in d.shapes) {
    if (!equipmentLayer.hasMatch(s.layer)) continue;
    var minX = double.infinity, minY = double.infinity, maxX = -double.infinity, maxY = -double.infinity;
    for (var i = 0; i < s.pts.length; i += 2) {
      minX = math.min(minX, s.pts[i]);
      maxX = math.max(maxX, s.pts[i]);
      minY = math.min(minY, s.pts[i + 1]);
      maxY = math.max(maxY, s.pts[i + 1]);
    }
    if (maxX - minX > 8 * u || maxY - minY > 8 * u) continue; // hat, kablo: işaret değil
    items.add((s.layer, (minX + maxX) / 2, (minY + maxY) / 2, null));
  }
  for (final t in d.texts) {
    if (!equipmentLayer.hasMatch(t.layer)) continue;
    items.add((t.layer, t.x, t.y, t.text));
  }
  if (items.length > 3000) return out;

  // Tek bağlantılı kümeleme (6 m).
  final used = List<bool>.filled(items.length, false);
  for (var i = 0; i < items.length; i++) {
    if (used[i]) continue;
    used[i] = true;
    final cluster = [i];
    for (var q = 0; q < cluster.length; q++) {
      final a = items[cluster[q]];
      for (var j = 0; j < items.length; j++) {
        if (used[j]) continue;
        final b = items[j];
        if (b.$1 != a.$1 && !(a.$4 != null || b.$4 != null)) continue;
        final lim = ((a.$4 != null || b.$4 != null) ? 12.0 : 6.0) * u;
        if (_dist(a.$2, a.$3, b.$2, b.$3) <= lim) {
          used[j] = true;
          cluster.add(j);
        }
      }
    }
    final shapesOnly = cluster.where((c) => items[c].$4 == null).toList();
    final ref = shapesOnly.isNotEmpty ? shapesOnly : cluster;
    var cx = 0.0, cy = 0.0;
    for (final c in ref) {
      cx += items[c].$2;
      cy += items[c].$3;
    }
    cx /= ref.length;
    cy /= ref.length;
    final labels = <String>[
      for (final c in cluster)
        if (items[c].$4 != null && items[c].$4!.trim().length >= 2) items[c].$4!.replaceAll('\n', ' ').trim(),
    ];
    if (shapesOnly.isEmpty && labels.isEmpty) continue; // yalnız simge yazısı
    final layer = items[ref.first].$1;
    final name = labels.isNotEmpty ? labels.toSet().join(' · ') : (nearText(cx, cy) ?? layer);
    add(name, layer, cx, cy);
  }
  return out;
}
