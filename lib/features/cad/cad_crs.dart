/// Çizimlerin koordinat sistemleri ve kendiliğinden tanıma.
///
/// Türkiye'de çizimler çoğunlukla ITRF96 (TUREF) 3° TM ile gelir, ama eski
/// imar/halihazır paftaları ED50 3° TM, bazı GIS çıktıları UTM 6° (WGS84 ya
/// da ED50) ya da doğrudan enlem/boylamdır. Ayrıca Y/X yer değiştirmiş,
/// milimetre/santimetre biriminde ya da Y'nin önüne dilim yazılmış
/// (ör. 33 512 345) çizimler de görülür. Burada hepsi WGS84'e çevrilir.
library;

import 'dart:math' as math;

import '../../core/geo/crs.dart';
import '../../core/geo/tm_projection.dart';
import 'dxf_parser.dart';

/// Desteklenen koordinat sistemleri.
enum CrsSystem {
  itrf96Tm3('ITRF96 3°', 'ITRF'),
  ed50Tm3('ED50 3°', 'ED50'),
  utmWgs84('WGS84 UTM 6°', 'UTM'),
  utmEd50('ED50 UTM 6°', 'ED50 UTM'),
  geographic('Enlem/boylam (WGS84)', 'Enlem/boylam');

  const CrsSystem(this.label, this.short);
  final String label, short;

  bool get isUtm => this == utmWgs84 || this == utmEd50;
  bool get isTm3 => this == itrf96Tm3 || this == ed50Tm3;
  bool get isEd50 => this == ed50Tm3 || this == utmEd50;
}

/// UTM dilimleri (Türkiye: 35..38).
const utmZones = [35, 36, 37, 38];

/// UTM dilim numarası → orta meridyen.
int utmCentralMeridian(int zone) => zone * 6 - 183;

/// Orta meridyen → UTM dilim numarası.
int utmZoneFor(double lon) => ((lon + 180) / 6).floor() + 1;

/// Sistem + dilim. [zone]: 3° için orta meridyen (27..45), UTM için dilim
/// numarası (35..38), enlem/boylamda kullanılmaz.
class CrsChoice {
  const CrsChoice(this.system, this.zone);
  final CrsSystem system;
  final int zone;

  /// "itrf96Tm3:33" biçiminde saklanır; null/boş/"auto" kendiliğinden.
  String encode() => '${system.name}:$zone';

  static CrsChoice? decode(String? s) {
    if (s == null || s.isEmpty || s == 'auto') return null;
    final parts = s.split(':');
    final sys = CrsSystem.values.where((v) => v.name == parts.first).firstOrNull;
    if (sys == null) return null;
    final z = parts.length > 1 ? int.tryParse(parts[1]) : null;
    return CrsChoice(sys, z ?? (sys.isUtm ? 36 : 33));
  }

  String get label => switch (system) {
    CrsSystem.geographic => system.label,
    CrsSystem.utmWgs84 || CrsSystem.utmEd50 => '${system.label} · dilim $zone',
    _ => '${system.label} · DOM $zone',
  };

  /// Düğmelerde kısa ad: "ITRF 33", "ED50 33", "UTM 36".
  String get short => system == CrsSystem.geographic ? system.short : '${system.short} $zone';

  @override
  bool operator ==(Object other) => other is CrsChoice && other.system == system && other.zone == zone;
  @override
  int get hashCode => Object.hash(system, zone);
}

/// Çizim değerlerinin düzeltmesi + sistem: kendiliğinden bulunan ya da
/// kullanıcının seçtiği.
class CrsFit {
  CrsFit({
    required this.choice,
    this.swap = false,
    this.scale = 1,
    this.eastOffset = 0,
    required this.reason,
    this.manual = false,
  }) : _conv = _Converter(choice);

  final CrsChoice choice;

  /// Çizimde ilk değer kuzey (X), ikinci değer doğu (Y) ise.
  final bool swap;

  /// Çizim birimi → metre (mm çizimde 0,001).
  final double scale;

