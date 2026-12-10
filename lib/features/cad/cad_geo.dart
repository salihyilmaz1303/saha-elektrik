/// Çizimi (ITRF96 3° TM) haritaya oturtma.
///
/// [CadDrawing] çizim koordinatındadır. Burada her köşe ITRF96 → WGS84 →
/// Web Mercator "dünya" koordinatına (0..1) çevrilir; harita katmanı bu
/// değerleri yalnızca ölçekleyip kaydırarak çizer, her karede dönüşüm yapmaz.
library;

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:latlong2/latlong.dart';

import '../../core/geo/crs.dart';
import 'dxf_parser.dart';

/// Çizimin koordinat türü.
enum CadGeoKind {
  /// ITRF96 TM (Y sağa, X yukarı) — doğrudan haritaya oturur.
  tm,

  /// TM ama X ve Y yer değiştirmiş yazılmış.
  tmSwapped,

  /// Yerel/koordinatsız çizim (ör. 0,0 çevresinde): haritaya oturmaz.
  local,
}

bool _isEast(double v) => v > 1.0e5 && v < 9.0e5;
bool _isNorth(double v) => v > 3.9e6 && v < 4.8e6;

/// Sınırlara bakarak çizimin koordinatlı olup olmadığını bulur.
CadGeoKind detectGeoKind(CadDrawing d) {
  final cx = (d.minX + d.maxX) / 2, cy = (d.minY + d.maxY) / 2;
  if (_isEast(cx) && _isNorth(cy)) return CadGeoKind.tm;
  if (_isNorth(cx) && _isEast(cy)) return CadGeoKind.tmSwapped;
  return CadGeoKind.local;
}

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

  /// Çizimdeki ITRF96 koordinatı (Y, X) — uzunluk/alan hesabı için.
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
    required this.kind,
    required this.south,
    required this.west,
    required this.north,
    required this.east,
    required this.version,
  });
  final List<GeoLayer> layers;
  final List<GeoShape> shapes;
  final List<GeoText> texts;
  final List<GeoMark> marks;
  final int zone;
  final CadGeoKind kind;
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

class GeoReferenceException implements Exception {
  GeoReferenceException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Ekipman katmanları: direk, trafo vb. öğeleri "en yakın" listesine girer.
final equipmentLayer = RegExp(
  r'D[İI]REK|POLE|TRAFO|TR_|P[O0]STA|PANO|KOFRE|K[ÖO]Ş?K|MENHOL|NODE|BOX|ARMAT|AYDINLATMA|SDK|DAĞITIM|DAGITIM',
  caseSensitive: false,
);

/// [d] çizimini [zone] dilimiyle haritaya oturtur.
GeoDrawing georeference(CadDrawing d, int zone, {CadGeoKind? kind}) {
  final k = kind ?? detectGeoKind(d);
  if (k == CadGeoKind.local) {
    throw GeoReferenceException(
      'Çizim koordinatlı değil (ITRF96 Y/X değerleri bulunamadı). '
      'Haritaya oturması için çizimin ITRF96 3° koordinatlarında olması gerekir.',
    );
  }
  final swap = k == CadGeoKind.tmSwapped;
  final proj = Crs.projection(zone);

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
  (double, double) w(double a, double b) {
    final e = swap ? b : a, n = swap ? a : b;
    final ll = proj.inverse(e, n);
    if (ll.lat < south) south = ll.lat;
    if (ll.lat > north) north = ll.lat;
    if (ll.lon < west) west = ll.lon;
    if (ll.lon > east) east = ll.lon;
    return toWorld(ll.lat, ll.lon);
  }

  final shapes = <GeoShape>[];
  for (final s in d.shapes) {
    final n = s.length;
    final world = Float64List(n * 2);
    final tm = Float64List(n * 2);
    var minX = double.infinity, minY = double.infinity, maxX = -double.infinity, maxY = -double.infinity;
    for (var i = 0; i < n; i++) {
      final a = s.pts[2 * i], b = s.pts[2 * i + 1];
      tm[2 * i] = swap ? b : a;
      tm[2 * i + 1] = swap ? a : b;
      final (x, y) = w(a, b);
      world[2 * i] = x;
      world[2 * i + 1] = y;
      if (x < minX) minX = x;
      if (x > maxX) maxX = x;
      if (y < minY) minY = y;
      if (y > maxY) maxY = y;
    }
    if (!minX.isFinite) continue;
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
    final (x, y) = w(t.x, t.y);
    final lat = fromWorld(x, y).latitude;
    texts.add(
      GeoText(
        layer: li(t.layer),
        color: t.color,
        x: x,
        y: y,
        height: t.height / (earth * math.cos(lat * math.pi / 180)),
        rotation: swap ? 90 - t.rotation : t.rotation,
        text: t.text,
        align: t.align,
      ),
    );
  }

  final marks = _buildMarks(d, swap, w, li);

  return GeoDrawing(
    layers: layers,
    shapes: shapes,
    texts: texts,
    marks: marks,
    zone: zone,
    kind: k,
    south: south,
    west: west,
    north: north,
    east: east,
    version: d.version,
  );
}

/// Direk/trafo gibi öğeleri bulur ve adlandırır.
///
/// - Blok eklemeleri ve POINT'ler doğrudan işarettir.
/// - Ekipman katmanlarındaki küçük şekiller (ör. direk "X" işareti) 6 m,
///   yazılar 12 m içindeyse tek öğe sayılır.
/// - Adı yoksa 8 m içindeki en yakın yazı ad olur.
List<GeoMark> _buildMarks(
  CadDrawing d,
  bool swap,
  (double, double) Function(double, double) w,
  int Function(String) li,
) {
  final out = <GeoMark>[];

  // Yazılar için basit ızgara indeksi (8 m hücre).
  const cell = 8.0;
  final grid = <int, List<CadText>>{};
  int key(double x, double y) => ((x / cell).floor() * 73856093) ^ ((y / cell).floor() * 19349663);
  for (final t in d.texts) {
    if (t.text.length > 40) continue;
    (grid[key(t.x, t.y)] ??= []).add(t);
  }
  String? nearText(double x, double y, {double maxD = 8, String? layer}) {
    CadText? best;
    var bd = maxD;
    for (var gx = -1; gx <= 1; gx++) {
      for (var gy = -1; gy <= 1; gy++) {
        for (final t in grid[key(x + gx * cell, y + gy * cell)] ?? const <CadText>[]) {
          if (t.text.trim().length < 2) continue;
          final dd = _dist(x, y, t.x, t.y);
          if (dd < bd || (layer != null && t.layer == layer && dd < maxD && best?.layer != layer)) {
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
    if (maxX - minX > 8 || maxY - minY > 8) continue; // hat, kablo: işaret değil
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
        final lim = (a.$4 != null || b.$4 != null) ? 12.0 : 6.0;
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