  /// Y'nin önündeki dilim (ör. 33 000 000) çıkarılır.
  final double eastOffset;

  /// Kullanıcıya gösterilen kısa açıklama (neden bu sistem).
  final String reason;
  final bool manual;
  final _Converter _conv;

  /// Çizim değeri (a, b) → metre cinsinden (doğu, kuzey) ya da (boylam, enlem).
  (double, double) normalize(double a, double b) {
    final e = (swap ? b : a) * scale - eastOffset;
    final n = (swap ? a : b) * scale;
    return (e, n);
  }

  /// Çizim değeri → WGS84.
  LatLon toWgs84(double a, double b) {
    final (e, n) = normalize(a, b);
    return _conv.inverse(e, n);
  }

  /// Ek düzeltmeleri anlatan metin ("Y/X ters", "mm" …).
  String get adjustments {
    final s = <String>[
      if (swap) 'Y/X ters',
      if (scale == 0.001) 'mm',
      if (scale == 0.01) 'cm',
      if (eastOffset != 0) 'Y önünde dilim',
    ];
    return s.join(', ');
  }
}

class _Converter {
  _Converter(this.c) {
    switch (c.system) {
      case CrsSystem.itrf96Tm3:
        _tm = Crs.projection(c.zone);
      case CrsSystem.ed50Tm3:
        _tm = TmProjection(a: 6378388, f: 1 / 297, centralMeridian: c.zone.toDouble());
      case CrsSystem.utmWgs84:
        _tm = TmProjection(
          a: 6378137,
          f: 1 / 298.257223563,
          centralMeridian: utmCentralMeridian(c.zone).toDouble(),
          k0: 0.9996,
        );
      case CrsSystem.utmEd50:
        _tm = TmProjection(a: 6378388, f: 1 / 297, centralMeridian: utmCentralMeridian(c.zone).toDouble(), k0: 0.9996);
      case CrsSystem.geographic:
        _tm = null;
    }
  }
  final CrsChoice c;
  TmProjection? _tm;

  LatLon inverse(double e, double n) {
    final tm = _tm;
    if (tm == null) return LatLon(n, e);
    final ll = tm.inverse(e, n);
    return c.system.isEd50 ? ed50ToWgs84(ll.lat, ll.lon) : ll;
  }
}

/// ED50 → WGS84, EPSG:1784 "ED50 to WGS 84 (30)" (Türkiye, ±2 m):
/// tx −84,1 ty −101,8 tz −129,7 m, rz 0,468", ölçek 1,05 ppm, konum vektörü.
LatLon ed50ToWgs84(double lat, double lon) {
  const a1 = 6378388.0, f1 = 1 / 297.0;
  const a2 = 6378137.0, f2 = 1 / 298.257223563;
  const tx = -84.1, ty = -101.8, tz = -129.7;
  const rz = 0.468 / 3600 * math.pi / 180;
  const m = 1 + 1.05e-6;

  final e1 = f1 * (2 - f1);
  final phi = lat * math.pi / 180, lam = lon * math.pi / 180;
  final sp = math.sin(phi), cp = math.cos(phi);
  final nu = a1 / math.sqrt(1 - e1 * sp * sp);
  final x = nu * cp * math.cos(lam), y = nu * cp * math.sin(lam), z = nu * (1 - e1) * sp;

  final x2 = tx + m * (x - rz * y);
  final y2 = ty + m * (rz * x + y);
  final z2 = tz + m * z;

  final e2 = f2 * (2 - f2);
  final p = math.sqrt(x2 * x2 + y2 * y2);
  var phi2 = math.atan2(z2, p * (1 - e2));
  for (var i = 0; i < 4; i++) {
    final s = math.sin(phi2);
    final n2 = a2 / math.sqrt(1 - e2 * s * s);
    phi2 = math.atan2(z2 + e2 * n2 * s, p);
  }
  return LatLon(phi2 * 180 / math.pi, math.atan2(y2, x2) * 180 / math.pi);
}

// ------------------------------------------------------------ tanıma

/// Çizim haritaya oturtulamadı (koordinatsız / yerel çizim).
class GeoReferenceException implements Exception {
  GeoReferenceException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Türkiye ve çevresi (enlem/boylam).
bool inTurkey(double lat, double lon) => lat > 35.3 && lat < 42.6 && lon > 25.0 && lon < 45.5;

bool _isEast(double v) => v > 1.0e5 && v < 9.0e5;
bool _isNorth(double v) => v > 3.85e6 && v < 4.8e6;

/// Çizimden örnek noktalar (en çok ~6000): şekil köşeleri, yazılar, bloklar.
List<(double, double)> samplePoints(CadDrawing d, {int max = 6000}) {
  var total = 0;
  for (final s in d.shapes) {
    total += s.length;
  }
  total += d.texts.length + d.marks.length;
  final step = math.max(1, total ~/ max);
  final out = <(double, double)>[];
  var k = 0;
  void add(double x, double y) {
    if (k++ % step != 0 || !x.isFinite || !y.isFinite) return;
    out.add((x, y));
  }

  for (final s in d.shapes) {
    for (var i = 0; i + 1 < s.pts.length; i += 2) {
      add(s.pts[i], s.pts[i + 1]);
    }
  }
  for (final t in d.texts) {
    add(t.x, t.y);
  }
  for (final m in d.marks) {
    add(m.x, m.y);
  }
  return out;
}

double _median(List<double> v) {
  if (v.isEmpty) return double.nan;
  v.sort();
  return v[v.length ~/ 2];
}

/// Değerlerin düzeltmesi (ters eksen, birim, dilim öneki) ve bulunan sistem
/// ailesi: TM (metre) ya da enlem/boylam.
class _Shape {
  _Shape(this.swap, this.scale, this.eastOffset, this.geographic, this.prefixZone, this.share, this.mx, this.my);
  final bool swap, geographic;

  /// Ortanca (ham çizim değeri).
  final double mx, my;
  final double scale, eastOffset;
  final int? prefixZone;

  /// Uyan nokta oranı.
  final double share;
}

_Shape? _detectShape(List<(double, double)> pts) {
  if (pts.isEmpty) return null;
  final mx = _median([for (final p in pts) p.$1]);
  final my = _median([for (final p in pts) p.$2]);

  _Shape? best;
  void consider(bool swap, double scale, bool geo) {
    final e0 = (swap ? my : mx) * scale, n = (swap ? mx : my) * scale;
    var off = 0.0;
    int? pz;
    if (geo) {
      if (!inTurkey(n, e0)) return;
    } else {
      if (!_isNorth(n)) return;
      var e = e0;
      if (e >= 1e7 && e < 1e8) {
        pz = (e / 1e6).floor();
        off = pz * 1e6;
        e -= off;
      }
      if (!_isEast(e)) return;
    }
    // Ortanca uyuyor; noktaların ne kadarı uyuyor?
    var ok = 0;
    for (final p in pts) {
      final a = (swap ? p.$2 : p.$1) * scale - off, b = (swap ? p.$1 : p.$2) * scale;
      if (geo ? inTurkey(b, a) : (_isEast(a) && _isNorth(b))) ok++;
    }
    final share = ok / pts.length;
    if (best == null || share > best!.share + 1e-9) best = _Shape(swap, scale, off, geo, pz, share, mx, my);
  }

  for (final scale in const [1.0, 0.001, 0.01]) {
    consider(false, scale, false);
    consider(true, scale, false);
  }
  consider(false, 1, true);
  consider(true, 1, true);
  return best;
}

/// Çizimin içindeki bilgi: yazılarda "DOM 33", "ED50", "UTM" vb.
/// NCZ'de dosyanın projeksiyon kaydı [CadDrawing.crsHint] olarak gelir.
class CrsClues {
  CrsClues({this.system, this.zone, this.source = ''});
  final CrsSystem? system;
  final int? zone;
  final String source;
}

final _domRe = RegExp(
  r'(?:D\s*\.?\s*O\s*\.?\s*M\s*\.?|ORTA\s+MER[İI]D[YİI]EN[İI]?)\s*[:=\-]?\s*(27|30|33|36|39|42|45)\s*(?:°|º|DERECE|\b)',
  caseSensitive: false,
);
final _utmZoneRe = RegExp(r'UTM\s*(?:Z(?:ONE)?|D[İI]L[İI]M)?\s*[:=\-]?\s*(3[5-8])\s*N?\b', caseSensitive: false);
final _ed50Re = RegExp(r'\bED\s*[-‐ ]?\s*50\b|EUROPEAN\s+DATUM|HAY?FORD|\bINTERNATIONAL\s+1924', caseSensitive: false);
final _itrfRe = RegExp(r'ITRF|TUREF|GRS\s*[-]?\s*80|TUSAGA|CORS', caseSensitive: false);
final _utmRe = RegExp(r'\bUTM\b|6\s*(?:°|º|DERECE)', caseSensitive: false);

CrsClues readClues(CadDrawing d) {
  final hint = d.crsHint;
  if (hint != null && hint.isNotEmpty) {
    final parts = hint.split(':');
    final sys = CrsSystem.values.where((v) => v.name == parts.first).firstOrNull;
    if (sys != null) {
      return CrsClues(
        system: sys,
        zone: parts.length > 1 ? int.tryParse(parts[1]) : null,
        source: 'dosyadaki projeksiyon bilgisi',
      );
    }
  }

  int? dom, utmZone;
  var ed50 = 0, itrf = 0, utm = 0;
  var n = 0;
  for (final t in d.texts) {
    if (++n > 30000) break;
    final s = t.text;
    if (s.length < 2 || s.length > 400) continue;
    dom ??= int.tryParse(_domRe.firstMatch(s)?.group(1) ?? '');
    utmZone ??= int.tryParse(_utmZoneRe.firstMatch(s)?.group(1) ?? '');
    if (_ed50Re.hasMatch(s)) ed50++;
    if (_itrfRe.hasMatch(s)) itrf++;
    if (_utmRe.hasMatch(s)) utm++;
  }
  // Pafta yazılarında "ED50'den ITRF96'ya dönüştürülmüştür" gibi notlar
  // olabilir: ikisi birden geçiyorsa ITRF96 sayılır.
  final datumEd50 = ed50 > 0 && itrf == 0;
  if ((utm > 0 || utmZone != null) && dom == null) {
    return CrsClues(
      system: datumEd50 ? CrsSystem.utmEd50 : CrsSystem.utmWgs84,
      zone: utmZone,
      source: 'çizimdeki yazılar',
    );
  }
  if (dom != null || ed50 > 0 || itrf > 0) {
    return CrsClues(
      system: datumEd50 ? CrsSystem.ed50Tm3 : (dom != null || itrf > 0 ? CrsSystem.itrf96Tm3 : null),
      zone: dom,
      source: 'çizimdeki yazılar',
    );
  }
  return CrsClues();
}

/// Çizimin koordinat sistemini bulur.
///
/// Sıra: kullanıcının seçimi ([forced]) → dosyadaki bilgi (NCZ projeksiyonu,
/// yazılardaki "DOM 33", "ED50", "UTM") → Y önündeki dilim → iş/kullanıcı
/// dilimi ([zoneHint]) → GPS'e en yakın dilim → 33.
CrsFit detectCrs(CadDrawing d, {CrsChoice? forced, int? zoneHint, double? gpsLat, double? gpsLon}) {
  final pts = samplePoints(d);
  final shape = _detectShape(pts);
  if (shape == null || shape.share < 0.05) {
    if (forced != null && forced.system != CrsSystem.geographic) {
      // Kullanıcı sistem seçti ama değerler uymuyor: olduğu gibi dene.
      return CrsFit(choice: forced, reason: 'elle seçildi', manual: true);
    }
    final sample = pts.isEmpty
        ? 'çizim boş'
        : 'ör. ${pts[pts.length ~/ 2].$1.toStringAsFixed(1)}, ${pts[pts.length ~/ 2].$2.toStringAsFixed(1)}';
    throw GeoReferenceException(
      'Çizim koordinatlı değil ($sample). Türkiye için ITRF96/ED50 3°, UTM 6° '
      've enlem/boylam denendi; hiçbiri uymadı. Çizim yerel koordinatta (0,0 çevresinde) çizilmiş olabilir.',
    );
  }

  CrsFit fit(CrsChoice c, String reason, {bool manual = false}) => CrsFit(
    choice: c,
    swap: shape.swap,
    scale: shape.scale,
    eastOffset: shape.eastOffset,
    reason: reason,
    manual: manual,
  );

  if (shape.geographic) {
    return fit(const CrsChoice(CrsSystem.geographic, 0), 'değerler enlem/boylam');
  }
  if (forced != null && forced.system != CrsSystem.geographic) return fit(forced, 'elle seçildi', manual: true);

  final clues = readClues(d);
  var system = clues.system == null || clues.system == CrsSystem.geographic ? CrsSystem.itrf96Tm3 : clues.system!;
  int? zone = clues.zone;
  var reason = clues.system == CrsSystem.geographic ? '' : clues.source;

  // Y önündeki dilim (ör. 36 500 000).
  final pz = shape.prefixZone;
  if (zone == null && pz != null) {
    if (Crs.zones.contains(pz) && !system.isUtm) {
      zone = pz;
      reason = 'Y önündeki dilim';
    } else if (utmZones.contains(pz)) {
      zone = pz;
      if (!system.isUtm) system = system.isEd50 ? CrsSystem.utmEd50 : CrsSystem.utmWgs84;
      reason = 'Y önündeki dilim';
    }
  }

  // Dilim yazıyla gelmediyse: UTM için 3° dilimini çevir.
  if (zone != null && system.isUtm && !utmZones.contains(zone)) zone = utmZoneFor(zone.toDouble());
  if (zone != null && system.isTm3 && !Crs.zones.contains(zone)) zone = null;

  if (zone == null) {
    final gpsZone = gpsLat == null || gpsLon == null ? null : _nearestZone(shape, system, gpsLat, gpsLon);
    if (gpsZone != null) {
      zone = gpsZone;
      reason = reason.isEmpty ? 'konumunuza en yakın dilim' : '$reason, konumunuza en yakın dilim';
    } else {
      final hint = zoneHint ?? 33;
      zone = system.isUtm ? utmZoneFor(hint.toDouble()) : hint;
      if (reason.isEmpty) reason = zoneHint == null ? 'varsayılan DOM 33' : 'işin dilimi';
    }
  }
  if (reason.isEmpty) reason = 'işin dilimi';
  return fit(CrsChoice(system, zone), reason);
}

/// GPS konumu verilmişse, çizim ortasını konuma en yakın getiren dilim
/// (150 km'den uzaksa null).
int? _nearestZone(_Shape s, CrsSystem system, double lat, double lon) {
  int? best;
  var bd = 150.0;
  for (final z in system.isUtm ? utmZones : Crs.zones) {
    final f = CrsFit(choice: CrsChoice(system, z), swap: s.swap, scale: s.scale, eastOffset: s.eastOffset, reason: '');
    final c = f.toWgs84(s.mx, s.my);
    final dkm = _distKm(lat, lon, c.lat, c.lon);
    if (dkm < bd) {
      bd = dkm;
      best = z;
    }
  }
  return best;
}

double _distKm(double lat1, double lon1, double lat2, double lon2) {
  const r = 6371.0;
  final dLat = (lat2 - lat1) * math.pi / 180, dLon = (lon2 - lon1) * math.pi / 180;
  final a =
      math.pow(math.sin(dLat / 2), 2) +
      math.cos(lat1 * math.pi / 180) * math.cos(lat2 * math.pi / 180) * math.pow(math.sin(dLon / 2), 2);
  return 2 * r * math.asin(math.sqrt(a));
}
